#!/usr/bin/env python3
"""pealign.py IN OUT | pealign.py --check FILE

Перекладывает секции PE так, чтобы PointerToRawData == VirtualAddress.
Wine мапит секцию из файла (общие страницы на все процессы) только если она
выровнена по странице в файле. У msedge.dll FileAlignment 0x200, поэтому каждый
процесс WebView2 держал свою копию .text, ~370 МБ на процесс.
Подпись после этого всё равно не сходится, поэтому выкидываем её.
"""
import struct
import sys

PAGE = 0x1000


def up(x, a):
    return (x + a - 1) // a * a


def aligned(path):
    d = open(path, "rb").read(PAGE)
    pe = struct.unpack_from("<I", d, 0x3C)[0]
    nsec, = struct.unpack_from("<H", d, pe + 6)
    optsz, = struct.unpack_from("<H", d, pe + 20)
    sh = pe + 24 + optsz
    for i in range(nsec):
        rsize, rptr = struct.unpack_from("<II", d, sh + 40 * i + 16)
        if rsize and rptr % PAGE:
            return False
    return True


def main(src, dst):
    d = bytearray(open(src, "rb").read())
    pe = struct.unpack_from("<I", d, 0x3C)[0]
    if d[pe:pe + 4] != b"PE\0\0":
        sys.exit("не PE-файл")
    nsec, = struct.unpack_from("<H", d, pe + 6)
    optsz, = struct.unpack_from("<H", d, pe + 20)
    opt = pe + 24
    magic, = struct.unpack_from("<H", d, opt)
    if magic not in (0x10B, 0x20B):
        sys.exit("неизвестный формат")
    salign, falign = struct.unpack_from("<II", d, opt + 32)
    if salign != PAGE:
        sys.exit("SectionAlignment %#x не равен странице" % salign)
    dd = opt + (96 if magic == 0x10B else 112)  # DataDirectory
    ndd, = struct.unpack_from("<I", d, dd - 4)
    sh = opt + optsz

    secs = []
    for i in range(nsec):
        o = sh + 40 * i
        vsize, va, rsize, rptr = struct.unpack_from("<IIII", d, o + 8)
        secs.append([o, vsize, va, rsize, rptr])
    if all(s[4] % PAGE == 0 for s in secs if s[3]):
        print("уже выровнен, ничего не делаю")
        open(dst, "wb").write(d)
        return

    hdr_end = sh + 40 * nsec
    if hdr_end > min(s[2] for s in secs):
        sys.exit("заголовки не помещаются до первой секции")

    out = bytearray(d[:hdr_end])
    out += b"\0" * (up(len(out), PAGE) - len(out))

    def remap(off):
        for _, vs, va, rs, rp in secs:
            if rs and rp <= off < rp + rs:
                return va + (off - rp)
        return None

    for s in secs:
        o, vsize, va, rsize, rptr = s
        if not rsize:
            continue
        rsize_new = min(up(rsize, PAGE), up(max(vsize, rsize), PAGE))
        if len(out) < va:
            out += b"\0" * (va - len(out))
        elif len(out) > va:
            sys.exit("секции перекрываются")
        chunk = d[rptr:rptr + rsize]
        out += chunk + b"\0" * (rsize_new - len(chunk))
        struct.pack_into("<II", out, o + 16, rsize_new, va)

    struct.pack_into("<I", out, opt + 36, PAGE)                  # FileAlignment
    struct.pack_into("<I", out, opt + 60, up(hdr_end, PAGE))     # SizeOfHeaders
    struct.pack_into("<I", out, opt + 64, 0)                     # CheckSum
    if ndd > 4:
        struct.pack_into("<II", out, dd + 8 * 4, 0, 0)           # Security (подпись)
    if ndd > 6:                                                  # Debug: PointerToRawData
        dva, dsz = struct.unpack_from("<II", out, dd + 8 * 6)
        if dva and dsz:
            for i in range(dsz // 28):
                e = dva + 28 * i
                rawp, = struct.unpack_from("<I", out, e + 24)
                n = remap(rawp) if rawp else None
                struct.pack_into("<I", out, e + 24, n or 0)
    open(dst, "wb").write(out)
    print("%s: %d -> %d байт" % (dst, len(d), len(out)))


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--check":
        sys.exit(0 if aligned(sys.argv[2]) else 1)
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
