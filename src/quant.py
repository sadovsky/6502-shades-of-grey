"""Linear intensity (0..255) -> one of 4 NES greys per "pixel", with a 2x2 ordered
dither.  Q[pos][v] is the 2-bit level for dither position pos (TL, TR, BL, BR).

classic(): the original mapping -- gamma 1.8, then dither between the display
           luminances of $0F / $00 / $10 / $30.
anchored(): tone-map so the scene's big flat tones land exactly ON a hardware
           grey (ambient -> $0F, fog/sky horizon -> $00, lit floor -> $10,
           highlight -> $30) and only real gradients are dithered.
"""
import numpy as np
BAYER = [0, 2, 3, 1]
LUM = np.array([0, 0x66, 0xAD, 0xFF])

def _dither(level):                      # level: float 0..3 per intensity
    Q = np.zeros((4, 256), int)
    for pos in range(4):
        for v in range(256):
            i = min(int(level[v]), 2); f = level[v] - i
            Q[pos, v] = i + (1 if f > (BAYER[pos] + 0.5) / 4 else 0)
    return Q

def classic():
    g = 255 * (np.arange(256) / 255) ** (1 / 1.8)
    i = np.minimum(np.searchsorted(LUM, g, side="right") - 1, 2)
    return _dither(i + (g - LUM[i]) / (LUM[i + 1] - LUM[i]))

def anchored(amb=24, fog=80, lit=169, dark=0.0):
    return _dither(np.interp(np.arange(256), [0, amb, fog, lit, 255], [0, dark, 1, 2, 3]))

def tiles(Q, img):                       # 60x64 intensities -> 30x32 tile indices
    return Q[0][img[0::2, 0::2]] | Q[1][img[0::2, 1::2]] << 2 | Q[2][img[1::2, 0::2]] << 4 | Q[3][img[1::2, 1::2]] << 6

def screen(Q, img):                      # what the TV shows: 240x256 grey image
    lv = np.zeros(img.shape, int)
    for pos, (dy, dx) in enumerate([(0, 0), (0, 1), (1, 0), (1, 1)]):
        lv[dy::2, dx::2] = Q[pos][img[dy::2, dx::2]]
    return np.kron(LUM[lv], np.ones((4, 4), int)).astype("uint8")
