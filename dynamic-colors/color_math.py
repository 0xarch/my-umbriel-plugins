"""HCT/sRGB/CAM16 conversions; palette generation belongs to the scheme file."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import select
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parent


class ColorMath:
  def __init__(self):
    self.process = None
    self.cache = {}

  def __enter__(self):
    return self

  def __exit__(self, *unused):
    self.close()

  def close(self):
    if self.process is not None:
      self.process.stdin.close()
      try:
        self.process.wait(timeout=2)
      except subprocess.TimeoutExpired:
        self.process.kill()
        self.process.wait()
      self.process.stdout.close()
      self.process = None

  def _start(self):
    if self.process is not None:
      return
    vendor = ROOT / "vendor/material_color_utilities"
    sources = [ROOT / "color_math.cpp", *sorted((vendor / "cpp").rglob("*.cc"))]
    digest = hashlib.sha256(b"g++ -std=c++20 -O2\0")
    for path in sorted([ROOT / "color_math.cpp", *vendor.rglob("*.h"), *vendor.rglob("*.cc")]):
      digest.update(str(path.relative_to(ROOT)).encode())
      digest.update(path.read_bytes())
    cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "noctalia/dynamic-colors"
    cache.mkdir(parents=True, exist_ok=True)
    executable = cache / ("color-math-" + digest.hexdigest()[:20])
    with (cache / "build.lock").open("a") as lock:
      fcntl.flock(lock, fcntl.LOCK_EX)
      if not executable.is_file():
        fd, staging = tempfile.mkstemp(prefix="color-math-build-", dir=cache)
        os.close(fd)
        try:
          result = subprocess.run([
            "g++", "-std=c++20", "-O2", "-I", str(vendor), *map(str, sources), "-o", staging,
          ], capture_output=True, text=True, timeout=40)
          if result.returncode:
            raise ValueError("Color math utility build failed: " + result.stderr)
          os.chmod(staging, 0o700)
          os.replace(staging, executable)
        finally:
          Path(staging).unlink(missing_ok=True)
    self.process = subprocess.Popen([str(executable)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)

  def _call(self, *args):
    key = tuple(map(str, args))
    if key not in self.cache:
      if any(any(ch.isspace() for ch in arg) for arg in key):
        raise ValueError("invalid color-space argument")
      self._start()
      self.process.stdin.write(" ".join(key) + "\n")
      self.process.stdin.flush()
      if not select.select([self.process.stdout], [], [], 10)[0]:
        raise ValueError("color-space request timed out")
      result = json.loads(self.process.stdout.readline())
      if isinstance(result, dict):
        raise ValueError(result["error"])
      self.cache[key] = result
    return self.cache[key]

  def hct(self, color):
    return tuple(self._call("hct", color))

  def tone(self, hue, chroma, tone):
    return self._call("tone", hue, chroma, tone)

  def cam(self, color):
    return tuple(self._call("cam", color))
