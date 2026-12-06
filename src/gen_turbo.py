"""Tables for the turbo raymarcher ROM -> turbotables.s (math tables, the fixed
camera's per-row / per-column constants, and the output quantiser)."""
import numpy as np
import quant, ref_turbo as T

L = []; e = L.append
def tab(name, vals, align=False):
    if align: e(".align 256")
    e(f"{name}:")
    vals = [int(v) & 0xFF for v in vals]
    for i in range(0, len(vals), 32):
        e("  .byte " + ",".join(f"${v:02X}" for v in vals[i:i + 32]))
def tab16(name, vals, align=False):
    tab(name + "L", [int(v) & 0xFF for v in vals], align)
    tab(name + "H", [(int(v) >> 8) & 0xFF for v in vals], align)

e('.segment "RODATA"')
# signed quarter-square table: a*b = g(a+b) - g(a-b),  g(x) = floor(x^2/4), x in -384..383
G = [((i - 384) ** 2) // 4 for i in range(768)]
assert max(G) < 65536
tab("SQGL", [v & 255 for v in G], True); tab("SQGH", [v >> 8 for v in G], True)
tab16("SQ4", T.SQ4, True)
tab("SDT4", T.SDT4, True); tab("INVL", T.INVL, True); tab("IL2T", T.IL2, True)
tab16("FTX", T.FTX, True)
tab("INV4", T.INV4, True); tab("SHADOWV", T.SHADOWV, True); tab("SIN", T.SIN, True)

# output: tone-map onto the 4 NES greys with a 2x2 ordered dither (see quant.py)
Q = [[int(v) << (2 * pos) for v in row] for pos, row in enumerate(getattr(quant, T.QUANT)())]
for pos in range(4): tab(f"Q{pos}", Q[pos], True)
tab("TFLAT", [Q[0][v] | Q[1][v] | Q[2][v] | Q[3][v] for v in range(256)], True)
tab("SHADE", T.SHADE); tab("BOB", T.BOB)
tab("LO5", [v >> 5 for v in range(256)], True); tab("HI3", [v << 3 for v in range(32)])

# fixed camera: per-column and per-row ray terms
tab("C_UU7", T.C_UU7); tab16("C_UU15", T.C_UU15); tab("C_C8", T.C_C8); tab16("C_SQC2", T.C_SQC2)
tab("R_DUY7", T.R_DUY7); tab("R_DZ9", T.R_DZ9); tab("R_R8", T.R_R8)
tab16("R_K1", T.R_K1); tab16("R_K2", T.R_K2); tab16("R_K3", T.R_K3)
tab("R_CLS", T.R_CLS); tab("R_S", T.R_S); tab("R_CPZ", T.R_CPZ); tab("R_FOG", T.R_FOG)
assert all(c == 2 for c in T.R_CLS[T.NEAR0:]) and 2 not in T.R_CLS[:T.NEAR0]
assert all(s >= 1 for s in T.R_S) and min(T.INVL) >= 1 and min(T.IL2) >= 1 and min(T.INV4[8:200]) >= 1
assert all((c == 0) == (d >= 0) for c, d in zip(T.R_CLS, T.R_DUY7))
for k in ("AMB", "LIT", "FOG", "THRESH", "EPS4", "LITHI", "QMAX", "LITV", "NEAR0", "SINE", "COSE"):
    e(f"{k} = {getattr(T, k)}")
open("turbotables.s", "w").write("\n".join(L) + "\n")
