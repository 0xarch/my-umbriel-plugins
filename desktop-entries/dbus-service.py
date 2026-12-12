#!/usr/bin/env python3
"""Session D-Bus desktop catalog. Desktop-file parsing stays off the GLib loop."""
import json
import os
import sys
import subprocess
import threading
import tempfile
import time
import re
import gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gtk
from gi.repository import Gio, GLib


def host_disconnected(source, condition):
    # runStream owns the read end. Detect its closure even while D-Bus is idle.
    os._exit(0)


GLib.io_add_watch(sys.stdout.fileno(), GLib.IO_HUP | GLib.IO_ERR, host_disconnected)

NAME = "io.soloev.DesktopEntries"
PATH = "/io/soloev/DesktopEntries"
XML = '''<node><interface name="io.soloev.DesktopEntries">
<method name="GetSnapshot"><arg type="s" direction="out"/></method>
<method name="Refresh"/>
<method name="Resolve"><arg type="s" direction="in"/><arg type="s" direction="out"/></method>
<signal name="Changed"><arg type="s"/></signal>
</interface></node>'''


class Catalog:
    def __init__(self):
        self.connection = None
        self.pending = False
        self.attempted_at = None
        self.output = None
        self.snapshot = json.dumps({"ready": False, "revision": "", "entries": []})
        self.entries = []
        self.matches = {}
        self.scanner = os.path.join(os.path.dirname(os.path.abspath(__file__)), "scan-apps.sh")

    def scan(self):
        now = time.monotonic()
        if self.pending or (self.attempted_at is not None and now - self.attempted_at < 30):
            return True
        self.pending = True
        self.attempted_at = now
        threading.Thread(target=self.collect, daemon=True).start()
        return True

    def collect(self):
        entries = output = None
        try:
            # Bound memory before decoding even if a malformed desktop file
            # makes the helper emit an unexpectedly large catalog.
            with tempfile.TemporaryFile() as captured:
                subprocess.run(["bash", self.scanner], stdout=captured, stderr=subprocess.DEVNULL, timeout=15, check=True)
                captured.seek(0)
                raw = captured.read(16 * 1024 * 1024 + 1)
            if len(raw) > 16 * 1024 * 1024:
                raise ValueError("catalog exceeds byte limit")
            output = raw.decode("utf-8")
            entries = json.loads(output)
            if not isinstance(entries, list) or len(entries) > 20000 or any(not isinstance(row, dict) for row in entries):
                entries = None
            if entries is not None:
                self.prepare_icons(entries)
                output = json.dumps(entries, ensure_ascii=False, separators=(",", ":"))
        except (OSError, subprocess.SubprocessError, ValueError):
            pass
        GLib.idle_add(self.complete, output, entries)

    def prepare_icons(self, entries):
        theme = Gtk.IconTheme.new()
        theme_name = os.environ.get("GTK_ICON_THEME")
        source = Gio.SettingsSchemaSource.get_default()
        schema = source.lookup("org.gnome.desktop.interface", True) if source else None
        if not theme_name and schema and schema.has_key("icon-theme"):
            theme_name = Gio.Settings.new_full(schema, None, None).get_string("icon-theme")
        theme.set_custom_theme(theme_name or "Adwaita")
        icons = {}
        for entry in entries:
            name = entry.get("icon", "")
            if name not in icons:
                if name.startswith("/"):
                    icons[name] = name if os.path.isfile(name) else ""
                else:
                    info = theme.lookup_icon(name, 96, Gtk.IconLookupFlags.FORCE_SIZE) if name else None
                    icons[name] = info.get_filename() if info else ""
            entry["iconPath"] = icons[name]

    def complete(self, output, entries):
        self.pending = False
        if entries is not None:
            aliases = {}
            for entry in entries:
                for alias in (entry.get("id", ""), entry.get("path", ""), entry.get("startupWmClass", "")):
                    if alias:
                        key = alias.lower().removesuffix(".desktop")
                        aliases[key] = entry if key not in aliases else (entry if aliases[key] is entry else None)
            for entry in entries:
                entry["aliases"] = []
            for key, owner in aliases.items():
                if owner is not None:
                    owner["aliases"].append(key)
            output = json.dumps(entries, ensure_ascii=False, separators=(",", ":"))
        if entries is not None and output != self.output:
            self.entries = entries
            self.matches = {}
            self.output = output
            self.snapshot = json.dumps({"ready": True, "revision": str(time.monotonic_ns()), "entries": entries}, ensure_ascii=False, separators=(",", ":"))
            self.connection.emit_signal(None, PATH, NAME, "Changed", GLib.Variant("(s)", (self.snapshot,)))
        return False

    def resolve(self, key):
        if key in self.matches:
            return self.matches[key]
        query = key.lower().removesuffix(".desktop")
        norm = lambda value: re.sub(r"[.\s_-]", "", value.lower())
        ranks = []
        for entry in self.entries:
            ident, wm, name = (str(entry.get(field, "")).lower() for field in ("id", "startupWmClass", "name"))
            rank = (7 if key == entry.get("path") else 6 if query == ident else
                    5 if wm and query == wm else 4 if norm(query) == norm(ident) else
                    3 if wm and norm(query) == norm(wm) else 2 if query == name else 0)
            ending = query.rsplit(".", 1)[-1].rsplit("/", 1)[-1]
            if not rank and ending != query and re.search(r"[a-z]", ending) and ending == ident.rsplit(".", 1)[-1]:
                rank = 1
            if rank:
                ranks.append((rank, entry))
        # Weak matching ignores publisher namespaces and numeric/version tokens.
        # Only a unique shared application token can supply a fallback.
        if not ranks:
            ignored = {"app", "application", "client", "desktop", "flatpak", "gui", "launcher", "linux", "wrapped"}
            def tokens(value):
                return {token for token in re.findall(r"[a-z0-9]+", value.lower().rsplit(".", 1)[-1])
                        if len(token) >= 4 and re.search(r"[a-z]", token) and token not in ignored}
            query_tokens = tokens(query)
            for entry in self.entries:
                shared = query_tokens & (tokens(entry.get("id", "")) | tokens(entry.get("startupWmClass", "")))
                if shared:
                    ranks.append((sum(map(len, shared)), entry))
        best = max((rank for rank, _ in ranks), default=0)
        found = [entry for rank, entry in ranks if rank == best]
        result = {field: found[0].get(field, "") for field in ("id", "path", "name", "iconPath")} if len(found) == 1 else None
        if len(self.matches) >= 4096:
            self.matches.clear()
        self.matches[key] = result
        return result

    def method(self, connection, sender, path, interface, method, params, invocation):
        if method == "GetSnapshot":
            invocation.return_value(GLib.Variant("(s)", (self.snapshot,)))
        elif method == "Resolve":
            try:
                keys = json.loads(params.unpack()[0])
            except ValueError:
                invocation.return_dbus_error(NAME + ".InvalidRequest", "Invalid JSON")
                return
            if not isinstance(keys, list) or len(keys) > 256 or any(not isinstance(key, str) or len(key) > 4096 for key in keys):
                invocation.return_dbus_error(NAME + ".InvalidRequest", "Expected at most 256 identity strings")
                return
            invocation.return_value(GLib.Variant("(s)", (json.dumps({key.lower(): self.resolve(key) for key in keys}),)))
        elif method == "Refresh":
            self.scan()
            invocation.return_value(None)

    def acquired(self, connection, name):
        self.connection = connection
        connection.register_object(PATH, Gio.DBusNodeInfo.new_for_xml(XML).interfaces[0], self.method, None, None)
        self.scan()
        GLib.timeout_add_seconds(30, self.scan)


def main():
    catalog = Catalog()
    loop = GLib.MainLoop()
    Gio.bus_own_name(Gio.BusType.SESSION, NAME, Gio.BusNameOwnerFlags.NONE,
                     catalog.acquired, None, lambda *args: loop.quit())
    loop.run()


if __name__ == "__main__":
    main()
