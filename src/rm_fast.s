; REAL RAYMARCHER for the NES -- NROM-256, ca65, hand-written 6502
; Every pixel, every frame: build the camera ray, sphere-trace the SDF
; (sphere + floor), shade with N.L, and march a soft-shadow ray toward the
; light. The sphere bounces and the light orbits, so nothing is precomputed.
; Arithmetic: 8x8 quarter-square multiply, 16-bit fixed point, sqrt by table.
; SELECT: palette   LEFT/RIGHT: time direction   A: pause

PPUCTRL   = $2000
PPUMASK   = $2001
PPUSTATUS = $2002
PPUSCROLL = $2005
PPUADDR   = $2006
PPUDATA   = $2007
JOY1      = $4016

AMB = 24
LIT = 170
FOG = 80

ring    = $0300
ringlo  = $0400
ringhi  = $0408
tilebuf = $0410
COLU    = $0500           ; 65 columns of per-frame terms
COLU2L  = $0550
COLU2H  = $05A0
CU2     = $05F0
CU3     = $0640
R_DUY   = $0690           ; 61 rows of per-frame terms
R_DUZ   = $06CD
R_V2L   = $070A
R_V2H   = $0747
R_BUN   = $0784
R_C1    = $07C1
CI0     = $0200           ; coarse samples (every 4th pixel): intensity / hit id
CD0     = $0211
CI1     = $0222
CD1     = $0233
GV      = $0250           ; 5x5 local grid of one 4x4 cell: intensity / hit id
GI      = $0270
tilebufB = $0430
THRESH  = 40

.segment "HEADER"
  .byte "NES", $1A, 2, 1, $00, $00, 0,0,0,0,0,0,0,0

.segment "ZEROPAGE"
P0: .res 1
P1: .res 1
msign: .res 1
tmpa: .res 1
tmpb: .res 1
mp1: .res 2
mp2: .res 2
mp3: .res 2
mp4: .res 2
qptr: .res 2
E0: .res 1
E1: .res 1
S0: .res 1
S1: .res 1
H2L: .res 1
H2H: .res 1
ACC0: .res 1
ACC1: .res 1
R0: .res 1
R1: .res 1
SD: .res 1
FP: .res 1
D: .res 1
HIT: .res 1
T0: .res 1
T1: .res 1
PY0: .res 1
PY1: .res 1
B0: .res 1
B1: .res 1
DX: .res 1
DY: .res 1
DZ: .res 1
steps: .res 1
FR: .res 1
TH: .res 1
CY: .res 1
LX: .res 1
LZ: .res 1
OCY: .res 1
OCL: .res 1
OCLH: .res 1
CYLX0: .res 1
CYLX1: .res 1
CYLY0: .res 1
CYLY1: .res 1
CYLZ0: .res 1
CYLZ1: .res 1
VV16: .res 2
UU16: .res 2
VV: .res 1
UU: .res 1
DUY: .res 1
DUZ: .res 1
VV2L: .res 1
VV2H: .res 1
IL: .res 1
xi: .res 1
rowy: .res 1
CPXV: .res 1
CPZV: .res 1
BL0: .res 1
BL1: .res 1
SS: .res 1
RES: .res 1
cnt: .res 1
tmp: .res 1
dir: .res 1
head: .res 1
tail: .res 1
budget: .res 1
pal: .res 1
palpend: .res 1
pad: .res 1
padold: .res 1
paused: .res 1
FAR: .res 1
RX: .res 1
RY: .res 1
CC: .res 1
RR: .res 1
VA: .res 1
VB: .res 1
VC: .res 1
VD: .res 1
VTR: .res 1
VBL: .res 1
VBR: .res 1
VMIN: .res 1
VMAX: .res 1
I0: .res 1
I1: .res 1
I2: .res 1
I3: .res 1
STRD: .res 1
SUB: .res 1
KB: .res 1
K0: .res 1
K1: .res 1
RLX: .res 1
BUN: .res 1
C1UN: .res 1
NOCY: .res 1

.include "rmtables.s"

; ------------------------------------------------------------------ macros
.macro ASR7               ; A = (P0,P1) >> 7, low 8 bits
  lda P0
  asl a
  lda P1
  rol a
.endmacro
.macro ASR7_16            ; R0,R1 = (P0,P1) >> 7, sign-extended
  lda P0
  asl a
  lda P1
  rol a
  sta R0
  lda #0
  adc #$FF
  eor #$FF
  sta R1
.endmacro
.macro P_TO_ACC
  lda P0
  sta ACC0
  lda P1
  sta ACC1
.endmacro
.macro ACC_ADD_P          ; ACC += P
  clc
  lda ACC0
  adc P0
  sta ACC0
  lda ACC1
  adc P1
  sta ACC1
.endmacro
.macro P_ADD_ACC          ; P += ACC
  clc
  lda P0
  adc ACC0
  sta P0
  lda P1
  adc ACC1
  sta P1
.endmacro
.macro ABS_A              ; (no labels, so cheap-local scopes survive)
  ora #0
  bpl *+7
  eor #$FF
  clc
  adc #1
.endmacro

.macro MULIL              ; P = A * IL  (signed A): (A+128)*IL - 128*IL, branch-free
  eor #$80
  tay
  sec
  lda (mp1),y
  sbc (mp3),y
  tax
  lda (mp2),y
  sbc (mp4),y
  sta P1
  txa
  sec
  sbc K0
  sta P0
  lda P1
  sbc K1
  sta P1
.endmacro
.macro ASR6_8             ; A = (P >> 6) low 8 bits   (destroys P1)
  lda P0
  asl a
  rol P1
  asl a
  rol P1
  lda P1
.endmacro

.segment "CODE"
; ------------------------------------------------------------------ math
mulu:                     ; P = A * Y   (unsigned 8x8, quarter squares)
  sta mp1
  sta mp2
  eor #$FF
  sta mp3
  sta mp4
  sec
  lda (mp1),y
  sbc (mp3),y
  sta P0
  lda (mp2),y
  sbc (mp4),y
  sta P1
  rts

muls:                     ; P = A * Y   (signed x signed)
  sta tmpa
  sty tmpb
  eor tmpb
  sta msign
  lda tmpb
  ABS_A
  tay
  lda tmpa
  ABS_A
  jsr mulu
  bit msign
  bmi negP
  rts

mulsu:                    ; P = A * Y   (signed A x unsigned Y)
  sta msign
  ABS_A
  jsr mulu
  bit msign
  bmi negP
  rts

negP:
  sec
  lda #0
  sbc P0
  sta P0
  lda #0
  sbc P1
  sta P1
  rts

sqrt16:                   ; A = sqrt(S0,S1)  two-range table
  lda S1
  cmp #16
  bcs @t2
  asl a
  asl a
  asl a
  asl a
  sta tmp
  lda S0
  lsr a
  lsr a
  lsr a
  lsr a
  ora tmp
  tax
  lda SQRT1,x
  rts
@t2:
  tax
  lda SQRT2,x
  rts

; signed distance to the sphere at offset E (16-bit) from the ray's closest
; approach, with perpendicular distance^2 in H2:  sqrt(E^2 + H2) - R
sphd:
  lda E1
  bpl @pos
  sec
  lda #0
  sbc E0
  sta E0
  lda #0
  sbc E1
  sta E1
@pos:
  lda E1
  bne @far
  lda E0
  cmp #159
  bcs @far
  cmp #128
  bcc @near
  sbc #32                 ; |E| - R is a safe lower bound out here
  rts
@far:
  lda #127
  rts
@near:
  tax
  clc
  lda SQELO,x
  adc H2L
  sta S0
  lda SQEHI,x
  adc H2H
  sta S1
  jsr sqrt16
  cmp #159
  bcs @far
  sec
  sbc #32
  rts

sqc_add:                  ; H2 += square(clamp127(|round(P/128)|))
  clc
  lda P0
  adc #64
  sta P0
  lda P1
  adc #0
  sta P1
  lda P0
  asl a
  lda P1
  rol a
  bcc @p
  eor #$FF
  adc #0                  ; carry set: two's-complement negate
@p:
  cmp #128
  bcc :+
  lda #127
: tax
  clc
  lda H2L
  adc SQELO,x
  sta H2L
  lda H2H
  adc SQEHI,x
  sta H2H
  rts

r8sq:                     ; H2 += square(clamp127(|round(P/256)|))
  clc
  lda P0
  adc #$80
  lda P1
  adc #0
  ABS_A
  cmp #128
  bcc :+
  lda #127
: tax
  clc
  lda H2L
  adc SQELO,x
  sta H2L
  lda H2H
  adc SQEHI,x
  sta H2H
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
  adc #32
  sta CY
  lda TH                  ; light direction (35 deg elevation)
  clc
  adc #64
  tax
  lda SIN,x
  ldy #105
  jsr mulsu
  ASR7
  sta LX
  ldx TH
  lda SIN,x
  ldy #105
  jsr mulsu
  ASR7
  sta LZ
  lda CY
  sec
  sbc #48
  sta OCY
  ldy #73                 ; ocL = (oc . L)
  jsr muls
  P_TO_ACC
  lda #112
  ldy LZ
  jsr muls
  P_ADD_ACC
  ASR7
  sta OCL
  ora #0
  lda #0
  bcc :+                  ; (carry here = sign of P1)
  lda #$FF
: sta OCLH
  lda CY
  ldy #73
  jsr muls
  lda P0
  sta CYLY0
  lda P1
  sta CYLY1
  lda CY
  ldy LX
  jsr muls
  lda P0
  sta CYLX0
  lda P1
  sta CYLX1
  lda CY
  ldy LZ
  jsr muls
  lda P0
  sta CYLZ0
  lda P1
  sta CYLZ1
  lda #0
  sec
  sbc OCY
  sta NOCY
  lda #<UU0                ; per-column terms for this frame
  sta UU16
  lda #>UU0
  sta UU16+1
  ldx #0
@col:
  stx xi
  lda UU16+1
  sta COLU,x
  sta UU
  clc
  lda UU16
  adc #<DUU
  sta UU16
  lda UU16+1
  adc #>DUU
  sta UU16+1
  lda UU
  ABS_A
  tay
  jsr mulu
  ldx xi
  lda P0
  sta COLU2L,x
  lda P1
  sta COLU2H,x
  lda UU
  ldy #112
  jsr muls
  ASR6_8
  ldx xi
  sta CU2,x
  lda UU
  ldy NOCY
  jsr muls
  ASR6_8
  ldx xi
  sta CU3,x
  inx
  cpx #65
  bne @col
  jmp row_setup

; ------------------------------------------------------------------ one ray
; in: DX,DY,DZ (Q7 unit direction)   out: A = linear intensity 0..255
trace:                    ; in: DX,DY,DZ, B (closest-approach t), H2 (perp dist^2)
  lda #0
  sta T0
  sta T1
  sta PY0
  lda #$0C                ; py = 1.5 * 32 * 64
  sta PY1
  lda #24
  sta steps
  lda H2L                 ; bounding test: closest approach > R+1/16 -> sphere can't be hit
  cmp #<1157
  lda H2H
  sbc #>1157
  lda #0
  rol a
  sta FAR
  lda DY
  bmi down
  lda FAR
  beq up
  jmp upmiss              ; rising and missing the sphere: sky, zero steps
up:                       ; rising ray: only the sphere can be hit
  sec
  lda T0
  sbc B0
  sta E0
  lda T1
  sbc B1
  sta E1
  bmi @calc
  ora E0
  bne @miss               ; past closest approach: can never hit
@calc:
  jsr sphd
  sta D
  sec
  sbc #2
  bvc :+
  eor #$80
: bpl @step
  lda #1
  sta HIT
  jmp shade
@step:
  clc
  lda T0
  adc D
  sta T0
  lda T1
  adc #0
  sta T1
  cmp #2
  bcc @tok
  bne @miss
  lda T0
  cmp #$80
  bcs @miss
@tok:
  dec steps
  bne up
@miss:
upmiss:
  lda #0
  sta HIT
  jmp shade

down:
  lda #48                 ; camera height 1.5 (8.8)
  sta PY1
  lda DY                  ; fixed multiplicand |Dy| for the py update
  ABS_A
  sta mp1
  sta mp2
  eor #$FF
  sta mp3
  sta mp4
@loop:
  lda FAR
  sta RLX
  bne @behind
  sec
  lda T0
  sbc B0
  sta E0
  lda T1
  sbc B1
  sta E1
  bmi @calc
  ora E0
  beq @calc
  inc RLX                 ; sphere is behind us: only the floor is left
@behind:
  lda #127
  bne @sdset
@calc:                    ; inline sphere distance, e <= 0 so |e| = -e
  sec
  lda #0
  sbc E0
  sta E0
  lda #0
  sbc E1
  bne @far
  lda E0
  cmp #159
  bcs @far
  cmp #128
  bcc @near
  sbc #32
  bne @sdset
@far:
  lda #127
  bne @sdset
@near:
  tax
  clc
  lda SQELO,x
  adc H2L
  sta S0
  lda SQEHI,x
  adc H2H
  cmp #16
  bcs @t2
  asl a
  asl a
  asl a
  asl a
  sta tmp
  lda S0
  lsr a
  lsr a
  lsr a
  lsr a
  ora tmp
  tax
  lda SQRT1,x
  jmp @sq
@t2:
  tax
  lda SQRT2,x
@sq:
  cmp #159
  bcs @far
  sec
  sbc #32
@sdset:
  sta SD
  lda PY1                 ; floor distance = height (8.8 hi byte)
  sta FP
  lda SD                  ; d = min(sd, fp)
  sec
  sbc FP
  bvc :+
  eor #$80
: bmi @sdl
  lda FP
  ldx #2
  bne @dset
@sdl:
  lda SD
  ldx #1
@dset:
  sta D
  sec
  sbc #2
  bvc :+
  eor #$80
: bpl @nohit
  stx HIT
  jmp shade
@nohit:
  lda RLX
  beq @norm
  ldy D                   ; over-relaxed floor step: d*(2 - |Dy|/128)
  sec
  lda (mp1),y
  sbc (mp3),y
  sta P0
  lda (mp2),y
  sbc (mp4),y
  sta P1
  lda P0
  asl a
  lda P1
  rol a
  sta tmp
  lda D
  asl a
  sec
  sbc tmp
  sta D
@norm:
  clc
  lda T0
  adc D
  sta T0
  lda T1
  adc #0
  sta T1
  cmp #2                  ; t >= 640 ?
  bcc @tok
  bne @miss
  lda T0
  cmp #$80
  bcs @miss
@tok:
  ldy D                   ; py -= 2*d*|Dy|
  sec
  lda (mp1),y
  sbc (mp3),y
  sta P0
  lda (mp2),y
  sbc (mp4),y
  asl P0
  rol a
  sta P1
  sec
  lda PY0
  sbc P0
  sta PY0
  lda PY1
  sbc P1
  sta PY1
  dec steps
  beq @miss
  jmp @loop
@miss:
  lda #0
  sta HIT

shade:
  lda HIT
  bne @hit
  lda DY                  ; sky / fog
  bmi @fog
  beq @fog
  lsr a
  eor #$FF
  sec
  adc #FOG
  rts
@fog:
  lda #FOG
  rts
@hit:
  cmp #1
  beq sphere
  jmp floor

sphere:                   ; N.L * R = t (D.L) - oc.L
  lda DX
  ldy LX
  jsr muls
  P_TO_ACC
  lda DY
  ldy #73
  jsr muls
  ACC_ADD_P
  lda DZ
  ldy LZ
  jsr muls
  P_ADD_ACC
  ASR7
  ldy T0
  ldx T1
  beq :+
  ldy #255
: jsr mulsu
  ASR7_16
  sec
  lda R0
  sbc OCL
  sta R0
  lda R1
  sbc OCLH
  bmi @zero
  bne @max
  lda R0
  cmp #34
  bcc @ok
@max:
  lda #33
  bne @ok
@zero:
  lda #0
@ok:
  sta tmp                 ; AMB + v*7
  asl a
  asl a
  asl a
  sec
  sbc tmp
  clc
  adc #AMB
  rts

floor:
  lda T1
  beq @near
  sec                     ; far floor: fade to fog
  sbc #1
  lsr a
  lda T0
  ror a
  eor #$FF
  tay
  lda #(LIT-FOG)
  jsr mulu
  lda P1
  clc
  adc #FOG
  rts
@near:
  lda DX                  ; hit point relative to sphere centre
  ldy T0
  jsr mulsu
  ASR7_16
  sec
  lda #0
  sbc R0
  sta R0
  lda #0
  sbc R1
  sta R1
  jsr fits7
  bcs @lit
  sta CPXV
  lda DZ
  ldy T0
  jsr mulsu
  ASR7_16
  sec
  lda #112
  sbc R0
  sta R0
  lda #0
  sbc R1
  sta R1
  jsr fits7
  bcs @lit
  sta CPZV
  ; bL = cp . L
  lda CPXV
  ldy LX
  jsr muls
  P_TO_ACC
  clc
  lda ACC0
  adc CYLY0
  sta ACC0
  lda ACC1
  adc CYLY1
  sta ACC1
  lda CPZV
  ldy LZ
  jsr muls
  P_ADD_ACC
  ASR7_16
  lda R0
  sta BL0
  lda R1
  sta BL1
  bmi @lit
  ora BL0
  bne @shadow
@lit:
  lda #255
  sta RES
  jmp @out
@shadow:
  ; h^2 = |cp x L|^2
  lda #0
  sta H2L
  sta H2H
  lda CPZV
  ldy #73
  jsr muls
  sec
  lda CYLZ0
  sbc P0
  sta P0
  lda CYLZ1
  sbc P1
  sta P1
  jsr sqc_add
  lda CPXV
  ldy LZ
  jsr muls
  P_TO_ACC
  lda CPZV
  ldy LX
  jsr muls
  sec
  lda P0
  sbc ACC0
  sta P0
  lda P1
  sbc ACC1
  sta P1
  jsr sqc_add
  lda CPXV
  ldy #73
  jsr muls
  sec
  lda P0
  sbc CYLX0
  sta P0
  lda P1
  sbc CYLX1
  sta P1
  jsr sqc_add
  ; soft-shadow march toward the light
  lda #8
  sta SS
  lda #255
  sta RES
  lda H2L                 ; bound: passes > R + 25 from the sphere -> fully lit
  cmp #<3249
  lda H2H
  sbc #>3249
  bcc :+
  jmp @out
: lda #12
  sta cnt
@sl:
  sec
  lda SS
  sbc BL0
  sta E0
  lda #0
  sbc BL1
  sta E1
  jsr sphd
  ora #0
  beq @blk
  bmi @blk
  sta SD
  ldx SS
  ldy INV,x
  jsr mulu
  lda P1
  beq :+
  lda #255
  bne @r
: lda P0
@r:
  cmp RES
  bcs :+
  sta RES
: lda SD
  cmp #3
  bcs :+
  lda #3
: cmp #41
  bcc :+
  lda #40
: clc
  adc SS
  sta SS
  cmp #200
  bcs @out
  dec cnt
  bne @sl
  beq @out
@blk:
  lda #0
  sta RES
@out:
  lda RES
  ldy #(LIT-AMB)
  jsr mulu
  lda P1
  clc
  adc #AMB
  rts

fits7:                    ; R0,R1 in -127..127 ? -> A = R0, C clear ; else C set
  lda R1
  bne @neg
  lda R0
  cmp #128
  rts                     ; C set if >= 128
@neg:
  cmp #$FF
  bne @bad
  lda R0
  cmp #129
  bcc @bad
  clc
  rts
@bad:
  sec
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
@vw1: bit PPUSTATUS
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
@vw2: bit PPUSTATUS
  bpl @vw2
  lda #$20
  sta PPUADDR
  lda #$00
  sta PPUADDR
  ldx #4
  ldy #0
@nt:
  sta PPUDATA
  iny
  bne @nt
  dex
  bne @nt
  jsr write_palette
  lda #>SQ1LO
  sta mp1+1
  lda #>SQ1HI
  sta mp2+1
  lda #>SQ2LO
  sta mp3+1
  lda #>SQ2HI
  sta mp4+1
  lda #1
  sta dir
  lda #0
  sta PPUADDR
  sta PPUADDR
  sta PPUSCROLL
  sta PPUSCROLL
  lda #%10000000
  sta PPUCTRL
  lda #%00001010
  sta PPUMASK

frame:
  jsr frame_setup
  lda #0                  ; first coarse row (y = 0)
  sta RY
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
  clc
  adc #4
  sta RY
  jsr coarse_row
  lda #0
  sta CC
cell:
  ldx CC                  ; corners of this 4x4 block
  lda CI0,x
  sta GV+0
  lda CD0,x
  sta GI+0
  lda CI0+1,x
  sta GV+4
  lda CD0+1,x
  sta GI+4
  lda CI1,x
  sta GV+20
  lda CD1,x
  sta GI+20
  lda CI1+1,x
  sta GV+24
  lda CD1+1,x
  sta GI+24
  lda #0
  ldx #4
  jsr setq
  jsr u4
  bcs @detail
  lda GI+0                ; smooth block: interpolate the 5 midpoints
  sta GI+2
  sta GI+10
  sta GI+14
  sta GI+22
  sta GI+12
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
  jmp @subs
@detail:                  ; detail: trace the 5 midpoints
  ldx #2
  jsr gtrace
  ldx #10
  jsr gtrace
  ldx #12
  jsr gtrace
  ldx #14
  jsr gtrace
  ldx #22
  jsr gtrace
@subs:
  lda #0
  sta SUB
@sl:
  ldx SUB
  lda SUBK,x
  sta KB
  ldx #2
  jsr setq
  jsr u4
  bcs @tr
  ldx KB                  ; interpolate tr, bl, br
  lda GV,x
  clc
  adc GV+2,x
  ror a
  sta GV+1,x
  sta tmp
  lda GV,x
  clc
  adc GV+10,x
  ror a
  sta GV+5,x
  lda GV+10,x
  clc
  adc GV+12,x
  ror a
  clc
  adc tmp
  ror a
  sta GV+6,x
  jmp @nx
@tr:
  lda KB
  clc
  adc #1
  tax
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
@nx:
  inc SUB
  lda SUB
  cmp #4
  bne @sl
  ; emit four tiles
  lda CC
  asl a
  tay
  ldx #0
  jsr mktile
  sta tilebuf,y
  ldx #2
  jsr mktile
  sta tilebuf+1,y
  ldx #10
  jsr mktile
  sta tilebufB,y
  ldx #12
  jsr mktile
  sta tilebufB+1,y
  inc CC
  lda CC
  cmp #16
  beq :+
  jmp cell
: lda RR                  ; submit the two tile rows of this band
  asl a
  asl a
  ora #1
  sta rowy
  jsr submit
  ldx #31
@c2:
  lda tilebufB,x
  sta tilebuf,x
  dex
  bpl @c2
  lda rowy
  clc
  adc #2
  sta rowy
  jsr submit
  inc RR
  lda RR
  cmp #15
  beq :+
  jmp band
: lda paused
  bne :+
  lda FR
  clc
  adc dir
  sta FR
: jmp frame

SUBK: .byte 0, 2, 10, 12
GDX:  .byte 0,1,2,3,4, 0,1,2,3,4, 0,1,2,3,4, 0,1,2,3,4, 0,1,2,3,4
GDY:  .byte 0,0,0,0,0, 1,1,1,1,1, 2,2,2,2,2, 3,3,3,3,3, 4,4,4,4,4

setq:                     ; I0..I3 = A, A+X, A+5X, A+6X
  sta I0
  stx STRD
  clc
  adc STRD
  sta I1
  lda STRD
  asl a
  asl a
  adc STRD                ; 5X
  adc I0
  sta I2
  clc
  adc STRD
  sta I3
  rts

u4:                       ; C clear if GI equal at I0..I3 and GV spread <= THRESH
  ldx I0
  lda GI,x
  ldx I1
  cmp GI,x
  bne u4_no
  ldx I2
  cmp GI,x
  bne u4_no
  ldx I3
  cmp GI,x
  bne u4_no
  ldx I0
  lda GV,x
  sta VMIN
  sta VMAX
  .repeat 3, I
  .scope
  ldx I1+I
  lda GV,x
  cmp VMIN
  bcs :+
  sta VMIN
: cmp VMAX
  bcc :+
  sta VMAX
:
  .endscope
  .endrepeat
  lda VMAX
  sec
  sbc VMIN
  cmp #(THRESH+1)
  rts
u4_no:
  sec
  rts

gtrace:                   ; trace grid point X of the current cell into GV/GI
  txa
  pha
  lda CC
  asl a
  asl a
  clc
  adc GDX,x
  sta RX
  lda RR
  asl a
  asl a
  clc
  adc GDY,x
  sta RY
  jsr ray
  sta tmpb
  pla
  tax
  lda tmpb
  sta GV,x
  lda HIT
  sta GI,x
  rts

mktile:                   ; A = tile index for the 2x2 pixels at grid X
  stx tmpa
  lda GV,x
  tax
  lda Q0,x
  sta tmpb
  ldx tmpa
  lda GV+1,x
  tax
  lda Q1,x
  ora tmpb
  sta tmpb
  ldx tmpa
  lda GV+5,x
  tax
  lda Q2,x
  ora tmpb
  sta tmpb
  ldx tmpa
  lda GV+6,x
  tax
  lda Q3,x
  ora tmpb
  rts

coarse_row:               ; trace x = 0,4,..,64 at row RY into CI1/CD1
  lda #0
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
  inc CC
  lda CC
  cmp #17
  bne @lp
  rts

ray:                      ; trace pixel (RX,RY) -> A = intensity, HIT = surface id
  ldy RY
  lda R_DUY,y
  sta DUY
  lda R_DUZ,y
  sta DUZ
  lda R_V2L,y
  sta VV2L
  lda R_V2H,y
  sta VV2H
  lda R_BUN,y
  sta BUN
  lda R_C1,y
  sta C1UN
  lda RX
  sta xi
  ldx xi                  ; 1/|ray| from u^2+v^2
  clc
  lda COLU2L,x
  adc VV2L
  sta P0
  lda COLU2H,x
  adc VV2H
  cmp #16
  bcc :+
  lda #255
  bne @idx
: asl a
  asl a
  asl a
  asl a
  sta tmp
  lda P0
  lsr a
  lsr a
  lsr a
  lsr a
  ora tmp
@idx:
  tax
  lda INVL,x
  sta mp1                 ; every per-pixel product shares the factor 1/|ray|
  sta mp2
  lsr a
  sta K1
  lda #0
  ror a
  sta K0
  lda mp1
  eor #$FF
  sta mp3
  sta mp4
  ldx xi
  lda COLU,x
  MULIL
  ASR7
  sta DX
  lda DUY
  MULIL
  ASR7
  sta DY
  lda DUZ
  MULIL
  ASR7
  sta DZ
  lda BUN
  MULIL
  lda P1
  sta B0
  ldx #0
  ora #0
  bpl :+
  ldx #$FF
: stx B1
  lda #0
  sta H2L
  sta H2H
  lda C1UN
  MULIL
  jsr r8sq
  ldx xi
  lda CU2,x
  MULIL
  jsr r8sq
  ldx xi
  lda CU3,x
  MULIL
  jsr r8sq
  jmp trace

row_setup:                ; per-row terms for rows 0..60 of this frame
  lda #<VV0
  sta VV16
  lda #>VV0
  sta VV16+1
  lda #0
  sta rowy
@rl:
  lda VV16+1
  sta VV
  clc
  lda VV16
  adc #<DVV
  sta VV16
  lda VV16+1
  adc #>DVV
  sta VV16+1
  lda VV
  ldy #124
  jsr muls
  ASR7
  clc
  adc #<(-13)
  sta DUY
  lda VV
  ldy #27
  jsr muls
  ASR7
  clc
  adc #63
  sta DUZ
  lda VV
  ABS_A
  tay
  jsr mulu
  lda P0
  sta VV2L
  lda P1
  sta VV2H
  lda DUY                 ; bun = (Du . oc) >> 6
  ldy OCY
  jsr muls
  P_TO_ACC
  lda DUZ
  ldy #112
  jsr muls
  P_ADD_ACC
  ASR6_8
  sta BUN
  lda OCY                 ; c1un = (ocy*Duz - ocz*Duy) >> 6
  ldy DUZ
  jsr muls
  P_TO_ACC
  lda #112
  ldy DUY
  jsr muls
  sec
  lda ACC0
  sbc P0
  sta P0
  lda ACC1
  sbc P1
  sta P1
  ASR6_8
  sta C1UN
  ldx rowy
  lda DUY
  sta R_DUY,x
  lda DUZ
  sta R_DUZ,x
  lda VV2L
  sta R_V2L,x
  lda VV2H
  sta R_V2H,x
  lda BUN
  sta R_BUN,x
  lda C1UN
  sta R_C1,x
  inc rowy
  lda rowy
  cmp #61
  beq :+
  jmp @rl
: rts

submit:
@wait:
  lda head
  sec
  sbc tail
  and #7
  cmp #7
  beq @wait
  lda head
  asl a
  asl a
  asl a
  asl a
  asl a
  tax
  ldy #0
@cp:
  lda tilebuf,y
  sta ring,x
  inx
  iny
  cpy #32
  bne @cp
  ldx head
  lda rowy
  lsr a
  sta tmp
  lda #0
  .repeat 5
  asl tmp
  rol a
  .endrepeat
  ora #$20
  sta ringhi,x
  lda tmp
  sta ringlo,x
  inx
  txa
  and #7
  sta head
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
  lda tmp                 ; main code uses tmp; NMI preserves it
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
  bne @go
  jmp @updone
@go:
  lda PPUSTATUS
  lda ringhi,y
  sta PPUADDR
  lda ringlo,y
  sta PPUADDR
  tya
  asl a
  asl a
  asl a
  asl a
  asl a
  tax
  .repeat 32
  lda ring,x
  sta PPUDATA
  inx
  .endrepeat
  iny
  tya
  and #7
  sta tail
  dec budget
  beq @updone
  jmp @up
@updone:
  lda #0
  sta PPUADDR
  sta PPUADDR
  sta PPUSCROLL
  sta PPUSCROLL
  lda #%10000000
  sta PPUCTRL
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
  sta tmp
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
