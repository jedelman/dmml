// A DMML runtime for a deployed world: the locked machines and the starting
// facts that export-world writes, operated in the browser or under node.
//
// It parses no DMML and writes no machines. Jason, 2026-11-30: "Our world
// is simply operating the machines, and no one writes new ones in game.
// That makes the interpreter simpler because no DMML authoring happens at
// runtime." Spawning a new instance of a locked template is operating, not
// authoring.
//
// It mirrors dmml-hs, rule for rule:
//   guards    DMML.Guard: a pattern walks node-valued facts hop by hop; an
//             unbound term (a var, or a $param not given) matches anything;
//             `from -> to` adds the guard `self state from`.
//   effects   DMML.Fire: every effect resolves against the world before the
//             firing; a retract cites exactly one live value or refuses.
//   applying  DMML.Materialize: a firing's retracts apply first, then its
//             asserts; an equal value asserted twice is one value.
//   the gate  DMML.Retroconsistency (since 2026-11-30): refuse a firing that
//             makes some machine's negated, parameter-free guard go from
//             true to false. A consumption that strands a positive guard is
//             the world changing, not a break.
// conformance.mjs holds it to dmml-hs on every firing of every trail.

const key = (s, p) => s + "\u0000" + p;
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);

export class World {
  constructor({ facts }, { machines }) {
    this.facts = new Map();
    for (const [s, p, v] of facts) this.#add(this.facts, s, p, v);
    this.machines = new Map(machines.map((m) => [m.node, m]));
    this.spawned = new Set();
  }

  values(s, p) {
    return this.facts.get(key(s, p)) || [];
  }

  one(s, p) {
    const v = this.values(s, p);
    return v.length === 1 ? v[0].node ?? v[0].str ?? v[0].num ?? v[0].bool : undefined;
  }

  #add(facts, s, p, v) {
    const k = key(s, p);
    const alts = facts.get(k) || [];
    if (!alts.some((x) => same(x, v))) facts.set(k, [...alts, v]);
  }

  #resolve(term, ctx) {
    switch (term.kind) {
      case "self": return ctx.self;
      case "param": return ctx.params[term.value] ?? null;
      case "node": return term.value;
      default: return null;
    }
  }

  #exists(facts, anchor, hops, ctx) {
    const a = this.#resolve(anchor, ctx);
    let current = a !== null ? [a] : [...new Set([...facts.keys()].map((k) => k.split("\u0000")[0]))];
    for (const hop of hops) {
      const want = this.#resolve(hop.term, ctx);
      const next = [];
      for (const subj of current)
        for (const v of facts.get(key(subj, hop.predicate)) || [])
          if (v.node !== undefined && (want === null || want === v.node)) next.push(v.node);
      current = next;
    }
    return current.length > 0;
  }

  #guard(facts, g, ctx) {
    return this.#exists(facts, g.exists.anchor, g.exists.hops, ctx) !== g.negated;
  }

  #usesParam(g) {
    return [g.exists.anchor, ...g.exists.hops.map((h) => h.term)].some((t) => t.kind === "param");
  }

  #value(v, ctx) {
    if (["self", "param", "node", "var"].includes(v.kind)) {
      const n = this.#resolve(v, ctx);
      if (n === null) throw new Refusal("unresolved", "an effect's value did not resolve");
      return { node: n };
    }
    if (v.kind === "str") return { str: v.value };
    if (v.kind === "number") return { num: v.value };
    return { bool: v.value };
  }

  #retractOne(subj, pred, val) {
    const alts = this.values(subj, pred);
    if (alts.length === 0) throw new Refusal("no-such-fact", `nothing live at ${subj} . ${pred}`);
    if (val === undefined) {
      if (alts.length > 1) throw new Refusal("ambiguous", `${subj} . ${pred} has ${alts.length} live values`);
      return { subj, pred };
    }
    if (!alts.some((x) => same(x, val))) throw new Refusal("no-such-fact", `${subj} . ${pred} has no such value`);
    return { subj, pred, val };
  }

  // Try a transition. Returns { fired: true, retracts, asserts, spawned } or
  // { fired: false, reason, detail }. A refusal changes nothing.
  fire(machineNode, ident, params = {}) {
    const m = this.machines.get(machineNode);
    if (!m) return { fired: false, reason: "no-machine", detail: machineNode };
    const t = m.transitions.find((x) => x.ident === ident);
    if (!t) return { fired: false, reason: "not-declared", detail: ident };
    const ctx = { self: machineNode, params };
    const guards = t.from !== undefined
      ? [{ negated: false, exists: { anchor: { kind: "self" }, hops: [{ predicate: "state", term: { kind: "node", value: t.from } }] } }, ...t.guards]
      : t.guards;
    if (!guards.every((g) => this.#guard(this.facts, g, ctx))) return { fired: false, reason: "blocked" };
    try {
      const retracts = [], asserts = [], spawned = [];
      for (const e of t.effects) {
        if (e.kind === "assert") {
          const s = this.#resolve(e.subject, ctx);
          if (s === null) throw new Refusal("unresolved", "an effect's subject did not resolve");
          asserts.push({ subj: s, pred: e.predicate, val: this.#value(e.value, ctx) });
        } else if (e.kind === "retract") {
          let anchor = this.#resolve(e.subject, ctx);
          if (anchor === null) throw new Refusal("unresolved", "a retract's subject did not resolve");
          for (const hop of e.hops || []) {
            const target = this.#resolve(hop.term, ctx);
            if (target === null) throw new Refusal("unresolved", "a retract hop did not resolve");
            retracts.push(this.#retractOne(anchor, hop.predicate, { node: target }));
            anchor = target;
          }
          retracts.push(this.#retractOne(anchor, e.predicate, e.value ? this.#value(e.value, ctx) : undefined));
        } else if (e.kind === "spawn") {
          const n = this.#resolve(e.newNode, ctx);
          if (n === null) throw new Refusal("unresolved", "a spawn's new node did not resolve");
          const template = this.machines.get(e.template);
          if (!template) throw new Refusal("no-template", e.template);
          spawned.push({ ...structuredClone(template), node: n });
        } else {
          throw new Refusal("unsupported", `effect kind ${e.kind}`);
        }
      }
      const after = this.#apply(new Map(this.facts), retracts, asserts);
      for (const other of this.machines.values())
        for (const tr of other.transitions)
          for (const g of tr.guards) {
            if (!g.negated || this.#usesParam(g)) continue;
            const c = { self: other.node, params: {} };
            if (this.#guard(this.facts, g, c) && !this.#guard(after, g, c))
              throw new Refusal("consistency", `would break ${other.node}'s ${tr.ident}`);
          }
      this.facts = after;
      for (const s of spawned) { this.machines.set(s.node, s); this.spawned.add(s.node); }
      return { fired: true, retracts, asserts, spawned: spawned.map((s) => s.node) };
    } catch (err) {
      if (err instanceof Refusal) return { fired: false, reason: err.reason, detail: err.message };
      throw err;
    }
  }

  #apply(facts, retracts, asserts) {
    for (const r of retracts) {
      const k = key(r.subj, r.pred);
      if (r.val === undefined) { facts.delete(k); continue; }
      const left = (facts.get(k) || []).filter((x) => !same(x, r.val));
      if (left.length) facts.set(k, left); else facts.delete(k);
    }
    for (const a of asserts) this.#add(facts, a.subj, a.pred, a.val);
    return facts;
  }

  // Every live fact as [subject, predicate, value], sorted.
  dump() {
    const out = [];
    for (const [k, alts] of this.facts) {
      const [s, p] = k.split("\u0000");
      for (const v of alts) out.push([s, p, v]);
    }
    return out.sort((a, b) => JSON.stringify(a) < JSON.stringify(b) ? -1 : 1);
  }
}

class Refusal extends Error {
  constructor(reason, message) {
    super(message);
    this.reason = reason;
  }
}
