# Bundled color arithmetic

Sources come from the Noctalia checkout at commit `0f817714d080fbe2a323d6e0bc501a4fc17d51b6`.

- `material_color_utilities/cpp/cam/` and `cpp/utils/`: Google CAM16/HCT coordinate transforms and numerical helpers, copied from `third_party/material_color_utilities/`. Original headers and Apache-2.0 LICENSE are preserved. DynamicScheme, DynamicColor, MaterialDynamicColors, tonal palettes and scheme generators are excluded.
- `noctalia/LICENSE`: MIT license for the Noctalia terminal and OKLCH contrast rules translated into `../schemes/rainbow.py`, from `src/theme/fixed_palette.cpp` and `src/theme/contrast.cpp`.
- `../schemes/rainbow.py`: Rainbow palette constants and per-role tones derived from Google's `scheme_rainbow.cc` and standard-contrast Rainbow branches of `material_dynamic_colors.cc`; Apache-2.0. All role and terminal derivation executes directly in this Python file.
- `../color_math.cpp`: a small stdin/stdout adapter for HCT and CAM16 coordinate arithmetic. It contains no palette-generation rules.
