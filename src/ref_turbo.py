"""Integer reference for the TURBO raymarcher ROM (rm_turbo.s).

Same scene, camera, light and shading model as ref_fast.py, restructured so the
6502 does far less work per ray and keeps more precision where it shows.
Every operation maps 1:1 onto the assembly; tools/check.py compares the ROM's
nametable against frame() bit for bit.

Units: world 1.0 = 32 "units".  Lengths near the sphere are carried in quarter
units (1/128 world), squared lengths as (quarter units)^2 in 16 bits.

What changed relative to ref_fast.py (README has the reasoning):
  * separable setup: |oc x Du|^2 = row term + column term, so "can this ray touch
    the sphere?" is one 16-bit add and a compare against a 1/|ray|^2 table
  * the sphere march keeps only its distance to closest approach, in 8 bits
  * the floor is resolved per row (the camera has no roll): depth, fog and the z
    part of every shadow term are row constants; x costs one multiply
  * the soft-shadow march starts at the shadow ray's closest approach (k*sd/s is
    strictly decreasing before it) and stops as soon as the ratio turns back up
  * hit ids are sphere / not-sphere and floor fog meets the sky colour at the
    horizon, so the horizon no longer forces refinement
  * the camera never moves, so its per-row / per-column ray terms are constants
"""
import numpy as np, math

R = 32
ROY, ROZ = 48, -112
AMB, LIT, FOG = 24, 170, 80
THRESH = 40
COSE, SINE = 105, 73          # cos/sin 35deg, Q7
W, H = 64, 60
EPS4 = 2                      # hit when closer than 2 quarter units
FARX = 130 * 130              # (R + 1/2)^2 in quarter units^2: beyond it, no hit possible
LITHI = 0xCB                  # shadow ray passing >= ~57 units from the centre: fully lit
QMAX = 132                    # 33 units of R*(N.L), in quarter units
LITV = AMB + ((255 * (LIT - AMB)) >> 8)
QUANT = "anchored"             # output quantiser (quant.py)

# ---------------- math tables ------------------------------------------------------
SIN = [int(round(127 * math.sin(2 * math.pi * i / 256))) for i in range(256)]
BOB = [int(round(20 * abs(math.sin(math.pi * i / 16)))) for i in range(16)]
SQ4 = [c * c for c in range(256)]                                   # 16-bit squares
SDT4 = [max(0, int(round(math.sqrt(256 * i + 128))) - 4 * R) for i in range(256)]  # sqrt - R
INVL = [min(255, int(round(255 / math.sqrt(1 + i / 256)))) for i in range(256)]    # 1/|ray|
IL2 = [(v * v) >> 8 for v in INVL]
FTX = [min(65535, -(-FARX * 256 // v)) for v in IL2]                # far iff HX >= FTX[idx]
INV4 = [255 if s < 8 else min(255, int(round(510 / s))) for s in range(256)]
SHADE = [min(255, AMB + int(round(q * 7 / 4))) for q in range(QMAX + 1)]
SHADOWV = [AMB + ((r * (LIT - AMB)) >> 8) for r in range(256)]

def s8(x):
    assert -128 <= x <= 127, x
    return x
def u8(x):
    assert 0 <= x <= 255, x
    return x
def s16(x):
    assert -32768 <= x <= 32767, x
    return x
def u16(x):
    assert 0 <= x <= 65535, x
    return x
def asr7(x): return s8(s16(x) >> 7)
def rnd(x, n): return (s16(x) + (1 << (n - 1))) >> n
def sat4(c): return 0xFFFF if abs(c) > 255 else SQ4[abs(c)]
def absc5(v):                                   # square of |v|/32 rounded, saturating
    c = (abs(s16(v)) + 16) >> 5
    return 0xFFFF if c > 255 else SQ4[c]

# ---------------- static camera tables (constants in ROM) --------------------------
FWD = np.array([0.0, -13 / 64, 63 / 64])
UP = np.array([0.0, 124 / 127, 27 / 127])
USC = 0.8
VSC = 0.8 * (H / W) * (7 / 8)                 # 8:7 pixel aspect

C_UU7, C_UU15, C_C8, C_SQC2 = [], [], [], []
for x in range(W + 1):
    uu = USC * ((2 * x + 1) / W - 1)
    C_UU7.append(s8(round(uu * 128)))
    C_UU15.append(s16(round(uu * 32768)))
    C_C8.append(u8(round(256 * uu * uu)))
    C_SQC2.append(min(65535, round((4 * 112 * uu) ** 2)))
R_DUY7, R_DZ9, R_R8, R_K1, R_K2, R_K3, R_CLS, R_S, R_CPZ, R_FOG = ([] for _ in range(10))
for y in range(H + 1):
    vv = VSC * (1 - (2 * y + 1) / H)
    d = FWD + vv * UP
    duy, duz = d[1], d[2]
    R_DUY7.append(s8(round(duy * 128)))
    R_DZ9.append(s8(round((duz - 1) * 512)))
    R_R8.append(min(255, max(0, round(256 * (duy * duy + duz * duz - 1)))))
    R_K1.append(s16(round(448 * duy)))        # 4 * 112 * Duy   (quarter units)
    R_K2.append(s16(round(448 * duz)))        # 4 * 112 * Duz
    R_K3.append(s16(round(duy * SINE * 128))) # Duy * Ly, Q14
    cls, S, cpz, fogv = 0, 1, 0, 0
    if R_DUY7[-1] < 0:
        t = ROY / -duy                        # depth along the row
        cz = 112 - ROY * duz / -duy           # sphere centre minus floor point, z
        if t >= 255.5:
            cls = 1                           # far floor: a fog row
            f = min(255.0, (t - 256) / 2)
            fogv = int(round(FOG + (LIT - FOG) * (255 - max(0.0, f)) / 256))
        elif cz < -127:
            cls = 3                           # near, but beyond shadow range: lit row
        else:
            cls = 2
            S = u8(round(t)); cpz = s8(round(cz))
    R_CLS.append(cls); R_S.append(S); R_CPZ.append(cpz); R_FOG.append(fogv)
NEAR0 = R_CLS.index(2)                         # first row with shadow terms

STATS = {}
def stat(k, n=1): STATS[k] = STATS.get(k, 0) + n

def frame(fr, every_pixel=False):
    th = (fr * 8) & 255
    cy = R + BOB[fr & 15]
    Lx = asr7(SIN[(th + 64) & 255] * COSE)
    Lz = asr7(SIN[th] * COSE)
    Ly = SINE
    ocy = cy - ROY
    OCL = s16(ocy * Ly + 112 * Lz)             # (oc . L), units * 128
    CYLX, CYLY, CYLZ = cy * Lx, cy * Ly, cy * Lz

    H2CX, COLL = [], []
    for x in range(W + 1):
        c3 = rnd(-ocy * C_UU7[x], 5)
        H2CX.append(min(65535, C_SQC2[x] + sat4(c3)))
        COLL.append(s16((C_UU15[x] * Lx) >> 8))                    # uu * Lx, Q14
    BUN4, H2RX, ROWL, BLR, HA, ZLX = ([0] * (H + 1) for _ in range(6))
    for y in range(H + 1):
        BUN4[y] = s16(R_K2[y] + rnd(ocy * R_DUY7[y], 5))           # 4 * (oc . Du)
        c1 = 4 * ocy + rnd(ocy * R_DZ9[y], 7) - R_K1[y]            # 4 * (oc x Du).x
        H2RX[y] = sat4(c1)
        ROWL[y] = s16(R_K3[y] + (Lz << 7) + rnd(Lz * R_DZ9[y], 2)) # Duy*Ly + Duz*Lz, Q14
        if R_CLS[y] == 2:
            cpz = R_CPZ[y]
            BLR[y] = s16(CYLY + cpz * Lz)
            HA[y] = absc5(CYLZ - cpz * Ly)
            ZLX[y] = cpz * Lx

    def floor_near(x, y):
        if (HA[y] >> 8) >= LITHI:
            stat("floor_rowlit"); return LITV
        stat("floor_pt")
        cpx = -((C_UU7[x] * R_S[y]) >> 7)
        if abs(cpx) > 127: return LITV
        bL = s16(cpx * Lx + BLR[y]) >> 7
        if bL <= 0: return LITV
        hx = HA[y] + absc5(ZLX[y] - cpx * Lz)
        if hx >= 65536: return LITV
        hx += absc5(cpx * Ly - CYLX)
        if hx >= 65536 or (hx >> 8) >= LITHI: return LITV
        stat("shadow_march")
        res = 255
        s = max(8, u8(bL))                 # k*sd/s only falls before closest approach
        while s < 200:
            e = s - bL
            if e >= 54: break              # sd > 22 > s/8 out here: cannot matter
            X = SQ4[4 * e] + hx
            if X >= 65536: break
            sd = SDT4[X >> 8]
            if sd >= 100: break
            stat("sh_steps")
            r = min(255, sd * INV4[s])
            if r >= res: break             # past the minimum
            res = r
            if r == 0: break
            s += max(3, sd >> 2)
        return SHADOWV[res]

    cache = {}
    def ray(x, y):
        if (x, y) in cache: return cache[x, y]
        stat("rays")
        idx = min(255, C_C8[x] + R_R8[y])
        HX = H2RX[y] + H2CX[x]
        res = None
        if HX < 65536 and HX < FTX[idx] and BUN4[y] > 0:
            stat("near")
            il = INVL[idx]
            b4 = ((BUN4[y] & 255) * il >> 8) + (il if BUN4[y] >> 8 else 0)
            assert BUN4[y] < 512 and b4 < 512
            H2X = u16((HX >> 8) * IL2[idx] + ((HX & 255) * IL2[idx] >> 8))
            ae = 128 if b4 >= 216 else b4  # first step: |e| - R is a safe bound far out
            while True:
                stat("steps")
                sd = SDT4[u16(SQ4[ae] + H2X) >> 8]
                if sd < EPS4:
                    t2 = max(1, u8((b4 - ae) >> 1))                 # hit distance, half units
                    DuL = s16(COLL[x] + ROWL[y])
                    DL = s16((DuL >> 8) * il + ((DuL & 255) * il >> 8))        # D.L, Q14
                    v = s16((DL >> 8) * t2 + ((DL & 255) * t2 >> 8)) - OCL     # R*(N.L) * 128
                    q = 0 if v < 0 else min(QMAX, v >> 5)
                    res = (SHADE[q], 1); stat("sphere")
                    break
                if sd > ae: break          # passed closest approach: miss
                ae -= sd
        if res is None:
            cls = R_CLS[y]
            if cls == 0:
                stat("sky")
                res = (FOG - ((R_DUY7[y] * INVL[idx]) >> 9), 0)
            elif cls == 1:
                stat("fogrow"); res = (R_FOG[y], 0)
            elif cls == 3:
                stat("litrow"); res = (LITV, 0)
            else:
                res = (floor_near(x, y), 0)
        cache[x, y] = res
        return res

    if every_pixel:
        return np.array([[ray(x, y)[0] for x in range(W)] for y in range(H)])
    img = np.zeros((H, W), int)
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
            if uni(G[0, 0], G[0, 4], G[4, 0], G[4, 4]):
                stat("cell_smooth")
                i = G[0, 0][1]
                G[0, 2] = (av(G[0, 0][0], G[0, 4][0]), i); G[2, 0] = (av(G[0, 0][0], G[4, 0][0]), i)
                G[2, 4] = (av(G[0, 4][0], G[4, 4][0]), i); G[4, 2] = (av(G[4, 0][0], G[4, 4][0]), i)
                G[2, 2] = (av(G[0, 2][0], G[4, 2][0]), i)
            else:
                stat("cell_detail")
                for (dy, dx) in ((0, 2), (2, 0), (2, 2), (2, 4), (4, 2)):
                    G[dy, dx] = ray(x0 + dx, y0 + dy)
            for sy in (0, 2):
                for sx in (0, 2):
                    A, B, C, D = G[sy, sx], G[sy, sx + 2], G[sy + 2, sx], G[sy + 2, sx + 2]
                    if uni(A, B, C, D):
                        tr, bl, br = av(A[0], B[0]), av(A[0], C[0]), av(av(A[0], B[0]), av(C[0], D[0]))
                    else:
                        stat("sub_detail")
                        tr, bl, br = ray(x0 + sx + 1, y0 + sy)[0], ray(x0 + sx, y0 + sy + 1)[0], ray(x0 + sx + 1, y0 + sy + 1)[0]
                    yy, xx = y0 + sy, x0 + sx
                    img[yy, xx], img[yy, xx + 1], img[yy + 1, xx], img[yy + 1, xx + 1] = A[0], tr, bl, br
    return img

def truth(fr):
    """float ground truth of the same scene and shading model (for judging accuracy)"""
    th = (fr * 8) & 255; cy = R + BOB[fr & 15]
    L = np.array([asr7(SIN[(th + 64) & 255] * COSE), SINE, asr7(SIN[th] * COSE)]) / 128
    img = np.zeros((H, W))
    ro = np.array([0, ROY, ROZ], float); c = np.array([0, cy, 0], float); oc = c - ro
    for y in range(H):
        vv = VSC * (1 - (2 * y + 1) / H)
        for x in range(W):
            uu = USC * ((2 * x + 1) / W - 1)
            Du = FWD + vv * UP + np.array([uu, 0, 0]); D = Du / np.linalg.norm(Du)
            b = oc @ D; h2 = oc @ oc - b * b
            if b > 0 and h2 < R * R:
                t = b - math.sqrt(R * R - h2)
                v = AMB + 7 * min(33, max(0, ((ro + t * D - c) @ L)))
            elif Du[1] < 0:
                t = ROY / -Du[1]
                if t >= 256:
                    v = FOG + (LIT - FOG) * (255 - min(255, (t - 256) / 2)) / 256
                else:
                    p = ro + (ROY / -D[1]) * D; cp = c - p; bL = cp @ L
                    hh = math.sqrt(max(0, cp @ cp - bL * bL)); res = 1.0
                    for s in np.arange(8, 200, 0.25):
                        sd = math.sqrt((s - bL) ** 2 + hh * hh) - R
                        if sd <= 0: res = 0; break
                        res = min(res, 8 * sd / s)
                    v = AMB + res * (LIT - AMB) * 255 / 256
            else:
                v = FOG - D[1] * 64
            img[y, x] = v
    return img

if __name__ == "__main__":
    from PIL import Image
    frames = [frame(f) for f in (0, 4, 8, 12)]
    print({k: round(v / 4, 1) for k, v in sorted(STATS.items())})
    g = np.concatenate(frames, 1)
    g = (255 * (g / 255) ** (1 / 1.8)).astype("uint8")
    Image.fromarray(g).resize((g.shape[1] * 4, g.shape[0] * 4), 0).save("../build/ref_turbo.png")
