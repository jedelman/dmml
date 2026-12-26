// The many-seed harness. Two parts:
//
//   1. Canonical: every trail on the deployed world (world seed from world/70-seeded.dmml), walked by the
//      JavaScript planner on the JavaScript runtime. Its firing log must equal run.py's (out/<trail>/firings.jsonl),
//      firing for firing, sweep included. That holds the planner to run.py, as conformance holds the runtime to
//      dmml-hs.
//   2. Population: for each seed, the explorer's own generator (reference/explorer.mjs) seeds the world, every
//      trail is walked, and the explorer's spine for that seed is the reference. In every world:
//      - no trail gets stuck: the game can be played through on the canon path and the others;
//      - all 16 beats agree with the explorer (reach, burns, crews, the road, every beast's allegiance);
//      - every beast ends in exactly one place: a crew, a pole, or eaten.
//      Across the population every transition must fire somewhere (a seal's two ends, a Back twin and an Also twin
//      count as one rule). The harness runs until the behaviour it has seen stops growing (no new transition and
//      no new kind of life path for `--quiet` seeds in a row), or `--seeds` runs out.
//
// Usage (from examples/greenstone): node engine/harness.mjs [--seeds 400] [--quiet 100] [--from 1]
import { readFileSync, readdirSync, existsSync } from "node:fs";
import { join } from "node:path";
import { dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { Walk, Stop } from "./planner.mjs";

const HERE = dirname(dirname(fileURLToPath(import.meta.url)));
// Every locked machine, from its file, for the coverage count (a seal's two ends count as one).
const LOCKED = readdirSync(join(HERE, "machines")).sort().flatMap((d) => readdirSync(join(HERE, "machines", d)).filter((f) => f.endsWith(".dmml")).sort().map((f) => {
  const text = readFileSync(join(HERE, "machines", d, f), "utf8");
  return { node: text.split("\n")[0].split(/\s+/)[1], file: join("machines", d, f), transitions: [...text.matchAll(/^  transition (\w+)\(/gm)].map((m) => [m[1]]) };
}));
import { spine, GS } from "../reference/explorer.mjs";

const arg = (k, d) => { const i = process.argv.indexOf(k); return i > 0 ? Number(process.argv[i + 1]) : d; };
const load = (p) => JSON.parse(readFileSync(p, "utf8"));
const deployed = { world: load(join(HERE, "out", "deploy", "world.json")), machines: load(join(HERE, "out", "deploy", "machines.json")) };
const trails = readdirSync(join(HERE, "trails")).filter((f) => f.endsWith(".trail")).sort().map((f) => ({ name: f.slice(0, -6), text: readFileSync(join(HERE, "trails", f), "utf8") }));
const canonicalSeed = Number(deployed.world.facts.find(([s, p]) => s === "world/greenstone" && p === "seed")[2].str);

// The explorer's reference for a seed, in the shape of reference/explorer-spine.json.
function reference(seed) {
  GS.seed = seed;
  return { steps: spine(GS).map((s, beat) => ({ beat, note: s.note[0], reachable: [...s.seen].sort(), burnt: [...s.hold.burnt].sort(), crews: s.hold.crews,
    roadBurnt: s.hold.roadBurnt, members: Object.fromEntries(Object.entries(s.hold.members).sort().map(([k, m]) => [k, m.crew || m.leans])) })) };
}

// The deployed world with its seeded facts replaced by the generator's for this seed (what world/70-seeded.dmml
// would hold).
function seededWorld(seed) {
  const N = (v) => ({ node: v }), S = (v) => ({ str: v });
  const keep = deployed.world.facts.filter(([s, p]) => !s.startsWith("member/") && (p === "answers" || !/^food\/stew\d+$/.test(s)) && !(s === "world/greenstone" && (p === "seed" || p === "seededBy")));
  const seeded = deployed.world.facts.filter((f) => !keep.includes(f));
  const by = deployed.world.facts.find(([s, p]) => s === "world/greenstone" && p === "seededBy")[2];
  const add = [["world/greenstone", "seed", S(String(seed))], ["world/greenstone", "seededBy", by]];
  for (const [id, m] of Object.entries(GS.generate(seed))) {
    const s = `member/${id}`;
    add.push([s, "a", N("kind/beast")], [s, "memberOf", N(`crew/${m.crew}`)], [s, "motive", N(`motive/${m.motive}`)], [s, "also", N(`motive/${m.also}`)]);
    if (m.tough) add.push([s, "tough", N("status/yes")]);
    if (m.sibling) add.push([s, "siblingOf", N(`member/${m.sibling}`)]);
    if (m.rejected) add.push([s, "rejectedBy", N("captain/ninefold")]);
    add.push([s, "kin", N(`people/${m.people}`)], [s, "leans", N("pole/tally")], [s, "tell", S(m.tell)]);
  }
  for (let i = 1; i <= GS.larder(seed); i++) {
    const s = `food/stew${i}`;
    add.push([s, "a", N("kind/food")], [s, "name", S("a bowl of stew from the Library's larder")], [s, "at", N("place/library")], [s, "isFood", N("status/yes")]);
    if (i > 1) keep.push([s, "answers", N("motive/hunger")]); // whose hunger a bowl answers is the table's to say, not the seed's (world/67-table.dmml)
  }
  return { world: { facts: [...keep, ...add] }, machines: deployed.machines, seeded, add };
}

const show = (f) => JSON.stringify(f);
let failed = false;

// 1. Canonical.
console.log(`== Canonical: the planner against run.py, world seed ${canonicalSeed}`);
{
  const mine = seededWorld(canonicalSeed);
  const a = new Set(mine.seeded.map(show)), b = new Set(mine.add.map(show));
  const same = a.size === b.size && [...a].every((x) => b.has(x));
  console.log(`  the generator's facts for seed ${canonicalSeed} ${same ? "equal world/70-seeded.dmml's" : "DIFFER from world/70-seeded.dmml's"}`);
  failed ||= !same;
  const ref = load(join(HERE, "reference", "explorer-spine.json"));
  for (const t of trails) {
    const dir = join(HERE, "out", t.name);
    if (!existsSync(join(dir, "firings.jsonl"))) { console.log(`  ${t.name}: no run.py log to compare`); continue; }
    const theirs = readFileSync(join(dir, "firings.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l));
    const w = new Walk(t.name, deployed, ref);
    let stopped = null;
    try { w.walkTrail(t.text); w.sweep(); } catch (e) { if (!(e instanceof Stop)) throw e; stopped = e.message; }
    const norm = (f) => JSON.stringify([f.machine, f.transition, f.params, f.fired, !!f.sweep]);
    let first = -1;
    for (let i = 0; i < Math.max(theirs.length, w.firings.length); i++)
      if (!theirs[i] || !w.firings[i] || norm(theirs[i]) !== norm(w.firings[i])) { first = i; break; }
    const ok = !stopped && first < 0 && w.reached.every((r) => r.ok);
    failed ||= !ok;
    console.log(`  ${t.name}: ${w.firings.length} firings, run.py ${theirs.length}` + (ok ? " -- the same, firing for firing" :
      stopped ? ` -- stopped: ${stopped}` : first >= 0 ? ` -- first difference at #${first}: run.py ${norm(theirs[first] || {})}, planner ${norm(w.firings[first] || {})}` : " -- a reach beat differs"));
  }
}

// 2. Population.
const seeds = arg("--seeds", 400), quiet = arg("--quiet", 100), from = arg("--from", 1);
if (seeds === 0) process.exit(failed ? 1 : 0);
console.log(`\n== Population: up to ${seeds} seeds from ${from}, until ${quiet} in a row add nothing new`);
const fired = new Map(), kinds = new Map(), problems = [];
let lastNew = from, ran = 0;
const lifeKind = (line) => line.replace(/member\/\w+/g, "M").replace(/\b(crew|place|captain|feast)\/\w+/g, "$1/X").replace(/\([^)]*\)/g, "").replace(/ \d+ /g, " ");
const t0 = Date.now();
for (let seed = from; seed < from + seeds; seed++) {
  ran++;
  const ref = reference(seed), start = seededWorld(seed);
  let grew = false;
  for (const t of trails) {
    const w = new Walk(t.name, start, ref);
    try { w.walkTrail(t.text); } catch (e) {
      if (!(e instanceof Stop)) throw e;
      problems.push(`seed ${seed} ${t.name}: stuck: ${e.message}`);
      continue;
    }
    for (const r of w.reached.filter((r) => !r.ok)) problems.push(`seed ${seed} ${t.name}: beat ${r.k} differs in ${r.diffs.map((d) => d.key).join(", ")}`);
    const end = w.snap(), bad = [];
    for (const s of w.subjects(end, "motive").filter((s) => s.startsWith("member/"))) {
      const places = [Walk.get(end, s, "memberOf") ? "crew" : null, Walk.get(end, s, "eatenBy") ? "eaten" : null,
        !Walk.get(end, s, "memberOf") && Walk.get(end, s, "leans") ? "pole" : null].filter(Boolean);
      const leansTally = (Walk.get(end, s, "leans") || [])[0] === "pole/tally";
      if (places.length !== 1 || (places[0] === "crew" && !leansTally) || (places[0] === "pole" && leansTally)) bad.push(s);
    }
    if (bad.length) problems.push(`seed ${seed} ${t.name}: beasts in no single place: ${bad.join(", ")}`);
    for (const f of w.fired) if (!fired.has(f)) { fired.set(f, seed); grew = true; }
    for (const line of w.log.filter((l) => /member\//.test(l))) { const k = lifeKind(line); if (!kinds.has(k)) { kinds.set(k, seed); grew = true; } }
  }
  if (grew) lastNew = seed;
  if (seed - lastNew >= quiet) break;
}
const secs = ((Date.now() - t0) / 1000).toFixed(0);
console.log(`  ${ran} seeds in ${secs}s; behaviour last grew at seed ${lastNew}${ran < seeds ? `, then ${quiet} seeds added nothing (saturated)` : ""}`);
console.log(`  ${fired.size} transitions fired across the population; ${kinds.size} kinds of life-path line`);
const twins = (t) => (t.endsWith("Back") || t.endsWith("Also") ? [t.slice(0, -4)] : [t + "Back", t + "Also"]);
const never = [];
for (const m of LOCKED) {
  if (m.file.includes("/ways/")) { if (!m.transitions.some(([t]) => fired.has(`${m.node}|${t}`))) never.push(`${m.node} (cut or dig, from either end)`); continue; }
  for (const [t] of m.transitions) if (!fired.has(`${m.node}|${t}`) && !twins(t).some((u) => fired.has(`${m.node}|${u}`))) never.push(`${m.node} ${t}`);
}
for (const n of never) console.log(`  never fired in any world: ${n}`);
if (!never.length) console.log("  every transition fired in at least one world");
const late = [...fired].filter(([, s]) => s > from).sort((a, b) => b[1] - a[1]).slice(0, 5);
for (const [f, s] of late) console.log(`  first seen at seed ${s}: ${f.replace("|", " ")}`);
for (const p of problems.slice(0, 20)) console.log(`  PROBLEM ${p}`);
if (problems.length > 20) console.log(`  ... and ${problems.length - 20} more problems`);
failed ||= problems.length > 0 || never.length > 0;
process.exit(failed ? 1 : 0);
