CREATE EXTENSION IF NOT EXISTS postgis WITH SCHEMA public;

CREATE TABLE walks (
    id uuid PRIMARY KEY,
    started_at timestamptz NOT NULL,
    ended_at timestamptz NOT NULL CHECK (ended_at >= started_at),
    payload_sha256 text NOT NULL CHECK (length(payload_sha256) = 64),
    route_result jsonb
);

CREATE TABLE gps_points (
    walk_id uuid NOT NULL REFERENCES walks (id) ON DELETE CASCADE,
    id uuid NOT NULL,
    measured_at timestamptz NOT NULL,
    latitude double precision NOT NULL CHECK (latitude BETWEEN -90 AND 90),
    longitude double precision NOT NULL CHECK (longitude BETWEEN -180 AND 180),
    accuracy_m double precision NOT NULL CHECK (accuracy_m >= 0),
    position geography(Point, 4326) GENERATED ALWAYS AS (
        ST_SetSRID(ST_MakePoint(longitude, latitude), 4326)::geography
    ) STORED,
    PRIMARY KEY (walk_id, id)
);

CREATE INDEX gps_points_walk_time_idx ON gps_points (walk_id, measured_at, id);

CREATE TABLE motion_events (
    walk_id uuid NOT NULL REFERENCES walks (id) ON DELETE CASCADE,
    id uuid NOT NULL,
    started_at timestamptz NOT NULL,
    activity text NOT NULL,
    PRIMARY KEY (walk_id, id)
);

CREATE TABLE pedometer_intervals (
    walk_id uuid NOT NULL REFERENCES walks (id) ON DELETE CASCADE,
    id uuid NOT NULL,
    started_at timestamptz NOT NULL,
    ended_at timestamptz NOT NULL CHECK (ended_at >= started_at),
    steps bigint NOT NULL CHECK (steps >= 0),
    PRIMARY KEY (walk_id, id)
);
