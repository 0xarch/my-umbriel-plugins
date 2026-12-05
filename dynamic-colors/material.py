"""Offline HCT/Material primitives available to user-provided palette algorithms."""
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parent
PALETTES = ("primary", "secondary", "tertiary", "neutral", "neutral_variant", "error")


class Material:
  def __init__(self):
    self._executable = None

  def _build(self):
    if self._executable is not None:
      return self._executable
    vendor = ROOT / "vendor"
    sources = [ROOT / "material.cpp", vendor / "noctalia/theme/color.cpp", vendor / "noctalia/theme/contrast.cpp"]
    sources += sorted((vendor / "material_color_utilities/cpp").rglob("*.cc"))
    digest = hashlib.sha256()
    digest.update(b"g++ -std=c++20 -O2\0")
    for path in sorted([ROOT / "material.cpp", ROOT / "terminal.h", *vendor.rglob("*.h"), *vendor.rglob("*.cc"), *vendor.rglob("*.cpp")]):
      digest.update(str(path.relative_to(ROOT)).encode())
      digest.update(path.read_bytes())
    # Caches are local to the user's machine and keyed by every C++ source/header.
    cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "noctalia/dynamic-colors"
    cache.mkdir(parents=True, exist_ok=True)
    executable = cache / ("material-" + digest.hexdigest()[:20])
    with (cache / "build.lock").open("a") as lock:
      fcntl.flock(lock, fcntl.LOCK_EX)
      if not executable.is_file():
        fd, staging = tempfile.mkstemp(prefix="material-build-", dir=cache)
        os.close(fd)
        try:
          result = subprocess.run([
            "g++", "-std=c++20", "-O2", "-I", str(vendor / "material_color_utilities"),
            "-I", str(vendor / "noctalia"), *map(str, sources), "-o", staging,
          ], capture_output=True, text=True, timeout=40)
          if result.returncode:
            raise ValueError("Material utility build failed: " + result.stderr)
          os.chmod(staging, 0o700)
          os.replace(staging, executable)
        finally:
          Path(staging).unlink(missing_ok=True)
    self._executable = executable
    return executable

  def _call(self, *args):
    result = subprocess.run([str(self._build()), *map(str, args)], capture_output=True, text=True, timeout=10)
    if result.returncode:
      raise ValueError("Material utility failed: " + result.stderr)
    return json.loads(result.stdout)

  def hct(self, color):
    """Return the source's hue, chroma, and tone."""
    return self._call("hct", color)

  def tone(self, hue, chroma, tone):
    """Resolve an HCT color into an sRGB #RRGGBB string."""
    return self._call("tone", hue, chroma, tone)

  def scheme(self, source, palettes, *, variant="rainbow", contrast=0):
    """Resolve six (hue, chroma) palettes into complete M3 dark/light tokens."""
    if set(palettes) != set(PALETTES):
      raise ValueError("palettes must define " + ", ".join(PALETTES))
    args = ["scheme", source, variant, contrast]
    for name in PALETTES:
      hue, chroma = palettes[name]
      if not math.isfinite(hue) or not math.isfinite(chroma) or chroma < 0:
        raise ValueError("invalid palette hue/chroma: " + name)
      args.extend((hue % 360, chroma))
    return self._call(*args)
