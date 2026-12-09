import os
from uuid import UUID

from psycopg import Connection, connect
from psycopg.rows import class_row
from psycopg.types.json import Jsonb

from .models import WalkUpload
from .trajectory import ProcessedRoute, TrackPoint, build_route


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


def ensure_route(conn: Connection, walk_id: UUID) -> None:
    # Lock only this walk so simultaneous retries reuse the same result.
    walk = conn.execute(
        "SELECT started_at, ended_at, route_result IS NOT NULL FROM walks WHERE id = %s FOR UPDATE",
        (walk_id,),
    ).fetchone()
    if walk is None:
        raise LookupError(f"Walk {walk_id} disappeared before processing")
    started_at, ended_at, processed = walk
    if processed:
        return

    with conn.cursor(row_factory=class_row(TrackPoint)) as cursor:
        points = cursor.execute(
            """
            SELECT longitude, latitude, measured_at,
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
    route = build_route(walk_id, started_at, ended_at, points)
    conn.execute(
        "UPDATE walks SET route_result = %s WHERE id = %s",
        (Jsonb(route.model_dump(mode="json")), walk_id),
    )


def load_route(conn: Connection, walk_id: UUID) -> tuple[dict | None] | None:
    return conn.execute(
        "SELECT route_result FROM walks WHERE id = %s", (walk_id,)
    ).fetchone()
