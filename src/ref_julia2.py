"""Integer reference for raymarch_julia2.nes: the same renderer as ref_julia with c = (-1, 0.2, 0, 0)."""
import ref_julia as _J
_J.CR0, _J.CI0 = round(-1.0 * 4096), round(0.2 * 4096)
from ref_julia import *
