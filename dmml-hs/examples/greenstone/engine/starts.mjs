// The start logs: the spine trail's firings, cut at every beat, so the game can open at any point of the story.
//
// The planner walks trails/spine.trail (engine/harness.mjs holds it to run.py, firing for firing). At each "reach N"
// everything that has fired so far is beat N's log. Beat 16 is the leg "Mercy rung": Tally is beaten, the page is home
// with the rope, and the bell hasn't been rung yet. spine-start.json is the game's default start, just after the hedge
// folk plait the rope.
//
// Before anything is written, each log is held to two things: it is the start of what dmml-hs fired
// (out/spine/firings.jsonl, from run.py), and a new game that replays it is refused nothing.
//
// Usage: node engine/starts.mjs [--to <the game's data folder>]
//   writes out/starts/; with --to, also <folder>/spine-start.json, <folder>/starts/beat0.json to beat16.json, and the
//   deployed world.json and machines.json, so the game's world and its starts always come from the same run.
import { readFileSync, writeFileSync, mkdirSync, copyFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { World } from "./dmml.mjs";
import { Walk } from "./planner.mjs";

const HERE = dirname(dirname(fileURLToPath(import.meta.url))), OUT = join(HERE, "out");
const load = (p) => JSON.parse(readFileSync(p, "utf8"));
const deployed = { world: load(join(OUT, "deploy", "world.json")), machines: load(join(OUT, "deploy", "machines.json")) };
const reference = load(join(HERE, "reference", "explorer-spine.json"));
const LAST = 16, BELL = "leg Mercy rung", ROPE = "fire hedgefolk plait who=page";

const w = new Walk("starts", deployed, reference);
const cuts = [];
const cut = (name, note) => cuts.push({ name, note, firings: w.firings.filter((f) => f.fired).map(({ machine, transition, params }) => ({ machine, transition, params })) });
for (const raw of readFileSync(join(HERE, "trails", "spine.trail"), "utf8").split("\n")) {
  const line = raw.trim();
  if (!line || line.startsWith("#")) continue;
  if (line === BELL) { cut(`beat${LAST}`, "Tally is beaten, and Mercy waits to be rung"); break; }
  w.act(line);
  if (line === ROPE) cut("spine-start", "The hedge folk have just plaited the rope");
  const beat = line.match(/^reach (\d+)$/);
  if (beat) cut(`beat${beat[1]}`, reference.steps[Number(beat[1])].note);
}

const fail = (m) => { console.log(`  FAILED: ${m}`); process.exit(1); };
const want = ["spine-start", ...Array.from({ length: LAST + 1 }, (_, i) => `beat${i}`)];
for (const n of want) if (cuts.filter((c) => c.name === n).length !== 1) fail(`the spine trail doesn't mark ${n} exactly once`);
const theirs = readFileSync(join(OUT, "spine", "firings.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l)).filter((f) => f.fired);
const seed = deployed.world.facts.find(([s, p]) => s === "world/greenstone" && p === "seed")[2].str;
const to = process.argv.includes("--to") ? process.argv[process.argv.indexOf("--to") + 1] : null;
const text = {};
for (const c of cuts) {
  c.firings.forEach((f, i) => {
    const t = theirs[i];
    if (!t || JSON.stringify([f.machine, f.transition, f.params]) !== JSON.stringify([t.machine, t.transition, t.params])) fail(`${c.name} #${i} isn't what dmml-hs fired`);
  });
  const g = new World(deployed.world, deployed.machines);
  for (const f of c.firings) { const r = g.fire(f.machine, f.transition, f.params); if (!r.fired) fail(`${c.name}: a new game is refused ${f.machine} ${f.transition} (${r.reason})`); }
  const held = g.dump().filter(([s, p, v]) => p === "heldBy" && v.node === "player/page" && !s.startsWith("satchel/")).map(([s]) => s.split("/").pop());
  console.log(`  ${c.name.padEnd(11)} ${String(c.firings.length).padStart(3)} firings: ${c.note}. At ${g.one("player/page", "at")}, Mercy ${g.one("mercy/bell", "state")}, the Burning ${g.one("fire/burning", "state")}; holding ${held.join(", ") || "nothing"}`);
  text[c.name] = JSON.stringify({ source: `jedelman/dmml dmml-hs/examples/greenstone, engine/starts.mjs: the firings of trails/spine.trail that fired up to ${c.name === "spine-start" ? "and including the hedge folk plaiting the rope" : c.name.replace("beat", "beat ")}, as dmml-hs fired them (world seed ${seed})`, note: c.note, firings: c.firings }) + "\n";
}
const write = (dir, name) => { mkdirSync(dir, { recursive: true }); writeFileSync(join(dir, `${name}.json`), text[name]); };
for (const n of want) write(join(OUT, "starts"), n);
if (to) {
  for (const n of want) write(n === "spine-start" ? to : join(to, "starts"), n);
  for (const f of ["world.json", "machines.json"]) copyFileSync(join(OUT, "deploy", f), join(to, f));
}
console.log(`  ${want.length} start logs written to out/starts${to ? ` and to ${to}, with the deployed world and machines` : ""}`);
