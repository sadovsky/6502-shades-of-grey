"""Integer reference for the Menger sponge ROM (rm_menger.s).

A three-level Menger sponge tumbling about two axes above a floor.  The march is
the general one (a distance function evaluated at a 3D point every step), with
two things that make this particular shape cheap:

  * The rotation is applied to the ray, not to the shape.  Each ray's origin and
    direction are turned into the sponge's own frame once, and the march then
    runs against an axis-aligned sponge.  Only the floor needs the world: its
    distance is tracked as one extra number, the world height.
  * In its own frame the sponge is fold-and-compare.  For each level, a table
    gives every coordinate's distance outside the "middle third" slab; the
    distance into the cross-shaped void is minus the MEDIAN of the three.

Units: 1 = one world unit, positions are 8.8 fixed point, distances are quarter
units.  The sponge is 54 units (216 quarters) on a side, so its holes are 18, 6
and 2 units wide.
"""
import numpy as np, math
import ref_turbo as T
from ref_turbo import s8, s16, SIN, INVL, INV4, C_UU7, C_C8, R_DUY7, R_DZ9, R_R8

W, H = 64, 60
AMB, FOG, THRESH = 24, 80, 40
QUANT = "anchored"
QUANT_ARGS = {}
FLOORNL = 73                       # the floor is a darker material: its lit value is one exact grey
CAMY, CAMZ = 65, -88               # camera (x = 0); the sponge's centre is (0, CY, 0)
CY = 47
VY, VZ = CAMY - CY, CAMZ
LW = (-55, 80, -75)                # direction to the light, world, Q7
HALF = 27                          # sponge half side, units
PER = (216, 72, 24)                # period of each level, quarter units
TMAX, TFOG = 640, 480
MAXSTEP, SHSTEP = 80, 16
A0 = 16
LO6 = [v >> 6 for v in range(256)]
NFOG = (TMAX - TFOG) // 4
FOGW = [int(round(255 * (NFOG - k) / NFOG)) for k in range(NFOG)]
# per level, indexed by (q ^ 0x80): distance outside the middle slab (+128), and which side of its centre
RT = [[abs(((q - 128) + 108) % P - P // 2) - P // 6 + 128 for q in range(256)] for P in PER]
SG = [[0x80 if ((q - 128) + 108) % P - P // 2 > 0 else 0 for q in range(256)] for P in PER]

STATS = {}
def stat(k, n=1): STATS[k] = STATS.get(k, 0) + n

def setup(fr):
    f = fr & 31
    a, b = (A0 + 2 * f) & 255, 2 * f
    sa, ca, sb, cb = SIN[a], SIN[(a + 64) & 255], SIN[b], SIN[(b + 64) & 255]
    m7 = lambda x, y: (x * y) >> 7
    R = [[ca, m7(sa, sb), m7(sa, cb)], [0, cb, -sb], [-sa, m7(ca, sb), m7(ca, cb)]]     # world = R . object
    O = [s16(2 * (R[1][i] * VY + R[2][i] * VZ)) for i in range(3)]
    L = [(R[0][i] * LW[0] + R[1][i] * LW[1] + R[2][i] * LW[2]) >> 7 for i in range(3)]
    assert all(-127 <= v <= 127 for v in L)
    ambp = [AMB + ((R[1][i] + 128) >> 2) for i in range(3)]
    ambn = [AMB + ((128 - R[1][i]) >> 2) for i in range(3)]
    return R, O, L, ambp, ambn

def sponge(p, st):
    """p: three 8.8 values in the sponge's frame.  Returns distance in quarter units (0..252)."""
    stat("sdf")
    q = []
    for i in range(3):
        a = p[i] >> 8
        if not -31 <= a <= 30:
            du = abs(a) - 1 - HALF
            return 252 if du >= 63 else 4 * du
        q.append(s8((a << 2) | LO6[p[i] & 255]))
    best, kind, bax = 0, 0, 0
    for i in range(3):
        m = abs(q[i]) + 20                       # |q| - 108, biased by 128
        if m > best: best, bax = m, i
    for k in range(3):
        r = [RT[k][(q[i] & 255) ^ 0x80] for i in range(3)]
        lo, hi = (0, 1) if r[0] < r[1] else (1, 0)
        ax = lo if r[2] < r[lo] else 2 if r[2] < r[hi] else hi      # the median
        term = 256 - r[ax]
        if term > best: best, kind, bax = term, k + 1, ax
    st["kind"], st["bax"], st["q"] = kind, bax, q
    return max(0, best - 128)

def frame(fr, every_pixel=False):
    R, O, L, ambp, ambn = setup(fr)
    st = {}

    def shadow(hp):
        res, s = 255, 3
        for _ in range(SHSTEP):
            p = [hp[i] + 2 * (s * L[i]) for i in range(3)]
            if any(not -32768 <= v <= 32767 for v in p): break
            stat("sh_steps")
            dq = sponge(p, {})
            if dq == 0: return 0
            if 2 * dq < s:
                r = dq * INV4[s]
                if r < res: res = r
            s += max(1, dq >> 2)
            if s >= 100: break
        return res

    cache = {}
    def ray(x, y):
        if (x, y) in cache: return cache[x, y]
        stat("rays")
        il = INVL[min(255, C_C8[x] + R_R8[y])]
        Dw = (s8((C_UU7[x] * il) >> 8), s8((R_DUY7[y] * il) >> 8), min(127, (il + (((R_DZ9[y] * il) >> 8) >> 1)) >> 1))
        D = [(Dw[0] * R[0][i] + Dw[1] * R[1][i] + Dw[2] * R[2][i]) >> 7 for i in range(3)]
        assert all(-128 <= v <= 127 for v in D)
        p = list(O); hw = CAMY << 8
        t = 0; hit = None
        for _ in range(MAXSTEP):
            stat("steps")
            h = hw >> 8
            dq = 0 if h < 0 else 252 if h >= 63 else (h << 2) | LO6[hw & 255]
            pid = 0
            d = sponge(p, st)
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
            if hit == 0: nl, amb, rid = FLOORNL, AMB, 0
            else:
                k, ax = st["kind"], st["bax"]
                neg = st["q"][ax] < 0 if k == 0 else SG[k - 1][(st["q"][ax] & 255) ^ 0x80] != 0
                nl = -L[ax] if neg else L[ax]
                amb = ambn[ax] if neg else ambp[ax]
                rid = 0x80 | (x & 7) | ((y & 7) << 3)       # never equal between neighbours: always refine
            if nl <= 0: v = amb
            else:
                dif = min(231, 2 * nl)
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
            G = {(0, 0): cur[c], (0, 4): cur[c + 1], (4, 0): nxt[c], (4, 4): nxt[c + 1]}
            if uni(G[0, 0], G[0, 4], G[4, 0], G[4, 4]):
                i = G[0, 0][1]
                G[0, 2] = (av(G[0, 0][0], G[0, 4][0]), i); G[2, 0] = (av(G[0, 0][0], G[4, 0][0]), i)
                G[2, 4] = (av(G[0, 4][0], G[4, 4][0]), i); G[4, 2] = (av(G[4, 0][0], G[4, 4][0]), i)
                G[2, 2] = (av(G[0, 2][0], G[4, 2][0]), i)
            else:
                for (dy, dx) in ((0, 2), (2, 0), (2, 2), (2, 4), (4, 2)):
                    G[dy, dx] = ray(x0 + dx, y0 + dy)
            for sy in (0, 2):
                for sx in (0, 2):
                    A, B, C, D = G[sy, sx], G[sy, sx + 2], G[sy + 2, sx], G[sy + 2, sx + 2]
                    if uni(A, B, C, D):
                        tr, bl, br = av(A[0], B[0]), av(A[0], C[0]), av(av(A[0], B[0]), av(C[0], D[0]))
                    else:
                        tr, bl, br = ray(x0 + sx + 1, y0 + sy)[0], ray(x0 + sx, y0 + sy + 1)[0], ray(x0 + sx + 1, y0 + sy + 1)[0]
                    yy, xx = y0 + sy, x0 + sx
                    img[yy, xx], img[yy, xx + 1], img[yy + 1, xx], img[yy + 1, xx + 1] = A[0], tr, bl, br
    return img

if __name__ == "__main__":
    from PIL import Image
    import quant
    Q = quant.anchored(**QUANT_ARGS)
    fr = [0, 6, 12, 18, 24, 30]
    a = [frame(f) for f in fr]
    print({k: round(v / len(fr)) for k, v in sorted(STATS.items())})
    tone = lambda g: np.kron((255 * (np.clip(g, 0, 255) / 255) ** (1 / 1.8)).astype("uint8"), np.ones((4, 4), "uint8"))
    Image.fromarray(np.concatenate([np.concatenate([tone(g) for g in a[:3]] , 1), np.concatenate([quant.screen(Q, g) for g in a[:3]], 1),
                                    np.concatenate([quant.screen(Q, g) for g in a[3:]], 1)], 0)).save("../build/ref_menger.png")
