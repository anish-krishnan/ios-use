"""Summarize fixed events from development runs. No log text is copied."""
import json
from pathlib import Path

events = {
    "lyft-skip": ["menu rechecked", "omitOptional"],
    "lyft-missing-origin": ["Lyft preview.ride.noPickup", "stable visual price"],
    "lyft-tenant": ["verified tenant"],
    "waymo-search": ["search sent"],
    "waymo-pickup": ["focusPickup"],
    "waymo-overlap": ["requestUnderCovered"],
    "waymo-quote": ["Waymo verified"],
    "waymo-stale": ["prior sent"],
    "uber-verified": ["Uber verified"],
}
records = list(Path(".build").glob("live-[0-9]*.txt"))
counts = {key: 0 for key in events}
for path in records:
    text = path.read_text(errors="replace")
    for key, markers in events.items():
        if all(marker in text for marker in markers):
            counts[key] += 1
print(json.dumps({"status_files":len(records), "files_with_markers":counts}, indent=2))
