#!/usr/bin/env python3
"""Fails when a UDIF disk image holds bytes that nothing in the image refers to."""
import plistlib
import struct
import sys


def unreferenced(path):
    with open(path, "rb") as f:
        data = f.read()
    trailer = data[-512:]
    if trailer[:4] != b"koly":
        raise SystemExit(f"ERROR: {path} is not a UDIF disk image")
    fork, _ = struct.unpack(">QQ", trailer[24:40])
    xml, xml_length = struct.unpack(">QQ", trailer[216:232])
    used = [(xml, xml + xml_length), (len(data) - 512, len(data))]
    for entry in plistlib.loads(data[xml:xml + xml_length])["resource-fork"]["blkx"]:
        table = entry["Data"]
        base = struct.unpack(">Q", table[24:32])[0]
        for i in range(struct.unpack(">I", table[200:204])[0]):
            offset, length = struct.unpack(">QQ", table[204 + 40 * i + 24:204 + 40 * i + 40])
            if length:
                used.append((fork + base + offset, fork + base + offset + length))
    end, gaps = 0, []
    for start, stop in sorted(used):
        if start > end:
            gaps.append(start - end)
        end = max(end, stop)
    return len(data), gaps


size, gaps = unreferenced(sys.argv[1])
print(f"DMG size {size} bytes, unreferenced {sum(gaps)} bytes in {len(gaps)} gaps")
sys.exit(1 if gaps else 0)
