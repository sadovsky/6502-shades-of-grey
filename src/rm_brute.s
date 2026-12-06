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
COLU    = $0500
COLU2L  = $0540
COLU2H  = $0580
CU2     = $05C0
CU3     = $0600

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
  cpx #64
  bne @col
  rts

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
  lda DY
  bmi down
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
  lda #0
  sta RLX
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
  lda #12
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
  lda #<VV0
  sta VV16
  lda #>VV0
  sta VV16+1
  lda #0
  sta rowy
rowloop:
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
  lda rowy
  and #1
  bne :+
  ldx #31
  lda #0
@cl:
  sta tilebuf,x
  dex
  bpl @cl
: lda #<UU0
  sta UU16
  lda #>UU0
  sta UU16+1
  lda #0
  sta xi
pixloop:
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
  jsr trace
  tay
  lda rowy
  and #1
  asl a
  sta tmp
  lda xi
  and #1
  ora tmp
  clc
  adc #>Q0
  sta qptr+1
  lda (qptr),y
  sta tmp
  lda xi
  lsr a
  tay
  lda tmp
  ora tilebuf,y
  sta tilebuf,y
  inc xi
  lda xi
  cmp #64
  beq :+
  jmp pixloop
: lda rowy
  and #1
  beq :+
  jsr submit
: inc rowy
  lda rowy
  cmp #60
  beq :+
  jmp rowloop
: lda paused
  bne :+
  lda FR
  clc
  adc dir
  sta FR
: jmp frame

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
