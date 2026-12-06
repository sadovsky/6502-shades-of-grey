"""Distill the raymarcher into an NES-shaped network.

  out(x, y, t) = b2 + sum_j w2_j * relu( a_j * u_x  +  R[y, j]  +  A[t, j] )

Only the x-term must be linear (the 6502 walks x with one 16-bit add per unit),
so the row term R and the light-angle term A are free lookup tables.
"""
import numpy as np, sys
from teacher import uv, W, H, NA

HD = int(sys.argv[1]) if len(sys.argv) > 1 else 32
STEPS = int(sys.argv[2]) if len(sys.argv) > 2 else 6000
rng = np.random.default_rng(1)
Y = np.load("teacher.npy")               # [NA,H,W]
u, v = uv()

p = {
    "al": np.tile(rng.normal(0, 2.0, HD), (NA, 1)),   # slope per angle
    "be": np.zeros((H, HD)),                           # slope per row
    "R": (v[:, None] * rng.normal(0, 2.0, HD)[None]) + rng.normal(0, .3, (H, HD)),
    "A": rng.normal(0, .5, (NA, HD)),
    "w2": rng.normal(0, .3, HD),
    "b2": np.array([0.3]),
}
m = {k: np.zeros_like(x) for k, x in p.items()}
s = {k: np.zeros_like(x) for k, x in p.items()}

def forward(p, ts):
    slope = p["al"][ts][:, None, None, :] + p["be"][None, :, None, :]
    pre = (slope * u[None, None, :, None]
           + p["R"][None, :, None, :] + p["A"][ts][:, None, None, :])
    hid = np.maximum(pre, 0)
    return pre, hid, hid @ p["w2"] + p["b2"][0]

lr0 = 3e-3
for step in range(STEPS + 1):
    ts = rng.choice(NA, 8, replace=False)
    pre, hid, out = forward(p, ts)
    err = out - Y[ts]
    n = err.size
    g_out = 2 * err / n
    g = {"w2": np.einsum("tyxh,tyx->h", hid, g_out), "b2": np.array([g_out.sum()])}
    g_pre = g_out[..., None] * p["w2"] * (pre > 0)
    gu = np.einsum("tyxh,x->tyh", g_pre, u)
    gal = np.zeros_like(p["al"]); gal[ts] = gu.sum(1); g["al"] = gal
    g["be"] = gu.sum(0)
    g["R"] = g_pre.sum((0, 2))
    gA = np.zeros_like(p["A"]); gA[ts] = g_pre.sum((1, 2)); g["A"] = gA
    lr = lr0 * 0.5 * (1 + np.cos(np.pi * step / STEPS))
    for k in p:
        m[k] = .9 * m[k] + .1 * g[k]; s[k] = .999 * s[k] + .001 * g[k] ** 2
        p[k] -= lr * (m[k] / (1 - .9 ** (step + 1))) / (np.sqrt(s[k] / (1 - .999 ** (step + 1))) + 1e-8)
    if step % 500 == 0:
        print(step, "rmse %.4f" % np.sqrt((err ** 2).mean()), flush=True)

_, _, full = forward(p, np.arange(NA))
print("final rmse %.4f" % np.sqrt(((full - Y) ** 2).mean()))
np.savez(f"studentB{HD}.npz", **p)
np.save(f"studentB{HD}_out.npy", full)
