;  GENERAL SDF RAYMARCHER for the NES -- NROM-256, ca65, hand-written 6502
;
; No scene-specific shortcuts: every march step forms the point p = ro + t*D
; (three multiplies) and calls sdf, which returns min(plane, sphere, box) at
; that point.  Hit points march a soft-shadow ray through the same function.
; The outer loop (adaptive refinement, page flipping) is rm_turbo.s unchanged.
; ref_sdf.py is the bit-exact model of this file.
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

.include "sdftables.s"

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

; ------------------------------------------------------------------ per frame
frame_setup:
  lda FR
  asl a
  asl a
  asl a
  sta TH
  lda FR
  and #15
  tax
  lda BOB,x
  clc
  adc #R
  sta CY
  lda #COSE               ; light direction (35 deg elevation)
  SETV MSET
  lda TH
  clc
  adc #64
  tax
  lda SIN,x
  eor #$80
  tay
  MULY MSET
  ASR7
  sta LV+0
  ldx #LXS
  jsr setc
  ldx TH
  lda SIN,x
  eor #$80
  tay
  MULY MSET
  ASR7
  sta LV+2
  ldx #LZS
  jsr setc
  lda #SINE
  sta LV+1
  rts

; ------------------------------------------------------------------ the scene
farq:                     ; A = offset on one axis (>= 31 units out), X = half size
  bpl :+                  ;   -> A = a safe lower bound, quarter units
  eor #$FF
  clc
  adc #1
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

.macro QABS               ; A = |A|
  bpl :+
  eor #$FF
  clc
  adc #1
:
.endmacro

.macro BOXAXIS p0, p1, cc, hh, axis, exit, cmpl
  sec
  lda p1
  sbc #<cc
  bvc :+
  jmp exit
: sta tmp
  clc
  adc #31
  cmp #62
  bcc :+
  ldx #hh
  lda tmp
  jsr farq
  jmp cmpl
: lda tmp
  asl a
  asl a
  ldy p0
  ora LO6,y
  sta tmp
  QABS
  clc
  adc #(128 - 4*hh)
  cmp BM
  bcc :+
  beq :+
  sta BM
  lda #axis
  sta BAX
  lda tmp
  sta BSG
:
.endmacro

; distance from the point P to the scene, in quarter units (0..252), and what is nearest
sdf:
  lda #252
  sta DQ
  lda #0
  sta ID
  lda PLANEF              ; ---- plane y = 0
  beq @sphere
  lda PY1
  bmi @under
  cmp #63
  bcs @sphere
  asl a
  asl a
  ldy PY0
  ora LO6,y
  sta DQ
  jmp @sphere
@under:
  lda #0
  sta DQ
@sphere:                  ; ---- sphere: sqrt(x^2 + y^2 + z^2) - R
  sec
  lda PX1
  sbc #<SX
  bvc :+
  jmp @box
: sta tmp
  clc
  adc #31
  cmp #62
  bcs @sfar
  lda tmp
  asl a
  asl a
  ldy PX0
  ora LO6,y
  sta NQX
  sec
  lda PY1
  sbc CY
  bvc :+
  jmp @box
: sta tmp
  clc
  adc #31
  cmp #62
  bcs @sfar
  lda tmp
  asl a
  asl a
  ldy PY0
  ora LO6,y
  sta NQY
  sec
  lda PZ1
  sbc #<SZ
  bvc :+
  jmp @box
: sta tmp
  clc
  adc #31
  cmp #62
  bcc @snear
@sfar:
  ldx #R
  lda tmp
  jsr farq
  jmp @scmp
@snear:
  lda tmp
  asl a
  asl a
  ldy PZ0
  ora LO6,y
  sta NQZ
  QABS
  tay
  lda SQ4L,y
  sta S0
  lda SQ4H,y
  sta S1
  lda NQX
  QABS
  tay
  clc
  lda S0
  adc SQ4L,y
  sta S0
  lda S1
  adc SQ4H,y
  sta S1
  lda NQY
  QABS
  tay
  clc
  lda S0
  adc SQ4L,y
  sta S0
  lda S1
  adc SQ4H,y
  cmp #64
  bcs @sqb
  asl a
  asl a
  ldy S0
  ora LO6,y
  tay
  lda SQA,y
  jmp @scmp
@sqb:
  tay
  lda SQB,y
@scmp:
  cmp DQ
  bcs @box
  sta DQ
  lda #1
  sta ID
@box:                     ; ---- box: max(|x|-hx, |y|-hy, |z|-hz)
  lda #0
  sta BM
  BOXAXIS PX0, PX1, BCX, BHX, 0, @done, @bcmp
  BOXAXIS PY0, PY1, BCY, BHY, 1, @done, @bcmp
  BOXAXIS PZ0, PZ1, BCZ, BHZ, 2, @done, @bcmp
  lda BM
  sec
  sbc #128
  bcs @bcmp
  lda #0
@bcmp:
  cmp DQ
  bcs @done
  sta DQ
  lda #2
  sta ID
@done:
  lda DQ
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

; in: RX, RY   out: A = linear intensity 0..255, HIT = surface id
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
  ldx RX                  ; D = Du / |Du|
  lda C_UU7,x
  eor #$80
  tay
  MULYH MSET
  eor #$80
  sta DXI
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
: eor #$80
  sta DZI
  lda #0                  ; start at the camera
  sta PX0
  sta PX1
  sta PY0
  sta PZ0
  sta TT0
  sta TT1
  lda #ROY
  sta PY1
  lda #<ROZ
  sta PZ1
  lda #1
  sta PLANEF
  lda #MAXSTEP
  sta STEPS
@march:
  jsr sdf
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
:
  lda TT0
  cmp #<TMAX
  bcs @miss
@go:
  lda DQ
  SETV MSET
  ADVANCE DXI, PX0, PX1
  ADVANCE DYI, PY0, PY1
  ADVANCE DZI, PZ0, PZ1
  dec STEPS
  beq @miss
  jmp @march
@miss:                    ; sky, or floor lost in the fog
  lda #0
  sta HIT
  lda DYV
  bmi @fogc
  lsr a
  eor #$FF
  sec
  adc #FOG
  rts
@fogc:
  lda #FOG
  rts

@hit:
  ldx ID
  bne @obj
  stx HIT                 ; floor: N = +y
  lda #SINE
  jmp @lit
@obj:
  dex
  bne @boxn
  lda #1                  ; sphere: N.L = (p - c).L / R
  sta HIT
  lda NQX
  eor #$80
  tay
  MULY LXS
  lda P0
  sta ACC0
  lda P1
  sta ACC1
  lda NQY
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
  lda NQZ
  eor #$80
  tay
  MULY LZS
  clc
  lda P0
  adc ACC0
  sta ACC0
  lda P1
  adc ACC1
  bmi @dark
  asl a
  asl a
  ldy ACC0
  ora LO6,y
  beq @dark
  bpl @lit
  lda #127
  bne @lit
@boxn:                    ; box: N = the face's axis
  ldx BAX
  txa
  clc
  adc #2
  sta HIT
  ldy BSG
  bmi :+
  lda LV,x
  jmp :++
: sec
  lda #0
  sbc LV,x
: beq @dark
  bpl @lit
@dark:
  lda #AMB
  sta VAL
  jmp @fog
@lit:                     ; A = N.L (Q7, 1..127)
  asl a
  cmp #232
  bcc :+
  lda #231
: sta DIF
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
  adc #AMB
  sta VAL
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
  lda PY1
  bmi :+
  cmp #YTOP
  bcc :+
  rts
: ldx #5
@sv:
  lda PX0,x
  sta HP,x
  dex
  bpl @sv
  lda #0
  sta PLANEF              ; the floor cannot hide the light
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
  lda PY1
  bmi :+
  cmp #YTOP               ; above everything: clear
  bcs @done
: jsr sdf
  beq @block
  asl a
  bcs @step
  cmp SS
  bcs @step
  ldx SS
  lda INV4,x
  SETV MSET
  lda DQ
  eor #$80
  tay
  MULY MSET
  bne @step               ; >= 256
  lda P0
  cmp RES
  bcs @step
  sta RES
@step:
  lda DQ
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
