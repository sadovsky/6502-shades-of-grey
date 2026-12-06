"""Math tables for the real raymarcher ROM (squares for multiply, sqrt, sin, ...)."""
import math, numpy as np
import quant, ref_fast as ref      # ref_brute.py has the same tables

L = []; e = L.append
def tab(name, vals, align=True):
    if align: e(".align 256")
    e(f"{name}:")
    for i in range(0, len(vals), 32):
        e("  .byte " + ",".join(f"${v & 0xFF:02X}" for v in vals[i:i + 32]))

e('.segment "RODATA"')
# quarter-square multiply: a*b = sq1[a+b] - sq2[(a^255)+b]
sq1 = [x * x // 4 for x in range(512)]
sq2 = [(x - 255) ** 2 // 4 for x in range(512)]
tab("SQ1LO", [v & 255 for v in sq1]); tab("SQ1HI", [v >> 8 for v in sq1])
tab("SQ2LO", [v & 255 for v in sq2]); tab("SQ2HI", [v >> 8 for v in sq2])
tab("SQELO", [v & 255 for v in ref.SQE]); tab("SQEHI", [v >> 8 for v in ref.SQE], False)
tab("SQRT1", ref.SQRT1); tab("SQRT2", ref.SQRT2)
tab("SIN", ref.SIN); tab("INVL", ref.INVL); tab("INV", ref.INV)
tab("BOB", ref.BOB, False)

# output: linear intensity -> gamma -> 4 NES greys with 2x2 ordered dither (see quant.py)
for pos, row in enumerate(quant.classic()):
    tab(f"Q{pos}", [int(v) << (2 * pos) for v in row])
e(f"UU0 = {ref.UU0 & 0xFFFF}\nDUU = {ref.DUU & 0xFFFF}\nVV0 = {ref.VV0 & 0xFFFF}\nDVV = {ref.DVV & 0xFFFF}")
open("rmtables.s", "w").write("\n".join(L) + "\n")
