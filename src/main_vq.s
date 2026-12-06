; DISTILLED RAYMARCHER (VQ edition) -- NES, NROM-256, ca65
; A sphere-tracing raymarcher (sphere, floor, soft shadows, orbiting light) was
; distilled offline into 256 learned "light-response" waveforms plus a per-pixel
; latent (code, phase). The 6502 decodes every pixel every frame.
; 64x60 pixels (4x4 blocks), 4 greys + 2x2 ordered dither.
; SELECT: palette   LEFT/RIGHT: orbit direction   A: pause

PPUCTRL   = $2000
PPUMASK   = $2001
PPUSTATUS = $2002
PPUSCROLL = $2005
PPUADDR   = $2006
PPUDATA   = $2007
JOY1      = $4016

ring    = $0300           ; 8 queued tile rows x 32 bytes
ringlo  = $0400
ringhi  = $0408
tilebuf = $0410

.segment "HEADER"
  .byte "NES", $1A, 2, 1, $00, $00, 0,0,0,0,0,0,0,0

.segment "ZEROPAGE"
ang:     .res 1
dir:     .res 1
rowy:    .res 1
xi:      .res 1
col:     .res 1
pph:     .res 2
pck:     .res 2
cp:      .res 2
head:    .res 1
tail:    .res 1
budget:  .res 1
pal:     .res 1
palpend: .res 1
pad:     .res 1
padold:  .res 1
paused:  .res 1
tmp:     .res 1

.segment "CODE"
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
  lda #<PH
  sta pph
  lda #>PH
  sta pph+1
  lda #<CK
  sta pck
  lda #>CK
  sta pck+1
  lda #0
  sta rowy
rowloop:
  lda rowy
  and #1
  bne @odd
  jsr row_even
  jmp @adv
@odd:
  jsr row_odd
  jsr submit
@adv:
  clc                     ; advance per-pixel data pointers by 64
  lda pph
  adc #64
  sta pph
  bcc :+
  inc pph+1
: clc
  lda pck
  adc #64
  sta pck
  bcc :+
  inc pck+1
: inc rowy
  lda rowy
  cmp #60
  bne rowloop
  lda paused
  bne frame
  lda ang
  clc
  adc dir
  and #63
  sta ang
  jmp frame

; one pixel: decode CB[code][(ang+phase)&63] -> dithered 2-bit shade into tilebuf
.macro PIX pos, first
  ldy xi
  lda (pck),y             ; code
  tax
  lda (pph),y             ; phase
  clc
  adc ang
  and #63
  ora KLO,x
  tay
  lda KHI,x
  sta cp+1
  lda (cp),y              ; intensity 0..255
  tax
  lda .ident(.sprintf("Q%d", pos)),x
  ldy col
.if !first
  ora tilebuf,y
.endif
  sta tilebuf,y
  inc xi
.endmacro

row_even:
  lda #0
  sta xi
  sta col
@lp:
  PIX 0, 1
  PIX 1, 0
  inc col
  lda col
  cmp #32
  bne @lp
  rts

row_odd:
  lda #0
  sta xi
  sta col
@lp:
  PIX 2, 0
  PIX 3, 0
  inc col
  lda col
  cmp #32
  bne @lp
  rts

submit:                   ; queue tilebuf for the NMI (ring of 8)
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
  lsr a                   ; tile row 0..29 -> $2000 + row*32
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
  ; controller: A B Sel St U D L R  (bit7..bit0)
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
  lda #63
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
  .byte $0F,$00,$10,$30   ; greyscale
  .byte $0F,$07,$27,$38   ; amber
  .byte $0F,$0A,$1A,$2A   ; phosphor green
  .byte $0F,$02,$12,$3C   ; cold blue

.include "vqdata.s"

.segment "VECTORS"
  .word nmi, reset, irq

.segment "CHARS"
  .incbin "tiles.chr"
