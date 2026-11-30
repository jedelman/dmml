// Holds the JavaScript runtime to dmml-hs. For each trail, start from the
// deployed world (out/deploy/, written by export-world), replay every firing
// run.py asked dmml-hs for, in order, and require:
//   1. the same outcome every time: fired, or refused because its guards
//      didn't hold; and
//   2. the same world at the end: every live fact equal to dmml-hs's own
//      end state (out/<trail>/end-world.json, also from export-world).
// It also runs the semantics cases (out/semantics/<case>/, from
// engine/semantics.py): tiny worlds built to exercise one core rule each,
// with their own deployed start. There the reason for every refusal must
// match too.
// The one difference allowed: dmml-hs also writes each spawned machine into
// the world as facts (hasState, hasTransition and their sub-nodes, so it can
// fire them from facts). This runtime keeps spawned machines as machines.
import { readFileSync, readdirSync, existsSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { World } from "./dmml.mjs";

const here = dirname(dirname(fileURLToPath(import.meta.url)));
const out = join(here, "out");
const load = (p) => JSON.parse(readFileSync(p, "utf8"));
const deployed = { world: load(join(out, "deploy", "world.json")), machines: load(join(out, "deploy", "machines.json")) };
const trails = [
  ...readdirSync(out).filter((d) => existsSync(join(out, d, "firings.jsonl"))).sort().map((d) => ({ name: d, dir: join(out, d) })),
  ...(existsSync(join(out, "semantics")) ? readdirSync(join(out, "semantics")).sort().map((d) => ({ name: "semantics/" + d, dir: join(out, "semantics", d) })) : []),
];
const show = (f) => `${f[0]} . ${f[1]} = ${JSON.stringify(f[2])}`;

let failed = false;
for (const { name: trail, dir } of trails) {
  const start = existsSync(join(dir, "start")) ? { world: load(join(dir, "start", "world.json")), machines: load(join(dir, "start", "machines.json")) } : deployed;
  const w = new World(start.world, start.machines);
  const firings = readFileSync(join(dir, "firings.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l));
  let fired = 0, refused = 0, mismatched = 0;
  for (const [i, f] of firings.entries()) {
    const r = w.fire(f.machine, f.transition, f.params);
    if (r.fired !== f.fired || (!r.fired && r.reason !== (f.reason || "blocked"))) {
      mismatched++;
      if (mismatched <= 5)
        console.log(`  ${trail} #${i}: ${f.machine} ${f.transition} -- dmml-hs ${f.fired ? "fired" : `refused (${f.reason || "blocked"})`}, this runtime ${r.fired ? "fired" : `refused (${r.reason}${r.detail ? ": " + r.detail : ""})`}`);
    }
    r.fired ? fired++ : refused++;
  }
  const spawnedFact = ([s, p]) => [...w.spawned].some((n) => s.startsWith(n + "/") || (s === n && (p === "hasState" || p === "hasTransition")));
  const theirs = load(join(dir, "end-world.json")).facts.filter((f) => !spawnedFact(f)).map(show).sort();
  const mine = w.dump().map(show).sort();
  // As multisets: a value held twice is a difference, not a match.
  const count = (xs) => xs.reduce((m, x) => m.set(x, (m.get(x) || 0) + 1), new Map());
  const [cm, ct] = [count(mine), count(theirs)];
  const onlyTheirs = [...ct].flatMap(([x, n]) => Array(Math.max(0, n - (cm.get(x) || 0))).fill(x));
  const onlyMine = [...cm].flatMap(([x, n]) => Array(Math.max(0, n - (ct.get(x) || 0))).fill(x));
  const ok = mismatched === 0 && onlyTheirs.length === 0 && onlyMine.length === 0;
  failed ||= !ok;
  console.log(`  ${trail}: ${firings.length} firings (${fired} fired, ${refused} refused), ${mismatched} outcome mismatches; end world ${mine.length} facts, ${onlyTheirs.length + onlyMine.length} differences${ok ? " -- same as dmml-hs" : ""}`);
  for (const x of onlyTheirs.slice(0, 5)) console.log(`    only dmml-hs: ${x}`);
  for (const x of onlyMine.slice(0, 5)) console.log(`    only this runtime: ${x}`);
}
process.exit(failed ? 1 : 0);
