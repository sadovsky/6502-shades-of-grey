"""Distill the raymarcher into a shift-invariant learned codebook.

Camera is fixed and only the light moves, so each pixel's whole behaviour is a
64-sample 'light response' curve r_p(theta). We learn K prototype curves c_k and
give every pixel a latent (k_p, phase_p) such that r_p(theta) ~ c_k(theta+phase).
(Shift-invariant k-means / a tiny VQ autoencoder with a shared decoder.)
"""
import numpy as np, sys
K = int(sys.argv[1]) if len(sys.argv) > 1 else 256
GAMMA = 1 / 1.8
Y = np.load("teacher.npy") ** GAMMA           # display-space target [NA,H,W]
NA, H, W = Y.shape
X = Y.reshape(NA, -1).T                         # [P, 64]
P = X.shape[0]
rng = np.random.default_rng(0)
Xf = np.fft.fft(X, axis=1)

def assign(C):
    Cf = np.fft.fft(C, axis=1)
    best_e = np.full(P, np.inf); best_k = np.zeros(P, int); best_s = np.zeros(P, int)
    cn = (C ** 2).sum(1)
    xn = (X ** 2).sum(1)
    for k0 in range(0, K, 32):
        # corr[p,k,s] = sum_t X[p,t] C[k,t+s]... via FFT
        corr = np.fft.ifft(np.conj(Xf)[:, None, :] * Cf[None, k0:k0 + 32, :], axis=2).real  # [P,k,s]
        err = xn[:, None, None] + cn[None, k0:k0 + 32, None] - 2 * corr
        flat = err.reshape(P, -1)
        i = flat.argmin(1); e = flat[np.arange(P), i]
        upd = e < best_e
        best_e[upd] = e[upd]; best_k[upd] = k0 + i[upd] // NA; best_s[upd] = i[upd] % NA
    return best_k, best_s, best_e

# init: k-means++-ish from random pixels
C = X[rng.choice(P, K, replace=False)].copy()
for it in range(40):
    k, s, e = assign(C)
    # aligned[p, t] = X[p, t - s]  so that  X[p,t] ~ C[k, t + s]
    idx = (np.arange(NA)[None, :] - s[:, None]) % NA
    Al = X[np.arange(P)[:, None], idx]
    for j in range(K):
        m = k == j
        if m.any():
            C[j] = Al[m].mean(0)
        else:                                      # re-seed dead code with worst pixel
            w = e.argmax(); C[j] = X[w]; e[w] = 0
    if it % 5 == 0 or it == 39:
        print(it, "rmse %.4f" % np.sqrt(e.mean() / NA), flush=True)

k, s, e = assign(C)
recon = C[k[:, None], (np.arange(NA)[None, :] + s[:, None]) % NA]   # [P,64]
print("final rmse (display space) %.4f" % np.sqrt(((recon - X) ** 2).mean()))
np.savez(f"vq{K}.npz", C=C, k=k, s=s, recon=recon.T.reshape(NA, H, W), target=Y)
