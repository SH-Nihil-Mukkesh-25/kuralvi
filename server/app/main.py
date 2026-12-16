import uuid
from collections.abc import AsyncIterator, Awaitable, Callable
from contextlib import asynccontextmanager

import structlog
from fastapi import FastAPI, Request, Response, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from app.ai.router import router as ai_router
from app.appsync.router import router as appsync_router
from app.auth.router import router as auth_router
from app.config import get_settings
from app.dashboard.router import router as dashboard_router
from app.db import check_db_ready, engine, ensure_serverless_db_ready
from app.errors import register_exception_handlers
from app.groups.router import router as groups_router
from app.jobs.daily_monitor import router as daily_monitor_router
from app.ledger.router import router as ledger_router
from app.observability import configure_logging, configure_metrics, get_logger
from app.rate_limit import limiter
from app.sync.router import router as sync_router

configure_logging()
logger = get_logger(__name__)


@asynccontextmanager
async def lifespan(_app: FastAPI) -> AsyncIterator[None]:
    logger.info("server_starting")
    await ensure_serverless_db_ready()
    yield
    await engine.dispose()
    logger.info("server_stopped")


def create_app() -> FastAPI:
    settings = get_settings()

    app = FastAPI(
        title="Kuralvi API",
        version="0.1.0",
        description=(
            "Offline-first, voice-first agentic assistant for SHG order fulfilment and pay."
        ),
        lifespan=lifespan,
    )

    app.state.limiter = limiter
    register_exception_handlers(app)

    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origin_list,
        allow_credentials=True,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    @app.middleware("http")
    async def request_id_middleware(
        request: Request,
        call_next: Callable[[Request], Awaitable[Response]],
    ) -> Response:
        req_id = request.headers.get("X-Request-Id") or f"req_{uuid.uuid4().hex[:12]}"
        request.state.request_id = req_id
        structlog.contextvars.clear_contextvars()
        structlog.contextvars.bind_contextvars(request_id=req_id, route=request.url.path)
        response = await call_next(request)
        response.headers["X-Request-Id"] = req_id
        return response

    configure_metrics(app)

    @app.get("/", tags=["ops"])
    async def root() -> dict[str, str]:
        return {
            "service": "kuralvi-server",
            "status": "ok",
            "health": "/healthz",
            "ready": "/readyz",
            "docs": "/docs",
        }

    @app.get("/healthz", tags=["ops"])
    async def healthz() -> dict[str, str]:
        return {"status": "ok", "service": "kuralvi-server"}

    @app.get("/readyz", tags=["ops"])
    async def readyz() -> JSONResponse:
        try:
            await check_db_ready()
            return JSONResponse({"status": "ready", "db": "ok"})
        except Exception as exc:
            logger.error("readyz_db_failed", error=str(exc))
            return JSONResponse(
                {"status": "not_ready", "db": "error"},
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            )

    app.include_router(ai_router)
    app.include_router(appsync_router)
    app.include_router(auth_router)
    app.include_router(dashboard_router)
    app.include_router(groups_router)
    app.include_router(ledger_router)
    app.include_router(sync_router)
    app.include_router(daily_monitor_router)

    return app


app = create_app()
