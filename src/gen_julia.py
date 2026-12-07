"""Tables for the quaternion Julia ROMs: python3 gen_julia.py [ref_julia | ref_julia2] -> julia[2]tables.s"""
import sys, importlib, quant, ref_turbo as T
MOD = sys.argv[1] if len(sys.argv) > 1 else "ref_julia"
S = importlib.import_module(MOD)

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
tab("L2", S.L2, True); tab("LO4", [(v << 4) & 255 for v in range(256)], True); tab("HI4", [v >> 4 for v in range(256)], True)
tab("SH5", [v >> 5 for v in range(256)], True); tab("LINC", S.INC, True); tab("SQF", S.SQF, True)
tab("GT", S.G, True); tab("RS", S.RS, True)
Q = [[int(v) << (2 * pos) for v in row] for pos, row in enumerate(getattr(quant, S.QUANT)(**S.QUANT_ARGS))]
for pos in range(4): tab(f"Q{pos}", Q[pos], True)
tab("TFLAT", [Q[0][v] | Q[1][v] | Q[2][v] | Q[3][v] for v in range(256)], True)
tab("H2L", [v & 255 for v in S.H2]); tab("H2H", [v >> 8 for v in S.H2]); tab("EXPT", S.EXPT)
tab("SQSL", [(i * i) & 255 for i in range(64)]); tab("SQSH", [(i * i) >> 8 for i in range(64)])
tab("FOGW", S.FOGW)
tab("C_UU7", T.C_UU7); tab("C_C8", T.C_C8); tab("R_DUY7", T.R_DUY7); tab("R_DZ9", T.R_DZ9); tab("R_R8", T.R_R8)
assert min(S.FOGW) >= 1 and min(T.INV4[3:100]) >= 1 and min(S.RS) >= 1 and S.NIT * 32 < 256 and max(S.G) < 128
for k in ("AMB", "FOG", "THRESH", "CAMY", "VY", "VZ", "TMAX", "TFOG", "MAXSTEP", "SHSTEP", "NIT", "FLOORDIF", "EPS"):
    e(f"{k} = {getattr(S, k) & 0xFFFF}")
for k in ("CR0", "CI0", "CJ0"): e(f"J{k} = {getattr(S, k) & 0xFFFF}")
for n, v in zip("XYZ", S.LW): e(f"L{n}W = {v & 0xFFFF}")
e(f"SINB = {T.SIN[S.TILT] & 255}\nCOSB = {T.SIN[S.TILT + 64] & 255}\nSINE = 73")
open(MOD.replace("ref_", "") + "tables.s", "w").write("\n".join(L) + "\n")
