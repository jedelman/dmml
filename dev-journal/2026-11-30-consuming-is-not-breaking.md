# 2026-11-30 — consuming a fact is not breaking the tree

## What happened

The Greenstone lore (`dmml-hs/examples/greenstone-lore/`) gave DMML its
first cyclical time: a sky machine that turns through the seasons, plants
and ponds that guard on the season.

The sky's `turnSpring` consumes `sky/greenstone season season/winter` and
asserts `season/spring`. In a scratch world, with a pond whose `freeze`
guarded literally on `season/winter`, `fire-transition` refused the turn:

```
fire-transition: refused -- firing would break the following currently-held guard(s) elsewhere in the known machine set:
  pond/mill's freeze (predicate season)
```

So the season could never end while anything checked for it. The only way
through was to anchor every season guard on a `$param`, which the gate's
scan excludes.

Asked whether the gate should learn that some facts come and go, or
whether `$param` guards were the right way to say it, Jason answered:
"This [is] what consuming a fact is for."

## The change

A retraction is a consumption: explicit, cited in a `consumes` block, the
commit saying that something stopped being true. A positive guard
elsewhere going false because its fact was consumed is the world changing;
that transition simply can't fire now.

`gateConsistentTree` now scans only negated guards: an addition that
newly satisfies a forbidden pattern is still refused. This returns the
gate to its 2026-09-02 scope. The 2026-09-04 generalization
(`2026-09-04-chained-retract-and-consistency-gate.md`) added positive
guards so that a chained retract couldn't strand another machine. Under
this change, that stranding is allowed.

## What changes downstream

- **`examples/chained-retract-demo/`**: firing `witnessEruption` with
  `dependent-watcher.dmml` in scope now succeeds. The relay can no longer
  fire, which is the consumption's point.
- **The one-shot idiom** (`guard not X` + `assert X`) is still refused.
  That's the negated polarity, which is unchanged.
- **The dmml-authoring skill's** "terminal vs transient" rule (never
  retract a fact a literal guard depends on) is gone. Literal guards on
  facts that come and go are fine now.
- **written-world** pins dmml-hs as a git dependency. It keeps the old gate
  until it bumps.

## Verified

- `cabal build all`.
- The CI demo suite: governance-demo, guard-demo, retro-chain-demo,
  retro-gate-demo (which tests the negated polarity), and
  retroconsistency-demo.
- `cascade-demo/run.sh`, and the citation-integrity checks CI runs.
- The scratch season world, which now turns.
- The Greenstone lore with literal season guards.

Results are in this change's PR (jedelman/dmml#12).

## Later the same day: what now catches the invalid state

Jason asked what still catches the invalid state, recalling that the gate
had to do with walking forward and backward in time: inferring history
from the present (retroconsistency, `retro-imply`).

**Answer at the time: nothing.** Tested on the keeper and relay:
1. The relay fires because `npc/keeper at volcano/ashkar` holds.
2. The keeper's witnessing consumes that fact.
3. `retro-imply` on the relay proposed re-asserting the consumed fact.

The old positive gate had kept the present a complete witness of the
past, by refusing step 2. Narrowing the gate removed that.

Three options were offered:
- (a) backward inference reads the log
- (b) firing cites its evidence with a fact-level `requires` (the
  2026-08-25 gap)
- (c) refuse to re-mint consumed facts

Jason: "a) is correct. A fact can only be consumed once but it can be used
multiple times. Many animals can be frightened by a hawk appearing on a
perch, but the hawk can only leave its perch once per landing on it."

**Built:**
- **`DMML.Retroconsistency.retroconsistencyInHistory`.** When a
  transition's guards fail now, and its `to` is the machine's current
  state, it checks the world just before and just after the last commit
  that set that state. Guards that held then explain the transition,
  even if their facts were consumed since. A fact consumed before the
  state was set, or one that never held, is still implied.
- **`retro-imply`** now reads its `--world` files as that ordered history.
- **`DMML.CitationIntegrity.consumedTwice`, the other half of the rule.**
  A hand-written commit citing an already-consumed fact used to pass
  `check-citations` and apply silently. Firing already refused a second
  retract. Now `check-citations` reports both commits and fails. Landing
  again and leaving again cites a new assertion, so it isn't flagged.
- **`app/HistoryDemo.hs` (`history-demo`)** is a self-asserting demo of
  both rules, in the CI demo suite. Tested by disabling each feature in
  turn: the demo failed on the matching assertion each time, then passed
  restored.

**Not covered:**
- `fixpointRetroconsistency` (cross-machine chaining) still reads a single
  snapshot.
- A transition with no `from -> to` gives no moment to read, so it falls
  back to the present.
- The "just after" reading would also accept a fired transition whose own
  effects assert what its guards required.

## CI

dmml-hs CI had failed on main since at least 2026-09-08, never reaching
the build. Three things were missing, fixed in turn on this branch:
- cabal 3.8.1.0's stale Hackage trust root failed `cabal update` → cabal
  3.16.1.0.
- GHC 9.4.7 linked with gold, which the runner lacks → GHC 9.10.3.
- `libjvm` was missing at configure → `actions/setup-java` plus JDK dirs
  in `cabal.project.local` plus `LD_LIBRARY_PATH`.

## The code-nose baseline, re-minted

`baseline-gate` failed every PR because `nose-baseline.json` was 71 days
old. Jason, away from his laptop: "Let's finish the job. Are you able to
mint?"

1. Stage 1 ran on a real `main` worktree and found 63 candidates.
2. Stage 2 made one live Jev batch: the first 40 candidates (23 not
   asked, per `--max-questions`), noul decisiveness 0.32. Batch mean
   0.649, sd 0.10, against September's 58 at mean 0.625, sd 0.095.
3. `baseline.py --mint` on `main` merged the two: n=98, mean 0.635, sd
   0.098. The script's own ref gate accepted `main`.

Committed alone on main as 0bdb47a. The raw scored rows, candidates
included, are in `artifacts/2026-11-30-code-nose-remint.ndjson`.
