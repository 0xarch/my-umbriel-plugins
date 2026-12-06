--!nonstrict
-- Appearance profiles only describe geometry and paint. Window grouping,
-- activation, menus and persistence remain owned by the widget/service.
-- Register additional profiles here; unknown/reserved IDs use default.
local M = { profiles = {} }

local default = {}

function default.geometry(config)
  local icon = 16 * config.iconScale
  local tile = math.ceil(icon + 4)
  return {
    iconWidth = icon, iconHeight = icon,
    tileWidth = math.max(tile, config.iconContainerWidth or 0), tileHeight = tile, titleGap = 6,
    indicatorWidth = 5, indicatorHeight = 5, indicatorGap = 1,
    indicatorLimit = 4, indicatorPosition = config.indicatorPosition,
    workspaceRadius = 6 * config.radiusScale,
    capsuleRadius = 8 * config.radiusScale,
  }
end

-- The hover surface is also the tile's hit target. Profiles may adjust its
-- width/height, radius, fill and border without changing event callbacks.
function default.hover(config, context)
  return {
    width = context.width, height = context.height,
    radius = math.min(context.width, context.height) / 2 * config.radiusScale,
    fill = context.hovered and "on_surface/0.1" or "#00000000",
    -- The rounded outline can intersect an edge-positioned window mark and
    -- appear as a second indicator as icon/container dimensions change.
    -- Hover is a filled surface; window state is painted only by indicators.
    borderWidth = 0,
  }
end

-- Called for each indicator with its resolved color and window state. A
-- profile can use rectangular marks or distinguish active/minimized windows.
-- Declare extents in geometry too, so indicator placement reserves that size.
function default.indicator(_config, context)
  return {
    width = context.width, height = context.height,
    radius = context.height / 2, fill = context.fill,
  }
end

M.profiles.default = default

-- Edge profiles use one rectangular segment per window across the tile's
-- main axis. The widget supplies the segment width after subtracting gaps,
-- and maps inner/outer to the physical bar edge for its output/orientation.
-- Indicator dimensions here are horizontal; the widget rotates vertical bars.
local function edgeProfile(edge)
  local profile = {}
  function profile.geometry(config)
    local geometry = default.geometry(config)
    geometry.indicatorWidth = geometry.tileWidth
    geometry.indicatorHeight = math.max(0, math.min(6, config.indicatorThickness or 3))
    geometry.indicatorGap = 2
    geometry.indicatorLimit = math.huge
    geometry.indicatorEdge = edge
    geometry.fullWidthIndicators = true
    geometry.edgeHover = true
    return geometry
  end
  function profile.hover(config, context)
    local props = default.hover(config, context)
    props.radius = 0
    props.border = "outline_variant"
    props.borderWidth = config.buttonBorder
    return props
  end
  function profile.indicator(_config, context)
    return { width = context.width, height = context.height, radius = 0, fill = context.fill }
  end
  return profile
end

M.profiles.kde = edgeProfile("inner")
M.profiles.windows10 = edgeProfile("outer")

local windows11 = {}
function windows11.geometry(config)
  local geometry = default.geometry(config)
  -- Six logical pixels of additional hover padding on each side.
  local extent = math.ceil(16 * config.iconScale + 4) + 12
  geometry.tileWidth = math.max(extent, config.iconContainerWidth or 0)
  geometry.tileHeight = extent
  geometry.indicatorWidth = 8
  geometry.indicatorHeight = 3
  geometry.inactiveIndicatorWidth = 3
  geometry.inactiveIndicatorHeight = 3
  geometry.indicatorGap = 2
  geometry.variableIndicators = true
  return geometry
end
function windows11.hover(config, context)
  local props = default.hover(config, context)
  props.radius = 6 * config.radiusScale
  return props
end
function windows11.indicator(_config, context)
  local active = context.window ~= nil and context.window.active == true
  return {
    width = active and 8 or 3, height = 3, radius = 1.5,
    fill = context.fill,
  }
end
M.profiles.windows11 = windows11

function M.resolve(id)
  return M.profiles[id] or default
end

return M
