#!/usr/bin/env python3
"""DMML's core rules, case by case, with dmml-hs as the oracle.

The Greenstone trails only exercise what Greenstone happens to do. Breaking
the runtime's value merging, or its reading of an unbound parameter,
changed nothing on them. Each case here is a tiny world built to exercise
one rule on purpose, including the ways a firing can be refused.

For each case this fires every listed transition through fire-transition,
applies what fires, and records the outcome and, for a refusal, its reason.
It writes the case's deployed world (export-world) and end world to
out/semantics/<case>/. conformance.mjs then requires the JavaScript runtime
to reach the same outcomes, reasons and end world.

Usage, from dmml-hs/:  DMML_BIN=<dir> examples/greenstone/engine/semantics.py
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BIN = os.environ.get("DMML_BIN")
FIRE = os.path.join(BIN, "fire-transition") if BIN else "fire-transition"
EXPORT = os.path.join(BIN, "export-world") if BIN else "export-world"

REASONS = [
    ("guards do not currently hold", "blocked"),
    ("no such transition declared", "not-declared"),
    ("did not resolve", "unresolved"),
    ("has no live fact to retract", "no-such-fact"),
    ("more than one live alternative", "ambiguous"),
    ("template is not among the known machines", "no-template"),
    ("would break the following currently-held guard", "consistency"),
    ("could not be decoded from the snapshot", "machine-decode"),
    ("openFile: does not exist", "no-machine"),
]

CASES = {
    "merge": (
        ["commit setup\n  declare relation at\n  hawk/one `at` perch/oak\n"],
        ["machine hawk/one\n  states\n    hunting\n\n  transition land(perch)\n    assert self `at` $perch\n"],
        [("hawk/one", "land", {"perch": "perch/oak"}), ("hawk/one", "land", {"perch": "perch/elm"})],
    ),
    "unbound-param": (
        ["commit setup\n  declare relation at\n  mouse/one `at` field/a\n  owl/one `state` perched\n"],
        ["machine owl/one\n  states\n    perched\n    hunting\n\n  transition stoop(prey)\n    perched -> hunting\n    guard $prey `at` field/a\n    retract perched\n    assert hunting\n"],
        [("owl/one", "stoop", {})],
    ),
    "var-anchor": (
        ["commit setup\n  declare relation at\n  owl/one `state` perched\n", "commit later\n  declare relation at\n  mouse/one `at` field/a\n"],
        ["machine owl/one\n  states\n    perched\n    hunting\n\n  transition stoop()\n    perched -> hunting\n    guard someone `at` field/a\n    retract perched\n    assert hunting\n"],
        [("owl/one", "stoop", {}), ("owl/one", "stoop", {})],
    ),
    "ambiguous-and-valued-retract": (
        ["commit setup\n  declare relation at\n  hawk/one `at` perch/oak\n",
         "commit setup2\n  declare relation at\n  hawk/one `at` perch/elm\n"],
        ["machine hawk/one\n  states\n    hunting\n\n  transition leaveAny()\n    retract self `at`\n\n  transition leave(perch)\n    retract self `at` $perch\n"],
        [("hawk/one", "leaveAny", {}), ("hawk/one", "leave", {"perch": "perch/oak"}), ("hawk/one", "leaveAny", {}), ("hawk/one", "leave", {"perch": "perch/oak"})],
    ),
    "negated-guard-and-gate": (
        ["commit setup\n  declare relation state\n  declare relation seen\n  actor/one `state` idle\n  watcher/one `state` idle\n"],
        ["machine actor/one\n  states\n    idle\n    done\n\n  transition oneShot()\n    idle -> done\n    guard not self `seen` marker/here\n    retract idle\n    assert done\n    assert self `seen` marker/here\n\n  transition mark()\n    assert self `seen` marker/here\n",
         "machine watcher/one\n  states\n    idle\n\n  transition ifUnseen(who)\n    guard not $who `seen` marker/here\n    assert self `noted` status/yes\n"],
        [("actor/one", "oneShot", {}), ("watcher/one", "ifUnseen", {"who": "actor/one"}), ("actor/one", "mark", {}), ("watcher/one", "ifUnseen", {"who": "actor/one"}), ("actor/one", "oneShot", {})],
    ),
    "gate-ignores-parameter-guards": (
        ["commit setup\n  declare relation state\n  actor/two `state` idle\n  watcher/two `state` idle\n"],
        ["machine actor/two\n  states\n    idle\n\n  transition mark()\n    assert self `seen` marker/here\n",
         "machine watcher/two\n  states\n    idle\n\n  transition ifUnseen(who)\n    guard not $who `seen` marker/here\n    assert self `noted` status/yes\n"],
        [("watcher/two", "ifUnseen", {"who": "actor/two"}), ("actor/two", "mark", {}), ("watcher/two", "ifUnseen", {"who": "actor/two"})],
    ),
    "chained-retract": (
        ["commit setup\n  declare relation witnessedBy\n  declare relation at\n  npc/keeper `witnessedBy` npc/keeper\n  npc/keeper `at` volcano/ashkar\n"],
        ["machine npc/keeper\n  states\n    watching\n\n  transition witness(eruption)\n    guard self `witnessedBy` self `at` $eruption\n    assert self `witnessedBy` $eruption\n    retract self `witnessedBy` self `at` $eruption\n"],
        [("npc/keeper", "witness", {"eruption": "volcano/ashkar"}), ("npc/keeper", "witness", {"eruption": "volcano/ashkar"})],
    ),
    "literals": (
        ["commit setup\n  declare attribute weight\n  stone/one . weight = 3\n  stone/one . name = \"a stone\"\n"],
        ["machine stone/one\n  states\n    resting\n\n  transition label()\n    assert self `name` \"the first stone\"\n    assert self `heavy` true\n    assert self `weight` 4\n\n  transition walkLiteral()\n    guard self `name` anything\n    assert self `walked` status/yes\n"],
        [("stone/one", "walkLiteral", {}), ("stone/one", "label", {}), ("stone/one", "walkLiteral", {})],
    ),
    "unresolved-and-undeclared": (
        ["commit setup\n  declare relation state\n  thing/one `state` idle\n"],
        ["machine thing/one\n  states\n    idle\n\n  transition mintFromVar()\n    assert self `points` somewhere\n\n  transition missingParam(x)\n    assert $x `seen` status/yes\n"],
        [("thing/one", "mintFromVar", {}), ("thing/one", "missingParam", {}), ("thing/one", "nope", {})],
    ),
    "fan-out-over-alternatives": (
        ["commit setup\n  declare relation at\n  mouse/one `at` field/a\n", "commit setup2\n  declare relation at\n  mouse/one `at` field/b\n",
         "commit setup3\n  declare relation state\n  owl/one `state` perched\n"],
        ["machine owl/one\n  states\n    perched\n    hunting\n\n  transition stoopB()\n    perched -> hunting\n    guard mouse/one `at` field/b\n    retract perched\n    assert hunting\n"],
        [("owl/one", "stoopB", {})],
    ),
    "graft": (
        ["commit setup\n  declare relation state\n  breeder/one `state` working\n"],
        ["machine template/a\n  states\n    idle\n    done\n\n  transition finishA()\n    idle -> done\n    retract idle\n    assert done\n", "machine template/b\n  states\n    idle\n    done\n\n  transition finishB()\n    idle -> done\n    retract idle\n    assert done\n", "machine template/a2\n  states\n    idle\n    other\n\n  transition finishA()\n    idle -> other\n    retract idle\n    assert other\n", "machine breeder/one\n  states\n    working\n\n  transition spawnFrom(x, template)\n    guard $template `isTemplate` status/yes\n    spawn $x from template/a\n    assert $x `state` idle\n\n  transition spawnA(x)\n    spawn $x from template/a\n    assert $x `state` idle\n\n  transition spawnB(x)\n    spawn $x from template/b\n    assert $x `state` idle\n\n  transition spawnA2(x)\n    spawn $x from template/a2\n    assert $x `state` idle\n\n  transition graftFrom(child, parent)\n    graft $child from $parent\n    assert $child `state` idle\n"],
        [("breeder/one", "graftFrom", {"child": "inst/locked", "parent": "template/a"}),
         ("breeder/one", "spawnA", {"x": "inst/a"}),
         ("breeder/one", "graftFrom", {"child": "inst/c", "parent": "inst/a"}),
         ("inst/c", "finishA", {}),
         ("breeder/one", "spawnB", {"x": "inst/b"}),
         ("breeder/one", "graftFrom", {"child": "inst/d", "parent": "inst/a"}),
         ("breeder/one", "graftFrom", {"child": "inst/d", "parent": "inst/b"}),
         ("inst/d", "finishA", {}),
         ("inst/d", "finishB", {}),
         ("breeder/one", "graftFrom", {"child": "inst/e", "parent": "inst/d"}),
         ("inst/e", "finishA", {}),
         ("breeder/one", "spawnA2", {"x": "inst/a2"}),
         ("breeder/one", "graftFrom", {"child": "inst/f", "parent": "inst/a"}),
         ("breeder/one", "graftFrom", {"child": "inst/f", "parent": "inst/a2"}),
         ("breeder/one", "graftFrom", {"child": "inst/g", "parent": "inst/f"})],
    ),
    "gate-covers-spawned-machines": (
        ["commit setup\n  declare relation state\n  nest/one `state` building\n  fox/one `state` prowling\n"],
        ["machine template/egg\n  states\n    whole\n    hatched\n\n  transition hatch()\n    whole -> hatched\n    guard not self `cracked` status/yes\n    retract whole\n    assert hatched\n",
         "machine nest/one\n  states\n    building\n\n  transition lay(egg)\n    spawn $egg from template/egg\n    assert $egg `state` whole\n",
         "machine fox/one\n  states\n    prowling\n\n  transition crack(egg)\n    assert $egg `cracked` status/yes\n"],
        [("nest/one", "lay", {"egg": "egg/one"}), ("fox/one", "crack", {"egg": "egg/two"}), ("fox/one", "crack", {"egg": "egg/one"}), ("egg/one", "hatch", {})],
    ),
    "spawn-and-missing-template": (
        ["commit setup\n  declare relation state\n  satchel/one `state` holding\n"],
        ["machine template/seed\n  states\n    seed\n    sprout\n\n  transition sprout()\n    seed -> sprout\n    retract seed\n    assert sprout\n",
         "machine satchel/one\n  states\n    holding\n\n  transition drop(acorn)\n    spawn $acorn from template/seed\n    assert $acorn `state` seed\n\n  transition dropWild(acorn)\n    spawn $acorn from template/nothing\n"],
        [("satchel/one", "dropWild", {"acorn": "seed/x"}), ("satchel/one", "drop", {"acorn": "seed/one"}), ("seed/one", "sprout", {}), ("seed/one", "sprout", {})],
    ),
}


def run(cmd, cwd=None):
    return subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)


def main():
    out_root = os.path.join(HERE, "out", "semantics")
    shutil.rmtree(out_root, ignore_errors=True)
    total = {}
    for name, (worlds, machines, firings) in CASES.items():
        work = tempfile.mkdtemp(prefix=f"dmml-sem-{name}-")
        mdir = tempfile.mkdtemp(prefix=f"dmml-sem-{name}-m-")
        commits = []
        for i, w in enumerate(worlds):
            fn = f"{i:03d}-world.dmml"
            open(os.path.join(work, fn), "w").write(w)
            commits.append(fn)
        mfiles = []
        for i, m in enumerate(machines):
            p = os.path.join(mdir, f"m{i}.dmml")
            open(p, "w").write(m)
            mfiles.append(p)
        out = os.path.join(out_root, name)
        os.makedirs(out)
        r = run([EXPORT, os.path.join(out, "start")] + [os.path.join(work, c) for c in commits] + mfiles)
        if r.returncode:
            sys.exit(f"{name}: export failed\n{r.stdout}{r.stderr}")
        log = []
        for mnode, t, params in firings:
            # A locked machine fires from its file; a spawned or grafted one
            # fires from the world's facts, by node (fire-transition decodes
            # it, as DMML.Fire.fireTransitionFromFacts does).
            mfile = next((p for p in mfiles if open(p).readline().split()[1] == mnode), mnode)
            cmd = [FIRE, mfile, t, "fires"] + sum([["--world", c] for c in commits], []) + \
                sum([["--machine", p] for p in mfiles], []) + \
                sum([["--param", f"{k}={v}"] for k, v in params.items()], [])
            r = run(cmd, cwd=work)
            entry = {"machine": mnode, "transition": t, "params": params, "fired": r.returncode == 0}
            if r.returncode:
                entry["reason"] = next((cls for msg, cls in REASONS if msg in r.stdout), "other: " + r.stdout.strip()[:120])
            else:
                text = r.stdout.split("\nmachine ", 1)[0]
                for b in ["commit " + b for b in re.split(r"(?m)^commit ", text) if b.strip()]:
                    fn = f"{len(commits):03d}-fired.dmml"
                    open(os.path.join(work, fn), "w").write(b)
                    commits.append(fn)
            log.append(entry)
            total[entry.get("reason", "fired")] = total.get(entry.get("reason", "fired"), 0) + 1
        with open(os.path.join(out, "firings.jsonl"), "w") as fh:
            fh.write("".join(json.dumps(e) + "\n" for e in log))
        end = tempfile.mkdtemp(prefix="dmml-sem-end-")
        r = run([EXPORT, end] + [os.path.join(work, c) for c in commits])
        if r.returncode:
            sys.exit(f"{name}: end export failed\n{r.stdout}{r.stderr}")
        shutil.move(os.path.join(end, "world.json"), os.path.join(out, "end-world.json"))
        print(f"  {name}: " + ", ".join(e.get("reason", "fired") for e in log))
        for d in (work, mdir, end):
            shutil.rmtree(d, ignore_errors=True)
    print("  outcomes: " + ", ".join(f"{k} {v}" for k, v in sorted(total.items())))


if __name__ == "__main__":
    main()
