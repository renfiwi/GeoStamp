"""Deterministic synthetic measurements. No real locations or device identifiers."""

import json
from datetime import UTC, datetime, timedelta
from pathlib import Path
from uuid import UUID

root = Path(__file__).parent


def stamp(n):
    return (datetime(2026, 12, 17, 9, tzinfo=UTC) + timedelta(seconds=n)).isoformat()


def uid(n):
    return str(UUID(int=n))


def span(a, b):
    return {"started_at": stamp(a), "ended_at": stamp(b)}


def write(name, obj):
    (root / name).write_text(json.dumps(obj, indent=2) + "\n")


points = []
for t in range(0, 231, 5):
    if 120 < t < 190:
        continue
    x = min(t, 40) * 1.4 + min(max(t - 70, 0), 50) * 2.1 + (100 if t >= 190 else 0)
    y = max(t - 190, 0) * 8
    noise = [0, 1, -1, 0.5, -0.5][(t // 5) % 5]
    points.append(
        {
            "id": uid(1000 + t),
            "measured_at": stamp(t),
            "accuracy_m": 80 if t == 210 else 5,
            "latitude": 59.93 + (y + noise) / 111400,
            "longitude": 30.32 + (x + (800 if t == 20 else 0)) / 55900,
        }
    )
events = [
    {"id": uid(2000 + t), "started_at": stamp(t), "activity": activity}
    for t, activity in [(0, "walking"), (40, "stationary"), (70, "cycling"), (190, "automotive")]
]
steps = [dict(id=uid(3000), **span(0, 40), steps=58), dict(id=uid(3001), **span(40, 120), steps=0)]
write(
    "mixed.json",
    dict(
        walk_id=uid(901),
        **span(0, 230),
        gps_points=points,
        motion_events=events,
        pedometer_intervals=steps,
        expected_counts={
            "gps_points": len(points),
            "motion_events": len(events),
            "pedometer_intervals": len(steps),
        },
    ),
)
write(
    "labels.json",
    [
        dict(**span(a, b), mode=m)
        for a, b, m in [
            (0, 40, "walking"),
            (40, 70, "stopped"),
            (70, 120, "transport"),
            (190, 230, "transport"),
        ]
    ],
)
