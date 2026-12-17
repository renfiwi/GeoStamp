import hashlib
import json
from datetime import datetime, timezone
from typing import Annotated, Literal, Self
from uuid import UUID

from pydantic import (
    AfterValidator,
    AwareDatetime,
    BaseModel,
    BeforeValidator,
    ConfigDict,
    Field,
    FiniteFloat,
    model_validator,
)


def parse_iso_timestamp(value: object) -> datetime:
    if not isinstance(value, str) or "T" not in value:
        raise ValueError("Expected an ISO 8601 timestamp with a time zone")
    try:
        return datetime.fromisoformat(value)
    except ValueError as exc:
        raise ValueError("Expected an ISO 8601 timestamp with a time zone") from exc


def to_utc(value: datetime) -> datetime:
    try:
        return value.astimezone(timezone.utc)
    except OverflowError as exc:
        raise ValueError("Timestamp is out of UTC range") from exc


UTCDateTime = Annotated[AwareDatetime, AfterValidator(to_utc)]
Timestamp = Annotated[UTCDateTime, BeforeValidator(parse_iso_timestamp)]
Coordinate = Annotated[FiniteFloat, Field(strict=True)]
Count = Annotated[int, Field(strict=True, ge=0)]


class InputModel(BaseModel):
    model_config = ConfigDict(extra="forbid")


class GPSPoint(InputModel):
    id: UUID
    measured_at: Timestamp
    latitude: Annotated[Coordinate, Field(ge=-90, le=90)]
    longitude: Annotated[Coordinate, Field(ge=-180, le=180)]
    accuracy_m: Annotated[Coordinate, Field(ge=0)]


class MotionEvent(InputModel):
    id: UUID
    started_at: Timestamp
    activity: Literal["walking", "running", "cycling", "automotive", "scooter", "stationary", "unknown"]


class PedometerInterval(InputModel):
    id: UUID
    started_at: Timestamp
    ended_at: Timestamp
    steps: Annotated[Count, Field(le=2**63 - 1)]


class ExpectedCounts(InputModel):
    gps_points: Count
    motion_events: Count
    pedometer_intervals: Count


class WalkUpload(InputModel):
    walk_id: UUID
    started_at: Timestamp
    ended_at: Timestamp
    gps_points: list[GPSPoint]
    motion_events: list[MotionEvent]
    pedometer_intervals: list[PedometerInterval]
    expected_counts: ExpectedCounts

    @model_validator(mode="after")
    def validate_observations(self) -> Self:
        if self.ended_at < self.started_at:
            raise ValueError("ended_at must be at or after started_at")

        for field, expected in self.expected_counts.model_dump().items():
            records = getattr(self, field)
            if len(records) != expected or len({record.id for record in records}) != expected:
                raise ValueError(f"{field} must have {expected} records with unique IDs")

        if any(not self.started_at <= point.measured_at <= self.ended_at for point in self.gps_points):
            raise ValueError("GPS timestamps must be within the walk interval")
        if any(not self.started_at <= event.started_at <= self.ended_at for event in self.motion_events):
            raise ValueError("Motion timestamps must be within the walk interval")
        if any(
            not self.started_at <= interval.started_at <= interval.ended_at <= self.ended_at
            for interval in self.pedometer_intervals
        ):
            raise ValueError("Pedometer intervals must be ordered and within the walk interval")
        return self

    def payload_hash(self) -> str:
        payload = self.model_dump(mode="json")
        for field in payload["expected_counts"]:
            payload[field].sort(key=lambda record: record["id"])
        for point in payload["gps_points"]:
            for field in ("latitude", "longitude", "accuracy_m"):
                if point[field] == 0:
                    point[field] = 0.0
        canonical = json.dumps(payload, sort_keys=True, separators=(",", ":"), allow_nan=False)
        return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


class WalkReceipt(BaseModel):
    walk_id: UUID
