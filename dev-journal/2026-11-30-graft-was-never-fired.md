# 2026-11-30 — graft had never been fired

## What happened

Jason, with the Greenstone engine running: "Does evolution - read, graft,
craft, and consume - work comprehensively?"

Read (guards over the world), craft (minting a node by asserting onto a fresh
`$param`, spawning a machine from a template) and consume (retraction, cited,
checked once by `check-citations`) all had cases in
`dmml-hs/examples/greenstone/engine/semantics.py` and ran on the Greenstone
trails. Graft had neither. Nothing in the repository had ever fired a
`graft ... from ...` effect.

The first graft fired in a scratch world found two bugs.

## dmml-hs: an empty machine from a locked source

`resolveOneEffect` decodes a graft's source with
`decodeMachineFromSnapshot`: the source must exist as machine facts
(`DMML.MachineFacts`), as a spawned or grafted machine does. A machine that
exists only as a locked `.dmml` file has no such facts. `decodeMachine` didn't
notice: with no `hasState` and no `hasTransition`, it returned a machine with
no states and no transitions. The graft encoded that onto the target, and
`fire-transition` printed it as a Surface machine with an empty `states`
block, which the next call couldn't parse.

The fix is in `decodeMachine`: a machine with no `hasState` is
`MissingFact mNode "hasState"`, so the graft is refused as
`FireMachineDecodeError` ("could not be decoded from the snapshot"). Every
real machine declares at least one state, so nothing that decoded before is
refused now.

## The JavaScript runtime: no graft at all

`engine/dmml.mjs` had no graft, and kept spawned machines as JavaScript
objects, not facts. It now does what dmml-hs does: `encodeMachine` writes a
spawned or grafted machine into the world fact for fact (states, transitions,
parameters, guards and their hops, effects), and `decode` reads it back,
newest value first, refusing a machine with no states. Conformance compares
those facts too, so the end-world comparison no longer excludes anything.

## What grafting turned out to be

- Grafting copies the source's transitions onto the target, as the target's
  own machine.
- Grafting twice onto one node gives the union. Both grafts' facts sit on the
  same node, and decoding takes every state and transition it finds.
- Two sources with a transition of the same name merge field by field, the
  newest value winning. That's what the code does; whether it's what DMML
  means is open.
- A graft from a locked-only machine is refused. That's by design:
  `EffectGraft`'s doc in `DMML/Ast.hs` (2026-09-18) says the source "must be
  fact-native, exactly what a prior spawn or graft produced". Spawn, by
  contrast, copies a fixed template from the locked set. What wasn't designed
  was the silent empty machine when the rule was broken.

## Also

- The runtime's gate scanned only locked machines. A spawned egg whose guard
  forbids cracking didn't stop the fox. The case
  `gate-covers-spawned-machines` now holds it to dmml-hs.
- `fire-transition` takes a machine node in place of a file, decoding the
  machine from the world, so run.py fires spawned acorns from their facts.
- Six new mutations of the runtime (decode oldest-first, decode an empty
  machine, graft falling back to the locked set, graft replacing instead of
  joining, spawned machines left out of the gate, effects out of order): all
  caught.

## Lesson

The suite tested what the game did. Greenstone never grafts, so graft was
never fired, in either runtime, and both were broken in different ways. Same
lesson as the semantics suite itself: agreement on one world's trails proves
agreement only on what that world happens to do. Every effect DMML has needs a
case that fires it.
