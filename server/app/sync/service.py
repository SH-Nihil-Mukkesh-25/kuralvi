from __future__ import annotations

import hashlib
import json
import time
import uuid
from dataclasses import dataclass
from typing import Any

from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.auth.deps import CurrentUser
from app.models import (
    AllocationLine,
    Announcement,
    AnnouncementReceipt,
    Approval,
    AuditLog,
    Availability,
    BomLine,
    Consent,
    DelayAlert,
    Dispute,
    Group,
    Ledger,
    LedgerLine,
    Member,
    OpsApplied,
    Order,
    PayoutRule,
    ProgressEntry,
    Proposal,
    SyncChange,
)
from app.observability import SYNC_OPS_APPLIED_TOTAL, SYNC_STALE_REJECTIONS_TOTAL
from app.sync.schemas import (
    SyncOpResult,
    SyncPullChange,
    SyncPullResponse,
    SyncPushOp,
)

GROUP_LEADER_ONLY_OWNER = "__GROUP_LEADERS__"
MAX_PROGRESS_UNITS = 100_000


@dataclass(frozen=True)
class EntitySpec:
    model: type[Any]
    commutative: bool
    append_only: bool
    owner_field: str | None
    leader_only_if_owner_null: bool
    member_writable: bool
    member_self_only: bool


_ENTITY_SPECS: dict[str, EntitySpec] = {
    "group": EntitySpec(
        model=Group,
        commutative=False,
        append_only=False,
        owner_field=None,
        leader_only_if_owner_null=False,
        member_writable=False,
        member_self_only=False,
    ),
    "member": EntitySpec(
        model=Member,
        commutative=False,
        append_only=False,
        owner_field="id",
        leader_only_if_owner_null=True,
        member_writable=False,
        member_self_only=True,
    ),
    "availability": EntitySpec(
        model=Availability,
        commutative=False,
        append_only=False,
        owner_field="member_id",
        leader_only_if_owner_null=True,
        member_writable=True,
        member_self_only=True,
    ),
    "consent": EntitySpec(
        model=Consent,
        commutative=False,
        append_only=False,
        owner_field="member_id",
        leader_only_if_owner_null=True,
        member_writable=True,
        member_self_only=True,
    ),
    "order": EntitySpec(
        model=Order,
        commutative=False,
        append_only=False,
        owner_field=None,
        leader_only_if_owner_null=False,
        member_writable=False,
        member_self_only=False,
    ),
    "bom_line": EntitySpec(
        model=BomLine,
        commutative=False,
        append_only=False,
        owner_field=None,
        leader_only_if_owner_null=False,
        member_writable=False,
        member_self_only=False,
    ),
    "payout_rule": EntitySpec(
        model=PayoutRule,
        commutative=False,
        append_only=False,
        owner_field=None,
        leader_only_if_owner_null=False,
        member_writable=False,
        member_self_only=False,
    ),
    "allocation_line": EntitySpec(
        model=AllocationLine,
        commutative=False,
        append_only=False,
        owner_field="member_id",
        leader_only_if_owner_null=True,
        member_writable=False,
        member_self_only=True,
    ),
    "progress_entry": EntitySpec(
        model=ProgressEntry,
        commutative=True,
        append_only=True,
        owner_field="member_id",
        leader_only_if_owner_null=True,
        member_writable=True,
        member_self_only=True,
    ),
    "delay_alert": EntitySpec(
        model=DelayAlert,
        commutative=False,
        append_only=False,
        owner_field="member_id",
        leader_only_if_owner_null=True,
        member_writable=False,
        member_self_only=False,
    ),
    "proposal": EntitySpec(
        model=Proposal,
        commutative=False,
        append_only=False,
        owner_field=None,
        leader_only_if_owner_null=True,
        member_writable=False,
        member_self_only=False,
    ),
    "ledger": EntitySpec(
        model=Ledger,
        commutative=False,
        append_only=False,
        owner_field=None,
        leader_only_if_owner_null=False,
        member_writable=False,
        member_self_only=False,
    ),
    "ledger_line": EntitySpec(
        model=LedgerLine,
        commutative=True,
        append_only=True,
        owner_field="member_id",
        leader_only_if_owner_null=True,
        member_writable=False,
        member_self_only=True,
    ),
    "dispute": EntitySpec(
        model=Dispute,
        commutative=False,
        append_only=False,
        owner_field="raised_by_member_id",
        leader_only_if_owner_null=True,
        member_writable=True,
        member_self_only=True,
    ),
    "approval": EntitySpec(
        model=Approval,
        commutative=False,
        append_only=True,
        owner_field="profile_id",
        leader_only_if_owner_null=True,
        member_writable=False,
        member_self_only=False,
    ),
    "announcement": EntitySpec(
        model=Announcement,
        commutative=False,
        append_only=False,
        owner_field=None,
        leader_only_if_owner_null=False,
        member_writable=False,
        member_self_only=False,
    ),
    "announcement_receipt": EntitySpec(
        model=AnnouncementReceipt,
        commutative=False,
        append_only=False,
        owner_field="member_id",
        leader_only_if_owner_null=True,
        member_writable=True,
        member_self_only=True,
    ),
}

_ALIASES: dict[str, str] = {
    "adjustment": "progress_entry",
}


def serialize_row(row: Any) -> dict[str, Any]:
    """Serialize a mapped SQLAlchemy entity to a plain dict without secrets."""
    result: dict[str, Any] = {}
    for col in row.__table__.columns:
        if col.name == "pin_hash":
            continue
        result[col.name] = getattr(row, col.name)
    return result


def _resolve_owner_member_id(
    spec: EntitySpec,
    data: dict[str, Any],
) -> str | None:
    if spec.owner_field is None:
        return GROUP_LEADER_ONLY_OWNER if spec.leader_only_if_owner_null else None
    raw = data.get(spec.owner_field)
    if raw:
        return str(raw)
    return GROUP_LEADER_ONLY_OWNER if spec.leader_only_if_owner_null else None


async def _insert_ops_applied_ignore_conflict(
    db: AsyncSession,
    *,
    op_id: str,
    group_id: str,
    device_id: str,
    now_ms: int,
) -> bool:
    """Try inserting ops_applied with ON CONFLICT DO NOTHING; returns True if inserted."""
    bind = db.get_bind()
    dialect = bind.dialect.name if bind is not None else "sqlite"
    values = {
        "op_id": op_id,
        "group_id": group_id,
        "device_id": device_id,
        "server_seq": None,
        "new_version": None,
        "applied_at": now_ms,
        "result": "pending",
        "error_code": None,
    }
    stmt: Any
    if dialect == "postgresql":
        stmt = pg_insert(OpsApplied).values(**values).on_conflict_do_nothing(
            index_elements=["op_id"]
        )
    else:
        stmt = sqlite_insert(OpsApplied).values(**values).on_conflict_do_nothing(
            index_elements=["op_id"]
        )
    res = await db.execute(stmt)
    return int(getattr(res, "rowcount", 0) or 0) > 0


async def _append_audit_log(
    db: AsyncSession,
    *,
    group_id: str,
    now_ms: int,
    actor_profile_id: str,
    actor_kind: str,
    action: str,
    entity: str,
    entity_id: str,
    before_data: dict[str, Any] | None,
    after_data: dict[str, Any] | None,
    device_id: str,
) -> None:
    prev_row = (
        await db.execute(
            select(AuditLog.row_hash)
            .where(AuditLog.group_id == group_id)
            .order_by(AuditLog.at.desc(), AuditLog.id.desc())
            .limit(1)
        )
    ).scalar_one_or_none()
    prev_hash = prev_row if prev_row is not None else "0" * 64
    before_json = (
        json.dumps(before_data, separators=(",", ":"), sort_keys=True)
        if before_data is not None
        else None
    )
    after_json = (
        json.dumps(after_data, separators=(",", ":"), sort_keys=True)
        if after_data is not None
        else None
    )
    audit_id = f"aud_{uuid.uuid4().hex[:20]}"
    canonical = json.dumps(
        {
            "id": audit_id,
            "group_id": group_id,
            "at": now_ms,
            "actor_profile_id": actor_profile_id,
            "action": action,
            "entity": entity,
            "entity_id": entity_id,
            "before_json": before_json,
            "after_json": after_json,
            "prev_hash": prev_hash,
        },
        separators=(",", ":"),
        sort_keys=True,
    )
    row_hash = hashlib.sha256(canonical.encode("utf-8")).hexdigest()
    db.add(
        AuditLog(
            id=audit_id,
            group_id=group_id,
            at=now_ms,
            actor_profile_id=actor_profile_id,
            actor_kind=actor_kind,
            action=action,
            entity=entity,
            entity_id=entity_id,
            before_json=before_json,
            after_json=after_json,
            proposal_id=None,
            device_id=device_id,
            prev_hash=prev_hash,
            row_hash=row_hash,
        )
    )


def _validate_op_payload(
    *,
    canonical_entity: str,
    spec: EntitySpec,
    op: SyncPushOp,
    user: CurrentUser,
) -> tuple[str, str] | None:
    if op.entity == "group" and op.entity_id != user.group_id:
        return ("TENANT_MISMATCH", "Cannot mutate another group")

    if user.role == "member":
        if not spec.member_writable:
            return ("FORBIDDEN", f"Members cannot modify '{op.entity}'")
        if spec.member_self_only and spec.owner_field is not None:
            payload_owner = op.payload.get(spec.owner_field)
            if payload_owner is not None and str(payload_owner) != user.profile_id:
                return ("FORBIDDEN", "Members may only submit records for themselves")

    if canonical_entity == "progress_entry":
        units = op.payload.get("units")
        if (
            not isinstance(units, int)
            or isinstance(units, bool)
            or units < 0
            or units > MAX_PROGRESS_UNITS
        ):
            return ("INVALID_UNITS", f"units must be an integer in 0..{MAX_PROGRESS_UNITS}")
    return None


def _build_column_values(
    *,
    spec: EntitySpec,
    op: SyncPushOp,
    user: CurrentUser,
    now_ms: int,
    existing: Any | None,
) -> dict[str, Any]:
    col_names = {c.name for c in spec.model.__table__.columns}
    values: dict[str, Any] = {}
    for k, v in op.payload.items():
        if k not in col_names:
            continue
        if k in {"id", "group_id", "version", "created_at", "pin_hash"}:
            continue
        values[k] = v

    if "group_id" in col_names:
        values["group_id"] = user.group_id
    if "updated_at" in col_names:
        values["updated_at"] = now_ms
    if "origin_device_id" in col_names and "origin_device_id" not in values:
        values["origin_device_id"] = user.device_id
    if existing is None:
        values["id"] = op.entity_id
        if "created_at" in col_names:
            values["created_at"] = int(op.payload.get("created_at") or op.created_at or now_ms)
        if spec.member_self_only and spec.owner_field and user.role == "member":
            values[spec.owner_field] = user.profile_id
        if spec.model is ProgressEntry and "reported_by_profile_id" not in values:
            values["reported_by_profile_id"] = user.profile_id
        if "version" in col_names:
            values["version"] = 1
    else:
        if "version" in col_names:
            values["version"] = int(existing.version) + 1
    if op.op_type == "delete" and "deleted_at" in col_names:
        values["deleted_at"] = now_ms
    return values


async def apply_single_op(
    db: AsyncSession,
    *,
    op: SyncPushOp,
    user: CurrentUser,
    now_ms: int,
) -> SyncOpResult:
    canonical_entity = _ALIASES.get(op.entity, op.entity)
    spec = _ENTITY_SPECS.get(canonical_entity)
    if spec is None:
        SYNC_OPS_APPLIED_TOTAL.labels(result="rejected").inc()
        return SyncOpResult(
            op_id=op.op_id,
            status="rejected",
            error_code="UNKNOWN_ENTITY",
            message=f"Unsupported entity '{op.entity}'",
        )

    try:
        inserted = await _insert_ops_applied_ignore_conflict(
            db,
            op_id=op.op_id,
            group_id=user.group_id,
            device_id=user.device_id,
            now_ms=now_ms,
        )
        if not inserted:
            existing_op = (
                await db.execute(select(OpsApplied).where(OpsApplied.op_id == op.op_id))
            ).scalar_one()
            if existing_op.group_id != user.group_id:
                await db.rollback()
                SYNC_OPS_APPLIED_TOTAL.labels(result="rejected").inc()
                return SyncOpResult(
                    op_id=op.op_id,
                    status="rejected",
                    error_code="TENANT_MISMATCH",
                    message="op_id belongs to another group",
                )
            await db.commit()
            SYNC_OPS_APPLIED_TOTAL.labels(result="duplicate").inc()
            return SyncOpResult(
                op_id=op.op_id,
                status="duplicate",
                server_seq=existing_op.server_seq,
                new_version=existing_op.new_version,
                error_code=existing_op.error_code,
            )

        ops_row = (
            await db.execute(select(OpsApplied).where(OpsApplied.op_id == op.op_id))
        ).scalar_one()

        validation_err = _validate_op_payload(
            canonical_entity=canonical_entity,
            spec=spec,
            op=op,
            user=user,
        )
        if validation_err is not None:
            err_code, err_msg = validation_err
            ops_row.result = "rejected"
            ops_row.error_code = err_code
            await db.commit()
            SYNC_OPS_APPLIED_TOTAL.labels(result="rejected").inc()
            return SyncOpResult(
                op_id=op.op_id,
                status="rejected",
                error_code=err_code,
                message=err_msg,
            )

        if spec.append_only and op.op_type != "create":
            ops_row.result = "rejected"
            ops_row.error_code = "APPEND_ONLY"
            await db.commit()
            SYNC_OPS_APPLIED_TOTAL.labels(result="rejected").inc()
            return SyncOpResult(
                op_id=op.op_id,
                status="rejected",
                error_code="APPEND_ONLY",
                message=f"Entity '{op.entity}' is append-only",
            )

        model = spec.model
        where_clauses = [model.id == op.entity_id]
        if model is not Group:
            where_clauses.append(model.group_id == user.group_id)
        existing_entity = (
            await db.execute(select(model).where(*where_clauses))
        ).scalar_one_or_none()

        if op.op_type == "create":
            if existing_entity is not None:
                ops_row.result = "stale_version"
                ops_row.error_code = "STALE_VERSION"
                ops_row.new_version = existing_entity.version
                await db.commit()
                SYNC_OPS_APPLIED_TOTAL.labels(result="stale_version").inc()
                SYNC_STALE_REJECTIONS_TOTAL.inc()
                return SyncOpResult(
                    op_id=op.op_id,
                    status="stale_version",
                    error_code="STALE_VERSION",
                    message="Entity already exists with newer version",
                    current_version=existing_entity.version,
                    current_data=serialize_row(existing_entity),
                )
            values = _build_column_values(
                spec=spec,
                op=op,
                user=user,
                now_ms=now_ms,
                existing=None,
            )
            entity_obj = model(**values)
            db.add(entity_obj)
            await db.flush()
            before_data = None
            after_data = serialize_row(entity_obj)
            new_version = int(after_data.get("version", 1))
        else:
            if existing_entity is None:
                ops_row.result = "rejected"
                ops_row.error_code = "NOT_FOUND"
                await db.commit()
                SYNC_OPS_APPLIED_TOTAL.labels(result="rejected").inc()
                return SyncOpResult(
                    op_id=op.op_id,
                    status="rejected",
                    error_code="NOT_FOUND",
                    message=f"{op.entity} '{op.entity_id}' not found",
                )
            if user.role == "member" and spec.member_self_only and spec.owner_field:
                owner_val = getattr(existing_entity, spec.owner_field, None)
                if owner_val != user.profile_id:
                    ops_row.result = "rejected"
                    ops_row.error_code = "FORBIDDEN"
                    await db.commit()
                    SYNC_OPS_APPLIED_TOTAL.labels(result="rejected").inc()
                    return SyncOpResult(
                        op_id=op.op_id,
                        status="rejected",
                        error_code="FORBIDDEN",
                        message="Cannot modify another member's record",
                    )
            if not spec.commutative and int(existing_entity.version) != op.base_version:
                ops_row.result = "stale_version"
                ops_row.error_code = "STALE_VERSION"
                ops_row.new_version = existing_entity.version
                await db.commit()
                SYNC_OPS_APPLIED_TOTAL.labels(result="stale_version").inc()
                SYNC_STALE_REJECTIONS_TOTAL.inc()
                return SyncOpResult(
                    op_id=op.op_id,
                    status="stale_version",
                    error_code="STALE_VERSION",
                    message=(
                        f"Expected version {existing_entity.version}, got {op.base_version}"
                    ),
                    current_version=existing_entity.version,
                    current_data=serialize_row(existing_entity),
                )

            before_data = serialize_row(existing_entity)
            values = _build_column_values(
                spec=spec,
                op=op,
                user=user,
                now_ms=now_ms,
                existing=existing_entity,
            )
            for field_name, field_val in values.items():
                setattr(existing_entity, field_name, field_val)
            await db.flush()
            after_data = serialize_row(existing_entity)
            new_version = int(after_data.get("version", 1))

        owner_member_id = _resolve_owner_member_id(spec, after_data)
        sync_change = SyncChange(
            group_id=user.group_id,
            entity=canonical_entity,
            entity_id=op.entity_id,
            owner_member_id=owner_member_id,
            version=new_version,
            data_json=json.dumps(after_data, separators=(",", ":"), sort_keys=True),
            deleted=(op.op_type == "delete"),
            created_at=now_ms,
        )
        db.add(sync_change)
        await db.flush()

        await _append_audit_log(
            db,
            group_id=user.group_id,
            now_ms=now_ms,
            actor_profile_id=user.profile_id,
            actor_kind=user.role,
            action=f"sync_{op.op_type}",
            entity=canonical_entity,
            entity_id=op.entity_id,
            before_data=before_data,
            after_data=after_data,
            device_id=user.device_id,
        )

        ops_row.result = "applied"
        ops_row.new_version = new_version
        ops_row.server_seq = sync_change.server_seq
        await db.commit()
        SYNC_OPS_APPLIED_TOTAL.labels(result="applied").inc()

        # Auto-recompute order ledger when relevant order ops land
        target_order_id: str | None = None
        if canonical_entity in {"progress_entry", "ledger", "payout_rule", "bom_line"}:
            raw_oid = after_data.get("order_id")
            if raw_oid:
                target_order_id = str(raw_oid)
        elif canonical_entity == "ledger_line":
            raw_lid = after_data.get("ledger_id")
            if raw_lid:
                led_row = (
                    await db.execute(
                        select(Ledger).where(
                            Ledger.id == str(raw_lid), Ledger.group_id == user.group_id
                        )
                    )
                ).scalar_one_or_none()
                if led_row is not None:
                    target_order_id = led_row.order_id
        if target_order_id is not None:
            from app.ledger.service import auto_recompute_order_ledger_if_exists

            await auto_recompute_order_ledger_if_exists(
                db,
                order_id=target_order_id,
                group_id=user.group_id,
                actor_profile_id=user.profile_id,
                device_id=user.device_id,
                now_ms=now_ms,
            )

        return SyncOpResult(
            op_id=op.op_id,
            status="applied",
            server_seq=sync_change.server_seq,
            new_version=new_version,
        )
    except Exception as exc:
        await db.rollback()
        SYNC_OPS_APPLIED_TOTAL.labels(result="rejected").inc()
        return SyncOpResult(
            op_id=op.op_id,
            status="rejected",
            error_code="OP_EXECUTION_ERROR",
            message=f"Operation failed validation or persistence: {type(exc).__name__}",
        )


async def pull_changes(
    db: AsyncSession,
    *,
    user: CurrentUser,
    cursor: int,
    limit: int,
) -> SyncPullResponse:
    stmt = select(SyncChange).where(
        SyncChange.group_id == user.group_id,
        SyncChange.server_seq > cursor,
    )
    if user.role == "member":
        stmt = stmt.where(
            (SyncChange.owner_member_id.is_(None))
            | (SyncChange.owner_member_id == user.profile_id)
        )
    stmt = stmt.order_by(SyncChange.server_seq.asc()).limit(limit + 1)
    rows = list((await db.execute(stmt)).scalars().all())
    has_more = len(rows) > limit
    page = rows[:limit]

    changes = [
        SyncPullChange(
            server_seq=row.server_seq,
            entity=row.entity,
            entity_id=row.entity_id,
            version=row.version,
            data=json.loads(row.data_json),
            deleted=row.deleted,
        )
        for row in page
    ]
    if page:
        next_cursor = page[-1].server_seq
    else:
        max_seq = (
            await db.execute(
                select(func.max(SyncChange.server_seq)).where(
                    SyncChange.group_id == user.group_id
                )
            )
        ).scalar_one_or_none()
        next_cursor = max(cursor, int(max_seq or 0))

    return SyncPullResponse(
        changes=changes,
        next_cursor=next_cursor,
        has_more=has_more,
        server_time_ms=int(time.time() * 1000),
    )


async def ack_delivered(
    db: AsyncSession,
    *,
    user: CurrentUser,
    items: list[tuple[str, str, int | None]],
    now_ms: int,
) -> int:
    acked = 0
    for entity, entity_id, delivered_at in items:
        ts = delivered_at or now_ms
        if entity == "announcement_receipt":
            stmt = select(AnnouncementReceipt).where(
                AnnouncementReceipt.id == entity_id,
                AnnouncementReceipt.group_id == user.group_id,
                AnnouncementReceipt.deleted_at.is_(None),
            )
            if user.role == "member":
                stmt = stmt.where(AnnouncementReceipt.member_id == user.profile_id)
            row = (await db.execute(stmt)).scalar_one_or_none()
            if row is not None:
                if row.delivered_at is None:
                    row.delivered_at = ts
                    row.version += 1
                    row.updated_at = now_ms
                    db.add(
                        SyncChange(
                            group_id=user.group_id,
                            entity="announcement_receipt",
                            entity_id=row.id,
                            owner_member_id=GROUP_LEADER_ONLY_OWNER,
                            version=row.version,
                            data_json=json.dumps(
                                serialize_row(row), separators=(",", ":"), sort_keys=True
                            ),
                            deleted=False,
                            created_at=now_ms,
                        )
                    )
                acked += 1
    await db.commit()
    return acked
