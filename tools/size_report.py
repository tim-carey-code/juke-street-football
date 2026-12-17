#!/usr/bin/env python3
"""Prints the size of build/web: raw, gzip and brotli (what a CDN actually sends)."""
import gzip
import shutil
import subprocess
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parent.parent / "build"
totals = [0, 0, 0]
print(f"{'file':<34}{'raw':>10}{'gzip':>10}{'brotli':>10}   (KB)")
for f in sorted((root / "web").iterdir()):
    data = f.read_bytes()
    br = len(data)
    if shutil.which("brotli"):
        br = len(subprocess.run(["brotli", "-c", "-q", "11"], input=data, capture_output=True, check=True).stdout)
    sizes = [len(data), len(gzip.compress(data, 9)), br]
    totals = [a + b for a, b in zip(totals, sizes)]
    print(f"{f.name:<34}" + "".join(f"{s / 1024:>10.0f}" for s in sizes))
print(f"{'TOTAL':<34}" + "".join(f"{s / 1024:>10.0f}" for s in totals))
z = root / "juke-street-web.zip"
with zipfile.ZipFile(z, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as out:
    for f in sorted((root / "web").iterdir()):
        out.write(f, f.name)
print(f"zip for upload: {z.stat().st_size / 1024:.0f} KB")
