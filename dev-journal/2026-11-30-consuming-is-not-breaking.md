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
