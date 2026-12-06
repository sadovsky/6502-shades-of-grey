// node grab.mjs rom.nes out.rgb scene <labels.lbl> <N>   -> the screen after each of N finished scene frames
// node grab.mjs rom.nes out.rgb time  <everyN> <count>  -> every Nth video frame (real-time capture)
// Output: raw 256x240 RGB frames, back to back (tools/renders.py turns them into PNG / GIF).
import jsnes from "jsnes"; const { NES } = jsnes; import fs from "fs";
const [rom, out, mode, a, b] = process.argv.slice(2);
let fb = null;
const nes = new NES({ onFrame: buf => { fb = buf; }, onAudioSample() {} });
nes.loadROM(fs.readFileSync(rom).toString("binary"));
nes.ppu.clipToTvSize = false;            // keep the 8-pixel overscan border
// jsnes blanks the left 8 pixels whenever *sprite* clipping is on, even with sprites off
Object.defineProperty(nes.ppu, "f_spClipping", { get: () => 1, set() {} });
const fd = fs.openSync(out, "w"), px = Buffer.alloc(256 * 240 * 3);
function snap() {
  for (let i = 0; i < 256 * 240; i++) { const c = fb[i]; px[i * 3] = c & 255; px[i * 3 + 1] = (c >> 8) & 255; px[i * 3 + 2] = (c >> 16) & 255; }
  fs.writeSync(fd, px);
}
if (mode === "time") {
  const every = +a, count = +b;
  for (let f = 1; f <= every * count; f++) { nes.frame(); if (f % every === 0) snap(); }
} else {
  const lbl = Object.fromEntries(fs.readFileSync(a, "utf8").trim().split("\n").map(l => l.trim().split(/\s+/)).filter(p => p.length >= 3).map(p => [p[2].replace(/^\./, ""), parseInt(p[1], 16)]));
  const m = nes.cpu.mem; for (let i = 0; i < 3; i++) nes.frame();
  let cur = m[lbl.FR], n = 0, f = 0;
  while (n < +b && f++ < 400000) {
    nes.frame();
    if (m[lbl.FR] !== cur) {
      let g = 0; while (m[lbl.head] !== m[lbl.tail] && g++ < 8) nes.frame();
      nes.frame(); nes.frame(); snap(); n++; cur = m[lbl.FR];
    }
  }
}
fs.closeSync(fd);
