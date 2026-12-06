; Distilled Raymarcher for the NES  -- NROM-256, ca65
; A neural net distilled from a sphere-tracing raymarcher, evaluated per pixel
; on the 6502. 64x60 "pixels" (4x4 blocks), 4 shades + 2x2 ordered dither.
; SELECT cycles palettes, LEFT/RIGHT sets light orbit direction.

PPUCTRL   = $2000
PPUMASK   = $2001
PPUSTATUS = $2002
PPUADDR   = $2006
PPUDATA   = $2007
JOY1      = $4016

.segment "HEADER"
  .byte "NES", $1A, 2, 1, $00, $00, 0,0,0,0,0,0,0,0

.segment "ZEROPAGE"
acc:      .res 1
rowy:     .res 1
ang:      .res 1
dir:      .res 1
pending:  .res 1
ntlo:     .res 1
nthi:     .res 1
pal:      .res 1
palpend:  .res 1
pad:      .res 1
padold:   .res 1

.segment "BSS"
tilebuf = $0300
rowbuf  = $0320

.include "net.s"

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

  ; clear nametable 0 + attributes (tile 0 = black, palette 0)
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
  sta $2005
  sta $2005
  lda #%10000000          ; NMI on, BG pattern table 0
  sta PPUCTRL
  lda #%00001010          ; BG on, incl. left 8px
  sta PPUMASK

frame:
  ldx ang
  jsr load_base
  lda #0
  sta rowy
rowloop:
  ldy rowy
  jsr row_setup
  lda rowy
  and #1
  bne @odd
  jsr row_even
  jmp @next
@odd:
  jsr row_odd
  ; hand the finished tile row to the NMI
@wait:
  lda pending
  bne @wait
  ldx #31
@cp:
  lda tilebuf,x
  sta rowbuf,x
  dex
  bpl @cp
  lda rowy
  lsr a                   ; tile row
  sta ntlo
  lda #0
  sta nthi
  .repeat 5
  asl ntlo
  rol nthi
  .endrepeat
  lda nthi
  ora #$20
  sta nthi
  lda #1
  sta pending
@next:
  inc rowy
  lda rowy
  cmp #60
  beq @fdone
  jmp rowloop
@fdone:
  lda ang
  clc
  adc dir
  and #63
  sta ang
  jmp frame

write_palette:            ; PPU must be idle (vblank or rendering off)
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
  lda pending
  bne @dopend
  jmp @nopend
@dopend:
  lda PPUSTATUS
  lda nthi
  sta PPUADDR
  lda ntlo
  sta PPUADDR
  .repeat 32, I
  lda rowbuf+I
  sta PPUDATA
  .endrepeat
  lda #0
  sta pending
@nopend:
  lda palpend
  beq @nopal
  jsr write_palette
  lda #0
  sta palpend
@nopal:
  lda #0
  sta PPUADDR
  sta PPUADDR
  sta $2005
  sta $2005
  ; controller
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
  and pad                 ; newly pressed: A B Sel St U D L R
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

.segment "VECTORS"
  .word nmi, reset, irq

.segment "CHARS"
  .incbin "tiles.chr"
