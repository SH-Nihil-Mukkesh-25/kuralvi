from __future__ import annotations

import time
from typing import Annotated

from fastapi import APIRouter, Depends, Request
from sqlalchemy.ext.asyncio import AsyncSession

from app.appsync.schemas import AppOpsIn, AppOpsOut, AppSnapshotOut
from app.appsync.service import apply_app_ops
from app.appsync.snapshot import build_app_snapshot
from app.auth.deps import CurrentUser, require_roles
from app.db import get_db
from app.errors import check_app_version

router = APIRouter(tags=["app"])

AppLeader = Annotated[CurrentUser, Depends(require_roles("leader"))]


@router.get("/v1/app/snapshot", response_model=AppSnapshotOut)
async def app_snapshot_endpoint(
    user: AppLeader,
    db: Annotated[AsyncSession, Depends(get_db)],
) -> AppSnapshotOut:
    return await build_app_snapshot(db, user=user, now_ms=int(time.time() * 1000))


@router.post("/v1/app/ops", response_model=AppOpsOut)
async def app_ops_endpoint(
    payload: AppOpsIn,
    request: Request,
    user: AppLeader,
    db: Annotated[AsyncSession, Depends(get_db)],
) -> AppOpsOut:
    """Each op carries its own `op_id`, which makes retries safe."""
    check_app_version(request.headers.get("X-App-Version"))
    now_ms = int(time.time() * 1000)
    results = await apply_app_ops(db, user=user, ops=payload.ops, now_ms=now_ms)
    return AppOpsOut(
        results=results,
        snapshot=await build_app_snapshot(db, user=user, now_ms=now_ms),
    )
