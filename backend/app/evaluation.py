"""Offline evaluation on a WalkUpload JSON and independent UTC labels."""

import argparse
import itertools
import json
from datetime import datetime
from pathlib import Path
from statistics import mean
from uuid import UUID

from .activity import Event, Steps
from .filtering import TrackPoint, clean, distance, seconds, smooth
from .models import WalkUpload
from .trajectory import build_route


def interpolate(a, b, t):
    """Research only. Never feed an estimate back into observed time."""
    if not a.measured_at < t < b.measured_at or seconds(a, b) > 15:
        return None
    ratio = (t - a.measured_at).total_seconds() / seconds(a, b)
    delta = (b.longitude - a.longitude + 180) % 360 - 180
    return (
        (a.longitude + ratio * delta + 180) % 360 - 180,
        a.latitude + ratio * (b.latitude - a.latitude),
    )


def holdout(groups):
    errors = []
    for group in groups:
        for i in range(1, len(group) - 1, 3):
            p = group[i]
            estimate = interpolate(group[i - 1], group[i + 1], p.measured_at)
            if estimate:
                errors.append(distance(p.xy, estimate))
    return {
        "hidden_points": len(errors),
        "mean_error_m": mean(errors) if errors else None,
        "max_error_m": max(errors, default=None),
    }


def read_labels(labels, walk):
    previous = walk.started_at
    spans = []
    for label in labels:
        a, b = [datetime.fromisoformat(label[k]) for k in ("started_at", "ended_at")]
        if not previous <= a < b <= walk.ended_at or label["mode"] not in (
            "walking",
            "transport",
            "stopped",
        ):
            raise ValueError("Labels must be ordered, disjoint and inside the walk")
        spans.append((a, b, label["mode"]))
        previous = b
    if not spans:
        raise ValueError("No reference intervals")
    return spans


def compare(route, spans):
    modes = ("walking", "transport", "stopped")
    matrix = {m: dict.fromkeys((*modes, "unknown", "missing"), 0.0) for m in modes}
    for a, b, truth in spans:
        for s in route.timeline:
            dt = (min(b, s.ended_at) - max(a, s.started_at)).total_seconds()
            matrix[truth][s.mode] += max(dt, 0)
        for g in (*route.gaps, *route.unobserved_bounds):
            dt = (min(b, g.ended_at) - max(a, g.started_at)).total_seconds()
            matrix[truth]["missing"] += max(dt, 0)
    stops = []
    unmatched = list(route.stops)
    for a, b, truth in spans:
        if truth != "stopped":
            continue

        def overlap(stop, a=a, b=b):
            return (min(stop.ended_at, b) - max(stop.started_at, a)).total_seconds()

        match = max(unmatched, key=overlap, default=None)
        if match and overlap(match) > 0:
            unmatched.remove(match)
            stops.append(
                {
                    "start_delta_s": (match.started_at - a).total_seconds(),
                    "end_delta_s": (match.ended_at - b).total_seconds(),
                }
            )
        else:
            stops.append(None)
    return {
        "seconds_by_reference_and_prediction": matrix,
        "walking_as_transport_min": matrix["walking"]["transport"] / 60,
        "transport_as_walking_min": matrix["transport"]["walking"] / 60,
        "unknown_s": sum(row["unknown"] for row in matrix.values()),
        "missing_s": sum(row["missing"] for row in matrix.values()),
        "stop_errors": stops,
        "extra_stops": len(unmatched),
    }


def evaluate(walk, labels):
    spans = read_labels(labels, walk)
    points = [
        TrackPoint(p.longitude, p.latitude, p.measured_at, accuracy_m=p.accuracy_m, id=p.id)
        for p in walk.gps_points
    ]
    groups, rejected = clean(points)
    args = walk.walk_id, walk.started_at, walk.ended_at, points
    sensors = (
        [Event(e.started_at, e.activity) for e in walk.motion_events],
        [Steps(s.started_at, s.ended_at, s.steps) for s in walk.pedometer_intervals],
    )
    route = build_route(*args, *sensors)
    gps = build_route(*args)

    def geometry(sections):
        length = drift = 0
        for group in sections:
            for a, b in itertools.pairwise(group):
                d = distance(a.xy, b.xy)
                length += d
                if any(
                    mode == "stopped" and start <= a.measured_at and b.measured_at <= end
                    for start, end, mode in spans
                ):
                    drift += d
        return {"length_m": length, "drift_during_labelled_stops_m": drift}

    report = {
        "walk_id": str(walk.walk_id),
        "processing_version": route.processing_version,
        "rejections": len(rejected),
        "clean": geometry(groups),
        "kalman": geometry([smooth(g) for g in groups]),
        "interpolation": holdout(groups),
        "gps_only": compare(gps, spans),
        "gps_and_sensors": compare(route, spans),
    }
    return report, route


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--walk", type=Path)
    source.add_argument("--walk-id", type=UUID)
    parser.add_argument("labels", type=Path)
    parser.add_argument("--route", type=Path)
    args = parser.parse_args()
    if args.walk_id:
        from .database import load_observations, open_database

        with open_database() as conn:
            walk = load_observations(conn, args.walk_id)
    else:
        walk = WalkUpload.model_validate_json(args.walk.read_bytes())
    report, route = evaluate(walk, json.loads(args.labels.read_text()))
    if args.route:
        args.route.write_text(route.model_dump_json(indent=2) + "\n")
    print(json.dumps(report, indent=2))
