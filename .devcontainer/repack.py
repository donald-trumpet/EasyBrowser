#!/usr/bin/env python3
"""Repack an APK deflating lib/*.so entries (AGP 9 stores them), keeping
every stored entry 4-byte aligned, dropping old META-INF signatures.
Usage: repack.py in.apk out.apk"""
import struct
import sys
import zipfile

ALIGN = 4


def extra_for(offset_after_name, align=ALIGN):
    r = (-offset_after_name) % align
    if r == 0:
        return b""
    n = r if r >= 4 else r + align
    return struct.pack("<HH", 0xFFFF, n - 4) + b"\x00" * (n - 4)


def main():
    src, dst = sys.argv[1], sys.argv[2]
    zin = zipfile.ZipFile(src, "r")
    zout = zipfile.ZipFile(dst, "w", compression=zipfile.ZIP_DEFLATED)
    for info in zin.infolist():
        name = info.filename
        if name.startswith("META-INF/"):
            continue
        data = zin.read(name)
        zi = zipfile.ZipInfo(name, date_time=info.date_time)
        zi.external_attr = info.external_attr
        if name.startswith("lib/") and name.endswith(".so"):
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi._compresslevel = 9
        else:
            zi.compress_type = info.compress_type
        if zi.compress_type == zipfile.ZIP_STORED:
            # local header: 30 bytes + filename + extra; pad extra so the
            # data offset is 4-byte aligned.
            name_len = len(name.encode("utf-8"))
            header_start = zout.fp.tell()
            zi.extra = extra_for(header_start + 30 + name_len)
        zout.writestr(zi, data)
    zout.close()
    zin.close()
    print("repacked:", dst)


if __name__ == "__main__":
    main()
