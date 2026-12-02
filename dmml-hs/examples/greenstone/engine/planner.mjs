// The Greenstone planner in JavaScript: run.py's Walk, ported line for line onto
// engine/dmml.mjs. It reads the world as DMML materializes it, decides what to try
// (routes, Tally's turn, the crises, the moves), and the runtime decides every
// firing. Its firing log must equal run.py's for the same world and trail
// (engine/harness.mjs checks this), so the planner the game will need and the one
// the trails are walked with are the same planner.
import { readFileSync, readdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { World } from "./dmml.mjs";

export const HERE = dirname(dirname(fileURLToPath(import.meta.url)));
const SEAL_VERB = { "tool/billhook": "cut", "tool/mattock": "dig" };
const SHORT = { page: "player/page", rue: "npc/rue", tamsin: "npc/tamsin", wend: "npc/wend", wick: "npc/wick",
  gnaw: "captain/gnaw", squirrel: "squirrel/red1", sky: "sky/greenstone", satchel: "satchel/page",
  bell: "mercy/bell", burning: "fire/burning", hedgefolk: "folk/hedge", carrfolk: "folk/carr" };
const HOLDERS = ["player/page", "npc/rue", "npc/tamsin", "npc/wend", "npc/wick"];
const CREWS = ["crew/edge", "crew/hill", "crew/mill", "crew/culvert", "crew/bridge", "crew/halls", "crew/holme", "crew/pollard", "crew/loft"];

const node = (x) => SHORT[x] ?? x;
const short = (h) => h.split("/")[1];
const know = (holder, thing) => `know/${short(holder)}/${thing}`;
const eq = (a, b) => Array.isArray(a) && a.length === b.length && a.every((x, i) => x === b[i]);

// Machine files in run.py's order (sorted paths), with each revelation's needs read
// from its text the way run.py's transitions() reads them.
const MACHINE_FILES = readdirSync(join(HERE, "machines")).sort().flatMap((d) =>
  readdirSync(join(HERE, "machines", d)).filter((f) => f.endsWith(".dmml")).sort().map((f) => join("machines", d, f)));
const machineNode = (rel) => readFileSync(join(HERE, rel), "utf8").split("\n")[0].split(/\s+/)[1];
function transitions(rel) {
  const out = []; let cur = null;
  for (const line of readFileSync(join(HERE, rel), "utf8").split("\n")) {
    let m = line.match(/^  transition (\w+)\(([^)]*)\)/);
    if (m) { cur = [m[1], m[2].split(",").map((p) => p.trim()).filter(Boolean), {}]; out.push(cur); continue; }
    m = line.match(/^    guard \$(\w+) `of` (\S+)/);
    if (m && cur) cur[2][m[1]] = m[2];
  }
  return out;
}
const FACT_MACHINES = MACHINE_FILES.filter((f) => f.includes("/facts/")).sort().map((f) => ({ node: machineNode(f), transitions: transitions(f) }));
export const LOCKED = MACHINE_FILES.map((f) => ({ node: machineNode(f), file: f, transitions: transitions(f) }));
const INITIAL_KNOWS = [...readFileSync(join(HERE, "world", "50-beasts.dmml"), "utf8").matchAll(/^  know\/\w+\/(\S+) `holder` (\S+)/gm)].map((m) => `${m[2]}|${m[1]}`);

class Stop extends Error {}

export class Walk {
  constructor(name, start, reference, { quiet = true } = {}) {
    this.name = name;
    this.w = new World(start.world, start.machines);
    this.reference = reference;
    this.explorerPlaces = new Set(reference ? reference.steps.flatMap((s) => s.reachable) : []);
    this.quiet = quiet;
    this.log = []; this.fired = new Set(); this.firings = []; this.reached = [];
    this.knows = new Set(INITIAL_KNOWS);
  }

  stop(msg) { throw new Stop(msg); }
  say(line) { this.log.push(line); if (!this.quiet) console.log(line); }

  // {"s\0p": [values]} in subject, predicate order; a pair with live alternatives reads "?".
  snap() {
    const out = new Map();
    for (const k of [...this.w.facts.keys()].sort()) {
      const alts = this.w.facts.get(k);
      out.set(k, alts.length === 1 ? [String(alts[0].node ?? alts[0].str ?? alts[0].num ?? alts[0].bool)] : ["?"]);
    }
    return out;
  }
  static get(facts, s, p) { return facts.get(`${s}\u0000${p}`); }
  *items(facts) { for (const [k, v] of facts) { const i = k.indexOf("\u0000"); yield [k.slice(0, i), k.slice(i + 1), v]; } }
  subjects(facts, pred, value) {
    const out = [];
    for (const [s, p, v] of this.items(facts)) if (p === pred && (value === undefined || eq(v, [value]))) out.push(s);
    return out;
  }

  at(who, facts) {
    facts = facts || this.snap();
    const v = Walk.get(facts, who, "at") || [];
    return v.length === 1 ? v[0] : null;
  }

  usable(facts, who, way) {
    const one = (p) => (Walk.get(facts, way, p) || [null])[0];
    const held = (t) => eq(Walk.get(facts, t, "heldBy"), [who]);
    if (one("passable") !== "status/yes")
      if (!(one("state") === "sealed" && one("opensWith") && held(one("opensWith")))) return false;
    if (one("free") === "status/yes") return true;
    if (one("needsKnowing")) return this.knows.has(`${who}|${one("needsKnowing")}`);
    if (one("needs") && !held(one("needs"))) return false;
    if (one("needsAlso") && !held(one("needsAlso"))) return false;
    return Boolean(one("needs"));
  }

  ways(facts) { return this.subjects(facts, "a", "kind/way"); }

  route(who, goal, facts) {
    const start = this.at(who, facts);
    const prev = new Map([[start, null]]); let frontier = [start];
    const ways = this.ways(facts);
    while (frontier.length) {
      const nxt = [];
      for (const here of frontier)
        for (const w of ways) {
          const a = Walk.get(facts, w, "from")[0], b = Walk.get(facts, w, "to")[0];
          for (const [x, y] of [[a, b], [b, a]])
            if (x === here && !prev.has(y) && this.usable(facts, who, w)) { prev.set(y, [here, w]); nxt.push(y); }
        }
      frontier = nxt;
    }
    if (!prev.has(goal)) return [null, new Set(prev.keys())];
    const hops = []; let cur = goal;
    while (prev.get(cur)) { const [here, w] = prev.get(cur); hops.push([here, cur, w]); cur = here; }
    return [hops.reverse(), new Set(prev.keys())];
  }

  fire(mnode, transition, params) {
    const r = this.w.fire(mnode, transition, params);
    this.firings.push({ machine: mnode, transition, params, fired: r.fired });
    if (!r.fired) {
      if (r.reason !== "blocked") this.stop(`${mnode} ${transition} refused for another reason: ${r.reason} ${r.detail || ""}`);
      return false;
    }
    this.fired.add(`${mnode.startsWith("acorn/") ? "template/oak" : mnode}|${transition}`);
    return true;
  }

  walkHop(who, here, there, way, facts) {
    const one = (p) => (Walk.get(facts, way, p) || [null])[0];
    const forward = eq(Walk.get(facts, way, "from"), [here]);
    if (one("state") === "sealed") {
      const verb = SEAL_VERB[one("opensWith")] + (forward ? "" : "Back");
      if (!this.fire(way, verb, { who, here })) this.stop(`${who} could not open ${way}`);
      this.say(`    ${short(who)} ${SEAL_VERB[one("opensWith")]}s open ${way}`);
    }
    const base = "walk" + (forward ? "" : "Back");
    const ps = { who, here, there, way };
    let name;
    if (one("free") === "status/yes") name = base;
    else if (one("needsKnowing")) { name = base + "Knowing"; Object.assign(ps, { path: one("needsKnowing"), known: know(who, one("needsKnowing")) }); }
    else if (one("needsAlso")) { name = base + "WithBoth"; Object.assign(ps, { tool: one("needs"), other: one("needsAlso") }); }
    else { name = base + "With"; ps.tool = one("needs"); }
    if (!this.fire("custom/walking", name, ps)) this.stop(`${who} could not walk ${way} from ${here} (${name})`);
  }

  ambient() {
    for (const t of ["toAsh", "toEmbers", "toRedSky"])
      if (this.fire("fire/burning", t, {})) this.say(`    the Burning turns: ${t.slice(2)}`);
    this.feasts();
    this.crises();
    this.tally();
  }

  feasts() {
    for (const feast of this.subjects(this.snap(), "due", "status/yes").sort()) {
      const facts = this.snap();
      for (const captain of this.subjects(facts, "hungers", "status/yes").sort()) {
        if (eq(Walk.get(facts, captain, "beaten"), ["status/yes"])) continue;
        const crew = this.subjects(facts, "bossedBy", captain)[0];
        const prey = this.subjects(facts, "memberOf", crew).filter((s) => eq(Walk.get(facts, s, "leans"), ["pole/tally"])).sort();
        if (prey.length) {
          if (!this.fire("custom/allegiance", "devour", { captain, member: prey[0], crew, feast })) this.stop(`${captain} should have eaten ${prey[0]}`);
          this.say(`    ${captain} eats ${prey[0]} of his own crew (${feast})`);
        }
      }
    }
  }

  crises() {
    for (;;) {
      let facts = this.snap(), fired = false;
      for (const m of this.subjects(facts, "memberOf").sort()) {
        const crew = (Walk.get(facts, m, "memberOf") || [null])[0];
        if (!crew || !eq(Walk.get(facts, m, "leans"), ["pole/tally"])) continue;
        const motive = Walk.get(facts, m, "motive")[0];
        const prop = (pr) => eq(Walk.get(facts, motive, pr), ["status/yes"]);
        const boss = Walk.get(facts, crew, "bossedBy")[0];
        const who = (Walk.get(facts, boss, "beatenBy") || [null])[0];
        const people = Walk.get(facts, m, "kin")[0];
        const homes = this.subjects(facts, "homeOf", people).filter((s) => eq(Walk.get(facts, s, "burntBy"), [crew])).sort();
        const gone = this.subjects(facts, "leftCrew", crew).sort();
        const sib = (Walk.get(facts, m, "siblingOf") || [null])[0];
        const eater = sib ? (Walk.get(facts, sib, "eatenBy") || [null])[0] : null;
        const kinpred = motive === "motive/kin" ? "motive" : eq(Walk.get(facts, m, "also"), ["motive/kin"]) ? "also" : null;
        const home = this.subjects(facts, "homeOf", people).sort();
        let t, ps, what;
        if (eater && kinpred) {
          t = kinpred === "motive" ? "grieve" : "grieveAlso";
          ps = { sibling: sib, eater, people, place: home[0] };
          what = `goes home to ${home[0]} with second thoughts: ${eater} ate its sibling ${sib}`;
        } else if (prop("followsStrength") && who) { t = "followStrength"; ps = { boss, who }; what = `follows ${who}: ${boss} has fallen`; }
        else if (prop("drifts") && who) {
          const to = this.subjects(facts, "bossedBy", "captain/chatterjack")[0];
          t = "drift"; ps = { boss, who, to }; what = `drifts to ${to}, where the getting is good`;
        } else if (prop("goesHome") && homes.length) { t = "goHome"; ps = { people, place: homes[0] }; what = `goes home to ${homes[0]}: its own crew burnt it`; }
        else if (prop("followsCrowd") && gone.length) { t = "followCrowd"; ps = { other: gone[0] }; what = `leaves too, for the Library: ${gone[0]} has gone`; }
        else continue;
        const base = t.startsWith("grieve") ? { member: m, crew } : { member: m, crew, motive };
        if (!this.fire("custom/allegiance", t, { ...base, ...ps })) this.stop(`${m} should have fired ${t}`);
        this.say(`    ${m} (${motive}) leaves ${crew} and ${what}`);
        fired = true;
        facts = this.snap();
      }
      if (!fired) return;
    }
  }

  willing(facts, crew) {
    for (const [s, p, v] of this.items(facts)) if (p === "memberOf" && eq(v, [crew]) && eq(Walk.get(facts, s, "leans"), ["pole/tally"])) return true;
    return false;
  }

  road(facts, way) {
    const one = (p) => (Walk.get(facts, way, p) || [null])[0];
    return one("free") === "status/yes" && one("passable") === "status/yes" && !Walk.get(facts, way, "opensWith");
  }

  roadsFrom(facts, place) {
    const out = [];
    for (const w of this.ways(facts))
      if (this.road(facts, w)) {
        const a = Walk.get(facts, w, "from")[0], b = Walk.get(facts, w, "to")[0];
        if (a === place) out.push([b, w, true]);
        if (b === place) out.push([a, w, false]);
      }
    return out.sort((x, y) => (x[0] < y[0] ? -1 : x[0] > y[0] ? 1 : x[1] < y[1] ? -1 : x[1] > y[1] ? 1 : (x[2] === y[2] ? 0 : x[2] ? 1 : -1)));
  }

  crewReach(facts, start) {
    const dist = new Map([[start, 0]]), prev = new Map([[start, null]]); let frontier = [start];
    while (frontier.length) {
      const nxt = [];
      for (const here of frontier)
        for (const [there, w, fwd] of this.roadsFrom(facts, here))
          if (!dist.has(there) && !eq(Walk.get(facts, there, "keptFrom"), ["kind/crew"])) { dist.set(there, dist.get(here) + 1); prev.set(there, [here, w, fwd]); nxt.push(there); }
      frontier = nxt;
    }
    return [dist, prev];
  }

  burn(transition, crew, params, what) {
    if (!this.fire("custom/burning", transition, { crew, ...params })) this.stop(`${crew} could not ${transition}`);
    this.say(`    ${crew} ${transition}: ${what}`);
  }

  tally() {
    const less = (a, b) => { for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return a[i] < b[i]; return false; };
    for (let n = 0; n < 60; n++) {
      let facts = this.snap();
      const yes = (pred) => this.subjects(facts, pred, "status/yes").sort();
      const dares = new Set(yes("dared"));
      const jobs = [];
      if (dares.has("reason/arrears")) for (const p of yes("arrears")) jobs.push(["arrears", [p], p]);
      if (dares.has("reason/denial")) for (const w of yes("denied")) jobs.push(["denial", [Walk.get(facts, w, "from")[0], Walk.get(facts, w, "to")[0]].sort(), w]);
      if (dares.has("reason/siege") && yes("besieged").includes("place/library"))
        for (const [q, w] of this.roadsFrom(facts, "place/library")) if (Walk.get(facts, q, "fuel")) jobs.push(["siege", [q], [q, w]]);
      let best = null;
      CREWS.forEach((crew, ci) => {
        if (!this.willing(facts, crew)) return;
        const [dist, prev] = this.crewReach(facts, this.at(crew, facts));
        jobs.forEach(([kind, ends, what], ji) => ends.forEach((t, ti) => {
          if (dist.has(t) && (best === null || less([dist.get(t), ji, ci, ti], best.k))) best = { k: [dist.get(t), ji, ci, ti], kind, t, what, crew, prev };
        }));
      });
      if (best === null) return;
      const { kind, t, what, crew, prev } = best;
      const hops = []; let cur = t;
      while (prev.get(cur)) { const [here, w, fwd] = prev.get(cur); hops.push([here, cur, w, fwd]); cur = here; }
      for (const [here, there, w, fwd] of hops.reverse())
        if (!this.fire("custom/burning", fwd ? "prowl" : "prowlBack", { crew, here, there, way: w })) this.stop(`${crew} could not prowl ${w}`);
      if (hops.length) this.say(`    ${crew} goes to ${t} (${hops.length} roads)`);
      facts = this.snap();
      if (kind === "arrears") {
        const fuel = Walk.get(facts, t, "fuel");
        if (fuel) this.burn("answer", crew, { place: t, fuel: fuel[0] }, `burns ${t} (${fuel[0]}): it stopped paying`);
        else
          for (const [n2, w, fwd] of this.roadsFrom(facts, t)) {
            const f2 = Walk.get(facts, n2, "fuel");
            if (f2) this.burn(fwd ? "answerRound" : "answerRoundBack", crew, { place: t, near: n2, way: w, fuel: f2[0] }, `burns ${n2} (${f2[0]}): ${t} stopped paying`);
          }
        this.burn("settle", crew, { place: t }, `${t} is settled`);
      } else if (kind === "denial") {
        this.burn(eq(Walk.get(facts, what, "from"), [t]) ? "deny" : "denyBack", crew, { here: t, way: what }, `burns ${what}: Tally learned of the water`);
      } else {
        const [q, w] = what;
        this.burn("besiege", crew, { place: q, way: w, fuel: Walk.get(facts, q, "fuel")[0] }, `burns ${q} at the Library's gate`);
      }
      this.crises();
    }
    this.stop("the crews never settled");
  }

  think() {
    for (;;) {
      let fired = false;
      for (const h of HOLDERS)
        for (const f of FACT_MACHINES) {
          if (this.knows.has(`${h}|${f.node}`)) continue;
          for (const [tname, , needs] of f.transitions)
            if (Object.values(needs).every((need) => this.knows.has(`${h}|${need}`))) {
              const ps = { who: h, known: know(h, f.node) };
              for (const [p, need] of Object.entries(needs)) ps[p] = know(h, need);
              if (!this.fire(f.node, tname, ps)) this.stop(`runner thought ${h} could fire ${f.node} ${tname}, DMML refused`);
              this.knows.add(`${h}|${f.node}`);
              this.say(`    ${short(h)} puts together ${f.node} (${tname})`);
              fired = true;
              break;
            }
        }
      if (!fired) return;
    }
  }

  sweep() {
    let checked = 0;
    for (const h of HOLDERS)
      for (const f of FACT_MACHINES) {
        if (this.knows.has(`${h}|${f.node}`)) continue;
        for (const [tname, , needs] of f.transitions) {
          const ps = { who: h, known: know(h, f.node) };
          for (const [p, need] of Object.entries(needs)) ps[p] = know(h, need);
          const r = this.w.fire(f.node, tname, ps, { dryRun: true });
          this.firings.push({ machine: f.node, transition: tname, params: ps, fired: r.fired, sweep: true });
          if (r.fired) this.stop(`sweep: the runtime would fire ${f.node} ${tname} for ${h}, the runner thought not`);
          checked++;
        }
      }
    return checked;
  }

  act(line) {
    const words = line.split(/\s+/), verb = words[0], args = words.slice(1);
    if (verb === "leg") { this.say(`  ${args.join(" ")}`); return; }
    if (verb === "see") {
      const who = node(args[0]), thing = args[1], place = this.at(who);
      if (!this.fire("custom/seeing", "see", { who, place, thing, seen: know(who, thing) })) this.stop(`${who} could not see ${thing} from ${place}`);
      this.knows.add(`${who}|${thing}`); this.say(`    ${short(who)} sees ${thing}`);
    } else if (verb === "tell") {
      const teller = node(args[0]), listener = node(args[1]), thing = args[2], place = this.at(teller);
      if (!this.fire("custom/telling", "tell", { teller, listener, place, thing, told: know(teller, thing), heard: know(listener, thing) })) this.stop(`${teller} could not tell ${listener} ${thing}`);
      this.knows.add(`${listener}|${thing}`); this.say(`    ${short(teller)} tells ${short(listener)} ${thing}`);
    } else if (verb === "welcome") {
      // The newest defector at the Library's table who holds no knowing is told something: belonging.
      const teller = node(args[0]), thing = args[1];
      const facts = this.snap();
      const holders = new Set(this.subjects(facts, "holder").map((s) => Walk.get(facts, s, "holder")[0]));
      const m = this.subjects(facts, "leans", "pole/common").filter((s) => eq(Walk.get(facts, s, "at"), ["place/library"]) && !holders.has(s)).sort().at(-1);
      if (!m) { this.say(`    ${short(teller)} finds nobeast at the table to welcome`); }
      else this.act(`tell ${args[0]} ${m} ${thing}`);
      return;
    } else if (verb === "go") {
      const who = node(args[0]), goal = args[1];
      const facts = this.snap();
      const [hops] = this.route(who, goal, facts);
      if (hops === null) this.stop(`${who} has no legal route to ${goal} from ${this.at(who, facts)}`);
      for (const [here, there, way] of hops) this.walkHop(who, here, there, way, this.snap());
      this.say(`    ${short(who)} goes to ${goal}` + (hops.length !== 1 ? ` (${hops.length} ways)` : ""));
    } else if (verb === "open") {
      const who = node(args[0]), way = args[1], facts = this.snap(), here = this.at(who, facts);
      const forward = eq(Walk.get(facts, way, "from"), [here]), tool = Walk.get(facts, way, "opensWith")[0];
      if (!this.fire(way, SEAL_VERB[tool] + (forward ? "" : "Back"), { who, here })) this.stop(`${who} could not open ${way}`);
      this.say(`    ${short(who)} ${SEAL_VERB[tool]}s open ${way}`);
    } else if (verb === "take") {
      const who = node(args[0]), thing = args[1];
      if (!this.fire("custom/taking", "take", { who, place: this.at(who), thing })) this.stop(`${who} could not take ${thing}`);
      this.say(`    ${short(who)} takes ${thing}`);
    } else if (verb === "defeat") {
      const who = node(args[0]); let foe = node(args[1]); if (!foe.includes("/")) foe = `captain/${foe}`;
      if (!this.fire(foe, "beaten", { who, place: this.at(who) })) this.stop(`${who} could not beat ${foe}`);
      this.say(`    ${short(who)} beats ${foe}`);
    } else if (verb === "give") {
      const who = node(args[0]), piece = args[1];
      let k = 1;
      for (; k <= 8; k++) if (this.fire("mercy/bell", `receive${k}`, { who, piece })) { this.say(`    ${short(who)} brings ${piece} home: Mercy has ${k} of 8`); break; }
      if (k > 8) this.stop(`${who} could not bring ${piece} home`);
    } else if (verb === "fall") {
      const who = node(args[0]), foe = node(args[1]), lacked = args[2], event = args[3], place = this.at(who);
      if (!this.fire("custom/falling", "fall", { who, place, foe, lacked, event })) this.stop(`${who} could not fall`);
      this.say(`    ${short(who)} falls to ${foe} at ${place} (${event}, lacked ${lacked})`);
    } else if (verb === "watch" || verb === "lure" || verb === "intimidate") this.social(verb, args);
    else if (verb === "rest") this.rest();
    else if (verb === "reach") { this.reach(Number(args[0])); return; }
    else if (verb === "fire" || verb === "refuse") {
      const mnode = node(args[0]), tname = args[1];
      const ps = Object.fromEntries(args.slice(2).map((a) => { const i = a.indexOf("="); return [a.slice(0, i), node(a.slice(i + 1))]; }));
      const ok = this.fire(mnode, tname, ps);
      if (verb === "fire" && !ok) this.stop(`${mnode} ${tname} should have fired`);
      if (verb === "refuse" && ok) this.stop(`${mnode} ${tname} should have been refused`);
      this.say(`    ${mnode} ${tname} ${ok ? "fires" : "is refused, as it should be"}`);
    } else this.stop(`unknown intent: ${line}`);
    this.ambient();
    this.think();
  }

  social(verb, args) {
    const who = node(args[0]), crew = args[1], facts = this.snap(), place = this.at(who, facts);
    const members = this.subjects(facts, "memberOf", crew).sort();
    const seen = (m) => know(who, m);
    const watched = (m) => eq(Walk.get(facts, seen(m), "of"), [m]);
    const motive = (m) => Walk.get(facts, m, "motive")[0];
    const prop = (m, pr) => eq(Walk.get(facts, motive(m), pr), ["status/yes"]);
    const loyal = members.filter((m) => eq(Walk.get(facts, m, "leans"), ["pole/tally"]));
    if (verb === "watch") {
      for (const m of members) {
        if (!this.fire("custom/allegiance", "watch", { who, member: m, crew, place, seen: seen(m) })) this.stop(`${who} could not watch ${m}`);
        this.say(`    ${short(who)} watches ${m}: it ${Walk.get(facts, m, "tell")[0]}`);
      }
    } else if (verb === "lure") {
      const food = args[2];
      const robber = loyal.find((m) => prop(m, "robs") && !eq(Walk.get(facts, m, "sated"), ["status/yes"]));
      const hungry = loyal.find((m) => prop(m, "takesBribes") && watched(m));
      if (robber) {
        if (!this.fire("custom/allegiance", "rob", { who, member: robber, crew, motive: motive(robber), food, place })) this.stop(`${robber} should have robbed ${who}`);
        this.say(`    ${short(who)} offers ${food} to ${crew}; ${robber} (${motive(robber)}) robs it and stays`);
      } else if (hungry) {
        if (!this.fire("custom/allegiance", "lure", { who, member: hungry, crew, motive: motive(hungry), food, place, seen: seen(hungry) })) this.stop(`${hungry} should have taken ${food}`);
        this.say(`    ${short(who)} offers ${food} to ${hungry} (${motive(hungry)}), who eats, leaves ${crew} and goes to the Library's table`);
      } else this.say(`    ${short(who)} offers ${food} to ${crew}, and nobeast it has watched will take it`);
    } else {
      const target = loyal.find((m) => prop(m, "intimidated") && watched(m));
      if (!target) { this.say(`    ${short(who)} finds nobeast in ${crew} to intimidate`); return; }
      const people = Walk.get(facts, target, "kin")[0];
      const home = this.subjects(facts, "homeOf", people).sort()[0];
      const boss = Walk.get(facts, crew, "bossedBy")[0];
      const ok = this.fire("custom/allegiance", "intimidate", { who, member: target, crew, motive: motive(target), boss, place, seen: seen(target), people, home });
      this.say(`    ${short(who)} squares up to ${target} (${motive(target)}): ` + (ok ? `it leaves ${crew} and goes home to ${home}` : `refused, ${boss} is right here`));
    }
  }

  rest() {
    let facts = this.snap();
    for (const m of this.subjects(facts, "leans", "pole/common").filter((s) => eq(Walk.get(facts, s, "at"), ["place/library"])).sort()) {
      facts = this.snap();
      const food = this.subjects(facts, "isFood").sort().find((f) => eq(Walk.get(facts, f, "at"), ["place/library"]));
      if (food) {
        if (!this.fire("custom/allegiance", "eat", { member: m, food })) this.stop(`${m} could not eat ${food}`);
        this.say(`    ${m} eats ${food} at the Library's table`);
        continue;
      }
      if (!this.fire("custom/allegiance", "starve", { member: m })) this.stop(`${m} could not starve`);
      const after = this.snap();
      const belongs = [...this.items(after)].some(([, p, v]) => p === "holder" && eq(v, [m]));
      if (belongs) this.say(`    ${m} goes hungry, but stays: it was told something at the Library and belongs`);
      else if (this.fire("custom/allegiance", "desert", { member: m, crew: "crew/hill" })) this.say(`    ${m} goes hungry, grabs what it can and vanishes in the night, back to Tally's`);
      else this.stop(`${m} should have deserted`);
    }
  }

  // What the explorer says at beat k: the page's reach, what has burnt, where each crew stands, the road, and
  // every member's allegiance.
  observe(facts) {
    const [, seen] = this.route("player/page", null, facts);
    const reachable = [...seen].map((p) => p.split("/")[1]).filter((p) => this.explorerPlaces.has(p)).sort();
    const burnt = [...this.items(facts)].filter(([s, p, v]) => p === "burnt" && eq(v, ["status/yes"]) && s.startsWith("place/")).map(([s]) => s.split("/")[1]).sort();
    const crews = Object.fromEntries(CREWS.map((c) => [c.split("/")[1], this.at(c, facts).split("/")[1]]));
    const roadBurnt = eq(Walk.get(facts, "way/hedge/carr", "burnt"), ["status/yes"]);
    const members = {};
    for (const s of this.subjects(facts, "motive").filter((s) => s.startsWith("member/")).sort())
      members[s.split("/")[1]] = Walk.get(facts, s, "eatenBy") ? "eaten" : (Walk.get(facts, s, "memberOf") || Walk.get(facts, s, "leans"))[0].split("/")[1];
    return { reachable, burnt, crews, roadBurnt, members };
  }

  reach(k) {
    const mine = this.observe(this.snap()), step = this.reference.steps[k];
    const theirs = { reachable: [...step.reachable].sort(), burnt: step.burnt, crews: step.crews, roadBurnt: step.roadBurnt,
      members: Object.fromEntries(Object.entries(step.members).sort()) };
    const diffs = Object.keys(mine).filter((key) => JSON.stringify(mine[key]) !== JSON.stringify(theirs[key]));
    this.reached.push({ k, ok: diffs.length === 0, diffs: diffs.map((key) => ({ key, mine: mine[key], explorer: theirs[key] })) });
    this.say(`    reach ${k} (${step.note}): ` + (diffs.length ? `DIFFERS in ${diffs.join(", ")}` : "same as the explorer"));
  }

  walkTrail(text) {
    for (const raw of text.split("\n")) {
      const line = raw.trim();
      if (line && !line.startsWith("#")) this.act(line);
    }
  }
}

export { Stop, CREWS };
