"""Build the phone's view of the group from the rows the website reads."""

from __future__ import annotations

import json
from collections.abc import Sequence
from typing import Any, Literal

from fastapi import status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.appsync.schemas import (
    AppActivityOut,
    AppAllocationOut,
    AppAnnouncementOut,
    AppGroupOut,
    AppMemberOut,
    AppOrderOut,
    AppPaymentOut,
    AppProgressOut,
    AppSnapshotOut,
)
from app.auth.deps import CurrentUser
from app.dashboard.service import (
    COMPLETED_ORDER_STATUSES,
    _load_cloud_ai_consents,
    load_costing_snapshot,
    order_completed_at_ms,
)
from app.errors import AppError
from app.ledger.server_ledger import load_member_balances
from app.models import (
    AllocationLine,
    Announcement,
    AuditLog,
    Group,
    Member,
    Order,
    PayoutBatch,
    PayoutTxn,
    ProgressEntry,
)

ACTIVITY_LIMIT = 100
ANNOUNCEMENT_LIMIT = 50
PROGRESS_LIMIT = 500
DEFAULT_UNIT = "pcs"


async def build_app_snapshot(
    db: AsyncSession, *, user: CurrentUser, now_ms: int
) -> AppSnapshotOut:
    group = (
        await db.execute(
            select(Group).where(Group.id == user.group_id, Group.deleted_at.is_(None))
        )
    ).scalar_one_or_none()
    if group is None:
        raise AppError(
            code="GROUP_NOT_FOUND",
            message="Group not found.",
            message_ta="குழு காணப்படவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )
    members = await _rows(
        db,
        select(Member)
        .where(Member.group_id == group.id, Member.deleted_at.is_(None))
        .order_by(Member.created_at.asc(), Member.id.asc()),
    )
    orders = await _rows(
        db,
        select(Order)
        .where(Order.group_id == group.id, Order.deleted_at.is_(None))
        .order_by(Order.created_at.desc(), Order.id.desc()),
    )
    progress = await _rows(
        db,
        select(ProgressEntry)
        .where(ProgressEntry.group_id == group.id, ProgressEntry.deleted_at.is_(None))
        .order_by(ProgressEntry.created_at.desc(), ProgressEntry.id.desc()),
    )
    order_ids = {o.id for o in orders}
    consents = await _load_cloud_ai_consents(db, group.id)
    leader = next((m for m in members if m.role == "leader"), None)
    return AppSnapshotOut(
        server_time_ms=now_ms,
        group=AppGroupOut(
            id=group.id,
            name=group.name,
            village=group.village,
            district=group.district,
            state=group.state,
            leader_id=leader.id if leader is not None else user.profile_id,
        ),
        members=[_member_out(m, consents.get(m.id, False)) for m in members],
        orders=await _orders_out(db, group_id=group.id, orders=orders, progress=progress),
        payments=await _payments_out(db, group_id=group.id, order_ids=order_ids),
        progress=[
            AppProgressOut(
                id=p.id,
                order_id=p.order_id,
                member_id=p.member_id,
                units=p.units,
                transcript=p.transcript or "",
                reported_at=p.created_at,
            )
            for p in progress[:PROGRESS_LIMIT]
            if p.order_id in order_ids
        ],
        announcements=await _announcements_out(db, group_id=group.id),
        activity=await _activity_out(db, group_id=group.id),
    )


async def _rows(db: AsyncSession, stmt: Any) -> Sequence[Any]:
    return (await db.execute(stmt)).scalars().all()


def _member_out(member: Member, consented: bool) -> AppMemberOut:
    try:
        raw_skills = json.loads(member.skills_json)
    except json.JSONDecodeError:
        raw_skills = []
    return AppMemberOut(
        id=member.id,
        display_name=member.display_name,
        display_name_ta=member.display_name_ta,
        role=member.role,
        skills=[str(s) for s in raw_skills] if isinstance(raw_skills, list) else [],
        phone_e164=member.phone_e164,
        active=member.active,
        cloud_ai_consented=consented,
    )


def _app_status(order: Order) -> Literal["draft", "active", "completed"]:
    if order.status == "draft":
        return "draft"
    return "completed" if order.status in COMPLETED_ORDER_STATUSES else "active"


async def _orders_out(
    db: AsyncSession,
    *,
    group_id: str,
    orders: Sequence[Order],
    progress: Sequence[ProgressEntry],
) -> list[AppOrderOut]:
    lines = await _rows(
        db,
        select(AllocationLine)
        .where(AllocationLine.group_id == group_id, AllocationLine.deleted_at.is_(None))
        .order_by(AllocationLine.created_at.asc(), AllocationLine.id.asc()),
    )
    latest: dict[str, int] = {}
    for line in lines:
        latest[line.order_id] = max(latest.get(line.order_id, 0), line.allocation_version)
    done: dict[str, dict[str, int]] = {}
    for entry in progress:
        by_member = done.setdefault(entry.order_id, {})
        by_member[entry.member_id] = by_member.get(entry.member_id, 0) + entry.units

    result: list[AppOrderOut] = []
    for order in orders:
        order_done = done.get(order.id, {})
        assigned = {
            line.member_id: line.units
            for line in lines
            if line.order_id == order.id
            and line.allocation_version == latest[order.id]
            and (line.units > 0 or order_done.get(line.member_id, 0) > 0)
        }
        # Work done without (or after losing) a share still counts towards the total.
        for member_id, units in order_done.items():
            assigned.setdefault(member_id, units)
        result.append(_order_out(order, assigned=assigned, done=order_done))
    return result


def _order_out(order: Order, *, assigned: dict[str, int], done: dict[str, int]) -> AppOrderOut:
    snap = load_costing_snapshot(order)
    app_status = _app_status(order)
    return AppOrderOut(
        id=order.id,
        product_name=order.product_name,
        product_name_ta=order.product_name_ta,
        quantity=order.quantity,
        unit=str(snap.get("unit") or DEFAULT_UNIT),
        rate_paise_per_unit=order.rate_paise_per_unit or 0,
        order_value_paise=order.order_value_paise,
        buyer_name=order.buyer_name or "",
        created_at=order.created_at,
        deadline=order.deadline,
        completed_at=order_completed_at_ms(order) if app_status == "completed" else None,
        status=app_status,
        intake_channel=order.intake_channel,
        transcript=order.intake_transcript,
        notes=str(snap["notes"]) if snap.get("notes") else None,
        allocations=[
            AppAllocationOut(
                member_id=member_id,
                assigned_units=units,
                completed_units=done.get(member_id, 0),
            )
            for member_id, units in assigned.items()
        ],
    )


async def _payments_out(
    db: AsyncSession, *, group_id: str, order_ids: set[str]
) -> list[AppPaymentOut]:
    balances = await load_member_balances(db, group_id=group_id)
    order_by_ledger = {b.ledger_id: b.order_id for b in balances}
    rows = (
        await db.execute(
            select(PayoutBatch.ledger_id, PayoutTxn)
            .join(PayoutTxn, PayoutTxn.batch_id == PayoutBatch.id)
            .where(PayoutBatch.group_id == group_id, PayoutTxn.status == "done")
            .order_by(PayoutTxn.updated_at.desc(), PayoutTxn.id.desc())
        )
    ).all()
    paid = [
        AppPaymentOut(
            id=txn.id,
            order_id=order_by_ledger[ledger_id],
            member_id=txn.member_id,
            amount_paise=txn.amount_paise,
            status="paid",
            paid_at=txn.updated_at,
            method="UPI",
        )
        for ledger_id, txn in rows
        if order_by_ledger.get(ledger_id) in order_ids
    ]
    due = [
        AppPaymentOut(
            id=f"due_{b.order_id}_{b.member_id}",
            order_id=b.order_id,
            member_id=b.member_id,
            amount_paise=b.outstanding_paise,
            status="due",
            paid_at=None,
            method="UPI",
        )
        for b in balances
        if b.outstanding_paise > 0 and b.order_id in order_ids
    ]
    return [*due, *paid]


async def _announcements_out(db: AsyncSession, *, group_id: str) -> list[AppAnnouncementOut]:
    rows = await _rows(
        db,
        select(Announcement)
        .where(Announcement.group_id == group_id, Announcement.deleted_at.is_(None))
        .order_by(Announcement.created_at.desc())
        .limit(ANNOUNCEMENT_LIMIT),
    )
    return [
        AppAnnouncementOut(
            id=r.id, text_ta=r.text_ta, text_en=r.text_en, created_at=r.created_at
        )
        for r in rows
    ]


def _optional_int(value: Any) -> int | None:
    return value if isinstance(value, int) and not isinstance(value, bool) else None


def _optional_str(value: Any) -> str | None:
    return value if isinstance(value, str) and value else None


async def _activity_out(db: AsyncSession, *, group_id: str) -> list[AppActivityOut]:
    rows = await _rows(
        db,
        select(AuditLog)
        .where(AuditLog.group_id == group_id)
        .order_by(AuditLog.at.desc(), AuditLog.id.desc())
        .limit(ACTIVITY_LIMIT),
    )
    items: list[AppActivityOut] = []
    for row in rows:
        try:
            after = json.loads(row.after_json or "{}")
        except json.JSONDecodeError:
            after = {}
        if not isinstance(after, dict):
            after = {}
        order_id = row.entity_id if row.entity == "order" else after.get("order_id")
        member_id = row.entity_id if row.entity == "member" else after.get("member_id")
        items.append(
            AppActivityOut(
                id=row.id,
                at=row.at,
                action=row.action,
                order_id=_optional_str(order_id),
                member_id=_optional_str(member_id),
                units=_optional_int(after.get("units")),
                amount_paise=_optional_int(after.get("amount_paise")),
            )
        )
    return items
