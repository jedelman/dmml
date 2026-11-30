# Greenstone lore: a world deeper than its story

The lore of Greenstone, Jason's hedgerow soulslike (jason-edelman.org PR #113,
design in `claude-memory/drafts/greenstone/design.md`), written as DMML and
walked for real. It's DMML's first application outside a demo: a world whose
facts are layered, whose questions connect them, whose deepest facts are never
said, only put together, and whose knowing belongs to each beast.

Jason's rules for it, 2026-11-30:

- "Every detail has to ask a question that's answered two levels deep, and the
  cross connections become denser - the deeper the layers the more questions a
  fact answers." The story is "a trail through it."
- "If there was a single node marked Common that doesn't make it the commons,
  does it? ... The world responds to whoever is there doing whatever they're
  doing - there's no actual command center no matter how much Tally wants there
  to be one!"
- "The core dmml machines should be locked on deployment. Our world is simply
  operating the machines, and no one writes new ones in game."
- "Machines should be able to spawn through mutation: an acorn where you fell
  becomes a sprout. If you don't have any acorns when you fall, no sprout!"
- On whether a season turning should be allowed to strand everything that
  guards on the old season: "This [is] what consuming a fact is for."

## The layers

| Layer | What | Count |
|---|---|---|
| 0 | what you see: a pot for a helmet, a figure in the chalk, stones under a granary | 28 details |
| 1 | the region and who lives there | 10 facts |
| 2 | a people's practices | 13 facts |
| 3 | the deep: the ruins, the bell, the hedge | 7 facts |

The seven deep facts: supper was the commons' table; what the commons fights
back with is made from what was taken; the chalk figures trace the Delvers'
deep lines; whoever raised the Granary feared mice; Mercy rang for supper and
for the dead; perhaps the hedge is a commons nobody planted; an acorn is food,
shot, money and seed, and only the crews count it.

Three questions are left open on purpose, because Jason wants them open: who
raised the Library, the walls, the Granary and the culvert; who made the hedge;
and whether the deep lines run under the Library.

## How it's written

**`world/`** holds six commits:
- the ontology
- the details
- the facts
- the questions
- the carriers (lines quoted from the v1 game, each saying which fact it tells; a book; Wend's parry lesson)
- the beasts: where everyone is, the sky and the satchel, and what the elders already know

**A question is an edge.** `q/x askedBy <detail or fact>`, `q/x answeredBy
<fact>`. DMML holds one value per (subject, predicate), so the many-to-many
graph lives in the questions.

**Knowing is an edge too, held by a beast.**
- A knowing is `know/<beast>/<thing>`, with `holder` (who), `of` (what) and
  `from` (who told it, or the fact that put it together).
- Nothing records what everyone knows. Rue, Tamsin and Wend start with what
  their v1 lines say. Everyone else starts with nothing.
- Deep facts start with nobody.

**`machines/`** holds the whole locked set. Every change in the world is one of
these firing; nothing is written by hand.
- `facts/`: one revelation machine per fact that can be put together.
  - Its transition takes the beast as a parameter: any beast who holds every
    knowing it asks for comes to know the fact.
  - Five facts have a second route.
  - Facts the elders simply know (Mercy's bell, Tamsin's hearths, the hedges
    being older than the Library) have no machine; they travel by telling.
- `customs/`: seeing, telling, walking, falling.
  - Seeing needs the beast and the thing in the same place.
  - Telling needs the teller to hold the knowing, and teller and listener to be
    in the same place.
- `beasts/`: Rue and Wend each have the same `advise` transition. It fires only
  for a beast who holds the story of a fall that lacked a parry and is standing
  where the page is.
- `world/`:
  - **The sky** turns through the seasons.
  - **The satchel** spawns an acorn where the page falls, but only from
    `holding`. An empty satchel has no transition that drops anything.
  - **The squirrel** caches acorns in autumn.
  - **`template/oak`** is what both spawn: acorn, then sprout in spring, then
    sapling in summer.

**`trails/`** are lists of intents (who sees, tells, walks or falls; which
transition to try), never facts:
- **spine** follows the design's spine. The elders tell the page what they
  know, and the page sees everything.
- **margin** skips the Delvings, the downs, and most of what Rue says.
- **fall** is the social one.
  - Wick sees the page fall to Gnaw at the mill for lack of a parry, and the
    satchel drops an acorn.
  - Back at the Library, Wick tells Tamsin and Tamsin tells Wend, who offers
    the parry lesson. Rue's same transition is refused, because nobody has told
    her yet. Then Tamsin tells her, and she offers it too.
  - The squirrel caches an acorn. The page spends its last acorns, falls again,
    and plants nothing.
  - In winter the acorn won't sprout. In spring both acorns sprout, and in
    summer the page's becomes a sapling.

## The rules (CheckDepth.hs)

It reads the world through dmml-hs's own parser and materializer.

1. **Well formed:** one value per key on every lore node, beast and knowing;
   one asker per question; and one answer or left open.
2. **Two deep:** every detail asks a question answered at layer 2 or deeper.
3. **Keeps going:** every layer-1 and layer-2 fact asks a question the deep
   answers.
4. **Asked for:** every fact answers at least one question.
5. **Denser:** questions answered per fact rise with depth, and each deep fact
   answers two or more questions from two or more askers.
6. **Wider:** the number of details whose questions lead to a fact rises with
   depth.
7. **Never said:**
   - Deep facts are put together from two or more facts, never from a line or a
     book, and nobody starts out holding one.
   - Shallower facts come from something in the world, or from a beast who
     already holds them.
   - No guard is negated.

It also prints who knows what.

To test the checker, the lore was broken eight ways, one rule at a time:
- Rue holding a deep fact from the start
- a fact with no machine that nobody holds
- a deep fact told by a line
- a deep fact resting on one fact
- a shallow fact with nothing in the world behind it
- a negated guard
- a detail answered only at layer 1
- a knowing with two holders

It caught every break.

```
layer  facts  answers/fact  reach/fact  regions/fact
  1       10          1.20        1.20          1.20
  2       13          1.92        2.00          1.38
  3        7          4.86        5.29          2.43
```

## Running it

```
cd dmml-hs
DMML_BIN=<dir with the dmml-hs binaries> examples/greenstone-lore/run.py
```

`run.py` first checks the world:
- `validate-commit`, `check-declared`, `check-guard-literals`
- the depth check

Then it walks each trail:
1. It lays the world down in a fresh git repository and fires each intent
   through `fire-transition`.
2. After every intent, each beast tries to put together whatever it now can.
   The runner reads the guards to know which revelations to try. DMML evaluates
   every one it fires; if DMML refuses one the runner expected, the run stops.
3. At the end of each trail, DMML is asked about every revelation the runner
   thinks still can't fire, and must refuse each one. 392 such refusals were
   confirmed across the three trails, so the runner's reading and DMML's can't
   silently drift apart.
4. It runs `check-citations`, `render-snapshot` and the depth check on the end
   state.
5. It fails if any machine's transition never fired on any trail.

`out/<trail>/` keeps the walked and fired commits, the spawned machines, the
walk log, DMML's end-state snapshot and the depth report. Each spawned acorn
also writes 58 commits of machine facts. Those are left out of `out/` to keep
it readable, but they're in the snapshot.

The run makes 531 `fire-transition` calls and takes about 17 seconds.

**Results:**
- **spine:** the page holds all 30 facts.
- **margin:** the page holds 20. It reaches three deep facts by their second
  routes:
  - the hedge from how the Hedge folk lay it, not from Wend
  - the bell through the Sleepers' Waking, not Rue's account of supper
  - the table from the empty autumn

  It never learns the deep lines, the tools taken back, or anything of the
  downs.
- **fall:**
  - Wick, Tamsin, Wend and Rue each hold the story of the first fall. Each
    knowing records who told it.
  - Two beasts offer the lesson.
  - One acorn is a sapling and one a sprout, and the second fall planted
    nothing.
- All transitions fire, every expected refusal is refused, and no citation
  breaks.

## What this showed about DMML

- **One value per (subject, predicate) shapes the ontology.** Many-to-many
  relations have to be reified, and twice here that was the right shape: the
  question is the edge, and the knowing is the edge.
- **Guards can't count or compare.** So "answers two or more questions" lives
  in a checker beside DMML. And "has acorns" has to be a state the satchel is
  in, `holding` or `empty`, rather than a check on a number. The count itself
  belongs to the game.
- **The consistency gate refused cyclical time, so the gate changed.** It
  refused any firing that made a currently-true guard elsewhere go false. A
  season turning does exactly that, on purpose: in a scratch world, a pond
  whose freeze guarded literally on winter kept the sky from turning to
  spring.
  - Jason's answer: "This [is] what consuming a fact is for." A retraction is
    a consumption, explicit and cited, so a positive guard it leaves
    unsatisfied is the world changing, not a break.
  - The gate now checks only negated guards (an addition that newly satisfies
    a forbidden pattern). That's its 2026-09-02 scope; see
    `dev-journal/2026-11-30-consuming-is-not-breaking.md`.
  - The season guards here are literal, and the sky turns through all four
    seasons while acorns guard on them.
- **Spawning works with locked templates.** The acorn is a new machine instance
  of a template that never changes. Firing it later needs no authoring: its
  Surface form, printed by `fire-transition`, is fired like any machine.
- **OR as several transitions works well.** It also gives the trails their
  differences.

**Building from a fresh container:**
- ghcup, not apt's cabal.
- `libgmp-dev`.
- JDK include and lib dirs in a gitignored `cabal.project.local`.
- `LD_LIBRARY_PATH` pointing at `libjvm.so` to run any binary.

## Not done

- **The deploy step.** DMML reads machines from JSON (`DMML.FromJson`) and
  writes world checkpoints as JSON (`DMML.Checkpoint`), but it can't yet write
  machines as JSON. The game's runtime needs the locked set as JSON, proven by
  reading it back through `machineFromJson`.
- **A JavaScript runtime** for the game, held to the same trails as a test.
- **The small model as the beasts' voice.** Gossip may misremember; the lines
  in `world/` are the fallback when there's no model.
- **The 38 `source/proposed` nodes** need Jason's eye:
  - 5 details: the pot heap at the forge, the ringing gold tool, the straight
    old tunnels, the sack line up Tithe Hill, the unevenly spaced hedge oaks.
  - 1 fact: the Granary holds the tithe.
  - 1 book: the calendar of festivals.
  - 31 questions.
  - Wick as companion is also new here.
- **The world map's lore view** (the artifact) still shows the earlier single
  trail of what the page learned, not who knows what.
