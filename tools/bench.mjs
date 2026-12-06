// node bench.mjs rom.nes labels.lbl [sceneFrames=32] [ntdump.json]
// Runs the ROM headless, timing each rendered scene frame (FR increments) in
// NES video frames, and optionally dumps the nametable after each one so the
// Python integer reference can check the picture bit for bit.
import jsnes from "jsnes"; const { NES } = jsnes; import fs from "fs";
const [rom, lblf, nArg, dump] = process.argv.slice(2);
const N = +(nArg || 32);
const lbl = Object.fromEntries(fs.readFileSync(lblf, "utf8").trim().split("\n").map(l => l.trim().split(/\s+/)).filter(p => p.length >= 3).map(p => [p[2].replace(/^\./, ""), parseInt(p[1], 16)]));
const FR = lbl.FR, HEAD = lbl.head, TAIL = lbl.tail;
const nes = new NES({ onFrame() {}, onAudioSample() {} });
nes.loadROM(fs.readFileSync(rom).toString("binary"));
const m = nes.cpu.mem, times = [], nts = [];
for (let i = 0; i < 3; i++) nes.frame();      // let reset clear RAM
let f = 0, last = 0, cur = m[FR];
while (times.length < N && f < 200000) {
  nes.frame(); f++;
  if (m[FR] !== cur) {
    times.push(f - last); last = f;
    if (dump) {                       // let the upload ring drain, then grab the nametable
      let g = 0; while (m[HEAD] !== m[TAIL] && g++ < 8) { nes.frame(); f++; }
      nes.frame(); f++;
      const base = (lbl.shown !== undefined && m[lbl.shown]) ? 0x2400 : 0x2000;   // double-buffered ROMs
      nts.push({ fr: cur, nt: Array.from(nes.ppu.vramMem.slice(base, base + 0x3C0)) });
    }
    cur = m[FR];
  }
}
const avg = times.reduce((a, b) => a + b, 0) / times.length;
console.log(`frames/scene-frame: avg ${avg.toFixed(1)} (${(avg / 60.0988).toFixed(3)} s, ${(60.0988 / avg).toFixed(2)} fps)  min ${Math.min(...times)} max ${Math.max(...times)}`);
if (dump) fs.writeFileSync(dump, JSON.stringify(nts));
