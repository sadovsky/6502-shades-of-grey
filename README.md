# 6502 shades of grey

A ray marcher for the NES: a bouncing sphere on a floor, an orbiting light, N·L
shading and soft shadows marched through a signed distance field, on a stock
1.79 MHz 6502 with 2 KB of RAM and no multiply instruction. Mapper 0, four greys.

![brute, fast and turbo ROMs running side by side in real time](renders/realtime.gif)

*The three raymarcher ROMs in real time (captured from an emulator at 10 fps).*

## The ROMs

| ROM | What the 6502 does | Rays / frame | Time / frame |
|---|---|---|---|
| `raymarch_brute.nes` | Sphere-traces every pixel, every frame. | 3,840 | 7.8 s |
| `raymarch_fast.nes` | Same renderer with adaptive refinement, bounding tests and per-frame hoisting. | about 1,030 | 2.3 s |
| **`raymarch_turbo.nes`** | New here. Restructured around what is constant per row, per column and per frame. | about 865 | **0.40 s** (2.5 fps) |
| `raymarch_sdf.nes` | New here. A general marcher with no scene shortcuts: a distance function evaluated at a 3D point every step. Different scene (sphere, box, floor). | about 1,310 | 7.2 s |
| `raymarch_menger.nes` | New here. A three-level Menger sponge tumbling about two axes, with soft shadows. General point-based march. | about 1,890 | 11.2 s |
| `raymarch_julia.nes` | New here. A quaternion Julia set, `c = (-0.2, 0.8, 0, 0)`, spinning and morphing, with probe normals and soft shadows. 16-bit arithmetic. | about 1,400 | 68 s |
| `raymarch_julia2.nes` | The same code with `c = (-1, 0.2, 0, 0)`. | about 1,270 | 55 s |
| `raymarch_mlp.nes` | Not a raymarcher: a 32-unit MLP distilled from one, evaluated per pixel. | n/a | 2.5 s |
| `raymarch_vq.nes` | Not a raymarcher: a learned codebook of per-pixel light-response curves, one lookup per pixel. | n/a | 0.17 s (5.9 fps) |

Turbo is about 6× faster than fast and 20× faster than brute, and its picture is closer
to a floating-point render of the scene than either (see [Accuracy](#accuracy)).
Times are averages over the animation loop, measured in the jsnes emulator. Nothing here has been run on real hardware or a cycle-accurate
emulator yet.

Controls: **Left/Right** set the direction of time, **A** pauses, **Select**
cycles palettes. Turbo only: **B** switches between page flipping and drawing
on the visible page.

![eight frames of the turbo ROM](renders/turbo_frames.png)

## How the picture gets on screen

All ROMs share one display trick. The 64×60 "pixels" are 4×4 blocks of real
pixels, and one 8×8 background tile holds a 2×2 group of them in four greys.
Four pixels with four levels each is 4⁴ = 256 combinations, which is exactly
one pattern table. So the tile index *is* the four 2-bit levels, and no CHR-RAM
or tile streaming is needed. Levels come from a 2×2 ordered dither.

## From brute to fast

These two came with the original project and are kept unchanged.

- **Arithmetic.** Products use quarter-square tables, `ab = ⌊(a+b)²/4⌋ − ⌊(a−b)²/4⌋`.
  Square roots are table reads. Positions are in 1/32 world units, directions in Q7.
- **The march.** Per ray, find where it passes closest to the sphere (`b`) and the
  squared miss distance (`h²`, from a cross product). The sphere's distance along
  the ray is then `√(e² + h²) − R` with `e = t − b`. Step by the minimum of that
  and the height above the floor. Once the sphere is behind the ray, floor steps
  are over-relaxed by `(2 − |Dy|)`, which cannot overshoot a plane.
- **Soft shadows.** Floor hits march a second ray toward the light and keep the
  minimum of `k·d/t` (Inigo Quilez's penumbra estimate).
- **Fast adds** adaptive refinement (trace every 4th pixel, interpolate blocks
  whose corners agree, subdivide the rest), bounding tests (a ray whose closest
  approach misses the sphere skips the sphere term) and per-frame row and column
  tables.

## What turbo does differently

Profiling the fast ROM showed about 30% of the time in the primary march, 20% in
ray setup, 35% in floor shadows and 10% in refinement bookkeeping. Turbo goes
after all four. Every item below is in `src/rm_turbo.s`, with the matching
integer model in `src/ref_turbo.py`.

**1. One signed multiply table, and constant multipliers that cost 35 cycles.**
A single table of `⌊x²/4⌋` for x in −384…383 serves signed×signed, signed×unsigned
and unsigned×unsigned products. A multiplier is four zero-page pointers into it.
The light direction and the sphere height only change once per frame, so their
pointers are set once per frame, and multiplying anything by `Lx`, `Ly`, `Lz` or
`ocy` is `eor #$80, tay` plus four indirect loads. No sign fix-ups.

**2. Can this ray touch the sphere? One add and one compare.**
The camera looks down the z axis with no roll, so the un-normalised ray is
`Du = (u, Duy(row), Duz(row))` and the cross product with the vector to the
sphere centre separates:

    |oc × Du|² = (ocy·Duz − ocz·Duy)²  +  (ocz·u)² + (ocy·u)²
                 └──── row only ────┘     └─ column only ─┘

Both parts are tabulated once per frame. Per ray the sum is compared against a
256-entry table of `(R+½)² · |Du|²`, indexed by the same value that looks up
`1/|Du|`. Rays that cannot hit (about 73% of them) do no multiplies at all for
the sphere. Fast spent seven multiplies on every ray before it could ask.

**3. An 8-bit march.**
The march only needs `|e|`, the distance still to go to closest approach, which
fits in one byte in quarter units (1/128 world). A step is: add two table
squares, read `√ − R` from a table, compare, subtract. That is about 40 cycles. The
first step uses the bound `|e| − R`, which lands every distant ray on the
sphere of radius 2R for free.

**4. The floor is solved per row.**
With no camera roll, every pixel of a screen row hits the floor at the same
depth. Depth, fog and the floor point's z are row constants, and the far floor
is a row-constant colour. The floor point's x is one multiply. This replaces
the floor march entirely (see the note on what is still marched).

**5. Shadow setup: ten multiplies down to four.**
The shadow ray needs the floor point `cp`, `cp·L` and `|cp × L|²`, which cost
fast ten general multiplies. In turbo the point's z is a row constant and the
light is a frame constant, so the z halves of every term are tabulated per row
per frame. What is left per floor point is one multiply for x, then `cpx·Lx`,
`cpx·Lz` and `cpx·Ly` through the constant-multiplier pointers. Rows whose row term alone puts them outside the shadow corridor are
skipped with one compare.

**6. The shadow march starts where it matters.**
Along the shadow ray, `d(s) = √((s−b)² + h²) − R`. Before closest approach `d`
falls while `s` grows, so `k·d/s` is strictly decreasing and no sample there
can be the minimum. The march starts at closest approach and walks forward
until the ratio turns back up. `d/s` has a single minimum, so that is the end.
A shadow march now averages 1.5 distance evaluations. Per frame that is about
400 shadow samples where fast took about 2,400, and the penumbra is smoother,
because the samples no longer land at arbitrary offsets from the minimum.

**7. Sphere shading from separable terms.**
`D·L` is a column term plus a row term (both per-frame tables), times `1/|Du|`.
The hit distance is kept in half units and `R·(N·L) = t·(D·L) − oc·L` is
evaluated in 16 bits, giving 133 shading levels instead of 34.

**8. Cheaper refinement.**
Hit ids are just sphere or not-sphere, and the floor's fog reaches the sky
colour exactly at the horizon, so the horizon no longer forces every cell it
crosses to be traced pixel by pixel. Midpoints on an edge shared by two
detailed cells are traced once. A cell with four equal corners is filled from
one table lookup. Tiles are written straight into the NMI's upload queue.

**9. Page flipping.**
Frames are drawn into the hidden nametable and flipped by a marker in the
upload queue, so a frame is never seen half-drawn.

**10. A tone curve anchored to the hardware's greys.**
With gamma alone, the scene's large flat areas (lit floor, sky) fall between
two NES greys and the whole screen is dither. Turbo's quantiser is a piecewise
linear curve that puts the ambient level on black, the fog/horizon tone on
`$00`, the lit floor on `$10` and the highlight on `$30`. Flat areas come out
solid and only real gradients are dithered. This is a table change, with no
runtime cost.

![fast and turbo ROM screens](renders/screen_fast_vs_turbo.png)

Where the turbo frame goes (730,000 cycles): primary rays 33%, floor points
and their shadows 32%, refinement and tile assembly 27%, per-frame tables 6%,
NMI uploads 2.5%. Primary march steps fall from about 6,100 per frame to about
1,300.

## Accuracy

`ref_turbo.truth()` renders the same scene and shading model in floating
point. Root-mean-square error against it, in linear intensity (0–255) before
the 4-grey quantiser:

| | fast | turbo |
|---|---|---|
| RMSE vs float | 20.5 | 9.1 |

![float ground truth, fast and turbo before quantisation](renders/accuracy.png)

The gain comes from carrying lengths in quarter units, a tighter hit threshold
(1/64 world instead of 1/16, which had inflated the sphere by 6%), and row
terms that are no longer truncated to 8 bits before use.

## What is still marched, and what is not

Turbo is a hybrid, and it is worth being exact about which parts are which.

- **Marched:** primary rays that can reach the sphere sphere-trace its distance
  field until they hit or pass closest approach. Floor points march a shadow
  ray through the same field.
- **Not marched:** the floor. It is a plane under a camera with no roll, and
  turbo intersects it per row. The brute and fast ROMs do march it.
- **Baked:** the camera never moves, so its 65 per-column and 61 per-row ray
  constants are in ROM. Everything that depends on the sphere or the light is
  recomputed every frame. Brute and fast compute the camera terms at runtime
  too.
- **Not the same picture as fast.** Same scene and shading model, but fog is
  by row depth instead of ray length, the precision and thresholds differ, and
  the tone curve is new.

## Verification

Each raymarcher ROM has a Python model of its integer arithmetic.
`make verify` runs the ROMs headless, dumps the nametable after every frame and
compares it with the model tile for tile:

    turbo  32 frames  BIT-EXACT
    sdf     4 frames  BIT-EXACT
    menger  3 frames  BIT-EXACT
    julia   1 frame   BIT-EXACT
    julia2  1 frame   BIT-EXACT
    fast    8 frames  BIT-EXACT
    brute   2 frames  BIT-EXACT

The brute and fast ROMs rebuild byte-identical to the originals. The two
learned ROMs in `roms/` are the original builds. `make learned` retrains them
into `build/`; a retrain of the codebook ROM here came out with the same error
(0.0075 RMS) but was not byte-identical.

## Build

Needs [cc65](https://cc65.github.io/), Python 3 with numpy and Pillow, and
Node (only for `verify`, `profile` and `renders`).

    make            # roms/raymarch_{turbo,fast,brute}.nes
    make verify     # bit-exact check against the Python models, with timings
    make profile    # cycle profile of the turbo ROM by routine
    make renders    # regenerate renders/

## Ideas not tried yet

- **Mirror symmetry.** The sphere and camera are symmetric in x; only the light
  is not. Primary hits for the left half could be reused for the right half.
- **Log tables for the penumbra ratio**, replacing the one multiply left in the
  shadow march.
- **A checkerboard floor.** The floor's x is linear along a row, so a per-pixel
  16-bit add would give texture coordinates.
- **A fifth grey.** `$2D` sits between black and `$00` on NTSC consoles, and the
  16×16 attribute cells line up exactly with the 4×4-pixel refinement cells, so
  dark cells could switch to a darker palette.
- **Temporal dither** between two nametable pairs, which needs four-screen VRAM
  to keep page flipping.
- **Cone marching** the coarse grid, for scenes whose distance field has no
  closed form along the ray.

## Layout

    roms/      the nine ROMs
    renders/   screenshots and the real-time comparison
    src/       rm_{brute,fast,turbo,sdf,menger,julia}.s   the raymarchers (ca65)
               ref_{brute,fast,turbo,sdf,menger,julia}.py bit-exact integer models
               gen_*.py, quant.py        table, tile and quantiser generators
               teacher.py, vq.py, distill2.py, gen.py, gen_vq.py, main*.s
                                         the two learned ROMs
    tools/     bench.mjs (timing + nametable dump), check.py (compare with the
               model), prof.mjs (cycle profiler), grab.mjs + renders.py

## How far this generalises

The list below is analysis; the section after it is a measurement.

- **Carries over to any distance-field scene:** the multiply tables and
  constant-multiplier pointers, adaptive refinement with the shared-edge cache,
  flat-cell fill, page flipping, and the anchored tone curve (the anchors are
  picked per scene).
- **Carries over with a fixed or yawing camera that has no roll:** per-row
  floor, row + column ray setup and separable `D·L`. A moving camera turns the
  baked row and column constants into per-frame tables of 126 entries.
- **Carries over to more spheres:** the closest-approach march, the reach test
  and the shadow start are per sphere, so cost grows roughly linearly with the
  count. A sphere off the camera's centre plane adds a row×column cross term
  to the reach test, which costs a multiply.
- **Does not carry over:** shapes with no closed-form distance along a ray
  (boxes, tori, smooth blends, displacement). Those need the full 3D point at
  every step, about three multiplies before the field is even evaluated, which
  is back to brute-force cost per step. Bounding spheres and refinement would
  still cut the number of rays and steps.

### Measured: a general SDF ROM

`raymarch_sdf.nes` tests the last point above. It keeps turbo's outer loop
(adaptive refinement, shared-edge cache, page flipping, tone curve) and
multiply tables, and replaces the whole inner loop with the textbook one:

- every step forms `p = ro + t·D` (three multiplies) and calls `sdf(p)`;
- `sdf` is `min(plane, sphere, box)` at that point, with a cheap lower bound
  for any shape more than 31 units away on some axis;
- hit points march a 12-step soft-shadow ray through the same function;
- normals are analytic per shape (the box uses its nearest face).

The scene is a bouncing sphere, a box and a floor, under the same orbiting
light.

![general SDF ROM, four frames](renders/sdf_frames.png)

It renders in **7.2 s per frame**: about 14 million cycles for 1,310 rays and
21,100 distance evaluations. `sdf` itself is half of that at 340 cycles a
call, and advancing the point is another 200 cycles a step. So refinement
alone brings a general scene to about brute's speed with a second object in
it, three times slower than fast and eighteen times slower than turbo. The
gap is what the closed-form shortcuts are worth.

It is bit-exact against `src/ref_sdf.py` on all 32 frames (`make verify`
checks four of them, since each takes minutes to emulate). Nothing in it has
been tuned yet. Untried, and still general: over-relaxed steps with a
fallback, a per-cell bounding pass that drops shapes no ray in the cell can
reach, and reusing the previous pixel's hit distance as a starting point.

### Measured: a rotating Menger sponge

`raymarch_menger.nes` is the general marcher pointed at a fractal: a
three-level Menger sponge (holes 18, 6 and 2 units wide in a 54-unit cube)
spinning and tumbling above a floor, with soft shadows that fall through its
own holes.

![Menger sponge, 32-frame loop](renders/menger.gif)

The GIF is the 32 frames the ROM renders, played back at 8 fps. On the
console each one takes **11.2 s** (about 20 million cycles: 1,890 rays and
34,700 sponge evaluations). Bit-exact against `src/ref_menger.py` on all 32.

Two things keep it that cheap:

- **Rotate the ray, not the shape.** Each ray's origin and direction are
  turned into the sponge's frame once (nine multiplies per ray). The march
  then runs against an axis-aligned sponge, so the rotation costs nothing per
  step. The floor is the only thing left in the world frame, and it needs one
  number: the point's world height, advanced with one extra multiply.
- **The sponge is three table folds and a median.** Per level, a 256-byte
  table gives each coordinate's distance outside the "middle third" slab.
  The distance into the cross-shaped void is minus the median of the three,
  and the median's axis is the nearest wall, which gives the normal for free.
  There are no multiplies in it; an evaluation averages about 180 cycles
  including the far-field bound.

Both rotations go a quarter turn over the loop. That composes to a symmetry
of the cube, so frame 32 is frame 0 and the loop is seamless.

Every pixel that touches the sponge is traced, since its holes are smaller
than a refinement cell; only floor and sky are interpolated. Advancing the
point (four multiplies) is now the largest single cost at 31% of the frame.

### Measured: a quaternion Julia set

`raymarch_julia.nes` renders the set of quaternions for which `z → z² + c`
stays bounded, sphere-traced with the distance estimate
`|z| ln|z| / (2|z'|)`. It spins a full turn over 32 frames while `c` drifts
round a small circle, so the shape also morphs, and the loop is seamless.

| `raymarch_julia.nes`, `c = (-0.2, 0.8, 0, 0)` | `raymarch_julia2.nes`, `c = (-1, 0.2, 0, 0)` |
|---|---|
| ![spiral shell](renders/julia.gif) | ![chain of bulbs](renders/julia2.gif) |

The GIFs play the 32 rendered frames at 8 fps. On the console a frame takes
about **68 s** for the first set and **55 s** for the second (109 million
cycles for the first one's opening frame: 1,400 rays, 39,400 distance
evaluations, 394,000 squarings). Both are bit-exact against their models,
`src/ref_julia.py` and `src/ref_julia2.py`, on all 32 frames. The two ROMs
are one source file with different constants.

What makes it fit:

- **A 3D slice needs three components.** With `c`'s `k` part zero, the slice
  `k = 0` is closed under the iteration, so `z` is three numbers, not four.
- **16-bit, because 8 is not enough.** Every iteration roughly doubles the
  error, so positions and `z` are 4.12 fixed point.
- **Squares only.** `2ab = (a+b)² − a² − b²`, so an iteration is five
  squarings and no general multiply, and three of them sum to `|z|²` for the
  escape test. A 16-bit square is one table lookup, one 8×8 multiply and a
  small correction: about 140 cycles.
- **`|z'|` is never formed.** Its logarithm is accumulated from a table of
  `log 2|z|`, and the distance comes out of an exp table.
- **Normals from the log distance.** Three extra evaluations a small step
  along each axis; the differences of the *log* distance give the gradient
  with enough resolution, where the distance itself (0 to 3 quarter units at
  a hit) would not.
- **Rotate the ray, not the shape,** as in the Menger ROM.

Squaring is 61% of the frame. Seven iterations are used; points outside
radius 2 skip the iteration and use the distance to a bounding sphere.

## Thanks

To David Baur, for the idea and the inspiration.

## License

MIT. See [LICENSE](LICENSE).
