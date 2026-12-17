"""Geometry and quality checks. Input observations are never mutated."""

import itertools
from dataclasses import dataclass, replace
from datetime import datetime
from math import cos, hypot, radians
from uuid import UUID

GAP_THRESHOLD_S = 60
MAX_ACCURACY_M = 50
MAX_SPEED_MPS = 70
ACCELERATION_SD = 1.5
Coord = tuple[float, float]


@dataclass(frozen=True)
class TrackPoint:
    longitude: float
    latitude: float
    measured_at: datetime
    distance_from_previous_m: float | None = None
    accuracy_m: float = 5
    id: UUID | None = None

    @property
    def xy(self) -> Coord:
        return self.longitude, self.latitude


def scales(latitude: float) -> Coord:
    # Metres per degree on WGS84, for local displacements.
    phi = radians(latitude)
    return (
        max(0.001, 111412.84 * cos(phi) - 93.5 * cos(3 * phi) + 0.118 * cos(5 * phi)),
        111132.92 - 559.82 * cos(2 * phi) + 1.175 * cos(4 * phi),
    )


def offset(a: Coord, b: Coord) -> Coord:
    sx, sy = scales((a[1] + b[1]) / 2)
    return ((b[0] - a[0] + 180) % 360 - 180) * sx, (b[1] - a[1]) * sy


def distance(a: Coord, b: Coord) -> float:
    return hypot(*offset(a, b))


def seconds(a: TrackPoint, b: TrackPoint) -> float:
    return (b.measured_at - a.measured_at).total_seconds()


def plausible(a: TrackPoint, b: TrackPoint) -> bool:
    limit = MAX_SPEED_MPS * seconds(a, b) + a.accuracy_m + b.accuracy_m
    return distance(a.xy, b.xy) <= limit


def clean(points: list[TrackPoint]):
    """Deterministic tie breaking. Never bridge a rejected stretch."""
    candidates = []
    rejected = {}
    for p in sorted(points, key=lambda p: (p.measured_at, p.accuracy_m, str(p.id))):
        if p.accuracy_m > MAX_ACCURACY_M:
            rejected[p] = "poor_accuracy"
        elif candidates and candidates[-1].measured_at == p.measured_at:
            rejected[p] = "duplicate_time"
        else:
            candidates.append(p)

    groups = []
    group = []
    for i, p in enumerate(candidates):
        if group:
            prev = group[-1]
            dt = seconds(prev, p)
            if dt > GAP_THRESHOLD_S or not plausible(prev, p):
                nxt = candidates[i + 1] if i + 1 < len(candidates) else None
                if (
                    dt <= GAP_THRESHOLD_S
                    and nxt
                    and seconds(prev, nxt) <= GAP_THRESHOLD_S
                    and plausible(prev, nxt)
                ):
                    rejected[p] = "spike"
                    continue
                groups.append(group)
                group = []
        group.append(p)
    if group:
        groups.append(group)

    # A rejected fix at a distinct time creates a hole, even if its neighbours are close.
    good_times = {p.measured_at for group in groups for p in group}
    holes = sorted({p.measured_at for p in rejected if p.measured_at not in good_times})
    result = []
    j = 0
    for group in groups:
        section = []
        for p in group:
            while j < len(holes) and holes[j] < p.measured_at:
                if section:
                    result.append(section)
                    section = []
                j += 1
            section.append(p)
        if section:
            result.append(section)
    return result, rejected


@dataclass
class Axis:
    """Constant velocity Kalman filter, symmetric 2x2 covariance."""

    x: float = 0
    v: float = 0
    xx: float = 25
    xv: float = 0
    vv: float = 100

    def update(self, z: float, dt: float, variance: float) -> float:
        q = ACCELERATION_SD**2
        a = self.xx + 2 * dt * self.xv + dt**2 * self.vv + q * dt**4 / 4
        b = self.xv + dt * self.vv + q * dt**3 / 2
        c = self.vv + q * dt**2
        self.x += dt * self.v
        residual = z - self.x
        k, g = a / (a + variance), b / (a + variance)
        self.x += k * residual
        self.v += g * residual
        self.xx, self.xv, self.vv = (1 - k) * a, (1 - k) * b, c - g * b
        return self.x


def smooth(group: list[TrackPoint]) -> list[TrackPoint]:
    if len(group) < 3:
        return group
    origin = group[0]
    sx, sy = scales(origin.latitude)
    axes = [Axis(xx=max(3, origin.accuracy_m) ** 2) for _ in range(2)]
    result = [origin]
    for prev, point in itertools.pairwise(group):
        dt = seconds(prev, point)
        measurements = (
            ((point.longitude - origin.longitude + 180) % 360 - 180) * sx,
            (point.latitude - origin.latitude) * sy,
        )
        x, y = [
            axis.update(z, dt, max(3, point.accuracy_m) ** 2) for axis, z in zip(axes, measurements)
        ]
        result.append(
            replace(
                point,
                longitude=(origin.longitude + x / sx + 180) % 360 - 180,
                latitude=max(-90, min(90, origin.latitude + y / sy)),
                distance_from_previous_m=None,
            )
        )
    return result
