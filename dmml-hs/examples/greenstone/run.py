#!/usr/bin/env python3
"""Greenstone: check the world, then walk each trail through it.

Every change in the world is a firing of a locked machine: seeing, telling,
walking a way, cutting a seal, taking a tool, beating a captain, bringing a
piece of Mercy home, the Burning turning a phase, a satchel dropping an
acorn, a season turning. A trail (trails/*.trail) is only a list of intents:
which transition to try, with which beasts. Nothing is written by hand.

This runner is the prototype engine. It reads the world from DMML's own
snapshot (render-snapshot) and decides what to try: a route along legal
ways, which walk variant a way needs, which seal to open on the way. DMML
decides every firing.

After every intent, Tally's crews take their turn: the nearest crew walks
by road to the nearest job its phase dares (a foreman's ground that stopped
paying, the road Tally means to deny, the Library's gates) and burns what the
job's transition allows. The runner picks the job and the route; DMML decides
every step and every burn, and its guards are the reasons (custom/burning).
The world map's explorer runs the same rule, and "reach N" compares what has
burnt and where the crews stand, as well as where the page can go.

The crews' members come from the world's seed (world/70-seeded.dmml, written by
the explorer's own generator). After every intent, and after each job of
Tally's turn, the runner tries the crises (custom/allegiance) for every member,
in order, to a fixpoint: a boss beaten, a crew burning a member's own people's
place, a crewmate gone. A crew acts only while a member still leans Tally.
"watch" gives the page knowing of each member of a crew; "lure" offers food
(an unsated robber in the crew takes it first, else the first watched hungry
member); "intimidate" works on a watched member whose boss is away; "rest"
feeds the defectors at the Library from its larder, and a starving one who
hasn't been told anything there goes back to Tally's. "cook" is the morning
after: whoever has eaten makes its dish again. When the page spares a
captain, the members his axis drew hold it (custom/sparing's heed), which
counts as belonging. "supper" brings everybeast to the table once Mercy rings.

After every intent, each beast tries to put together what it knows: for every
revelation transition, if that beast holds every knowing the transition asks
for, the runner fires it through fire-transition, and DMML decides. The runner
reads the guards to know what to try; DMML evaluates every firing. At the end
of each trail, DMML is asked about every revelation the runner thinks still
can't fire, and must refuse each one, so the two readings can't drift apart.

Usage, from dmml-hs/:
  DMML_BIN=<dir with the dmml-hs binaries> examples/greenstone/run.py
"""
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
HS = os.path.dirname(os.path.dirname(HERE))
BIN = os.environ.get("DMML_BIN")


def binary(name):
    if BIN:
        return os.path.join(BIN, name)
    return subprocess.run(["cabal", "list-bin", name], cwd=HS, capture_output=True, text=True, check=True).stdout.strip()


VALIDATE, FIRE, RENDER, DECLARED, LITERALS, CITATIONS, EXPORT = (
    binary(b) for b in ["validate-commit", "fire-transition", "render-snapshot", "check-declared", "check-guard-literals", "check-citations", "export-world"])

WORLD = sorted(glob.glob(os.path.join(HERE, "world", "*.dmml")))
MACHINES = sorted(glob.glob(os.path.join(HERE, "machines", "*", "*.dmml")))
SEAL_VERB = {"tool/billhook": "cut", "tool/mattock": "dig"}
SHORT = {"page": "player/page", "rue": "npc/rue", "tamsin": "npc/tamsin", "wend": "npc/wend", "wick": "npc/wick",
         "gnaw": "captain/gnaw", "squirrel": "squirrel/red1", "sky": "sky/greenstone", "satchel": "satchel/page",
         "bell": "mercy/bell", "burning": "fire/burning", "hedgefolk": "folk/hedge", "carrfolk": "folk/carr"}
REFERENCE = json.load(open(os.path.join(HERE, "reference", "explorer-spine.json")))
EXPLORER_PLACES = set().union(*[set(s["reachable"]) for s in REFERENCE["steps"]])
HOLDERS = ["player/page", "npc/rue", "npc/tamsin", "npc/wend", "npc/wick"]
CREWS = ["crew/edge", "crew/hill", "crew/mill", "crew/culvert", "crew/bridge", "crew/halls", "crew/holme", "crew/pollard", "crew/loft"]


def run(cmd, cwd=None, check=True):
    r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if check and r.returncode != 0:
        sys.exit(f"{' '.join(cmd[:2])} failed:\n{r.stdout}{r.stderr}")
    return r


def node(x):
    return SHORT.get(x, x)


def short(holder):
    return holder.split("/")[1]


def know(holder, thing):
    return f"know/{short(holder)}/{thing}"


def machine_node(path):
    return open(path).readline().split()[1]


def transitions(path):
    """[(name, [params], {param: literal its `of` hop names})] read from a machine file."""
    out, cur = [], None
    for line in open(path):
        m = re.match(r"  transition (\w+)\(([^)]*)\)", line)
        if m:
            cur = (m.group(1), [p.strip() for p in m.group(2).split(",") if p.strip()], {})
            out.append(cur)
            continue
        m = re.match(r"    guard \$(\w+) `of` (\S+)", line)
        if m and cur:
            cur[2][m.group(1)] = m.group(2)
    return out


def check_depth_binary(build):
    exe = os.path.join(build, "check-depth")
    run(["cabal", "exec", "-v0", "--", "ghc", "-v0", "-O0", "-package", "dmml-hs", "-outputdir", build, "-o", exe, os.path.join(HERE, "CheckDepth.hs")], cwd=HS)
    return exe


class Walk:
    def __init__(self, name, depth):
        self.name, self.depth = name, depth
        self.work = tempfile.mkdtemp(prefix=f"greenstone-{name}-")
        os.makedirs(os.path.join(self.work, "machines"))
        run(["git", "init", "-q"], cwd=self.work)
        self.n, self.log, self.spawned, self.fired = 0, [], {}, set()
        self.knows, self.reached, self.firings = set(), [], []
        for f in WORLD:
            self.add(open(f).read(), "world-" + re.sub(r"^\d+-", "", os.path.basename(f)[:-5]))
        for line in open(os.path.join(HERE, "world", "50-beasts.dmml")):
            m = re.match(r"  know/\w+/(\S+) `holder` (\S+)", line)
            if m:
                self.knows.add((m.group(2), m.group(1)))

    def snap(self):
        """The world as DMML materializes it: {(subject, predicate): [values]}."""
        out = run([RENDER] + self.commits(), cwd=self.work).stdout
        facts, k = {}, None
        self.several = {}  # what is behind each "?", oldest first
        for line in out.splitlines():
            m = re.match(r"  (\S+) \. (\S+) = (.*)$", line)
            if m:
                facts.setdefault((m.group(1), m.group(2)), []).append(m.group(3).strip('"'))
            elif "live alternatives" in line:
                k = re.match(r"  (\S+) \. (\S+) --", line)
                facts.setdefault((k.group(1), k.group(2)), []).append("?")
            elif k and line.startswith("    - "):
                self.several.setdefault((k.group(1), k.group(2)), []).append(line.split(" asserts ", 1)[1].strip('"'))
        return facts

    def at(self, who, facts=None):
        facts = facts or self.snap()
        v = facts.get((who, "at"), [])
        return v[0] if len(v) == 1 else None

    def usable(self, facts, who, way):
        """Can this beast use this way now (opening its seal if it must)?"""
        one = lambda p: (facts.get((way, p)) or [None])[0]
        held = lambda t: facts.get((t, "heldBy")) == [who]
        if one("passable") != "status/yes":
            if not (one("state") == "sealed" and one("opensWith") and held(one("opensWith"))):
                return False
        if one("free") == "status/yes":
            return True
        if one("needsKnowing"):
            return (who, one("needsKnowing")) in self.knows
        if one("needs") and not held(one("needs")):
            return False
        if one("needsAlso") and not held(one("needsAlso")):
            return False
        return bool(one("needs"))

    def ways(self, facts):
        return [s for (s, p), v in facts.items() if p == "a" and v == ["kind/way"]]

    def route(self, who, goal, facts):
        start = self.at(who, facts)
        prev, frontier = {start: None}, [start]
        while frontier:
            nxt = []
            for here in frontier:
                for w in self.ways(facts):
                    a, b = facts[(w, "from")][0], facts[(w, "to")][0]
                    for x, y in ((a, b), (b, a)):
                        if x == here and y not in prev and self.usable(facts, who, w):
                            prev[y] = (here, w)
                            nxt.append(y)
            frontier = nxt
        if goal not in prev:
            return None, set(prev)
        hops, cur = [], goal
        while prev[cur]:
            here, w = prev[cur]
            hops.append((here, cur, w))
            cur = here
        return list(reversed(hops)), set(prev)

    def add(self, text, label):
        name = f"{self.n:03d}-{label}.dmml"
        with open(os.path.join(self.work, name), "w") as fh:
            fh.write(text if text.endswith("\n") else text + "\n")
        run(["git", "add", name], cwd=self.work)
        run(["git", "-c", "commit.gpgsign=false", "commit", "-q", "-m", label], cwd=self.work)
        self.n += 1

    def commits(self):
        return sorted(f for f in os.listdir(self.work) if f.endswith(".dmml"))

    def machine_files(self):
        return MACHINES + list(self.spawned.values())

    def find(self, mnode):
        """A locked machine fires from its file; a spawned one from the
        world's facts, by node (fire-transition decodes it)."""
        for f in MACHINES:
            if machine_node(f) == mnode:
                return f
        if mnode in self.spawned:
            return mnode
        sys.exit(f"no machine {mnode}")

    def fire(self, mnode, transition, params, label):
        cmd = [FIRE, self.find(mnode), transition, label.split("-")[0]]
        for c in self.commits():
            cmd += ["--world", c]
        for m in MACHINES:
            cmd += ["--machine", m]
        for k, v in params.items():
            cmd += ["--param", f"{k}={v}"]
        r = run(cmd, cwd=self.work, check=False)
        self.firings.append({"machine": mnode, "transition": transition, "params": params, "fired": r.returncode == 0})
        if r.returncode != 0:
            if "guards do not currently hold" not in r.stdout:
                sys.exit(f"{mnode} {transition} refused for another reason:\n{r.stdout}{r.stderr}")
            return False
        out = r.stdout
        machine_text = None
        if "\nmachine " in out:
            out, machine_text = out.split("\nmachine ", 1)
            machine_text = "machine " + machine_text
        blocks = ["commit " + b for b in re.split(r"(?m)^commit ", out) if b.strip()]
        self.add(blocks[0], label)
        for b in blocks[1:]:
            self.add(b, label + "-machine")
        if machine_text:
            spawned = machine_node_text(machine_text)
            path = os.path.join(self.work, "machines", spawned.replace("/", "_") + ".dmml")
            with open(path, "w") as fh:
                fh.write(machine_text)
            self.spawned[spawned] = path
            self.say(f"    {spawned} spawned ({len(blocks) - 1} commits of machine facts)")
        self.fired.add((mnode if not mnode.startswith("acorn/") else "template/oak", transition))
        return True

    def say(self, line):
        print(line)
        self.log.append(line)

    def walk_hop(self, who, here, there, way, facts):
        one = lambda p: (facts.get((way, p)) or [None])[0]
        forward = facts[(way, "from")] == [here]
        if one("state") == "sealed":
            verb = SEAL_VERB[one("opensWith")] + ("" if forward else "Back")
            if not self.fire(way, verb, {"who": who, "here": here}, f"open-{way.split('/', 1)[1].replace('/', '')}"):
                sys.exit(f"{who} could not open {way}")
            self.say(f"    {short(who)} {SEAL_VERB[one('opensWith')]}s open {way}")
        base = "walk" + ("" if forward else "Back")
        ps = {"who": who, "here": here, "there": there, "way": way}
        if one("free") == "status/yes":
            name = base
        elif one("needsKnowing"):
            name = base + "Knowing"
            ps.update({"path": one("needsKnowing"), "known": know(who, one("needsKnowing"))})
        elif one("needsAlso"):
            name = base + "WithBoth"
            ps.update({"tool": one("needs"), "other": one("needsAlso")})
        else:
            name = base + "With"
            ps["tool"] = one("needs")
        if not self.fire("custom/walking", name, ps, f"walk-{short(who)}"):
            sys.exit(f"{who} could not walk {way} from {here} ({name})")

    def ambient(self):
        """The Burning turns whenever its phase's beat has happened, then the crews act."""
        for t in ("toAsh", "toEmbers", "toRedSky"):
            if self.fire("fire/burning", t, {}, f"{t}-burning"):
                self.say(f"    the Burning turns: {t[2:]}")
        self.feasts()
        self.crises()
        self.heeds()
        self.tally()

    def feasts(self):
        """Each phase turn leaves a feast due: a hungry captain still standing eats the first beast of his crew."""
        for feast in sorted(s for (s, p), v in self.snap().items() if p == "due" and v == ["status/yes"]):
            facts = self.snap()
            for captain in sorted(s for (s, p), v in facts.items() if p == "hungers" and v == ["status/yes"]):
                if facts.get((captain, "beaten")) == ["status/yes"]:
                    continue
                crew = next(s for (s, p), v in facts.items() if p == "bossedBy" and v == [captain])
                prey = sorted(s for (s, p), v in facts.items() if p == "memberOf" and v == [crew] and facts.get((s, "leans")) == ["pole/tally"])
                if prey:
                    if not self.fire("custom/allegiance", "devour", {"captain": captain, "member": prey[0], "crew": crew, "feast": feast}, f"devour-{prey[0].split('/')[1]}"):
                        sys.exit(f"{captain} should have eaten {prey[0]}")
                    self.say(f"    {captain} eats {prey[0]} of his own crew ({feast})")

    def last_crews(self):
        """A beast has one last crew. One that drifted to a second crew and left that too (lured, faced down,
        following the crowd) has two, so the older one is forgotten. Returns the world as it then stands."""
        facts = self.snap()
        left = {s: list(v) for (s, p), v in self.several.items() if p == "leftCrew"}
        for m in sorted(left):
            for before in left[m][:-1]:
                if not self.fire("custom/allegiance", "forget", {"member": m, "last": left[m][-1], "before": before}, f"forget-{m.split('/')[1]}"):
                    sys.exit(f"{m} should have forgotten {before}")
        return self.snap() if left else facts

    def crises(self):
        """Deterministic crises, member by member, to a fixpoint: a boss beaten, a member's people's place
        burnt by its own crew, a crewmate gone. None once Mercy is rung: everybeast is on its way to the table."""
        if self.snap().get(("mercy/bell", "rung")):
            return
        while True:
            facts = self.last_crews()
            fired = False
            for m in sorted(s for (s, p), v in facts.items() if p == "memberOf"):
                crew = (facts.get((m, "memberOf")) or [None])[0]
                if not crew or facts.get((m, "leans")) != ["pole/tally"]:
                    continue
                motive = facts[(m, "motive")][0]
                prop = lambda pr: facts.get((motive, pr)) == ["status/yes"]
                boss = facts[(crew, "bossedBy")][0]
                who = (facts.get((boss, "beatenBy")) or [None])[0]
                people = facts[(m, "kin")][0]
                homes = sorted(s for (s, p), v in facts.items() if p == "homeOf" and v == [people] and facts.get((s, "burntBy")) == [crew])
                gone = sorted(s for (s, p), v in facts.items() if p == "leftCrew" and v == [crew] and facts.get((s, "memberOf")) != [crew])  # and hasn't come back
                sib = (facts.get((m, "siblingOf")) or [None])[0]
                eater = (facts.get((sib, "eatenBy")) or [None])[0] if sib else None
                kinpred = "motive" if motive == "motive/kin" else "also" if facts.get((m, "also")) == ["motive/kin"] else None
                home = sorted(s for (s, p), v in facts.items() if p == "homeOf" and v == [people])
                if eater and kinpred:
                    t, ps, what = ("grieve" if kinpred == "motive" else "grieveAlso"), {"sibling": sib, "eater": eater, "people": people, "place": home[0]}, \
                        f"goes home to {home[0]} with second thoughts: {eater} ate its sibling {sib}"
                    if not self.fire("custom/allegiance", t, {"member": m, "crew": crew, **ps}, f"{t}-{m.split('/')[1]}"):
                        sys.exit(f"{m} should have fired {t}")
                    self.say(f"    {m} ({motive}) leaves {crew} and {what}")
                    fired = True
                    facts = self.last_crews()
                    continue
                if prop("followsStrength") and who:
                    t, ps, what = "followStrength", {"boss": boss, "who": who}, f"follows {who}: {boss} has fallen"
                elif prop("drifts") and who and boss != "captain/chatterjack":  # nowhere better to drift to
                    to = next(s for (s, p), v in facts.items() if p == "bossedBy" and v == ["captain/chatterjack"])
                    t, ps, what = "drift", {"boss": boss, "who": who, "to": to}, f"drifts to {to}, where the getting is good"
                elif prop("goesHome") and homes:
                    t, ps, what = "goHome", {"people": people, "place": homes[0]}, f"goes home to {homes[0]}: its own crew burnt it"
                elif prop("followsCrowd") and gone:
                    t, ps, what = "followCrowd", {"other": gone[0]}, f"leaves too, for the Library: {gone[0]} has gone"
                else:
                    continue
                if not self.fire("custom/allegiance", t, {"member": m, "crew": crew, "motive": motive, **ps}, f"{t}-{m.split('/')[1]}"):
                    sys.exit(f"{m} should have fired {t}")
                self.say(f"    {m} ({motive}) leaves {crew} and {what}")
                fired = True
                facts = self.last_crews()
            if not fired:
                return

    def heeds(self):
        """A spared captain's crew: a member drawn by his axis, who is there or hears it from the page, holds it.
        Holding anything told or seen is belonging, so it won't desert the Library's table later."""
        facts = self.snap()
        for captain in sorted(s for (s, p), v in facts.items() if p == "sparedBy"):
            who = facts[(captain, "sparedBy")][0]
            place = self.at(who, facts)
            for crew in sorted(s for (s, p), v in facts.items() if p == "bossedBy" and v == [captain]):
                for m in sorted(s for (s, p), v in facts.items() if p == "motive" and s.startswith("member/") and v == facts.get((captain, "anchors"))):
                    known = know(m, captain)
                    if facts.get((known, "holder")):
                        continue
                    if facts.get((m, "memberOf")) == [crew] and self.at(crew, facts) == place:
                        t, what = "heed", f"is there when {who} spares {captain}"
                    elif facts.get((m, "leftCrew")) == [crew] and facts.get((m, "leans")) == ["pole/common"] and self.at(m, facts) == place:
                        t, what = "heedAlso", f"hears from {who} that {captain} was spared"
                    else:
                        continue
                    if not self.fire("custom/sparing", t, {"member": m, "crew": crew, "captain": captain, "motive": facts[(m, "motive")][0],
                                                           "who": who, "place": place, "known": known}, f"{t}-{m.split('/')[1]}"):
                        sys.exit(f"{m} should have fired {t}")
                    self.say(f"    {m} {what}")

    def table(self):
        """Who is still to come to Mercy's supper, in order: the grain, the crews, those who went home and the
        peoples, those who follow the page, the captains, and last Tally's ledger, opened."""
        facts = self.snap()
        if facts.get(("mercy/bell", "rung")) != ["status/yes"]:
            return []
        one = lambda s, p: (facts.get((s, p)) or [None])[0]
        having = lambda p, v: sorted(s for (s, q), w in facts.items() if q == p and w == [v])
        out = []
        crew = next((c for c in ["crew/hill"] + CREWS if self.willing(facts, c)), "crew/hill")
        for g in having("at", "place/granary"):
            if one(g, "a") == "kind/food":
                out.append(("bring", {"crew": crew, "grain": g}, f"{crew} brings {one(g, 'name')} to the table, and asks nothing back"))
        for m in having("leans", "pole/tally"):
            if one(m, "memberOf"):
                left = {"left": one(m, "leftCrew")} if one(m, "leftCrew") else {}  # a beast has one last crew: it drifted here from another
                out.append(("comeAgain" if left else "come", {"member": m, "crew": one(m, "memberOf"), **left}, f"{m} leaves {one(m, 'memberOf')} and comes to the table"))
        for m in having("leans", "pole/home"):
            out.append(("comeAlso", {"member": m, "place": one(m, "at")}, f"{m} comes to the table from {one(m, 'at')}"))
        for m in having("leans", "pole/common"):
            if one(m, "follows") and not one(m, "at") and self.at(one(m, "follows"), facts) == "place/library":
                out.append(("comeWith", {"member": m, "who": one(m, "follows")}, f"{m} comes to the table with {one(m, 'follows')}"))
        for c in having("beaten", "status/yes"):
            if one(c, "leans") != "pole/common":
                out.append(("sit", {"captain": c}, f"{c} sits down to the table"))
        for b in having("keptBy", "captain/chatterjack"):
            if one(b, "at") == "place/library" and not one(b, "readBy") and one("captain/tally", "beaten"):
                out.append(("open", {"book": b}, f"everybeast reads {one(b, 'name')}"))
        return out

    def willing(self, facts, crew):
        return any(v == [crew] and facts.get((s, "leans")) == ["pole/tally"] for (s, p), v in facts.items() if p == "memberOf")

    def road(self, facts, way):
        """A way the crews can use: free, passable, and not a gap the commons cut."""
        one = lambda p: (facts.get((way, p)) or [None])[0]
        return one("free") == "status/yes" and one("passable") == "status/yes" and not facts.get((way, "opensWith"))

    def roads_from(self, facts, place):
        out = []
        for w in self.ways(facts):
            if self.road(facts, w):
                a, b = facts[(w, "from")][0], facts[(w, "to")][0]
                if a == place:
                    out.append((b, w, True))
                if b == place:
                    out.append((a, w, False))
        return sorted(out)

    def crew_reach(self, facts, start):
        """Road distance from a crew's place, never through a place kept from crews."""
        dist, prev, frontier = {start: 0}, {start: None}, [start]
        while frontier:
            nxt = []
            for here in frontier:
                for there, w, fwd in self.roads_from(facts, here):
                    if there not in dist and facts.get((there, "keptFrom")) != ["kind/crew"]:
                        dist[there], prev[there] = dist[here] + 1, (here, w, fwd)
                        nxt.append(there)
            frontier = nxt
        return dist, prev

    def burn(self, transition, crew, params, what):
        ps = {"crew": crew, **params}
        if not self.fire("custom/burning", transition, ps, f"{transition}-{crew.split('/')[1]}"):
            sys.exit(f"{crew} could not {transition} {params}")
        self.say(f"    {crew} {transition}: {what}")

    def tally(self):
        """Tally's turn: the nearest crew takes the nearest job, until no crew can reach one."""
        for _ in range(60):
            facts = self.snap()
            yes = lambda pred: sorted(s for (s, p), v in facts.items() if p == pred and v == ["status/yes"])
            dares = set(yes("dared"))
            jobs = []
            if "reason/arrears" in dares:
                jobs += [("arrears", [p], p) for p in yes("arrears")]
            if "reason/denial" in dares:
                jobs += [("denial", sorted([facts[(w, "from")][0], facts[(w, "to")][0]]), w) for w in yes("denied")]
            if "reason/siege" in dares and "place/library" in yes("besieged"):
                jobs += [("siege", [q], (q, w)) for q, w, _ in self.roads_from(facts, "place/library") if facts.get((q, "fuel"))]
            best = None
            for ci, crew in enumerate(CREWS):
                if not self.willing(facts, crew):
                    continue
                dist, prev = self.crew_reach(facts, self.at(crew, facts))
                for ji, (kind, ends, what) in enumerate(jobs):
                    for ti, t in enumerate(ends):
                        if t in dist and (best is None or (dist[t], ji, ci, ti) < best[0]):
                            best = ((dist[t], ji, ci, ti), kind, t, what, crew, prev)
            if best is None:
                return
            _, kind, t, what, crew, prev = best
            hops, cur = [], t
            while prev[cur]:
                here, w, fwd = prev[cur]
                hops.append((here, cur, w, fwd))
                cur = here
            for here, there, w, fwd in reversed(hops):
                if not self.fire("custom/burning", "prowl" if fwd else "prowlBack", {"crew": crew, "here": here, "there": there, "way": w}, f"prowl-{crew.split('/')[1]}"):
                    sys.exit(f"{crew} could not prowl {w}")
            if hops:
                self.say(f"    {crew} goes to {t} ({len(hops)} roads)")
            facts = self.snap()
            if kind == "arrears":
                fuel = facts.get((t, "fuel"))
                if fuel:
                    self.burn("answer", crew, {"place": t, "fuel": fuel[0]}, f"burns {t} ({fuel[0]}): it stopped paying")
                else:
                    for n, w, fwd in self.roads_from(facts, t):
                        fuel = facts.get((n, "fuel"))
                        if fuel:
                            self.burn("answerRound" if fwd else "answerRoundBack", crew, {"place": t, "near": n, "way": w, "fuel": fuel[0]},
                                      f"burns {n} ({fuel[0]}): {t} stopped paying")
                self.burn("settle", crew, {"place": t}, f"{t} is settled")
            elif kind == "denial":
                self.burn("deny" if facts[(what, "from")] == [t] else "denyBack", crew, {"here": t, "way": what}, f"burns {what}: Tally learned of the water")
            else:
                q, w = what
                self.burn("besiege", crew, {"place": q, "way": w, "fuel": facts[(q, "fuel")][0]}, f"burns {q} at the Library's gate")
            self.crises()
        sys.exit("the crews never settled")

    def think(self):
        """Every beast puts together whatever it now can."""
        facts = sorted(f for f in MACHINES if "/facts/" in f)
        while True:
            fired = False
            for h in HOLDERS:
                for f in facts:
                    fnode = machine_node(f)
                    if (h, fnode) in self.knows:
                        continue
                    for tname, params, needs in transitions(f):
                        if all((h, need) in self.knows for need in needs.values()):
                            ps = {"who": h, "known": know(h, fnode)}
                            ps.update({p: know(h, need) for p, need in needs.items()})
                            if not self.fire(fnode, tname, ps, f"learn-{short(h)}-{fnode.split('/')[1]}"):
                                sys.exit(f"runner thought {h} could fire {fnode} {tname}, DMML refused")
                            self.knows.add((h, fnode))
                            self.say(f"    {short(h)} puts together {fnode} ({tname})")
                            fired = True
                            break
            if not fired:
                return

    def sweep(self):
        """DMML must refuse every revelation the runner thinks can't fire."""
        checked = 0
        for h in HOLDERS:
            for f in sorted(f for f in MACHINES if "/facts/" in f):
                fnode = machine_node(f)
                if (h, fnode) in self.knows:
                    continue
                for tname, params, needs in transitions(f):
                    ps = {"who": h, "known": know(h, fnode)}
                    ps.update({p: know(h, need) for p, need in needs.items()})
                    cmd = [FIRE, f, tname, "check"] + sum([["--world", c] for c in self.commits()], []) + \
                        sum([["--param", f"{k}={v}"] for k, v in ps.items()], [])
                    r = run(cmd, cwd=self.work, check=False)
                    self.firings.append({"machine": fnode, "transition": tname, "params": ps, "fired": r.returncode == 0, "sweep": True})
                    if r.returncode == 0:
                        sys.exit(f"sweep: DMML would fire {fnode} {tname} for {h}, the runner thought not")
                    checked += 1
        return checked

    def act(self, line):
        w = line.split()
        verb, args = w[0], w[1:]
        if verb == "leg":
            self.say(f"  {' '.join(args)}")
            return
        if verb == "see":
            who, thing = node(args[0]), args[1]
            place = self.at(who)
            ok = self.fire("custom/seeing", "see", {"who": who, "place": place, "thing": thing, "seen": know(who, thing)}, f"see-{short(who)}")
            if not ok:
                sys.exit(f"{who} could not see {thing} from {place}")
            self.knows.add((who, thing))
            self.say(f"    {short(who)} sees {thing}")
        elif verb == "tell":
            teller, listener, thing = node(args[0]), node(args[1]), args[2]
            place = self.at(teller)
            ok = self.fire("custom/telling", "tell", {"teller": teller, "listener": listener, "place": place, "thing": thing,
                                                      "told": know(teller, thing), "heard": know(listener, thing)}, f"tell-{short(teller)}-{short(listener)}")
            if not ok:
                sys.exit(f"{teller} could not tell {listener} {thing}")
            self.knows.add((listener, thing))
            self.say(f"    {short(teller)} tells {short(listener)} {thing}")
        elif verb == "welcome":
            # The newest defector at the Library's table who holds no knowing is told something: belonging.
            teller, thing = args[0], args[1]
            facts = self.snap()
            holders = {v[0] for (s, p), v in facts.items() if p == "holder"}
            fresh = sorted(s for (s, p), v in facts.items() if p == "leans" and v == ["pole/common"] and facts.get((s, "at")) == ["place/library"] and s not in holders)
            if not fresh:
                self.say(f"    {short(node(teller))} finds nobeast at the table to welcome")
            else:
                self.act(f"tell {teller} {fresh[-1]} {thing}")
            return
        elif verb == "go":
            who, goal = node(args[0]), args[1]
            facts = self.snap()
            hops, _ = self.route(who, goal, facts)
            if hops is None:
                sys.exit(f"{who} has no legal route to {goal} from {self.at(who, facts)}")
            for here, there, way in hops:
                self.walk_hop(who, here, there, way, self.snap())
            self.say(f"    {short(who)} goes to {goal}" + (f" ({len(hops)} ways)" if len(hops) != 1 else ""))
        elif verb == "open":
            who, way = node(args[0]), args[1]
            facts = self.snap()
            here = self.at(who, facts)
            forward = facts[(way, "from")] == [here]
            tool = facts[(way, "opensWith")][0]
            if not self.fire(way, SEAL_VERB[tool] + ("" if forward else "Back"), {"who": who, "here": here}, f"open-{way.split('/', 1)[1].replace('/', '')}"):
                sys.exit(f"{who} could not open {way}")
            self.say(f"    {short(who)} {SEAL_VERB[tool]}s open {way}")
        elif verb == "take":
            who, thing = node(args[0]), args[1]
            if not self.fire("custom/taking", "take", {"who": who, "place": self.at(who), "thing": thing}, f"take-{short(who)}"):
                sys.exit(f"{who} could not take {thing}")
            self.say(f"    {short(who)} takes {thing}")
        elif verb == "defeat":
            who, foe = node(args[0]), node(args[1])
            foe = foe if "/" in foe else f"captain/{foe}"
            if not self.fire(foe, "beaten", {"who": who, "place": self.at(who)}, f"beat-{foe.split('/')[1]}"):
                sys.exit(f"{who} could not beat {foe}")
            self.say(f"    {short(who)} beats {foe}")
        elif verb == "give":
            who, piece = node(args[0]), args[1]
            for k in range(1, 9):
                if self.fire("mercy/bell", f"receive{k}", {"who": who, "piece": piece}, f"give-{piece.split('/')[1]}"):
                    self.say(f"    {short(who)} brings {piece} home: Mercy has {k} of 8")
                    break
            else:
                sys.exit(f"{who} could not bring {piece} home")
        elif verb in ("watch", "lure", "intimidate"):
            who, crew = node(args[0]), args[1]
            facts = self.snap()
            place = self.at(who, facts)
            members = sorted(s for (s, p), v in facts.items() if p == "memberOf" and v == [crew])
            seen = lambda m: know(who, m)
            watched = lambda m: facts.get((seen(m), "of")) == [m]
            motive = lambda m: facts[(m, "motive")][0]
            prop = lambda m, pr: facts.get((motive(m), pr)) == ["status/yes"]
            loyal = [m for m in members if facts.get((m, "leans")) == ["pole/tally"]]
            if verb == "watch":
                for m in members:
                    if not self.fire("custom/allegiance", "watch", {"who": who, "member": m, "crew": crew, "place": place, "seen": seen(m)}, f"watch-{m.split('/')[1]}"):
                        sys.exit(f"{who} could not watch {m}")
                    self.say(f"    {short(who)} watches {m}: it {facts[(m, 'tell')][0]}")
            elif verb == "lure":
                food = args[2]
                robber = next((m for m in loyal if prop(m, "robs") and facts.get((m, "sated")) != ["status/yes"]), None)
                hungry = next((m for m in loyal if prop(m, "takesBribes") and watched(m)), None)
                # nobeast there is hungry first and last, but one's hungry as well: it goes, and whoever only does what the next one does can follow it
                peckish = next((m for m in loyal if watched(m) and facts.get((facts.get((m, "also"), [None])[0], "takesBribes")) == ["status/yes"]), None)
                if robber:
                    if not self.fire("custom/allegiance", "rob", {"who": who, "member": robber, "crew": crew, "motive": motive(robber), "food": food, "place": place}, f"rob-{robber.split('/')[1]}"):
                        sys.exit(f"{robber} should have robbed {who}")
                    self.say(f"    {short(who)} offers {food} to {crew}; {robber} ({motive(robber)}) robs it and stays")
                elif hungry:
                    if not self.fire("custom/allegiance", "lure", {"who": who, "member": hungry, "crew": crew, "motive": motive(hungry), "food": food, "place": place, "seen": seen(hungry)}, f"lure-{hungry.split('/')[1]}"):
                        sys.exit(f"{hungry} should have taken {food}")
                    self.say(f"    {short(who)} offers {food} to {hungry} ({motive(hungry)}), who eats, leaves {crew} and goes to the Library's table")
                elif peckish:
                    also = facts[(peckish, "also")][0]
                    if not self.fire("custom/allegiance", "lureAlso", {"who": who, "member": peckish, "crew": crew, "motive": also, "food": food, "place": place, "seen": seen(peckish)}, f"lureAlso-{peckish.split('/')[1]}"):
                        sys.exit(f"{peckish} should have taken {food}")
                    self.say(f"    {short(who)} offers {food} to {peckish} ({also}), who eats, leaves {crew} and goes to the Library's table")
                else:
                    self.say(f"    {short(who)} offers {food} to {crew}, and nobeast it has watched will take it")
            else:
                target = next((m for m in loyal if prop(m, "intimidated") and watched(m)), None)
                if not target:
                    self.say(f"    {short(who)} finds nobeast in {crew} to intimidate")
                else:
                    people = facts[(target, "kin")][0]
                    home = sorted(s for (s, p), v in facts.items() if p == "homeOf" and v == [people])[0]
                    boss = facts[(crew, "bossedBy")][0]
                    ok = self.fire("custom/allegiance", "intimidate", {"who": who, "member": target, "crew": crew, "motive": motive(target), "boss": boss,
                                                                       "place": place, "seen": seen(target), "people": people, "home": home}, f"intimidate-{target.split('/')[1]}")
                    self.say(f"    {short(who)} squares up to {target} ({motive(target)}): " +
                             (f"it leaves {crew} and goes home to {home}" if ok else f"refused, {boss} is right here"))
        elif verb == "supper":
            for t, ps, what in self.table():
                if not self.fire("custom/supper", t, ps, f"{t}-{list(ps.values())[0].split('/')[1]}"):
                    sys.exit(f"custom/supper {t} {ps} should have fired")
                self.say(f"    {what}")
        elif verb == "cook":
            facts = self.snap()
            for food in sorted(s for (s, p), v in facts.items() if p == "isFood"):
                m = (facts.get((food, "eatenBy")) or [None])[0]
                if not m or facts.get((m, "at")) != ["place/library"] or facts.get((m, "leans")) != ["pole/common"]:
                    continue
                if not self.fire("custom/allegiance", "cook", {"member": m, "food": food}, f"cook-{food.split('/')[1]}"):
                    sys.exit(f"{m} could not cook {food}")
                self.say(f"    {m} cooks {food}, which it ate: it's on the Library's table again")
        elif verb == "rest" and self.snap().get(("mercy/bell", "rung")):
            self.say("    there's plenty: nobeast goes hungry at Mercy's table")
        elif verb == "rest":
            facts = self.snap()
            for m in sorted(s for (s, p), v in facts.items() if p == "leans" and v == ["pole/common"] and facts.get((s, "at")) == ["place/library"]):
                facts = self.snap()
                food = next((f for f in sorted(s for (s, p), v in facts.items() if p == "isFood") if facts.get((f, "at")) == ["place/library"]), None)
                if food:
                    if not self.fire("custom/allegiance", "eat", {"member": m, "food": food}, f"eat-{m.split('/')[1]}"):
                        sys.exit(f"{m} could not eat {food}")
                    self.say(f"    {m} eats {food} at the Library's table")
                    continue
                hungry = facts.get((m, "starving"))  # a second hungry night
                if not hungry and not self.fire("custom/allegiance", "starve", {"member": m}, f"starve-{m.split('/')[1]}"):
                    sys.exit(f"{m} could not starve")
                after = self.snap()
                holds = sorted(after[(s, "of")][0] for (s, p), v in after.items() if p == "holder" and v == [m])
                spared = next((x for x in holds if x.startswith("captain/")), None)
                if spared:
                    self.say(f"    {m} goes hungry, but stays: {spared} was spared, and it holds to that")
                elif holds:
                    self.say(f"    {m} goes hungry, but stays: it was told something at the Library and belongs")
                elif after.get(("captain/tally", "beaten")):
                    self.say(f"    {m} goes hungry, but stays: there's no Tally's to go back to")
                elif self.fire("custom/allegiance", "desert", {"member": m, "crew": "crew/hill"}, f"desert-{m.split('/')[1]}"):
                    self.say(f"    {m} goes hungry, grabs what it can and vanishes in the night, back to Tally's")
                else:
                    sys.exit(f"{m} should have deserted")
        elif verb == "fall":
            who, foe, lacked, event = node(args[0]), node(args[1]), args[2], args[3]
            place = self.at(who)
            if not self.fire("custom/falling", "fall", {"who": who, "place": place, "foe": foe, "lacked": lacked, "event": event}, f"fall-{short(who)}"):
                sys.exit(f"{who} could not fall")
            self.say(f"    {short(who)} falls to {foe} at {place} ({event}, lacked {lacked})")
        elif verb == "reach":
            k = int(args[0])
            facts = self.snap()
            _, seen = self.route("player/page", None, facts)
            mine = {p.split("/")[1] for p in seen} & EXPLORER_PLACES
            step = REFERENCE["steps"][k]
            ref = set(step["reachable"])
            note = step["note"]
            burnt = sorted(s.split("/")[1] for (s, p), v in facts.items() if p == "burnt" and v == ["status/yes"] and s.startswith("place/"))
            crews = {c.split("/")[1]: self.at(c, facts).split("/")[1] for c in CREWS}
            members = {s.split("/")[1]: "eaten" if facts.get((s, "eatenBy")) else (facts.get((s, "memberOf")) or facts[(s, "leans")])[0].split("/")[1]
                       for (s, p), v in facts.items() if p == "motive" and s.startswith("member/")}
            road = facts.get(("way/hedge/carr", "burnt")) == ["status/yes"]
            fire_ok = burnt == step["burnt"] and crews == step["crews"] and road == step["roadBurnt"] and members == step["members"]
            if mine == ref and fire_ok:
                self.say(f"    reach {k} ({note}): {len(mine)} places, {len(burnt)} burnt, crews at {crews['edge']} and {crews['hill']}, same as the explorer")
            else:
                self.say(f"    reach {k} ({note}): DIFFERS from the explorer. only DMML: {sorted(mine - ref)}; only explorer: {sorted(ref - mine)}; "
                         f"burnt {burnt} vs {step['burnt']}; crews {crews} vs {step['crews']}; road burnt {road} vs {step['roadBurnt']}; members {members} vs {step['members']}")
            self.reached.append((k, mine == ref and fire_ok))
            return
        elif verb in ("fire", "refuse"):
            mnode, tname = node(args[0]), args[1]
            ps = dict(a.split("=", 1) for a in args[2:])
            ps = {k: node(v) for k, v in ps.items()}
            ok = self.fire(mnode, tname, ps, f"{tname}-{mnode.split('/')[-1]}")
            if verb == "fire" and not ok:
                sys.exit(f"{mnode} {tname} should have fired")
            if verb == "refuse" and ok:
                sys.exit(f"{mnode} {tname} should have been refused")
            self.say(f"    {mnode} {tname} {'fires' if ok else 'is refused, as it should be'}")
        else:
            sys.exit(f"unknown intent: {line}")
        self.ambient()
        self.think()

    def finish(self):
        out = os.path.join(HERE, "out", self.name)
        shutil.rmtree(out, ignore_errors=True)
        os.makedirs(os.path.join(out, "machines"))
        hidden = 0
        for c in self.commits():
            if "-world-" in c:
                continue
            if c.endswith("-machine.dmml"):
                hidden += 1
                continue
            shutil.copy(os.path.join(self.work, c), out)
        for p in self.spawned.values():
            shutil.copy(p, os.path.join(out, "machines"))
        print(run([CITATIONS] + self.commits(), cwd=self.work).stdout.strip())
        with open(os.path.join(out, "snapshot.txt"), "w") as fh:
            fh.write(run([RENDER] + self.commits() + self.machine_files(), cwd=self.work).stdout)
        checked = self.sweep()
        self.say(f"  sweep: DMML refused all {checked} revelations the runner thought couldn't fire")
        self.say(f"  {hidden} commits of spawned machine facts are in the walk but not copied here (see snapshot.txt)")
        with open(os.path.join(out, "walk.log"), "w") as fh:
            fh.write("\n".join(self.log) + "\n")
        with open(os.path.join(out, "firings.jsonl"), "w") as fh:
            fh.write("".join(json.dumps(f) + "\n" for f in self.firings))
        end = tempfile.mkdtemp(prefix="greenstone-end-")
        run([EXPORT, end] + self.commits(), cwd=self.work)
        shutil.move(os.path.join(end, "world.json"), os.path.join(out, "end-world.json"))
        shutil.rmtree(end)
        r = run([self.depth] + self.commits() + self.machine_files(), cwd=self.work, check=False)
        with open(os.path.join(out, "depth.txt"), "w") as fh:
            fh.write(r.stdout)
        print("\n".join(r.stdout.splitlines()[:16]))
        if r.returncode != 0:
            print(r.stdout)
            sys.exit(f"depth check failed on the {self.name} trail")
        shutil.rmtree(self.work)
        return self.fired


def machine_node_text(text):
    return text.split()[1]


def main():
    print("== Checking the world")
    for f in WORLD:
        run([VALIDATE, f])
    print("validate-commit: every world commit parses")
    print(run([DECLARED] + WORLD).stdout.strip())
    print(run([LITERALS] + MACHINES).stdout.strip())
    print(run([EXPORT, os.path.join(HERE, "out", "deploy")] + WORLD + MACHINES).stdout.strip())
    build = tempfile.mkdtemp(prefix="greenstone-build-")
    depth = check_depth_binary(build)
    r = run([depth] + WORLD + MACHINES, check=False)
    print(r.stdout)
    if r.returncode != 0:
        sys.exit("depth check failed on the world")
    fired = set()
    for trail in sorted(glob.glob(os.path.join(HERE, "trails", "*.trail"))):
        name = os.path.basename(trail)[:-6]
        print(f"\n== Walking the {name} trail")
        w = Walk(name, depth)
        for line in open(trail):
            line = line.strip()
            if line and not line.startswith("#"):
                w.act(line)
        fired |= w.finish()
        if any(not ok for _, ok in w.reached):
            sys.exit(f"the {name} trail's reachability differs from the explorer")
    print("\n== Every transition, across all trails")
    # A seal's two transitions are alternatives (cut from either end), and
    # it opens once: one of them firing is the whole of what can happen.
    # A transition and its Back twin are the same rule read from the other end
    # of a way, like a seal's two ends: one of them firing covers both. Likewise
    # an Also twin: one rule split in two because DMML has no OR.
    twins = lambda t: {t[:-4]} if t.endswith(("Back", "Also")) else {t + "Back", t + "Also"}
    covered = lambda mn, t: (mn, t) in fired or any((mn, u) in fired for u in twins(t))
    never = [(machine_node(m), t) for m in MACHINES if "/ways/" not in m
             for t, _, _ in transitions(m) if not covered(machine_node(m), t)]
    never += [(machine_node(m), "cut or dig, from either end") for m in MACHINES if "/ways/" in m
              if not any((machine_node(m), t) in fired for t, _, _ in transitions(m))]
    for mnode, t in never:
        print(f"  never fired: {mnode} {t}")
    if not never:
        print("  every transition fired on at least one trail")
    print("\n== DMML's core rules, case by case (engine/semantics.py)")
    r = run([sys.executable, os.path.join(HERE, "engine", "semantics.py")], check=False)
    print(r.stdout.rstrip() + r.stderr.rstrip())
    if r.returncode != 0:
        never.append(("engine/semantics.py", "cases"))
    print("\n== The JavaScript runtime, held to every firing")
    r = run(["node", os.path.join(HERE, "engine", "conformance.mjs")], check=False)
    print(r.stdout.rstrip() + r.stderr.rstrip())
    if r.returncode != 0:
        never.append(("engine/dmml.mjs", "conformance"))
    print("\n== The JavaScript planner, held to this runner (engine/harness.mjs, canonical half)")
    r = run(["node", os.path.join(HERE, "engine", "harness.mjs"), "--seeds", "0"], cwd=HERE, check=False)
    print(r.stdout.rstrip() + r.stderr.rstrip())
    if r.returncode != 0:
        never.append(("engine/planner.mjs", "canonical"))
    print("\n== The start logs: the spine cut at every beat (engine/starts.mjs)")
    r = run(["node", os.path.join(HERE, "engine", "starts.mjs")], check=False)
    print(r.stdout.rstrip() + r.stderr.rstrip())
    if r.returncode != 0:
        never.append(("engine/starts.mjs", "starts"))
    print("\n== The world inspector (out/inspector/)")
    print(run([sys.executable, os.path.join(HERE, "engine", "inspector.py")]).stdout.rstrip())
    shutil.rmtree(build)
    sys.exit(1 if never else 0)


if __name__ == "__main__":
    main()
