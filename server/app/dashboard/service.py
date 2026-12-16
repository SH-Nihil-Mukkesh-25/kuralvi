from __future__ import annotations

import json
import re
import uuid
from datetime import UTC, date, datetime
from typing import Any

from fastapi import status
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.auth.deps import CurrentUser
from app.dashboard.schemas import (
    CreateMemberIn,
    CreateOrderIn,
    DashboardActivityItemOut,
    DashboardAllocationLineOut,
    DashboardAllocationVersionOut,
    DashboardAnnouncementIn,
    DashboardAnnouncementOut,
    DashboardAnnouncementsOut,
    DashboardAuditOut,
    DashboardDailyProgressPointOut,
    DashboardGroupOut,
    DashboardKpisOut,
    DashboardMemberItemOut,
    DashboardMembersOut,
    DashboardOrderDetailOut,
    DashboardOrdersOut,
    DashboardOrderSummaryOut,
    DashboardProgressRowOut,
    DashboardProposalItemOut,
    DashboardSummaryOut,
    DecideProposalIn,
    RecordProgressIn,
    UpdateAllocationIn,
    UpdateGroupIn,
    UpdateMemberIn,
    UpdateOrderIn,
)
from app.domain.allocation import MemberCapacity, propose_allocation
from app.domain.forecast import MemberProgress, forecast_order
from app.domain.money import Err
from app.errors import AppError
from app.ledger.server_ledger import load_member_balances, refresh_server_ledger
from app.ledger.service import append_server_audit_log
from app.models import (
    AllocationLine,
    Announcement,
    AnnouncementReceipt,
    AuditLog,
    Consent,
    Device,
    Group,
    Ledger,
    LedgerLine,
    Member,
    OpsApplied,
    Order,
    ProgressEntry,
    Proposal,
    SyncChange,
)
from app.sync.service import serialize_row

# Drafts are not active work: the phone lists them on their own tab.
ACTIVE_ORDER_STATUSES = {"confirmed", "allocated", "inProgress", "delayed", "ready"}
COMPLETED_ORDER_STATUSES = {"completed", "delivered", "paid"}
REVENUE_WINDOW_MS = 30 * 86_400_000
FIRST_ORDER_NUMBER = 101
_ORDER_NUMBER_RE = re.compile(r"^ORD-(\d+)$")


def load_costing_snapshot(order: Order) -> dict[str, Any]:
    """Order extras that have no column of their own (materials, unit, notes, completion)."""
    try:
        snap = json.loads(order.costing_snapshot_json or "{}")
    except json.JSONDecodeError:
        return {}
    return snap if isinstance(snap, dict) else {}


def dump_costing_snapshot(snap: dict[str, Any]) -> str:
    return json.dumps(snap, separators=(",", ":"), sort_keys=True)


def order_completed_at_ms(order: Order) -> int:
    return int(load_costing_snapshot(order).get("completed_at", order.updated_at))


def set_order_status(order: Order, new_status: str, *, now_ms: int) -> None:
    """Change status and remember when the order was first completed."""
    if new_status in COMPLETED_ORDER_STATUSES:
        snap = load_costing_snapshot(order)
        if "completed_at" not in snap:
            order.costing_snapshot_json = dump_costing_snapshot({**snap, "completed_at": now_ms})
    order.status = new_status


def next_order_id(existing_ids: list[str]) -> str:
    """Next `ORD-NNNN`, the same highest-plus-one rule the phone uses offline."""
    numbers = [
        int(match.group(1))
        for match in (_ORDER_NUMBER_RE.match(oid) for oid in existing_ids)
        if match is not None
    ]
    return f"ORD-{max([FIRST_ORDER_NUMBER - 1, *numbers]) + 1:04d}"


def _member_map(members: list[Member]) -> dict[str, Member]:
    return {m.id: m for m in members}


def _forecast_for_order(
    *,
    order: Order,
    active_allocs: list[AllocationLine],
    progress_rows: list[ProgressEntry],
    members_by_id: dict[str, Member],
    today: date,
) -> tuple[list[DashboardProgressRowOut], int, int]:
    completed_by_member: dict[str, int] = {}
    last_report_by_member: dict[str, date] = {}
    for p in progress_rows:
        completed_by_member[p.member_id] = completed_by_member.get(p.member_id, 0) + p.units
        try:
            p_date = date.fromisoformat(p.work_date)
            prev = last_report_by_member.get(p.member_id)
            if prev is None or p_date > prev:
                last_report_by_member[p.member_id] = p_date
        except ValueError:
            pass

    created_d = datetime.fromtimestamp(order.created_at / 1000, tz=UTC).date()
    days_elapsed = max(1, (today - created_d).days)
    try:
        deadline_d = date.fromisoformat(order.deadline)
        days_remaining = max(0, (deadline_d - today).days)
    except ValueError:
        days_remaining = 0

    forecast_inputs: list[MemberProgress] = []
    for alloc in active_allocs:
        last_rep = last_report_by_member.get(alloc.member_id, created_d)
        forecast_inputs.append(
            MemberProgress(
                member_id=alloc.member_id,
                allocated_units=alloc.units,
                completed_units=completed_by_member.get(alloc.member_id, 0),
                days_since_last_report=max(0, (today - last_rep).days),
            )
        )

    fc_map: dict[str, tuple[int | None, bool, bool]] = {}
    if forecast_inputs:
        res = forecast_order(
            members=forecast_inputs,
            days_elapsed=days_elapsed,
            days_remaining=days_remaining,
        )
        if not isinstance(res, Err):
            for mf in res.value.members:
                fc_map[mf.member_id] = (mf.eta_days, mf.at_risk, mf.no_report_flag)

    rows: list[DashboardProgressRowOut] = []
    for alloc in active_allocs:
        mem = members_by_id.get(alloc.member_id)
        done = completed_by_member.get(alloc.member_id, 0)
        rem = max(0, alloc.units - done)
        eta_days, at_risk, no_report = fc_map.get(alloc.member_id, (0, False, False))
        risk = "behind" if (at_risk or no_report) else "on_track"
        rows.append(
            DashboardProgressRowOut(
                member_id=alloc.member_id,
                display_name=mem.display_name if mem else alloc.member_id,
                display_name_ta=mem.display_name_ta if mem else alloc.member_id,
                order_id=order.id,
                product_name=order.product_name,
                assigned_units=alloc.units,
                completed_units=done,
                daily_rate_units=mem.daily_rate_units if mem else 2,
                remaining_units=rem,
                days_remaining=days_remaining,
                eta_days=eta_days,
                risk=risk,
            )
        )
    rows.sort(key=lambda r: (0 if r.risk != "on_track" else 1, -r.remaining_units))
    return rows, days_elapsed, days_remaining


def _serialize_activity(
    row: AuditLog, members_by_id: dict[str, Member]
) -> DashboardActivityItemOut:
    actor_id = row.actor_profile_id or "system"
    actor = members_by_id.get(actor_id)
    actor_name = actor.display_name if actor is not None else actor_id
    return DashboardActivityItemOut(
        id=row.id,
        at=row.at,
        actor_profile_id=actor_id,
        actor_name=actor_name,
        actor_kind=row.actor_kind,
        action=row.action,
        entity=row.entity,
        entity_id=row.entity_id,
        after_json=row.after_json,
    )


async def _load_cloud_ai_consents(
    db: AsyncSession, group_id: str
) -> dict[str, bool]:
    consents = (
        await db.execute(
            select(Consent)
            .where(
                Consent.group_id == group_id,
                Consent.purpose == "cloud_ai",
                Consent.deleted_at.is_(None),
            )
            .order_by(Consent.updated_at.asc())
        )
    ).scalars().all()
    state: dict[str, bool] = {}
    for c in consents:
        state[c.member_id] = bool(c.granted and c.revoked_at is None)
    return state


async def build_dashboard_summary(
    db: AsyncSession, *, user: CurrentUser, now_ms: int
) -> DashboardSummaryOut:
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

    members = list(
        (
            await db.execute(
                select(Member).where(Member.group_id == user.group_id, Member.deleted_at.is_(None))
            )
        )
        .scalars()
        .all()
    )
    members_by_id = _member_map(members)
    consent_by_member = await _load_cloud_ai_consents(db, user.group_id)
    user_consented = consent_by_member.get(
        user.profile_id,
        any(consent_by_member.get(m.id, False) for m in members if m.role == "leader"),
    )

    orders = list(
        (
            await db.execute(
                select(Order)
                .where(Order.group_id == user.group_id, Order.deleted_at.is_(None))
                .order_by(Order.created_at.desc())
            )
        )
        .scalars()
        .all()
    )
    active_orders = [o for o in orders if o.status in ACTIVE_ORDER_STATUSES]

    today = datetime.now(tz=UTC).date()
    progress_rows: list[DashboardProgressRowOut] = []
    total_qty = 0
    total_done = 0

    for o in active_orders:
        allocs = list(
            (
                await db.execute(
                    select(AllocationLine).where(
                        AllocationLine.group_id == user.group_id,
                        AllocationLine.order_id == o.id,
                        AllocationLine.deleted_at.is_(None),
                    )
                )
            )
            .scalars()
            .all()
        )
        latest_ver = max((a.allocation_version for a in allocs), default=0)
        active_allocs = [a for a in allocs if a.allocation_version == latest_ver]
        p_entries = list(
            (
                await db.execute(
                    select(ProgressEntry).where(
                        ProgressEntry.group_id == user.group_id,
                        ProgressEntry.order_id == o.id,
                        ProgressEntry.deleted_at.is_(None),
                    )
                )
            )
            .scalars()
            .all()
        )
        rows, _, _ = _forecast_for_order(
            order=o,
            active_allocs=active_allocs,
            progress_rows=p_entries,
            members_by_id=members_by_id,
            today=today,
        )
        progress_rows.extend(rows)
        total_qty += o.quantity
        total_done += sum(p.units for p in p_entries)

    group_progress_pct = int((total_done * 100) / total_qty) if total_qty > 0 else 0

    ledgers = list(
        (
            await db.execute(
                select(Ledger).where(Ledger.group_id == user.group_id, Ledger.deleted_at.is_(None))
            )
        )
        .scalars()
        .all()
    )
    total_earnings_month_paise = sum(ln.total_net_paise for ln in ledgers)
    pending_payments_paise = sum(
        b.outstanding_paise for b in await load_member_balances(db, group_id=user.group_id)
    )
    revenue_month_paise = sum(
        o.order_value_paise
        for o in orders
        if o.status in COMPLETED_ORDER_STATUSES
        and order_completed_at_ms(o) >= now_ms - REVENUE_WINDOW_MS
    )

    audits = list(
        (
            await db.execute(
                select(AuditLog)
                .where(AuditLog.group_id == user.group_id)
                .order_by(AuditLog.at.desc(), AuditLog.id.desc())
                .limit(15)
            )
        )
        .scalars()
        .all()
    )
    proposals = list(
        (
            await db.execute(
                select(Proposal)
                .where(
                    Proposal.group_id == user.group_id,
                    Proposal.status == "pending",
                    Proposal.deleted_at.is_(None),
                )
                .order_by(Proposal.created_at.desc())
                .limit(10)
            )
        )
        .scalars()
        .all()
    )
    inbox: list[DashboardProposalItemOut] = []
    for prop in proposals:
        try:
            reasons = json.loads(prop.reasons_json)
        except json.JSONDecodeError:
            reasons = {}
        if isinstance(reasons, dict):
            r_ta = str(reasons.get("ta") or reasons.get("summary") or prop.kind)
            r_en = str(reasons.get("en") or reasons.get("summary") or prop.kind)
        elif isinstance(reasons, list) and reasons:
            r_ta = str(reasons[0])
            r_en = str(reasons[0])
        else:
            r_ta = prop.kind
            r_en = prop.kind
        inbox.append(
            DashboardProposalItemOut(
                id=prop.id,
                order_id=prop.order_id,
                kind=prop.kind,
                status=prop.status,
                reason_ta=r_ta,
                reason_en=r_en,
                created_at=prop.created_at,
            )
        )

    latest_op_at = (
        await db.execute(
            select(OpsApplied.applied_at)
            .where(OpsApplied.group_id == user.group_id)
            .order_by(OpsApplied.applied_at.desc())
            .limit(1)
        )
    ).scalar_one_or_none()
    latest_dev_at = (
        await db.execute(
            select(Device.last_seen_at)
            .where(Device.group_id == user.group_id)
            .order_by(Device.last_seen_at.desc())
            .limit(1)
        )
    ).scalar_one_or_none()
    last_synced = max(
        [ts for ts in (latest_op_at, latest_dev_at, group.updated_at) if ts is not None],
        default=now_ms,
    )

    return DashboardSummaryOut(
        group=DashboardGroupOut(
            id=group.id,
            name=group.name,
            village=group.village,
            district=group.district,
            language=group.language,
            cloud_ai_consented=user_consented,
        ),
        kpis=DashboardKpisOut(
            active_orders_count=len(active_orders),
            group_progress_pct=group_progress_pct,
            total_earnings_month_paise=total_earnings_month_paise,
            pending_payments_paise=pending_payments_paise,
            revenue_month_paise=revenue_month_paise,
        ),
        production_progress=progress_rows,
        recent_activity=[_serialize_activity(a, members_by_id) for a in audits],
        agent_inbox=inbox,
        last_synced_at_ms=last_synced,
        server_time_ms=now_ms,
    )


async def list_dashboard_orders(db: AsyncSession, *, user: CurrentUser) -> DashboardOrdersOut:
    orders = list(
        (
            await db.execute(
                select(Order)
                .where(Order.group_id == user.group_id, Order.deleted_at.is_(None))
                .order_by(Order.created_at.desc())
            )
        )
        .scalars()
        .all()
    )
    items: list[DashboardOrderSummaryOut] = []
    for o in orders:
        p_entries = list(
            (
                await db.execute(
                    select(ProgressEntry).where(
                        ProgressEntry.group_id == user.group_id,
                        ProgressEntry.order_id == o.id,
                        ProgressEntry.deleted_at.is_(None),
                    )
                )
            )
            .scalars()
            .all()
        )
        done = sum(p.units for p in p_entries)
        pct = min(100, int((done * 100) / o.quantity)) if o.quantity > 0 else 0
        items.append(
            DashboardOrderSummaryOut(
                id=o.id,
                product_name=o.product_name,
                product_name_ta=o.product_name_ta,
                quantity=o.quantity,
                completed_units=done,
                progress_pct=pct,
                order_value_paise=o.order_value_paise,
                rate_paise_per_unit=int(o.rate_paise_per_unit or 0),
                buyer_name=o.buyer_name or "Buyer",
                deadline=o.deadline,
                status=o.status,
                created_at=o.created_at,
            )
        )
    return DashboardOrdersOut(items=items)


async def get_dashboard_order_detail(
    db: AsyncSession, *, user: CurrentUser, order_id: str
) -> DashboardOrderDetailOut:
    order = (
        await db.execute(
            select(Order).where(
                Order.id == order_id, Order.group_id == user.group_id, Order.deleted_at.is_(None)
            )
        )
    ).scalar_one_or_none()
    if order is None:
        raise AppError(
            code="ORDER_NOT_FOUND",
            message="Order not found.",
            message_ta="ஆர்டர் காணப்படவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )

    members = list(
        (
            await db.execute(
                select(Member).where(Member.group_id == user.group_id, Member.deleted_at.is_(None))
            )
        )
        .scalars()
        .all()
    )
    members_by_id = _member_map(members)
    leader_name = next((m.display_name for m in members if m.role == "leader"), "Leader")

    allocs = list(
        (
            await db.execute(
                select(AllocationLine)
                .where(
                    AllocationLine.group_id == user.group_id,
                    AllocationLine.order_id == order.id,
                    AllocationLine.deleted_at.is_(None),
                )
                .order_by(AllocationLine.allocation_version.asc(), AllocationLine.member_id.asc())
            )
        )
        .scalars()
        .all()
    )
    by_version: dict[int, list[AllocationLine]] = {}
    for a in allocs:
        by_version.setdefault(a.allocation_version, []).append(a)

    versions_out: list[DashboardAllocationVersionOut] = []
    prev_map: dict[str, int] = {}
    for ver in sorted(by_version):
        lines_ver = by_version[ver]
        lines_out: list[DashboardAllocationLineOut] = []
        for ln in lines_ver:
            mem = members_by_id.get(ln.member_id)
            prev_u = prev_map.get(ln.member_id) if ver > 1 else None
            delta = ln.units - (prev_u or 0) if ver > 1 else 0
            lines_out.append(
                DashboardAllocationLineOut(
                    member_id=ln.member_id,
                    member_name=mem.display_name if mem else ln.member_id,
                    units=ln.units,
                    prev_units=prev_u,
                    delta=delta,
                    reason_en=ln.reason_en,
                    reason_ta=ln.reason_ta,
                )
            )
        prev_map = {ln.member_id: ln.units for ln in lines_ver}
        versions_out.append(
            DashboardAllocationVersionOut(
                version=ver,
                created_at=min(ln.created_at for ln in lines_ver),
                approved_by_name=leader_name,
                lines=lines_out,
            )
        )

    p_entries = list(
        (
            await db.execute(
                select(ProgressEntry)
                .where(
                    ProgressEntry.group_id == user.group_id,
                    ProgressEntry.order_id == order.id,
                    ProgressEntry.deleted_at.is_(None),
                )
                .order_by(ProgressEntry.work_date.asc(), ProgressEntry.created_at.asc())
            )
        )
        .scalars()
        .all()
    )
    by_day: dict[str, int] = {}
    for p in p_entries:
        by_day[p.work_date] = by_day.get(p.work_date, 0) + p.units
    daily_points: list[DashboardDailyProgressPointOut] = []
    cumulative = 0
    for d in sorted(by_day):
        cumulative += by_day[d]
        daily_points.append(
            DashboardDailyProgressPointOut(
                work_date=d, daily_units=by_day[d], cumulative_units=cumulative
            )
        )

    latest_ver = max(by_version.keys(), default=0)
    active_allocs = by_version.get(latest_ver, [])
    member_rows, days_elapsed, days_remaining = _forecast_for_order(
        order=order,
        active_allocs=active_allocs,
        progress_rows=p_entries,
        members_by_id=members_by_id,
        today=datetime.now(tz=UTC).date(),
    )

    try:
        snap = json.loads(order.costing_snapshot_json or "{}")
    except json.JSONDecodeError:
        snap = {}

    audits = list(
        (
            await db.execute(
                select(AuditLog)
                .where(AuditLog.group_id == user.group_id, AuditLog.entity_id == order.id)
                .order_by(AuditLog.at.desc())
                .limit(30)
            )
        )
        .scalars()
        .all()
    )

    pct = min(100, int((cumulative * 100) / order.quantity)) if order.quantity > 0 else 0
    return DashboardOrderDetailOut(
        order=DashboardOrderSummaryOut(
            id=order.id,
            product_name=order.product_name,
            product_name_ta=order.product_name_ta,
            quantity=order.quantity,
            completed_units=cumulative,
            progress_pct=pct,
            order_value_paise=order.order_value_paise,
            rate_paise_per_unit=order.rate_paise_per_unit or 0,
            buyer_name=order.buyer_name or "Buyer",
            deadline=order.deadline,
            status=order.status,
            created_at=order.created_at,
        ),
        materials_paise=int(snap.get("materials_paise", 0)),
        other_expenses_paise=int(snap.get("other_expenses_paise", 0)),
        days_elapsed=days_elapsed,
        days_remaining=days_remaining,
        notes=str(snap["notes"]) if snap.get("notes") else None,
        allocation_versions=versions_out,
        daily_progress=daily_points,
        member_progress=member_rows,
        activity=[_serialize_activity(a, members_by_id) for a in audits],
    )


async def list_dashboard_members(db: AsyncSession, *, user: CurrentUser) -> DashboardMembersOut:
    members = list(
        (
            await db.execute(
                select(Member)
                .where(Member.group_id == user.group_id, Member.deleted_at.is_(None))
                .order_by(Member.created_at.asc())
            )
        )
        .scalars()
        .all()
    )
    consents = await _load_cloud_ai_consents(db, user.group_id)

    allocs = list(
        (
            await db.execute(
                select(AllocationLine).where(
                    AllocationLine.group_id == user.group_id, AllocationLine.deleted_at.is_(None)
                )
            )
        )
        .scalars()
        .all()
    )
    latest_by_order: dict[str, int] = {}
    for a in allocs:
        latest_by_order[a.order_id] = max(
            latest_by_order.get(a.order_id, 0), a.allocation_version
        )
    assigned_by_member: dict[str, int] = {}
    for a in allocs:
        if a.allocation_version == latest_by_order.get(a.order_id):
            assigned_by_member[a.member_id] = assigned_by_member.get(a.member_id, 0) + a.units

    p_entries = list(
        (
            await db.execute(
                select(ProgressEntry).where(
                    ProgressEntry.group_id == user.group_id, ProgressEntry.deleted_at.is_(None)
                )
            )
        )
        .scalars()
        .all()
    )
    done_by_member: dict[str, int] = {}
    for p in p_entries:
        done_by_member[p.member_id] = done_by_member.get(p.member_id, 0) + p.units

    ledger_lines = list(
        (
            await db.execute(
                select(LedgerLine).where(
                    LedgerLine.group_id == user.group_id, LedgerLine.deleted_at.is_(None)
                )
            )
        )
        .scalars()
        .all()
    )
    earned_by_member: dict[str, int] = {}
    for ln in ledger_lines:
        if ln.member_id is not None:
            earned_by_member[ln.member_id] = (
                earned_by_member.get(ln.member_id, 0) + ln.amount_paise
            )

    devices = list(
        (
            await db.execute(select(Device).where(Device.group_id == user.group_id))
        )
        .scalars()
        .all()
    )
    last_seen_by_member: dict[str, int] = {}
    for d in devices:
        try:
            pids = json.loads(d.profile_ids_json)
        except json.JSONDecodeError:
            pids = []
        if isinstance(pids, list):
            for pid in pids:
                spid = str(pid)
                prev = last_seen_by_member.get(spid)
                if prev is None or d.last_seen_at > prev:
                    last_seen_by_member[spid] = d.last_seen_at

    return DashboardMembersOut(
        items=[
            DashboardMemberItemOut(
                id=m.id,
                display_name=m.display_name,
                display_name_ta=m.display_name_ta,
                role=m.role,
                daily_rate_units=m.daily_rate_units,
                active=m.active,
                assigned_units=assigned_by_member.get(m.id, 0),
                completed_units=done_by_member.get(m.id, 0),
                total_earned_paise=earned_by_member.get(m.id, 0),
                cloud_ai_consented=consents.get(m.id, False),
                last_seen_at=last_seen_by_member.get(m.id),
            )
            for m in members
        ]
    )


async def list_dashboard_audit(db: AsyncSession, *, user: CurrentUser) -> DashboardAuditOut:
    members = list(
        (
            await db.execute(
                select(Member).where(Member.group_id == user.group_id, Member.deleted_at.is_(None))
            )
        )
        .scalars()
        .all()
    )
    members_by_id = _member_map(members)
    rows = list(
        (
            await db.execute(
                select(AuditLog)
                .where(AuditLog.group_id == user.group_id)
                .order_by(AuditLog.at.desc(), AuditLog.id.desc())
                .limit(200)
            )
        )
        .scalars()
        .all()
    )
    return DashboardAuditOut(items=[_serialize_activity(r, members_by_id) for r in rows])


async def list_dashboard_announcements(
    db: AsyncSession, *, user: CurrentUser
) -> DashboardAnnouncementsOut:
    rows = list(
        (
            await db.execute(
                select(Announcement)
                .where(Announcement.group_id == user.group_id, Announcement.deleted_at.is_(None))
                .order_by(Announcement.created_at.desc())
                .limit(50)
            )
        )
        .scalars()
        .all()
    )
    return DashboardAnnouncementsOut(
        items=[
            DashboardAnnouncementOut(
                id=r.id,
                author_profile_id=r.author_profile_id,
                text_ta=r.text_ta,
                text_en=r.text_en,
                created_at=r.created_at,
            )
            for r in rows
        ]
    )


async def create_dashboard_announcement(
    db: AsyncSession,
    *,
    user: CurrentUser,
    payload: DashboardAnnouncementIn,
    now_ms: int,
) -> DashboardAnnouncementOut:
    ann_id = f"ann_{uuid.uuid4().hex[:16]}"
    row = Announcement(
        id=ann_id,
        group_id=user.group_id,
        author_profile_id=user.profile_id,
        text_ta=payload.text_ta.strip(),
        text_en=payload.text_en.strip(),
        audio_ref=None,
        version=1,
        created_at=now_ms,
        updated_at=now_ms,
        deleted_at=None,
        origin_device_id=user.device_id,
    )
    db.add(row)
    db.add(
        SyncChange(
            group_id=user.group_id,
            entity="announcement",
            entity_id=row.id,
            owner_member_id=None,
            version=1,
            data_json=json.dumps(serialize_row(row), separators=(",", ":"), sort_keys=True),
            deleted=False,
            created_at=now_ms,
        )
    )

    members = list(
        (
            await db.execute(
                select(Member).where(Member.group_id == user.group_id, Member.deleted_at.is_(None))
            )
        )
        .scalars()
        .all()
    )
    for m in members:
        rec = AnnouncementReceipt(
            id=f"rec_{uuid.uuid4().hex[:16]}",
            group_id=user.group_id,
            announcement_id=row.id,
            member_id=m.id,
            delivered_at=None,
            heard_at=None,
            version=1,
            created_at=now_ms,
            updated_at=now_ms,
            deleted_at=None,
            origin_device_id=user.device_id,
        )
        db.add(rec)
        db.add(
            SyncChange(
                group_id=user.group_id,
                entity="announcement_receipt",
                entity_id=rec.id,
                owner_member_id=m.id,
                version=1,
                data_json=json.dumps(serialize_row(rec), separators=(",", ":"), sort_keys=True),
                deleted=False,
                created_at=now_ms,
            )
        )

    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind="human",
        action="publish_announcement",
        entity="announcement",
        entity_id=row.id,
        before_data=None,
        after_data={"text_en": row.text_en, "text_ta": row.text_ta},
        device_id=user.device_id,
    )
    await db.commit()
    return DashboardAnnouncementOut(
        id=row.id,
        author_profile_id=row.author_profile_id,
        text_ta=row.text_ta,
        text_en=row.text_en,
        created_at=row.created_at,
    )


def _append_sync_change(
    db: AsyncSession,
    *,
    group_id: str,
    entity: str,
    entity_id: str,
    owner_member_id: str | None,
    version: int,
    row: Any,
    now_ms: int,
) -> None:
    db.add(
        SyncChange(
            group_id=group_id,
            entity=entity,
            entity_id=entity_id,
            owner_member_id=owner_member_id,
            version=version,
            data_json=json.dumps(serialize_row(row), separators=(",", ":"), sort_keys=True),
            deleted=False,
            created_at=now_ms,
        )
    )


def _proportional_allocation_fallback(
    members: list[Member],
    quantity: int,
) -> list[tuple[Member, int]]:
    eligible = [m for m in members if m.active] or members
    if not eligible:
        return []
    weights = [max(1, m.daily_rate_units) for m in eligible]
    total_w = sum(weights)
    units = [(quantity * w) // total_w for w in weights]
    rem = quantity - sum(units)
    idx = 0
    while rem > 0:
        units[idx % len(eligible)] += 1
        rem -= 1
        idx += 1
    return list(zip(eligible, units, strict=True))


async def create_dashboard_order(
    db: AsyncSession,
    *,
    user: CurrentUser,
    payload: CreateOrderIn,
    now_ms: int,
) -> DashboardOrderSummaryOut:
    existing_orders = list(
        (
            await db.execute(
                select(Order.id)  # ids are unique across every group
            )
        )
        .scalars()
        .all()
    )
    order_id = next_order_id(existing_orders)

    product_en = payload.product_name.strip()
    product_ta = payload.product_name_ta.strip() or product_en
    snap: dict[str, Any] = {
        "materials_paise": payload.materials_paise,
        "other_expenses_paise": payload.other_expenses_paise,
    }
    if payload.notes and payload.notes.strip():
        snap["notes"] = payload.notes.strip()

    order_row = Order(
        id=order_id,
        group_id=user.group_id,
        product_name=product_en,
        product_name_ta=product_ta,
        quantity=payload.quantity,
        order_value_paise=payload.order_value_paise,
        rate_paise_per_unit=payload.rate_paise_per_unit,
        buyer_name=payload.buyer_name.strip(),
        buyer_phone=payload.buyer_phone.strip() if payload.buyer_phone else None,
        deadline=payload.deadline.strip(),
        status="inProgress" if payload.auto_allocate else "draft",
        intake_channel="web",
        intake_transcript=None,
        intake_confidence_bps=None,
        costing_snapshot_json=json.dumps(snap, separators=(",", ":"), sort_keys=True),
        version=1,
        created_at=now_ms,
        updated_at=now_ms,
        deleted_at=None,
        origin_device_id=user.device_id,
    )
    db.add(order_row)
    _append_sync_change(
        db,
        group_id=user.group_id,
        entity="order",
        entity_id=order_row.id,
        owner_member_id=None,
        version=1,
        row=order_row,
        now_ms=now_ms,
    )

    if payload.auto_allocate:
        members = list(
            (
                await db.execute(
                    select(Member).where(
                        Member.group_id == user.group_id,
                        Member.active.is_(True),
                        Member.deleted_at.is_(None),
                    )
                )
            )
            .scalars()
            .all()
        )
        if members:
            try:
                dl = date.fromisoformat(order_row.deadline)
                avail_days = max(1, (dl - datetime.now(tz=UTC).date()).days)
            except ValueError:
                avail_days = 14
            caps = [
                MemberCapacity(
                    member_id=m.id,
                    name=m.display_name,
                    daily_rate_units=max(1, m.daily_rate_units),
                    available_days=avail_days,
                    capacity_units=max(1, m.daily_rate_units * avail_days),
                )
                for m in members
            ]
            res = propose_allocation(members=caps, quantity=payload.quantity, fairness_cap_bps=2500)
            if not isinstance(res, Err):
                alloc_pairs = [
                    (ln.member_id, ln.units, ln.reason_en, f"திறன் அடிப்படையில் {ln.units} ஒதுக்கீடு")
                    for ln in res.value.lines
                    if ln.units > 0
                ]
            else:
                alloc_pairs = [
                    (
                        m.id,
                        units,
                        f"Proportional split ({m.daily_rate_units}/day)",
                        f"தினசரி திறன் அடிப்படையில் {units}",
                    )
                    for m, units in _proportional_allocation_fallback(members, payload.quantity)
                    if units > 0
                ]
            for mid, u, r_en, r_ta in alloc_pairs:
                line = AllocationLine(
                    id=f"al_{uuid.uuid4().hex[:16]}",
                    group_id=user.group_id,
                    order_id=order_row.id,
                    member_id=mid,
                    units=u,
                    reason_ta=r_ta,
                    reason_en=r_en,
                    allocation_version=1,
                    version=1,
                    created_at=now_ms,
                    updated_at=now_ms,
                    deleted_at=None,
                    origin_device_id=user.device_id,
                )
                db.add(line)
                _append_sync_change(
                    db,
                    group_id=user.group_id,
                    entity="allocation_line",
                    entity_id=line.id,
                    owner_member_id=mid,
                    version=1,
                    row=line,
                    now_ms=now_ms,
                )

    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind="human",
        action="create_order",
        entity="order",
        entity_id=order_row.id,
        before_data=None,
        after_data={
            "product_name": order_row.product_name,
            "quantity": order_row.quantity,
            "buyer_name": order_row.buyer_name,
            "status": order_row.status,
        },
        device_id=user.device_id,
    )
    await db.commit()
    return DashboardOrderSummaryOut(
        id=order_row.id,
        product_name=order_row.product_name,
        product_name_ta=order_row.product_name_ta,
        quantity=order_row.quantity,
        completed_units=0,
        progress_pct=0,
        order_value_paise=order_row.order_value_paise,
        rate_paise_per_unit=order_row.rate_paise_per_unit or 0,
        buyer_name=order_row.buyer_name or "Buyer",
        deadline=order_row.deadline,
        status=order_row.status,
        created_at=order_row.created_at,
    )


async def update_dashboard_order(
    db: AsyncSession,
    *,
    user: CurrentUser,
    order_id: str,
    payload: UpdateOrderIn,
    now_ms: int,
) -> DashboardOrderSummaryOut:
    order_row = (
        await db.execute(
            select(Order).where(
                Order.id == order_id,
                Order.group_id == user.group_id,
                Order.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if order_row is None:
        raise AppError(
            code="ORDER_NOT_FOUND",
            message="Order not found.",
            message_ta="ஆர்டர் காணப்படவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )

    before_status = order_row.status
    if payload.status is not None:
        set_order_status(order_row, payload.status.strip(), now_ms=now_ms)
    if payload.buyer_name is not None:
        order_row.buyer_name = payload.buyer_name.strip()
    if payload.deadline is not None:
        order_row.deadline = payload.deadline.strip()
    if payload.notes is not None:
        try:
            snap = json.loads(order_row.costing_snapshot_json or "{}")
        except json.JSONDecodeError:
            snap = {}
        snap["notes"] = payload.notes.strip()
        order_row.costing_snapshot_json = json.dumps(snap, separators=(",", ":"), sort_keys=True)
    order_row.version += 1
    order_row.updated_at = now_ms

    _append_sync_change(
        db,
        group_id=user.group_id,
        entity="order",
        entity_id=order_row.id,
        owner_member_id=None,
        version=order_row.version,
        row=order_row,
        now_ms=now_ms,
    )
    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind="human",
        action="update_order",
        entity="order",
        entity_id=order_row.id,
        before_data={"status": before_status},
        after_data={"status": order_row.status, "deadline": order_row.deadline},
        device_id=user.device_id,
    )
    await db.commit()

    p_entries = list(
        (
            await db.execute(
                select(ProgressEntry).where(
                    ProgressEntry.group_id == user.group_id,
                    ProgressEntry.order_id == order_row.id,
                    ProgressEntry.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
    )
    done = sum(p.units for p in p_entries)
    pct = min(100, int((done * 100) / order_row.quantity)) if order_row.quantity > 0 else 0
    return DashboardOrderSummaryOut(
        id=order_row.id,
        product_name=order_row.product_name,
        product_name_ta=order_row.product_name_ta,
        quantity=order_row.quantity,
        completed_units=done,
        progress_pct=pct,
        order_value_paise=order_row.order_value_paise,
        rate_paise_per_unit=order_row.rate_paise_per_unit or 0,
        buyer_name=order_row.buyer_name or "Buyer",
        deadline=order_row.deadline,
        status=order_row.status,
        created_at=order_row.created_at,
    )


async def update_order_allocation(
    db: AsyncSession,
    *,
    user: CurrentUser,
    order_id: str,
    payload: UpdateAllocationIn,
    now_ms: int,
) -> DashboardOrderDetailOut:
    order_row = (
        await db.execute(
            select(Order).where(
                Order.id == order_id,
                Order.group_id == user.group_id,
                Order.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if order_row is None:
        raise AppError(
            code="ORDER_NOT_FOUND",
            message="Order not found.",
            message_ta="ஆர்டர் காணப்படவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )

    existing_allocs = list(
        (
            await db.execute(
                select(AllocationLine).where(
                    AllocationLine.group_id == user.group_id,
                    AllocationLine.order_id == order_id,
                    AllocationLine.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
    )
    next_ver = max((a.allocation_version for a in existing_allocs), default=0) + 1
    for ln in payload.lines:
        row = AllocationLine(
            id=f"al_{uuid.uuid4().hex[:16]}",
            group_id=user.group_id,
            order_id=order_id,
            member_id=ln.member_id,
            units=ln.units,
            reason_ta=ln.reason_ta,
            reason_en=ln.reason_en,
            allocation_version=next_ver,
            version=1,
            created_at=now_ms,
            updated_at=now_ms,
            deleted_at=None,
            origin_device_id=user.device_id,
        )
        db.add(row)
        _append_sync_change(
            db,
            group_id=user.group_id,
            entity="allocation_line",
            entity_id=row.id,
            owner_member_id=ln.member_id,
            version=1,
            row=row,
            now_ms=now_ms,
        )

    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind="human",
        action="update_allocation",
        entity="order",
        entity_id=order_id,
        before_data={"allocation_version": next_ver - 1},
        after_data={"allocation_version": next_ver, "line_count": len(payload.lines)},
        device_id=user.device_id,
    )
    await db.commit()
    return await get_dashboard_order_detail(db, user=user, order_id=order_id)


async def record_dashboard_progress(
    db: AsyncSession,
    *,
    user: CurrentUser,
    order_id: str,
    payload: RecordProgressIn,
    now_ms: int,
    channel: str = "web_leader",
    reported_at_ms: int | None = None,
) -> DashboardOrderDetailOut:
    order_row = (
        await db.execute(
            select(Order).where(
                Order.id == order_id,
                Order.group_id == user.group_id,
                Order.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if order_row is None:
        raise AppError(
            code="ORDER_NOT_FOUND",
            message="Order not found.",
            message_ta="ஆர்டர் காணப்படவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )

    entry_at_ms = min(now_ms, reported_at_ms) if reported_at_ms is not None else now_ms
    entry_date = datetime.fromtimestamp(entry_at_ms / 1000, tz=UTC).date().isoformat()
    work_date = (payload.work_date or entry_date).strip()
    entry = ProgressEntry(
        id=f"prg_{uuid.uuid4().hex[:16]}",
        group_id=user.group_id,
        order_id=order_id,
        member_id=payload.member_id,
        work_date=work_date,
        units=payload.units,
        accepted_units=payload.units,
        channel=channel,
        transcript=payload.notes,
        stt_confidence_bps=None,
        reported_by_profile_id=user.profile_id,
        version=1,
        created_at=entry_at_ms,
        updated_at=now_ms,
        deleted_at=None,
        origin_device_id=user.device_id,
    )
    db.add(entry)
    _append_sync_change(
        db,
        group_id=user.group_id,
        entity="progress_entry",
        entity_id=entry.id,
        owner_member_id=payload.member_id,
        version=1,
        row=entry,
        now_ms=now_ms,
    )

    if order_row.status in {"draft", "confirmed", "allocated"}:
        order_row.status = "inProgress"
        order_row.version += 1
        order_row.updated_at = now_ms
    await db.flush()
    total_done = (
        await db.execute(
            select(func.coalesce(func.sum(ProgressEntry.units), 0)).where(
                ProgressEntry.group_id == user.group_id,
                ProgressEntry.order_id == order_id,
                ProgressEntry.deleted_at.is_(None),
            )
        )
    ).scalar_one()
    if int(total_done) >= order_row.quantity and (
        order_row.status not in COMPLETED_ORDER_STATUSES
    ):
        set_order_status(order_row, "completed", now_ms=now_ms)
        order_row.version += 1
        order_row.updated_at = now_ms
    await refresh_server_ledger(db, order=order_row, now_ms=now_ms)

    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind="human",
        action="record_progress",
        entity="order",
        entity_id=order_id,
        before_data=None,
        after_data={
            "member_id": payload.member_id,
            "order_id": order_id,
            "units": payload.units,
            "work_date": work_date,
        },
        device_id=user.device_id,
    )
    await db.commit()
    return await get_dashboard_order_detail(db, user=user, order_id=order_id)


async def create_dashboard_member(
    db: AsyncSession,
    *,
    user: CurrentUser,
    payload: CreateMemberIn,
    now_ms: int,
) -> DashboardMemberItemOut:
    name_en = payload.display_name.strip()
    name_ta = payload.display_name_ta.strip() or name_en
    slug = "".join(ch for ch in name_en.lower() if ch.isalnum())[:10] or "member"
    mem_id = f"mem_{slug}_{uuid.uuid4().hex[:6]}"
    member_row = Member(
        id=mem_id,
        group_id=user.group_id,
        display_name=name_en,
        display_name_ta=name_ta,
        phone_e164=payload.phone_e164.strip(),
        role=payload.role.strip() or "member",
        skills_json='["stitching"]',
        daily_rate_units=payload.daily_rate_units,
        pin_hash="",
        failed_pin_attempts=0,
        locked_until_ms=None,
        voice_name_audio_ref=None,
        active=True,
        version=1,
        created_at=now_ms,
        updated_at=now_ms,
        deleted_at=None,
        origin_device_id=user.device_id,
    )
    db.add(member_row)
    _append_sync_change(
        db,
        group_id=user.group_id,
        entity="member",
        entity_id=mem_id,
        owner_member_id=mem_id,
        version=1,
        row=member_row,
        now_ms=now_ms,
    )
    if payload.cloud_ai_consented:
        db.add(
            Consent(
                id=f"con_{uuid.uuid4().hex[:14]}",
                group_id=user.group_id,
                member_id=mem_id,
                purpose="cloud_ai",
                granted=True,
                method="web_leader",
                witness_profile_id=user.profile_id,
                transcript_hash="web-consent",
                granted_at=now_ms,
                revoked_at=None,
                version=1,
                created_at=now_ms,
                updated_at=now_ms,
                deleted_at=None,
                origin_device_id=user.device_id,
            )
        )

    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind="human",
        action="add_member",
        entity="member",
        entity_id=mem_id,
        before_data=None,
        after_data={"display_name": name_en, "role": member_row.role},
        device_id=user.device_id,
    )
    await db.commit()
    return DashboardMemberItemOut(
        id=member_row.id,
        display_name=member_row.display_name,
        display_name_ta=member_row.display_name_ta,
        role=member_row.role,
        daily_rate_units=member_row.daily_rate_units,
        active=member_row.active,
        assigned_units=0,
        completed_units=0,
        total_earned_paise=0,
        cloud_ai_consented=payload.cloud_ai_consented,
        last_seen_at=None,
    )


async def update_dashboard_member(
    db: AsyncSession,
    *,
    user: CurrentUser,
    member_id: str,
    payload: UpdateMemberIn,
    now_ms: int,
) -> DashboardMemberItemOut:
    member_row = (
        await db.execute(
            select(Member).where(
                Member.id == member_id,
                Member.group_id == user.group_id,
                Member.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if member_row is None:
        raise AppError(
            code="MEMBER_NOT_FOUND",
            message="Member not found.",
            message_ta="உறுப்பினர் காணப்படவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )

    if payload.display_name is not None:
        member_row.display_name = payload.display_name.strip()
    if payload.display_name_ta is not None:
        member_row.display_name_ta = payload.display_name_ta.strip()
    if payload.role is not None:
        member_row.role = payload.role.strip()
    if payload.daily_rate_units is not None:
        member_row.daily_rate_units = payload.daily_rate_units
    if payload.active is not None:
        member_row.active = payload.active
    member_row.version += 1
    member_row.updated_at = now_ms

    _append_sync_change(
        db,
        group_id=user.group_id,
        entity="member",
        entity_id=member_id,
        owner_member_id=member_id,
        version=member_row.version,
        row=member_row,
        now_ms=now_ms,
    )

    if payload.cloud_ai_consented is not None:
        db.add(
            Consent(
                id=f"con_{uuid.uuid4().hex[:14]}",
                group_id=user.group_id,
                member_id=member_id,
                purpose="cloud_ai",
                granted=payload.cloud_ai_consented,
                method="web_leader",
                witness_profile_id=user.profile_id,
                transcript_hash="web-consent",
                granted_at=now_ms,
                revoked_at=None if payload.cloud_ai_consented else now_ms,
                version=1,
                created_at=now_ms,
                updated_at=now_ms,
                deleted_at=None,
                origin_device_id=user.device_id,
            )
        )

    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind="human",
        action="update_member",
        entity="member",
        entity_id=member_id,
        before_data=None,
        after_data={
            "role": member_row.role,
            "daily_rate_units": member_row.daily_rate_units,
            "active": member_row.active,
        },
        device_id=user.device_id,
    )
    await db.commit()
    all_members = await list_dashboard_members(db, user=user)
    match = next((m for m in all_members.items if m.id == member_id), None)
    assert match is not None
    return match


async def decide_dashboard_proposal(
    db: AsyncSession,
    *,
    user: CurrentUser,
    proposal_id: str,
    payload: DecideProposalIn,
    now_ms: int,
) -> DashboardProposalItemOut:
    prop = (
        await db.execute(
            select(Proposal).where(
                Proposal.id == proposal_id,
                Proposal.group_id == user.group_id,
                Proposal.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if prop is None:
        raise AppError(
            code="PROPOSAL_NOT_FOUND",
            message="Proposal not found.",
            message_ta="பரிந்துரை காணப்படவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )

    previous_status = prop.status
    prop.status = payload.decision
    prop.decided_by_profile_id = user.profile_id
    prop.decided_at = now_ms
    prop.version += 1
    prop.updated_at = now_ms

    applied_effect: dict[str, Any] | None = None
    if payload.decision == "approved" and previous_status == "pending":
        try:
            prop_payload = json.loads(prop.payload_json)
        except json.JSONDecodeError:
            prop_payload = {}

        if prop.kind in ("reassignment", "workflow_deadline_rescue") and isinstance(
            prop_payload, dict
        ):
            target_order_id = str(prop_payload.get("order_id") or prop.order_id or "")
            new_allocs = prop_payload.get("new_allocations")
            applied_ver: int | None = None
            if target_order_id and isinstance(new_allocs, dict) and new_allocs:
                existing_allocs = (
                    await db.execute(
                        select(AllocationLine).where(
                            AllocationLine.group_id == user.group_id,
                            AllocationLine.order_id == target_order_id,
                            AllocationLine.deleted_at.is_(None),
                        )
                    )
                ).scalars().all()
                next_ver = max((a.allocation_version for a in existing_allocs), default=0) + 1
                reason_text = str(prop_payload.get("reason") or "Approved AI reassignment plan")
                for mid, raw_units in new_allocs.items():
                    units = int(raw_units)
                    if units <= 0:
                        continue
                    row = AllocationLine(
                        id=f"alc_{uuid.uuid4().hex[:16]}",
                        group_id=user.group_id,
                        order_id=target_order_id,
                        member_id=str(mid),
                        units=units,
                        reason_ta="AI பரிந்துரைக்கப்பட்ட மறுபகிர்வு ஏற்கப்பட்டது",
                        reason_en=reason_text,
                        allocation_version=next_ver,
                        version=1,
                        created_at=now_ms,
                        updated_at=now_ms,
                        deleted_at=None,
                        origin_device_id=user.device_id,
                    )
                    db.add(row)
                    db.add(
                        SyncChange(
                            group_id=user.group_id,
                            entity="allocation_line",
                            entity_id=row.id,
                            owner_member_id=str(mid),
                            version=1,
                            data_json=json.dumps(
                                serialize_row(row), separators=(",", ":"), sort_keys=True
                            ),
                            deleted=False,
                            created_at=now_ms,
                        )
                    )
                applied_ver = next_ver

            ann_id: str | None = None
            ann_obj = prop_payload.get("announcement")
            if isinstance(ann_obj, dict):
                a_ta = str(ann_obj.get("text_ta") or "").strip()
                a_en = str(ann_obj.get("text_en") or "").strip()
                if a_ta or a_en:
                    ann = Announcement(
                        id=f"ann_{uuid.uuid4().hex[:16]}",
                        group_id=user.group_id,
                        author_profile_id=user.profile_id,
                        text_ta=a_ta or a_en,
                        text_en=a_en or a_ta,
                        audio_ref=None,
                        version=1,
                        created_at=now_ms,
                        updated_at=now_ms,
                        deleted_at=None,
                        origin_device_id=user.device_id,
                    )
                    db.add(ann)
                    db.add(
                        SyncChange(
                            group_id=user.group_id,
                            entity="announcement",
                            entity_id=ann.id,
                            owner_member_id=None,
                            version=1,
                            data_json=json.dumps(
                                serialize_row(ann), separators=(",", ":"), sort_keys=True
                            ),
                            deleted=False,
                            created_at=now_ms,
                        )
                    )
                    ann_id = ann.id

            applied_effect = {
                "kind": prop.kind,
                "order_id": target_order_id,
                "allocation_version": applied_ver,
                "announcement_id": ann_id,
            }
        elif prop.kind == "workflow_smart_order" and isinstance(prop_payload, dict):
            ord_raw = prop_payload.get("order")
            alloc_map = prop_payload.get("allocations")
            if isinstance(ord_raw, dict):
                new_order_id = str(ord_raw.get("id") or f"ord_{uuid.uuid4().hex[:12]}")
                new_order = Order(
                    id=new_order_id,
                    group_id=user.group_id,
                    product_name=str(ord_raw.get("product_name") or "SHG Order"),
                    product_name_ta=str(
                        ord_raw.get("product_name_ta")
                        or ord_raw.get("product_name")
                        or "SHG Order"
                    ),
                    quantity=max(1, int(ord_raw.get("quantity") or 1)),
                    order_value_paise=max(0, int(ord_raw.get("order_value_paise") or 0)),
                    rate_paise_per_unit=max(0, int(ord_raw.get("rate_paise_per_unit") or 0)),
                    buyer_name=str(ord_raw.get("buyer_name") or "Direct Buyer"),
                    buyer_phone=None,
                    deadline=str(ord_raw.get("deadline") or date.today().isoformat()),
                    status="inProgress",
                    intake_channel="voice",
                    intake_transcript=None,
                    intake_confidence_bps=9500,
                    costing_snapshot_json=json.dumps(
                        {
                            "materials_paise": int(ord_raw.get("materials_paise") or 0),
                            "other_expenses_paise": int(ord_raw.get("other_expenses_paise") or 0),
                        },
                        separators=(",", ":"),
                        sort_keys=True,
                    ),
                    version=1,
                    created_at=now_ms,
                    updated_at=now_ms,
                    deleted_at=None,
                    origin_device_id=user.device_id,
                )
                db.add(new_order)
                db.add(
                    SyncChange(
                        group_id=user.group_id,
                        entity="order",
                        entity_id=new_order.id,
                        owner_member_id=None,
                        version=1,
                        data_json=json.dumps(
                            serialize_row(new_order), separators=(",", ":"), sort_keys=True
                        ),
                        deleted=False,
                        created_at=now_ms,
                    )
                )
                allocated_members = 0
                if isinstance(alloc_map, dict):
                    for mid, raw_units in alloc_map.items():
                        units = int(raw_units)
                        if units <= 0:
                            continue
                        line = AllocationLine(
                            id=f"alc_{uuid.uuid4().hex[:16]}",
                            group_id=user.group_id,
                            order_id=new_order.id,
                            member_id=str(mid),
                            units=units,
                            reason_ta="தானியங்கி நியாயமான பணி ஒதுக்கீடு",
                            reason_en="Approved smart order auto-allocation",
                            allocation_version=1,
                            version=1,
                            created_at=now_ms,
                            updated_at=now_ms,
                            deleted_at=None,
                            origin_device_id=user.device_id,
                        )
                        db.add(line)
                        db.add(
                            SyncChange(
                                group_id=user.group_id,
                                entity="allocation_line",
                                entity_id=line.id,
                                owner_member_id=str(mid),
                                version=1,
                                data_json=json.dumps(
                                    serialize_row(line), separators=(",", ":"), sort_keys=True
                                ),
                                deleted=False,
                                created_at=now_ms,
                            )
                        )
                        allocated_members += 1
                ann_obj = prop_payload.get("announcement")
                ann_id = None
                if isinstance(ann_obj, dict):
                    a_ta = str(ann_obj.get("text_ta") or "").strip()
                    a_en = str(ann_obj.get("text_en") or "").strip()
                    if a_ta or a_en:
                        ann = Announcement(
                            id=f"ann_{uuid.uuid4().hex[:16]}",
                            group_id=user.group_id,
                            author_profile_id=user.profile_id,
                            text_ta=a_ta or a_en,
                            text_en=a_en or a_ta,
                            audio_ref=None,
                            version=1,
                            created_at=now_ms,
                            updated_at=now_ms,
                            deleted_at=None,
                            origin_device_id=user.device_id,
                        )
                        db.add(ann)
                        db.add(
                            SyncChange(
                                group_id=user.group_id,
                                entity="announcement",
                                entity_id=ann.id,
                                owner_member_id=None,
                                version=1,
                                data_json=json.dumps(
                                    serialize_row(ann), separators=(",", ":"), sort_keys=True
                                ),
                                deleted=False,
                                created_at=now_ms,
                            )
                        )
                        ann_id = ann.id
                applied_effect = {
                    "kind": "workflow_smart_order",
                    "order_id": new_order.id,
                    "allocated_members": allocated_members,
                    "announcement_id": ann_id,
                }
        elif prop.kind == "workflow_payout_prep" and isinstance(prop_payload, dict):
            ledger_ids = prop_payload.get("ledger_ids")
            verified_count = 0
            if isinstance(ledger_ids, list) and ledger_ids:
                rows = (
                    await db.execute(
                        select(Ledger).where(
                            Ledger.group_id == user.group_id,
                            Ledger.id.in_([str(lid) for lid in ledger_ids]),
                            Ledger.deleted_at.is_(None),
                        )
                    )
                ).scalars().all()
                for led in rows:
                    if led.server_result_hash and led.server_result_hash == led.device_result_hash:
                        led.status = "verified"
                        led.version += 1
                        led.updated_at = now_ms
                        verified_count += 1
            ann_obj = prop_payload.get("announcement")
            ann_id = None
            if isinstance(ann_obj, dict):
                a_ta = str(ann_obj.get("text_ta") or "").strip()
                a_en = str(ann_obj.get("text_en") or "").strip()
                if a_ta or a_en:
                    ann = Announcement(
                        id=f"ann_{uuid.uuid4().hex[:16]}",
                        group_id=user.group_id,
                        author_profile_id=user.profile_id,
                        text_ta=a_ta or a_en,
                        text_en=a_en or a_ta,
                        audio_ref=None,
                        version=1,
                        created_at=now_ms,
                        updated_at=now_ms,
                        deleted_at=None,
                        origin_device_id=user.device_id,
                    )
                    db.add(ann)
                    db.add(
                        SyncChange(
                            group_id=user.group_id,
                            entity="announcement",
                            entity_id=ann.id,
                            owner_member_id=None,
                            version=1,
                            data_json=json.dumps(
                                serialize_row(ann), separators=(",", ":"), sort_keys=True
                            ),
                            deleted=False,
                            created_at=now_ms,
                        )
                    )
                    ann_id = ann.id
            applied_effect = {
                "kind": "workflow_payout_prep",
                "verified_ledgers": verified_count,
                "announcement_id": ann_id,
            }
        elif prop.kind == "workflow_batch_progress" and isinstance(prop_payload, dict):
            target_order_id = str(prop_payload.get("order_id") or prop.order_id or "")
            work_date = str(prop_payload.get("work_date") or date.today().isoformat())
            transcript = str(prop_payload.get("transcript") or "")
            entries_raw = prop_payload.get("entries")
            logged_count = 0
            logged_units = 0
            if target_order_id and isinstance(entries_raw, list):
                for item in entries_raw:
                    if not isinstance(item, dict):
                        continue
                    mid = str(item.get("member_id") or "")
                    units = int(item.get("units") or 0)
                    if not mid or units <= 0:
                        continue
                    pe = ProgressEntry(
                        id=f"prg_{uuid.uuid4().hex[:16]}",
                        group_id=user.group_id,
                        order_id=target_order_id,
                        member_id=mid,
                        work_date=work_date,
                        units=units,
                        accepted_units=None,
                        channel="voice",
                        transcript=transcript or None,
                        stt_confidence_bps=9200,
                        reported_by_profile_id=user.profile_id,
                        version=1,
                        created_at=now_ms,
                        updated_at=now_ms,
                        deleted_at=None,
                        origin_device_id=user.device_id,
                    )
                    db.add(pe)
                    db.add(
                        SyncChange(
                            group_id=user.group_id,
                            entity="progress_entry",
                            entity_id=pe.id,
                            owner_member_id=mid,
                            version=1,
                            data_json=json.dumps(
                                serialize_row(pe), separators=(",", ":"), sort_keys=True
                            ),
                            deleted=False,
                            created_at=now_ms,
                        )
                    )
                    logged_count += 1
                    logged_units += units
                target_order = (
                    await db.execute(
                        select(Order).where(
                            Order.id == target_order_id,
                            Order.group_id == user.group_id,
                            Order.deleted_at.is_(None),
                        )
                    )
                ).scalar_one_or_none()
                if target_order is not None:
                    await refresh_server_ledger(db, order=target_order, now_ms=now_ms)
            applied_effect = {
                "kind": "workflow_batch_progress",
                "order_id": target_order_id,
                "logged_count": logged_count,
                "logged_units": logged_units,
            }
        elif prop.kind == "workflow_order_closeout" and isinstance(prop_payload, dict):
            target_order_id = str(prop_payload.get("order_id") or prop.order_id or "")
            target_order = (
                await db.execute(
                    select(Order).where(
                        Order.id == target_order_id,
                        Order.group_id == user.group_id,
                        Order.deleted_at.is_(None),
                    )
                )
            ).scalar_one_or_none()
            if target_order is not None:
                target_order.status = "completed"
                target_order.version += 1
                target_order.updated_at = now_ms
                db.add(
                    SyncChange(
                        group_id=user.group_id,
                        entity="order",
                        entity_id=target_order.id,
                        owner_member_id=None,
                        version=target_order.version,
                        data_json=json.dumps(
                            serialize_row(target_order), separators=(",", ":"), sort_keys=True
                        ),
                        deleted=False,
                        created_at=now_ms,
                    )
                )
                refreshed_led = await refresh_server_ledger(db, order=target_order, now_ms=now_ms)
                if (
                    refreshed_led is not None
                    and refreshed_led.server_result_hash == refreshed_led.device_result_hash
                ):
                    refreshed_led.status = "verified"
                    refreshed_led.version += 1
                    refreshed_led.updated_at = now_ms
            ann_obj = prop_payload.get("announcement")
            ann_id = None
            if isinstance(ann_obj, dict):
                a_ta = str(ann_obj.get("text_ta") or "").strip()
                a_en = str(ann_obj.get("text_en") or "").strip()
                if a_ta or a_en:
                    ann = Announcement(
                        id=f"ann_{uuid.uuid4().hex[:16]}",
                        group_id=user.group_id,
                        author_profile_id=user.profile_id,
                        text_ta=a_ta or a_en,
                        text_en=a_en or a_ta,
                        audio_ref=None,
                        version=1,
                        created_at=now_ms,
                        updated_at=now_ms,
                        deleted_at=None,
                        origin_device_id=user.device_id,
                    )
                    db.add(ann)
                    db.add(
                        SyncChange(
                            group_id=user.group_id,
                            entity="announcement",
                            entity_id=ann.id,
                            owner_member_id=None,
                            version=1,
                            data_json=json.dumps(
                                serialize_row(ann), separators=(",", ":"), sort_keys=True
                            ),
                            deleted=False,
                            created_at=now_ms,
                        )
                    )
                    ann_id = ann.id
            applied_effect = {
                "kind": "workflow_order_closeout",
                "order_id": target_order_id,
                "announcement_id": ann_id,
            }
        elif prop.kind in (
            "workflow_inventory_restock",
            "workflow_weekly_report",
            "workflow_buyer_quote",
        ) and isinstance(prop_payload, dict):
            ann_obj = prop_payload.get("announcement")
            ann_id = None
            if isinstance(ann_obj, dict):
                a_ta = str(ann_obj.get("text_ta") or "").strip()
                a_en = str(ann_obj.get("text_en") or "").strip()
                if a_ta or a_en:
                    ann = Announcement(
                        id=f"ann_{uuid.uuid4().hex[:16]}",
                        group_id=user.group_id,
                        author_profile_id=user.profile_id,
                        text_ta=a_ta or a_en,
                        text_en=a_en or a_ta,
                        audio_ref=None,
                        version=1,
                        created_at=now_ms,
                        updated_at=now_ms,
                        deleted_at=None,
                        origin_device_id=user.device_id,
                    )
                    db.add(ann)
                    db.add(
                        SyncChange(
                            group_id=user.group_id,
                            entity="announcement",
                            entity_id=ann.id,
                            owner_member_id=None,
                            version=1,
                            data_json=json.dumps(
                                serialize_row(ann), separators=(",", ":"), sort_keys=True
                            ),
                            deleted=False,
                            created_at=now_ms,
                        )
                    )
                    ann_id = ann.id
            applied_effect = {"kind": prop.kind, "announcement_id": ann_id}
        elif prop.kind == "announcement" and isinstance(prop_payload, dict):
            text_ta = str(prop_payload.get("text_ta") or "").strip()
            text_en = str(prop_payload.get("text_en") or "").strip()
            if text_ta or text_en:
                ann = Announcement(
                    id=f"ann_{uuid.uuid4().hex[:16]}",
                    group_id=user.group_id,
                    author_profile_id=user.profile_id,
                    text_ta=text_ta or text_en,
                    text_en=text_en or text_ta,
                    audio_ref=None,
                    version=1,
                    created_at=now_ms,
                    updated_at=now_ms,
                    deleted_at=None,
                    origin_device_id=user.device_id,
                )
                db.add(ann)
                db.add(
                    SyncChange(
                        group_id=user.group_id,
                        entity="announcement",
                        entity_id=ann.id,
                        owner_member_id=None,
                        version=1,
                        data_json=json.dumps(
                            serialize_row(ann), separators=(",", ":"), sort_keys=True
                        ),
                        deleted=False,
                        created_at=now_ms,
                    )
                )
                applied_effect = {"kind": "announcement", "announcement_id": ann.id}

    db.add(
        SyncChange(
            group_id=user.group_id,
            entity="proposal",
            entity_id=prop.id,
            owner_member_id=None,
            version=prop.version,
            data_json=json.dumps(serialize_row(prop), separators=(",", ":"), sort_keys=True),
            deleted=False,
            created_at=now_ms,
        )
    )

    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind="human",
        action=f"proposal_{payload.decision}",
        entity="proposal",
        entity_id=prop.id,
        before_data={"status": previous_status},
        after_data={"status": payload.decision, "applied_effect": applied_effect},
        device_id=user.device_id,
    )
    await db.commit()

    try:
        reasons_raw = json.loads(prop.reasons_json)
    except json.JSONDecodeError:
        reasons_raw = {}
    if isinstance(reasons_raw, dict):
        reason_ta = str(reasons_raw.get("ta") or reasons_raw.get("summary") or prop.kind)
        reason_en = str(reasons_raw.get("en") or reasons_raw.get("summary") or prop.kind)
    elif isinstance(reasons_raw, list) and reasons_raw:
        reason_ta = str(reasons_raw[0])
        reason_en = str(reasons_raw[0])
    else:
        reason_ta = prop.kind
        reason_en = prop.kind
    return DashboardProposalItemOut(
        id=prop.id,
        order_id=prop.order_id,
        kind=prop.kind,
        status=prop.status,
        reason_ta=reason_ta,
        reason_en=reason_en,
        created_at=prop.created_at,
    )


async def update_dashboard_group(
    db: AsyncSession,
    *,
    user: CurrentUser,
    payload: UpdateGroupIn,
    now_ms: int,
) -> DashboardGroupOut:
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

    if payload.name is not None:
        group.name = payload.name.strip()
    if payload.village is not None:
        group.village = payload.village.strip()
    if payload.district is not None:
        group.district = payload.district.strip()
    if payload.language is not None:
        group.language = payload.language.strip()
    group.version += 1
    group.updated_at = now_ms

    _append_sync_change(
        db,
        group_id=user.group_id,
        entity="group",
        entity_id=group.id,
        owner_member_id=None,
        version=group.version,
        row=group,
        now_ms=now_ms,
    )
    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind="human",
        action="update_group",
        entity="group",
        entity_id=group.id,
        before_data=None,
        after_data={
            "name": group.name,
            "village": group.village,
            "district": group.district,
            "language": group.language,
        },
        device_id=user.device_id,
    )
    await db.commit()
    consents = await _load_cloud_ai_consents(db, user.group_id)
    user_consented = consents.get(user.profile_id, True)
    return DashboardGroupOut(
        id=group.id,
        name=group.name,
        village=group.village,
        district=group.district,
        language=group.language,
        cloud_ai_consented=user_consented,
    )
