import json
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from uuid import uuid4

import psycopg
import pytest
from fastapi.testclient import TestClient
from psycopg import sql
from psycopg.conninfo import make_conninfo

from app import main
from app.database import open_database

BACKEND_DIR = Path(__file__).resolve().parents[1]


@pytest.fixture
def payload():
    fixture = BACKEND_DIR / "fixtures" / "walk_with_gap.json"
    if not fixture.exists():
        fixture = BACKEND_DIR.parent / "fixtures" / "walk_with_gap.json"
    return json.loads(fixture.read_text(encoding="utf-8"))


@pytest.fixture
def client(monkeypatch):
    base_url = os.environ.get("DATABASE_URL")
    if not base_url:
        pytest.skip("Set DATABASE_URL to run PostgreSQL/PostGIS integration tests")
    schema_name = f"test_{uuid4().hex}"
    schema = sql.Identifier(schema_name)
    test_url = make_conninfo(base_url, options=f"-csearch_path={schema_name},public")
    with psycopg.connect(base_url, autocommit=True) as admin:
        admin.execute(sql.SQL("CREATE SCHEMA {}").format(schema))
        try:
            monkeypatch.setenv("DATABASE_URL", test_url)
            with open_database() as conn:
                conn.execute((BACKEND_DIR / "schema.sql").read_text(encoding="utf-8"))
            with TestClient(main.app) as client:
                yield client
        finally:
            admin.execute(sql.SQL("DROP SCHEMA {} CASCADE").format(schema))


def test_upload_stores_originals_and_returns_two_lines(client, payload):
    assert client.get("/health").json() == {"status": "ok"}
    path = f"/walks/{payload['walk_id']}"
    response = client.put(path, json=payload)
    assert response.status_code == 201
    assert response.json() == {"walk_id": payload["walk_id"]}

    route_response = client.get(f"{path}/route")
    assert route_response.status_code == 200
    route = route_response.json()
    assert route["type"] == "FeatureCollection"
    assert route["walk_id"] == payload["walk_id"]
    assert route["processing_version"] == 2
    assert [feature["geometry"]["coordinates"] for feature in route["features"]] == [
        [[30.32, 59.93], [30.3201, 59.9301]],
        [[30.325, 59.932], [30.3251, 59.9321]],
    ]
    assert [feature["properties"]["mode"] for feature in route["features"]] == ["walking", "walking"]
    assert [gap["duration_s"] for gap in route["gaps"]] == [290]
    assert route["unobserved_bounds"][0]["duration_s"] == 50
    assert route["summary"]["missing_duration_s"] == 340
    assert route["summary"]["distance_m"] == pytest.approx(24.93, abs=0.1)
    assert route["summary"]["elapsed_duration_s"] == 360
    assert route["summary"]["observed_duration_s"] == 20
    assert route["summary"]["average_speed_kmh"] == pytest.approx(4.49, abs=0.03)

    payload["gps_points"].reverse()
    payload["started_at"] = "2026-12-02T15:00:00+03:00"
    payload["gps_points"][0]["accuracy_m"] = 5.0
    assert client.put(path, json=payload).status_code == 200
    payload["gps_points"][0]["longitude"] += 0.0001
    assert client.put(path, json=payload).status_code == 409
    assert client.get(f"{path}/route").json() == route

    with open_database() as conn:
        counts = conn.execute(
            """
            SELECT (SELECT count(*) FROM walks),
                   (SELECT count(*) FROM gps_points),
                   (SELECT count(*) FROM motion_events),
                   (SELECT count(*) FROM pedometer_intervals)
            """
        ).fetchone()
        longitude = conn.execute(
            "SELECT longitude FROM gps_points WHERE id = %s", (payload["gps_points"][0]["id"],)
        ).fetchone()[0]
    assert counts == (1, 4, 1, 1)
    assert longitude == pytest.approx(30.3201)


@pytest.mark.parametrize("invalid", [
    "count", "duplicate", "out_of_bounds", "invalid_coordinates", "non_finite", "wrong_id",
])
def test_invalid_upload_creates_no_walk(client, payload, invalid):
    walk_id = payload["walk_id"]
    match invalid:
        case "count":
            payload["expected_counts"]["gps_points"] = 3
        case "duplicate":
            payload["gps_points"][0]["id"] = payload["gps_points"][1]["id"]
        case "out_of_bounds":
            payload["gps_points"][0]["measured_at"] = "2026-12-02T12:06:01Z"
        case "invalid_coordinates":
            payload["gps_points"][0]["longitude"] = 181
        case "non_finite":
            payload["gps_points"][0]["accuracy_m"] = float("nan")
        case "wrong_id":
            payload["walk_id"] = str(uuid4())

    response = client.put(
        f"/walks/{walk_id}", content=json.dumps(payload), headers={"Content-Type": "application/json"}
    )
    assert response.status_code == 422
    assert client.get(f"/walks/{walk_id}/route").status_code == 404


def test_concurrent_retries_create_one_walk(client, payload):
    path = f"/walks/{payload['walk_id']}"
    with ThreadPoolExecutor(max_workers=2) as executor:
        futures = [executor.submit(client.put, path, json=payload) for _ in range(2)]
        assert sorted(future.result().status_code for future in futures) == [200, 201]

    assert len(client.get(f"{path}/route").json()["features"]) == 2
    with open_database() as conn:
        assert conn.execute("SELECT count(*) FROM walks").fetchone()[0] == 1


def test_retry_completes_processing_after_failure(client, payload, monkeypatch):
    path = f"/walks/{payload['walk_id']}"

    def fail_processing(*_args):
        raise psycopg.OperationalError("Simulated database outage")

    with monkeypatch.context() as patch:
        patch.setattr(main, "ensure_route", fail_processing)
        assert client.put(path, json=payload).status_code == 503
    assert client.get(f"{path}/route").status_code == 503
    assert client.put(path, json=payload).status_code == 200
    assert client.get(f"{path}/route").status_code == 200


@pytest.mark.parametrize("gps_count", [0, 1, 4])
def test_ios_payload_accepts_empty_motion_and_step_arrays(client, payload, gps_count):
    payload["gps_points"] = payload["gps_points"][:gps_count]
    payload["motion_events"] = []
    payload["pedometer_intervals"] = []
    payload["expected_counts"] = {"gps_points": gps_count, "motion_events": 0, "pedometer_intervals": 0}
    path = f"/walks/{payload['walk_id']}"
    assert client.put(path, json=payload).status_code == 201
    route = client.get(f"{path}/route").json()
    if gps_count < 2:
        assert route["features"] == []
        assert route["summary"]["average_speed_kmh"] is None
    else:
        assert len(route["features"]) == 2


def test_equal_timestamps_keep_one_fix_and_exclude_zero_time_distance(client, payload):
    payload["gps_points"] = [
        {**point, "measured_at": payload["started_at"]}
        for point in payload["gps_points"]
    ]
    path = f"/walks/{payload['walk_id']}"
    assert client.put(path, json=payload).status_code == 201
    route = client.get(f"{path}/route").json()
    assert route["features"] == []
    assert route["timeline"] == []
    assert all(item["speed_kmh"] is None for item in route["raw_timeline"])
    assert [r["id"] for r in route["rejected_points"]] == sorted(p["id"] for p in payload["gps_points"])[1:]
    assert route["summary"]["distance_m"] == 0
    assert route["summary"]["average_speed_kmh"] is None
    with open_database() as conn:
        assert conn.execute("select count(*) from gps_points").fetchone()[0] == 4


def test_reprocessing_is_atomic_and_uses_all_streams(client, payload, monkeypatch):
    path = f"/walks/{payload['walk_id']}"
    assert client.post(path + "/reprocess").status_code == 404
    assert client.put(path, json=payload).status_code == 201
    original = client.get(path + "/route").json()
    assert original["summary"]["step_count"] == 8
    with open_database() as conn:
        conn.execute("update walks set route_result = jsonb_build_object('processing_version', 1)")
    assert client.get(path + "/route").json() == original
    assert client.post(path + "/reprocess").json() == original

    def fail(conn, walk_id, **kwargs):
        conn.execute("update walks set route_result = null")
        raise psycopg.OperationalError("test rollback")

    with monkeypatch.context() as patch:
        patch.setattr(main, "ensure_route", fail)
        assert client.post(path + "/reprocess").status_code == 503
    assert client.get(path + "/route").json() == original


def test_sensor_alignment_in_database(client, payload):
    payload["motion_events"][0]["activity"] = "cycling"
    path = f"/walks/{payload['walk_id']}"
    assert client.put(path, json=payload).status_code == 201
    route = client.get(path + "/route").json()
    assert route["features"][0]["properties"]["transport_type"] == "cycling"
    assert route["summary"]["by_mode"]["transport"]["observed_duration_s"] >= 10


def test_mixed_example_matches_offline_evaluation(client):
    from app.database import load_observations
    from app.evaluation import evaluate
    from app.models import WalkUpload

    root = BACKEND_DIR if (BACKEND_DIR / "fixtures").exists() else BACKEND_DIR.parent
    directory = root / "fixtures" / "stage2"
    upload = WalkUpload.model_validate_json((directory / "mixed.json").read_bytes())
    path = f"/walks/{upload.walk_id}"
    assert client.put(path, json=upload.model_dump(mode="json")).status_code == 201
    with open_database() as conn:
        original = load_observations(conn, upload.walk_id)
    assert original.payload_hash() == upload.payload_hash()
    _, route = evaluate(original, json.loads((directory / "labels.json").read_text()))
    assert client.get(path + "/route").json() == route.model_dump(mode="json")


def test_timeline_compression_is_optional(client, payload):
    payload["gps_points"] = [
        {**payload["gps_points"][0], "id": str(uuid4()), "measured_at": f"2026-12-02T12:00:{i:02}Z"}
        for i in range(30)
    ]
    payload["expected_counts"]["gps_points"] = 30
    path = f"/walks/{payload['walk_id']}"
    assert client.put(path, json=payload).status_code == 201
    zipped = client.get(path + "/route", headers={"Accept-Encoding": "gzip"})
    plain = client.get(path + "/route", headers={"Accept-Encoding": "identity"})
    assert zipped.headers["content-encoding"] == "gzip"
    assert "content-encoding" not in plain.headers
    assert zipped.json() == plain.json()
