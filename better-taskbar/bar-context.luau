--!nonstrict
-- Resolve the hosting bar from the effective config snapshot without reading
-- user files. Noctalia exposes no bar/widget instance identity to plugins.
-- Preserve ambiguity instead of binding whichever bar happens to be first.
local M = {}
local WIDGET_TYPE = "io.soloev/better-taskbar:taskbar"
local LANES = { "start", "center", "end" }

local function number(value, fallback, low, high)
  if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
    return fallback
  end
  return math.max(low, math.min(high, value))
end

local function equal(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for key, value in pairs(a) do if not equal(value, b[key]) then return false end end
  for key in pairs(b) do if a[key] == nil then return false end end
  return true
end

local function keys(value)
  local result = {}
  for key in pairs(value or {}) do
    if type(key) == "string" then table.insert(result, key) end
  end
  table.sort(result)
  return result
end

local function outputMatches(selector, output)
  if type(selector) ~= "string" or selector == "" then return false end
  if selector == output.name then return true end
  -- Host selectors search each identity field independently with whitespace
  -- boundaries (config_types.cpp::outputMatchesSelector). The public Output
  -- API provides description; accept other identity fields when available.
  for _, field in ipairs({ "description", "make", "model", "serialNumber" }) do
    local text = output[field]
    if type(text) == "string" then
      local from = 1
      while true do
        local first, last = text:find(selector, from, true)
        if not first then break end
        if (first == 1 or text:sub(first - 1, first - 1):match("%s"))
          and (last == #text or text:sub(last + 1, last + 1):match("%s")) then return true end
        from = first + 1
      end
    end
  end
  return false
end

local function resolveBar(base, output)
  local result = {}
  for key, value in pairs(base) do result[key] = value end
  local monitors = base.monitor
  if type(monitors) ~= "table" then return result end
  local ordered = {}
  if #monitors > 0 then
    for _, value in ipairs(monitors) do table.insert(ordered, { value = value }) end
  else
    for _, key in ipairs(keys(monitors)) do table.insert(ordered, { name = key, value = monitors[key] }) end
  end
  for _, entry in ipairs(ordered) do
    local override = entry.value
    if type(override) == "table" and outputMatches(override.match or entry.name, output) then
      for key, value in pairs(override) do result[key] = value end
      break -- ConfigService::resolveForOutput uses first match, not a merge of all matches.
    end
  end
  return result
end

local function capsule(bar, widget, group, thickness)
  local spec = {
    enabled = widget.capsule == nil and bar.capsule == true or widget.capsule == true,
    padding = number(widget.capsule_padding, number(bar.capsule_padding, 6, 0, 48), 0, 48),
    radius = widget.capsule_radius or bar.capsule_radius,
    borderWidth = number(widget.capsule_border_width, number(bar.capsule_border_width, 1, 0, 8), 0, 8),
    opacity = number(widget.capsule_opacity, number(bar.capsule_opacity, 1, 0, 1), 0, 1),
    fill = widget.capsule_fill or bar.capsule_fill or "surface_container",
    border = widget.capsule_border,
    foreground = widget.capsule_foreground or bar.capsule_foreground,
    hoverHighlight = bar.hover_highlight ~= false,
    thickness = number(bar.capsule_thickness, 0.76, 0.1, 1),
  }
  if widget.capsule_border == nil then spec.border = bar.capsule_border end
  if group then
    -- Group style replaces member capsule overrides. Auto group radius alone
    -- inherits bar radius; padding defaults to 6, not the bar's padding.
    spec.enabled, spec.group = true, group.id
    spec.padding = number(group.padding, 6, 0, 48)
    spec.radius = group.radius or bar.capsule_radius
    spec.borderWidth = number(group.border_width, 1, 0, 8)
    spec.opacity = number(group.opacity, 1, 0, 1)
    spec.fill, spec.border, spec.foreground = group.fill or "surface_container", group.border, group.foreground
  end
  if spec.radius ~= nil then spec.radius = number(spec.radius, 0, 0, 80) end
  if spec.border == "" then spec.border = nil end
  spec.crossSize = math.max(1, math.floor(thickness * spec.thickness + 0.5))
  return spec
end

-- Keep in sync with widget.setting defaults in plugin.toml. An explicitly
-- written default is not evidence of widget identity: an omitted value has
-- exactly the same effective value. Host common settings (notably scale) are
-- absent from getConfig and cannot disambiguate otherwise identical aliases.
local DEFAULTS = {
  appearance_profile = "default", bar_binding = "auto", bar_name = "", icon_container_width = 0, indicator_thickness = 3,
  show_all_outputs = false, only_active_workspace = false, show_running = true,
  icon_scale = 1, item_spacing = 4, pinned_opacity = 0.5, show_active_indicator = true,
  active_indicator_color = "primary", window_indicator_color = "on_surface_variant",
  window_indicator_opacity = 1, indicator_position = 1, middle_click = "close",
  active_opacity = 1, inactive_opacity = 1, show_window_title = false,
  window_title_max_width = 100, taskbar_max_width = 8192, group_by_workspace = false,
  hidden_workspaces = {}, hide_empty_workspaces = false, group_single_icon_per_app = false,
  workspace_group_content = "icons", workspace_group_capsule = true,
  workspace_group_active_border_color = "primary", workspace_group_inactive_border_color = "outline_variant",
  show_workspace_label = true, minimal = false, focused_color = "primary",
  occupied_color = "secondary", empty_color = "secondary", urgent_color = "error",
}

local function signature(widget)
  for key, default in pairs(DEFAULTS) do
    local value = widget[key]
    if value == nil then value = default end
    local current = noctalia.getConfig(key)
    if current ~= nil and not equal(value, current) then return false end
  end
  return true
end

-- options: outputName, optional barName override. `vertical` is advisory:
-- barWidget.isVertical derives from allocated aspect ratio, not bar position.
function M.resolve(options)
  options = options or {}
  local fallback = { valid = false, ambiguous = false, reason = "not_found", candidates = {},
    position = "bottom", vertical = false, thickness = 34, contentScale = 1,
    capsule = { enabled = false, padding = 6, thickness = 0.76, crossSize = 26 } }
  local bars = noctalia.getSetting("bar")
  local widgets = noctalia.getSetting("widget")
  if type(bars) ~= "table" then return fallback end
  widgets = type(widgets) == "table" and widgets or {}
  local output = { name = options.outputName or "" }
  if type(noctalia.outputs) == "function" then
    for _, value in ipairs(noctalia.outputs() or {}) do
      if value.name == output.name then output = value; break end
    end
  end
  local order, seen = {}, {}
  for _, name in ipairs(type(bars.order) == "table" and bars.order or {}) do
    if type(name) == "string" and not seen[name] then order[#order + 1], seen[name] = name, true end
  end
  for _, name in ipairs(keys(bars)) do if name ~= "order" and not seen[name] then order[#order + 1] = name end end
  for _, name in ipairs(order) do
    local base = bars[name]
    if type(base) == "table" and (not options.barName or options.barName == "" or options.barName == name) then
      local bar = resolveBar(base, output)
      if bar.enabled ~= false then
        local groups = {}
        for _, group in ipairs(type(bar.capsule_group) == "table" and bar.capsule_group or {}) do
          if type(group) == "table" and type(group.id) == "string" then groups[group.id] = group end
        end
        local function add(ref, lane, group)
          if type(ref) ~= "string" then return end
          local widget = type(widgets[ref]) == "table" and widgets[ref] or {}
          if (widget.type or ref) ~= WIDGET_TYPE or widget.enabled == false then return end
          if not options.ignoreSignatures and not signature(widget) then return end
          local position = bar.position or "top"
          if position ~= "top" and position ~= "bottom" and position ~= "left" and position ~= "right" then return end
          local thickness = number(bar.thickness, 34, 10, 300)
          local scale = number(bar.scale, 1, 0.5, 4) * number(widget.scale, 1, 0.2, 2.5)
          local candidate = { valid = true, ambiguous = false, barName = name, widgetName = ref,
            position = position, vertical = position == "left" or position == "right", lane = lane,
            thickness = thickness, contentScale = scale, capsule = capsule(bar, widget, group, thickness) }
          candidate.orientationMismatch = type(options.vertical) == "boolean" and options.vertical ~= candidate.vertical
          table.insert(fallback.candidates, candidate)
        end
        for _, lane in ipairs(LANES) do
          for _, ref in ipairs(type(bar[lane]) == "table" and bar[lane] or {}) do
            if type(ref) == "string" and ref:sub(1, 6) == "group:" then
              local group = groups[ref:sub(7)]
              if group and group.enabled ~= false then
                for _, member in ipairs(type(group.members) == "table" and group.members or {}) do add(member, lane, group) end
              end
            else add(ref, lane) end
          end
        end
      end
    end
  end
  if #fallback.candidates == 0 then return fallback end
  local first = {}
  for key, value in pairs(fallback.candidates[1]) do first[key] = value end
  if #fallback.candidates == 1 then first.candidates = fallback.candidates; return first end
  -- Equivalent geometry is safe to use, but do not invent a unique identity.
  for index = 2, #fallback.candidates do
    local other = fallback.candidates[index]
    if first.position ~= other.position or first.thickness ~= other.thickness
      or first.contentScale ~= other.contentScale or not equal(first.capsule, other.capsule) then
      fallback.ambiguous, fallback.reason = true, "ambiguous"
      return fallback
    end
  end
  local sameBar, sameWidget = first.barName, first.widgetName
  for _, value in ipairs(fallback.candidates) do
    if value.barName ~= sameBar then sameBar = nil end
    if value.widgetName ~= sameWidget then sameWidget = nil end
  end
  first.barName, first.widgetName, first.equivalent = sameBar, sameWidget, true
  first.candidates = fallback.candidates
  return first
end

function M.candidates(outputName)
  return M.resolve({ outputName = outputName, ignoreSignatures = true }).candidates
end

return M
