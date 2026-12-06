"""Teacher: a real sphere-traced raymarcher (numpy).
Scene: unit sphere resting on a floor, light orbiting at fixed elevation,
lambert + soft raymarched shadows + distance fog.
Renders W x H 'NES pixels' for NA light angles -> array [NA, H, W] in [0,1].
"""
import numpy as np

W, H, NA = 64, 60, 64
ELEV = np.radians(32)

def sdf(p):
    sph = np.linalg.norm(p - np.array([0.0, 1.0, 0.0]), axis=-1) - 1.0
    flo = p[..., 1]
    return np.minimum(sph, flo), (sph < flo)

def march(ro, rd, tmax=30.0, steps=96):
    t = np.zeros(rd.shape[:-1])
    hit = np.zeros(t.shape, bool)
    for _ in range(steps):
        d, _ = sdf(ro + rd * t[..., None])
        hit |= d < 1e-3
        t = np.where(hit, t, t + d)
        t = np.minimum(t, tmax)
    return t, hit

def normal(p, e=1e-3):
    n = np.stack([
        sdf(p + np.array([e, 0, 0]))[0] - sdf(p - np.array([e, 0, 0]))[0],
        sdf(p + np.array([0, e, 0]))[0] - sdf(p - np.array([0, e, 0]))[0],
        sdf(p + np.array([0, 0, e]))[0] - sdf(p - np.array([0, 0, e]))[0]], -1)
    return n / np.linalg.norm(n, axis=-1, keepdims=True)

def soft_shadow(p, L, k=10.0, steps=64):
    res = np.ones(p.shape[:-1]); t = np.full(res.shape, 0.02)
    for _ in range(steps):
        d, _ = sdf(p + L * t[..., None])
        res = np.minimum(res, np.clip(k * d / t, 0, 1))
        t = t + np.clip(d, 0.02, 0.5)
    return res

def uv():
    u = ((np.arange(W) + 0.5) / W) * 2 - 1
    v = -(((np.arange(H) + 0.5) / H) * 2 - 1) * (H / W) * (7 / 8)  # NES px aspect
    return u, v

def render():
    u, v = uv()
    U, V = np.meshgrid(u, v)
    ro = np.array([0.0, 1.6, -4.2])
    fwd = np.array([0, 0.75, 0]) - ro; fwd /= np.linalg.norm(fwd)
    right = np.cross([0, 1, 0], fwd); right /= np.linalg.norm(right)
    up = np.cross(fwd, right)
    rd = fwd + 0.75 * (U[..., None] * right + V[..., None] * up)
    rd /= np.linalg.norm(rd, axis=-1, keepdims=True)
    t, hit = march(ro, rd)
    p = ro + rd * t[..., None]
    n = normal(p)
    _, is_sph = sdf(p)
    out = np.zeros((NA, H, W))
    for a in range(NA):
        th = 2 * np.pi * a / NA
        L = np.array([np.cos(th) * np.cos(ELEV), np.sin(ELEV), np.sin(th) * np.cos(ELEV)])
        dif = np.clip((n * L).sum(-1), 0, 1)
        sh = soft_shadow(p + n * 2e-3, L)
        col = 0.08 + 0.95 * dif * sh
        col = np.where(is_sph, col, col * 0.95)
        fog = np.exp(-0.06 * np.maximum(t - 4, 0))
        col = col * fog + 0.06 * (1 - fog)
        sky = 0.10 + 0.12 * np.clip(V, 0, 1)
        out[a] = np.where(hit, col, sky)
    return np.clip(out, 0, 1)

if __name__ == "__main__":
    img = render()
    np.save("teacher.npy", img)
    print(img.shape, img.min(), img.max())
