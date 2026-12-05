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

`bar-context.luau` resolves the hosting bar from the effective `bar` and `widget` configuration, including aliases, capsule groups and matching output overrides. Candidates compare effective plugin settings, including manifest defaults. Equivalent geometry can be used without inventing a unique instance identity. Differing candidates require a binding choice; the widget opens a dynamic picker populated from the actual enabled candidates. Applying a choice merges `bar_binding` and `bar_name` into the selected widget configuration through the host's `config-set` command. A `visible_when` setting exposes the manual bar name only in manual binding mode. Widget names reused on multiple bars share that binding; independent bindings require separate aliases.

Bar direction, thickness and effective content scale follow the resolved configuration. Host-logical bar or capsule cross-size is divided by `bar.scale × widget.scale` before use in the plugin tree. Indicator dimensions retain component scaling, while panel edges and one-logical-pixel margins are converted into tree units. Hover cross-size is bounded by the available bar or capsule span so rounded ends remain inside host clipping. A full-height icon layer anchors indicator strips independently of artwork dimensions; translation compensates the host Flex layout’s floor/round operations after content scaling. Positive offsets point toward the screen edge; fixed-edge profiles ignore offsets. `icon_container_width` controls the main-axis icon slot independently of icon artwork size, with zero selecting the natural width. Public output metadata supports connector and description selectors; selectors depending on unavailable monitor identity fields cannot be reconstructed reliably.

The two consumer copies of `dbus-client.py` are identical deployment assets. Changes to their D-Bus framing or recovery protocol must update both copies. Isolated D-Bus integration tests run through `dbus-run-session`, without the desktop session bus or installed application data.
