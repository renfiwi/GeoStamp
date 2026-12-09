from dataclasses import dataclass
from datetime import datetime
from typing import Literal
from uuid import UUID

from pydantic import BaseModel

from .models import UTCDateTime

GAP_THRESHOLD_S = 60
PROCESSING_VERSION = 1


@dataclass(frozen=True)
class TrackPoint:
    longitude: float
    latitude: float
    measured_at: datetime
    distance_from_previous_m: float | None


class RouteMetrics(BaseModel):
    distance_m: float
    observed_duration_s: float
    average_speed_kmh: float | None


class SegmentProperties(RouteMetrics):
    started_at: UTCDateTime
    ended_at: UTCDateTime
    mode: Literal["unknown", "walking", "transport"] = "unknown"


class RouteSummary(RouteMetrics):
    elapsed_duration_s: float


class LineString(BaseModel):
    type: Literal["LineString"] = "LineString"
    coordinates: list[tuple[float, float]]


class RouteFeature(BaseModel):
    type: Literal["Feature"] = "Feature"
    geometry: LineString
    properties: SegmentProperties


class RouteGap(BaseModel):
    started_at: UTCDateTime
    ended_at: UTCDateTime
    duration_s: float


class ProcessedRoute(BaseModel):
    type: Literal["FeatureCollection"] = "FeatureCollection"
    walk_id: UUID
    processing_version: int = PROCESSING_VERSION
    features: list[RouteFeature]
    gaps: list[RouteGap]
    summary: RouteSummary


def average_speed_kmh(distance_m: float, duration_s: float) -> float | None:
    return 3.6 * distance_m / duration_s if duration_s > 0 else None


def make_feature(points: list[TrackPoint]) -> RouteFeature:
    start = points[0].measured_at
    end = points[-1].measured_at
    duration_s = (end - start).total_seconds()
    distance_m = sum(
        point.distance_from_previous_m
        for previous, point in zip(points, points[1:])
        if point.measured_at > previous.measured_at and point.distance_from_previous_m is not None
    )
    return RouteFeature(
        geometry=LineString(coordinates=[(point.longitude, point.latitude) for point in points]),
        properties=SegmentProperties(
            started_at=start,
            ended_at=end,
            distance_m=distance_m,
            observed_duration_s=duration_s,
            average_speed_kmh=average_speed_kmh(distance_m, duration_s),
        ),
    )


def build_route(
    walk_id: UUID, started_at: datetime, ended_at: datetime, points: list[TrackPoint]
) -> ProcessedRoute:
    """Split points ordered by measurement time and UUID by the database."""
    features: list[RouteFeature] = []
    gaps: list[RouteGap] = []
    segment: list[TrackPoint] = []
    for point in points:
        if segment:
            previous = segment[-1]
            duration_s = (point.measured_at - previous.measured_at).total_seconds()
            if duration_s > GAP_THRESHOLD_S:
                gaps.append(RouteGap(
                    started_at=previous.measured_at,
                    ended_at=point.measured_at,
                    duration_s=duration_s,
                ))
                if len(segment) >= 2:
                    features.append(make_feature(segment))
                segment = []
        segment.append(point)
    if len(segment) >= 2:
        features.append(make_feature(segment))

    distance_m = sum(feature.properties.distance_m for feature in features)
    observed_duration_s = sum(feature.properties.observed_duration_s for feature in features)
    return ProcessedRoute(
        walk_id=walk_id,
        features=features,
        gaps=gaps,
        summary=RouteSummary(
            distance_m=distance_m,
            elapsed_duration_s=(ended_at - started_at).total_seconds(),
            observed_duration_s=observed_duration_s,
            average_speed_kmh=average_speed_kmh(distance_m, observed_duration_s),
        ),
    )
