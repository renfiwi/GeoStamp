from bisect import bisect_left, bisect_right
from dataclasses import replace
from datetime import datetime
from itertools import groupby, pairwise
from typing import Literal
from uuid import UUID

from pydantic import BaseModel

from .activity import Edge, Mode, Sensors, Vehicle, annotate
from .filtering import (
    GAP_THRESHOLD_S,
    Coord,
    TrackPoint,
    clean,
    distance,
    seconds,
    smooth,
)
from .models import UTCDateTime

PROCESSING_VERSION = 2


class Span(BaseModel):
    started_at: UTCDateTime
    ended_at: UTCDateTime


class RouteMetrics(BaseModel):
    distance_m: float
    observed_duration_s: float
    average_speed_kmh: float | None


class SegmentProperties(RouteMetrics, Span):
    mode: Mode
    transport_type: Vehicle | None


class RouteSummary(RouteMetrics):
    elapsed_duration_s: float
    missing_duration_s: float
    moving_duration_s: float
    moving_average_speed_kmh: float | None
    step_count: int | None
    stop_count: int
    by_mode: dict[Mode, RouteMetrics]


class LineString(BaseModel):
    type: Literal["LineString"] = "LineString"
    coordinates: list[Coord]


class RouteFeature(BaseModel):
    type: Literal["Feature"] = "Feature"
    geometry: LineString
    properties: SegmentProperties


class RouteGap(Span):
    duration_s: float
    reason: Literal["no_data", "timeout", "rejected_fix", "jump"]


class Stop(Span):
    duration_s: float
    coordinate: Coord


class Sample(Span):
    start_coordinate: Coord
    end_coordinate: Coord
    speed_kmh: float | None
    mode: Mode | None
    quality: Literal["raw", "rejected", "accepted", "smoothed"]


class Rejection(BaseModel):
    id: UUID | None
    measured_at: UTCDateTime
    coordinate: Coord
    reason: Literal["duplicate_time", "poor_accuracy", "spike"]


class ProcessedRoute(BaseModel):
    type: Literal["FeatureCollection"] = "FeatureCollection"
    walk_id: UUID
    processing_version: int = PROCESSING_VERSION
    features: list[RouteFeature]
    gaps: list[RouteGap]
    unobserved_bounds: list[RouteGap]
    summary: RouteSummary
    stops: list[Stop]
    rejected_points: list[Rejection]
    raw_timeline: list[Sample]
    timeline: list[Sample]


def speed(metres, duration):
    return 3.6 * metres / duration if duration > 0 else None


def metrics(edges):
    metres = sum(e.metres for e in edges)
    duration = sum(e.duration for e in edges)
    return RouteMetrics(
        distance_m=metres, observed_duration_s=duration, average_speed_kmh=speed(metres, duration)
    )


def raw_samples(points, rejected):
    for a, b in pairwise(points):
        dt = seconds(a, b)
        if dt > GAP_THRESHOLD_S:
            continue
        yield Sample(
            started_at=a.measured_at,
            ended_at=b.measured_at,
            start_coordinate=a.xy,
            end_coordinate=b.xy,
            speed_kmh=speed(distance(a.xy, b.xy), dt),
            mode=None,
            quality="rejected" if a in rejected or b in rejected else "raw",
        )


def feature(edges: list[Edge]):
    head, tail = edges[0], edges[-1]
    return RouteFeature(
        geometry=LineString(coordinates=[head.a] + [e.b for e in edges]),
        properties=SegmentProperties(
            **metrics(edges).model_dump(),
            started_at=head.start,
            ended_at=tail.end,
            mode=head.mode,
            transport_type=head.vehicle,
        ),
    )


def build_route(
    walk_id: UUID,
    started_at: datetime,
    ended_at: datetime,
    points: list[TrackPoint],
    events=(),
    intervals=(),
    *,
    kalman=True,
) -> ProcessedRoute:
    points = sorted(points, key=lambda p: (p.measured_at, str(p.id)))
    groups, rejected = clean(points)
    # PostGIS lag refers to the previous raw row. A duplicate may change that neighbour.
    if rejected:
        groups = [[replace(p, distance_from_previous_m=None) for p in group] for group in groups]
    rejected_times = sorted(p.measured_at for p in rejected)
    sensors = Sensors(events, intervals)
    gaps, features, stops, samples, all_edges = [], [], [], [], []
    cursor = started_at
    for index, group in enumerate(groups):
        start = group[0].measured_at
        if start > cursor:
            dt = (start - cursor).total_seconds()
            reason = "no_data"
            if index:
                if dt > GAP_THRESHOLD_S:
                    reason = "timeout"
                elif bisect_right(rejected_times, cursor) < bisect_left(rejected_times, start):
                    reason = "rejected_fix"
                else:
                    reason = "jump"
            gaps.append(RouteGap(started_at=cursor, ended_at=start, duration_s=dt, reason=reason))
        cursor = group[-1].measured_at
        filtered = kalman and len(group) >= 3
        edges = annotate(smooth(group) if filtered else group, sensors)
        all_edges.extend(edges)
        for e in edges:
            samples.append(
                Sample(
                    started_at=e.start,
                    ended_at=e.end,
                    start_coordinate=e.a,
                    end_coordinate=e.b,
                    speed_kmh=speed(e.metres, e.duration),
                    mode=e.mode,
                    quality="smoothed" if filtered else "accepted",
                )
            )
        for (mode, _), run in groupby(edges, key=lambda e: (e.mode, e.vehicle)):
            segment = feature(list(run))
            features.append(segment)
            if mode == "stopped":
                props = segment.properties
                coords = segment.geometry.coordinates
                stops.append(
                    Stop(
                        started_at=props.started_at,
                        ended_at=props.ended_at,
                        duration_s=props.observed_duration_s,
                        coordinate=coords[len(coords) // 2],
                    )
                )
    if cursor < ended_at:
        gaps.append(
            RouteGap(
                started_at=cursor,
                ended_at=ended_at,
                duration_s=(ended_at - cursor).total_seconds(),
                reason="no_data",
            )
        )

    by_mode = {
        mode: metrics([e for e in all_edges if e.mode == mode])
        for mode in ("walking", "transport", "stopped", "unknown")
    }
    moving = metrics([e for e in all_edges if e.mode in ("walking", "transport")])
    summary = RouteSummary(
        **metrics(all_edges).model_dump(),
        elapsed_duration_s=(ended_at - started_at).total_seconds(),
        missing_duration_s=sum(g.duration_s for g in gaps),
        moving_duration_s=moving.observed_duration_s,
        moving_average_speed_kmh=moving.average_speed_kmh,
        step_count=sensors.total,
        stop_count=len(stops),
        by_mode=by_mode,
    )
    return ProcessedRoute(
        walk_id=walk_id,
        features=features,
        gaps=[g for g in gaps if g.reason != "no_data"],
        unobserved_bounds=[g for g in gaps if g.reason == "no_data"],
        summary=summary,
        stops=stops,
        rejected_points=[
            Rejection(id=p.id, measured_at=p.measured_at, coordinate=p.xy, reason=reason)
            for p, reason in rejected.items()
        ],
        raw_timeline=list(raw_samples(points, rejected)),
        timeline=samples,
    )
