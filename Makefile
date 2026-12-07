# Requires cc65 (ca65/ld65), Python 3 with numpy + Pillow, and Node for `make verify` / `make renders`.
CA65 ?= ca65
LD65 ?= ld65
S = src
B = build

all: roms/raymarch_turbo.nes roms/raymarch_sdf.nes roms/raymarch_menger.nes roms/raymarch_julia.nes roms/raymarch_julia2.nes roms/raymarch_fast.nes roms/raymarch_brute.nes

$(S)/tiles.chr: $(S)/gen_chr.py
	cd $(S) && python3 gen_chr.py
$(S)/rmtables.s: $(S)/gen_rm.py $(S)/ref_fast.py $(S)/quant.py
	cd $(S) && python3 gen_rm.py
$(S)/turbotables.s: $(S)/gen_turbo.py $(S)/ref_turbo.py $(S)/quant.py
	cd $(S) && python3 gen_turbo.py

$(S)/sdftables.s: $(S)/gen_sdf.py $(S)/ref_sdf.py $(S)/ref_turbo.py $(S)/quant.py
	cd $(S) && python3 gen_sdf.py

roms/raymarch_turbo.nes: $(S)/turbotables.s
roms/raymarch_sdf.nes: $(S)/sdftables.s
$(S)/mengertables.s: $(S)/gen_menger.py $(S)/ref_menger.py $(S)/ref_turbo.py $(S)/quant.py
	cd $(S) && python3 gen_menger.py
roms/raymarch_menger.nes: $(S)/mengertables.s
$(S)/juliatables.s: $(S)/gen_julia.py $(S)/ref_julia.py $(S)/ref_turbo.py $(S)/quant.py
	cd $(S) && python3 gen_julia.py
roms/raymarch_julia.nes: $(S)/juliatables.s
$(S)/julia2tables.s: $(S)/gen_julia.py $(S)/ref_julia.py $(S)/ref_julia2.py $(S)/ref_turbo.py $(S)/quant.py
	cd $(S) && python3 gen_julia.py ref_julia2
roms/raymarch_julia2.nes: $(S)/julia2tables.s $(S)/rm_julia.s
roms/raymarch_fast.nes roms/raymarch_brute.nes: $(S)/rmtables.s
roms/raymarch_%.nes: $(S)/rm_%.s $(S)/tiles.chr $(S)/nrom.cfg
	mkdir -p $(B)
	cd $(S) && $(CA65) -g rm_$*.s -o ../$(B)/rm_$*.o
	cd $(S) && $(LD65) -C nrom.cfg ../$(B)/rm_$*.o -o ../$@ -Ln ../$(B)/rm_$*.lbl

tools/node_modules:
	cd tools && npm install

# Run each ROM headless and compare its nametable, tile for tile, with the Python integer model.
verify: all tools/node_modules
	node tools/bench.mjs roms/raymarch_turbo.nes $(B)/rm_turbo.lbl 32 $(B)/nt_turbo.json
	python3 tools/check.py ref_turbo $(B)/nt_turbo.json
	node tools/bench.mjs roms/raymarch_sdf.nes $(B)/rm_sdf.lbl 4 $(B)/nt_sdf.json
	python3 tools/check.py ref_sdf $(B)/nt_sdf.json
	node tools/bench.mjs roms/raymarch_menger.nes $(B)/rm_menger.lbl 3 $(B)/nt_menger.json
	python3 tools/check.py ref_menger $(B)/nt_menger.json
	node tools/bench.mjs roms/raymarch_julia.nes $(B)/rm_julia.lbl 1 $(B)/nt_julia.json
	python3 tools/check.py ref_julia $(B)/nt_julia.json
	node tools/bench.mjs roms/raymarch_julia2.nes $(B)/rm_julia2.lbl 1 $(B)/nt_julia2.json
	python3 tools/check.py ref_julia2 $(B)/nt_julia2.json
	node tools/bench.mjs roms/raymarch_fast.nes $(B)/rm_fast.lbl 8 $(B)/nt_fast.json
	python3 tools/check.py ref_fast $(B)/nt_fast.json
	node tools/bench.mjs roms/raymarch_brute.nes $(B)/rm_brute.lbl 2 $(B)/nt_brute.json
	python3 tools/check.py ref_brute $(B)/nt_brute.json

profile: all tools/node_modules
	node tools/prof.mjs roms/raymarch_turbo.nes $(B)/rm_turbo.lbl 8

renders: all tools/node_modules
	python3 tools/renders.py

# The two learned ROMs.  Retraining is slow and its result depends on the numpy build, so the
# ROMs in roms/ are the original builds; this writes fresh ones to build/.
learned: $(S)/tiles.chr
	mkdir -p $(B)
	cd $(S) && python3 teacher.py && python3 vq.py 256 && python3 gen_vq.py vq256.npz
	cd $(S) && $(CA65) main_vq.s -o ../$(B)/main_vq.o && $(LD65) -C nrom.cfg ../$(B)/main_vq.o -o ../$(B)/raymarch_vq.nes
	cd $(S) && python3 distill2.py 32 40000 && python3 gen.py studentB32.npz --sim
	cd $(S) && $(CA65) main.s -o ../$(B)/main.o && $(LD65) -C nrom.cfg ../$(B)/main.o -o ../$(B)/raymarch_mlp.nes

clean:
	rm -rf $(B) $(S)/tiles.chr $(S)/rmtables.s $(S)/turbotables.s $(S)/sdftables.s $(S)/mengertables.s $(S)/juliatables.s $(S)/julia2tables.s $(S)/vqdata.s $(S)/net.s $(S)/*.npy $(S)/*.npz $(S)/__pycache__

.PHONY: all verify profile renders learned clean
