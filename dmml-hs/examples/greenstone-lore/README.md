# Greenstone lore: a world deeper than its story

The lore of Greenstone, Jason's hedgerow soulslike (jason-edelman.org PR #113,
design in `claude-memory/drafts/greenstone/design.md`), written as DMML and
walked for real. It's DMML's first application outside a demo: a world whose
facts are layered, whose questions connect them, and whose deepest facts are
never said, only put together.

The rule it's built to, from Jason (2026-11-30): "every detail has to ask a
question that's answered two levels deep, and the cross connections become
denser - the deeper the layers the more questions a fact answers." The story is
"a trail through it."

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

- `world/` is six commits: the ontology, the details, the facts, the questions,
  the carriers (lines quoted from the v1 game, and one book), and every fact's
  starting state, `hidden`.
- **A question is an edge.** `q/x askedBy <detail or fact>`, `q/x answeredBy
  <fact>`. DMML holds one value per (subject, predicate), so a fact can't list
  the many questions it answers. Instead, each question points at its one asker
  and its one answer. The many-to-many graph lives in the questions, which is
  where the depth rule says it should.
- `machines/` holds one revelation machine per fact, `hidden -> known`. Its
  guards are the evidence: details you've noticed, lines you've heard, facts
  you already know. Two transitions on one machine are two routes to the same
  fact (DMML guards are AND; separate transitions give OR). Five facts have a
  second route.
- `trails/` holds two walks through the world, as commits of what the player
  noticed, heard and read, leg by leg:
  - **spine** follows the design's spine and sees everything.
  - **margin** never goes to the Delvings or the downs, and skips most of what
    Rue says.
- Every node carries a `source`: `source/game` (said or shown in v1),
  `source/design` (in the design record), or `source/proposed` (new here, for
  Jason to keep or cut).

## The rules (CheckDepth.hs)

It reads the world through dmml-hs's own parser and materializer. To test it,
the lore was broken ten ways, one rule at a time; it caught every break.

1. **Well formed:** one value per key, one asker per question, and one answer
   or left open. Broken by adding a second answer in a later commit.
2. **Two deep:** every detail asks a question answered at layer 2 or deeper.
3. **Keeps going:** every layer-1 and layer-2 fact asks a question the deep
   answers.
4. **Asked for:** every fact answers at least one question.
5. **Denser:** questions answered per fact rise with depth, and each deep fact
   answers two or more questions from two or more askers.
6. **Wider:** the number of details whose questions lead to a fact rises with
   depth.
7. **Never said:** read from the machines' guards.
   - Deep facts are revealed from two or more known facts, never by a line or a
     book.
   - Shallower facts need something in the world behind them.
   - No guard is negated.

What it reports for this world:

```
layer  facts  answers/fact  reach/fact  regions/fact
  1       10          1.20        1.20          1.20
  2       13          1.92        2.00          1.38
  3        7          4.86        5.29          2.43
```

## Running it

```
cd dmml-hs
DMML_BIN=<dir with the dmml-hs binaries> examples/greenstone-lore/run.sh
```

This runs the following, in order:

1. `validate-commit` on every world and trail commit.
2. `check-declared` and `check-guard-literals`.
3. The depth check.
4. Each trail. It lays the world down in a fresh git repository. After each
   leg it fires every revelation machine that now holds, through
   `fire-transition`, until a pass fires nothing. Then it runs
   `check-citations` and `render-snapshot`, and the depth check again with what
   that trail came to know.
5. A check that every transition fired on at least one trail.

`out/<trail>/` keeps the result:
- the walked and fired commits, in order
- `walk.log`
- DMML's own end-state snapshot
- the depth report

The run takes about 45 seconds, most of it in 624 `fire-transition` calls.

Results:
- **spine:** all 30 facts known.
- **margin:** 20 of 30. It reaches three deep facts by their second routes:
  - the hedge from how the Hedge folk lay it, not from Wend;
  - the bell through the Sleepers' Waking, not Rue's account of supper;
  - the table from the empty autumn.

  It never learns the deep lines, the tools taken back, or anything of the
  downs.
- All 35 transitions fire. Every refusal along the way was a guard that didn't
  hold yet, never anything else, and no citation breaks.

## What this showed about DMML

- **One value per (subject, predicate) shapes the ontology.** Many-to-many
  relations have to be reified. Here that turned out to be right: the question
  is the edge. A world that needs real sets will feel this sooner. Inside one
  commit, `validate-commit` now rejects a duplicate pair outright. Across
  commits, a second value becomes a live alternative, and the checker treats
  that as an error.
- **Guards can't count.** "Answers two or more questions" and "denser with
  depth" are about the whole graph, and a guard is EXISTS over one pattern. So
  the depth rule lives in a checker beside DMML, not in DMML itself. If DMML
  wants to carry narrative constraints natively, aggregation is the missing
  piece.
- **OR as several transitions works well.** It also gives difference between
  trails for free, because which route fired is recorded in each trail.
- **The caller-driven cascade holds up at this size**: 624 invocations for
  two trails. Every call re-parses the world, so a bigger world
  would want the loop in-process.
- **Building from a fresh container:**
  - ghcup, not apt's cabal: its trust root is stale.
  - `libgmp-dev` (the link failed without it).
  - JDK include and lib dirs in a gitignored `cabal.project.local`.
  - `LD_LIBRARY_PATH` pointing at `libjvm.so` to run any binary, even those
    that never touch the JVM, because the library links it.

## Not done

- The game doesn't read this yet. The next step is an export (facts, questions,
  carriers, machines as guards) that the build turns into signs, lines and
  props. Where the lore lives once the game reads it is Jason's call.
- The 38 `source/proposed` nodes need Jason's eye:
  - 5 details: the pot heap at the forge, the ringing gold tool, the straight
    old tunnels, the sack line up Tithe Hill, the unevenly spaced hedge oaks.
  - 1 fact: the Granary holds the tithe.
  - 1 book: the calendar of festivals.
  - 31 of the 74 questions.
- Seasons, the Burning and festivals as contributors aren't in the graph yet.
  The year and the Burning would be machines over the world, not lore facts.
