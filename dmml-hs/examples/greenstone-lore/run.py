#!/usr/bin/env python3
"""Greenstone lore: check the world, then walk each trail through it.

Every change in the world is a firing of a locked machine: seeing, telling,
walking, falling, a satchel dropping an acorn, a season turning, an acorn
sprouting. A trail (trails/*.trail) is only a list of intents: which
transition to try, with which beasts. Nothing is written by hand.

After every intent, each beast tries to put together what it knows: for every
revelation transition, if that beast holds every knowing the transition asks
for, the runner fires it through fire-transition, and DMML decides. The runner
reads the guards to know what to try; DMML evaluates every firing. At the end
of each trail, DMML is asked about every revelation the runner thinks still
can't fire, and must refuse each one, so the two readings can't drift apart.

Usage, from dmml-hs/:
  DMML_BIN=<dir with the dmml-hs binaries> examples/greenstone-lore/run.py
"""
import glob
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


VALIDATE, FIRE, RENDER, DECLARED, LITERALS, CITATIONS = (
    binary(b) for b in ["validate-commit", "fire-transition", "render-snapshot", "check-declared", "check-guard-literals", "check-citations"])

WORLD = sorted(glob.glob(os.path.join(HERE, "world", "*.dmml")))
MACHINES = sorted(glob.glob(os.path.join(HERE, "machines", "*", "*.dmml")))
SHORT = {"page": "player/page", "rue": "npc/rue", "tamsin": "npc/tamsin", "wend": "npc/wend", "wick": "npc/wick",
         "gnaw": "captain/gnaw", "squirrel": "squirrel/red1", "sky": "sky/greenstone", "satchel": "satchel/page"}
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
        self.knows, self.at = set(), {}
        for f in WORLD:
            self.add(open(f).read(), "world-" + re.sub(r"^\d+-", "", os.path.basename(f)[:-5]))
        for line in open(WORLD[-1]):
            m = re.match(r"  know/\w+/(\S+) `holder` (\S+)", line)
            if m:
                self.knows.add((m.group(2), m.group(1)))
        for f in WORLD:
            for line in open(f):
                m = re.match(r"  (\S+) `at` (\S+)", line)
                if m:
                    self.at[m.group(1)] = m.group(2)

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
        for f in self.machine_files():
            if machine_node(f) == mnode:
                return f
        sys.exit(f"no machine {mnode}")

    def fire(self, mnode, transition, params, label):
        cmd = [FIRE, self.find(mnode), transition, label.split("-")[0]]
        for c in self.commits():
            cmd += ["--world", c]
        for m in self.machine_files():
            cmd += ["--machine", m]
        for k, v in params.items():
            cmd += ["--param", f"{k}={v}"]
        r = run(cmd, cwd=self.work, check=False)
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
        template = machine_node(self.find(mnode))
        self.fired.add((template if not template.startswith("acorn/") else "template/oak", transition))
        return True

    def say(self, line):
        print(line)
        self.log.append(line)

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
            place = self.at[who]
            ok = self.fire("custom/seeing", "see", {"who": who, "place": place, "thing": thing, "seen": know(who, thing)}, f"see-{short(who)}")
            if not ok:
                sys.exit(f"{who} could not see {thing} from {place}")
            self.knows.add((who, thing))
            self.say(f"    {short(who)} sees {thing}")
        elif verb == "tell":
            teller, listener, thing = node(args[0]), node(args[1]), args[2]
            place = self.at[teller]
            ok = self.fire("custom/telling", "tell", {"teller": teller, "listener": listener, "place": place, "thing": thing,
                                                      "told": know(teller, thing), "heard": know(listener, thing)}, f"tell-{short(teller)}-{short(listener)}")
            if not ok:
                sys.exit(f"{teller} could not tell {listener} {thing}")
            self.knows.add((listener, thing))
            self.say(f"    {short(teller)} tells {short(listener)} {thing}")
        elif verb == "walk":
            who, there = node(args[0]), args[1]
            if not self.fire("custom/walking", "walk", {"who": who, "here": self.at[who], "there": there}, f"walk-{short(who)}"):
                sys.exit(f"{who} could not walk")
            self.at[who] = there
            self.say(f"    {short(who)} walks to {there}")
        elif verb == "fall":
            who, foe, lacked, event = node(args[0]), node(args[1]), args[2], args[3]
            if not self.fire("custom/falling", "fall", {"who": who, "place": self.at[who], "foe": foe, "lacked": lacked, "event": event}, f"fall-{short(who)}"):
                sys.exit(f"{who} could not fall")
            self.at[event] = self.at[who]
            self.say(f"    {short(who)} falls to {foe} at {self.at[who]} ({event}, lacked {lacked})")
        elif verb in ("fire", "refuse"):
            mnode, tname = node(args[0]), args[1]
            ps = dict(a.split("=", 1) for a in args[2:])
            ps = {k: node(v) for k, v in ps.items()}
            ok = self.fire(mnode, tname, ps, f"{tname}-{mnode.split('/')[-1]}")
            if verb == "fire" and not ok:
                sys.exit(f"{mnode} {tname} should have fired")
            if verb == "refuse" and ok:
                sys.exit(f"{mnode} {tname} should have been refused")
            if ok and "acorn" in ps:
                self.at[ps["acorn"]] = ps.get("place", "?")
            self.say(f"    {mnode} {tname} {'fires' if ok else 'is refused, as it should be'}")
        else:
            sys.exit(f"unknown intent: {line}")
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
    print("\n== Every transition, across all trails")
    never = [(machine_node(m), t) for m in MACHINES for t, _, _ in transitions(m) if (machine_node(m), t) not in fired]
    for mnode, t in never:
        print(f"  never fired: {mnode} {t}")
    if not never:
        print("  every transition fired on at least one trail")
    shutil.rmtree(build)
    sys.exit(1 if never else 0)


if __name__ == "__main__":
    main()
