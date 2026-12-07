;  QUATERNION JULIA SET for the NES -- NROM-256, ca65, hand-written 6502
;
; z -> z*z + c over the quaternions, 3D slice k = 0, sphere-traced with the
; distance estimate |z| ln|z| / (2|z'|), with probe normals and soft shadows.
; 16-bit fixed point; the iteration is squares only (one table lookup and one
; 8x8 multiply each) and |z'| lives in the log domain.  The set spins and c
; drifts round a small circle, so it also morphs.  The outer loop is
; rm_turbo.s unchanged.  ref_julia.py is the bit-exact model of this file.
;
; SELECT: palette   LEFT/RIGHT: time direction   A: pause   B: flip / progressive

PPUCTRL   = $2000
PPUMASK   = $2001
PPUSTATUS = $2002
PPUSCROLL = $2005
PPUADDR   = $2006
PPUDATA   = $2007
JOY1      = $4016

; ------------------------------------------------------------------ RAM
ring     = $0200          ; 8 queued tile rows for the NMI
ringlo   = $0300
ringhi   = $0308          ; PPU address high byte; 0 = "flip nametables"
CI0      = $0350          ; coarse samples (every 4th pixel): value / hit id
CD0      = $0361
CI1      = $0372
CD1      = $0383
GV       = $0394          ; 5x5 local grid of one 4x4 cell: value / hit id
GI       = $03AD
TOPF     = $03C6          ; cell above was detailed -> its bottom midpoint is traced
TOPV     = $03D6
TOPI     = $03E6
H2CXL    = $0400          ; per-column, per-frame (65)
H2CXH    = $0441
COLLL    = $0482
COLLH    = $04C3
BUN4L    = $0504          ; per-row, per-frame (61)
BUN4H    = $0541
H2RXL    = $057E
H2RXH    = $05BB
ROWLL    = $05F8
ROWLH    = $0635
BLRL     = $0672          ; near-floor rows only (61 - NEAR0)
BLRH     = $0692
HAL      = $06B2
HAH      = $06D2
ZLXL     = $06F2
ZLXH     = $0712

.segment "HEADER"
  .byte "NES", $1A, 2, 1, $01, $00, 0,0,0,0,0,0,0,0      ; NROM, vertical mirroring

.segment "ZEROPAGE"
P0:     .res 1
P1:     .res 1
ACC0:   .res 1
ACC1:   .res 1
tmp:    .res 1
tmp2:   .res 1
MSET:   .res 8            ; multiplier pointer sets: AL, AH, BL, BH
NSET:   .res 8
LXS:    .res 8
LZS:    .res 8
LYS:    .res 8
OCS:    .res 8
NV:     .res 1
PX0:    .res 1            ; current point, 8.8 fixed
PX1:    .res 1
PY0:    .res 1
PY1:    .res 1
PZ0:    .res 1
PZ1:    .res 1
HP:     .res 6            ; hit point
DXI:    .res 1            ; ray direction (Q7), biased for the multiply index
DYI:    .res 1
DZI:    .res 1
DYV:    .res 1
TT0:    .res 1            ; distance marched, quarter units
TT1:    .res 1
DQ:     .res 1
ID:     .res 1
NQX:    .res 1            ; point relative to the sphere centre, quarter units
NQY:    .res 1
NQZ:    .res 1
BAX:    .res 1            ; box face: axis and side
BSG:    .res 1
BM:     .res 1
S0:     .res 1
S1:     .res 1
PLANEF: .res 1
STEPS:  .res 1
LV:     .res 3            ; light direction x, y, z (Q7)
DIF:    .res 1
VAL:    .res 1
RMB:    .res 9            ; rotation, world = R . object, Q7, each entry ^ $80
OBJO:   .res 6            ; camera in the sponge's frame, 8.8
AC:     .res 6
DOB:    .res 3            ; ray direction in the sponge's frame, ^ $80
DWX:    .res 1            ; ray direction in the world
DWZ:    .res 1
PW0:    .res 1            ; world height of the current point, 8.8
PW1:    .res 1
QB:     .res 3            ; quarter-unit coordinates ^ $80
R0:     .res 3
KIND:   .res 1
DQS:    .res 1
AMBP:   .res 3
AMBN:   .res 3
AMBV:   .res 1
NL:     .res 1
SA:     .res 1
CA:     .res 1
SB:     .res 1
CB:     .res 1
JZ:     .res 6            ; z: three 4.12 components
JS:     .res 6            ; their squares, 5.11
JM0:    .res 1            ; |z|^2
JM1:    .res 1
JLD:    .res 1            ; log2 |z'|, 1/16 octaves
JN:     .res 1
JQ0:    .res 1
JQ1:    .res 1
JH:     .res 1
JL:     .res 1
JAB:    .res 2
JAC:    .res 2
JT0:    .res 1
JT1:    .res 1
JC:     .res 6            ; c
EV:     .res 1            ; log distance of the last evaluation
E0B:    .res 1
NRM:    .res 3
JI:     .res 1
MXV:    .res 1
RSV:    .res 1
SGN:    .res 1
FR:     .res 1
TH:     .res 1
CY:     .res 1
LX:     .res 1
LZ:     .res 1
OCY:    .res 1
OCY40:  .res 1
OCY41:  .res 1
LZ70:   .res 1
LZ71:   .res 1
OCL0:   .res 1
OCL1:   .res 1
CYLX0:  .res 1
CYLX1:  .res 1
CYLY0:  .res 1
CYLY1:  .res 1
CYLZ0:  .res 1
CYLZ1:  .res 1
RX:     .res 1
RY:     .res 1
IDX:    .res 1
IL:     .res 1
HX0:    .res 1
HX1:    .res 1
H2X0:   .res 1
H2X1:   .res 1
B4L:    .res 1
B4H:    .res 1
SD:     .res 1
T2:     .res 1
HIT:    .res 1
D0:     .res 1
D1:     .res 1
CPI:    .res 1
BLV:    .res 1
RES:    .res 1
SS:     .res 1
CC:     .res 1
RR:     .res 1
CX4:    .res 1
RY4:    .res 1
PREVDET: .res 1
LEFTV:  .res 1
LEFTI:  .res 1
KB:     .res 1
KSAVE:  .res 1
VMIN:   .res 1
VMAX:   .res 1
VTR:    .res 1
VBL:    .res 1
TA:     .res 1
TB:     .res 1
ntbase: .res 1
drawnt: .res 1
shownf: .res 1
dbuf:   .res 1
dir:    .res 1
paused: .res 1
head:   .res 1
; --- owned by the NMI
tail:   .res 1
shown:  .res 1
budget: .res 1
pal:    .res 1
palpend: .res 1
pad:    .res 1
padold: .res 1

.ifdef VARIANT2
.include "julia2tables.s"
.else
.include "juliatables.s"
.endif

; ------------------------------------------------------------------ macros
.macro SETV set           ; point a set at the multiplier in A (1..255, unsigned)
  sta set+0
  sta set+2
  eor #$FF
  clc
  adc #1
  sta set+4
  sta set+6
.endmacro
.macro MULY set           ; P = s8(Y ^ $80) * multiplier
  sec
  lda (set+0),y
  sbc (set+4),y
  sta P0
  lda (set+2),y
  sbc (set+6),y
  sta P1
.endmacro
.macro MULYH set          ; A = high byte of the same product
  sec
  lda (set+0),y
  sbc (set+4),y
  lda (set+2),y
  sbc (set+6),y
.endmacro
.macro ASR7               ; A = (P >> 7), low 8 bits; C = bit 15
  lda P0
  asl a
  lda P1
  rol a
.endmacro
.macro ABSC lit           ; A = hi, P0 = lo of a signed v  ->  A = (|v| + 16) >> 5
  bmi :+                  ;   branches to lit when that is > 255.  Clobbers Y, tmp.
  tay
  clc
  lda P0
  adc #16
  bcc :++
  iny
  bcs :++
: eor #$FF
  tay
  lda P0
  eor #$FF
  clc
  adc #17
  bcc :+
  iny
: cpy #$20
  bcc :+
  jmp lit
: sty tmp
  tay
  lda LO5,y
  ldy tmp
  ora HI3,y
.endmacro
.macro LSR5
  lsr a
  lsr a
  lsr a
  lsr a
  lsr a
.endmacro
.macro ASL5
  asl a
  asl a
  asl a
  asl a
  asl a
.endmacro

.segment "CODE"
; ------------------------------------------------------------------ helpers
setc:                     ; point set X at the signed constant in A (-127..127)
  sta 0,x
  sta 2,x
  cmp #$80
  bcc @apos
  ldy #>SQGL
  sty 1,x
  ldy #>SQGH
  sty 3,x
  bne @b
@apos:
  ldy #(>SQGL)+1
  sty 1,x
  ldy #(>SQGH)+1
  sty 3,x
@b:
  eor #$FF
  clc
  adc #1
  sta 4,x
  sta 6,x
  cmp #$80
  bcc @bpos
  ldy #>SQGL
  sty 5,x
  ldy #>SQGH
  sty 7,x
  rts
@bpos:
  ldy #(>SQGL)+1
  sty 5,x
  ldy #(>SQGH)+1
  sty 7,x
  rts

; ------------------------------------------------------------------ rotation
.macro ROTSET i, m
  ldy RMB+m
  MULY NSET
  lda P0
  sta AC+2*i
  lda P1
  sta AC+2*i+1
.endmacro
.macro ROTADD i, m
  ldy RMB+m
  MULY NSET
  clc
  lda P0
  adc AC+2*i
  sta AC+2*i
  lda P1
  adc AC+2*i+1
  sta AC+2*i+1
.endmacro
; AC = R^T . v, one world component at a time (A = the component, signed)
rot0:
  ldx #NSET
  jsr setc
  ROTSET 0, 0
  ROTSET 1, 1
  ROTSET 2, 2
  rts
rot1:
  ldx #NSET
  jsr setc
  ROTADD 0, 3
  ROTADD 1, 4
  ROTADD 2, 5
  rts
rot2:
  ldx #NSET
  jsr setc
  ROTADD 0, 6
  ROTADD 1, 7
  ROTADD 2, 8
  rts
.macro AC7 i              ; A = AC[i] >> 7
  lda AC+2*i
  asl a
  lda AC+2*i+1
  rol a
.endmacro
.macro M7 va, vb, m        ; RMB[m] = ((a * b) >> 7) ^ $80
  lda va
  ldx #NSET
  jsr setc
  lda vb
  eor #$80
  tay
  MULY NSET
  ASR7
  eor #$80
  sta RMB+m
.endmacro

; ------------------------------------------------------------------ per frame
frame_setup:
  lda FR
  and #31
  asl a
  asl a
  asl a
  tay                     ; spin angle
  lda #SINB
  sta SB
  lda #COSB
  sta CB
  lda SIN,y
  sta SA
  asl a                   ; c drifts round a circle: ci = CI0 + 2 sin
  sta JC+2
  lda #0
  bcc :+
  lda #$FF
: sta JC+3
  clc
  lda JC+2
  adc #<JCI0
  sta JC+2
  lda JC+3
  adc #>JCI0
  sta JC+3
  tya
  clc
  adc #64
  tay
  lda SIN,y
  sta CA
  asl a                   ; cr = CR0 + 2 cos
  sta JC+0
  lda #0
  bcc :+
  lda #$FF
: sta JC+1
  clc
  lda JC+0
  adc #<JCR0
  sta JC+0
  lda JC+1
  adc #>JCR0
  sta JC+1
  lda #<JCJ0
  sta JC+4
  lda #>JCJ0
  sta JC+5
  lda CA
  eor #$80
  sta RMB+0
  M7 SA, SB, 1
  M7 SA, CB, 2
  lda #$80
  sta RMB+3
  lda CB
  eor #$80
  sta RMB+4
  sec
  lda #0
  sbc SB
  eor #$80
  sta RMB+5
  sec
  lda #0
  sbc SA
  eor #$80
  sta RMB+6
  M7 CA, SB, 7
  M7 CA, CB, 8
  lda #0                  ; camera into the set's frame
  jsr rot0
  lda #VY
  jsr rot1
  lda #<VZ
  jsr rot2
  ldx #4
@o:
  lda AC,x
  asl a
  sta OBJO,x
  lda AC+1,x
  rol a
  sta OBJO+1,x
  dex
  dex
  bpl @o
  lda #<LXW               ; light into the set's frame
  jsr rot0
  lda #<LYW
  jsr rot1
  lda #<LZW
  jsr rot2
  AC7 0
  sta LV+0
  ldx #LXS
  jsr setc
  AC7 1
  sta LV+1
  ldx #LYS
  jsr setc
  AC7 2
  sta LV+2
  ldx #LZS
  jsr setc
  rts

; ------------------------------------------------------------------ the sponge
farq:                     ; A = coordinate (>= 31 units out), X = half size -> lower bound, quarters
  cmp #$80
  bcc :+
  eor #$FF
  adc #0                  ; (C set) negate
: stx tmp2
  clc
  sbc tmp2                ; |a| - half - 1
  cmp #63
  bcc :+
  lda #252
  rts
: asl a
  asl a
  rts

.macro QABS
  bpl :+
  eor #$FF
  clc
  adc #1
:
.endmacro
.macro QUARTER p0, p1, i, far
  lda p1
  clc
  adc #31
  cmp #62
  bcc :+
  lda p1
  jmp far
: lda p1
  asl a
  asl a
  ldy p0
  ora LO6,y
  sta NQX+i
  eor #$80
  sta QB+i
.endmacro
.macro LEVEL tab, k       ; minus the median of the three slab distances
  ldx QB+0
  lda tab,x
  sta R0+0
  ldx QB+1
  lda tab,x
  sta R0+1
  ldx QB+2
  lda tab,x
  sta R0+2
  ldx #0
  ldy #1
  lda R0+0
  cmp R0+1
  bcc :+
  ldx #1
  ldy #0
: lda R0+2
  cmp R0,x
  bcc :++
  cmp R0,y
  bcc :+
  tya
  tax
  jmp :++
: ldx #2
: sec
  lda #0
  sbc R0,x
  cmp BM
  bcc :+
  beq :+
  sta BM
  stx BAX
  lda #k
  sta KIND
:
.endmacro

; x*x for a 4.12 signed x (A = high, X = low) -> JQ, 5.11
sq:
  cmp #$80
  bcc @pos
  sta JH
  txa
  eor #$FF
  clc
  adc #1
  tax
  lda JH
  eor #$FF
  adc #0
@pos:
  sta JH
  stx JL
  txa
  beq @nolo
  SETV MSET
  lda JH
  eor #$80
  tay
  MULY MSET               ; high * low
  ldy P1
  lda LO4,y
  ldx P0
  ora HI4,x
  ldx JH
  clc
  adc H2L,x
  sta JQ0
  lda HI4,y
  adc H2H,x
  sta JQ1
  ldy JL
  lda L2,y
  clc
  adc JQ0
  sta JQ0
  bcc :+
  inc JQ1
: rts
@nolo:
  ldx JH
  lda H2L,x
  sta JQ0
  lda H2H,x
  sta JQ1
  rts

.macro SQZ i              ; JS[i] = JZ[i]^2
  ldx JZ+2*i
  lda JZ+2*i+1
  jsr sq
  lda JQ0
  sta JS+2*i
  lda JQ1
  sta JS+2*i+1
.endmacro
sq3:                      ; the three squares and their sum |z|^2 (saturating)
  SQZ 0
  SQZ 1
  SQZ 2
  clc
  lda JS+0
  adc JS+2
  sta JM0
  lda JS+1
  adc JS+3
  sta JM1
  bcs @sat
  clc
  lda JM0
  adc JS+4
  sta JM0
  lda JM1
  adc JS+5
  sta JM1
  bcc @ok
@sat:
  lda #$FF
  sta JM0
  sta JM1
@ok:
  rts

.macro FARCHK p1, far
  lda p1
  clc
  adc #48
  cmp #96
  bcc :+
  lda p1
  jmp far
:
.endmacro
.macro SUMSQ j, dst       ; dst = (za + z[j])^2
  clc
  lda JZ+0
  adc JZ+2*j
  tax
  lda JZ+1
  adc JZ+2*j+1
  jsr sq
  lda JQ0
  sta dst
  lda JQ1
  sta dst+1
.endmacro
.macro NEWZ src, j1, j2, ci, dst    ; dst = 2 * (src - JS[j1] - JS[j2]) + c[ci]
  sec
  lda src
  sbc JS+2*j1
  sta JT0
  lda src+1
  sbc JS+2*j1+1
  sta JT1
  sec
  lda JT0
  sbc JS+2*j2
  sta JT0
  lda JT1
  sbc JS+2*j2+1
  asl JT0
  rol a
  sta JT1
  clc
  lda JT0
  adc JC+2*ci
  sta dst
  lda JT1
  adc JC+2*ci+1
  sta dst+1
.endmacro

; distance estimate at P: A = quarter units (0..252), EV = log distance (1/16 octaves, signed)
julia:
  FARCHK PX1, @far
  FARCHK PY1, @far
  FARCHK PZ1, @far
  ldx #5
@cp:
  lda PX0,x
  sta JZ,x
  dex
  bpl @cp
  jsr sq3
  lda JM1
  cmp #32
  bcc @in
  tax                     ; outside radius 2: distance to a bounding sphere
  lda #127
  sta EV
  lda SQF,x
  rts
@in:
  lda #0
  sta JLD
  lda #NIT
  sta JN
@it:
  lda JM1                 ; log|z'| += log(2|z|)
  asl a
  asl a
  asl a
  sta tmp
  ldx JM0
  lda SH5,x
  ora tmp
  tax
  clc
  lda JLD
  adc LINC,x
  sta JLD
  SUMSQ 1, JAB            ; 2ab = (a+b)^2 - a^2 - b^2
  SUMSQ 2, JAC
  NEWZ JS+0, 1, 2, 0, JT0 ; a' = a^2 - b^2 - c^2 + cr   (kept aside: a is still needed)
  lda JT0
  pha
  lda JT1
  pha
  NEWZ JAB, 0, 1, 1, JZ+2
  NEWZ JAC, 0, 2, 2, JZ+4
  pla
  sta JZ+1
  pla
  sta JZ+0
  jsr sq3
  lda JM1
  cmp #32
  bcs @esc
  dec JN
  beq :+
  jmp @it
: lda #$80                ; never escaped: inside
  sta EV
  lda #0
  rts
@esc:
  tax
  sec
  lda GT,x
  sbc JLD
  bcc @neg
  sta EV
  tax
  lda EXPT,x
  rts
@neg:
  cmp #$80
  bcs :+
  lda #$80
: sta EV
  lda #0
  rts
@far:
  ldx #32
  jsr farq
  ldx #127
  stx EV
  rts

upmul:                    ; P = A * R[1][X]  (A signed)
  stx JI
  ldx #NSET
  jsr setc
  ldx JI
  ldy RMB+3,x
  MULY NSET
  rts
; normal from three probes of the log distance -> NL = N.L, AMBV = sky light.  P is preserved.
nscale:                   ; A = (dot >> 7) -> A = dot / |n|, Q7, signed
  sta SGN
  QABS
  beq @z
  eor #$80
  tay
  MULY MSET
  cmp #32
  bcs @cl
  asl a
  asl a
  ldy P0
  ora LO6,y
  bpl @sg
@cl:
  lda #127
@sg:
  bit SGN
  bpl @z
  eor #$FF
  clc
  adc #1
@z:
  rts

normal:
  lda EV
  eor #$80
  sta E0B
  ldx #5
@sv:
  lda PX0,x
  sta HP,x
  dex
  bpl @sv
  lda #2
  sta JI
@pr:
  ldx #5
@rs:
  lda HP,x
  sta PX0,x
  dex
  bpl @rs
  lda JI
  asl a
  tax
  clc
  lda PX0,x
  adc #<EPS
  sta PX0,x
  bcc :+
  inc PX1,x
: jsr julia
  lda EV
  eor #$80
  sec
  sbc E0B
  bcs @ps
  cmp #$C1
  bcs @st
  lda #$C1
  bne @st
@ps:
  cmp #64
  bcc @st
  lda #63
@st:
  ldx JI
  sta NRM,x
  dec JI
  bpl @pr
  ldx #5
@rs2:
  lda HP,x
  sta PX0,x
  dex
  bpl @rs2
  lda NRM+0               ; scale so the largest component is 32..63
  QABS
  sta MXV
  lda NRM+1
  QABS
  cmp MXV
  bcc :+
  sta MXV
: lda NRM+2
  QABS
  cmp MXV
  bcc :+
  sta MXV
: lda MXV
  bne @up
  sta NL                  ; flat: no direction
  lda #AMB+32
  sta AMBV
  rts
@up:
  cmp #32
  bcs @len
  asl NRM+0
  asl NRM+1
  asl NRM+2
  asl a
  bne @up
@len:
  lda #0                  ; |n|^2 -> 1/|n|
  sta ACC0
  sta ACC1
  ldx #2
@sq:
  lda NRM,x
  QABS
  tay
  clc
  lda ACC0
  adc SQSL,y
  sta ACC0
  lda ACC1
  adc SQSH,y
  sta ACC1
  dex
  bpl @sq
  asl a
  asl a
  ldy ACC0
  ora LO6,y
  tax
  lda RS,x
  sta RSV
  lda NRM+0               ; n . L
  eor #$80
  tay
  MULY LXS
  lda P0
  sta ACC0
  lda P1
  sta ACC1
  lda NRM+1
  eor #$80
  tay
  MULY LYS
  clc
  lda P0
  adc ACC0
  sta ACC0
  lda P1
  adc ACC1
  sta ACC1
  lda NRM+2
  eor #$80
  tay
  MULY LZS
  clc
  lda P0
  adc ACC0
  sta ACC0
  lda P1
  adc ACC1
  sta ACC1
  lda RSV
  SETV MSET
  lda ACC0
  asl a
  lda ACC1
  rol a
  jsr nscale
  sta NL
  lda NRM+0               ; n . up
  ldx #0
  jsr upmul
  lda P0
  sta ACC0
  lda P1
  sta ACC1
  lda NRM+1
  ldx #1
  jsr upmul
  clc
  lda P0
  adc ACC0
  sta ACC0
  lda P1
  adc ACC1
  sta ACC1
  lda NRM+2
  ldx #2
  jsr upmul
  clc
  lda P0
  adc ACC0
  sta ACC0
  lda P1
  adc ACC1
  sta ACC1
  lda ACC0
  asl a
  lda ACC1
  rol a
  jsr nscale
  eor #$80
  lsr a
  lsr a
  clc
  adc #AMB
  sta AMBV
  rts

; ------------------------------------------------------------------ one ray
.macro ADVANCE di, p0, p1 ; P += (DQ * D) >> 1
  ldy di
  MULY MSET
  cmp #$80
  ror a
  sta P1
  ror P0
  clc
  lda P0
  adc p0
  sta p0
  lda P1
  adc p1
  sta p1
.endmacro
.macro SHPOS set, h0, h1, p0, p1, exit    ; P = hit point + 2 * s * L
  MULY set
  asl P0
  rol a
  sta P1
  clc
  lda P0
  adc h0
  sta p0
  lda P1
  adc h1
  bvc :+
  jmp exit
: sta p1
.endmacro

; in: RX, RY   out: A = linear intensity 0..255, HIT = id for the refinement
ray:
  ldx RX
  ldy RY
  clc
  lda C_C8,x
  adc R_R8,y
  bcc :+
  lda #255
: tax
  lda INVL,x
  sta IL
  SETV MSET
  ldx RX                  ; world direction = Du / |Du|
  lda C_UU7,x
  eor #$80
  tay
  MULYH MSET
  sta DWX
  ldx RY
  lda R_DUY7,x
  eor #$80
  tay
  MULYH MSET
  sta DYV
  eor #$80
  sta DYI
  lda R_DZ9,x
  eor #$80
  tay
  MULYH MSET
  cmp #$80
  ror a
  bmi @zn
  clc
  adc IL
  ror a
  jmp @zc
@zn:
  clc
  adc IL
  lsr a
@zc:
  cmp #128
  bcc :+
  lda #127
: sta DWZ
  lda DWX                 ; turn it into the sponge's frame
  jsr rot0
  lda DYV
  jsr rot1
  lda DWZ
  jsr rot2
  AC7 0
  eor #$80
  sta DOB+0
  AC7 1
  eor #$80
  sta DOB+1
  AC7 2
  eor #$80
  sta DOB+2
  ldx #5
@cp:
  lda OBJO,x
  sta PX0,x
  dex
  bpl @cp
  lda #0
  sta PW0
  sta TT0
  sta TT1
  lda #CAMY
  sta PW1
  lda #MAXSTEP
  sta STEPS
@march:
  lda #0
  sta ID
  lda PW1                 ; floor: the world height
  bmi @pl
  cmp #63
  bcs @pfar
  asl a
  asl a
  ldy PW0
  ora LO6,y
  jmp @pl2
@pfar:
  lda #252
  bne @pl2
@pl:
  lda #0
@pl2:
  sta DQ
  jsr julia
  cmp DQ
  bcs :+
  sta DQ
  lda #1
  sta ID
: lda DQ
  cmp #2
  bcs :+
  jmp @hit                ; within half a unit of something
: clc
  adc TT0
  sta TT0
  bcc :+
  inc TT1
: lda TT1
  cmp #>TMAX
  bcc @go
  beq :+
  jmp @miss
: lda TT0
  cmp #<TMAX
  bcc @go
  jmp @miss
@go:
  lda DQ
  SETV MSET
  ADVANCE DOB+0, PX0, PX1
  ADVANCE DOB+1, PY0, PY1
  ADVANCE DOB+2, PZ0, PZ1
  ADVANCE DYI, PW0, PW1
  dec STEPS
  beq @miss
  jmp @march
@miss:                    ; sky, or floor lost in the fog
  lda #0
  sta HIT
  lda DYV
  bmi @fogc
  beq @fogc
  lsr a
  eor #$FF
  sec
  adc #FOG
  rts
@fogc:
  lda #FOG
  rts

@hit:
  lda ID
  bne @ju
  sta HIT                 ; floor
  lda #AMB
  sta AMBV
  lda #FLOORDIF
  sta DIF
  jmp @lit2
@ju:
  lda RY
  and #7
  asl a
  asl a
  asl a
  sta tmp
  lda RX
  and #7
  ora tmp
  ora #$80
  sta HIT                 ; never equal between neighbours: always refine
  jsr normal
  lda NL
  beq @dark
  bpl @lit
@dark:
  lda AMBV
  sta VAL
  jmp @fog
@lit:
  lsr a
  clc
  adc NL
  sta DIF
@lit2:
  jsr shadow
  lda DIF
  SETV MSET
  lda RES
  eor #$80
  tay
  MULYH MSET
  bit RES
  bpl :+
  clc
  adc DIF
: clc
  adc AMBV
  bcc :+
  lda #255
: sta VAL
@fog:                     ; blend toward the fog colour beyond TFOG
  sec
  lda TT0
  sbc #<TFOG
  tax
  lda TT1
  sbc #>TFOG
  bcc @nofog
  txa
  lsr a
  lsr a
  tax
  lda FOGW,x
  sta NV
  SETV MSET
  lda VAL
  sec
  sbc #FOG
  bcc @below
  sta tmp
  eor #$80
  tay
  MULYH MSET
  bit tmp
  bpl :+
  clc
  adc NV
: clc
  adc #FOG
  rts
@below:
  eor #$FF
  adc #1                  ; (C clear) FOG - v
  eor #$80
  tay
  MULYH MSET
  sta tmp
  sec
  lda #FOG
  sbc tmp
  rts
@nofog:
  lda VAL
  rts

; soft shadow: march from the hit point toward the light, keep min(k * d / s)
shadow:
  lda #255
  sta RES
  ldx #5
@sv:
  lda PX0,x
  sta HP,x
  dex
  bpl @sv
  lda #3
  sta SS
  lda #SHSTEP
  sta STEPS
@sl:
  lda SS
  eor #$80
  tay
  SHPOS LXS, HP+0, HP+1, PX0, PX1, @done
  SHPOS LYS, HP+2, HP+3, PY0, PY1, @done
  SHPOS LZS, HP+4, HP+5, PZ0, PZ1, @done
  jsr julia
  sta DQS
  cmp #0
  beq @block
  asl a
  bcs @step
  cmp SS
  bcs @step
  ldx SS
  lda INV4,x
  SETV MSET
  lda DQS
  eor #$80
  tay
  MULY MSET
  bne @step               ; >= 256
  lda P0
  cmp RES
  bcs @step
  sta RES
@step:
  lda DQS
  lsr a
  lsr a
  bne :+
  lda #1
: clc
  adc SS
  sta SS
  cmp #100
  bcs @done
  dec STEPS
  beq @done
  jmp @sl
@done:
  rts
@block:
  lda #0
  sta RES
  rts

; ------------------------------------------------------------------ main
reset:
  sei
  cld
  ldx #$40
  stx $4017
  ldx #$FF
  txs
  inx
  stx PPUCTRL
  stx PPUMASK
  stx $4010
  bit PPUSTATUS
@vw1:
  bit PPUSTATUS
  bpl @vw1
  lda #0
  tax
@clr:
  sta $00,x
  sta $0100,x
  sta $0200,x
  sta $0300,x
  sta $0400,x
  sta $0500,x
  sta $0600,x
  sta $0700,x
  inx
  bne @clr
@vw2:
  bit PPUSTATUS
  bpl @vw2
  lda #$20                ; clear both nametables
  sta PPUADDR
  lda #$00
  sta PPUADDR
  ldx #8
  ldy #0
@nt:
  sta PPUDATA
  iny
  bne @nt
  dex
  bne @nt
  jsr write_palette
  lda #(>SQGL)+1          ; fixed halves of the variable multiplier sets
  sta MSET+1
  sta NSET+1
  lda #(>SQGH)+1
  sta MSET+3
  sta NSET+3
  lda #>SQGL
  sta MSET+5
  sta NSET+5
  lda #>SQGH
  sta MSET+7
  sta NSET+7
  lda #SINE
  ldx #LYS
  jsr setc
  lda #1
  sta dir
  sta dbuf
  sta drawnt
  lda #0
  sta PPUADDR
  sta PPUADDR
  sta PPUSCROLL
  sta PPUSCROLL
  lda #%10000000
  sta PPUCTRL
  lda #%00001110          ; background on, no left-edge clipping
  sta PPUMASK

frame:
  jsr frame_setup
  lda drawnt
  asl a
  asl a
  ora #$20
  sta ntbase
  lda #0
  ldx #15
@ct:
  sta TOPF,x
  dex
  bpl @ct
  sta RY                  ; first coarse row (y = 0)
  jsr coarse_row
  lda #0
  sta RR
band:
  ldx #16
@cp:
  lda CI1,x
  sta CI0,x
  lda CD1,x
  sta CD0,x
  dex
  bpl @cp
  lda RR                  ; next coarse row y = 4RR+4
  asl a
  asl a
  sta RY4
  clc
  adc #4
  sta RY
  jsr coarse_row
@room:                    ; reserve two ring slots; cells write their tiles straight in
  lda tail
  clc
  sbc head
  and #7
  cmp #2
  bcc @room
  lda head
  ASL5
  sta TA
  ldx head
  inx
  txa
  and #7
  ASL5
  sta TB
  lda #0
  sta CC
  sta PREVDET
cell:
  ldx CC                  ; corners of this 4x4 block
  txa
  asl a
  asl a
  sta CX4
  lda CI0,x
  sta GV+0
  sta VMIN
  sta VMAX
  lda CI0+1,x
  sta GV+4
  lda CI1,x
  sta GV+20
  lda CI1+1,x
  sta GV+24
  lda CD0+1,x
  sta GI+4
  lda CD1,x
  sta GI+20
  lda CD1+1,x
  sta GI+24
  lda CD0,x
  sta GI+0
  cmp GI+4
  bne @detail
  cmp GI+20
  bne @detail
  cmp GI+24
  bne @detail
  lda GV+4
  cmp VMIN
  bcs :+
  sta VMIN
: cmp VMAX
  bcc :+
  sta VMAX
: lda GV+20
  cmp VMIN
  bcs :+
  sta VMIN
: cmp VMAX
  bcc :+
  sta VMAX
: lda GV+24
  cmp VMIN
  bcs :+
  sta VMIN
: cmp VMAX
  bcc :+
  sta VMAX
: lda VMAX
  sec
  sbc VMIN
  beq @flat
  cmp #(THRESH+1)
  bcc @smooth
@detail:
  jmp cell_detail
@flat:                    ; four equal corners: one lookup fills the block
  ldx GV+0
  lda TFLAT,x
  ldx TA
  sta ring,x
  sta ring+1,x
  ldx TB
  sta ring,x
  sta ring+1,x
  ldx CC
  lda #0
  sta TOPF,x
  sta PREVDET
  jmp cell_next
@smooth:                  ; smooth block: interpolate the 5 midpoints, then each quad
  lda GV+0
  clc
  adc GV+4
  ror a
  sta GV+2
  lda GV+0
  clc
  adc GV+20
  ror a
  sta GV+10
  lda GV+4
  clc
  adc GV+24
  ror a
  sta GV+14
  lda GV+20
  clc
  adc GV+24
  ror a
  sta GV+22
  clc
  adc GV+2
  ror a
  sta GV+12
  ldx CC
  lda #0
  sta TOPF,x
  sta PREVDET
  ldx #0
  jsr subfill
  ldx TA
  sta ring,x
  ldx #2
  jsr subfill
  ldx TA
  sta ring+1,x
  ldx #10
  jsr subfill
  ldx TB
  sta ring,x
  ldx #12
  jsr subfill
  ldx TB
  sta ring+1,x
  jmp cell_next

cell_detail:              ; detail: trace the 5 midpoints (reusing shared edges)
  ldx CC
  lda TOPF,x
  beq @t2
  lda TOPV,x
  sta GV+2
  lda TOPI,x
  sta GI+2
  jmp @l
@t2:
  ldx #2
  jsr gtrace
@l:
  lda PREVDET
  beq @t10
  lda LEFTV
  sta GV+10
  lda LEFTI
  sta GI+10
  jmp @m
@t10:
  ldx #10
  jsr gtrace
@m:
  ldx #12
  jsr gtrace
  ldx #14
  jsr gtrace
  ldx #22
  jsr gtrace
  lda GV+14
  sta LEFTV
  lda GI+14
  sta LEFTI
  lda #1
  sta PREVDET
  ldx CC
  sta TOPF,x
  lda GV+22
  sta TOPV,x
  lda GI+22
  sta TOPI,x
  ldx #0
  jsr subquad
  pha
  ldx #2
  jsr subquad
  pha
  ldx #10
  jsr subquad
  pha
  ldx #12
  jsr subquad
  ldx TB
  sta ring+1,x
  pla
  sta ring,x
  ldx TA
  pla
  sta ring+1,x
  pla
  sta ring,x

cell_next:
  inc TA
  inc TA
  inc TB
  inc TB
  inc CC
  lda CC
  cmp #16
  beq :+
  jmp cell
: lda RR                  ; publish the two tile rows of this band (rows 2RR, 2RR+1)
  lsr a
  lsr a
  ora ntbase
  ldx head
  sta ringhi,x
  tay
  lda RR
  and #3
  asl a
  ASL5
  sta ringlo,x
  ora #$20
  pha
  inx
  txa
  and #7
  tax
  pla
  sta ringlo,x
  tya
  sta ringhi,x
  inx
  txa
  and #7
  sta head
  inc RR
  lda RR
  cmp #15
  beq :+
  jmp band
: lda dbuf                ; frame complete: flip, or keep drawing on the visible page
  beq @nodb
@wait:
  ldx head
  inx
  txa
  and #7
  cmp tail
  beq @wait
  ldx head
  lda #0
  sta ringhi,x
  inx
  txa
  and #7
  sta head
  lda drawnt
  sta shownf
  eor #1
  sta drawnt
  jmp @adv
@nodb:
  lda shownf
  sta drawnt
@adv:
  lda paused
  bne :+
  lda FR
  clc
  adc dir
  sta FR
: jmp frame

GDX:  .byte 0,1,2,3,4, 0,1,2,3,4, 0,1,2,3,4, 0,1,2,3,4, 0,1,2,3,4
GDY:  .byte 0,0,0,0,0, 1,1,1,1,1, 2,2,2,2,2, 3,3,3,3,3, 4,4,4,4,4

gtrace:                   ; trace grid point X of the current cell into GV/GI
  stx KSAVE
  lda CX4
  clc
  adc GDX,x
  sta RX
  lda RY4
  clc
  adc GDY,x
  sta RY
  jsr ray
  ldx KSAVE
  sta GV,x
  lda HIT
  sta GI,x
  rts

; one 2x2 quad of a detail cell, top-left grid index X -> A = tile
subquad:
  stx KB
  lda GI,x
  cmp GI+2,x
  bne @tr
  cmp GI+10,x
  bne @tr
  cmp GI+12,x
  bne @tr
  lda GV,x
  sta VMIN
  sta VMAX
  lda GV+2,x
  cmp VMIN
  bcs :+
  sta VMIN
: cmp VMAX
  bcc :+
  sta VMAX
: lda GV+10,x
  cmp VMIN
  bcs :+
  sta VMIN
: cmp VMAX
  bcc :+
  sta VMAX
: lda GV+12,x
  cmp VMIN
  bcs :+
  sta VMIN
: cmp VMAX
  bcc :+
  sta VMAX
: lda VMAX
  sec
  sbc VMIN
  cmp #(THRESH+1)
  bcc subfill
@tr:                      ; an edge runs through it: trace the other three pixels
  ldx KB
  inx
  jsr gtrace
  lda KB
  clc
  adc #5
  tax
  jsr gtrace
  lda KB
  clc
  adc #6
  tax
  jsr gtrace
  ldx KB
  ldy GV,x
  lda Q0,y
  ldy GV+1,x
  ora Q1,y
  ldy GV+5,x
  ora Q2,y
  ldy GV+6,x
  ora Q3,y
  rts

; interpolated 2x2 quad from its four corners, top-left grid index X -> A = tile
subfill:
  lda GV,x
  clc
  adc GV+2,x
  ror a
  sta VTR
  lda GV,x
  clc
  adc GV+10,x
  ror a
  sta VBL
  lda GV+10,x
  clc
  adc GV+12,x
  ror a
  clc
  adc VTR
  ror a
  tay
  lda Q3,y
  ldy VBL
  ora Q2,y
  ldy VTR
  ora Q1,y
  ldy GV,x
  ora Q0,y
  rts

coarse_row:               ; trace x = 0,4,..,64 at row RY into CI1/CD1
  lda #16
  sta CC
@lp:
  lda CC
  asl a
  asl a
  sta RX
  jsr ray
  ldx CC
  sta CI1,x
  lda HIT
  sta CD1,x
  dec CC
  bpl @lp
  rts

write_palette:
  lda PPUSTATUS
  lda #$3F
  sta PPUADDR
  lda #$00
  sta PPUADDR
  lda pal
  asl a
  asl a
  tax
  ldy #4
@p:
  lda palettes,x
  sta PPUDATA
  inx
  dey
  bne @p
  rts

nmi:
  pha
  txa
  pha
  tya
  pha
  lda palpend
  beq @nopal
  jsr write_palette
  lda #0
  sta palpend
@nopal:
  lda #4
  sta budget
@up:
  ldy tail
  cpy head
  bne :+
  jmp @updone
:
  lda ringhi,y
  bne @rowup
  lda shown               ; flip marker: show the page that was just completed
  eor #1
  sta shown
  jmp @adv
@rowup:
  bit PPUSTATUS
  sta PPUADDR
  lda ringlo,y
  sta PPUADDR
  tya
  ASL5
  tax
  .repeat 32
  lda ring,x
  sta PPUDATA
  inx
  .endrepeat
  dec budget
@adv:
  iny
  tya
  and #7
  sta tail
  lda budget
  beq @updone
  jmp @up
@updone:
  lda #0
  sta PPUADDR
  sta PPUADDR
  lda shown
  ora #%10000000
  sta PPUCTRL
  lda #0
  sta PPUSCROLL
  sta PPUSCROLL
  lda pad
  sta padold
  lda #1
  sta JOY1
  lda #0
  sta JOY1
  ldx #8
@rd:
  lda JOY1
  lsr a
  rol pad
  dex
  bne @rd
  lda padold
  eor #$FF
  and pad
  tax
  and #%00100000
  beq @nosel
  lda pal
  clc
  adc #1
  and #3
  sta pal
  lda #1
  sta palpend
@nosel:
  txa
  and #%10000000
  beq @noa
  lda paused
  eor #1
  sta paused
@noa:
  txa
  and #%01000000
  beq @nob
  lda dbuf
  eor #1
  sta dbuf
@nob:
  txa
  and #%00000010
  beq @nol
  lda #$FF
  sta dir
@nol:
  txa
  and #%00000001
  beq @nor
  lda #1
  sta dir
@nor:
  pla
  tay
  pla
  tax
  pla
irq:
  rti

.segment "RODATA"
palettes:
  .byte $0F,$00,$10,$30
  .byte $0F,$07,$27,$38
  .byte $0F,$0A,$1A,$2A
  .byte $0F,$02,$12,$3C

.segment "VECTORS"
  .word nmi, reset, irq

.segment "CHARS"
  .incbin "tiles.chr"
