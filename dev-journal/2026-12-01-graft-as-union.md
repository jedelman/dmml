# 2026-12-01: graft as union

## What Jason decided

The day before, graft was found broken in both runtimes
(`2026-11-30-graft-was-never-fired.md`) and left three questions open. Jason
answered them:

- "Grafted machines should be named by their lineage, pulling tokens from a
  shared pool, in a way that's guaranteed to be unique. Numbers are ok."
- "Graft should combine machines, not just make copies? It's a function."
- "the game is scripted, no need for graft!" Greenstone doesn't graft.

Then there was a fork: union (one life, both parents' moves) or product (both
lives side by side). Jason: "Grafts get interesting as union types. A hawk
can't sneak and a fox can't fly, but a hawk-fox can sneak and fly."

## What graft is now

`graft $a with $b` names the rootstock first, then the scion. It makes a new
machine and leaves both parents untouched.

- **Parents are machines as values.** Each is found in the known set or
  decoded from facts. A locked machine can be a parent; the day before, that
  made an empty machine and then a refusal.
- **Union.** The rootstock's states and transitions come first, then the
  scion's. States with the same name are one state. The child starts in the
  rootstock's current state, if it has exactly one.
- **Same-named transitions.** If a scion transition is the same move (equal
  machine facts), it's kept once. If it differs, it's renamed by lineage: the
  name plus the scion's word, plus the pool number until it's free. Scion
  transitions are taken in name order, so the result doesn't depend on how a
  parent was stored.
- **The name.** The child is `<rootstock word><Scion word>/<N>`. A grafted
  parent lends its own lineage word, its first segment. Any other parent lends
  its last segment, joined to earlier ones until it starts with a letter.
  Examples: `hawkFox/1`, `hawkFoxOwl/3`, `hawkHawk/4`.
- **The pool.** N comes from `pool/graft next N`. The graft consumes that fact,
  citing it, and asserts N+1. That's the first arithmetic in a DMML effect.
  DMML's guards still can't count; the effect does this one sum.
- **Lineage is facts:** `child rootstock A`, `child scion B`.
- **Refusals.**
  - A parent that is no machine: "a graft's parent is not a known machine".
  - A pool that isn't a whole number.
  - A drawn name that is already live: refused, never reused.
  - Two grafts in one firing: they would read the same pool.
  - A missing or ambiguous pool is refused the way any retract is.

## Why it's unique

Jason asked for "guaranteed". The guarantee is the rule he set on 2026-11-30:
"A fact can only be consumed once but it can be used multiple times." Each
number is a fact that a graft consumes. `check-citations` now runs on every
semantics case. A hand-made second commit consuming the same pool fact comes
back `CONSUMED TWICE` and exits 1. The name-taken check covers the one hole
the pool can't: a node someone named by hand.

## What the case showed

The `graft` case in `examples/greenstone/engine/semantics.py`:

- The hawk (`fly`, `settle`, `call`) and the fox (`sneak`, `settle`, `call`)
  both rest. `hawkFox/1` flies, settles, then sneaks, and settles again as
  `settleFox`. It calls once, because `call` was the same move in both.
- The owl perches and hunts. It shares no state with them, so `hawkFoxOwl/3`
  carries `hunt` and can never reach it.
- Union connects only through shared state names. Parents meant to be grafted
  need a shared vocabulary of states, or the child carries moves it can never
  make. That's open: say which states are shared, or report unreachable moves
  when a child is made.

## Checks

- dmml-hs and the JavaScript runtime agree on every firing and the end world
  of all 13 cases and the three Greenstone trails.
- 11 mutations of the JavaScript graft, all caught.
- CI's demos and the four Fire and machine-facts self-tests pass.

## Later the same day: straight dormancy

Jason: "One thing that's interesting to consider is a partial graft, where not
every submachine takes; but then we're getting into heredity." I suggested the
owl finding and partial grafts were one thing: in horticulture a scion takes
only where it meets compatible stock. Jason: "Let's take straight dormancy, no
need for chance. Lets us do prophecies."

**What changed:**
- **What takes.** A graft takes only what the child can reach. The
  rootstock's live moves always take. Any other move (the rootstock's dormant
  ones, the scion's live and dormant ones) takes when it has no `from`, or its
  `from` is a rootstock state or the target of a taken move, to a fixpoint.
- **What sleeps.** The rest is held through `hasDormantState` and
  `hasDormantTransition` (`DMML.MachineFacts.encodeDormant`). `decodeMachine`
  never reads them, so a sleeping move can't fire, be guarded on or reach the
  gate. A later graft reads them with `decodeDormantFromSnapshot`.
- **The case.**
  - The owl's `hunt` sleeps in `hawkFoxOwl/3`; firing it is `not-declared`.
  - It wakes in `hawkFoxOwlJay/6`, because the jay's `alight` brings resting
    to perched. It also wakes in `jayHawkFoxOwl/7`, with the jay as rootstock.
  - `owlFox/5` sleeps the fox's `sneak` and `settle`.
- **Prophecy.** Nothing is random, so what would wake a sleeping move is
  decidable now: a way into its state, or into any sleeping state that leads
  there by sleeping moves. The world inspector shows it next to each sleeping
  move. Its first draft said "sneak wakes after settle; settle after sneak",
  which is circular. The two form a cycle, and a way into either state wakes
  both; the prophecy now names every such state.

**Checks:**
- Both runtimes agree on all 27 firings of the case.
- 9 mutations of the dormancy logic were all caught: everything takes, one
  pass only, the closure ignoring taken moves, either parent's dormant genes
  not inherited, dormant genes never written, written as live, dormant states
  made live, a from-less move going dormant.
- With the 11 union mutations, that's 20 for graft.

**Limit:** reachability reads `from -> to` only. A move that changes state
through explicit effects with no `from` counts as always taking.
