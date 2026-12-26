# Greenstone: a world deeper than its story

Greenstone, Jason's hedgerow soulslike (jason-edelman.org PR #113, design in
`claude-memory/drafts/greenstone/design.md`), written as DMML and walked for
real. It's DMML's first application outside a demo, in two layers of one world:

- **The design:** places, ways and seals, tools, captains, Mercy's pieces and
  the Burning. Checked beat by beat against the world map's explorer.
- **The lore:** facts in layers, questions connecting them, and deep facts that
  are never said, only put together, with knowing held by each beast.

Jason, starting this layer (2026-11-30): "What if we started by translating the
design into dmml and working backwards to the engine and forwards to the world
itself?"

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

**`trails/`** are lists of intents (who sees, tells, goes, takes, beats, gives
or falls; which transition to try), never facts:
- **spine** follows the explorer's 16 beats through the design. The elders tell
  the page what they know, and the page sees every detail on the way. After the
  last beat it goes on to the end: Chatterjack and his ledger, Tally, the bell
  and the supper. Then the page rings Mercy a second time, which sends the
  Sleepers to sleep, and the peoples go home.
- **margin** walks the downs without stopping to look, never goes to the
  Delvings, hears little of what Rue says, and takes only the tools its road
  needs.
- **hoard** takes the spine's road but keeps Mercy's pieces until the Rat King
  is untied. Ash comes late, Tally answers four foremen at once, and the fire
  crew ends up west of the gorge, so at Red sky it burns the Long Hedge and the
  North Fields. On the spine the siege burns nothing. Same rules, another fire.
  On Tithe Hill it feeds the Buzzard's drifters, whom the larder can't keep: they
  go back to Tally's, and come to the supper when Mercy rings.
  In this one the page never strikes anybeast. A captain who's `beaten` has only
  sat down, and nothing says how. So when Mercy has rung, `custom/striking`
  fires `unstruck`; it had been refused before.
- **parley** (world seed 25067) watches before it acts. At the mill it lures
  three hungry members of Gnaw's crew to the Library's table with Tamsin's
  meals; intimidating his bully is refused while Gnaw stands there. On Tithe
  Hill, with Chatterjack away, it faces down his bully and is robbed by a
  plunderer. At the Library there's one bowl for three defectors: one eats,
  one stays hungry because Tamsin told it something and it belongs, and one
  goes back to Tally's.
- **spared** beats captains and spares them. Gnaw is turned by a pasty, the
  Buzzard by a flask of cordial and Brackwater by the Carr folk's rushes; the
  Rat King is untied; Stillwater is spared and left to fish. The beasts each
  captain drew hold what the page did, so when the larder runs out they stay.
- **stew** carries the one bowl with no name on it up to Hollowhorn, who's
  turned by it. It's his then: Gnaw, at the mill, can't be offered it.
  On the way up a bowl of broth goes to the Rat King's third, who does what the
  others do but is hungry too (`lureAlso`), and the other two go after it.
- **gentle** feeds what isn't in any crew. A wild beast is named by where it's
  met, and nothing about it is in the world until the page holds a dish out to
  it. It's fed once, the bowl comes back to Tamsin's table, and the same bowl
  goes out again to somebeast else. Then the page strikes a blow. The first is
  remembered, and whom it fell on, and there's never a second.
- **fall** is the social one.
  - Wick sees the page fall to Gnaw at the mill for lack of a parry, and the
    satchel drops an acorn.
  - Back at the Library, Wick tells Tamsin and Tamsin tells Wend, who offers
    the parry lesson. Rue's same transition is refused, because nobody has told
    her yet. Then Tamsin tells her, and she offers it too.
  - The squirrel caches an acorn. The page spends its last acorns, falls again,
    and plants nothing. It wakes at the Library's hearth.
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

## The design as DMML

**`world/60-design.dmml`** holds the map. It has 29 places (28 from the
explorer, plus the Delvings), 40 ways between them, and the lattice's eight
rows with each place's glyphs, for the renderer to come. Each way sits on one
of four footings:

| Kind | Which ways | How it works |
|---|---|---|
| Free | most surface ways | passable to anyone |
| Carried | lantern, hazel pole, coracle, nettle rope, jackdaw call | passable, but only to a beast holding the tool (`needs`, `needsAlso`) |
| Known | the Mistwood path | passable to a beast who knows the path; reading the book in the stacks teaches it (`needsKnowing`) |
| Sealed | the brambles (billhook) and the culvert grates (mattock) | a machine, `sealed -> open`; opening changes the world for everyone |

The Burning's phases consume and assert passability too. Ash opens the fire's
edge, embers burn the east hedge road, and red sky opens the Granary.

**Machines:**
- `customs/walking`: eight walks, one per footing, in each direction.
- `customs/taking`.
- `ways/`: one per seal.
- `captains/`: eight. Beaten, each drops its piece of Mercy and its tool where
  it stands.
- `world/bell`: Mercy counts her pieces home, `n0` to `n8`, then Delve casts
  her. At two, three and eight she asserts a lasting fact that the Burning and
  the hedge folk guard on, because guards can't count.
- `world/burning`: haze, ash, embers, red sky. Each phase sets what Tally
  dares (`reason/arrears`, `reason/denial`, `reason/siege`), not where it burns.
- `custom/burning`: Tally's crews (Jason, 2026-12-01: "It should expand via
  Tally's gangs ... DMML would be a great way to model what they burn - and
  why"). One transition per reason, and the guards are the reasons:
  - `answer`, `answerRound` and `settle`: a beaten foreman's ground stops
    paying (`$place arrears`), and a crew burns it, or what's round it.
  - `deny`: Tally learns of the Springhead, and a crew burns the east hedge road.
  - `besiege`: at Red sky, what stands at the Library's gates.
  - `prowl`: the crews walk by road only, never a gap the commons cut and never
    into the Library.
  Fuel and the two crews are in `world/65-fire.dmml`.
- `custom/feeding` and `custom/striking` (Jason, 2026-12-26: "let's feed the
  wild beasts too! A pacifier playthrough should be an achievement"). `feed`
  gives a dish to a beast that's in no crew, and `bringBack` returns the bowl to
  the Library. `strike` remembers the first blow the page lands and whom it was
  on; `unstruck` remembers, once Mercy has rung, that there never was one.
- `custom/allegiance`: the beasts of the crews, seeded (`world/70-seeded.dmml`,
  written by the explorer's generator from world seed 25067). All nine captains
  are axes (Jason, 2026-12-02): Gnaw hunger, Chatterjack plunder, the Rat King
  conformity, Old Smoke revenge, the Buzzard opportunism, Ninefold dominance
  (only the tough), Stillwater anti-sociality, Brackwater kin, Hollowhorn a
  blend of dominance and anti-sociality who himself hungers. Each beast's
  constitution is its two strongest axes, a people, toughness and maybe a
  sibling; it joins the captain it fits best. Nine crews take Tally's jobs.
  - Crises, in order: a sibling eaten (a kin-minded beast goes home), a boss
    beaten (dominance follows you, opportunists drift to Chatterjack's crew),
    a crew burning a member's people's place (kin go home), a crewmate gone
    (conformity follows). Hollowhorn eats one of his crew at each phase turn.
  - Moves: watch, lure (a robber takes it first), intimidate (boss away;
    reputation and equipment are designed, not built), rob.
  - The larder (seeded): at a rest each defector eats or starves, and a
    starving one nobody told anything at the Library deserts.

**The check against the explorer.** The world map's explorer
(`reference/explorer-spine.json`, produced by its own `spine()` run under
node) lists which places the page can reach at each of its 16 beats. The spine
trail walks the same beats in DMML. At each `reach` intent, the runner reads
DMML's snapshot and requires the same set of places, the same burnt places,
the same crew positions, the same state of the east hedge road and the same
allegiance for every crew member. All 16 beats match.

**Open design questions** this surfaced, for Jason:
- **The culvert opens to the Carr with no requirement,** and the Carr is open
  from the start by the east hedge road. So the culvert, and the Rat King, can
  be reached before the mattock. The explorer has this too; it's mirrored here,
  not fixed.
- **The rope is carried, not tied.** Climbing the tower, barn loft or scar
  needs a beast holding it. The tied shortcut down from the tower is a build
  detail for later.
- **Embers turn when the page has seen the Springhead.** The design says
  "Tally learns you've found it". The crews now act on it (the denial burn),
  but the knowing still doesn't travel to Tally.
- **The crews' calls** are in the design doc under "Tally's crews set the
  fires": a tithe road for the hill crew, which never moves; whether the ash
  bridge burns; whether Red sky always reaches the Long Hedge.
- **The book teaches the Mistwood path when read in the stacks.** Returning it
  to the shelf for everybeast isn't modelled yet.
- **Where the lore's details moved:**
  - The Delvings became a place below the barrow halls (proposed).
  - Tithe Hill's details moved to the hill and the hill's foot.
  - "The fields", meaning everywhere (Tamsin's pots, the festival kindling),
    became Lammas Field.

## The engine

The notebook is **`ENGINE.md`**: the idea, the principles with whose words,
the architecture, how it's held honest, findings and what's open. In short:

- **`export-world`** (a dmml-hs binary) deploys the world to
  `out/deploy/machines.json` and `world.json`. Every machine is read back
  through DMML's own JSON reader and must be identical.
- **`engine/dmml.mjs`** is a runtime for the locked machines in about 320 lines
  of JavaScript, with no parser and no machine authoring. Spawned and grafted
  machines live in its world as facts, as they do in dmml-hs.
- **`engine/semantics.py`** runs 13 cases, one core DMML rule each, with dmml-hs
  as the oracle.
- **`engine/conformance.mjs`** replays every firing of every trail (3,533) and
  every semantics case in the JavaScript runtime. It requires the same outcome,
  the same refusal reason, and the same world at the end, machine facts
  included.
- **`engine/starts.mjs`** cuts the spine's log at every beat, so the game can
  open at any point of the story.
- **The world inspector** (`engine/inspector.html`, assembled into
  `out/inspector/` by `engine/inspector.py`) replays any run in the browser with
  that same runtime and checks itself against dmml-hs's end world. Scrub the
  tape of firings and see, at each tick, the Greenstone map with who stands
  where, the firing and what it changed, every live fact, who knows what and
  from whom, and which machines exist. `run.py` builds it; it isn't committed,
  because it only repackages `out/`. To open it from a checkout without the
  dmml-hs binaries: `python3 engine/inspector.py`, then
  `python3 -m http.server -d out/inspector`.

## Running it

```
cd dmml-hs
DMML_BIN=<dir with the dmml-hs binaries> examples/greenstone/run.py
```

`run.py` first checks the world:
- `validate-commit`, `check-declared`, `check-guard-literals`
- the depth check

Then it walks each trail:
1. It lays the world down in a fresh git repository and fires each intent
   through `fire-transition`.
   - The runner reads DMML's snapshot to plan: for `go`, a route along ways the
     beast can use now, opening a seal on the way if it holds the tool.
   - DMML evaluates every hop and every opening.
   - After each intent, the Burning turns if its phase's beat has happened.
     Then Tally's crews take their turn: the nearest crew takes the nearest job
     its phase dares, walks there by road and burns what the job's transition
     allows. The runner picks the job and the road; DMML decides each step and
     each burn.
2. After every intent, each beast tries to put together whatever it now can.
   The runner reads the guards to know which revelations to try. DMML evaluates
   every one it fires; if DMML refuses one the runner expected, the run stops.
3. At the end of each trail, DMML is asked about every revelation the runner
   thinks still can't fire, and must refuse each one. 1,138 such refusals were
   confirmed across the eight trails, so the runner's reading and DMML's can't
   silently drift apart.
4. It runs `check-citations`, `render-snapshot` and the depth check on the end
   state.
5. It fails if any machine's transition never fired on any trail. A seal opens
   once, from either end, so one of its two transitions is enough; likewise a
   transition and its `Back` twin, or its `Also` twin (one rule split in two
   because DMML has no OR).
6. It fails if any `reach` beat differs from the explorer.
7. It runs `engine/semantics.py`, then `engine/conformance.mjs`, which needs
   node, then the canonical half of `engine/harness.mjs` (below), then builds
   `out/inspector/`.

## Many seeds

`engine/planner.mjs` is this runner's planning ported to JavaScript on
`engine/dmml.mjs`: routes, Tally's turn, the crises, the moves. It's the
planner the game needs, and the harness holds it to `run.py`.

```
node engine/harness.mjs --seeds 1500 --quiet 150
```

- **Canonical:** every trail on the deployed world, walked by the JavaScript
  planner. Its firing log must equal `run.py`'s, firing for firing, with the
  sweep included. The generator's facts for the world seed must also equal
  `world/70-seeded.dmml`.
- **Population:** for each seed, the explorer's own generator
  (`reference/explorer.mjs`, extracted verbatim from the map) seeds a world,
  every trail is walked, and the explorer's spine for that seed is the
  reference. In every world:
  - no trail gets stuck
  - all 16 beats agree with the explorer
  - every beast ends in exactly one place: a crew, a pole, or eaten

  Across the population every transition must fire somewhere. The run stops
  once `--quiet` seeds in a row add no new transition and no new kind of
  life path: the population's fixed point.

The trails name no beast (Tamsin `welcome`s the newest at the table), so the
same trails walk in any seeded world.

`out/<trail>/` keeps the walked and fired commits, the spawned machines, the
walk log, DMML's end-state snapshot and the depth report. Each spawned acorn
also writes 54 commits of machine facts. Those are left out of `out/` to keep
it readable, but they're in the snapshot.

The run makes 3,533 `fire-transition` calls and takes a few minutes.

**Results:**
- **spine:**
  - All 16 reachability beats match the explorer.
  - Mercy comes home piece by piece. The Burning turns ash, embers, red sky on
    its beats, Delve casts the bell, and the page walks into the Granary.
  - The page holds all 30 facts.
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
  of a template that never changes. Firing it later needs no authoring:
  `fire-transition` takes the acorn's node and decodes the machine from the
  world's own facts.
- **Grafting was broken, and the tests had never looked.** Grafting copies a
  machine's transitions onto another node. In dmml-hs, grafting from a machine
  that exists only as a locked file silently wrote an empty machine, which
  broke the next call. It's refused now. The JavaScript runtime had no graft
  at all; it has one now, decoded from facts like dmml-hs's. See `ENGINE.md`,
  finding 8.
- **Then graft became a union (2026-12-01).** Jason: "A hawk can't sneak and a
  fox can't fly, but a hawk-fox can sneak and fly." `graft $a with $b` makes a
  new machine named for its lineage with a number drawn from a pool fact
  (`hawkFox/1`). Because the pool is consumed once, no two grafts share a
  name. What the child can't reach sleeps, inherited, until a later graft
  wakes it ("straight dormancy, no need for chance. Lets us do prophecies"):
  the owl's hunt sleeps in the hawk-fox-owl and wakes when the jay brings a
  way to perch. The `graft` semantics case is the hawk, the fox, the owl and
  the jay. See findings 10 and 11.
- **OR as several transitions works well.** It also gives the trails their
  differences.

**Building from a fresh container:**
- ghcup, not apt's cabal.
- `libgmp-dev`.
- JDK include and lib dirs in a gitignored `cabal.project.local`.
- `LD_LIBRARY_PATH` pointing at `libjvm.so` to run any binary.

## Not done

- **The planner in JavaScript, and the world.** The next steps are in
  `ENGINE.md` under Open: routes, the knowing cascade and ambient machines in
  the browser, then three.js built from `out/deploy`, starting with the Library.
- **The small model as the beasts' voice.** Gossip may misremember; the lines
  in `world/` are the fallback when there's no model.
- **The `source/proposed` nodes** need Jason's eye. Eight are from the ending
  (`world/67-table.dmml`): the hearths, what turns the Buzzard and Brackwater,
  the book of recipes and four of the recipes. The lore's 38:
  - 5 details: the pot heap at the forge, the ringing gold tool, the straight
    old tunnels, the sack line up Tithe Hill, the unevenly spaced hedge oaks.
  - 1 fact: the Granary holds the tithe.
  - 1 book: the calendar of festivals.
  - 31 questions.
  - Wick as companion is also new here.
- **The world map's lore view** (the artifact) still shows the earlier single
  trail of what the page learned, not who knows what.
