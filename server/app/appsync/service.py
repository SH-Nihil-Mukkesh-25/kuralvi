"""Apply changes made on the phone to the shared rows, once each and in order."""

from __future__ import annotations

import json
import re
import uuid

from fastapi import status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.appsync.schemas import (
    AddMemberOp,
    AddProgressOp,
    AppOp,
    AppOpResultOut,
    CancelOrderOp,
    CompleteOrderOp,
    CreateOrderOp,
    PayMemberOp,
    SaveAllocationOp,
    SetConsentOp,
    UpdateOrderOp,
)
from app.auth.deps import CurrentUser
from app.dashboard.schemas import AllocationLineIn, RecordProgressIn, UpdateAllocationIn
from app.dashboard.service import (
    _append_sync_change,
    dump_costing_snapshot,
    load_costing_snapshot,
    next_order_id,
    record_dashboard_progress,
    set_order_status,
    update_order_allocation,
)
from app.errors import AppError
from app.ledger.server_ledger import refresh_server_ledger
from app.ledger.service import append_server_audit_log, pay_member_upi
from app.models import (
    AllocationLine,
    Consent,
    Ledger,
    Member,
    OpsApplied,
    Order,
    ProgressEntry,
)

APP_CHANNEL = "app"
SIMULATED_UPI_APP = "UPI"
DEFAULT_DAILY_RATE_UNITS = 2


def _not_found(entity: str, message_ta: str) -> AppError:
    return AppError(
        code=f"{entity.upper()}_NOT_FOUND",
        message=f"{entity.capitalize()} not found.",
        message_ta=message_ta,
        status_code=status.HTTP_404_NOT_FOUND,
    )


async def _get_order(db: AsyncSession, *, group_id: str, order_id: str) -> Order:
    order = (
        await db.execute(
            select(Order).where(
                Order.id == order_id, Order.group_id == group_id, Order.deleted_at.is_(None)
            )
        )
    ).scalar_one_or_none()
    if order is None:
        raise _not_found("order", "ஆர்டர் காணப்படவில்லை.")
    return order


async def require_group_members(
    db: AsyncSession, *, group_id: str, member_ids: set[str]
) -> None:
    if not member_ids:
        return
    known = set(
        (
            await db.execute(
                select(Member.id).where(
                    Member.group_id == group_id,
                    Member.id.in_(member_ids),
                    Member.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
    )
    if member_ids - known:
        raise _not_found("member", "உறுப்பினர் காணப்படவில்லை.")


async def apply_app_ops(
    db: AsyncSession, *, user: CurrentUser, ops: list[AppOp], now_ms: int
) -> list[AppOpResultOut]:
    """Apply each op in its own transaction so one bad op cannot block the rest."""
    renamed: dict[str, str] = {}
    results: list[AppOpResultOut] = []
    for op in ops:
        result = await _apply_once(
            db, user=user, op=_with_renamed_order(op, renamed), now_ms=now_ms
        )
        if isinstance(op, CreateOrderOp) and result.order_id not in (None, op.order_id):
            renamed[op.order_id] = str(result.order_id)
        results.append(result)
    return results


def _with_renamed_order(op: AppOp, renamed: dict[str, str]) -> AppOp:
    if isinstance(op, CreateOrderOp | AddMemberOp | SetConsentOp):
        return op
    new_id = renamed.get(op.order_id)
    return op if new_id is None else op.model_copy(update={"order_id": new_id})


async def _apply_once(
    db: AsyncSession, *, user: CurrentUser, op: AppOp, now_ms: int
) -> AppOpResultOut:
    previous = await db.get(OpsApplied, op.op_id)
    if previous is not None:
        return await _duplicate_result(db, user=user, op=op, previous=previous)

    # Committed together with the change itself, so a retry can never apply it twice.
    db.add(_op_record(user, op, now_ms=now_ms, result="applied", error_code=None))
    try:
        order_id = await _dispatch(db, user=user, op=op, now_ms=now_ms)
        await db.commit()
        return AppOpResultOut(op_id=op.op_id, status="applied", order_id=order_id)
    except AppError as exc:
        error_code = exc.code
        await db.rollback()
    except IntegrityError:
        # Another request applied the same op, or took the same id, in between.
        error_code = "CONFLICT"
        await db.rollback()
        raced = await db.get(OpsApplied, op.op_id)
        if raced is not None:
            return await _duplicate_result(db, user=user, op=op, previous=raced)
    db.add(_op_record(user, op, now_ms=now_ms, result="rejected", error_code=error_code))
    await db.commit()
    return AppOpResultOut(op_id=op.op_id, status="rejected", error_code=error_code)


def _op_record(
    user: CurrentUser, op: AppOp, *, now_ms: int, result: str, error_code: str | None
) -> OpsApplied:
    return OpsApplied(
        op_id=op.op_id,
        group_id=user.group_id,
        device_id=user.device_id,
        server_seq=None,
        new_version=None,
        applied_at=now_ms,
        result=result,
        error_code=error_code,
    )


async def _duplicate_result(
    db: AsyncSession, *, user: CurrentUser, op: AppOp, previous: OpsApplied
) -> AppOpResultOut:
    if previous.group_id != user.group_id:
        return AppOpResultOut(op_id=op.op_id, status="rejected", error_code="CONFLICT")
    if previous.result == "rejected":
        return AppOpResultOut(
            op_id=op.op_id, status="rejected", error_code=previous.error_code
        )
    order_id: str | None = None
    if isinstance(op, CreateOrderOp):
        orders = (
            (await db.execute(select(Order).where(Order.group_id == user.group_id)))
            .scalars()
            .all()
        )
        order_id = next(
            (o.id for o in orders if load_costing_snapshot(o).get("client_op_id") == op.op_id),
            None,
        )
    return AppOpResultOut(op_id=op.op_id, status="duplicate", order_id=order_id)


async def _dispatch(
    db: AsyncSession, *, user: CurrentUser, op: AppOp, now_ms: int
) -> str | None:
    match op:
        case CreateOrderOp():
            return await _create_order(db, user=user, op=op, now_ms=now_ms)
        case SaveAllocationOp():
            await _save_allocation(db, user=user, op=op, now_ms=now_ms)
        case CancelOrderOp():
            await _cancel_order(db, user=user, op=op, now_ms=now_ms)
        case UpdateOrderOp():
            await _update_order(db, user=user, op=op, now_ms=now_ms)
        case CompleteOrderOp():
            await _complete_order(db, user=user, op=op, now_ms=now_ms)
        case AddProgressOp():
            await _add_progress(db, user=user, op=op, now_ms=now_ms)
        case PayMemberOp():
            await _pay_member(db, user=user, op=op, now_ms=now_ms)
        case AddMemberOp():
            await _add_member(db, user=user, op=op, now_ms=now_ms)
        case SetConsentOp():
            await _set_consent(db, user=user, op=op, now_ms=now_ms)
    return None


def _touch_order(db: AsyncSession, *, order: Order, now_ms: int) -> None:
    order.version += 1
    order.updated_at = now_ms
    _append_sync_change(
        db,
        group_id=order.group_id,
        entity="order",
        entity_id=order.id,
        owner_member_id=None,
        version=order.version,
        row=order,
        now_ms=now_ms,
    )


async def _audit_order(
    db: AsyncSession,
    *,
    user: CurrentUser,
    order: Order,
    action: str,
    after: dict[str, object] | None,
    now_ms: int,
) -> None:
    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind="human",
        action=action,
        entity="order",
        entity_id=order.id,
        before_data=None,
        after_data=after,
        device_id=user.device_id,
    )


async def _create_order(
    db: AsyncSession, *, user: CurrentUser, op: CreateOrderOp, now_ms: int
) -> str:
    lines = [line for line in op.allocations if line.units > 0]
    await require_group_members(
        db, group_id=user.group_id, member_ids={line.member_id for line in lines}
    )
    taken = list((await db.execute(select(Order.id))).scalars().all())
    order_id = next_order_id(taken) if op.order_id in taken else op.order_id
    snap = {
        "materials_paise": 0,
        "other_expenses_paise": 0,
        "unit": op.unit,
        "notes": op.notes or "",
        "client_op_id": op.op_id,
    }
    order = Order(
        id=order_id,
        group_id=user.group_id,
        product_name=op.product_name.strip(),
        product_name_ta=op.product_name_ta.strip() or op.product_name.strip(),
        quantity=op.quantity,
        order_value_paise=op.order_value_paise,
        rate_paise_per_unit=op.rate_paise_per_unit,
        buyer_name=op.buyer_name.strip() or None,
        buyer_phone=None,
        deadline=op.deadline,
        status="draft" if op.is_draft else "inProgress",
        intake_channel="voice" if op.by_voice else "manual",
        intake_transcript=op.transcript,
        intake_confidence_bps=None,
        costing_snapshot_json=dump_costing_snapshot(snap),
        version=0,
        created_at=min(now_ms, op.created_at),
        updated_at=now_ms,
        deleted_at=None,
        origin_device_id=user.device_id,
    )
    db.add(order)
    _touch_order(db, order=order, now_ms=now_ms)
    for line in lines:
        db.add(
            AllocationLine(
                id=f"al_{uuid.uuid4().hex[:16]}",
                group_id=user.group_id,
                order_id=order_id,
                member_id=line.member_id,
                units=line.units,
                reason_ta="தலைவர் ஒதுக்கீடு",
                reason_en="Leader allocation",
                allocation_version=1,
                version=1,
                created_at=now_ms,
                updated_at=now_ms,
                deleted_at=None,
                origin_device_id=user.device_id,
            )
        )
    await _audit_order(
        db,
        user=user,
        order=order,
        action="create_order",
        after={
            "product_name": order.product_name,
            "quantity": order.quantity,
            "buyer_name": order.buyer_name,
            "status": order.status,
        },
        now_ms=now_ms,
    )
    return order_id


async def _save_allocation(
    db: AsyncSession, *, user: CurrentUser, op: SaveAllocationOp, now_ms: int
) -> None:
    order = await _get_order(db, group_id=user.group_id, order_id=op.order_id)
    await require_group_members(
        db, group_id=user.group_id, member_ids={line.member_id for line in op.allocations}
    )
    if order.status == "draft":
        order.status = "inProgress"
        _touch_order(db, order=order, now_ms=now_ms)
    await update_order_allocation(
        db,
        user=user,
        order_id=order.id,
        payload=UpdateAllocationIn(
            lines=[
                AllocationLineIn(member_id=line.member_id, units=line.units)
                for line in op.allocations
            ]
        ),
        now_ms=now_ms,
    )


async def _units_done(db: AsyncSession, *, group_id: str, order_id: str) -> int:
    units = (
        (
            await db.execute(
                select(ProgressEntry.units).where(
                    ProgressEntry.order_id == order_id,
                    ProgressEntry.group_id == group_id,
                    ProgressEntry.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
    )
    return sum(units)


async def _cancel_order(
    db: AsyncSession, *, user: CurrentUser, op: CancelOrderOp, now_ms: int
) -> None:
    order = await _get_order(db, group_id=user.group_id, order_id=op.order_id)
    if await _units_done(db, group_id=user.group_id, order_id=order.id) > 0:
        raise AppError(
            code="ORDER_HAS_PROGRESS",
            message="An order with recorded work cannot be cancelled.",
            message_ta="வேலை பதிவான ஆர்டரை ரத்து செய்ய முடியாது.",
            status_code=status.HTTP_409_CONFLICT,
        )
    order.deleted_at = now_ms
    _touch_order(db, order=order, now_ms=now_ms)
    await _audit_order(
        db, user=user, order=order, action="cancel_order", after=None, now_ms=now_ms
    )


async def _update_order(
    db: AsyncSession, *, user: CurrentUser, op: UpdateOrderOp, now_ms: int
) -> None:
    order = await _get_order(db, group_id=user.group_id, order_id=op.order_id)
    order.buyer_name = op.buyer_name.strip() or None
    order.rate_paise_per_unit = op.rate_paise_per_unit
    order.order_value_paise = op.order_value_paise
    order.deadline = op.deadline
    order.costing_snapshot_json = dump_costing_snapshot(
        {**load_costing_snapshot(order), "notes": op.notes or ""}
    )
    _touch_order(db, order=order, now_ms=now_ms)
    await _audit_order(
        db,
        user=user,
        order=order,
        action="update_order",
        after={"status": order.status, "deadline": order.deadline},
        now_ms=now_ms,
    )
    has_ledger = (
        await db.execute(select(Ledger.id).where(Ledger.order_id == order.id))
    ).scalar_one_or_none()
    if has_ledger is not None:
        await refresh_server_ledger(db, order=order, now_ms=now_ms)


async def _complete_order(
    db: AsyncSession, *, user: CurrentUser, op: CompleteOrderOp, now_ms: int
) -> None:
    order = await _get_order(db, group_id=user.group_id, order_id=op.order_id)
    if await _units_done(db, group_id=user.group_id, order_id=order.id) < order.quantity:
        raise AppError(
            code="ORDER_NOT_FINISHED",
            message="All units must be done before the order is completed.",
            message_ta="எல்லா வேலையும் முடிந்த பிறகே ஆர்டரை முடிக்க முடியும்.",
            status_code=status.HTTP_409_CONFLICT,
        )
    set_order_status(order, "completed", now_ms=now_ms)
    _touch_order(db, order=order, now_ms=now_ms)
    await _audit_order(
        db,
        user=user,
        order=order,
        action="update_order",
        after={"status": order.status, "deadline": order.deadline},
        now_ms=now_ms,
    )


async def _add_progress(
    db: AsyncSession, *, user: CurrentUser, op: AddProgressOp, now_ms: int
) -> None:
    await require_group_members(db, group_id=user.group_id, member_ids={op.member_id})
    await record_dashboard_progress(
        db,
        user=user,
        order_id=op.order_id,
        payload=RecordProgressIn(
            member_id=op.member_id, units=op.units, notes=op.transcript or None
        ),
        now_ms=now_ms,
        channel=APP_CHANNEL,
        reported_at_ms=op.reported_at,
    )


async def _pay_member(
    db: AsyncSession, *, user: CurrentUser, op: PayMemberOp, now_ms: int
) -> None:
    """Simulated UPI payout of what is outstanding; the phone never sends an amount."""
    ledger_id = (
        await db.execute(
            select(Ledger.id).where(
                Ledger.order_id == op.order_id,
                Ledger.group_id == user.group_id,
                Ledger.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if ledger_id is None:
        raise _not_found("ledger", "பட்டுவாடா கணக்கு கிடைக்கவில்லை.")
    await pay_member_upi(
        db,
        ledger_id=ledger_id,
        member_id=op.member_id,
        upi_app=SIMULATED_UPI_APP,
        user=user,
        now_ms=now_ms,
    )


def _normalize_phone(raw: str) -> str:
    digits = re.sub(r"\D", "", raw)
    return f"+91{digits}" if len(digits) == 10 else f"+{digits}"


async def _add_member(
    db: AsyncSession, *, user: CurrentUser, op: AddMemberOp, now_ms: int
) -> None:
    name = op.display_name.strip()
    member = Member(
        id=op.member_id,
        group_id=user.group_id,
        display_name=name,
        display_name_ta=name,
        phone_e164=_normalize_phone(op.phone),
        role="member",
        skills_json=json.dumps(op.skills, ensure_ascii=False),
        daily_rate_units=DEFAULT_DAILY_RATE_UNITS,
        pin_hash="",
        active=True,
        version=1,
        created_at=now_ms,
        updated_at=now_ms,
        deleted_at=None,
        origin_device_id=user.device_id,
    )
    db.add(member)
    await db.flush()
    _append_sync_change(
        db,
        group_id=user.group_id,
        entity="member",
        entity_id=member.id,
        owner_member_id=member.id,
        version=1,
        row=member,
        now_ms=now_ms,
    )
    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind="human",
        action="add_member",
        entity="member",
        entity_id=member.id,
        before_data=None,
        after_data={"display_name": name, "role": member.role},
        device_id=user.device_id,
    )


async def _set_consent(
    db: AsyncSession, *, user: CurrentUser, op: SetConsentOp, now_ms: int
) -> None:
    await require_group_members(db, group_id=user.group_id, member_ids={op.member_id})
    db.add(
        Consent(
            id=f"con_{uuid.uuid4().hex[:14]}",
            group_id=user.group_id,
            member_id=op.member_id,
            purpose="cloud_ai",
            granted=op.granted,
            method=APP_CHANNEL,
            witness_profile_id=user.profile_id if user.profile_id != op.member_id else None,
            transcript_hash="app-consent",
            granted_at=now_ms,
            revoked_at=None if op.granted else now_ms,
            version=1,
            created_at=now_ms,
            updated_at=now_ms,
            deleted_at=None,
            origin_device_id=user.device_id,
        )
    )
