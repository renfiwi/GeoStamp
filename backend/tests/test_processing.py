import json
from datetime import UTC, datetime, timedelta
from pathlib import Path
from uuid import UUID

import pytest

from app.activity import Event, Sensors, Steps
from app.evaluation import evaluate, interpolate
from app.filtering import TrackPoint, smooth
from app.models import WalkUpload
from app.trajectory import build_route

START = datetime(2026, 1, 1, tzinfo=UTC)


def t(s):
    return START + timedelta(seconds=s)


def fix(s, x, accuracy=4, uid=None):
    return TrackPoint(x / 111320, 0, t(s), accuracy_m=accuracy, id=UUID(int=uid or 1 + s))


def route(points, events=(), steps=(), end=None):
    return build_route(UUID(int=1000), START, end or points[-1].measured_at, points, events, steps)


def test_rejections_do_not_create_bridges():
    points = [
        fix(0, 0),
        fix(5, 6),
        fix(10, 2000),
        fix(15, 18),
        fix(20, 25),
        fix(25, 27, 90),
        fix(30, 40),
    ]
    r = route(points)
    assert {p.reason for p in r.rejected_points} == {"poor_accuracy", "spike"}
    assert len(r.features) == 2
    assert [g.duration_s for g in r.gaps] == [10, 10]
    assert len(r.raw_timeline) == 6 and len(r.timeline) == 2
    assert max(s.speed_kmh for s in r.raw_timeline) > 1000
    assert all(s.speed_kmh < 10 for s in r.timeline)


def test_permanent_jump_starts_new_section():
    r = route([fix(0, 0), fix(1, 1), fix(2, 500), fix(3, 501)])
    assert [gap.reason for gap in r.gaps] == ["jump"]
    assert r.summary.distance_m == pytest.approx(2, abs=0.01)


def test_duplicate_time_uses_best_accuracy_without_changing_original():
    points = [fix(0, 0), fix(5, 200, 30), fix(5, 6, 3, 200)]
    r = route(points)
    assert r.summary.distance_m == pytest.approx(6, abs=0.01)
    assert r.rejected_points[0].id == points[1].id
    assert r.raw_timeline[-1].speed_kmh is None
    assert points[1].accuracy_m == 30


def test_missing_steps_are_distinct_from_zero_and_overlap_is_prorated():
    assert Sensors([], []).total is None
    assert Sensors([], [Steps(t(0), t(3), 0)]).total == 0
    sensors = Sensors([], [Steps(t(0), t(10), 10), Steps(t(5), t(15), 20), Steps(t(0), t(10), 10)])
    assert sensors.total == 20
    assert sensors.at(t(7))[1] == 1 and sensors.at(t(14))[1] == 2
    assert sensors.at(t(15))[1] is None


def test_no_steps_do_not_prove_transport():
    r = route([fix(0, 0), fix(10, 14)], steps=[Steps(t(0), t(10), 0)])
    assert r.timeline[0].mode == "walking"
    assert r.summary.step_count == 0


@pytest.mark.parametrize("kind", ["cycling", "automotive", "scooter"])
def test_explicit_activity_can_label_slow_transport(kind):
    r = route([fix(0, 0), fix(10, 15)], [Event(t(0), kind)])
    assert r.timeline[0].mode == "transport"
    assert r.features[0].properties.transport_type == kind


def test_gps_alone_does_not_invent_vehicle():
    r = route([fix(0, 0), fix(10, 150)])
    assert r.timeline[0].mode == "transport"
    assert r.features[0].properties.transport_type is None


def test_transient_mode_change():
    r = route(
        [fix(i, i * 1.5) for i in range(10)],
        [Event(t(0), "walking"), Event(t(3), "cycling"), Event(t(5), "walking")],
    )
    assert len(r.features) == 1 and r.timeline[3].mode == "walking"


def test_stop_excludes_drift_and_moving_speed():
    r = route([fix(s, s % 3) for s in range(0, 31, 5)])
    assert len(r.stops) == 1 and r.stops[0].duration_s == 30
    assert r.summary.moving_average_speed_kmh is None
    assert r.summary.distance_m == 0 and all(s.speed_kmh == 0 for s in r.timeline)


def test_kalman_restarts_at_gap():
    points = [fix(i, x) for i, x in [(0, 0), (2, 2), (4, 6), (90, 400), (92, 405), (94, 412)]]
    r = route(points)
    assert r.timeline[2].start_coordinate == points[3].xy
    assert r.timeline[-1].end_coordinate == smooth(points[3:])[-1].xy
    assert r.gaps[0].duration_s == 86
    assert len(r.raw_timeline) == 4


@pytest.mark.parametrize(
    "points", [[], [fix(4, 1)], [fix(1, 0), fix(5, 4), fix(90, 999), fix(95, 1024)]]
)
def test_time_accounting(points):
    r = route(points, end=t(100))
    assert (
        sum(m.observed_duration_s for m in r.summary.by_mode.values())
        + r.summary.missing_duration_s
        == 100
    )
    assert all(e.ended_at > e.started_at for e in r.timeline)


def test_interpolation_only_within_short_intervals():
    assert interpolate(fix(0, 0), fix(10, 20), t(5)) == pytest.approx(fix(5, 10).xy)
    assert interpolate(fix(0, 0), fix(60, 40), t(5)) is None
    assert interpolate(fix(0, 0), fix(10, 20), t(11)) is None


def test_evaluation_separates_modes_and_missing_time():
    root = Path(__file__).resolve().parents[1]
    d = (root / "fixtures" if (root / "fixtures").exists() else root.parent / "fixtures") / "stage2"
    w = WalkUpload.model_validate_json((d / "mixed.json").read_bytes())
    labels = json.loads((d / "labels.json").read_text())
    report, r = evaluate(w, labels)
    assert report["interpolation"]["hidden_points"] > 0
    assert report["gps_and_sensors"]["missing_s"] == 20
    assert (
        report["gps_only"]["transport_as_walking_min"]
        > report["gps_and_sensors"]["transport_as_walking_min"]
    )
    assert r.summary.step_count == 58
    assert r.summary.stop_count == 1
    assert r.summary.missing_duration_s == 90
    assert all(
        e.end_coordinate == n.start_coordinate
        for e, n in zip(r.timeline, r.timeline[1:])
        if e.ended_at == n.started_at
    )
    with pytest.raises(ValueError):
        evaluate(w, labels + labels)


def test_corner_survives_smoothing_at_city_scale():
    # A right-angle turn followed by a straight segment, GPS every 5 s.
    points = [fix(i * 5, i * 10) for i in range(5)]
    points += [TrackPoint(40 / 111320, j * 10 / 110574, t(20 + j * 5)) for j in range(1, 5)]
    filtered = smooth(points)
    from app.filtering import distance

    assert distance(filtered[4].xy, points[4].xy) < 3
    assert distance(filtered[5].xy, points[5].xy) < 4


def test_repeated_fixes_with_same_timestamp_do_not_pollute_next_distance():
    points = [fix(0, 0), fix(0, 200, 90, 10), TrackPoint(10 / 111320, 0, t(5), 190)]
    assert route(points).summary.distance_m == pytest.approx(10, abs=0.1)


def test_empty_stream_and_stationary_are_not_the_same():
    r = route([], end=t(150))
    assert r.summary.missing_duration_s == 150
    assert r.summary.by_mode["stopped"].observed_duration_s == 0
    assert r.summary.step_count is None
    assert not r.timeline and not r.features


def test_steps_can_disambiguate_borderline_speed():
    points = [fix(0, 0), fix(10, 26)]
    assert route(points).timeline[0].mode == "unknown"
    assert route(points, steps=[Steps(t(0), t(10), 18)]).timeline[0].mode == "walking"
