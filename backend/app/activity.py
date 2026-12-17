"""Align sensor intervals with GPS edges. All thresholds are provisional."""

import itertools
from bisect import bisect_right
from dataclasses import dataclass
from datetime import datetime
from typing import Literal

from .filtering import Coord, TrackPoint, distance, seconds

Mode = Literal["walking", "transport", "stopped", "unknown"]
Vehicle = Literal["automotive", "cycling", "scooter"]
STOP_RADIUS_M = 10
STOP_SECONDS = 20
MIN_SWITCH_S = 5


@dataclass(frozen=True)
class Event:
    started_at: datetime
    activity: str


@dataclass(frozen=True)
class Steps:
    started_at: datetime
    ended_at: datetime
    steps: int


class Sensors:
    def __init__(self, events, intervals):
        self.events = sorted(events, key=lambda e: e.started_at)
        self.times = [e.started_at for e in self.events]
        self.ranges = []
        self.total = None
        # Prefer the longest sample for the same start. Count only uncovered
        # time from a partially overlapping interval, using a uniform rate.
        total = 0.0
        for item in sorted(
            intervals, key=lambda i: (i.started_at, i.started_at - i.ended_at, -i.steps)
        ):
            start, end = item.started_at, item.ended_at
            left = max(start, self.ranges[-1][1]) if self.ranges else start
            if end <= left:
                continue
            rate = item.steps / (end - start).total_seconds()
            total += rate * (end - left).total_seconds()
            self.ranges.append((left, end, rate))
        self.starts = [r[0] for r in self.ranges]
        if self.ranges:
            self.total = round(total)

    def at(self, t):
        i = bisect_right(self.times, t) - 1
        activity = self.events[i].activity if i >= 0 else None
        j = bisect_right(self.starts, t) - 1
        rate = self.ranges[j][2] if j >= 0 and t < self.ranges[j][1] else None
        return activity, rate


@dataclass
class Edge:
    start: datetime
    end: datetime
    a: Coord
    b: Coord
    metres: float
    mode: Mode
    vehicle: Vehicle | None = None

    @property
    def duration(self):
        return (self.end - self.start).total_seconds()


def classify(speed, activity, rate):
    if activity in ("cycling", "automotive", "scooter") and speed >= 0.5:
        return "transport", activity
    if speed >= 4:
        return "transport", None
    if activity in ("walking", "running") or (rate is not None and rate >= 0.5):
        return "walking", None
    if 0.65 <= speed <= 2.2:
        return "walking", None
    return "unknown", None


def annotate(points: list[TrackPoint], sensors: Sensors) -> list[Edge]:
    edges = []
    can_stop = []
    for a, b in itertools.pairwise(points):
        dt = seconds(a, b)
        metres = b.distance_from_previous_m
        if metres is None:
            metres = distance(a.xy, b.xy)
        activity, rate = sensors.at(a.measured_at + (b.measured_at - a.measured_at) / 2)
        mode, vehicle = classify(metres / dt, activity, rate)
        # A walking approach can already be inside the stop radius.
        can_stop.append(
            not (
                activity in ("walking", "running")
                and rate is not None
                and rate >= 0.5
                and metres / dt >= 0.65
            )
        )
        edges.append(Edge(a.measured_at, b.measured_at, a.xy, b.xy, metres, mode, vehicle))

    # A stop needs sustained spatial evidence. A single slow fix is insufficient.
    i = 0
    while i < len(edges):
        j = i
        while (
            j < len(edges)
            and can_stop[j]
            and distance(points[i].xy, points[j + 1].xy) <= STOP_RADIUS_M
        ):
            j += 1
        if j - i < 2 or seconds(points[i], points[j]) < STOP_SECONDS:
            i += 1
            continue
        for edge in edges[i:j]:
            edge.mode, edge.vehicle, edge.metres = "stopped", None, 0
        i = j

    # Suppress brief islands, keeping real stops and segment endpoints.
    i = 1
    while i < len(edges) - 1:
        j = i + 1
        while j < len(edges) and edges[j].mode == edges[i].mode:
            j += 1
        before = edges[i - 1]
        if (
            j < len(edges)
            and before.mode == edges[j].mode
            and before.mode in ("walking", "transport")
            and edges[i].mode != "stopped"
            and (edges[j - 1].end - edges[i].start).total_seconds() < MIN_SWITCH_S
        ):
            for edge in edges[i:j]:
                edge.mode = before.mode
                edge.vehicle = before.vehicle if before.vehicle == edges[j].vehicle else None
        i = j
    return edges
