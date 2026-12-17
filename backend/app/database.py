import os
from uuid import UUID

from psycopg import Connection, connect
from psycopg.rows import class_row
from psycopg.types.json import Jsonb

from .activity import Event, Steps
from .models import WalkUpload
from .trajectory import PROCESSING_VERSION, TrackPoint, build_route


class WalkConflict(Exception):
    pass


def open_database() -> Connection:
    return connect(os.environ["DATABASE_URL"], connect_timeout=3)


def store_walk(conn: Connection, upload: WalkUpload) -> bool:
    payload_hash = upload.payload_hash()
    created = conn.execute(
        """
        INSERT INTO walks (id, started_at, ended_at, payload_sha256)
        VALUES (%s, %s, %s, %s)
        ON CONFLICT (id) DO NOTHING
        RETURNING id
        """,
        (upload.walk_id, upload.started_at, upload.ended_at, payload_hash),
    ).fetchone()
    if created is None:
        existing = conn.execute(
            "SELECT payload_sha256 FROM walks WHERE id = %s", (upload.walk_id,)
        ).fetchone()
        if existing is None or existing[0] != payload_hash:
            raise WalkConflict
        return False

    with conn.cursor() as cursor:
        cursor.executemany(
            """
            INSERT INTO gps_points (walk_id, id, measured_at, latitude, longitude, accuracy_m)
            VALUES (%s, %s, %s, %s, %s, %s)
            """,
            (
                (upload.walk_id, point.id, point.measured_at, point.latitude, point.longitude, point.accuracy_m)
                for point in upload.gps_points
            ),
        )
        cursor.executemany(
            """
            INSERT INTO motion_events (walk_id, id, started_at, activity)
            VALUES (%s, %s, %s, %s)
            """,
            (
                (upload.walk_id, event.id, event.started_at, event.activity)
                for event in upload.motion_events
            ),
        )
        cursor.executemany(
            """
            INSERT INTO pedometer_intervals (walk_id, id, started_at, ended_at, steps)
            VALUES (%s, %s, %s, %s, %s)
            """,
            (
                (upload.walk_id, interval.id, interval.started_at, interval.ended_at, interval.steps)
                for interval in upload.pedometer_intervals
            ),
        )
    return True


def ensure_route(conn: Connection, walk_id: UUID, *, force=False) -> None:
    # Lock only this walk so simultaneous retries reuse the same result.
    walk = conn.execute(
        "SELECT started_at, ended_at, route_result->>'processing_version' FROM walks WHERE id = %s FOR UPDATE",
        (walk_id,),
    ).fetchone()
    if walk is None:
        raise LookupError(f"Walk {walk_id} disappeared before processing")
    started_at, ended_at, processed = walk
    if not force and processed == str(PROCESSING_VERSION):
        return

    with conn.cursor(row_factory=class_row(TrackPoint)) as cursor:
        points = cursor.execute(
            """
            SELECT id, longitude, latitude, measured_at, accuracy_m,
                   ST_Distance(
                       lag(position) OVER (ORDER BY measured_at, id),
                       position
                   ) AS distance_from_previous_m
            FROM gps_points
            WHERE walk_id = %s
            ORDER BY measured_at, id
            """,
            (walk_id,),
        ).fetchall()
    with conn.cursor(row_factory=class_row(Event)) as cursor:
        events = cursor.execute(
            "SELECT started_at, activity FROM motion_events WHERE walk_id = %s ORDER BY started_at, id",
            (walk_id,),
        ).fetchall()
    with conn.cursor(row_factory=class_row(Steps)) as cursor:
        intervals = cursor.execute(
            "SELECT started_at, ended_at, steps FROM pedometer_intervals WHERE walk_id = %s ORDER BY started_at, id",
            (walk_id,),
        ).fetchall()
    route = build_route(walk_id, started_at, ended_at, points, events, intervals)
    conn.execute(
        "UPDATE walks SET route_result = %s WHERE id = %s",
        (Jsonb(route.model_dump(mode="json")), walk_id),
    )


def load_route(conn: Connection, walk_id: UUID) -> tuple[dict | None] | None:
    return conn.execute(
        "SELECT route_result FROM walks WHERE id = %s", (walk_id,)
    ).fetchone()


def load_observations(conn: Connection, walk_id: UUID) -> WalkUpload:
    """Read the three original streams locally for evaluation without adding a public API."""
    row = conn.execute(
        """
        select jsonb_build_object(
            'walk_id', walks.id, 'started_at', started_at, 'ended_at', ended_at,
            'gps_points', coalesce((
                select jsonb_agg(to_jsonb(gps_points) - 'walk_id' - 'position' order by measured_at,id)
                from gps_points where walk_id = walks.id), '[]'),
            'motion_events', coalesce((
                select jsonb_agg(to_jsonb(motion_events) - 'walk_id' order by started_at,id)
                from motion_events where walk_id = walks.id), '[]'),
            'pedometer_intervals', coalesce((
                select jsonb_agg(to_jsonb(pedometer_intervals) - 'walk_id' order by started_at,id)
                from pedometer_intervals where walk_id = walks.id), '[]')
        ) from walks where id = %s
        """, (walk_id,)
    ).fetchone()
    if not row:
        raise LookupError(f"Unknown walk {walk_id}")
    data = row[0]
    data["expected_counts"] = {
        key: len(data[key]) for key in ("gps_points", "motion_events", "pedometer_intervals")
    }
    return WalkUpload.model_validate(data)
