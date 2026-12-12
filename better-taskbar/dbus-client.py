#!/usr/bin/env python3
"""Stream bounded catalog frames; reconnect when its session-bus owner changes."""
import json
import os
import sys
from gi.repository import Gio, GLib


def host_disconnected(source, condition):
    # runStream owns the read end. Detect its closure even while D-Bus is idle.
    os._exit(0)


GLib.io_add_watch(sys.stdout.fileno(), GLib.IO_HUP | GLib.IO_ERR, host_disconnected)

NAME = "io.soloev.DesktopEntries"
PATH = "/io/soloev/DesktopEntries"
MAX_BYTES = 16 * 1024 * 1024
MAX_ENTRIES = 20000
MAX_LINE = 32 * 1024
connection = Gio.bus_get_sync(Gio.BusType.SESSION, None)
if len(sys.argv) == 3 and sys.argv[1] == "--resolve":
    reply = connection.call_sync(NAME, PATH, NAME, "Resolve", GLib.Variant("(s)", (sys.argv[2],)),
                                 GLib.VariantType.new("(s)"), Gio.DBusCallFlags.NONE, 5000, None)
    print(reply.unpack()[0], flush=True)
    sys.exit(0)

last = None
generation = 0
sequence = 0


def publish(snapshot):
    global last
    if snapshot == last or len(snapshot.encode("utf-8")) > MAX_BYTES:
        return
    try:
        value = json.loads(snapshot)
        if not isinstance(value, dict) or not isinstance(value.get("entries"), list):
            return
    except ValueError:
        return
    if len(value["entries"]) > MAX_ENTRIES:
        return
    frames = []
    batch, batch_bytes = [], len('{"event":"entries","entries":[]}')
    for entry in value["entries"]:
        if not isinstance(entry, dict):
            return
        if "--compact" in sys.argv[1:]:
            entry = {key: entry.get(key, "") for key in ("id", "path", "name", "startupWmClass", "iconPath")}
        encoded = json.dumps(entry, ensure_ascii=False, separators=(",", ":"))
        size = len(encoded.encode("utf-8"))
        if size + len('{"event":"entries","entries":[]}') > MAX_LINE:
            return
        if batch and batch_bytes + size + 1 > MAX_LINE:
            frames.append('{"event":"entries","entries":[' + ",".join(batch) + "]}")
            batch, batch_bytes = [], len('{"event":"entries","entries":[]}')
        batch.append(encoded)
        batch_bytes += size + (1 if len(batch) > 1 else 0)
    if batch:
        frames.append('{"event":"entries","entries":[' + ",".join(batch) + "]}")
    last = snapshot
    print(json.dumps({"event": "begin", "ready": value.get("ready") is True,
                      "revision": value.get("revision")}, separators=(",", ":")), flush=True)
    for frame in frames:
        print(frame, flush=True)
    print('{"event":"end"}', flush=True)


def fetched(source, result, captured_generation, captured_sequence):
    try:
        snapshot = source.call_finish(result).unpack()[0]
        if captured_generation == generation and captured_sequence == sequence:
            publish(snapshot)
    except GLib.Error:
        pass


def fetch():
    captured_generation, captured_sequence = generation, sequence
    connection.call(NAME, PATH, NAME, "GetSnapshot", None, GLib.VariantType.new("(s)"),
                    Gio.DBusCallFlags.NONE, 5000, None,
                    lambda source, result: fetched(source, result, captured_generation, captured_sequence))
    connection.call(NAME, PATH, NAME, "Refresh", None, None,
                    Gio.DBusCallFlags.NONE, 5000, None, finish_refresh)


def finish_refresh(source, result):
    try:
        source.call_finish(result)
    except GLib.Error:
        pass


def changed(connection, sender, path, interface, signal, params):
    global sequence
    sequence += 1
    publish(params.unpack()[0])


def owner_changed(connection, sender, path, interface, signal, params):
    global generation, last
    generation += 1
    last = None
    if params.unpack()[2]:
        fetch()
    else:
        publish('{"ready":false,"revision":"","entries":[]}')


connection.signal_subscribe(NAME, NAME, "Changed", PATH, None, Gio.DBusSignalFlags.NONE, changed)
connection.signal_subscribe("org.freedesktop.DBus", "org.freedesktop.DBus", "NameOwnerChanged",
                            "/org/freedesktop/DBus", NAME, Gio.DBusSignalFlags.NONE, owner_changed)
fetch()
GLib.MainLoop().run()
