"""Summarize measured phase spans without estimating unobserved timing."""
import argparse
import json
from datetime import datetime
from pathlib import Path


def summarize(events):
    spans = {}
    counts = {}
    for event in events:
        start, end = (datetime.fromisoformat(event[key]) for key in ("start", "end"))
        if start.utcoffset() is None or end.utcoffset() is None or end < start:
            raise ValueError(f"Invalid timestamps for {event['id']}")
        if event["id"] in spans:
            raise ValueError(f"Duplicate execution ID: {event['id']}")
        spans[event["id"]] = start, end
        kind = event["kind"]
        counts[kind] = counts.get(kind, 0) + 1
    ordered = sorted(spans.values())
    covered = 0.0
    edge = None
    for start, end in ordered:
        if edge is None or edge < start:
            edge = start
        covered += max(0.0, (end - edge).total_seconds())
        edge = max(edge, end)
    durations = {key: (end - start).total_seconds() for key, (start, end) in sorted(spans.items())}
    return {
        "executionCounts": counts,
        "durationSeconds": durations,
        "observedWindowSeconds": (max(spans.values(), key=lambda span: span[1])[1] - ordered[0][0]).total_seconds() if ordered else None,
        "coveredSeconds": covered,
        "overlappingExecutionSeconds": sum(durations.values()) - covered,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("events", type=Path)
    args = parser.parse_args()
    print(json.dumps(summarize(json.loads(args.events.read_bytes())), indent=2, sort_keys=True))
