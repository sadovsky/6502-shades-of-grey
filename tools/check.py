"""python3 tools/check.py <ref module> <ntdump.json>
Compare nametables dumped by tools/bench.mjs with the Python integer reference:
every tile of every dumped frame must match."""
import sys, json, importlib, numpy as np
sys.path.insert(0, "src")
ref = importlib.import_module(sys.argv[1])
import quant
Q = getattr(quant, getattr(ref, "QUANT", "classic"))()
bad_total = 0
for d in json.load(open(sys.argv[2])):
    nt = np.array(d["nt"]).reshape(30, 32)
    img = ref.frame(d["fr"])
    exp = quant.tiles(Q, img)
    bad = np.argwhere(exp != nt)
    bad_total += len(bad)
    print(f"frame {d['fr']:3d}: {len(bad)} mismatching tiles", bad[:6].tolist() if len(bad) else "")
print("BIT-EXACT" if bad_total == 0 else f"MISMATCH ({bad_total} tiles)")
sys.exit(1 if bad_total else 0)
