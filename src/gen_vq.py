"""Emit ROM data for the VQ-distilled raymarcher + exact simulation of what the NES shows."""
import numpy as np, sys
d = np.load(sys.argv[1] if len(sys.argv) > 1 else "vq256.npz")
C, k, s = d["C"], d["k"], d["s"]
K, NA = C.shape
H, W = 60, 64
CB = np.clip(np.round(C * 255 * 0.915), 0, 255).astype(int)            # codebook bytes

# NES 2C02 grey ramp, approx display luminance of $0F,$00,$10,$30
LUM = np.array([0, 0x66, 0xAD, 0xFF])
BAYER = np.array([0, 2, 3, 1])          # TL TR BL BR
Q = np.zeros((4, 256), int)
for pos in range(4):
    thr = (BAYER[pos] + 0.5) / 4
    for v in range(256):
        i = min(np.searchsorted(LUM, v, side="right") - 1, 2)
        f = (v - LUM[i]) / (LUM[i + 1] - LUM[i])
        Q[pos, v] = i + (1 if f > thr else 0)

L = []; e = L.append
def bytes_(name, vals, align=False):
    if align: e(".align 256")
    e(f"{name}:")
    for i in range(0, len(vals), 32):
        e("  .byte " + ",".join(f"${int(x) & 0xFF:02X}" for x in vals[i:i + 32]))
e('.segment "RODATA"')
bytes_("CB", CB.reshape(-1), True)
for pos in range(4):
    bytes_(f"Q{pos}", Q[pos] << (2 * pos), True)
e(f"KHI: .byte " + ",".join(f">(CB+${(j >> 2) * 256:04X})" for j in range(K)))
bytes_("KLO", [(j & 3) << 6 for j in range(K)])
bytes_("PH", s)          # pixel phase  (X[p,t] ~ C[k, t+s])
bytes_("CK", k)          # pixel code
open("vqdata.s", "w").write("\n".join(L) + "\n")

def nes_levels(t):
    lv = np.zeros((H, W), int)
    for y in range(H):
        for x in range(W):
            p = y * W + x
            v = CB[k[p], (t + s[p]) & 63]
            lv[y, x] = Q[(y & 1) * 2 + (x & 1), v]
    return lv
np.save("Qvq.npy", Q)
if "--preview" in sys.argv:
    from PIL import Image
    rows = []
    for t in (0, 12, 24, 40):
        rows.append(np.concatenate([(d["target"][t] * 255).astype(int), LUM[nes_levels(t)]], 1))
    img = np.concatenate(rows, 0).astype("uint8")
    Image.fromarray(img).resize((img.shape[1] * 4, img.shape[0] * 4), 0).save("prev_vq.png")
