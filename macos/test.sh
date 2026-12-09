#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source macos/toolchain.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 examples/make_demo.py "$tmp/demo.pxb"
xcrun swiftc -O -module-cache-path "$tmp/cache" macos/Slide.swift macos/PyramidTIFF.swift macos/EngineCheck.swift -o "$tmp/check"
"$tmp/check" "$tmp/demo.pxb" "$tmp/native.tiff"
python3 -m pxb_reader "$tmp/demo.pxb" export-tiff "$tmp/python.tiff"
python3 - "$tmp/native.tiff" "$tmp/python.tiff" <<'PY'
import sys
import numpy as np
from tifffile import TiffFile
with TiffFile(sys.argv[1]) as native, TiffFile(sys.argv[2]) as reference:
    assert native.is_bigtiff and len(native.pages) == len(reference.pages) == 2
    for page, expected in zip(native.pages, reference.pages):
        np.testing.assert_array_equal(page.asarray(), expected.asarray())
        for key in ('ResolutionUnit','YCbCrSubSampling'):
            assert page.tags[key].value == expected.tags[key].value
        for key in ('XResolution','YResolution'):
            a,b = page.tags[key].value
            c,d = expected.tags[key].value
            assert abs(a/b - c/d) < 1e-6
print("Native TIFF checks passed.")
PY
xcrun swiftc -O -module-cache-path "$tmp/cache" macos/Slide.swift macos/PyramidTIFF.swift macos/Batch.swift tests/BatchCheck.swift -o "$tmp/batchcheck"
"$tmp/batchcheck" "$tmp/demo.pxb"
