#!/usr/bin/env python3
"""PERF1117: packs the text cubes in ShotGuide/LUTSources into ShotGuide/LUTs/<name>.cubebin (the bundled form).

Usage: python3 -I Scripts/build_cubebin.py [source_dir] [output_dir]
Layout (little endian): "BKCB", u32 version=1, u32 size, u32 title byte count, title (UTF-8), size^3 * (r,g,b) float32.
Only plain 3D cubes with the unit domain are accepted, as in the app's parser. Float32 is what the renderer uses.
"""
import struct
import sys
from pathlib import Path

source = Path(sys.argv[1] if len(sys.argv) > 1 else "ShotGuide/LUTSources")
output = Path(sys.argv[2] if len(sys.argv) > 2 else "ShotGuide/LUTs")
output.mkdir(parents=True, exist_ok=True)
for cube in sorted(source.glob("*.cube")):
    title, size, values = "", None, []
    for line in cube.read_text(encoding="utf-8").splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        parts = line.split()
        if parts[0] == "TITLE":
            title = " ".join(parts[1:]).strip('"')
        elif parts[0] == "LUT_3D_SIZE":
            size = int(parts[1])
        elif parts[0] in ("DOMAIN_MIN", "DOMAIN_MAX"):
            expected = ["0", "0", "0"] if parts[0] == "DOMAIN_MIN" else ["1", "1", "1"]
            assert [float(x) for x in parts[1:]] == [float(x) for x in expected], f"{cube.name}: non-unit domain"
        elif parts[0].startswith("LUT_"):
            raise SystemExit(f"{cube.name}: unsupported directive {parts[0]}")
        else:
            assert size is not None and len(parts) == 3, f"{cube.name}: bad line {line!r}"
            values.append(tuple(float(x) for x in parts))
    assert size and len(values) == size ** 3, f"{cube.name}: expected {size}^3 values, got {len(values)}"
    title_bytes = title.encode("utf-8")
    blob = bytearray(b"BKCB" + struct.pack("<III", 1, size, len(title_bytes)) + title_bytes)
    for r, g, b in values:
        blob += struct.pack("<fff", r, g, b)
    (output / (cube.stem + ".cubebin")).write_bytes(bytes(blob))
    print(f"{cube.name} -> {cube.stem}.cubebin ({len(blob)} bytes)")
