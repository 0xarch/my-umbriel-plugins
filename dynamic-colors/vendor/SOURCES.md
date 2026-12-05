# Bundled color utilities

Sources are copied from the Noctalia checkout at commit `0f817714d080fbe2a323d6e0bc501a4fc17d51b6`.

- `material_color_utilities/cpp/`: the CAM16/HCT, contrast, dislike, dynamic-color, tonal-palette and utility subset of Google's Material Color Utilities, from Noctalia's `third_party/material_color_utilities/`. Upstream headers and Apache-2.0 LICENSE are preserved. Scheme recipes and image quantizers are not included.
- `noctalia/theme/`: RGB conversion and OKLCH contrast helpers from Noctalia's `src/theme/`, under the preserved MIT LICENSE.
- `../terminal.h`: the palette ANSI color derivation and terminal token synthesis from Noctalia's `src/theme/fixed_palette.cpp`, with unrelated fixed-palette and standard-ANSI functions omitted.
- `../material.cpp`: the complete M3 role mapping from Noctalia's `src/theme/m3_schemes.cpp`, connected to generic, caller-supplied HCT palettes.
- `../schemes/rainbow.py`: the palette recipe from Google's `cpp/scheme/scheme_rainbow.cc`. The recipe executes separately from the shared color utilities.
