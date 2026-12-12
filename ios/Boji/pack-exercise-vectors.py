"""Pack the offline drawings individually so the phone can open one at a time."""
import plistlib
import sys
import xml.etree.ElementTree as ET
import zlib
from pathlib import Path


def pack(source, output):
    drawings = {}
    for svg in sorted(source.glob("*.svg")):
        data = svg.read_bytes()
        # Foundation's NSData.CompressionAlgorithm.zlib reads raw DEFLATE.
        compressor = zlib.compressobj(level=9, wbits=-15)
        drawings[svg.stem] = {
            "svg": compressor.compress(data) + compressor.flush(),
            "primaryMuscles": ET.fromstring(data).get("data-primary", ""),
        }
    if not drawings:
        raise ValueError(f"No exercise drawings in {source}")
    packed = plistlib.dumps(drawings, fmt=plistlib.FMT_BINARY)
    if not output.exists() or output.read_bytes() != packed:
        output.write_bytes(packed)


if __name__ == "__main__":
    pack(Path(sys.argv[1]), Path(sys.argv[2]))
