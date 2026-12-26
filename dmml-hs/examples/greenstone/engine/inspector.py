#!/usr/bin/env python3
"""Assemble the world inspector: out/inspector/ holds the page, the runtime and
one data file per run (the Greenstone trails and the semantics cases), from
what run.py and semantics.py wrote to out/. The page replays every run in the
browser with engine/dmml.mjs and checks itself against dmml-hs's end world."""
import json, os, shutil
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(HERE, "out")
DEST = os.path.join(OUT, "inspector")
load = lambda p: json.load(open(p))
jsonl = lambda p: [json.loads(l) for l in open(p) if l.strip()]

shutil.rmtree(DEST, ignore_errors=True)
os.makedirs(os.path.join(DEST, "data"))
shutil.copy(os.path.join(HERE, "engine", "inspector.html"), os.path.join(DEST, "index.html"))
shutil.copy(os.path.join(HERE, "engine", "dmml.mjs"), os.path.join(DEST, "dmml.js"))
json.dump({"world": load(os.path.join(OUT, "deploy", "world.json")), "machines": load(os.path.join(OUT, "deploy", "machines.json"))},
          open(os.path.join(DEST, "data", "deploy.json"), "w"), separators=(",", ":"))
index = []
for trail, title in [("spine", "Greenstone: the spine"), ("margin", "Greenstone: the margin"), ("fall", "Greenstone: a fall, told"), ("spared", "Greenstone: spared and turned")]:
    d = os.path.join(OUT, trail)
    run = {"start": "deploy", "firings": jsonl(os.path.join(d, "firings.jsonl")), "end": load(os.path.join(d, "end-world.json"))["facts"],
           "log": open(os.path.join(d, "walk.log")).read().splitlines()}
    json.dump(run, open(os.path.join(DEST, "data", f"{trail}.json"), "w"), separators=(",", ":"))
    index.append({"id": trail, "title": title, "file": f"data/{trail}.json"})
sem = os.path.join(OUT, "semantics")
for case in sorted(os.listdir(sem)):
    d = os.path.join(sem, case)
    run = {"start": {"world": load(os.path.join(d, "start", "world.json")), "machines": load(os.path.join(d, "start", "machines.json"))},
           "firings": jsonl(os.path.join(d, "firings.jsonl")), "end": load(os.path.join(d, "end-world.json"))["facts"]}
    json.dump(run, open(os.path.join(DEST, "data", f"case-{case}.json"), "w"), separators=(",", ":"))
    index.append({"id": f"case-{case}", "title": f"Rule case: {case.replace('-', ' ')}", "file": f"data/case-{case}.json"})
json.dump(index, open(os.path.join(DEST, "data", "index.json"), "w"), indent=0)
print(f"inspector: {len(index)} runs in {DEST}")
