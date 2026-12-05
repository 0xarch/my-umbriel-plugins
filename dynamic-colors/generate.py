#!/usr/bin/env python3
"""Generate a Noctalia format-2 fixed palette without touching the live shell."""
import argparse
import json
import re
import subprocess
import sys
import time
from pathlib import Path


ROLES = (
  "primary", "on_primary", "secondary", "on_secondary", "tertiary", "on_tertiary",
  "error", "on_error", "surface", "on_surface", "surface_container",
  "on_surface_variant", "outline_variant", "shadow", "hover", "on_hover",
)
ANSI = ("black", "red", "green", "yellow", "blue", "magenta", "cyan", "white")
TERMINAL = ("foreground", "background", "cursor", "cursor_text", "selection_fg", "selection_bg")
SCHEMES = {
  "m3-tonal-spot", "m3-content", "m3-fruit-salad", "m3-rainbow", "m3-monochrome",
  "vibrant", "faithful", "soft", "dysfunctional", "muted",
}
REFERENCE = re.compile(r"\{\{\s*colors\.([a-z_]+)\.(dark|light)\.hex\s*\}\}")
HEX = re.compile(r"#[0-9a-fA-F]{6}")


def color(value):
  if not isinstance(value, str) or not HEX.fullmatch(value):
    raise ValueError(f"expected #RRGGBB, got {value!r}")
  return value


def fixed_mode(tokens):
  mode = {key: color(tokens[key]) for key in ROLES}
  mode["terminal"] = {key: color(tokens[f"terminal_{key}"]) for key in TERMINAL}
  for group in ("normal", "bright"):
    mode["terminal"][group] = {
      key: color(tokens[f"terminal_{group}_{key}"]) for key in ANSI
    }
  return mode


def merge_overrides(target, overrides, tokens):
  if not isinstance(overrides, dict):
    raise ValueError("overrides must be objects")
  for key, value in overrides.items():
    if key not in target:
      raise ValueError(f"unknown palette field: {key}")
    if isinstance(target[key], dict):
      merge_overrides(target[key], value, tokens)
    else:
      if not isinstance(value, str):
        raise ValueError(f"color override {key} must be a string")
      match = REFERENCE.fullmatch(value)
      if match:
        role, variant = match.groups()
        value = tokens[variant][role]
      target[key] = color(value)


def generate(image, scheme_path, timings=None):
  scheme = json.loads(scheme_path.read_text())
  if not isinstance(scheme, dict) or scheme.get("version") != 1:
    raise ValueError("scheme version must be 1")
  unknown = scheme.keys() - {"version", "base_scheme", "overrides"}
  if unknown:
    raise ValueError(f"unknown scheme fields: {sorted(unknown)}")
  base = scheme.get("base_scheme", "m3-rainbow")
  if not isinstance(base, str) or base not in SCHEMES:
    raise ValueError(f"unknown base_scheme: {base!r}")
  # Absolute image paths cannot be interpreted as CLI flags. No shell expansion.
  cli_started = time.perf_counter()
  result = subprocess.run(
    ["noctalia", "theme", str(image.resolve()), "--scheme", base, "--both"],
    capture_output=True, text=True, timeout=45, check=False,
  )
  if timings is not None:
    timings["noctalia_cli_ms"] = round((time.perf_counter() - cli_started) * 1000)
  if result.returncode:
    raise ValueError(f"Noctalia generation failed: {result.stderr.strip()}")
  tokens = json.loads(result.stdout)
  palette = {"version": 2}
  overrides = scheme.get("overrides", {})
  if not isinstance(overrides, dict) or overrides.keys() - {"dark", "light"}:
    raise ValueError("overrides only accepts dark and light objects")
  for variant in ("dark", "light"):
    palette[variant] = fixed_mode(tokens[variant])
    merge_overrides(palette[variant], overrides.get(variant, {}), tokens)
  return palette


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument("--image", required=True, type=Path)
  parser.add_argument("--scheme", required=True, type=Path)
  parser.add_argument("--output", required=True, type=Path)
  args = parser.parse_args()
  started = time.perf_counter()
  timings = {}
  try:
    palette = generate(args.image, args.scheme, timings)
    # The service owns the unique staging name and publishes only current results.
    with args.output.open("x") as out:
      json.dump(palette, out, indent=2)
      out.write("\n")
    timings["helper_total_ms"] = round((time.perf_counter() - started) * 1000)
    print(json.dumps(timings))
  except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
    print(f"dynamic-colors: {error}", file=sys.stderr)
    return 1
  return 0


if __name__ == "__main__":
  sys.exit(main())
