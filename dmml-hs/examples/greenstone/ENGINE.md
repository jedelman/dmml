# A DMML game engine: notebook

Started 2026-11-30. Jason: "Continue - and take notes! This might be a new type
of game engine." This is the running record of what the engine is, the
decisions that shaped it (with whose words), what each step showed, and what's
still open. Claims here are provisional; the evidence for each is in this
folder and named next to it.

## The idea

A game world written as facts and locked machines, in DMML. Every change in the
world is one machine firing; nothing is written by hand at runtime. The truth
lives in one place, and both ends are derived from it. Backwards is the runtime
that operates the world. Forwards is the rendered world that shows it. Jason:
"translating the design into dmml and working backwards to the engine and
forwards to the world itself." The story is "a trail through it."

## Principles, with where each came from

1. **Facts and locked machines.** "The core dmml machines should be locked on
   deployment. Our world is simply operating the machines, and no one writes
   new ones in game. That makes the interpreter simpler because no DMML
   authoring happens at runtime." (Jason)
2. **Every change is a firing; a trail is intents, never facts.** Seeing,
   telling, walking a way, cutting a seal, beating a captain, bringing a piece
   of Mercy home, a season turning: all are transitions.
3. **Knowing belongs to each beast; there is no command center.** "If there was
   a single node marked Common that doesn't make it the commons, does it? ...
   there's no actual command center no matter how much Tally wants there to be
   one!" (Jason) A knowing is an edge (holder, of, from). Behaviour guards on
   what that beast knows and where it stands.
4. **Things end by being consumed.** "This [is] what consuming a fact is for."
   "A fact can only be consumed once but it can be used multiple times." (Jason)
   Seasons, a hawk leaving its perch, the Burning eating a road: each consumes
   a fact, and the consumption is cited.
5. **The log is the history.** Backward inference reads the log, not the
   present: a transition that fired because the hawk was on the perch stays
   explained after the hawk leaves.
6. **New things come from old things.** "An acorn where you fell becomes a
   sprout. If you don't have any acorns when you fall, no sprout!" (Jason)
   Spawning instantiates a locked template; it doesn't author.
7. **The world is deeper than the story, and the depth is checked.** "Every
   detail has to ask a question that's answered two levels deep." (Jason) See
   `CheckDepth.hs`.
8. **Gossip may drift; the facts don't.** "Hallucinations are okay with NPCs -
   they can misremember things." (Jason) A model may voice what a beast knows,
   loosely. What the world acts on is DMML.

## Architecture

| Layer | What | Where | State |
|---|---|---|---|
| Authoring | DMML Surface: the world as commits, the rules as machines | `world/`, `machines/` | built |
| Checks | parse, declared predicates, guard literals, the depth rule, every transition fires | dmml-hs binaries, `CheckDepth.hs`, `run.py` | built |
| Deploy | `export-world`: `machines.json` in DMML's own JSON machine shape, `world.json` as materialized facts | `dmml-hs/app/ExportWorld.hs` | built |
| Runtime | interpreter for the locked set: guards, effects, retracts, the gate, spawn, graft; machines made at runtime kept as facts | `engine/dmml.mjs` | built |
| Planner | intents to firings: routes along legal ways, opening seals, every beast putting together what it can, the Burning turning | `run.py` (Python, prototype) | prototype |
| Start logs | the spine's firings cut at every beat, each held to what dmml-hs fired and replayed on a new game before it's written | `engine/starts.mjs` | built |
| Inspector | any run replayed in the browser by the runtime, checked against dmml-hs; the world, the firing, who knows what and the machines at each tick | `engine/inspector.html`, `engine/inspector.py` | built |
| Renderer | three.js built from the export: the Library, with an N64 look; the runtime inside it, firing on every change of place, the log as the save | jason-edelman.org `greenstone/3d/` | first slice |
| Voice | a small model voicing a beast's knowings | | later |

**The runtime is small on purpose.** About 320 lines, no parser, no machine
authoring, no dependencies. Facts sit in an in-memory map of
(subject, predicate) to its live values.

**Deploying is proven, not trusted.** Every machine's JSON is read back through
dmml-hs's own `machineFromJson` and must equal the machine parsed from its
source; any difference stops the export. Tested by breaking the encoder (it
dropped every transition's `to`): the export refused and wrote nothing.

## How it's held honest

- **Against the design.** The world map's explorer
  (`reference/explorer-spine.json`, its own `spine()` run under node) says
  which places the page can reach at each of 16 beats, what has burnt and where
  the crews stand. DMML must agree at each beat. All 16 match.
- **Against dmml-hs, firing by firing.** `run.py` records every firing it asks
  dmml-hs for: 2,914 across six trails, 819 fired and 2,095 refused. The
  JavaScript runtime replays them from the deployed world. It must reach the
  same outcome each time and the same world at the end. It does: zero
  mismatches.
- **Against dmml-hs, rule by rule.** `engine/semantics.py` has 13 cases built
  to exercise one core rule each: value merging, unbound parameters, var
  anchors, ambiguous and valued retracts, negated guards and the gate, the gate
  ignoring parameter guards, chained retracts, literal values, unresolved
  effects, fan-out over live values, spawning and missing templates, grafting
  (the union, lineage names from the pool, and every way a graft is refused),
  and the gate covering spawned machines. dmml-hs is the oracle, including the
  reason for each refusal, and `check-citations` runs on every case.
- **Against itself, by mutation.** I broke the runtime 17 ways, one at a time.
  The checks caught every break: rule order, `from -> to`, value merging,
  unbound parameters, var anchors, walking literals, ambiguity, the gate,
  parameter guards in the gate, chained retracts, missing templates; then
  decoding the oldest value instead of the newest, decoding a machine with no
  states, grafting from a locked machine, grafting by replacing instead of
  joining, leaving spawned machines out of the gate, and effects out of order.
  The union graft then got 11 of its own: no dedupe, the scion overwriting a
  same-named move, the pool not advancing, the lineage word ignored, the
  name-taken check dropped, two grafts allowed, no seeded state, state seeded
  from the scion, the scion's states dropped, lineage facts left out, parents
  only from facts. All caught. (Two of the first 17 were about the retired
  copy-graft.)

**The lesson that made the semantics suite.** At first the runtime agreed with
dmml-hs on all 1,206 Greenstone firings. Yet breaking its value merging, or its
reading of an unbound parameter, changed nothing on the trails: Greenstone
never does either. Agreement on one game's trails proves agreement only on what
that game happens to do. The fix was cases that do it on purpose. The
end-world comparison also had to become a multiset: a set comparison hides a
fact held twice.

## What may be new here (provisional)

- **The state is a fact graph with provenance, not a heap of objects.** Every
  change is a cited commit, so replay, history and "how did it get there?" come
  free. The log is the save file.
- **The rules are data, shared across runtimes.** The same locked machines run
  in the Haskell reference and the JavaScript runtime, and they're checked
  against each other. A machine made at runtime, by spawning or grafting, is
  facts in the world in both, so the log holds it too.
- **A world can be verified before it ships.** Reachability beat by beat, the
  depth rule, every transition fires: these are checks on the world, not
  playtests.
- **Knowledge is first class and distributed.** Who knows what, and from whom,
  is state. Characters act on what they know, which is how the folk can be the
  other players: a companion who saw you fall carries the story home.
- **Design questions surface as failed or surprising checks.** The culvert
  reachable before the mattock showed up by translating the explorer's graph
  and comparing.

## Honest limits

- **Guards can't count or compare.** Counts become states: Mercy's `n0` to `n8`,
  with lasting facts at two, three and eight. Quantities that gate behaviour
  become qualitative: a satchel is holding or empty, and the count lives in the
  game.
- **One value per (subject, predicate) per commit.** Many-to-many relations get
  reified: the question is the edge, the knowing is the edge. So far that has
  been the right shape.
- **A spawned machine costs 54 commits of machine facts in dmml-hs** (about 100
  facts). The runtime holds the same facts in one place and decodes the machine
  from them when it fires.
- **The prototype planner is slow, the runtime isn't.** `run.py` re-parses the
  whole world for every call, about a minute for a trail set. The JavaScript
  runtime is in memory.
- **A var anchor scans every subject.** That's fine at 1,300 facts; it will want
  an index at scale.

## Findings, in order (2026-11-30)

1. **Questions as edges.** DMML's one value per key forced the lore's graph into
   reified questions, and that turned out to be where the depth rule lives.
2. **Knowing as edges.** The first lore build kept "known" on the fact, which is
   a global flag. Jason's "no command center" made it per beast.
3. **The gate refused cyclical time.** A pond guarding on winter kept the sky
   from turning. Jason: consuming is for exactly this. The gate now checks only
   negated guards.
4. **That opened a hole in backward inference.** It read only the present, so
   after a consumption it would imply the consumed fact back. It now reads the
   log (`retroconsistencyInHistory`). Double consumption is now caught
   (`check-citations`).
5. **CI had been red since at least September.** The cause was a stale cabal
   trust root, then gold linker and JDK gaps. It's green again.
6. **The design translated faithfully on the first comparison** (16 of 16
   beats), and surfaced the culvert question.
7. **The JavaScript runtime matched on the first run.** The mutation testing
   showed that the match proved less than it seemed, until the semantics suite.
8. **Graft was broken in both runtimes** (Jason asked: "Does evolution - read,
   graft, craft, and consume - work comprehensively?"). Read, craft (minting a
   node, spawning a machine) and consume were covered. Graft wasn't, and nothing
   had ever fired one.
   - dmml-hs decodes a graft's source from the world's facts. A machine that
     exists only as a locked file has none, so it decoded as an empty machine,
     wrote that onto the target, and the next call couldn't parse it. Now
     `decodeMachine` refuses a machine with no states, and the graft is refused.
   - The JavaScript runtime had no graft. It has one now, and keeps spawned and
     grafted machines as facts, like dmml-hs (`encodeMachine` mirrors
     `DMML.MachineFacts` fact for fact; conformance compares those facts too).
   - Grafting twice onto one node gives the union of both sources.
   - `fire-transition` can now fire a machine by its node, decoded from the
     world, so a spawned acorn fires the way it lives: as facts.
9. **The gate has to see machines made at runtime.** A spawned egg whose guard
   forbids cracking must stop the fox cracking it. The runtime's gate first
   scanned only the locked machines; a case now holds it to dmml-hs.
10. **Graft became a function, and a union (2026-12-01).** Jason answered the
    three questions finding 8 left:
    - "Grafted machines should be named by their lineage, pulling tokens from
      a shared pool, in a way that's guaranteed to be unique. Numbers are ok."
    - "Graft should combine machines, not just make copies? It's a function."
    - "the game is scripted, no need for graft!" Greenstone doesn't graft;
      this is DMML core.
    - On union versus product: "Grafts get interesting as union types. A hawk
      can't sneak and a fox can't fly, but a hawk-fox can sneak and fly."

    So `graft $a with $b` (the rootstock, then the scion) now makes a new
    machine and leaves both parents alone.
    - **Parents are values.** A parent can be a locked machine or one that
      lives as facts.
    - **The union.** The rootstock gives the life: its states, its
      transitions, and its current state for the child to start in. The scion
      adds its moves. States with the same name are one state.
    - **Name collisions.** A scion transition that's the same move as the
      rootstock's is kept once. One that differs is renamed by lineage
      (`settle` becomes `settleFox`).
    - **The name.** The child is named `<rootstock word><Scion word>/<N>`
      (`hawkFox/1`; a grafted parent lends its own lineage word, so
      `hawkFoxOwl/3`).
    - **The pool.** N comes from the pool fact `pool/graft next N`, which the
      graft consumes and advances. That's DMML's first arithmetic in an
      effect.
    - **Lineage is facts:** `rootstock` and `scion`.

    **Uniqueness is DMML's own rule.** A fact is consumed once, so two grafts
    can't draw one number: `check-citations` now runs on every rule case, and
    a hand-made double draw comes back CONSUMED TWICE. A drawn name that's
    somehow already live is refused, never reused. Two grafts in one firing
    are refused too, because they would read the same pool.

    **The finding inside it.** Union works through shared state names. Hawk
    and fox both have `resting`, so the hawk-fox can fly, settle and then
    sneak. The owl shares no state with them, so a hawk-fox-owl carries the
    owl's `hunt` and can never reach it. The case shows both. Whether parents
    meant to be grafted should share a vocabulary of states is open.

    The `graft` case covers all of this; 11 mutations of the JavaScript graft
    were all caught, and the old copy-graft form is retired.
11. **Straight dormancy, and prophecy (2026-12-01).** Jason: "One thing that's
    interesting to consider is a partial graft, where not every submachine
    takes; but then we're getting into heredity." Then: "Let's take straight
    dormancy, no need for chance. Lets us do prophecies."
    - **A graft takes only what the child can reach.** The rootstock's own
      moves always take. Every other move takes when it has no `from`, or its
      `from` is a state the rootstock has or a taken move leads to. This
      repeats until nothing new takes. It's the horticulture rule: a scion
      takes where it meets compatible stock.
    - **What can't connect sleeps.** The child holds the rest through
      `hasDormantState` and `hasDormantTransition`, encoded like any machine.
      Firing, guards and the gate read only `hasState` and `hasTransition`, so
      a sleeping move is inert by construction: firing it is `not-declared`.
    - **Sleeping moves are inherited** from both parents, and a later graft
      can wake them. In the case, the owl's `hunt` sleeps in `hawkFoxOwl/3`.
      It wakes in `hawkFoxOwlJay/6` because the jay brings `alight` (resting
      to perched), and also in `jayHawkFoxOwl/7`, where the jay is the
      rootstock. `owlFox/5` carries the fox's `sneak` and `settle` asleep.
    - **Prophecy.** Nothing is random, so what would wake each sleeping move
      is known now. A move wakes when a graft brings a way into its state, or
      into any sleeping state that leads there by sleeping moves. The
      inspector's machines panel shows each grafted machine's lineage and each
      sleeping move with its prophecy, e.g. "sleeping: hunt · wakes when a
      graft brings a way into perched".
    - **Checks:** 9 mutations of the dormancy logic, all caught, and both
      runtimes agree on all 27 of the case's firings.
    - **Limit:** reachability reads `from -> to`. A move that changes state
      only through explicit effects, with no `from`, counts as always taking.

## The game runs on it (2026-12-01)

Jason: "Honestly I'm imagining N64, my golden era." Then, choosing to put the runtime inside the game before the
fighting: "That's the core of it: an evolving game world, not a perfect script."

12. **The facts drew the first 3D place.** The slice at jason-edelman.org `greenstone/3d/` lays the Library out
    from `out/deploy/world.json`:
    - The lattice gives the walls and the neighbours.
    - `place/tower` is I4, above, and `place/stacks` is H4, below.
    - Each `way/library/*` gets a gate on the side facing its place.
    - **The rules changed the design.** `way/library/tower needs tool/rope`, so the stair breaks and the rope is the
      way up. `way/library/stacks needs tool/lantern`, so the stacks are dark.
13. **Then the runtime went inside the game.** `dmml.mjs` is vendored unchanged, and every change of place is a
    `custom/walking` firing: the gates, the rope, the stacks, the vault to the ash bridge.
    - If the machines refuse, she stays where she was and is told why. One example: "There's no way from the North
      Fields to the scar", because the scar is reached from the Rookery.
    - An act is offered only if a copy of the world would allow it.
    - **The log of firings is the save.** Reloading replays it onto the deployed world.
    - **A game begins from a log as well.** The default is the spine trail's 111 firings, as dmml-hs fired them, up
      to the hedge folk plaiting the rope. The status line (Mercy 3 of 8, the Burning: ash, autumn), the ash in the
      air and the trees' colour are read from the facts.
    - The JS runtime takes 0.29 ms a firing at about 1,300 facts on a server. It isn't measured on a phone yet.
14. **The build found a disagreement between the design's prose and its facts.** The prose says "The ash bridge at K4
    joins the Library's east gate to the foot of Tithe Hill". The facts route the east gate into the Holloway (free),
    and reach the ash bridge from the Holloway only with the hazel pole (`way/holloway/ashbridge needs tool/pole`),
    which the design's tool table backs ("Hazel pole ... holloway ruts"). The game follows the facts. A question for
    Jason.

15. **The prose is the source of truth, and DMML finds where it disagrees with itself (2026-12-01).** Jason: "We're
    still hand authoring facts and machines so the prose should be our source of truth for now. What DMML does
    really well is detect inconsistencies!"
    - **The disagreement.** Finding 14's mismatch turned out to be the prose against itself: the design's Places line
      against its own tool table and the world map, which the facts had followed.
    - **The experiment.** Taking the Places line literally (adding `way/library/ashbridge`, free) made the reach
      check flag beats 0-3: five places opened from the first minute. It was reverted.
    - **Jason's call.** "The buzzard. Maybe some pole puzzles on the other side so skill gets you across but not
      deep."
    - **The fix, in order.** The prose came first, then the map explorer (v8), then its reference (regenerated by its
      own `spine()`), then the facts:
      - `way/library/ashbridge` is free.
      - `way/ashbridge/hillfoot` is passable only once `captain/buzzard`'s `beaten` asserts it.
      - `way/hillfoot/hill` needs the pole.
    - **DMML caught one more.** The margin trail went from the coppice straight up Tithe Hill. It now drives the
      Buzzard off first and leaves its piece where it falls, so the margin's Mercy count is unchanged.
    - **All checks pass.** 16 of 16 beats match the new explorer, every transition fires, and the JavaScript runtime
      and dmml-hs agree everywhere.

16. **Tally's crews set the fires, and their reasons are guards (2026-12-01).** Jason: "Its progression should not
    be linear and aligned with the cardinal directions. It should expand via Tally's gangs. They're the ones setting
    the fires, right? DMML would be a great way to model what they burn - and why."
    - **The prose first.** The map had already said Tally burns, and the design doc's column rule ("moves west a
      column per phase") contradicted it. The design now has the crews' rule, and the map explorer (v9) runs it.
    - **The rule.** Fire goes where a crew walks. A phase sets what Tally dares (`reason/arrears`,
      `reason/denial`, `reason/siege` each get `dared`), not where it burns. A beaten foreman's ground stops paying
      (each captain's `beaten` now asserts `$place arrears`). The nearest crew walks there by road and burns it, or
      what's round it. At Embers a crew burns the east hedge road, which used to be a bare retract in the phase
      machine. At Red sky the crews burn what stands at the Library's gates.
    - **`custom/burning`.** There's one transition per reason, and the guards are the reasons: `answer`,
      `answerRound`, `settle`, `deny` and `besiege`, plus `prowl`, the crews' walk. Every burn commit cites the facts
      that allowed it, so the log is a ledger of what burnt and why.
      - `prowl` is stricter than walking, through two negated guards on parameters (the gate exempts those):
        `not $way opensWith seal` (never a gap the commons cut) and `not $there keptFrom kind/crew` (never into the
        Library).
    - **The runner picks, DMML decides.** As with the page's routes, the runner picks the job (nearest crew, nearest
      job) and the road, and DMML decides each step and each burn. The explorer runs the same rule. `reach N` now
      also compares the burnt places, where each crew stands and whether the road has burnt.
    - **The check caught the runner.** At Embers, Tally dared two things at once, and the runner's reading of the
      snapshot turns a two-valued fact into "?". So the denial never happened, and `reach 13` flagged it: the crew
      stood at the culvert, not the carr, and the road hadn't burnt. Each reason got its own single-valued fact, and
      all 16 beats match.
    - **What the roads imply, unwritten:**
      - Places reached only by the commons' crafts never burn: Heronsholme, the great pollard, the barrow halls, the
        barn loft.
      - The east hedge road is the crews' only road west, so burning it at Embers strands them on whichever side
        they're on.
      - The hill crew never moves, because every way off Tithe Hill wants a tool.
    - **Two orders, two fires.** A new trail, `hoard.trail`, takes the spine's road but holds Mercy's pieces until
      after the Rat King. Ash comes late and Tally answers four foremen in one turn. The fire crew ends its round at
      the mill and burns the road from the hedge side, and at Red sky it burns the Long Hedge and the North Fields.
      On the spine, the siege burns nothing. Without the hoard, `besiege` would never fire, and the runner counts a
      transition no trail fires as dead content.

17. **Seeded actors, and the multipolar world (2026-12-02).** Jason: "seed a random graph of NPCs so that the
    player isn't just memorizing a map of attitutdes"; "Crises should alter attitudes deterministically, but the
    seeded attitudes can be random. Each world should have a stored random seed for reproducibility"; "Runtime
    randomness belongs to combat"; "The multipolarity shakes out as Common<->Home/Tribe<->Tally".
    - **The seed is a fact.** `world/70-seeded.dmml` is written by the world map explorer's own `generate(seed)`
      (prose side, like the reference). It records `world/greenstone . seed`, and each crew member gets a motive
      (dominance, hunger, wages, kin), a people and a pole (`leans pole/tally`).
    - **Which motives move which way is data:** `motive/dominance followsStrength`, `motive/hunger takesBribes`,
      `motive/wages robs`, `motive/kin goesHome` (`world/66-actors.dmml`). A seed could vary these too.
    - **`custom/allegiance`.** One transition per crisis or move, guarded by the experience:
      - `followStrength`: the crew's boss is `beatenBy` you, which every captain's `beaten` now records.
      - `goHome`: your own crew burnt your people's place.
      - `takeBribe`: food offered where you stand. The member leaves the crew for the Library's table.
      - `rob`: the food is taken, once. `not $member sated` is a negated guard on a parameter, which the gate
        exempts.
      - The crises are deterministic. The runner tries them member by member after every intent and after each
        of Tally's jobs, and the explorer does the same.
    - **Crews act only while someone still leans Tally,** so defections change the fire. `reach N` now also
      compares every member's allegiance against the explorer.
    - **The world seed is 70,** chosen because on it every transition fires on some trail. On 155, Old Smoke's
      bullies desert before Red sky, so the hoard's siege never comes and `besiege` would go unfired.
    - **`trails/parley.trail`:** the first meal offered to the hill crew is robbed by its bully, and the second
      is taken by a hungry member, who goes to the table. The spine beats Hollowhorn first, and the bully follows
      the page out of the crew. That's a crew split.
    - **Across 3,000 seeds on the spine's one order of play,** the fire takes 2 shapes, but the crews end in 54
      different allegiance profiles and the ledger tells 93 different stories. Attitudes vary the social world far
      more than the fire, until the page acts socially (parley) or there are more crews. That's the next lever.

18. **Captains are axes, and the crews gather by compatibility (2026-12-02).** Jason: "we could make the captains
    themselves axes and give them some fixed personality traits: Gnaw could be hunger oriented, Chatterjack could be
    plunder oriented, the Rat King could be conformity oriented, Old Smoke could be revenge oriented, hardest to
    turn"; "Timing should be baked into the member's current attitude"; "the more defectors take shelter at the
    library the more you have to keep them fed".
    - **The horde.** The explorer's generator makes a horde of 12 to 16 from the seed. Each member weighs six axes:
      the four captains' axes, plus dominance and kin. It joins the captain whose axis it weighs most, and its
      motive is its strongest axis.
      - The captains' traits are facts (`captain/gnaw anchors motive/hunger`).
      - There are four crews now: Old Smoke's fire crew, Chatterjack's hill crew, Gnaw's mill crew and the Rat
        King's culvert crew. All of them take Tally's jobs.
    - **New in `custom/allegiance`:**
      - `followCrowd`: conformity leaves once any crewmate has; every departure records `leftCrew`. On the spine,
        the Rat King's bully follows the page and his two conformists go with it: "untied, they come home".
      - `watch`: the page's knowing of a member, needed before `lure` or `intimidate`.
      - `intimidate`: a watched dominance member whose boss isn't there. `not $boss at $place` is a negated guard on
        parameters, so the gate exempts it. DMML refuses it at the mill, with Gnaw standing there.
      - `eat`, `starve`, `desert`: the Library's larder (seeded) feeds the defectors at a rest. A starving defector
        who holds no knowing goes back to Tally's (`not told holder $member`). Being told something at the table is
        belonging.
    - **The runner's rule for a lure:** an unsated robber in the crew takes the food first. Splitting the crew comes
      before feeding it.
    - **A transition and its Back twin** (the same rule from the other end of a way) now count as one for the
      every-transition check, the way a seal's two ends already did.
    - **World seed 286,** chosen because on it every transition fires on some trail.
      - On the spine, Old Smoke's two revenge members don't turn when he falls.
      - His carr-born kin member goes home when the fire crew burns the Carr.
      - Gnaw's hungry crew outlives him and burns the Long Hedge and the North Fields at Red sky.
      - In `parley.trail` the page feeds three of them away at the mill, faces down Chatterjack's bully while he's
        at the granary, is robbed on the hill, and finds one bowl in the larder for three defectors.
    - **Across 3,000 seeds on the spine's one order of play:** 3 fire shapes, 2,369 allegiance profiles and 845
      ledger stories. With two crews the counts were 2, 54 and 93.

19. **Nine captains as axes, one kind of beast, and life paths (2026-12-02).** Jason gave the other five:
    - the Buzzard: opportunism ("goes wherever the getting is good")
    - Ninefold: dominance ("the biggest, baddest, scariest crew around")
    - Stillwater: anti-sociality ("You need super high empathy to get this one")
    - Brackwater: kin
    - Hollowhorn: "a blend of dominance and anti-sociality" who "eats them, because Hollowhorn is actually personally
      motivated by hunger"

    And: "we don't need to differentiate villagers and crew members except by appearance ... NPCs should also be able
    to experience failure based on the contradictions in their constitution."
    - **The constitution.** The horde is now 20 to 28. Each beast has its two strongest axes (`motive`, `also`), a
      people, toughness, and maybe a sibling. Ninefold takes only the tough; a beast refused goes to its next-best
      captain and keeps `rejectedBy captain/ninefold`. Hollowhorn draws by the average of two axes, and his own motive
      is a separate fact (`hungers`).
    - **New in `custom/allegiance`:**
      - `drift`: when the Buzzard falls, its opportunists go to Chatterjack's crew.
      - `devour`: each phase turn leaves a feast due (`feast/ash due`), and Hollowhorn, still standing, eats the first
        beast of his crew.
      - `grieve` and `grieveAlso`: a beast that weighs kin first or second, whose sibling was eaten, goes home. Two
        transitions, because DMML has no OR. The every-transition check counts an `Also` twin as one rule with its
        pair, as it does `Back` twins; on seed 25067 only `grieveAlso` fires.
    - **Seed 25067 tells Jason's example.** loft1 wasn't tough enough for Ninefold, so it joined Hollowhorn's crew,
      and Hollowhorn eats it at Ash. Its sibling in the Rat King's crew goes home with second thoughts, and the Rat
      King's conformists follow it out.
    - **What the rules now do that nobody wrote.** Crews live on the islands, so when Stillwater or Brackwater falls,
      his own crew burns Heronsholme or the great pollard. Brackwater's kin member then goes home in grief at what
      its crew did. The islands were fireproof only while no crew lived there.
    - **Variety across 3,000 seeds on the spine's order:** 10 fire shapes, 2,992 allegiance profiles, 1,928 ledger
      stories.
    - **Only 1 seed in 40,000** satisfies every hand-written trail at once. The next harness should check the rules
      across many seeds, not one seed against hand-picked trails.

20. **The canon path swaps the Rat King and Ninefold; soft locks first (2026-12-02).** Jason: "Yep, swap Rat King and
    Ninefold in the canon path but if the player feels bold and wants to take on Ninefold early we shouldn't stop
    them! Generally we should prefer soft locks."
    - **The order.** The explorer's gain order puts the Rat King sixth: his culvert opens freely from the Carr, and his
      piece makes three for the rope. Ninefold is tenth.
    - **Nothing about the world changed, only the order of the canon path.** The barrow halls still open with the
      pole and the lantern from beat 4, and the mattock now arrives late.
    - **The spine trail follows,** giving the Rat King's piece before the rope. The hoard trail is rebuilt from the
      spine the same way as before.
    - **The reference shifted:** the coracle comes at beat 6, so Heronsholme, the pollard and the Springhead open four
      beats sooner.
    - **On seed 25067** every rule still fires. The Rat King's crew is already gone when he falls: all of them left
      at Ash with the sibling Hollowhorn's feast made grieve.
    - **Sabotage via defectors and a scout/spy playthrough** are in the design as Jason's words and a proposal: a beast
      that leans Common while still in a crew, firing transitions there. Not built.

21. **The planner moves to JavaScript, and the harness checks the rules across many worlds (2026-12-02).** Jason: "What
    would change for the many-seed harness? Is this just a fixed point across the population? Seems like we might be
    ready to build!"
    - **The planner.** `engine/planner.mjs` is run.py's planning ported to JavaScript on `engine/dmml.mjs`: routes,
      seals, Tally's turn, the crises, the feasts, the moves, the revelations and the sweep.
      - On the canonical world it reproduces run.py's firing logs exactly: all five trails, firing for firing, with
        the sweep included.
      - run.py now runs this comparison every time, as it runs conformance for the runtime.
      - So one planner serves the trails, the harness and, next, the game.
    - **The explorer, vendored.** `reference/explorer.mjs` is the map's rules and generator, extracted verbatim, so the
      reference can be computed for any seed. Its generator's facts for seed 25067 equal `world/70-seeded.dmml`.
    - **Fixed points, at two scales:**
      - Within a world, the crises already run to a fixed point at every beat.
      - Across worlds, the checks split. Universal ones hold in every world: no trail stuck, all 16 beats agree with
        the explorer, every beast in exactly one place. Existential ones hold somewhere: every rule fires in some
        world.
      - The stopping rule is the population's fixed point: keep sampling until the set of behaviours seen (rules fired,
        kinds of life-path line) stops growing for `--quiet` seeds.
    - **The trails name no beast.** The parley trail's one named beast became Tamsin's `welcome` of the newest at the
      table, so every trail walks in any seeded world. On seed 25067 that changes who stays and who deserts, not
      whether.
    - **The first population run saturated after 242 seeds (16 minutes, about 4 seconds a world for five trails).**
      - Behaviour last grew at seed 92, then 150 seeds added nothing.
      - 106 transitions fired, every one in at least one world, with 21 kinds of life-path line.
      - Every one of the 242 worlds passed every universal check: no trail stuck, all 16 beats agreeing with the
        explorer, every beast in exactly one place.
      - The rarest rules are the life paths: grief at a sibling eaten first fired at seed 81 (kin first) and seed 92
        (kin second), conformity's cascade at seed 8, intimidation and desertion at seed 4.
      - Hand-picked trails needed the one seed in 40,000 that satisfied them all. The population finds every rule
        within 92.

22. **The world gets its ending (2026-12-25).** Tally, Chatterjack, the bell and the supper, and the things the rest of
    the 3D game needs: her first things, hearths, waking, sparing, the peoples and their recipes. The facts are in
    `world/67-table.dmml`; what the design doesn't say is `source/proposed`.
    - **The end.** `captain/chatterjack` drops Tally's ledger; `captain/tally` can only be beaten after him, and only
      once Mercy is whole. Neither leaves the Granary in arrears: it's what the arrears are paid to. `mercy/bell ring`
      makes `feast/supper` due.
    - **The supper** (`custom/supper`) is one transition for each way of coming: from a crew (`come`), from a crew
      after another (`comeAgain`), from home (`comeAlso`), following somebeast (`comeWith`), and beaten (`sit`). The
      peoples lean Home, so `comeAlso` brings them too. The planner's `table()` lists who is still to come, and none
      of them waits on another, so the game can fire them one at a time as they arrive. (Once she has rung, the crises
      stop. Otherwise the first of a crew to come would send its conformists after it, and their own `come` would be
      refused.) The red squirrel leans Home too: everybeast came.
    - **Giving is only for beasts who'd give.** `custom/giving give` refuses a captain on either side, and Mercy's
      pieces. Without that, the page could be "given" the billhook, a piece, the ledger or the grain by a captain still
      standing, who could then never be beaten, because his fall retracts what he holds; and one piece taken back
      from Delve could be counted home eight times. Tally is Chatterjack's boss in the facts (`bossedBy`), so one
      guard covers all ten. A people still apart teaches nothing (`keepsApart`, until `meet`).
    - **Sparing reaches the crew with no meter.** In the parley, a beast somebeast had told something belongs, and
      doesn't desert. `custom/sparing heed` uses the same rule: a member the captain's own axis drew holds a knowing
      of him when the page spares him, by being there or by hearing it at the Library. On the spared trail the larder
      runs out for two nights and nobeast leaves.
    - **A turned captain is answered by his own motive,** not by the one that draws his crew (design.md's table has
      both). Food answers hunger, so Gnaw and Hollowhorn; cordial, the Buzzard; rushes, Brackwater. The Rat King is
      untied (`untie`), which fires his conformists' own `followCrowd`. Nothing in the design answers Ninefold,
      Stillwater, Old Smoke, Chatterjack or Tally, so they can be spared and they still come to the supper.
    - **Waking is spent once.** `custom/waking wake` marks the fall it answers (`wokeAt`), so a fall isn't a free road
      to every kindled hearth.
    - **Four holes the ending opened, in both planners:**
      - An opportunist already in the hill crew, with Chatterjack beaten, drifts from the hill crew to the hill crew
        without end. Now nobeast drifts when there's nowhere better to go.
      - A beast has one last crew, and one that leaves twice had two. `comeAgain` covers coming to supper. A beast that
        drifted to the hill, was fed there, went hungry and deserted was worse: `table()` couldn't name its last crew, so
        it was refused at the supper and stayed Tally's for good. Now the planner fires `custom/allegiance forget` for
        the older crew as soon as there are two, and the hoard trail walks that road.
      - A second hungry night stopped the planner, because a beast can only start starving once.
      - With Tally beaten, a hungry beast could still desert back to him. Now it stays, and once Mercy is rung there's
        plenty.
    - **Start logs.** `node engine/starts.mjs --to <the game's data folder>` walks the spine and writes
      `spine-start.json` and `starts/beat0.json` to `beat16.json`, with the world and machines they belong to. Every log
      has to be a prefix of what dmml-hs fired, and a new game has to accept all of it. run.py runs it too, into
      `out/starts/`.
    - **180 other worlds:** all six trails, ending included, walk in every one of seeds 1 to 180 with no problem (run
      as three sets of 60). 130 transitions fired, every one in at least one world, with 31 kinds of life-path line. The
      rarest are still grief at a sibling eaten: seed 81 (kin first) and seed 92 (kin second).

23. **The second ring, and the way home (2026-12-25).** Her words are I CALL ALL TO SUPPER AND ALL TO SLEEP, and until
    now nothing in the world did the second half. Everything here is added: no name, parameter or fact a save uses has
    changed.
    - **`custom/lulling lull`** (who, bell, folk) needs Mercy rung, the page at the Library and the Sleepers' own name. It
      asserts `mercy/bell calledToSleep status/yes`, who rang it (`lulledBy`) and whom it was for (`calledBy`). It can't
      happen before the first ringing, and a second time is refused. It's what `fact/rangforsleep` says she was for, and
      it answers `q/wakingcall`, "Who used to call the Sleepers to sleep?" The game draws no conclusion from it in words.
    - **`custom/supper goHome`** (folk, place) puts a people back where they live once the supper is eaten. The facts
      say where (`place/hedge houses folk/hedge`), so none can be sent to another's. Before this only the hedge, the
      Carr and the hares had a free road home (`custom/walking`); the Sleepers and the Delvers would have stayed at the
      table for good.
    - **The inscription's words** are v1's again: they're cast "round Mercy's middle: I CALL ALL TO SUPPER AND ALL TO
      SLEEP." Nothing keys on that text. A save keeps no text, so an old one just reads the new words.
    - **Old saves replay.** The seventeen start logs, `spine-start`, and the whole log of a finished game played on the
      old data (287 firings) replay on the new world and machines with nothing refused, and the new ringing can be fired
      after them. `out/starts/` is byte for byte what it was.
    - **Checked:** run.py is green (every transition fired on at least one trail, conformance the same firing for
      firing, 2,960 of them). A short population run, 18 worlds, found no problem and fired 130 transitions; the two it
      missed are the grief at a sibling eaten, which finding 22 puts at seeds 81 and 92.

24. **Whoever is fed cooks (2026-12-25).** There were five dishes for six hungry beasts at the mill, and a dish once eaten
    was gone, so one could go unfed for good. `custom/allegiance cook` (member, food) lets a beast at the Library's table make
    again what it ate, and only what it ate. The parley trail does it the morning after the feeding (`cook page`), and run.py
    and the planner agree on it, firing for firing. A beast that was fed becomes somebeast who feeds.

25. **The stew answers hunger (2026-12-26).** Gnaw asked for a crust, the page stood there with a bowl of stew, and there was
    nothing to do about it: `food/stew1` was the one meal on the table that answered nobeast. It answers `motive/hunger` now,
    for Gnaw and for Hollowhorn. The cordial stays the Buzzard's alone: a gift given by `turn` doesn't come back, so if it
    answered hunger too he could be left with nothing in the world that turns him.
    - It's one fact in world/67-table.dmml and a seventh trail, **stew**. The planner's seeded worlds give the same answer to
      the stews past the first, and leave them out of the seeded count, so every seed draws the beasts it drew before.
    - A save keeps firings, not facts, so an old one gains the fact when it's opened. Four saves made by walking on the old
      data (beats 3, 9, 13 and 15) open with nothing refused, nothing lost, and that one fact more.
    - **Checked:** run.py is green, conformance the same firing for firing (3,267 of them), and 30 other worlds walk with no
      problem.

## Open

- **For Jason, from the ending:** which hearths exist besides the Library's; what answers the Buzzard and Brackwater;
  whether Hollowhorn, who eats his own crew, can be turned by food; whether the Rat King needs no gift; the four new
  recipe names (nettle pasty, elderflower cordial, and the crumble and broth named for the ember and kingfisher
  cordials) and who teaches each.
- **Meals once eaten** don't come back. Hearths that cook what the page knows are the game's, not yet the world's.

- **Skill across, and the Burning.** With the Buzzard beaten by skill alone, the foot of Tithe Hill also leads to the
  Burning (`way/hillfoot/burning`), which the explorer opens once smoke rises at phase one. Is that "not deep"
  enough, or should the Burning want more?
- **The crews' calls** (design.md, "Tally's crews set the fires"): a tithe road for the hill crew; whether the ash
  bridge burns; whether Red sky always reaches the Long Hedge; burnt brambles opening the culvert's mouth (a burn that
  opens a way).
- **The runner's snapshot reading** drops multi-valued facts to "?". It's fine while the runner reads only
  single-valued facts, but it's a trap (finding 16).
- **Many seeds: built** (finding 21). Next for it: policies as trails (a pacifist, a fighter, a hoarder, a spy) run
  across the population, and a faster snapshot so it can run thousands.
- **Villagers as the same beasts:** give the Library's folk constitutions, so the same crises move them, toward
  Tally or home.
- **The multipolar world, next** (design.md): every captain's retinue as a seeded crew; captains turned into
  companions; beaten and spared; loyalty that can fail; commoners defecting toward Tally or home; social sparring
  with the five verbs; seeding stands of trees and the crews' inner dynamics; a harness that runs the checks on
  many seeds.
- **Crews in the game.** The 3D slice runs the deployed machines but not yet Tally's turn. It needs the crews' pick in
  JavaScript, which is part of the planner.
- **The game's log back through dmml-hs.** Conformance runs dmml-hs's firings through the JS runtime. The reverse
  isn't done yet: running a game's log (the save) through dmml-hs and requiring the same world.
- **The runtime at scale.** Index the fact store (by predicate, by value), cache decoded machines, and measure on a
  phone at ten times today's world.

- **Prophecy beyond the inspector.** The waking rule is computable before
  anything ships. A checker could answer "what would wake this?" for any
  world. It could also answer the reverse: which existing machine, grafted
  in, fulfils a prophecy.

- **The planner in JavaScript:** routes, the knowing cascade, ambient machines.
  Conformance should run from intents, not just firings, so the browser can
  play a trail on its own.
- **The renderer:** three.js from `out/deploy`, the Library first; places from
  the lattice rows, ways as geometry, things where the facts put them.
- **Beats that travel:** "Tally learns you've found it" as knowing that reaches
  Tally, not the page's private sight. The crews now act on it (the denial burn),
  but Embers still turns on the page's sight.
- **Persistence:** the player's world as their log of commits; save and load as
  replay.
- **The voice:** a small model voicing a beast's knowings, with the lines in
  `world/` as the fallback.
- **Scale:** indexing the fact store, and measuring the runtime on a phone.
