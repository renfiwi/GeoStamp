import logging
from uuid import UUID

from fastapi import FastAPI, HTTPException, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import JSONResponse
from psycopg import OperationalError

from .database import WalkConflict, ensure_route, load_route, open_database, store_walk
from .models import WalkReceipt, WalkUpload
from .trajectory import PROCESSING_VERSION, ProcessedRoute

app = FastAPI(
    title="GeoStemp",
    version="2.0.0",
    telemetry={"tracing": False, "metrics": False, "logs": False},
)
app.add_middleware(GZipMiddleware, minimum_size=4096, compresslevel=4)
logger = logging.getLogger(__name__)


@app.exception_handler(OperationalError)
def handle_database_error(_request: Request, error: OperationalError) -> JSONResponse:
    logger.error("Database operation failed", exc_info=error)
    return JSONResponse(status_code=503, content={"detail": "Database unavailable"})


@app.exception_handler(RequestValidationError)
def handle_validation_error(_request: Request, error: RequestValidationError) -> JSONResponse:
    details = [
        {"loc": item["loc"], "msg": item["msg"], "type": item["type"]}
        for item in error.errors()
    ]
    return JSONResponse(status_code=422, content={"detail": details})


@app.get("/health", responses={503: {"description": "Database unavailable"}})
def health() -> dict[str, str]:
    with open_database() as conn:
        conn.execute("SELECT 1").fetchone()
    return {"status": "ok"}


@app.put(
    "/walks/{walk_id}",
    status_code=201,
    responses={
        200: {"model": WalkReceipt, "description": "Existing walk with identical observations"},
        409: {"description": "Walk ID is already bound to different observations"},
        503: {"description": "Database unavailable"},
    },
)
def put_walk(walk_id: UUID, upload: WalkUpload, response: Response) -> WalkReceipt:
    if walk_id != upload.walk_id:
        raise HTTPException(status_code=422, detail="walk_id in URL and body must match")

    try:
        with open_database() as conn:
            created = store_walk(conn, upload)
            # Keep raw observations even if processing fails. A retry can complete it.
            conn.commit()
            ensure_route(conn, walk_id)
    except WalkConflict as error:
        raise HTTPException(status_code=409, detail="Walk already exists with different data") from error

    response.status_code = 201 if created else 200
    return WalkReceipt(walk_id=walk_id)


@app.get(
    "/walks/{walk_id}/route",
    responses={
        404: {"description": "Walk not found"},
        503: {"description": "Database unavailable or processing incomplete"},
    },
)
def get_route(walk_id: UUID) -> ProcessedRoute:
    with open_database() as conn:
        row = load_route(conn, walk_id)
        if row and row[0] is not None and row[0].get("processing_version") != PROCESSING_VERSION:
            ensure_route(conn, walk_id)
            row = load_route(conn, walk_id)
    if row is None:
        raise HTTPException(status_code=404, detail="Walk not found")
    if row[0] is None:
        raise HTTPException(status_code=503, detail="Route is pending. Retry the original PUT.")
    return ProcessedRoute.model_validate(row[0])


@app.post("/walks/{walk_id}/reprocess", responses={404: {"description": "Walk not found"}})
def reprocess(walk_id: UUID) -> ProcessedRoute:
    """Atomically replace a cached result using only stored observations."""
    with open_database() as conn:
        try:
            ensure_route(conn, walk_id, force=True)
        except LookupError as exc:
            raise HTTPException(status_code=404, detail="Walk not found") from exc
        return ProcessedRoute.model_validate(load_route(conn, walk_id)[0])
