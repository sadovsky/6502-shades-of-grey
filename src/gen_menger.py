"""Tables for the Menger sponge ROM -> mengertables.s"""
import quant, ref_menger as S, ref_turbo as T

L = []; e = L.append
def tab(name, vals, align=False):
    if align: e(".align 256")
    e(f"{name}:")
    vals = [int(v) & 0xFF for v in vals]
    for i in range(0, len(vals), 32):
        e("  .byte " + ",".join(f"${v:02X}" for v in vals[i:i + 32]))

e('.segment "RODATA"')
G = [((i - 384) ** 2) // 4 for i in range(768)]
tab("SQGL", [v & 255 for v in G], True); tab("SQGH", [v >> 8 for v in G], True)
tab("INVL", T.INVL, True); tab("INV4", T.INV4, True); tab("SIN", T.SIN, True); tab("LO6", S.LO6, True)
for k in range(3): tab(f"RT{k}", S.RT[k], True); tab(f"SG{k}", S.SG[k], True)
Q = [[int(v) << (2 * pos) for v in row] for pos, row in enumerate(getattr(quant, S.QUANT)(**S.QUANT_ARGS))]
for pos in range(4): tab(f"Q{pos}", Q[pos], True)
tab("TFLAT", [Q[0][v] | Q[1][v] | Q[2][v] | Q[3][v] for v in range(256)], True)
tab("FOGW", S.FOGW)
tab("C_UU7", T.C_UU7); tab("C_C8", T.C_C8); tab("R_DUY7", T.R_DUY7); tab("R_DZ9", T.R_DZ9); tab("R_R8", T.R_R8)
assert min(S.FOGW) >= 1 and min(T.INV4[3:100]) >= 1
for k in ("AMB", "FOG", "THRESH", "CAMY", "VY", "VZ", "HALF", "TMAX", "TFOG", "MAXSTEP", "SHSTEP", "A0", "FLOORNL"):
    e(f"{k} = {getattr(S, k) & 0xFFFF}")
for n, v in zip("XYZ", S.LW): e(f"L{n}W = {v & 0xFFFF}")
e(f"SINE = {S.FLOORNL}")
open("mengertables.s", "w").write("\n".join(L) + "\n")
