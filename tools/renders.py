"""python3 tools/renders.py   (after `make`)  -> renders/*.png, renders/realtime.gif
Screens are captured from the ROMs running in jsnes; the emulator's palette is
replaced by neutral greys at the luminances the dither tables were built for."""
import subprocess, sys, numpy as np
from PIL import Image, ImageDraw
sys.path.insert(0, "src")
import ref_fast, ref_turbo

def grab(*args):
    out = "build/grab.rgb"
    subprocess.run(["node", "tools/grab.mjs", args[0], out, *map(str, args[1:])], check=True)
    f = np.fromfile(out, dtype=np.uint8).reshape(-1, 240, 256, 3).astype(int).sum(-1) // 3
    return np.select([f < 40, f < 150, f < 240], [0, 0x66, 0xAD], 0xFF).astype("uint8")

def label(img, text, h=14):
    im = Image.new("L", (img.shape[1], img.shape[0] + h), 0)
    im.paste(Image.fromarray(img), (0, h))
    ImageDraw.Draw(im).text((3, 1), text, fill=255)
    return np.array(im)

def tone(img):                                   # linear intensity -> display grey, 4x upscale
    g = (255 * (np.clip(img, 0, 255) / 255) ** (1 / 1.8)).astype("uint8")
    return np.kron(g, np.ones((4, 4), "uint8"))

turbo = grab("roms/raymarch_turbo.nes", "scene", "build/rm_turbo.lbl", 32)
fast = grab("roms/raymarch_fast.nes", "scene", "build/rm_fast.lbl", 32)

# 1. eight frames of the turbo ROM
pick = [0, 4, 8, 12, 16, 20, 24, 28]
Image.fromarray(np.concatenate([np.concatenate([turbo[i] for i in pick[:4]], 1),
                                np.concatenate([turbo[i] for i in pick[4:]], 1)], 0)).save("renders/turbo_frames.png")

# 2. what the NES shows: fast ROM vs turbo ROM
rows = [np.concatenate([label(fast[i], f"fast ROM, frame {i}"), label(turbo[i], f"turbo ROM, frame {i}")], 1) for i in (2, 12, 22)]
Image.fromarray(np.concatenate(rows, 0)).save("renders/screen_fast_vs_turbo.png")

# 3. accuracy before the 4-grey quantiser: float ground truth vs the two integer renderers
rows = []
for i in (2, 12, 22):
    t = ref_turbo.truth(i); a = ref_fast.frame(i); b = ref_turbo.frame(i)
    e = lambda p: np.sqrt(((p - t) ** 2).mean())
    rows.append(np.concatenate([label(tone(t), "float ground truth"), label(tone(a), f"fast (8-bit)  rmse {e(a):.1f}"),
                                label(tone(b), f"turbo  rmse {e(b):.1f}")], 1))
Image.fromarray(np.concatenate(rows, 0)).save("renders/accuracy.png")

# 4. real time, side by side: 13 s at 10 fps
panes = [("brute  7.8 s/frame", "roms/raymarch_brute.nes"), ("fast  2.3 s/frame", "roms/raymarch_fast.nes"),
         ("turbo  0.4 s/frame", "roms/raymarch_turbo.nes")]
caps = [grab(rom, "time", 6, 130) for _, rom in panes]
frames = [Image.fromarray(np.concatenate([label(c[i], name) for (name, _), c in zip(panes, caps)], 1)) for i in range(130)]
frames[0].save("renders/realtime.gif", save_all=True, append_images=frames[1:], duration=100, loop=0, optimize=True)
print("renders written")
