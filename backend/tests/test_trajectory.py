from datetime import datetime, timedelta, timezone
from uuid import UUID

from app.trajectory import TrackPoint, build_route


def test_exactly_60_seconds_stays_in_the_same_line():
    walk_id = UUID("ce79d2f3-bbe7-48cf-8bc7-5e562afadda2")
    start = datetime(2026, 12, 2, 12, tzinfo=timezone.utc)
    middle = start + timedelta(seconds=60)
    end = middle + timedelta(seconds=61)
    points = [
        TrackPoint(30.32, 59.93, start, None),
        TrackPoint(30.33, 59.93, middle, 558),
        TrackPoint(30.34, 59.93, end, 558),
    ]

    route = build_route(walk_id, start, end, points)
    assert len(route.features) == 1
    assert route.features[0].geometry.coordinates == [(30.32, 59.93), (30.33, 59.93)]
    assert [gap.duration_s for gap in route.gaps] == [61]
    assert route.summary.distance_m == 558
    assert route.summary.observed_duration_s == 60
