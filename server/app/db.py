import asyncio
import os
from collections.abc import AsyncGenerator
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

from sqlalchemy import text
from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)
from sqlalchemy.orm import DeclarativeBase
from sqlalchemy.pool import NullPool

from app.config import get_settings


class Base(DeclarativeBase):
    """Base class for SQLAlchemy 2 async models."""


def _normalize_database_url(raw_url: str) -> str:
    url = raw_url.strip()
    is_vercel = bool(os.environ.get("VERCEL"))
    if url.startswith("postgres://"):
        url = "postgresql+asyncpg://" + url[len("postgres://") :]
    elif url.startswith("postgresql://"):
        url = "postgresql+asyncpg://" + url[len("postgresql://") :]

    if url.startswith("postgresql+asyncpg://"):
        parts = urlsplit(url)
        query_items = []
        for k, v in parse_qsl(parts.query, keep_blank_values=True):
            if k == "channel_binding":
                continue
            if k == "sslmode":
                query_items.append(("ssl", v))
            else:
                query_items.append((k, v))
        return urlunsplit(
            (parts.scheme, parts.netloc, parts.path, urlencode(query_items), parts.fragment)
        )

    if is_vercel and url.startswith("sqlite+aiosqlite:///./"):
        return "sqlite+aiosqlite:////tmp/kuralvi.db"
    return url


def _create_engine() -> AsyncEngine:
    settings = get_settings()
    url = _normalize_database_url(settings.database_url)
    kwargs: dict[str, object] = {"echo": False}
    if os.environ.get("VERCEL"):
        kwargs["poolclass"] = NullPool
    elif url.startswith("postgresql"):
        kwargs["pool_size"] = 5
        kwargs["max_overflow"] = 5
        kwargs["pool_pre_ping"] = True
    return create_async_engine(url, **kwargs)


engine: AsyncEngine = _create_engine()
async_session_factory = async_sessionmaker(engine, expire_on_commit=False)

_serverless_bootstrapped = False
_bootstrap_lock = asyncio.Lock()


async def ensure_serverless_db_ready() -> None:
    """On Vercel cold starts with ephemeral SQLite, create tables & seed Mullai SHG once."""
    global _serverless_bootstrapped
    if _serverless_bootstrapped or not os.environ.get("VERCEL"):
        return
    async with _bootstrap_lock:
        if _serverless_bootstrapped:
            return
        url = _normalize_database_url(get_settings().database_url)
        if url.startswith("sqlite"):
            import app.models  # noqa: F401
            from scripts.seed_demo import seed_demo_world

            async with engine.begin() as conn:
                await conn.run_sync(Base.metadata.create_all)
            async with async_session_factory() as session:
                await seed_demo_world(session)
        _serverless_bootstrapped = True


async def get_db() -> AsyncGenerator[AsyncSession, None]:
    await ensure_serverless_db_ready()
    async with async_session_factory() as session:
        yield session


async def check_db_ready() -> bool:
    """Warm and verify database connectivity for /readyz."""
    await ensure_serverless_db_ready()
    async with engine.connect() as conn:
        await conn.execute(text("SELECT 1"))
    return True
