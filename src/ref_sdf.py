"""Integer reference for the GENERAL raymarcher ROM (rm_sdf.s).

Unlike the other three, this one makes no use of the scene's shape.  Every march
step forms the 3D point p = ro + t*D and evaluates a distance function there:
min(plane, sphere, box).  Shadows march the same function from the hit point
toward the light.  Only the outer loop (adaptive refinement, page flipping,
tone curve) and the multiply tables are shared with the turbo ROM.

Units: world 1.0 = 16 units, so every coordinate fits a signed byte.  Positions
are 8.8 fixed point; distances are in quarter units.
"""
import numpy as np, math
import ref_turbo as T
from ref_turbo import s8, u8, s16, asr7, SIN, SQ4, INVL, INV4, C_UU7, C_C8, R_DUY7, R_DZ9, R_R8

W, H = 64, 60
AMB, LIT, FOG, THRESH = 24, 170, 80, 40
LITV = 169
QUANT = "anchored"
ROY, ROZ = 24, -56                 # camera
R = 16                             # sphere radius; centre (SX, cy, SZ), cy bounces
SX, SZ = -20, 0
BC = (22, 8, 6)                    # box centre and half sizes
BH = (11, 8, 11)
LY = 73
TMAX, TFOG = 640, 448              # far clip / fog start along the ray, quarter units
YTOP = 44                          # nothing is taller: a shadow ray above this is clear
MAXSTEP, SHSTEP = 64, 12
BOB = [v >> 1 for v in T.BOB]
LO6 = [v >> 6 for v in range(256)]
SQA = [max(0, int(round(math.sqrt(64 * i + 32))) - 4 * R) for i in range(256)]
SQB = [min(252, max(0, int(round(math.sqrt(256 * i + 128))) - 4 * R)) for i in range(256)]
FOGW = [int(round(255 * (48 - k) / 48)) for k in range(48)]

STATS = {}
def stat(k, n=1): STATS[k] = STATS.get(k, 0) + n

def far_dq(a, h):                  # one axis is >= 31 units out: a safe lower bound
    du = abs(a) - 1 - h
    return 252 if du >= 63 else 4 * du

def frame(fr, every_pixel=False):
    th = (fr * 8) & 255
    cy = R + BOB[fr & 15]
    Lx = asr7(SIN[(th + 64) & 255] * 105)
    Lz = asr7(SIN[th] * 105)
    L = (Lx, LY, Lz)
    SC = (SX, cy, SZ)
    st = {}                        # what the last sdf() call left behind

    def sdf(p, plane):
        """p: three 8.8 values.  Returns (distance in quarter units 0..252, id)."""
        stat("sdf")
        hi = [v >> 8 for v in p]; lo = [v & 255 for v in p]
        best, bid = 252, 0
        if plane:
            h = hi[1]
            best = 0 if h < 0 else 252 if h >= 63 else (h << 2) | LO6[lo[1]]
        # sphere
        d = None; q = []
        for i in range(3):
            a = hi[i] - SC[i]
            if not -128 <= a <= 127: d = 252; break
            if not -31 <= a <= 30: d = far_dq(a, R); break
            q.append(s8((a << 2) | LO6[lo[i]]))
        if d is None:
            ssum = SQ4[abs(q[0])] + SQ4[abs(q[1])] + SQ4[abs(q[2])]
            d = SQA[ssum >> 6] if ssum < 16384 else SQB[ssum >> 8]
            st["nq"] = q
        if d < best: best, bid = d, 1
        # box (Chebyshev distance: a lower bound that is exact on the faces)
        d = None; m = 0
        for i in range(3):
            a = hi[i] - BC[i]
            if not -128 <= a <= 127: d = 252; break
            if not -31 <= a <= 30: d = far_dq(a, BH[i]); break
            qi = s8((a << 2) | LO6[lo[i]])
            e = abs(qi) - 4 * BH[i] + 128
            if e > m: m = e; ax = i; sg = qi < 0
        if d is None:
            d = max(0, m - 128)
            st["bax"], st["bsg"] = ax, sg
        if d < best: best, bid = d, 2
        return best, bid

    def shadow(hp):
        if (hp[1] >> 8) >= YTOP: return 255
        res, s = 255, 3
        for _ in range(SHSTEP):
            p = [hp[i] + 2 * (s * L[i]) for i in range(3)]
            if any(not -32768 <= v <= 32767 for v in p): break
            if (p[1] >> 8) >= YTOP: break
            stat("sh_steps")
            dq, _ = sdf(p, False)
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
        Dx = s8((C_UU7[x] * il) >> 8)
        Dy = s8((R_DUY7[y] * il) >> 8)
        Dz = min(127, (il + (((R_DZ9[y] * il) >> 8) >> 1)) >> 1)
        D = (Dx, Dy, Dz)
        p = [0, ROY << 8, ROZ << 8]
        t = 0; hit = None
        for _ in range(MAXSTEP):
            stat("steps")
            dq, pid = sdf(p, True)
            if dq < 2: hit = pid; break      # within half a unit
            t += dq                          # steps are exact quarter units: never overshoots
            if t >= TMAX: break
            p = [s16(p[i] + ((dq * D[i]) >> 1)) for i in range(3)]
        if hit is None:
            res = (FOG - (Dy >> 1) if Dy > 0 else FOG, 0)
        else:
            if hit == 0: nl, rid = LY, 0
            elif hit == 1:
                q = st["nq"]
                nl = (q[0] * Lx + q[1] * LY + q[2] * Lz) >> 6
                rid = 1
            else:
                nl = L[st["bax"]]
                if st["bsg"]: nl = -nl
                rid = 2 + st["bax"]
            if nl <= 0: v = AMB
            else:
                dif = min(231, 2 * min(127, nl))
                stat("shadows")
                v = AMB + ((dif * shadow(p)) >> 8)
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
    Q = quant.anchored()
    fr = [0, 5, 12, 20]
    a = [frame(f) for f in fr]
    print({k: round(v / 4) for k, v in sorted(STATS.items())})
    b = [frame(f, True) for f in fr]
    tone = lambda g: np.kron((255 * (np.clip(g, 0, 255) / 255) ** (1 / 1.8)).astype("uint8"), np.ones((4, 4), "uint8"))
    Image.fromarray(np.concatenate([np.concatenate([tone(g) for g in b], 1), np.concatenate([tone(g) for g in a], 1),
                                    np.concatenate([quant.screen(Q, g) for g in a], 1)], 0)).save("../build/ref_sdf.png")
