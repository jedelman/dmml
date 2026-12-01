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
