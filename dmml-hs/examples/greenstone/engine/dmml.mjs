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
//   machines  DMML.MachineFacts: a spawned or grafted machine lives in the
//   as facts  world as facts (hasState, hasTransition and sub-nodes), and is
//             fired by decoding them. Decoding takes the newest value of a
//             single field and refuses a machine with no state.
//   graft     DMML.Fire.graftUnion (2026-12-01): `graft A with B` makes a new
//             machine, the union of both, named for its lineage with a number
//             drawn from pool/graft (hawkFox/7). Jason: "A hawk can't sneak
//             and a fox can't fly, but a hawk-fox can sneak and fly." What
//             the child can't reach stays dormant (hasDormantState,
//             hasDormantTransition), inert until a later graft wakes it:
//             "straight dormancy, no need for chance. Lets us do prophecies."
// conformance.mjs holds it to dmml-hs on every firing of every trail.

const key = (s, p) => s + "\u0000" + p;
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);

const termText = (t) => t.kind === "self" ? "self" : t.kind === "param" ? "$" + t.value : t.kind === "node" ? "node:" + t.value : "var:" + t.value;
const termFrom = (x) => x === "self" ? { kind: "self" } : x.startsWith("$") ? { kind: "param", value: x.slice(1) }
  : x.startsWith("node:") ? { kind: "node", value: x.slice(5) } : { kind: "var", value: x.startsWith("var:") ? x.slice(4) : x };

// DMML.MachineFacts.encodeMachine, fact for fact and in the same order.
// With dormant, DMML.MachineFacts.encodeDormant: the same facts, held by the
// machine node through hasDormantState and hasDormantTransition.
export function encodeMachine(m, dormant = false) {
  const [HS, HT] = dormant ? ["hasDormantState", "hasDormantTransition"] : ["hasState", "hasTransition"];
  const out = [], N = (x) => ({ node: x }), S = (x) => ({ str: x }), I = (x) => ({ num: String(x) }), B = (x) => ({ bool: x });
  const hops = (owner, hs) => hs.forEach((h, hi) => {
    const hn = `${owner}/h/${hi}`;
    out.push([owner, "hasHop", N(hn)], [hn, "hopIndex", I(hi)], [hn, "hopPredicate", S(h.predicate)], [hn, "hopTerm", S(termText(h.term))]);
  });
  const value = (en, v) => {
    if (["self", "param", "node", "var"].includes(v.kind)) out.push([en, "effectValueKind", S("term")], [en, "effectValueText", S(termText(v))]);
    else if (v.kind === "str") out.push([en, "effectValueKind", S("string")], [en, "effectValueText", S(v.value)]);
    else if (v.kind === "number") out.push([en, "effectValueKind", S("number")], [en, "effectValueText", S(v.value)]);
    else out.push([en, "effectValueKind", S("bool")], [en, "effectValueText", S(v.value ? "true" : "false")]);
  };
  for (const st of m.states) out.push([m.node, HS, N(`${m.node}/st/${st.ident}`)], [`${m.node}/st/${st.ident}`, "stateName", S(st.ident)]);
  for (const t of m.transitions) {
    const tn = `${m.node}/tr/${t.ident}`;
    out.push([m.node, HT, N(tn)], [tn, "transitionName", S(t.ident)]);
    if (t.from !== undefined) out.push([tn, "fromState", N(`${m.node}/st/${t.from}`)]);
    if (t.to !== undefined) out.push([tn, "toState", N(`${m.node}/st/${t.to}`)]);
    for (const p of t.params) out.push([tn, "hasParam", N(`${tn}/p/${p}`)], [`${tn}/p/${p}`, "paramName", S(p)]);
    t.guards.forEach((g, gi) => {
      const gn = `${tn}/g/${gi}`;
      out.push([tn, "hasGuard", N(gn)], [gn, "guardNegated", B(g.negated)], [gn, "guardAnchor", S(termText(g.exists.anchor))]);
      hops(gn, g.exists.hops);
    });
    t.effects.forEach((e, ei) => {
      const en = `${tn}/e/${ei}`;
      out.push([tn, "hasEffect", N(en)], [en, "effectIndex", I(ei)]);
      if (e.kind === "assert") { out.push([en, "effectKind", S("assert")], [en, "effectSubject", S(termText(e.subject))], [en, "effectPredicate", S(e.predicate)]); value(en, e.value); }
      else if (e.kind === "retract") {
        out.push([en, "effectKind", S("retract")], [en, "effectSubject", S(termText(e.subject))], [en, "effectPredicate", S(e.predicate)], [en, "effectHasValue", B(!!e.value)]);
        hops(en, e.hops || []);
        if (e.value) value(en, e.value);
      } else if (e.kind === "spawn") out.push([en, "effectKind", S("spawn")], [en, "effectSubject", S(termText(e.newNode))], [en, "effectTemplate", S(e.template)]);
      else out.push([en, "effectKind", S("graft")], [en, "effectSubject", S(termText(e.rootstock))], [en, "effectSource", S(termText(e.scion))]);
    });
  }
  return out;
}

class DecodeError extends Error {}

const upperFirst = (w) => (w ? w[0].toUpperCase() + w.slice(1) : w);
const letter = (c) => c !== undefined && /[A-Za-z]/.test(c);
const byIdent = (a, b) => (a.ident < b.ident ? -1 : a.ident > b.ident ? 1 : 0);

// DMML.Fire.graftUnion, with straight dormancy. The rootstock's live states
// and transitions always take. Everything else is a candidate: the
// rootstock's dormant genes, then the scion's live and dormant ones (renamed
// by lineage, or dropped as the same move, against the rootstock's). A
// candidate takes when the child can reach it: no `from`, or a `from` the
// rootstock has or a taken move leads to, until nothing new takes. The rest
// stays dormant. Returns [live, dormant].
function graftUnion(node, [r, rd], [s, sd], scionWord, n) {
  const canon = (t) => encodeMachine({ node: "x", states: [], transitions: [{ ...t, ident: "x" }] }).map((f) => JSON.stringify(f)).sort().join("\n");
  const rootNames = r.states.map((x) => x.ident);
  const rootTs = [...r.transitions, ...rd.transitions];
  const names = new Set([...rootTs, ...s.transitions, ...sd.transitions].map((t) => t.ident));
  const scionTs = [];
  for (const t of [...s.transitions, ...sd.transitions].sort(byIdent)) {
    const twin = rootTs.find((x) => x.ident === t.ident);
    if (!twin) { scionTs.push(t); continue; }
    if (canon(twin) === canon(t)) continue;
    let id = t.ident + upperFirst(scionWord);
    while (names.has(id)) id += n;
    names.add(id);
    scionTs.push({ ...t, ident: id });
  }
  const reach = [...rootNames], taken = [];
  let rest = [...rd.transitions, ...scionTs];
  for (;;) {
    const ok = (t) => t.from === undefined || reach.includes(t.from);
    const now = rest.filter(ok);
    if (!now.length) break;
    rest = rest.filter((t) => !ok(t));
    for (const t of now) if (t.to !== undefined && !reach.includes(t.to)) reach.push(t.to);
    taken.push(...now);
  }
  const uniq = (xs) => xs.filter((st, i) => xs.findIndex((y) => y.ident === st.ident) === i);
  const cand = [...rd.states, ...s.states, ...sd.states].filter((st) => !rootNames.includes(st.ident));
  return structuredClone([
    { node, states: [...r.states, ...uniq(cand.filter((st) => reach.includes(st.ident)))], transitions: [...r.transitions, ...taken] },
    { node, states: uniq(cand.filter((st) => !reach.includes(st.ident))), transitions: rest },
  ]);
}

export class World {
  constructor({ facts }, { machines }) {
    this.facts = new Map();
    for (const [s, p, v] of facts) this.#add(this.facts, s, p, v);
    this.machines = new Map(machines.map((m) => [m.node, m]));
  }

  // Every node that is a machine as facts (DMML.MachineFacts.machineNodesInSnapshot).
  factNative(facts = this.facts) {
    const out = new Set();
    for (const k of facts.keys()) {
      const [s, p] = k.split("\u0000");
      if (p === "hasState" || p === "hasTransition") out.add(s);
    }
    return [...out].sort();
  }

  // DMML.MachineFacts.decodeMachine over the live facts. Values come newest
  // first, as dmml-hs's index holds them; a single field takes the first.
  decode(node, facts = this.facts, dormant = false) {
    const [HS, HT] = dormant ? ["hasDormantState", "hasDormantTransition"] : ["hasState", "hasTransition"];
    const many = (s, p) => [...(facts.get(key(s, p)) || [])].reverse();
    const nodes = (s, p) => many(s, p).filter((v) => v.node !== undefined).map((v) => v.node);
    const one = (s, p, field) => {
      const v = many(s, p).find((x) => x[field] !== undefined);
      if (!v) throw new DecodeError(`missing ${s} . ${p}`);
      return v[field];
    };
    const ordered = (owner, rel, idx) => nodes(owner, rel).map((n) => [n, Number(one(n, idx, "num"))]).sort((a, b) => a[1] - b[1]).map((x) => x[0]);
    const hops = (owner) => ordered(owner, "hasHop", "hopIndex").map((h) => ({ predicate: one(h, "hopPredicate", "str"), term: termFrom(one(h, "hopTerm", "str")) }));
    const value = (en) => {
      const kind = one(en, "effectValueKind", "str"), text = one(en, "effectValueText", "str");
      return kind === "term" ? termFrom(text) : kind === "string" ? { kind: "str", value: text } : kind === "number" ? { kind: "number", value: text } : { kind: "boolean", value: text === "true" };
    };
    const stateNodes = nodes(node, HS);
    if (stateNodes.length === 0) throw new DecodeError(`missing ${node} . ${HS}`);
    const lastSeg = (n) => n.split("/").pop();
    return {
      node,
      states: stateNodes.map((sn) => ({ ident: one(sn, "stateName", "str") })),
      transitions: nodes(node, HT).map((tn) => {
        const from = nodes(tn, "fromState")[0], to = nodes(tn, "toState")[0];
        return {
          ident: one(tn, "transitionName", "str"),
          params: nodes(tn, "hasParam").map((pn) => one(pn, "paramName", "str")),
          ...(from !== undefined ? { from: lastSeg(from) } : {}),
          ...(to !== undefined ? { to: lastSeg(to) } : {}),
          guards: nodes(tn, "hasGuard").map((gn) => ({ negated: one(gn, "guardNegated", "bool"), exists: { anchor: termFrom(one(gn, "guardAnchor", "str")), hops: hops(gn) } })),
          effects: ordered(tn, "hasEffect", "effectIndex").map((en) => {
            const kind = one(en, "effectKind", "str"), subject = termFrom(one(en, "effectSubject", "str"));
            if (kind === "assert") return { kind, subject, predicate: one(en, "effectPredicate", "str"), value: value(en) };
            if (kind === "retract") {
              const has = one(en, "effectHasValue", "bool");
              return { kind, subject, hops: hops(en), predicate: one(en, "effectPredicate", "str"), ...(has ? { value: value(en) } : {}) };
            }
            if (kind === "spawn") return { kind, newNode: subject, template: one(en, "effectTemplate", "str") };
            if (kind === "graft") return { kind, rootstock: subject, scion: termFrom(one(en, "effectSource", "str")) };
            throw new DecodeError(`malformed effectKind ${kind}`);
          }),
        };
      }),
    };
  }

  // The known machine set: locked machines, plus every machine that lives
  // as facts (decodable ones), as fire-transition assembles it.
  known(facts = this.facts) {
    const out = new Map();
    for (const n of this.factNative(facts)) {
      try { out.set(n, this.decode(n, facts)); } catch (e) { if (!(e instanceof DecodeError)) throw e; }
    }
    for (const [n, m] of this.machines) out.set(n, m);
    return out;
  }

  // A machine's dormant genes (DMML.MachineFacts.decodeDormantFromSnapshot):
  // none for a locked machine or a graft that took whole.
  dormant(node, facts = this.facts) {
    try { return this.decode(node, facts, true); } catch (e) {
      if (e instanceof DecodeError) return { node, states: [], transitions: [] };
      throw e;
    }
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

  // DMML.Fire.graftWord: a grafted parent goes by its first segment, any
  // other by its last, joined to earlier ones until it starts with a letter.
  #word(node) {
    let w;
    if (this.values(node, "rootstock").length) w = node.split("/")[0];
    else {
      const segs = node.split("/");
      w = segs.pop();
      while (!letter(w[0]) && segs.length) w = segs.pop() + upperFirst(w);
    }
    w = w.replace(/[^A-Za-z0-9_]/g, "");
    return letter(w[0]) ? w : "g" + w;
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
    let m = this.machines.get(machineNode);
    if (!m) {
      if (!this.factNative().includes(machineNode)) return { fired: false, reason: "no-machine", detail: machineNode };
      try { m = this.decode(machineNode); } catch (e) {
        if (e instanceof DecodeError) return { fired: false, reason: "machine-decode", detail: e.message };
        throw e;
      }
    }
    const known = this.known();
    const t = m.transitions.find((x) => x.ident === ident);
    if (!t) return { fired: false, reason: "not-declared", detail: ident };
    const ctx = { self: machineNode, params };
    const guards = t.from !== undefined
      ? [{ negated: false, exists: { anchor: { kind: "self" }, hops: [{ predicate: "state", term: { kind: "node", value: t.from } }] } }, ...t.guards]
      : t.guards;
    if (!guards.every((g) => this.#guard(this.facts, g, ctx))) return { fired: false, reason: "blocked" };
    if (t.effects.filter((e) => e.kind === "graft").length > 1) return { fired: false, reason: "graft-twice" };
    try {
      const retracts = [], asserts = [], spawned = [], sleeping = [];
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
          const template = known.get(e.template);
          if (!template) throw new Refusal("no-template", e.template);
          spawned.push({ ...structuredClone(template), node: n });
        } else if (e.kind === "graft") {
          const a = this.#resolve(e.rootstock, ctx), b = this.#resolve(e.scion, ctx);
          if (a === null || b === null) throw new Refusal("unresolved", "a graft's parent did not resolve");
          const ra = known.get(a), rb = known.get(b);
          if (!ra) throw new Refusal("graft-parent", a);
          if (!rb) throw new Refusal("graft-parent", b);
          retracts.push(this.#retractOne("pool/graft", "next", undefined));
          const cur = this.values("pool/graft", "next")[0];
          if (cur.num === undefined || !/^[0-9]+$/.test(cur.num)) throw new Refusal("graft-pool", "pool/graft next is not a whole number");
          const n = BigInt(cur.num), scionWord = this.#word(b);
          const name = `${this.#word(a)}${upperFirst(scionWord)}/${n}`;
          if (known.has(name) || [...this.facts.keys()].some((k) => k.split("\u0000")[0] === name)) throw new Refusal("graft-name-taken", name);
          asserts.push({ subj: "pool/graft", pred: "next", val: { num: String(n + 1n) } },
            { subj: name, pred: "rootstock", val: { node: a } }, { subj: name, pred: "scion", val: { node: b } });
          const st = this.values(a, "state");
          if (st.length === 1) asserts.push({ subj: name, pred: "state", val: st[0] });
          const [live, dormant] = graftUnion(name, [ra, this.dormant(a)], [rb, this.dormant(b)], scionWord, String(n));
          spawned.push(live);
          if (dormant.states.length || dormant.transitions.length) sleeping.push(dormant);
        } else {
          throw new Refusal("unsupported", `effect kind ${e.kind}`);
        }
      }
      const after = this.#apply(new Map(this.facts), retracts, asserts);
      for (const other of known.values())
        for (const tr of other.transitions)
          for (const g of tr.guards) {
            if (!g.negated || this.#usesParam(g)) continue;
            const c = { self: other.node, params: {} };
            if (this.#guard(this.facts, g, c) && !this.#guard(after, g, c))
              throw new Refusal("consistency", `would break ${other.node}'s ${tr.ident}`);
          }
      // As fire-transition renders it: the facts commit, then each spawned
      // or grafted machine's encoded facts, one by one.
      for (const s of spawned) for (const [fs, fp, fv] of encodeMachine(s)) this.#add(after, fs, fp, fv);
      for (const d of sleeping) for (const [fs, fp, fv] of encodeMachine(d, true)) this.#add(after, fs, fp, fv);
      this.facts = after;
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
