"""Complete Rainbow role and terminal-color derivation at standard contrast.

Role tones: Google Material Color Utilities, Copyright 2023 Google LLC,
Apache-2.0; see ../vendor/material_color_utilities/LICENSE.
Terminal/OKLCH rules: Copyright (c) 2026 noctalia-dev, MIT;
see ../vendor/noctalia/LICENSE. The color helper supplies only coordinate math.
"""
import math


# Every entry explicitly selects its palette and dark/light L* tones.
ROLES = {
  "primary": ("primary", 80, 40),
  "on_primary": ("primary", 20, 100),
  "primary_container": ("primary", 30, 90),
  "on_primary_container": ("primary", 90, 30),
  "inverse_primary": ("primary", 40, 80),
  "surface_tint": ("primary", 80, 40),
  "secondary": ("secondary", 80, 40),
  "on_secondary": ("secondary", 20, 100),
  "secondary_container": ("secondary", 30, 90),
  "on_secondary_container": ("secondary", 90, 30),
  "tertiary": ("tertiary", 80, 40),
  "on_tertiary": ("tertiary", 20, 100),
  "tertiary_container": ("tertiary", 30, 90),
  "on_tertiary_container": ("tertiary", 90, 30),
  "error": ("error", 80, 40),
  "on_error": ("error", 20, 100),
  "error_container": ("error", 30, 90),
  "on_error_container": ("error", 90, 30),
  "surface": ("neutral", 6, 98),
  "on_surface": ("neutral", 90, 10),
  "surface_variant": ("neutral_variant", 30, 90),
  "on_surface_variant": ("neutral_variant", 80, 30),
  "surface_dim": ("neutral", 6, 87),
  "surface_bright": ("neutral", 24, 98),
  "surface_container_lowest": ("neutral", 4, 100),
  "surface_container_low": ("neutral", 10, 96),
  "surface_container": ("neutral", 12, 94),
  "surface_container_high": ("neutral", 17, 92),
  "surface_container_highest": ("neutral", 22, 90),
  "outline": ("neutral_variant", 60, 50),
  "outline_variant": ("neutral_variant", 30, 80),
  "shadow": ("neutral", 0, 0),
  "scrim": ("neutral", 0, 0),
  "inverse_surface": ("neutral", 90, 20),
  "inverse_on_surface": ("neutral", 20, 95),
  "background": ("neutral", 6, 98),
  "on_background": ("neutral", 90, 10),
  "primary_fixed": ("primary", 90, 90),
  "primary_fixed_dim": ("primary", 80, 80),
  "on_primary_fixed": ("primary", 10, 10),
  "on_primary_fixed_variant": ("primary", 30, 30),
  "secondary_fixed": ("secondary", 90, 90),
  "secondary_fixed_dim": ("secondary", 80, 80),
  "on_secondary_fixed": ("secondary", 10, 10),
  "on_secondary_fixed_variant": ("secondary", 30, 30),
  "tertiary_fixed": ("tertiary", 90, 90),
  "tertiary_fixed_dim": ("tertiary", 80, 80),
  "on_tertiary_fixed": ("tertiary", 10, 10),
  "on_tertiary_fixed_variant": ("tertiary", 30, 30),
}


def _clamp(value, low=0, high=100):
  return max(low, min(high, value))


def _rgb(color):
  return tuple(int(color[index:index + 2], 16) for index in (1, 3, 5))


def _linear(value):
  value /= 255
  return value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4


def _luminance(color):
  r, g, b = map(_linear, _rgb(color))
  return 0.2126 * r + 0.7152 * g + 0.0722 * b


def _ratio(a, b):
  a, b = _luminance(a), _luminance(b)
  return (max(a, b) + 0.05) / (min(a, b) + 0.05)


def _oklch(color):
  r, g, b = map(_linear, _rgb(color))
  l = math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
  m = math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
  s = math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
  a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
  b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
  return 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, math.hypot(a, b), math.atan2(b, a)


def _linear_from_oklch(lightness, chroma, hue):
  a, b = chroma * math.cos(hue), chroma * math.sin(hue)
  l = (lightness + 0.3963377774 * a + 0.2158037573 * b) ** 3
  m = (lightness - 0.1055613458 * a - 0.0638541728 * b) ** 3
  s = (lightness - 0.0894841775 * a - 1.2914855480 * b) ** 3
  return (
    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
  )


def _gamut(lightness, chroma, hue):
  def inside(values):
    return all(-1e-7 <= value <= 1 + 1e-7 for value in values)
  linear = _linear_from_oklch(lightness, chroma, hue)
  if not inside(linear):
    low, high = 0, chroma
    linear = _linear_from_oklch(lightness, 0, hue)
    for _ in range(20):
      candidate = (low + high) / 2
      rgb = _linear_from_oklch(lightness, candidate, hue)
      if inside(rgb):
        low, linear = candidate, rgb
      else:
        high = candidate
  def byte(value):
    value = value * 12.92 if value <= 0.0031308 else 1.055 * value ** (1 / 2.4) - 0.055
    return math.floor(_clamp(value, 0, 1) * 255 + 0.5)
  return "#" + "".join(f"{byte(value):02x}" for value in linear)


def _readable(foreground, background):
  """Find the nearest in-gamut OKLCH lightness meeting WCAG 4.5:1."""
  if _ratio(foreground, background) >= 4.5:
    return foreground
  lightness, chroma, hue = _oklch(foreground)
  lighten = _luminance(background) < 0.179
  endpoint = _gamut(1 if lighten else 0, chroma, hue)
  if _ratio(endpoint, background) < 4.5:
    opposite = _gamut(0 if lighten else 1, chroma, hue)
    return opposite if _ratio(opposite, background) > _ratio(endpoint, background) else endpoint
  low, high = (lightness, 1) if lighten else (0, lightness)
  best = endpoint
  for _ in range(20):
    middle = (low + high) / 2
    candidate = _gamut(middle, chroma, hue)
    if _ratio(candidate, background) >= 4.5:
      best = candidate
      if lighten:
        high = middle
      else:
        low = middle
    elif lighten:
      low = middle
    else:
      high = middle
  return best


def _distance(a, b, colors):
  return math.dist(colors.cam(a), colors.cam(b))


def _distinct(color, taken, background, bounds, tone_step, colors):
  hue, chroma, tone = colors.hct(color)
  def readable(h, t):
    return _readable(colors.tone(h, chroma, _clamp(t)), background)
  def nearest(candidate):
    return min((_distance(candidate, other, colors) for other in taken), default=math.inf)
  best = readable(hue, tone)
  best_distance = nearest(best)
  def consider(h, t):
    nonlocal best, best_distance
    if best_distance >= 8 or not bounds[0] <= t <= bounds[1]:
      return
    candidate = readable(h, t)
    if bounds[0] <= colors.hct(candidate)[2] <= bounds[1]:
      distance = nearest(candidate)
      if distance > best_distance:
        best, best_distance = candidate, distance
  if chroma >= 12:
    for step in range(1, 7):
      for sign in (1, -1):
        consider((hue + sign * step * 24) % 360, tone)
  for step in range(1, 7):
    for sign in (1, -1):
      consider(hue, tone + sign * step * tone_step)
  return best


def _terminal(tokens, colors):
  background, foreground = tokens["background"], tokens["on_surface"]
  direct = {
    "foreground": foreground, "background": background,
    "cursor": foreground, "cursor_text": background,
    "selection_fg": tokens["on_surface_variant"], "selection_bg": tokens["surface_variant"],
    "normal_black": tokens["surface_variant"], "normal_white": tokens["on_surface_variant"],
    "bright_black": tokens["outline"], "bright_white": foreground,
  }
  tokens.update({"terminal_" + key: value for key, value in direct.items()})
  dark = _luminance(background) < 0.179
  normals, brights = [], []
  # Noctalia's wallpaper-style ANSI mapping, including normal/bright separation.
  roles = ("error", "primary", "secondary", "tertiary", "primary_fixed_dim", "secondary_fixed_dim")
  for name, role in zip(("red", "green", "yellow", "blue", "magenta", "cyan"), roles):
    hue, chroma, tone = colors.hct(tokens[role])
    seed = colors.tone(hue, chroma, _clamp(tone, 0 if dark else 6, 94 if dark else 100))
    normal = _distinct(seed, normals, background, (0, 100), 8, colors)
    hue, chroma, tone = colors.hct(normal)
    bright_seed = colors.tone(hue, chroma * 1.35, tone + 6 if dark else tone - 6)
    bounds = (tone + 1, 100) if dark else (0, tone - 1)
    bright = _distinct(bright_seed, brights, background, bounds, 2, colors)
    if _distance(bright, normal, colors) < 3:
      bright = _distinct(bright_seed, [*brights, normal], background, bounds, 2, colors)
    normals.append(normal)
    brights.append(bright)
    tokens["terminal_normal_" + name] = normal
    tokens["terminal_bright_" + name] = bright


def generate(source_color, colors):
  hue, _, _ = colors.hct(source_color)
  palettes = {
    "primary": (hue, 48), "secondary": (hue, 16),
    "tertiary": ((hue + 60) % 360, 24), "neutral": (hue, 0),
    "neutral_variant": (hue, 0), "error": (25, 84),
  }
  result = {}
  for mode, tone_index in (("dark", 1), ("light", 2)):
    tokens = {}
    for role, rule in ROLES.items():
      palette_hue, chroma = palettes[rule[0]]
      tokens[role] = colors.tone(palette_hue, chroma, rule[tone_index])
    tokens["source_color"] = source_color
    tokens["hover"] = tokens["tertiary"]
    tokens["on_hover"] = tokens["on_tertiary"]
    _terminal(tokens, colors)
    result[mode] = tokens
  return result
