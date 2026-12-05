# Desktop catalog and taskbar

`io.soloev/desktop-entries` owns desktop-file discovery and parsing. Its Python Gio service publishes a session D-Bus catalog through `io.soloev.DesktopEntries` at `/io/soloev/DesktopEntries`. Enable this plugin alongside Better Launchpad and Better Taskbar; manifest dependencies are descriptive and do not enable plugins automatically. Python 3 and PyGObject with Gio/GLib are runtime requirements.

```mermaid
flowchart LR
  Scanner[Desktop scanner] --> Catalog[D-Bus catalog owner]
  Catalog --> LP[Launchpad subscriber service]
  Catalog --> TB[Taskbar service]
  LP --> Panel[Launchpad panel]
  Host[Noctalia compositor subscription] --> TB
  TB --> Widget[Taskbar widget and menu]
```

The owner maintains one successful in-memory snapshot and scans asynchronously. Consumers receive changed catalogs through persistent D-Bus subscribers. JSON frames stay below the host stream line limit; complete snapshots replace previous catalogs atomically. Plugin-local state connects entries within each plugin; it is not a cross-plugin transport. Launchpad retains its layout and usage ownership. Taskbar builds compact identity indexes incrementally, caches hits and misses until catalog replacement, and launches resolved entries with `gio` or `gtk-launch` argument arrays.

Taskbar window and workspace events use `noctalia.compositor.subscribe`; compositor actions use `noctalia.umbriel.action`. The host owns connection recovery. Pins belong to the Taskbar service and persist in its plugin data directory.

`better-taskbar/appearance.luau` isolates presentation from window grouping, actions and persistence. The `appearance_profile` setting selects a registered profile; unknown IDs use `default`. Profiles implement `geometry(config)`, `hover(config, context)` and `indicator(config, context)`. Geometry describes icon and tile width/height, title spacing, indicator extents/position and container radii. Hover and indicator hooks return visual node properties; event handlers remain owned by the widget. Profiles include `default`, `kde`, `windows10` and `windows11`. KDE uses full-width segmented rectangular indicators at the inward panel edge; Windows 10 uses the outward edge. These profiles ignore indicator offset and use rectangular hover surfaces. Windows 11 uses a capsule for the focused window and dots for other windows, retaining the default hover surface.

The explicit `panel_position` setting maps inward/outward to the selected top, bottom, left or right screen edge and determines strip orientation. No bar configuration inference is used. `panel_thickness` supplies the edge profiles' cross-axis span in widget units; it can be matched to the visible bar, accounting for scaling and capsule padding. Default and Windows 11 indicators use offsets in [-1.5, 1.5] with the original displacement formula; positive offsets point toward the screen edge. The fixed edge profiles ignore this offset.

The two consumer copies of `dbus-client.py` are identical deployment assets. Changes to their D-Bus framing or recovery protocol must update both copies. Isolated D-Bus integration tests run through `dbus-run-session`, without the desktop session bus or installed application data.
