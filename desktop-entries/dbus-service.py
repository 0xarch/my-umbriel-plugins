#!/usr/bin/env python3
"""Session D-Bus desktop catalog. Desktop-file parsing stays off the GLib loop."""
import json
import os
import sys
import subprocess
import threading
import tempfile
import time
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
<signal name="Changed"><arg type="s"/></signal>
</interface></node>'''


class Catalog:
    def __init__(self):
        self.connection = None
        self.pending = False
        self.attempted_at = None
        self.output = None
        self.snapshot = json.dumps({"ready": False, "revision": "", "entries": []})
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
        except (OSError, subprocess.SubprocessError, ValueError):
            pass
        GLib.idle_add(self.complete, output, entries)

    def complete(self, output, entries):
        self.pending = False
        if entries is not None and output != self.output:
            self.output = output
            self.snapshot = json.dumps({"ready": True, "revision": str(time.monotonic_ns()), "entries": entries}, ensure_ascii=False, separators=(",", ":"))
            self.connection.emit_signal(None, PATH, NAME, "Changed", GLib.Variant("(s)", (self.snapshot,)))
        return False

    def method(self, connection, sender, path, interface, method, params, invocation):
        if method == "GetSnapshot":
            invocation.return_value(GLib.Variant("(s)", (self.snapshot,)))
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
