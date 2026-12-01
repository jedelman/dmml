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
        facts = {}
        for line in out.splitlines():
            m = re.match(r"  (\S+) \. (\S+) = (.*)$", line)
            if m:
                facts.setdefault((m.group(1), m.group(2)), []).append(m.group(3).strip('"'))
            elif "live alternatives" in line:
                k = re.match(r"  (\S+) \. (\S+) --", line)
                facts.setdefault((k.group(1), k.group(2)), []).append("?")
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
        """The Burning turns whenever its phase's beat has happened."""
        for t in ("toAsh", "toEmbers", "toRedSky"):
            if self.fire("fire/burning", t, {}, f"{t}-burning"):
                self.say(f"    the Burning turns: {t[2:]}")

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
            ref = set(REFERENCE["steps"][k]["reachable"])
            note = REFERENCE["steps"][k]["note"]
            if mine == ref:
                self.say(f"    reach {k} ({note}): {len(mine)} places, same as the explorer")
            else:
                self.say(f"    reach {k} ({note}): DIFFERS from the explorer. only DMML: {sorted(mine - ref)}; only explorer: {sorted(ref - mine)}")
            self.reached.append((k, mine == ref))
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
    never = [(machine_node(m), t) for m in MACHINES if "/ways/" not in m
             for t, _, _ in transitions(m) if (machine_node(m), t) not in fired]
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
    print("\n== The world inspector (out/inspector/)")
    print(run([sys.executable, os.path.join(HERE, "engine", "inspector.py")]).stdout.rstrip())
    shutil.rmtree(build)
    sys.exit(1 if never else 0)


if __name__ == "__main__":
    main()
