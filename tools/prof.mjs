// node prof.mjs rom.nes labels.lbl [sceneFrames=4]
// Cycle profile by label over whole scene frames, plus call counts.
import jsnes from "jsnes"; const { NES } = jsnes; import fs from "fs";
const [rom, lblf, nArg] = process.argv.slice(2); const N = +(nArg || 4);
const all = fs.readFileSync(lblf, "utf8").trim().split("\n").map(l => l.trim().split(/\s+/)).filter(p => p.length >= 3)
  .map(p => [parseInt(p[1], 16), p[2].replace(/^\./, "")]);
const FR = all.find(p => p[1] === "FR")[0];
const code = all.filter(p => p[0] >= 0x8000).sort((a, b) => a[0] - b[0]);
const mk = pred => { const names = new Array(65536).fill("?"); let cur = "?", j = 0; const l = code.filter(pred);
  for (let a = 0x8000; a < 0x10000; a++) { while (j < l.length && l[j][0] <= a) { cur = l[j][1]; j++; } names[a] = cur; } return names; };
const coarse = mk(p => !p[1].startsWith("@")), fine = mk(() => true);
const entry = new Map(code.filter(p => !p[1].startsWith("@")).map(p => [p[0], p[1]]));
const nes = new NES({ onFrame() {}, onAudioSample() {} });
nes.loadROM(fs.readFileSync(rom).toString("binary"));
const cpu = nes.cpu, hc = {}, hf = {}, calls = {}; let total = 0, on = false;
const emu = cpu.emulate.bind(cpu);
cpu.emulate = function () {
  const pc = (cpu.REG_PC + 1) & 0xFFFF; const c = emu();
  if (on) { total += c; hc[coarse[pc]] = (hc[coarse[pc]] || 0) + c; hf[fine[pc]] = (hf[fine[pc]] || 0) + c;
    const e = entry.get(pc); if (e) calls[e] = (calls[e] || 0) + 1; }
  return c; };
const m = cpu.mem; for (let i = 0; i < 3; i++) nes.frame();
let cur = m[FR], seen = 0, f = 0;
while (seen <= N && f++ < 100000) { nes.frame(); if (m[FR] !== cur) { cur = m[FR]; seen++; on = true; } }
const show = (h, n) => Object.entries(h).sort((a, b) => b[1] - a[1]).slice(0, n).map(([k, v]) => `  ${k.padEnd(14)} ${(100 * v / total).toFixed(1).padStart(5)}%  ${Math.round(v / N).toString().padStart(8)} cyc/frame` + (calls[k] ? `  ${(calls[k] / N).toFixed(0)} calls, ${(v / calls[k]).toFixed(0)} cyc each (self)` : "")).join("\n");
console.log(`cycles per scene frame: ${Math.round(total / N)}  (${(total / N / 1789773).toFixed(3)} s)`);
console.log("by routine:\n" + show(hc, 24)); if (process.env.FINE) console.log("by label:\n" + show(hf, 40));
