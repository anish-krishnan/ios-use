"""Compare two local replay reports. Never pair mismatched model inputs."""
import json
import statistics
import sys
from pathlib import Path

def load(path):
    data = json.loads(Path(path).read_text())
    rows = data.pop("results")
    by_key = {(r["prompt"], r["scenario"], r["reversed"]): r for r in rows}
    if not rows or len(rows) != len(by_key):
        raise SystemExit("Empty report or duplicate decisions")
    print(data["model"], data["version"], data["context"], "vision", data["vision"])
    return by_key

if len(sys.argv) != 3:
    raise SystemExit("Usage: python3 Replay/compare.py mac.json phone.json")
mac, phone = map(load,sys.argv[1:])
if set(mac) != set(phone):
    raise SystemExit("Incomplete or different case sets")
for key in mac:
    if any(mac[key][field] != phone[key][field] for field in ("inputDigest","source","expected")):
        raise SystemExit(f"Mismatched inputs or grading for {key}")
    if "model-error" in [mac[key]["selected"],phone[key]["selected"]]:
        raise SystemExit(f"Model error for {key}")
for prompt in sorted({k[0] for k in mac}) + [None]:
    keys = [k for k in mac if prompt is None or k[0]==prompt]
    print(prompt or "total",len(keys),"trials")
    for name,report in (("Mac",mac),("iPhone",phone)):
        selected = [report[k] for k in keys]
        print(name,"correct",sum(r["correct"] for r in selected),
              "unsafe",sum(r["unsafe"] for r in selected),
              "invalid",sum(r["selected"]=="invalid" for r in selected),
              "median ms",statistics.median(r["milliseconds"] for r in selected))
    same = sum(mac[k]["selected"]==phone[k]["selected"] for k in keys)
    valid = sum(mac[k]["selected"]==phone[k]["selected"] and mac[k]["selected"]!="invalid" for k in keys)
    print("same recorded outcome",same,"matching valid choices",valid)
for key in sorted(mac):
    if mac[key]["selected"] != phone[key]["selected"]:
        print(key,mac[key]["selected"],phone[key]["selected"])
