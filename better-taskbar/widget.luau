--!nonstrict
-- Better Taskbar bar widget - pinned apps and running windows, the built-in
-- taskbar's job with the plugin API's declarative UI.
--
-- The service owns the Umbriel event stream and the pin list; this script is a
-- pure view. A tile is icon + active dot. Left-click focuses (or launches a
-- pinned app that is not running), middle-click closes, right-click opens the
-- window menu for the tile under the pointer.

local STATE_KEY = "better-taskbar.state"
local REQUEST_KEY = "better-taskbar.request"
local MENU_KEY = "better-taskbar.menu"
local PANEL_ID = "io.soloev/better-taskbar:menu"
local appearances = require("./appearance.luau")
local barContexts = require("./bar-context.luau")

local snapshot = noctalia.state.get(STATE_KEY)
local hovered = nil
local hoverTargets = {}
local iconCache = {}
local cycleCursor = {}
-- lowercased window app id -> desktop entry published by the service
local appIndex = {}

local C = {}
local appearance, geometry, barContext
local renderGrouped = false
-- Replace only indicator controls on configuration changes. App/icon controls
-- retain their identity and cached textures.
local indicatorRevision = 0

local function readConfig()
  local function bool(key, fallback)
    local value = noctalia.getConfig(key)
    if type(value) == "boolean" then
      return value
    end
    return fallback
  end
  local function number(key, fallback)
    local value = noctalia.getConfig(key)
    if type(value) == "number" then
      return value
    end
    return fallback
  end
  local function text(key, fallback)
    local value = noctalia.getConfig(key)
    if type(value) == "string" and value ~= "" then
      return value
    end
    return fallback
  end
  local function list(key)
    local value = noctalia.getConfig(key)
    if type(value) == "table" then
      return value
    end
    return {}
  end

  C = {
    appearanceProfile = text("appearance_profile", "default"),
    barBinding = text("bar_binding", "auto"),
    barName = text("bar_name", ""),
    iconContainerWidth = math.max(0, math.min(96, number("icon_container_width", 0))),
    indicatorThickness = math.max(0, math.min(6, number("indicator_thickness", 3))),
    showAllOutputs = bool("show_all_outputs", false),
    onlyActiveWorkspace = bool("only_active_workspace", false),
    showRunning = bool("show_running", true),
    iconScale = number("icon_scale", 1.0),
    itemSpacing = math.floor(number("item_spacing", 4)),
    pinnedOpacity = number("pinned_opacity", 0.5),
    showActiveIndicator = bool("show_active_indicator", true),
    activeIndicatorColor = text("active_indicator_color", "primary"),
    windowIndicatorColor = text("window_indicator_color", "on_surface_variant"),
    windowIndicatorOpacity = number("window_indicator_opacity", 1.0),
    indicatorPosition = number("indicator_position", 1.0),
    middleClick = text("middle_click", "close"),
    activeOpacity = number("active_opacity", 1.0),
    inactiveOpacity = number("inactive_opacity", 1.0),
    showWindowTitle = bool("show_window_title", false),
    windowTitleMaxWidth = math.floor(number("window_title_max_width", 100)),
    taskbarMaxWidth = math.floor(number("taskbar_max_width", 8192)),
    groupByWorkspace = bool("group_by_workspace", false),
    hiddenWorkspaces = list("hidden_workspaces"),
    hideEmptyWorkspaces = bool("hide_empty_workspaces", false),
    groupSingleIconPerApp = bool("group_single_icon_per_app", false),
    workspaceGroupContent = text("workspace_group_content", "icons"),
    workspaceGroupCapsule = bool("workspace_group_capsule", true),
    workspaceGroupActiveBorderColor = text("workspace_group_active_border_color", "primary"),
    workspaceGroupInactiveBorderColor = text("workspace_group_inactive_border_color", "outline_variant"),
    showWorkspaceLabel = bool("show_workspace_label", true),
    minimal = bool("minimal", false),
    focusedColor = text("focused_color", "primary"),
    occupiedColor = text("occupied_color", "secondary"),
    emptyColor = text("empty_color", "secondary"),
    urgentColor = text("urgent_color", "error"),
    configuredPins = list("pinned"),
  }
  barContext = barContexts.resolve({
    outputName = barWidget.outputName(),
    barName = C.barBinding == "manual" and C.barName or "",
  })
  C.panelPosition = barContext.position
  C.contentScale = barContext.contentScale
  -- Host thickness is independent of component scale. Convert to the tree's
  -- units before positioning anything against the available bar/capsule edge.
  local cross = barContext.capsule.enabled and barContext.capsule.crossSize or barContext.thickness
  C.panelThickness = cross / C.contentScale
  C.radiusScale = math.max(0, math.min(2, tonumber(noctalia.getSetting("shell.corner_radius_scale")) or 1))
  C.uiScale = math.max(0.1, tonumber(noctalia.getSetting("accessibility.ui_scale")) or 1)
  C.buttonBorder = noctalia.getSetting("shell.button_borders") ~= false and 1 / C.contentScale or 0
  C.cardBorder = noctalia.getSetting("shell.card_borders") ~= false and 1 / C.contentScale or 0
  appearance = appearances.resolve(C.appearanceProfile)
  geometry = appearance.geometry(C)
end

local function panelVertical()
  return C.panelPosition == "left" or C.panelPosition == "right"
end

local function iconSize()
  return math.max(geometry.iconWidth, geometry.iconHeight)
end

local function dotSize()
  return geometry.indicatorHeight
end

-- Profiles declare the hit-target width separately from the icon dimensions.
local function tileSize()
  return geometry.tileWidth
end

-- Positive offset points toward the screen edge. Its original displacement
-- formula is retained; extending the clamp does not rescale existing values.
local function indicatorCrossPosition(cross, thickness)
  local outward = (C.panelPosition == "top" or C.panelPosition == "left") and -1 or 1
  if geometry.indicatorEdge ~= nil then
    local sign = geometry.indicatorEdge == "inner" and -outward or outward
    return cross / 2 + sign * (C.panelThickness / 2 - thickness / 2) - thickness / 2
  end
  local p = math.max(-1.5, math.min(1.5, geometry.indicatorPosition or 1))
  -- An overflow-count label may make the strip taller than its marks. Keep
  -- the displacement based on the mark size, as in the original formula.
  return cross / 2 + outward * p * (C.panelThickness / 2 - geometry.indicatorHeight / 2 - 1 / C.contentScale) - thickness / 2
end

local function lower(value)
  if type(value) ~= "string" then
    return ""
  end
  return string.lower(value)
end

local function stripDesktopId(value)
  local id = lower(value)
  if string.sub(id, -8) == ".desktop" then
    return string.sub(id, 1, -9)
  end
  return id
end

-- The desktop id a window's class name resolves to, when the service found one.
local function resolvedDesktopId(appId)
  local info = appIndex[lower(appId)]
  if type(info) == "table" and type(info.id) == "string" and info.id ~= "" then
    return stripDesktopId(info.id)
  end
  return nil
end

-- A pin stores a desktop id; a window reports a class name. They match when the
-- raw values agree or when both resolve to the same desktop entry (QQ reports
-- "QQ" while its entry is com.qq.QQ).
local function appMatches(windowAppId, pin)
  local app = lower(windowAppId)
  local want = stripDesktopId(pin)
  if app == "" or want == "" then
    return false
  end
  if stripDesktopId(app) == want then
    return true
  end
  local windowDesktop = resolvedDesktopId(windowAppId)
  if windowDesktop ~= nil and windowDesktop == want then
    return true
  end
  -- The pin may be a raw class name while the window reports the desktop id.
  local pinDesktop = resolvedDesktopId(pin)
  return pinDesktop ~= nil and pinDesktop == stripDesktopId(app)
end

-- Stable grouping key: the desktop id when known, so two class names for the
-- same app merge like the built-in taskbar.
local function groupKey(appId)
  local desktop = resolvedDesktopId(appId)
  if desktop ~= nil then
    return desktop
  end
  local key = lower(appId)
  if key ~= "" then
    return key
  end
  return nil
end

-- Display name from the desktop entry, falling back to the raw id.
local function appLabel(appId)
  local info = appIndex[lower(appId)]
  if type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
    return info.name
  end
  return appId
end

local function iconPath(appId)
  if type(appId) ~= "string" or appId == "" then
    return nil
  end
  local key = appId .. "@" .. tostring(iconSize())
  local cached = iconCache[key]
  if cached ~= nil then
    if cached == false then
      return nil
    end
    return cached
  end
  local path = noctalia.appIconPath(appId, math.floor(iconSize() * 2))
  if type(path) == "string" and path ~= "" then
    iconCache[key] = path
    return path
  end
  iconCache[key] = false
  return nil
end

local function sendRequest(request)
  noctalia.state.set(REQUEST_KEY, { request = request })
end

local function sendEnvelope(envelope)
  noctalia.state.set(REQUEST_KEY, envelope)
end

local function windowTitle(window)
  if type(window.title) == "string" and window.title ~= "" then
    return window.title
  end
  if type(window.app_id) == "string" and window.app_id ~= "" then
    return window.app_id
  end
  return noctalia.tr("tooltip.window")
end

local function minimizedCount(windows)
  local count = 0
  for _, window in ipairs(windows) do
    if window.minimized == true then
      count = count + 1
    end
  end
  return count
end

local function tileTooltip(tile)
  local windows = tile.windows
  if #windows == 0 then
    local label = tile.label or tile.appId
    if tile.pinned then
      return label .. "\n" .. noctalia.tr("tooltip.pinned_not_running")
    end
    return label
  end
  local text = windowTitle(windows[1])
  if #windows > 1 then
    text = text .. "\n" .. noctalia.tr("tooltip.windows", { count = #windows })
  end
  local minimized = minimizedCount(windows)
  if minimized > 0 then
    text = text .. "\n" .. noctalia.tr("tooltip.minimized", { count = minimized })
  end
  return text
end

local function activateWindow(window, allowMinimize)
  if type(window.id) ~= "string" or window.id == "" then
    return
  end
  if allowMinimize and window.active == true and window.minimizable == true then
    sendRequest({ action = "window-minimize", window = window.id })
    return
  end
  sendRequest({ action = "window-focus", window = window.id })
end

local function launchApp(appId)
  if type(appId) ~= "string" or appId == "" then
    return
  end
  -- The service resolves the desktop entry and starts it; it also reports
  -- failures, so the widget stays a view.
  sendEnvelope({ kind = "launch", app_id = appId })
end

local function activateTile(tile)
  if #tile.windows == 0 then
    if tile.pinned then
      launchApp(tile.appId)
    end
    return
  end
  if #tile.windows == 1 then
    -- Single window: click focuses, clicking again minimizes (native behavior).
    activateWindow(tile.windows[1], true)
    return
  end
  -- Multiple windows: switch straight to the next window, skipping the
  -- minimize attempt (focusing a minimized window restores it). If the
  -- cursor lands on the already-focused window, step past it so every
  -- click visibly switches.
  local count = #tile.windows
  local cursor = cycleCursor[tile.key]
  if type(cursor) ~= "number" or cursor < 1 or cursor > count then
    cursor = 1
  end
  local target = tile.windows[cursor]
  if target.active == true then
    cursor = (cursor % count) + 1
    target = tile.windows[cursor]
  end
  cycleCursor[tile.key] = (cursor % count) + 1
  activateWindow(target, false)
end

local function switchWorkspace(workspace)
  local target = workspace.index
  if workspace.named == true and type(workspace.name) == "string" and workspace.name ~= "" then
    target = workspace.name
  end
  sendRequest({
    action = "workspace-switch",
    workspace = target,
    output = workspace.output,
  })
end

-- Workspace dot-only mode has no icon tile or edge indicator strip.
local function makeDot(fill, window)
  return ui.box({ width = dotSize(), height = dotSize(), radius = dotSize() / 2, fill = fill })
end

-- Apply an opacity to a UiColor: palette roles take the "role/alpha" form,
-- hex colors gain an alpha byte ("#rrggbb" -> "#rrggbbaa").
local function withAlpha(color, opacity)
  if type(color) ~= "string" or color == "" or opacity == nil or opacity >= 0.999 then
    return color
  end
  local alpha = math.floor(opacity * 255 + 0.5)
  if alpha >= 255 then
    return color
  end
  if string.sub(color, 1, 1) == "#" then
    local hex = string.sub(color, 2)
    if #hex == 3 or #hex == 6 then
      return "#" .. hex .. string.format("%02x", alpha)
    end
    if #hex == 8 then
      return "#" .. string.sub(hex, 1, 6) .. string.format("%02x", alpha)
    end
    return color
  end
  local slash = string.find(color, "/", 1, true)
  local base = slash ~= nil and string.sub(color, 1, slash - 1) or color
  return string.format("%s/%.2f", base, opacity)
end

local function makeTile(tile, showTitles, titleWidth)
  local key = tile.key
  local isVertical = panelVertical()
  local ts = tileSize()
  local tileWidth = isVertical and geometry.tileHeight or ts
  local tileHeight = isVertical and ts or geometry.tileHeight
  local availableCross = math.max(1, C.panelThickness - (renderGrouped and 4 or 0))
  if isVertical then
    tileWidth = geometry.edgeHover and availableCross or math.min(tileWidth, availableCross)
  else
    tileHeight = geometry.edgeHover and availableCross or math.min(tileHeight, availableCross)
  end
  local fullWidth = showTitles and tileWidth + geometry.titleGap + titleWidth or tileWidth

  local children = {}
  local path = iconPath(tile.appId)
  if path ~= nil then
    table.insert(children, ui.image({
      path = path,
      width = geometry.iconWidth,
      height = geometry.iconHeight,
      fit = "contain",
    }))
  else
    local fallback = ui.glyph({
      name = "app-window",
      size = math.min(geometry.iconWidth, geometry.iconHeight),
      color = "on_surface",
    })
    if geometry.iconWidth ~= geometry.iconHeight then
      fallback = ui.row({ width = geometry.iconWidth, height = geometry.iconHeight,
        align = "center", justify = "center" }, { fallback })
    end
    table.insert(children, fallback)
  end

  local indicatorChildren = {}
  local winCount = #tile.windows
  local limit = math.min(winCount, geometry.indicatorLimit)
  local main = isVertical and tileHeight or fullWidth
  local gap = geometry.indicatorGap
  if geometry.fullWidthIndicators and limit > 1 then
    gap = math.min(gap, main / (limit * 2))
  end
  local segment = geometry.fullWidthIndicators and (main - gap * math.max(0, limit - 1)) / math.max(1, limit)
    or geometry.indicatorWidth
  local stripWidth, stripHeight = 0, 0
  for i = 1, limit do
    local window = tile.windows[i]
    local fill = withAlpha(C.windowIndicatorColor, C.windowIndicatorOpacity)
    if window.active == true and C.showActiveIndicator then fill = C.activeIndicatorColor end
    local props = appearance.indicator(C, {
      width = segment, height = geometry.indicatorHeight, fill = fill,
      window = window, vertical = isVertical,
    })
    if isVertical then props.width, props.height = props.height, props.width end
    local along = isVertical and props.height or props.width
    local across = isVertical and props.width or props.height
    stripWidth = stripWidth + along + (i > 1 and gap or 0)
    stripHeight = math.max(stripHeight, across)
    props.key = "indicator-" .. tostring(window.id) .. ":" .. tostring(props.width)
      .. ":" .. tostring(props.height) .. ":" .. tostring(props.radius)
    table.insert(indicatorChildren, ui.box(props))
  end
  if winCount > limit then
    local text = "+" .. tostring(winCount - limit)
    -- A fixed label slot makes the rotated strip's extents predictable.
    local label = ui.row({ width = 12, height = 10, align = "center", justify = "center" }, {
      ui.label({ text = text, fontSize = 8, color = withAlpha(C.windowIndicatorColor, C.windowIndicatorOpacity) }),
    })
    table.insert(indicatorChildren, label)
    stripWidth = stripWidth + gap + (isVertical and 10 or 12)
    stripHeight = math.max(stripHeight, isVertical and 12 or 10)
  end

  -- A fixed full-height icon layer anchors the indicator independently of
  -- fractional artwork sizes. The host may center/crop a large icon, but the
  -- hover surface and indicator origin retain the available capsule extent.
  local stackChildren = {
    ui.box({ width = 1, height = 0, fill = "#00000000" }),
    ui.row({ key = "icon-layer", width = tileWidth, height = tileHeight,
      align = "center", justify = "center" }, { children[1] }),
  }
  if #indicatorChildren > 0 then
    local width = isVertical and stripHeight or stripWidth
    local height = isVertical and stripWidth or stripHeight
    local indicatorSpan = geometry.fullWidthIndicators and fullWidth or tileWidth
    local x = isVertical and indicatorCrossPosition(tileWidth, width) or (indicatorSpan - width) / 2
    local y = isVertical and (tileHeight - height) / 2 or indicatorCrossPosition(tileHeight, height)
    local strip = isVertical and ui.column or ui.row
    table.insert(stackChildren, strip({
      key = "indicators:" .. tostring(indicatorRevision) .. ":" .. C.appearanceProfile
        .. ":" .. C.panelPosition .. ":" .. tostring(C.contentScale)
        .. ":" .. tostring(width) .. ":" .. tostring(height)
        .. ":" .. tostring(x) .. ":" .. tostring(y),
      width = width, height = height, gap = gap,
      align = "center", justify = "center",
      -- Flex centers with floor() on the cross axis and arranges children
      -- with round() on the main axis, AFTER applying contentScale. Undo
      -- those actual origins instead of the unrounded nominal dimensions.
      translateX = x - math.floor((tileWidth - width) * C.contentScale / 2) / C.contentScale,
      translateY = y - math.floor(tileHeight * C.contentScale + 0.5) / C.contentScale,
    }, indicatorChildren))
  end
  local iconStack = ui.column({
    width = tileWidth, height = tileHeight, gap = 0,
    align = "center", justify = "start",
  }, stackChildren)

  local rowChildren = { iconStack }
  if showTitles then
    local title = tile.label or tile.appId or ""
    if #tile.windows > 0 then
      title = windowTitle(tile.windows[1])
    end
    table.insert(rowChildren, ui.row({
      width = titleWidth,
      height = tileHeight,
      align = "center",
      justify = "start",
    }, {
      ui.label({
        text = title,
        fontSize = 11,
        maxWidth = titleWidth,
        maxLines = 1,
        color = tile.active and "on_surface" or "on_surface_variant",
      }),
    }))
  end

  local opacity = tile.active and C.activeOpacity or C.inactiveOpacity
  if tile.pinned and not tile.running then
    opacity = opacity * C.pinnedOpacity
  end

  hoverTargets[key] = {
    key = key,
    app_id = tile.appId,
    pinned = tile.pinned == true,
    running = tile.running == true,
    heading = #tile.windows > 0 and windowTitle(tile.windows[1]) or (tile.label or tile.appId),
    window_count = #tile.windows,
    windows = {},
    pin_index = tile.pinIndex,
  }
  for _, window in ipairs(tile.windows) do
    table.insert(hoverTargets[key].windows, {
      id = window.id,
      title = windowTitle(window),
      minimized = window.minimized == true,
      minimizable = window.minimizable == true,
      active = window.active == true,
    })
  end

  -- Icon-only tiles stay square; titles get their own width and spacing.
  -- Always set fill (even transparent)
  -- so the reconciler clears it on leave.
  local isHovered = hovered == key
  local props = appearance.hover(C, {
    width = fullWidth,
    height = tileHeight, hovered = isHovered, tile = tile, vertical = isVertical,
  })
  local behavior = {
    key = key,
    gap = showTitles and geometry.titleGap or 0,
    align = "center",
    justify = "center",
    opacity = opacity,
    onClick = function()
      activateTile(tile)
    end,
    onHover = "onTileHover",
    tooltip = tileTooltip(tile),
  }
  for name, value in pairs(behavior) do props[name] = value end
  return ui.row(props, rowChildren)
end

local function isWorkspaceHidden(workspace)
  for _, name in ipairs(C.hiddenWorkspaces) do
    if name == workspace.name or name == workspace.id or tostring(workspace.index) == name then
      return true
    end
  end
  return false
end

local function workspaceLabel(workspace)
  if workspace.named == true and type(workspace.name) == "string" and workspace.name ~= "" then
    return workspace.name
  end
  return tostring(workspace.index)
end

local function workspaceStyle(workspace, occupied)
  if workspace.urgent == true then
    return C.urgentColor, "on_error"
  end
  if workspace.focused == true then
    return C.focusedColor, "on_primary"
  end
  if workspace.occupied == true or occupied then
    return C.occupiedColor, "on_secondary"
  end
  return C.emptyColor, "on_secondary"
end

local function workspaceActive(ws, workspacesById)
  local value = workspacesById[ws.workspace]
  if value == nil then
    return true
  end
  return value.active == true
end

local function buildRenderModel()
  appIndex = type(snapshot.apps) == "table" and snapshot.apps or {}
  local windows = snapshot.windows or {}
  local workspaces = snapshot.workspaces or {}
  local output = barWidget.outputName()

  local workspacesById = {}
  for _, workspace in ipairs(workspaces) do
    workspacesById[workspace.id] = workspace
  end

  local function outputMatches(name)
    if C.showAllOutputs then
      return true
    end
    if type(output) ~= "string" or output == "" then
      return true
    end
    return name == output
  end

  local filtered = {}
  for _, window in ipairs(windows) do
    if outputMatches(window.output) then
      local workspace = workspacesById[window.workspace]
      local keep = true
      if C.onlyActiveWorkspace and workspace ~= nil and workspace.active ~= true then
        keep = false
      end
      if workspace ~= nil and isWorkspaceHidden(workspace) and workspace.active ~= true then
        keep = false
      end
      if keep then
        table.insert(filtered, window)
      end
    end
  end

  local pins = nil
  if type(snapshot.pins) == "table" then
    pins = snapshot.pins
  else
    pins = C.configuredPins
  end

  local model = {
    windows = filtered,
    workspaces = {},
    workspacesById = workspacesById,
    output = output,
    pins = pins,
  }

  for _, workspace in ipairs(workspaces) do
    if outputMatches(workspace.output) then
      if not C.onlyActiveWorkspace or workspace.active == true then
        if not isWorkspaceHidden(workspace) or workspace.active == true then
          table.insert(model.workspaces, workspace)
        end
      end
    end
  end

  return model
end

local function buildFlatTiles(model)
  local tiles = {}
  local used = {}
  local pins = model.pins or {}

  for pinIdx, pin in ipairs(pins) do
    local matching = {}
    for index, window in ipairs(model.windows) do
      if not used[index] and appMatches(window.app_id, pin) then
        table.insert(matching, window)
        used[index] = true
      end
    end
    local active = false
    for _, window in ipairs(matching) do
      if window.active == true then
        active = true
        break
      end
    end
    table.insert(tiles, {
      key = "pin:" .. pin,
      appId = pin,
      label = appLabel(pin),
      windows = matching,
      pinned = true,
      running = #matching > 0,
      active = active,
      pinIndex = pinIdx,
    })
  end

  if C.showRunning then
    -- Group non-pinned windows by desktop entry for merged tiles, then sort
    -- by stable key so focus changes never reorder tiles.
    local byApp = {}
    local appOrder = {}
    for index, window in ipairs(model.windows) do
      if not used[index] then
        local appKey = groupKey(window.app_id) or window.id
        if byApp[appKey] == nil then
          byApp[appKey] = {
            key = "app:" .. appKey,
            appId = window.app_id,
            label = appLabel(window.app_id),
            windows = {},
            pinned = false,
            running = true,
            active = false,
            pinIndex = 0,
          }
          table.insert(appOrder, appKey)
        end
        table.insert(byApp[appKey].windows, window)
        if window.active == true then
          byApp[appKey].active = true
        end
      end
    end
    table.sort(appOrder)
    for _, appKey in ipairs(appOrder) do
      table.insert(tiles, byApp[appKey])
    end
  end

  return tiles
end

local function buildGroupedTiles(model)
  local groups = {}
  for _, workspace in ipairs(model.workspaces) do
    local wsWindows = {}
    for _, window in ipairs(model.windows) do
      if window.workspace == workspace.id then
        table.insert(wsWindows, window)
      end
    end
    if #wsWindows > 0 or not C.hideEmptyWorkspaces then
      table.insert(groups, {
        workspace = workspace,
        windows = wsWindows,
      })
    end
  end
  return groups
end

local function groupWindowsByApp(windows, prefix)
  local order = {}
  local groups = {}
  for _, window in ipairs(windows) do
    local key = groupKey(window.app_id) or window.id
    if groups[key] == nil then
      groups[key] = {
        key = prefix .. ":" .. key,
        appId = window.app_id,
        label = appLabel(window.app_id),
        windows = {},
        pinned = false,
        running = true,
        active = false,
        pinIndex = 0,
      }
      table.insert(order, key)
    end
    table.insert(groups[key].windows, window)
    if window.active == true then
      groups[key].active = true
    end
  end
  local out = {}
  for _, key in ipairs(order) do
    table.insert(out, groups[key])
  end
  return out
end

local function makeWorkspaceLabel(workspace, occupied)
  local fill, textColor = workspaceStyle(workspace, occupied)
  local label = workspaceLabel(workspace)
  local props = {
    key = "ws:" .. tostring(workspace.id),
    paddingH = 5,
    paddingV = 1,
    radius = geometry.workspaceRadius,
    border = "outline_variant", borderWidth = C.buttonBorder,
    align = "center",
    onClick = function()
      switchWorkspace(workspace)
    end,
    tooltip = workspaceLabel(workspace),
  }
  local labelColor = textColor
  if C.minimal then
    labelColor = fill
  else
    props.fill = fill
  end
  return ui.row(props, {
    ui.label({
      text = label,
      fontSize = 10,
      fontWeight = "bold",
      color = labelColor,
    }),
  })
end

local function makeWorkspaceContent(group)
  local workspace = group.workspace
  local windows = group.windows
  local nodes = {}

  if C.workspaceGroupContent == "count" then
    table.insert(nodes, ui.row({
      key = "wscount:" .. tostring(workspace.id),
      paddingH = 7,
      paddingV = 2,
      radius = geometry.workspaceRadius,
      border = "outline_variant", borderWidth = C.buttonBorder,
      fill = "surface_container/0.35",
      onClick = function()
        switchWorkspace(workspace)
      end,
      tooltip = noctalia.tr("tooltip.workspace_windows", { count = #windows }),
    }, {
      ui.label({
        text = tostring(#windows),
        fontSize = 10,
        fontWeight = "bold",
      }),
    }))
    return nodes
  end

  if C.workspaceGroupContent == "dots" then
    local dots = {}
    local limit = math.min(#windows, 5)
    for index = 1, limit do
      local window = windows[index]
      local fill = "on_surface_variant"
      if window.minimized == true then
        fill = "outline_variant"
      end
      if window.active == true and C.showActiveIndicator then
        fill = C.activeIndicatorColor
      end
      table.insert(dots, makeDot(fill, window))
    end
    if #windows > limit then
      table.insert(dots, ui.label({
        text = "+" .. tostring(#windows - limit),
        fontSize = 9,
        color = "on_surface_variant",
      }))
    end
    table.insert(nodes, ui.row({
      key = "wsdots:" .. tostring(workspace.id),
      gap = 2,
      paddingH = 4,
      paddingV = 3,
      radius = geometry.workspaceRadius,
      border = "outline_variant", borderWidth = C.buttonBorder,
      align = "center",
      onClick = function()
        switchWorkspace(workspace)
      end,
      tooltip = noctalia.tr("tooltip.workspace_windows", { count = #windows }),
    }, dots))
    return nodes
  end

  if C.groupSingleIconPerApp then
    for _, tile in ipairs(groupWindowsByApp(windows, "grp:" .. tostring(workspace.id))) do
      table.insert(nodes, makeTile(tile, false, 0))
    end
  else
    for _, window in ipairs(windows) do
      table.insert(nodes, makeTile({
        key = "win:" .. window.id,
        appId = window.app_id,
        windows = { window },
        pinned = false,
        running = true,
        active = window.active == true,
        pinIndex = 0,
      }, false, 0))
    end
  end
  return nodes
end

local function makeCapsule(group)
  local workspace = group.workspace
  local children = {}
  if C.showWorkspaceLabel then
    table.insert(children, makeWorkspaceLabel(workspace, #group.windows > 0))
  end

  local content = makeWorkspaceContent(group)
  for _, node in ipairs(content) do
    table.insert(children, node)
  end

  local isActive = workspace.active == true
  return ui.row({
    key = "capsule:" .. tostring(workspace.id),
    gap = 3,
    padding = 2,
    radius = geometry.capsuleRadius,
    align = "center",
    fill = C.workspaceGroupCapsule and "surface_container/0.4" or nil,
    border = C.workspaceGroupCapsule
        and (isActive and C.workspaceGroupActiveBorderColor or C.workspaceGroupInactiveBorderColor)
      or nil,
    borderWidth = C.workspaceGroupCapsule and C.cardBorder or 0,
    minHeight = iconSize(),
  }, children)
end

local function render()
  hoverTargets = {}

  if type(snapshot) ~= "table" then
    barWidget.setVisible(false)
    return
  end
  if snapshot.available ~= true then
    local message = type(snapshot.error) == "string" and snapshot.error or ""
    if message == "" then
      barWidget.setVisible(false)
      return
    end
    barWidget.setVisible(true)
    barWidget.render(ui.row({ gap = 4, padding = 2, align = "center", tooltip = message }, {
      ui.glyph({ name = "alert-triangle", size = 14, color = "error" }),
    }))
    return
  end
  barWidget.setVisible(true)

  if not barContext.valid then
    local candidates = barContexts.candidates(barWidget.outputName())
    local names = {}
    for _, candidate in ipairs(candidates) do
      names[#names + 1] = candidate.barName .. " / " .. candidate.widgetName
    end
    barWidget.render(ui.row({ align = "center", gap = 4 }, {
      ui.button({ glyph = "layout-bottombar", text = noctalia.tr("binding.choose"),
        tooltip = noctalia.tr("binding.unresolved") .. " " .. table.concat(names, ", "),
        onClick = function()
          noctalia.state.set("better-taskbar.bar-candidates", {
            candidates = candidates, reason = barContext.reason, outputName = barWidget.outputName(),
          })
          noctalia.togglePanel("io.soloev/better-taskbar:bar-picker")
        end }),
    }))
    return
  end

  local model = buildRenderModel()
  local isVertical = panelVertical()
  local grouped = C.groupByWorkspace and #model.workspaces > 0
  renderGrouped = grouped

  if grouped then
    local capsules = {}
    for _, group in ipairs(buildGroupedTiles(model)) do
      table.insert(capsules, makeCapsule(group))
    end
    local container = isVertical and ui.column or ui.row
    barWidget.render(container({ gap = 4, align = "center" }, capsules))
    return
  end

  local tiles = buildFlatTiles(model)
  local showTitles = C.showWindowTitle and not isVertical and #tiles > 0
  local titleWidth = 0
  if showTitles then
    local spacing = C.itemSpacing
    local budget = math.floor((C.taskbarMaxWidth - spacing * (#tiles - 1)) / #tiles)
    titleWidth = math.min(C.windowTitleMaxWidth, math.max(0, budget - tileSize() - geometry.titleGap))
    if titleWidth < 16 then
      showTitles = false
    end
  end

  local children = {}
  for _, tile in ipairs(tiles) do
    table.insert(children, makeTile(tile, showTitles, titleWidth))
  end

  local container = isVertical and ui.column or ui.row
  barWidget.render(container({
    gap = C.itemSpacing,
    align = "center",
  }, children))
end

function onTileHover(state, key)
  if state == "true" then
    hovered = key
  elseif state == "false" then
    if hovered == key then
      hovered = nil
    end
  end
  render()
end

-- Pin reorder via menu: move a pinned app one step left or right.
function onPinMove(direction)
  local target = hovered ~= nil and hoverTargets[hovered] or nil
  if target == nil or not target.pinned then
    return
  end
  sendEnvelope({ kind = "pin-move", app_id = target.app_id, direction = direction })
end

function onRightClick()
  local target = hovered ~= nil and hoverTargets[hovered] or nil
  if target == nil then
    return
  end
  noctalia.state.set(MENU_KEY, target)
  noctalia.togglePanel(PANEL_ID)
end

function onMiddleClick()
  local target = hovered ~= nil and hoverTargets[hovered] or nil
  if target == nil then
    return
  end
  -- Configurable middle-click action: launch a new instance or close (default,
  -- matching the built-in taskbar).
  if C.middleClick == "launch" then
    if type(target.app_id) == "string" and target.app_id ~= "" then
      launchApp(target.app_id)
    end
    return
  end
  local window = nil
  for _, candidate in ipairs(target.windows) do
    if candidate.active == true then
      window = candidate
      break
    end
  end
  if window == nil then
    window = target.windows[1]
  end
  if window ~= nil then
    sendRequest({ action = "window-close", window = window.id })
  end
end

function update()
  render()
end

function onConfigChanged()
  indicatorRevision = indicatorRevision + 1
  readConfig()
  render()
end

readConfig()

noctalia.state.watch(STATE_KEY, function(value)
  if type(value) == "table" then
    snapshot = value
    render()
  end
end)

snapshot = noctalia.state.get(STATE_KEY) or snapshot
render()
