; TURBO RAYMARCHER for the NES -- NROM-256, ca65, hand-written 6502
;
; Same scene as rm_fast.s (bouncing sphere, floor, orbiting light, soft shadow),
; and still marched: primary rays sphere-trace the sphere's distance field and
; floor points march a shadow ray toward the light.  What changed is everything
; around the marches.  ref_turbo.py is the bit-exact model of this file.
;
;  * one signed quarter-square table; multiplying by a per-frame constant
;    (light, sphere height) is 35 cycles through pointers set once per frame
;  * |oc x Du|^2 separates into a row term + a column term, so "can this ray
;    touch the sphere?" is a 16-bit add and a table compare -- no multiplies
;  * the march tracks only the distance to closest approach (8 bits, quarter
;    units): 41 cycles a step
;  * the camera has no roll, so the floor is solved per row: depth, fog and the
;    z half of each shadow term are row constants
;  * the shadow march starts at the shadow ray's closest approach and stops
;    when k*d/t turns back up
;  * shared cell edges are traced once; flat cells are filled from one lookup
;  * frames are drawn into the hidden nametable and flipped when complete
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

.include "turbotables.s"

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
  adc #32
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
  sta LX
  ldx TH
  lda SIN,x
  eor #$80
  tay
  MULY MSET
  ASR7
  sta LZ
  cmp #$80                ; Lz << 7, 16 bits
  ror a
  sta LZ71
  lda #0
  ror a
  sta LZ70
  lda CY
  sec
  sbc #48
  sta OCY
  ldy #0                  ; 4 * ocy, 16 bits
  asl a
  asl a
  sta OCY40
  lda OCY
  bpl :+
  dey
: sty OCY41
  lda LX
  ldx #LXS
  jsr setc
  lda LZ
  ldx #LZS
  jsr setc
  lda OCY
  ldx #OCS
  jsr setc
  lda OCY                 ; OCL = ocy*Ly + 112*Lz
  eor #$80
  tay
  MULY LYS
  lda P0
  sta ACC0
  lda P1
  sta ACC1
  ldy #(112 ^ $80)
  MULY LZS
  clc
  lda P0
  adc ACC0
  sta OCL0
  lda P1
  adc ACC1
  sta OCL1
  lda CY
  eor #$80
  tay
  MULY LXS
  lda P0
  sta CYLX0
  lda P1
  sta CYLX1
  MULY LYS
  lda P0
  sta CYLY0
  lda P1
  sta CYLY1
  MULY LZS
  lda P0
  sta CYLZ0
  lda P1
  sta CYLZ1

  ldx #64                 ; ---- per-column terms
@col:
  lda C_UU7,x             ; c3 = round(-ocy*uu / 32), quarter units
  eor #$80
  tay
  MULY OCS
  sec
  lda #16
  sbc P0
  sta P0
  lda #0
  sbc P1
  asl a
  asl a
  asl a
  sta tmp
  lda P0
  LSR5
  ora tmp
  bpl :+
  eor #$FF
  clc
  adc #1
: tay
  clc
  lda C_SQC2L,x
  adc SQ4L,y
  sta H2CXL,x
  lda C_SQC2H,x
  adc SQ4H,y
  bcc :+
  lda #$FF
  sta H2CXL,x
: sta H2CXH,x
  lda C_UU15L,x           ; COLL = (uu15 * Lx) >> 8     (uu.Lx, Q14)
  sta tmp2
  eor #$80
  tay
  MULYH LXS
  bit tmp2
  bpl :+
  clc
  adc LX
: sta tmp
  ldy #0
  ora #0
  bpl :+
  dey
: sty tmp2
  lda C_UU15H,x
  eor #$80
  tay
  MULY LXS
  clc
  lda P0
  adc tmp
  sta COLLL,x
  lda P1
  adc tmp2
  sta COLLH,x
  dex
  bmi :+
  jmp @col
:
  ldx #60                 ; ---- per-row terms
@row:
  lda R_DUY7,x            ; BUN4 = K2 + round(ocy*duy / 32)    4*(oc.Du)
  eor #$80
  tay
  MULY OCS
  clc
  lda P0
  adc #16
  sta P0
  lda P1
  adc #0
  asl a
  asl a
  asl a
  sta tmp
  lda P0
  LSR5
  ora tmp
  ldy #0
  cmp #$80
  bcc :+
  dey
: clc
  adc R_K2L,x
  sta BUN4L,x
  tya
  adc R_K2H,x
  sta BUN4H,x
  lda R_DZ9,x             ; c1 = 4*ocy + round(ocy*dz9 / 128) - K1
  eor #$80
  tay
  MULY OCS
  clc
  lda P0
  adc #64
  sta P0
  lda P1
  adc #0
  asl P0
  rol a
  ldy #0
  cmp #$80
  bcc :+
  dey
: clc
  adc OCY40
  sta P0
  tya
  adc OCY41
  sta P1
  sec
  lda P0
  sbc R_K1L,x
  sta P0
  lda P1
  sbc R_K1H,x
  bpl :+
  sta P1
  sec
  lda #0
  sbc P0
  sta P0
  lda #0
  sbc P1
: beq :+
  lda #$FF
  sta H2RXL,x
  bne @h2rdone
: ldy P0
  lda SQ4L,y
  sta H2RXL,x
  lda SQ4H,y
@h2rdone:
  sta H2RXH,x
  lda R_DZ9,x             ; ROWL = K3 + (Lz<<7) + round(Lz*dz9 / 4)   Duy.Ly + Duz.Lz, Q14
  eor #$80
  tay
  MULY LZS
  clc
  lda P0
  adc #2
  sta P0
  lda P1
  adc #0
  cmp #$80
  ror a
  ror P0
  cmp #$80
  ror a
  ror P0
  sta P1
  clc
  lda P0
  adc LZ70
  sta P0
  lda P1
  adc LZ71
  sta P1
  clc
  lda P0
  adc R_K3L,x
  sta ROWLL,x
  lda P1
  adc R_K3H,x
  sta ROWLH,x
  cpx #NEAR0
  bcs :+
  jmp @next
:
  lda R_CPZ,x             ; near-floor rows: the z half of the shadow terms
  eor #$80
  tay
  MULY LZS                ; BLR = cy*Ly + cpz*Lz
  clc
  lda P0
  adc CYLY0
  sta BLRL-NEAR0,x
  lda P1
  adc CYLY1
  sta BLRH-NEAR0,x
  MULY LXS                ; ZLX = cpz*Lx
  lda P0
  sta ZLXL-NEAR0,x
  lda P1
  sta ZLXH-NEAR0,x
  MULY LYS                ; HA = ((cy*Lz - cpz*Ly) / 32)^2
  sec
  lda CYLZ0
  sbc P0
  sta P0
  lda CYLZ1
  sbc P1
  ABSC @hasat
  tay
  lda SQ4L,y
  sta HAL-NEAR0,x
  lda SQ4H,y
  bcc @hadone             ; (always: C clear after ABSC)
@hasat:
  lda #$FF
  sta HAL-NEAR0,x
@hadone:
  sta HAH-NEAR0,x
@next:
  dex
  bmi :+
  jmp @row
: rts

; ------------------------------------------------------------------ one ray
ray_other:                ; not the sphere: sky, fog row, lit row or shadowed floor
  lda #0
  sta HIT
  ldy RY
  ldx R_CLS,y
  beq @sky
  dex
  beq @fog
  dex
  bne :+
  jmp floor_near
: lda #LITV
  rts
@fog:
  lda R_FOG,y
  rts
@sky:
  ldx IDX
  lda INVL,x
  SETV MSET
  lda R_DUY7,y
  eor #$80
  tay
  MULYH MSET
  lsr a
  eor #$FF
  sec
  adc #FOG
  rts


; in: RX, RY   out: A = linear intensity 0..255, HIT = 1 if it is the sphere
ray:
  ldx RX
  ldy RY
  clc
  lda C_C8,x              ; |Du|^2 - 1  ->  index of 1/|ray|
  adc R_R8,y
  bcc :+
  lda #255
: sta IDX
  clc
  lda H2RXL,y             ; |oc x Du|^2 = row term + column term
  adc H2CXL,x
  sta HX0
  lda H2RXH,y
  adc H2CXH,x
  bcs ray_other
  sta HX1
  ldx IDX
  lda HX0                 ; closest approach outside R + 1/2 ?
  cmp FTXL,x
  lda HX1
  sbc FTXH,x
  bcs ray_other
  lda BUN4H,y
  bmi ray_other
  bne @cand
  lda BUN4L,y
  bne @cand
  jmp ray_other
@cand:
  lda INVL,x
  sta IL
  SETV MSET
  lda BUN4L,y             ; b4 = BUN4 * il >> 8     (closest approach, quarter units)
  sta tmp
  eor #$80
  tay
  MULYH MSET
  bit tmp
  bpl :+
  clc
  adc IL
: sta B4L
  lda #0
  sta B4H
  ldy RY
  lda BUN4H,y
  beq :+
  clc
  lda B4L
  adc IL
  sta B4L
  rol B4H
: lda IL2T,x              ; H2X = HX * il^2 >> 16   (perpendicular distance^2)
  sta NV
  SETV NSET
  lda HX0
  eor #$80
  tay
  MULYH NSET
  bit HX0
  bpl :+
  clc
  adc NV
: sta tmp
  lda HX1
  eor #$80
  tay
  MULY NSET
  bit HX1
  bpl :+
  clc
  adc NV
: sta H2X1
  clc
  lda P0
  adc tmp
  sta H2X0
  bcc :+
  inc H2X1
: ldx B4L                 ; start: |e| - R is a safe first step when far out
  lda B4H
  bne @far
  cpx #216
  bcc @step
@far:
  ldx #128
@step:                    ; sphere trace:  sd = sqrt(e^2 + h^2) - R
  clc
  lda SQ4L,x
  adc H2X0
  lda SQ4H,x
  adc H2X1
  tay
  lda SDT4,y
  cmp #EPS4
  bcc @hit
  sta SD
  txa
  sbc SD
  tax
  bcs @step
  jmp ray_other

@hit:                     ; X = distance left to closest approach
  stx tmp
  sec
  lda B4L
  sbc tmp
  sta T2
  lda B4H
  sbc #0
  lsr a
  ror T2                  ; hit distance, half units
  lda T2
  bne :+
  lda #1
  sta T2
: SETV NSET
  ldx RX
  ldy RY
  clc
  lda COLLL,x             ; Du.L = column term + row term
  adc ROWLL,y
  sta D0
  lda COLLH,x
  adc ROWLH,y
  sta D1
  lda D0                  ; D.L = Du.L * il >> 8
  eor #$80
  tay
  MULYH MSET
  bit D0
  bpl :+
  clc
  adc IL
: sta tmp
  lda D1
  eor #$80
  tay
  MULY MSET
  clc
  lda P0
  adc tmp
  sta D0
  bcc :+
  inc P1
: lda P1
  sta D1
  lda D0                  ; R (N.L) = t (D.L) - oc.L
  eor #$80
  tay
  MULYH NSET
  bit D0
  bpl :+
  clc
  adc T2
: sta tmp
  lda D1
  eor #$80
  tay
  MULY NSET
  clc
  lda P0
  adc tmp
  sta P0
  bcc :+
  inc P1
: sec
  lda P0
  sbc OCL0
  sta P0
  lda P1
  sbc OCL1
  bmi @zero
  cmp #$20
  bcs @max
  asl a
  asl a
  asl a
  sta tmp
  lda P0
  LSR5
  ora tmp
  cmp #(QMAX+1)
  bcc @ok
@max:
  lda #QMAX
  bne @ok
@zero:
  lda #0
@ok:
  tax
  lda #1
  sta HIT
  lda SHADE,x
  rts

; floor point in a near row: Y = RY.  Soft shadow marched toward the light.
floor_lit:
  lda #LITV
  rts
floor_near:
  lda HAH-NEAR0,y         ; whole row out of the sphere's shadow corridor?
  cmp #LITHI
  bcs floor_lit
  lda R_S,y               ; x of the floor point: uu * depth
  SETV MSET
  ldx RX
  lda C_UU7,x
  eor #$80
  tay
  MULY MSET
  asl P0
  lda P1
  rol a
  bcs @neg
  bmi floor_lit           ; beyond +127
  bpl @in
@neg:
  cmp #129
  bcc floor_lit           ; beyond -127
@in:
  eor #$FF                ; cpx = -px, biased for the multiply index
  clc
  adc #1
  eor #$80
  sta CPI
  tay
  ldx RY
  MULY LXS                ; bL = (cp . L) >> 7 : distance to closest approach
  clc
  lda P0
  adc BLRL-NEAR0,x
  sta P0
  lda P1
  adc BLRH-NEAR0,x
  bmi floor_lit
  asl P0
  rol a
  beq floor_lit
  sta BLV
  MULY LZS                ; h^2 = |cp x L|^2 : row part + two x parts
  sec
  lda ZLXL-NEAR0,x
  sbc P0
  sta P0
  lda ZLXH-NEAR0,x
  sbc P1
  ABSC floor_lit2
  tay
  clc
  lda HAL-NEAR0,x
  adc SQ4L,y
  sta HX0
  lda HAH-NEAR0,x
  adc SQ4H,y
  bcc :+
  jmp floor_lit
:
  sta HX1
  ldy CPI
  MULY LYS
  sec
  lda P0
  sbc CYLX0
  sta P0
  lda P1
  sbc CYLX1
  ABSC floor_lit2
  tay
  clc
  lda HX0
  adc SQ4L,y
  sta HX0
  lda HX1
  adc SQ4H,y
  bcc :+
  jmp floor_lit2
:
  sta HX1
  cmp #LITHI
  bcs floor_lit2
  lda #255                ; march from closest approach while k*sd/s keeps falling
  sta RES
  lda BLV
  cmp #8
  bcs :+
  lda #8
: sta SS
@sl:
  lda SS
  cmp #200
  bcs @done
  sec
  sbc BLV
  cmp #54
  bcs @done
  asl a
  asl a
  tax
  clc
  lda SQ4L,x
  adc HX0
  lda SQ4H,x
  adc HX1
  bcs @done
  tax
  lda SDT4,x
  cmp #100
  bcs @done
  sta SD
  ldx SS
  lda INV4,x
  SETV NSET
  lda SD
  eor #$80
  tay
  MULY NSET
  bne @done               ; >= 256
  lda P0
  cmp RES
  bcs @done
  sta RES
  tax
  beq @done
  lda SD
  lsr a
  lsr a
  cmp #3
  bcs :+
  lda #3
: clc
  adc SS
  sta SS
  bne @sl
@done:
  ldx RES
  lda SHADOWV,x
  rts
floor_lit2:
  lda #LITV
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
