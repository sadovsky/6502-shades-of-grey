"""Integer reference for the quaternion Julia ROM (rm_julia.s).

The set of quaternions z for which z -> z*z + c stays bounded, cut by the 3D
slice k = 0 (with c's k part zero the slice is closed under the iteration, so a
point needs three components, not four).  Rendered with the usual distance
estimate d = |z| ln|z| / (2 |z'|).

  * Positions and z are 16-bit, 4.12 fixed point.  Eight bits are not enough:
    every iteration doubles the error.
  * The iteration uses only squares: 2ab = (a+b)^2 - a^2 - b^2.  A square is one
    table lookup plus one 8x8 multiply.  Five squares per iteration, and their
    sum is |z|^2 for free.
  * |z'| is never formed.  Its log is accumulated from a table of log(2|z|), and
    the distance comes out of an exp table.
  * Rotation is applied to the ray once, as in the Menger ROM, and the floor is
    tracked as the point's world height.

One "unit" is 1/16 in the Julia set's coordinates; distances are quarter units.
"""
import numpy as np, math
import ref_turbo as T
from ref_turbo import s8, s16, SIN, INVL, INV4, C_UU7, C_C8, R_DUY7, R_DZ9, R_R8

W, H = 64, 60
AMB, FOG, THRESH = 24, 80, 40
QUANT = "anchored"
QUANT_ARGS = {}
FLOORDIF = 146
CAMY, CAMZ = 38, -48
CY = 28
VY, VZ = CAMY - CY, CAMZ
LW = (-55, 80, -75)
TMAX, TFOG = 640, 480
MAXSTEP, SHSTEP = 96, 12
NIT = 7
TILT = 20
CR0, CI0, CJ0 = round(-0.2 * 4096), round(0.8 * 4096), 0
KAPPA, RB = 0.6, 1.75
EPS = 128                          # normal probe: 1/32
LO6 = [v >> 6 for v in range(256)]
NFOG = (TMAX - TFOG) // 4
FOGW = [int(round(255 * (NFOG - k) / NFOG)) for k in range(NFOG)]
H2 = [min(65535, h * h * 8) for h in range(128)]
L2 = [(l * l) >> 13 for l in range(256)]
INC = [max(0, min(32, int(round(16 + 8 * math.log2(max(i, 1) / 64))))) for i in range(256)]   # 16*log2(2|z|), |z|^2 = i/64
SQF = [min(252, max(0, int(64 * (math.sqrt(i / 8) - RB)))) for i in range(256)]
def _g(i):
    m = (i + 0.5) / 8
    return int(round(16 * math.log2(64 * KAPPA * 0.25 * math.sqrt(m) * math.log(m)))) if i >= 32 else 0
G = [_g(i) for i in range(256)]
EXPT = [min(252, int(2 ** (e / 16))) for e in range(128)]
RS = [min(255, int(round(8192 / math.sqrt(64 * i + 32)))) for i in range(256)]

STATS = {}
def stat(k, n=1): STATS[k] = STATS.get(k, 0) + n

def sq(x):                         # 4.12 signed -> x*x in 5.11
    u = abs(x); h, l = u >> 8, u & 255
    return H2[h] + ((h * l) >> 4) + L2[l]

def setup(fr):
    f = fr & 31
    a, b = (8 * f) & 255, TILT
    sa, ca, sb, cb = SIN[a], SIN[(a + 64) & 255], SIN[b], SIN[(b + 64) & 255]
    m7 = lambda x, y: (x * y) >> 7
    R = [[ca, m7(sa, sb), m7(sa, cb)], [0, cb, -sb], [-sa, m7(ca, sb), m7(ca, cb)]]
    O = [s16(2 * (R[1][i] * VY + R[2][i] * VZ)) for i in range(3)]
    L = [(R[0][i] * LW[0] + R[1][i] * LW[1] + R[2][i] * LW[2]) >> 7 for i in range(3)]
    C = (CR0 + 2 * SIN[(8 * f + 64) & 255], CI0 + 2 * SIN[(8 * f) & 255], CJ0)
    return R, O, L, C

def julia(p, C):
    """p: three 4.12 values.  Returns (distance in quarter units, log distance in 1/16 octaves)."""
    stat("evals")
    for i in range(3):
        a = p[i] >> 8
        if not -48 <= a <= 47:
            du = abs(a) - 1 - 32
            return (252 if du >= 63 else 4 * du), 127
    z = list(p); s = [sq(v) for v in z]; m = sum(s)
    if m >> 8 >= 32: return SQF[m >> 8], 127
    ld = 0
    for _ in range(NIT):
        stat("iters")
        ld += INC[m >> 5]
        sab, sac = sq(z[0] + z[1]), sq(z[0] + z[2])
        z = [s16(2 * (s[0] - s[1] - s[2]) + C[0]), s16(2 * (sab - s[0] - s[1]) + C[1]), s16(2 * (sac - s[0] - s[2]) + C[2])]
        s = [sq(v) for v in z]; m = min(65535, sum(s))
        if m >> 8 >= 32:
            e = G[m >> 8] - ld
            return (0, max(-128, e)) if e < 0 else (EXPT[e], e)
    return 0, -128

def frame(fr, every_pixel=False):
    R, O, L, C = setup(fr)

    def shadow(hp):
        res, s = 255, 3
        for _ in range(SHSTEP):
            p = [hp[i] + 2 * (s * L[i]) for i in range(3)]
            if any(not -32768 <= v <= 32767 for v in p): break
            stat("sh_steps")
            dq, _ = julia(p, C)
            if dq == 0: return 0
            if 2 * dq < s:
                r = dq * INV4[s]
                if r < res: res = r
            s += max(1, dq >> 2)
            if s >= 100: break
        return res

    def normal(hp, e0):
        """N.L and N.up (Q7) from three probes of the log distance."""
        n = []
        for i in range(3):
            p = list(hp); p[i] = s16(p[i] + EPS)
            n.append(max(-63, min(63, julia(p, C)[1] - e0)))
        mx = max(abs(v) for v in n)
        if mx == 0: return 0, 0
        while mx < 32: n = [2 * v for v in n]; mx *= 2
        rs = RS[sum(v * v for v in n) >> 6]
        out = []
        for vec in (L, R[1]):
            d7 = (n[0] * vec[0] + n[1] * vec[1] + n[2] * vec[2]) >> 7
            out.append(min(127, (abs(d7) * rs) >> 6) * (1 if d7 >= 0 else -1))
        return out

    cache = {}
    def ray(x, y):
        if (x, y) in cache: return cache[x, y]
        stat("rays")
        il = INVL[min(255, C_C8[x] + R_R8[y])]
        Dw = (s8((C_UU7[x] * il) >> 8), s8((R_DUY7[y] * il) >> 8), min(127, (il + (((R_DZ9[y] * il) >> 8) >> 1)) >> 1))
        D = [(Dw[0] * R[0][i] + Dw[1] * R[1][i] + Dw[2] * R[2][i]) >> 7 for i in range(3)]
        p = list(O); hw = CAMY << 8
        t = 0; hit = None
        for _ in range(MAXSTEP):
            stat("steps")
            h = hw >> 8
            dq = 0 if h < 0 else 252 if h >= 63 else (h << 2) | LO6[hw & 255]
            pid = 0
            d, e = julia(p, C)
            if d < dq: dq, pid = d, 1
            if dq < 2: hit = pid; break
            t += dq
            if t >= TMAX: break
            p = [s16(p[i] + ((dq * D[i]) >> 1)) for i in range(3)]
            hw = s16(hw + ((dq * Dw[1]) >> 1))
        else:
            stat("exhausted")
        if hit is None:
            res = (FOG - (Dw[1] >> 1) if Dw[1] > 0 else FOG, 0)
        else:
            if hit == 0: dif, amb, rid = FLOORDIF, AMB, 0
            else:
                stat("hits")
                nl, nu = normal(p, e)
                amb = AMB + ((nu + 128) >> 2)
                dif = nl + (nl >> 1) if nl > 0 else 0
                rid = 0x80 | (x & 7) | ((y & 7) << 3)
            if dif == 0: v = amb
            else:
                stat("shadows")
                v = min(255, amb + ((dif * shadow(p)) >> 8))
            if t >= TFOG:
                w = FOGW[(t - TFOG) >> 2]
                v = FOG + (((v - FOG) * w) >> 8) if v >= FOG else FOG - (((FOG - v) * w) >> 8)
            res = (v, rid)
        cache[x, y] = res
        return res

    if every_pixel:
        return np.array([[ray(x, y)[0] for x in range(W)] for y in range(H)])
    img = np.zeros((H, W), int)
    av = lambda a, b: (a + b) >> 1
    def uni(*c):
        v = [a[0] for a in c]
        return len({a[1] for a in c}) == 1 and max(v) - min(v) <= THRESH
    nxt = [ray(4 * c, 0) for c in range(17)]
    for r in range(15):
        cur, nxt = nxt, [ray(4 * c, 4 * r + 4) for c in range(17)]
        for c in range(16):
            y0, x0 = 4 * r, 4 * c
            G_ = {(0, 0): cur[c], (0, 4): cur[c + 1], (4, 0): nxt[c], (4, 4): nxt[c + 1]}
            if uni(G_[0, 0], G_[0, 4], G_[4, 0], G_[4, 4]):
                i = G_[0, 0][1]
                G_[0, 2] = (av(G_[0, 0][0], G_[0, 4][0]), i); G_[2, 0] = (av(G_[0, 0][0], G_[4, 0][0]), i)
                G_[2, 4] = (av(G_[0, 4][0], G_[4, 4][0]), i); G_[4, 2] = (av(G_[4, 0][0], G_[4, 4][0]), i)
                G_[2, 2] = (av(G_[0, 2][0], G_[4, 2][0]), i)
            else:
                for (dy, dx) in ((0, 2), (2, 0), (2, 2), (2, 4), (4, 2)):
                    G_[dy, dx] = ray(x0 + dx, y0 + dy)
            for sy in (0, 2):
                for sx in (0, 2):
                    A, B, Cc, D = G_[sy, sx], G_[sy, sx + 2], G_[sy + 2, sx], G_[sy + 2, sx + 2]
                    if uni(A, B, Cc, D):
                        tr, bl, br = av(A[0], B[0]), av(A[0], Cc[0]), av(av(A[0], B[0]), av(Cc[0], D[0]))
                    else:
                        tr, bl, br = ray(x0 + sx + 1, y0 + sy)[0], ray(x0 + sx, y0 + sy + 1)[0], ray(x0 + sx + 1, y0 + sy + 1)[0]
                    yy, xx = y0 + sy, x0 + sx
                    img[yy, xx], img[yy, xx + 1], img[yy + 1, xx], img[yy + 1, xx + 1] = A[0], tr, bl, br
    return img

if __name__ == "__main__":
    import sys
    from PIL import Image
    import quant
    Q = quant.anchored(**QUANT_ARGS)
    fr = [0, 5, 11, 16, 21, 27]
    a = [frame(f) for f in fr]
    print({k: round(v / len(fr)) for k, v in sorted(STATS.items())})
    tone = lambda g: np.kron((255 * (np.clip(g, 0, 255) / 255) ** (1 / 1.8)).astype("uint8"), np.ones((4, 4), "uint8"))
    Image.fromarray(np.concatenate([np.concatenate([tone(g) for g in a[:3]], 1), np.concatenate([quant.screen(Q, g) for g in a[:3]], 1),
                                    np.concatenate([quant.screen(Q, g) for g in a[3:]], 1)], 0)).save("../build/ref_julia.png")
