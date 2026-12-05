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
    tileWidth = tile, tileHeight = tile, titleGap = 6,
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
    radius = context.height / 2 * config.radiusScale,
    fill = context.hovered and "on_surface/0.1" or "#00000000",
    border = "outline_variant", borderWidth = config.buttonBorder,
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

function M.resolve(id)
  return M.profiles[id] or default
end

return M
