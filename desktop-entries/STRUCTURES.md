# Desktop Entries

The headless Luau service supervises a Python Gio/GLib session D-Bus owner with bounded exponential restart delays. The owner runs `scan-apps.sh` in a worker thread at most once every 30 seconds; the GLib loop serves the last successful in-memory catalog throughout scanning. Changed successful output replaces the snapshot atomically. Failed scans retain it.

The bus name and interface are `io.soloev.DesktopEntries`, at `/io/soloev/DesktopEntries`. `GetSnapshot` returns a JSON string containing `ready`, `revision` and `entries`. `Refresh` requests a throttled scan. `Changed` carries the complete snapshot JSON. Revision strings identify successful publications across daemon restarts.

Each consumer plugin supervises its own `dbus-client.py` subscriber. It subscribes before fetching the initial snapshot, watches D-Bus owner changes and fetches again after service restart. Stdout uses `begin`, `entries` and `end` JSON frames, each at most 32 KiB; consumers publish only complete assembled snapshots into plugin-local state. The transport accepts at most 16 MiB and 20,000 entries per catalog. `--compact` emits only identity fields for Taskbar. Noctalia state is scoped per plugin. Clients read local state and watch future publications, so startup order is independent. Consumers own matching, ranking, presentation and launch actions.

Runtime requirements are Python 3, PyGObject with Gio/GLib, and a session D-Bus connection. Desktop discovery and subprocess execution stay in the catalog owner; consumers do not scan desktop files.
