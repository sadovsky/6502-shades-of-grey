"""Integer reference for the real 6502 raymarcher. Every operation here maps 1:1
onto the assembly (8x8 multiplies, shifts, table reads of squares/sqrt), so the
NES output can be checked bit-for-bit.

Units: world 1.0 = 32. Directions Q7 (1.0 = 127-ish). Camera fixed at (0,1.5,-3.5)
looking at (0,0.75,0). Sphere R=1 bobs; light orbits at 35 deg elevation.
"""
import numpy as np, math

R = 32
ROY, ROZ = 48, -112
FY6, FZ6 = -13, 63            # camera forward, Q6
UY7, UZ7 = 124, 27            # camera up, Q7
AMB, LIT, FOG = 24, 170, 80
TMAX = 640
MAXSTEP = 24
NEAR = 0
RELAX = 1
LAST = 0
THRESH = 40
COSE, SINE = 105, 73          # cos/sin 35deg, Q7
W, H = 64, 60

# ---------------- tables (all would be legit "math library" tables on any 8-bit) --
SIN = [int(round(127 * math.sin(2 * math.pi * i / 256))) for i in range(256)]
SQE = [e * e for e in range(128)]                                   # e^2, 16-bit
SQRT1 = [min(255, int(round(math.sqrt(i * 16 + 8)))) for i in range(256)]   # sum < 4096
SQRT2 = [min(255, int(round(math.sqrt(i * 256 + 128)))) for i in range(256)]
INVL = [min(255, int(round(255 / math.sqrt(1 + i * 16 / 4096)))) for i in range(256)]
INV = [255 if s < 8 else min(255, int(round(2040 / s))) for s in range(256)]
BOB = [int(round(20 * abs(math.sin(math.pi * i / 16)))) for i in range(16)]

def s8(x):
    assert -128 <= x <= 127, x
    return x
def u8(x):
    assert 0 <= x <= 255, x
    return x
def mulu(a, b): return u8(a) * u8(b)
def muls(a, b): return s8(a) * s8(b)
def mulsu(a, b): return s8(a) * u8(b)
def s16(x):
    assert -32768 <= x <= 32767, x
    return x
def asr7(x): return s8(s16(x) >> 7)
def rnd7(x): return s16(s16(x) + 64) >> 7          # rounded >>7 (may exceed 8 bits)
def sqc(x):                                         # square of a cross component, |x| clamped to 127
    return SQE[min(127, abs(x))]

def sqrt16(v):
    assert 0 <= v <= 65535, v
    hi = v >> 8
    return SQRT1[((hi << 4) | ((v & 255) >> 4)) & 255] if hi < 16 else SQRT2[hi]

def sphd(e, h2):
    """distance to the sphere at ray parameter with offset e from closest approach"""
    ae = abs(e)
    if ae >= 159: return 127
    if ae >= 128: return ae - 32
    return min(127, sqrt16(SQE[ae] + h2) - R)

STATS = {"steps": 0, "sh": 0, "px": 0}

def frame(fr):
    th = (fr * 8) & 255
    cy = R + BOB[fr & 15]
    Lx = mulsu(SIN[(th + 64) & 255], COSE) >> 7
    Lz = mulsu(SIN[th], COSE) >> 7
    Ly = SINE
    ocy, ocz = cy - ROY, -ROZ
    occ2 = mulu(abs(ocy), abs(ocy)) + mulu(ocz, ocz)
    ocL = asr7(muls(ocy, Ly) + muls(ocz, Lz))
    cyLy = muls(cy, Ly)
    img = np.zeros((H, W), int)
    cols = []
    uu16 = UU0
    for x in range(W + 1):
        uu = s8(uu16 >> 8); uu16 += DUU
        cols.append((uu, mulu(abs(uu), abs(uu)), s8(muls(uu, 112) >> 6), s8(muls(uu, -ocy) >> 6)))
    rows = []
    vv16 = VV0
    for y in range(H + 1):
        vv = s8(vv16 >> 8); vv16 += DVV
        Duy = FY6 + asr7(muls(vv, UY7))
        Duz = FZ6 + asr7(muls(vv, UZ7))
        vv2 = mulu(abs(vv), abs(vv))
        bun = s8(s16(muls(Duy, ocy) + muls(Duz, 112)) >> 6)
        c1un = s8(s16(muls(ocy, Duz) - muls(112, Duy)) >> 6)
        assert c1un > -128 and bun > -128
        rows.append((Duy, Duz, vv2, bun, c1un))

    def ray(x, y):
        STATS["rays"] = STATS.get("rays", 0) + 1
        uu, uu2, cu2, cu3 = cols[x]
        Duy, Duz, vv2, bun, c1un = rows[y]
        idx = min(255, (uu2 + vv2) >> 4)
        il = INVL[idx]
        Dx = mulsu(uu, il) >> 7
        Dy = mulsu(Duy, il) >> 7
        Dz = mulsu(Duz, il) >> 7
        b = mulsu(bun, il) >> 8
        h2 = SQE[min(127, abs((mulsu(c1un, il) + 128) >> 8))] + SQE[min(127, abs((mulsu(cu2, il) + 128) >> 8))] \
            + SQE[min(127, abs((mulsu(cu3, il) + 128) >> 8))]
        v = pixel(Dx, Dy, Dz, b, h2, ocL, cy, cyLy, Lx, Ly, Lz)
        return v, LAST

    av = lambda p, q: (p + q) >> 1
    def uni(*c):
        v = [p[0] for p in c]
        return len({p[1] for p in c}) == 1 and max(v) - min(v) <= THRESH
    nxt = [ray(4 * c, 0) for c in range(17)]
    for r in range(15):
        cur, nxt = nxt, [ray(4 * c, 4 * r + 4) for c in range(17)]
        for c in range(16):
            y0, x0 = 4 * r, 4 * c
            G = {(0, 0): cur[c], (0, 4): cur[c + 1], (4, 0): nxt[c], (4, 4): nxt[c + 1]}
            if uni(G[0, 0], G[0, 4], G[4, 0], G[4, 4]):          # smooth 4x4 block: interpolate
                i = G[0, 0][1]
                G[0, 2] = (av(G[0, 0][0], G[0, 4][0]), i); G[2, 0] = (av(G[0, 0][0], G[4, 0][0]), i)
                G[2, 4] = (av(G[0, 4][0], G[4, 4][0]), i); G[4, 2] = (av(G[4, 0][0], G[4, 4][0]), i)
                G[2, 2] = (av(G[0, 2][0], G[4, 2][0]), i)
            else:                                               # detail: trace the 5 midpoints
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

def pixel(Dx, Dy, Dz, b, h2, ocL, cy, cyLy, Lx, Ly, Lz):
    STATS["px"] += 1
    t, py = 0, ROY << 8          # py: height in 1/32 units, 8.8 fixed
    global LAST
    dya = abs(Dy)
    hit = 0
    far = h2 > 34 * 34                         # ray's closest approach misses the sphere: drop it
    for _ in range(MAXSTEP):
        if far and Dy >= 0: break              # nothing above to hit
        STATS["steps"] += 1
        e = t - b
        sd = 127 if (e > 0 or far) else sphd(e, h2)
        if Dy >= 0:                            # rising ray can't reach the floor
            if sd < 2: hit = 1; break
            if e > 0: break
            t += sd
        else:
            fp = py >> 8
            d = min(sd, fp)
            if d < 2:
                hit = 1 if sd < fp else 2
                break
            if (e > 0 or far) and RELAX:
                # only the floor is left: over-relaxed step d*(2-k), k=|Dy|/128 -> never overshoots
                d = 2 * d - (mulu(d, dya) >> 7)
            t += d
            py = s16(py - 2 * mulu(d, dya))
        if t >= TMAX: break
    LAST = hit
    if hit == 0:
        return FOG - (Dy >> 1) if Dy > 0 else FOG
    if hit == 1:
        DL = asr7(muls(Dx, Lx) + muls(Dy, Ly) + muls(Dz, Lz))
        tt = min(t, 255)
        val = (mulsu(DL, tt) >> 7) - ocL
        val = max(0, min(33, val))
        return min(255, AMB + val * 7)
    # floor
    if t >= 256:
        f = min(255, (t - 256) >> 1)
        return FOG + (mulu(LIT - FOG, 255 - f) >> 8)
    cpx = -(mulsu(Dx, t) >> 7)
    cpz = -(ROZ + (mulsu(Dz, t) >> 7))
    res = 255
    if abs(cpx) <= 127 and abs(cpz) <= 127:
        bL = s16(muls(cpx, Lx) + cyLy + muls(cpz, Lz)) >> 7
        if bL > 0:
            h2 = (sqc(rnd7(muls(cy, Lz) - muls(cpz, Ly))) + sqc(rnd7(muls(cpz, Lx) - muls(cpx, Lz)))
                  + sqc(rnd7(muls(cpx, Ly) - muls(cy, Lx))))
            s = 8
            for _ in range(0 if h2 >= 57 * 57 else 12):
                STATS["sh"] += 1
                sd = sphd(s - bL, h2)
                if sd < 1:
                    res = 0; break
                r = min(255, mulu(sd, INV[s]))
                res = min(res, r)
                s += max(3, min(40, sd))
                if s >= 200: break
    return AMB + (mulu(res, LIT - AMB) >> 8)

# screen coordinates (Q6 with 8 fraction bits), u in [-1,1], v aspect-corrected
UU0 = int(round(256 * 64 * 0.8 * (-1 + 1 / W)))
DUU = int(round(256 * 64 * 0.8 * (2 / W)))
VSC = 0.8 * (H / W) * (7 / 8)
VV0 = int(round(256 * 64 * VSC * (1 - 1 / H)))
DVV = -int(round(256 * 64 * VSC * (2 / H)))

if __name__ == "__main__":
    from PIL import Image
    frames = [frame(f) for f in (0, 4, 8, 12)]
    print({k: v / STATS["px"] for k, v in STATS.items()})
    g = np.concatenate(frames, 1)
    g = (255 * (g / 255) ** (1 / 1.8)).astype("uint8")
    Image.fromarray(g).resize((g.shape[1] * 4, g.shape[0] * 4), 0).save("ref.png")
