"""tiles.chr: the display trick shared by every ROM.  A tile is 2x2 "pixels" of
4x4 screen pixels, each one of 4 greys, so tile index = four 2-bit levels
(TL | TR<<2 | BL<<4 | BR<<6) and the 256 tiles are every possible combination."""
out = bytearray()
for t in range(256):
    lv = [(t >> (2 * p)) & 3 for p in range(4)]
    rows = [[lv[(y // 4) * 2 + (x // 4)] for x in range(8)] for y in range(8)]
    for plane in range(2):
        for r in rows:
            out.append(sum(((c >> plane) & 1) << (7 - x) for x, c in enumerate(r)))
out += bytes(8192 - len(out))
open("tiles.chr", "wb").write(out)
