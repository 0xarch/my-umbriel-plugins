"""M3 Rainbow derivation, from Google's SchemeRainbow (Apache-2.0).

Copyright 2023 Google LLC. Licensed under the Apache License, Version 2.0.

See ../vendor/material_color_utilities/LICENSE. HCT and dynamic contrast rules
are provided by the shared Material utility; this file owns the scheme recipe.
"""


def generate(source_color, material):
  hue, _, _ = material.hct(source_color)
  return material.scheme(source_color, {
    "primary": (hue, 48),
    "secondary": (hue, 16),
    "tertiary": ((hue + 60) % 360, 24),
    "neutral": (hue, 0),
    "neutral_variant": (hue, 0),
    "error": (25, 84),
  }, variant="rainbow", contrast=0)
