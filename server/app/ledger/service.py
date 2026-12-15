from __future__ import annotations

import hashlib
import json
import time
import uuid
from typing import Any

from fastapi import status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.auth.deps import CurrentUser
from app.domain.ledger import (
    DeductionInput,
    LedgerMemberInput,
    LedgerResult,
    canonical_ledger_hash,
    compute_ledger,
)
from app.domain.ledger import (
    PayoutRule as DomainPayoutRule,
)
from app.domain.money import Err
from app.domain.quorum import check_quorum
from app.errors import AppError
from app.ledger.schemas import (
    DashboardLedgerItemOut,
    DashboardLedgersOut,
    DashboardWaterfallOut,
    DisputeOut,
    LedgerLineOut,
    LedgerVerifyOut,
    OrderLedgerOut,
    PayoutBatchOut,
    PayoutTxnOut,
    QuorumStatusOut,
)
from app.models import (
    Approval,
    AuditLog,
    BomLine,
    Dispute,
    Ledger,
    LedgerLine,
    Member,
    Order,
    PayoutBatch,
    PayoutRule,
    PayoutTxn,
    ProgressEntry,
    SyncChange,
)
from app.observability import (
    LEDGER_MISMATCH_TOTAL,
    LEDGER_VERIFY_LATENCY_MS,
    PAYOUT_RELEASE_TOTAL,
    PAYOUT_TXN_FAIL_TOTAL,
)
from app.payouts.simulated_upi import SIMULATED_UPI_DISCLAIMER, SimulatedUpiAdapter


async def append_server_audit_log(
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
    """Append hash-chained audit_log entry without UPDATE/DELETE."""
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


def _record_ledger_sync_change(
    db: AsyncSession,
    *,
    group_id: str,
    entity: str,
    entity_id: str,
    owner_member_id: str | None,
    version: int,
    row_dict: dict[str, Any],
    now_ms: int,
) -> None:
    db.add(
        SyncChange(
            group_id=group_id,
            entity=entity,
            entity_id=entity_id,
            owner_member_id=owner_member_id,
            version=version,
            data_json=json.dumps(row_dict, separators=(",", ":"), sort_keys=True),
            deleted=False,
            created_at=now_ms,
        )
    )


def _ledger_row_dict(row: Ledger) -> dict[str, Any]:
    return {
        "id": row.id,
        "group_id": row.group_id,
        "order_id": row.order_id,
        "rule_version": row.rule_version,
        "pool_paise": row.pool_paise,
        "total_gross_paise": row.total_gross_paise,
        "total_net_paise": row.total_net_paise,
        "residual_to_fund_paise": row.residual_to_fund_paise,
        "input_hash": row.input_hash,
        "device_result_hash": row.device_result_hash,
        "server_result_hash": row.server_result_hash,
        "verified": row.verified,
        "status": row.status,
        "published_at": row.published_at,
        "dispute_window_ends_at": row.dispute_window_ends_at,
        "version": row.version,
        "created_at": row.created_at,
        "updated_at": row.updated_at,
        "deleted_at": row.deleted_at,
        "origin_device_id": row.origin_device_id,
    }


def _extract_waterfall_and_rule(
    order: Order,
    rule_row: PayoutRule | None,
    bom_rows: list[BomLine],
) -> tuple[int, int, int, DomainPayoutRule, dict[str, Any]]:
    costing_snap: dict[str, Any] = {}
    if order.costing_snapshot_json:
        try:
            costing_snap = json.loads(order.costing_snapshot_json)
        except json.JSONDecodeError:
            costing_snap = {}

    rule_map: dict[str, Any] = {}
    if rule_row is not None:
        try:
            rule_map = json.loads(rule_row.rule_json)
        except json.JSONDecodeError:
            rule_map = {}

    bom_materials = sum(
        ((b.qty_per_unit_milli * b.unit_price_paise) // 1000) * order.quantity
        for b in bom_rows
    )
    materials_paise = int(
        rule_map.get(
            "materials_paise",
            costing_snap.get("materials_paise", bom_materials),
        )
    )
    other_expenses_paise = int(
        rule_map.get(
            "other_expenses_paise",
            costing_snap.get("other_expenses_paise", 0),
        )
    )
    leader_stipend_paise = int(
        rule_map.get(
            "leader_stipend_paise",
            costing_snap.get("leader_stipend_paise", 0),
        )
    )
    rule_type = str(rule_map.get("rule_type") or rule_map.get("mode") or "piece_rate")
    rate_paise = int(rule_map.get("rate_paise", order.rate_paise_per_unit or 0))
    group_fund_pct = int(rule_map.get("group_fund_pct", 0))
    rule_version = int(rule_row.rule_version if rule_row is not None else 1)
    deductions_allowed = tuple(
        str(d) for d in rule_map.get("deductions_allowed", ["advance"])
    )
    include_zero = bool(rule_map.get("include_zero_unit_members", False))
    member_adjustments = rule_map.get("member_adjustments") or {}
    domain_rule = DomainPayoutRule(
        rule_type=rule_type,
        rule_version=rule_version,
        rate_paise=rate_paise,
        group_fund_pct=group_fund_pct,
        deductions_allowed=deductions_allowed,
        include_zero_unit_members=include_zero,
    )
    return (
        materials_paise,
        other_expenses_paise,
        leader_stipend_paise,
        domain_rule,
        member_adjustments,
    )


async def recompute_order_ledger_result(
    db: AsyncSession,
    *,
    order: Order,
    group_id: str,
) -> tuple[LedgerResult, str, int, int, int]:
    rule_row = (
        await db.execute(
            select(PayoutRule).where(
                PayoutRule.order_id == order.id,
                PayoutRule.group_id == group_id,
                PayoutRule.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    bom_rows = list(
        (
            await db.execute(
                select(BomLine).where(
                    BomLine.order_id == order.id,
                    BomLine.group_id == group_id,
                    BomLine.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
    )
    (
        materials_paise,
        other_expenses_paise,
        leader_stipend_paise,
        domain_rule,
        member_adjustments,
    ) = _extract_waterfall_and_rule(order, rule_row, bom_rows)

    members = list(
        (
            await db.execute(
                select(Member).where(
                    Member.group_id == group_id,
                    Member.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
    )
    member_names = {m.id: m.display_name for m in members}
    progress_rows = list(
        (
            await db.execute(
                select(ProgressEntry).where(
                    ProgressEntry.order_id == order.id,
                    ProgressEntry.group_id == group_id,
                    ProgressEntry.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
    )
    accepted_by_member: dict[str, int] = {}
    for p in progress_rows:
        u = int(p.accepted_units if p.accepted_units is not None else p.units)
        accepted_by_member[p.member_id] = accepted_by_member.get(p.member_id, 0) + u

    # Deterministic sorted list of members seen in progress or adjustments or group
    seen_member_ids = set(accepted_by_member.keys()) | set(member_adjustments.keys())
    if domain_rule.include_zero_unit_members:
        seen_member_ids |= {m.id for m in members if m.role != "operator"}

    ledger_members: list[LedgerMemberInput] = []
    for mid in sorted(seen_member_ids):
        adj = member_adjustments.get(mid, {})
        raw_deds = adj.get("deductions", []) if isinstance(adj, dict) else []
        deds = [
            DeductionInput(
                type=str(d.get("type", "")),
                amount_paise=int(d.get("amount_paise", 0)),
                approval_id=d.get("approval_id"),
            )
            for d in raw_deds
        ]
        bonus = int(adj.get("bonus_paise", 0)) if isinstance(adj, dict) else 0
        ledger_members.append(
            LedgerMemberInput(
                member_id=mid,
                name=member_names.get(mid, mid),
                accepted_units=accepted_by_member.get(mid, 0),
                allocated_units=accepted_by_member.get(mid, 0),
                deductions=deds,
                bonus_paise=bonus,
            )
        )

    res = compute_ledger(
        order_value_paise=int(order.order_value_paise),
        materials_paise=materials_paise,
        other_expenses_paise=other_expenses_paise,
        leader_stipend_paise=leader_stipend_paise,
        rule=domain_rule,
        members=ledger_members,
    )
    if isinstance(res, Err):
        raise AppError(
            code="VALIDATION",
            message=res.error.message,
            message_ta="பட்டுவாடா கணக்கு விவரங்கள் சரியில்லை.",
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
        )
    server_hash = canonical_ledger_hash(res.value)
    return res.value, server_hash, materials_paise, other_expenses_paise, leader_stipend_paise


async def _sync_verified_ledger_lines(
    db: AsyncSession,
    *,
    ledger: Ledger,
    computed: LedgerResult,
    now_ms: int,
) -> None:
    """Keep stored ledger_lines aligned cleanly when verified against authoritative recompute."""
    existing_lines = list(
        (
            await db.execute(
                select(LedgerLine).where(
                    LedgerLine.ledger_id == ledger.id,
                    LedgerLine.group_id == ledger.group_id,
                    LedgerLine.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
    )
    by_key = {(ln.member_id, ln.kind): ln for ln in existing_lines}
    computed_keys = {(c.member_id, c.kind) for c in computed.lines}

    for c in computed.lines:
        row = by_key.get((c.member_id, c.kind))
        if row is None:
            row = LedgerLine(
                id=f"ll_{uuid.uuid4().hex[:16]}",
                group_id=ledger.group_id,
                ledger_id=ledger.id,
                member_id=c.member_id,
                kind=c.kind,
                units=c.units,
                rate_paise=c.rate_paise,
                amount_paise=c.amount_paise,
                explanation_ta=c.explanation_ta,
                explanation_en=c.explanation_en,
                version=1,
                created_at=now_ms,
                updated_at=now_ms,
                origin_device_id="server",
            )
            db.add(row)
        elif (
            row.units != c.units
            or row.rate_paise != c.rate_paise
            or row.amount_paise != c.amount_paise
            or row.explanation_ta != c.explanation_ta
        ):
            row.units = c.units
            row.rate_paise = c.rate_paise
            row.amount_paise = c.amount_paise
            row.explanation_ta = c.explanation_ta
            row.explanation_en = c.explanation_en
            row.version += 1
            row.updated_at = now_ms

    for key, old_row in by_key.items():
        if key not in computed_keys:
            old_row.deleted_at = now_ms
            old_row.version += 1
            old_row.updated_at = now_ms


async def auto_recompute_order_ledger_if_exists(
    db: AsyncSession,
    *,
    order_id: str,
    group_id: str,
    actor_profile_id: str,
    device_id: str,
    now_ms: int,
) -> bool:
    """Called automatically after order/progress/dispute/ledger ops apply in sync."""
    ledger = (
        await db.execute(
            select(Ledger).where(
                Ledger.order_id == order_id,
                Ledger.group_id == group_id,
                Ledger.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if ledger is None:
        return False

    order = (
        await db.execute(
            select(Order).where(Order.id == order_id, Order.group_id == group_id)
        )
    ).scalar_one_or_none()
    if order is None:
        return False

    try:
        computed, server_hash, _, _, _ = await recompute_order_ledger_result(
            db, order=order, group_id=group_id
        )
    except AppError:
        ledger.verified = False
        ledger.version += 1
        ledger.updated_at = now_ms
        LEDGER_MISMATCH_TOTAL.inc()
        await db.commit()
        return False
    matched = ledger.device_result_hash == server_hash
    prev_hash = ledger.server_result_hash
    prev_verified = ledger.verified

    ledger.server_result_hash = server_hash
    ledger.verified = matched
    if matched:
        ledger.pool_paise = computed.pool_paise
        ledger.total_gross_paise = computed.total_gross_paise
        ledger.total_net_paise = computed.total_net_paise
        ledger.residual_to_fund_paise = computed.residual_to_fund_paise
        await _sync_verified_ledger_lines(db, ledger=ledger, computed=computed, now_ms=now_ms)
    else:
        LEDGER_MISMATCH_TOTAL.inc()
        await append_server_audit_log(
            db,
            group_id=group_id,
            now_ms=now_ms,
            actor_profile_id=actor_profile_id,
            actor_kind="system",
            action="ledger_mismatch",
            entity="ledger",
            entity_id=ledger.id,
            before_data={"device_result_hash": ledger.device_result_hash},
            after_data={
                "server_result_hash": server_hash,
                "server_total_net_paise": computed.total_net_paise,
            },
            device_id=device_id,
        )

    if prev_hash != server_hash or prev_verified != matched:
        ledger.version += 1
        ledger.updated_at = now_ms
        _record_ledger_sync_change(
            db,
            group_id=group_id,
            entity="ledger",
            entity_id=ledger.id,
            owner_member_id=None,
            version=ledger.version,
            row_dict=_ledger_row_dict(ledger),
            now_ms=now_ms,
        )
    await db.commit()
    return matched


async def verify_ledger(
    db: AsyncSession,
    *,
    ledger_id: str,
    user: CurrentUser,
    now_ms: int,
) -> LedgerVerifyOut:
    start_ns = time.perf_counter_ns()
    ledger = (
        await db.execute(
            select(Ledger).where(
                Ledger.id == ledger_id,
                Ledger.group_id == user.group_id,
                Ledger.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if ledger is None:
        raise AppError(
            code="NOT_FOUND",
            message="Ledger not found.",
            message_ta="பட்டுவாடா கணக்கு கிடைக்கவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )
    order = (
        await db.execute(
            select(Order).where(Order.id == ledger.order_id, Order.group_id == user.group_id)
        )
    ).scalar_one_or_none()
    if order is None:
        raise AppError(
            code="NOT_FOUND",
            message="Order for ledger not found.",
            message_ta="ஆர்டர் கிடைக்கவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )

    computed, server_hash, _, _, _ = await recompute_order_ledger_result(
        db, order=order, group_id=user.group_id
    )
    matched = ledger.device_result_hash == server_hash

    ledger.server_result_hash = server_hash
    ledger.verified = matched
    ledger.updated_at = now_ms
    if matched:
        await _sync_verified_ledger_lines(db, ledger=ledger, computed=computed, now_ms=now_ms)
        await db.commit()
        elapsed_ms = (time.perf_counter_ns() - start_ns) / 1_000_000.0
        LEDGER_VERIFY_LATENCY_MS.observe(elapsed_ms)
        return LedgerVerifyOut(
            ledger_id=ledger.id,
            order_id=ledger.order_id,
            verified=True,
            status=ledger.status,
            rule_version=ledger.rule_version,
            pool_paise=ledger.pool_paise,
            total_gross_paise=ledger.total_gross_paise,
            total_net_paise=ledger.total_net_paise,
            residual_to_fund_paise=ledger.residual_to_fund_paise,
            device_result_hash=ledger.device_result_hash,
            server_result_hash=server_hash,
        )

    LEDGER_MISMATCH_TOTAL.inc()
    ledger.version += 1
    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind=user.role,
        action="ledger_mismatch",
        entity="ledger",
        entity_id=ledger.id,
        before_data={
            "device_result_hash": ledger.device_result_hash,
            "device_total_net_paise": ledger.total_net_paise,
        },
        after_data={
            "server_result_hash": server_hash,
            "server_total_net_paise": computed.total_net_paise,
        },
        device_id=user.device_id,
    )
    await db.commit()
    elapsed_ms = (time.perf_counter_ns() - start_ns) / 1_000_000.0
    LEDGER_VERIFY_LATENCY_MS.observe(elapsed_ms)
    raise AppError(
        code="LEDGER_MISMATCH",
        message="Device ledger hash does not match server recomputation.",
        message_ta="போனின் கணக்கும் சர்வர் கணக்கும் பொருந்தவில்லை. மீண்டும் சரிபார்க்கவும்.",
        status_code=status.HTTP_409_CONFLICT,
        details={
            "ledger_id": ledger.id,
            "device_result_hash": ledger.device_result_hash,
            "server_result_hash": server_hash,
            "device_total_net_paise": ledger.total_net_paise,
            "server_total_net_paise": computed.total_net_paise,
        },
    )


async def _compute_quorum_status(
    db: AsyncSession,
    *,
    ledger: Ledger,
    lines: list[LedgerLine],
    disputes: list[Dispute],
    now_ms: int,
) -> QuorumStatusOut:
    approvals = list(
        (
            await db.execute(
                select(Approval).where(
                    Approval.ledger_id == ledger.id,
                    Approval.group_id == ledger.group_id,
                    Approval.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
    )
    leader_approval = next(
        (
            a
            for a in approvals
            if a.role_at_approval == "leader" and a.decision == "approve" and a.pin_verified
        ),
        None,
    )
    leader_id = leader_approval.profile_id if leader_approval is not None else ""
    second_approval = next(
        (
            a
            for a in approvals
            if a.role_at_approval == "approver"
            and a.decision == "approve"
            and a.pin_verified
            and a.profile_id != leader_id
        ),
        None,
    )
    members_with_lines_ids = {
        ln.member_id for ln in lines if ln.member_id is not None and ln.kind == "earning"
    }
    acked_member_ids = [
        a.profile_id
        for a in approvals
        if a.role_at_approval == "member_ack" and a.decision == "ack" and a.pin_verified
    ]
    open_disputes_list = [d for d in disputes if d.status == "open"]
    disputing_member_ids = [d.raised_by_member_id for d in open_disputes_list]
    window_closed = (
        ledger.dispute_window_ends_at is None or now_ms >= int(ledger.dispute_window_ends_at)
    )

    q = check_quorum(
        ledger_verified=ledger.verified,
        open_disputes=len(open_disputes_list),
        dispute_window_closed=window_closed,
        leader_id=leader_id,
        leader_approved=leader_approval is not None,
        second_approver_id=second_approval.profile_id if second_approval is not None else None,
        second_approver_approved=second_approval is not None,
        members_with_lines=len(members_with_lines_ids),
        acked_member_ids=acked_member_ids,
        disputing_member_ids=disputing_member_ids,
    )
    formatted_missing = [
        f"member_acks: {q.effective_acks}/{q.required_acks}" if m == "member_acks" else m
        for m in q.missing
    ]
    return QuorumStatusOut(
        allowed=q.allowed,
        effective_acks=q.effective_acks,
        required_acks=q.required_acks,
        members_with_lines=len(members_with_lines_ids),
        leader_approved=leader_approval is not None,
        second_approver_approved=second_approval is not None,
        dispute_window_closed=window_closed,
        open_disputes=len(open_disputes_list),
        missing=formatted_missing,
    )


async def get_order_ledger(
    db: AsyncSession,
    *,
    order_id: str,
    user: CurrentUser,
    now_ms: int,
) -> OrderLedgerOut:
    ledger = (
        await db.execute(
            select(Ledger).where(
                Ledger.order_id == order_id,
                Ledger.group_id == user.group_id,
                Ledger.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if ledger is None:
        raise AppError(
            code="NOT_FOUND",
            message="Ledger for order not found.",
            message_ta="இந்த ஆர்டருக்கான பட்டுவாடா கணக்கு இல்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )

    lines = list(
        (
            await db.execute(
                select(LedgerLine)
                .where(
                    LedgerLine.ledger_id == ledger.id,
                    LedgerLine.group_id == user.group_id,
                    LedgerLine.deleted_at.is_(None),
                )
                .order_by(LedgerLine.member_id.asc(), LedgerLine.kind.asc())
            )
        )
        .scalars()
        .all()
    )
    line_ids = [ln.id for ln in lines]
    disputes = (
        list(
            (
                await db.execute(
                    select(Dispute).where(
                        Dispute.group_id == user.group_id,
                        Dispute.ledger_line_id.in_(line_ids),
                        Dispute.deleted_at.is_(None),
                    )
                )
            )
            .scalars()
            .all()
        )
        if line_ids
        else []
    )
    quorum = await _compute_quorum_status(
        db, ledger=ledger, lines=lines, disputes=disputes, now_ms=now_ms
    )

    if user.role == "member":
        visible_lines = [ln for ln in lines if ln.member_id == user.profile_id]
        visible_disputes = [d for d in disputes if d.raised_by_member_id == user.profile_id]
    else:
        visible_lines = lines
        visible_disputes = disputes

    return OrderLedgerOut(
        ledger_id=ledger.id,
        order_id=ledger.order_id,
        status=ledger.status,
        rule_version=ledger.rule_version,
        verified=ledger.verified,
        pool_paise=ledger.pool_paise,
        total_gross_paise=ledger.total_gross_paise,
        total_net_paise=ledger.total_net_paise,
        residual_to_fund_paise=ledger.residual_to_fund_paise,
        device_result_hash=ledger.device_result_hash,
        server_result_hash=ledger.server_result_hash,
        published_at=ledger.published_at,
        dispute_window_ends_at=ledger.dispute_window_ends_at,
        lines=[
            LedgerLineOut(
                id=ln.id,
                member_id=ln.member_id,
                kind=ln.kind,
                units=ln.units,
                rate_paise=ln.rate_paise,
                amount_paise=ln.amount_paise,
                explanation_ta=ln.explanation_ta,
                explanation_en=ln.explanation_en,
            )
            for ln in visible_lines
        ],
        disputes=[
            DisputeOut(
                id=d.id,
                ledger_line_id=d.ledger_line_id,
                raised_by_member_id=d.raised_by_member_id,
                reason_code=d.reason_code,
                voice_transcript=d.voice_transcript,
                claimed_units=d.claimed_units,
                status=d.status,
                resolution_note=d.resolution_note,
            )
            for d in visible_disputes
        ],
        quorum=quorum,
        disclaimer=SIMULATED_UPI_DISCLAIMER,
    )


async def get_member_ledger_lines(
    db: AsyncSession,
    *,
    ledger_id: str,
    member_id: str,
    user: CurrentUser,
) -> list[LedgerLineOut]:
    if user.role == "member" and member_id != user.profile_id:
        raise AppError(
            code="FORBIDDEN",
            message="Members cannot read another member's ledger line.",
            message_ta="மற்ற உறுப்பினரின் வருமானப் பதிவை நீங்கள் பார்க்க முடியாது.",
            status_code=status.HTTP_403_FORBIDDEN,
        )
    ledger = (
        await db.execute(
            select(Ledger).where(
                Ledger.id == ledger_id,
                Ledger.group_id == user.group_id,
                Ledger.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if ledger is None:
        raise AppError(
            code="NOT_FOUND",
            message="Ledger not found.",
            message_ta="பட்டுவாடா கணக்கு கிடைக்கவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )
    rows = list(
        (
            await db.execute(
                select(LedgerLine).where(
                    LedgerLine.ledger_id == ledger_id,
                    LedgerLine.group_id == user.group_id,
                    LedgerLine.member_id == member_id,
                    LedgerLine.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
    )
    return [
        LedgerLineOut(
            id=ln.id,
            member_id=ln.member_id,
            kind=ln.kind,
            units=ln.units,
            rate_paise=ln.rate_paise,
            amount_paise=ln.amount_paise,
            explanation_ta=ln.explanation_ta,
            explanation_en=ln.explanation_en,
        )
        for ln in rows
    ]


def _serialize_payout_batch(batch: PayoutBatch, txns: list[PayoutTxn]) -> PayoutBatchOut:
    return PayoutBatchOut(
        batch_id=batch.id,
        ledger_id=batch.ledger_id,
        status=batch.status,
        provider=batch.provider,
        idempotency_key=batch.idempotency_key,
        txns=[
            PayoutTxnOut(
                id=t.id,
                member_id=t.member_id,
                amount_paise=t.amount_paise,
                status=t.status,
                provider_ref=t.provider_ref,
                attempts=t.attempts,
                last_error=t.last_error,
                receipt_spoken_at=t.receipt_spoken_at,
            )
            for t in txns
        ],
        disclaimer=SIMULATED_UPI_DISCLAIMER,
    )


async def release_payout(
    db: AsyncSession,
    *,
    ledger_id: str,
    user: CurrentUser,
    now_ms: int,
    adapter: SimulatedUpiAdapter | None = None,
) -> PayoutBatchOut:
    ledger = (
        await db.execute(
            select(Ledger).where(
                Ledger.id == ledger_id,
                Ledger.group_id == user.group_id,
                Ledger.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if ledger is None:
        raise AppError(
            code="NOT_FOUND",
            message="Ledger not found.",
            message_ta="பட்டுவாடா கணக்கு கிடைக்கவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )

    batch_idemp_key = f"{ledger.id}:{ledger.rule_version}"
    existing_batch = (
        await db.execute(
            select(PayoutBatch).where(
                PayoutBatch.group_id == user.group_id,
                (PayoutBatch.ledger_id == ledger.id)
                | (PayoutBatch.idempotency_key == batch_idemp_key),
            )
        )
    ).scalar_one_or_none()
    if existing_batch is not None:
        existing_txns = list(
            (
                await db.execute(
                    select(PayoutTxn).where(PayoutTxn.batch_id == existing_batch.id)
                )
            )
            .scalars()
            .all()
        )
        return _serialize_payout_batch(existing_batch, existing_txns)

    order = (
        await db.execute(
            select(Order).where(Order.id == ledger.order_id, Order.group_id == user.group_id)
        )
    ).scalar_one_or_none()
    if order is None:
        raise AppError(
            code="NOT_FOUND",
            message="Order for ledger not found.",
            message_ta="ஆர்டர் கிடைக்கவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )

    # Precondition 1: Recompute & check hash match inside same transaction
    computed, server_hash, _, _, _ = await recompute_order_ledger_result(
        db, order=order, group_id=user.group_id
    )
    matched = ledger.device_result_hash == server_hash
    ledger.server_result_hash = server_hash
    ledger.verified = matched
    if not matched:
        LEDGER_MISMATCH_TOTAL.inc()
        PAYOUT_RELEASE_TOTAL.labels(result="mismatch").inc()
        ledger.version += 1
        ledger.updated_at = now_ms
        await db.commit()
        raise AppError(
            code="LEDGER_MISMATCH",
            message="Ledger mismatch blocks payout release.",
            message_ta="போனின் கணக்கும் சர்வர் கணக்கும் பொருந்தாததால் பட்டுவாடா நிறுத்தப்பட்டது.",
            status_code=status.HTTP_409_CONFLICT,
            details={
                "ledger_id": ledger.id,
                "device_result_hash": ledger.device_result_hash,
                "server_result_hash": server_hash,
            },
        )

    lines = list(
        (
            await db.execute(
                select(LedgerLine).where(
                    LedgerLine.ledger_id == ledger.id,
                    LedgerLine.group_id == user.group_id,
                    LedgerLine.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
    )
    disputes = (
        list(
            (
                await db.execute(
                    select(Dispute).where(
                        Dispute.group_id == user.group_id,
                        Dispute.ledger_line_id.in_([ln.id for ln in lines]),
                        Dispute.deleted_at.is_(None),
                    )
                )
            )
            .scalars()
            .all()
        )
        if lines
        else []
    )

    # Precondition 2: Quorum gate (disputes, window closed, leader + distinct approver + acks)
    quorum = await _compute_quorum_status(
        db, ledger=ledger, lines=lines, disputes=disputes, now_ms=now_ms
    )
    if not quorum.allowed:
        PAYOUT_RELEASE_TOTAL.labels(result="quorum_not_met").inc()
        raise AppError(
            code="QUORUM_NOT_MET",
            message="Group approval quorum preconditions are not met.",
            message_ta="பணம் விடுவிக்கக் குழு ஒப்புதல் முழுமை பெறவில்லை.",
            status_code=status.HTTP_409_CONFLICT,
            details={
                "missing": quorum.missing,
                "effective_acks": quorum.effective_acks,
                "required_acks": quorum.required_acks,
            },
        )

    # Per-member net payout amounts (never store VPAs)
    net_by_member: dict[str, int] = {}
    for ln in lines:
        if ln.member_id is None:
            continue
        net_by_member[ln.member_id] = net_by_member.get(ln.member_id, 0) + ln.amount_paise
    items = [
        (mid, max(0, net_by_member[mid]))
        for mid in sorted(net_by_member.keys())
        if net_by_member[mid] > 0
    ]

    upi_adapter = adapter or SimulatedUpiAdapter()
    batch_res = upi_adapter.execute_batch(idempotency_key=batch_idemp_key, items=items)

    batch_id = f"pb_{uuid.uuid4().hex[:16]}"
    batch_row = PayoutBatch(
        id=batch_id,
        group_id=user.group_id,
        ledger_id=ledger.id,
        status=batch_res.status,
        provider=batch_res.provider,
        idempotency_key=batch_idemp_key,
        version=1,
        created_at=now_ms,
        updated_at=now_ms,
        origin_device_id="server",
    )
    db.add(batch_row)
    txn_rows: list[PayoutTxn] = []
    for t in batch_res.txns:
        if t.status == "failed":
            PAYOUT_TXN_FAIL_TOTAL.inc()
        txn_row = PayoutTxn(
            id=f"pt_{uuid.uuid4().hex[:16]}",
            group_id=user.group_id,
            batch_id=batch_id,
            member_id=t.member_id,
            amount_paise=t.amount_paise,
            status=t.status,
            provider_ref=t.provider_ref,
            attempts=t.attempts,
            last_error=t.last_error,
            receipt_spoken_at=None,
            version=1,
            created_at=now_ms,
            updated_at=now_ms,
            origin_device_id="server",
        )
        db.add(txn_row)
        txn_rows.append(txn_row)

    if batch_res.status == "done":
        ledger.status = "paid"
        ledger.version += 1
        ledger.updated_at = now_ms
        _record_ledger_sync_change(
            db,
            group_id=user.group_id,
            entity="ledger",
            entity_id=ledger.id,
            owner_member_id=None,
            version=ledger.version,
            row_dict=_ledger_row_dict(ledger),
            now_ms=now_ms,
        )

    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind=user.role,
        action="release_simulated_payout",
        entity="payout_batch",
        entity_id=batch_id,
        before_data={"ledger_status": "approved"},
        after_data={
            "batch_id": batch_id,
            "status": batch_res.status,
            "provider": batch_res.provider,
            "txn_count": len(txn_rows),
        },
        device_id=user.device_id,
    )
    await db.commit()
    PAYOUT_RELEASE_TOTAL.labels(result=batch_res.status).inc()
    return _serialize_payout_batch(batch_row, txn_rows)


async def get_payout_batch(
    db: AsyncSession,
    *,
    batch_id: str,
    user: CurrentUser,
) -> PayoutBatchOut:
    batch = (
        await db.execute(
            select(PayoutBatch).where(
                PayoutBatch.id == batch_id,
                PayoutBatch.group_id == user.group_id,
                PayoutBatch.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if batch is None:
        raise AppError(
            code="NOT_FOUND",
            message="Payout batch not found.",
            message_ta="பட்டுவாடா தொகுப்பு கிடைக்கவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )
    stmt = select(PayoutTxn).where(
        PayoutTxn.batch_id == batch.id,
        PayoutTxn.group_id == user.group_id,
        PayoutTxn.deleted_at.is_(None),
    )
    if user.role == "member":
        stmt = stmt.where(PayoutTxn.member_id == user.profile_id)
    txns = list((await db.execute(stmt.order_by(PayoutTxn.member_id.asc()))).scalars().all())
    return _serialize_payout_batch(batch, txns)


async def get_dashboard_ledgers(
    db: AsyncSession,
    *,
    user: CurrentUser,
    now_ms: int,
) -> DashboardLedgersOut:
    ledgers = list(
        (
            await db.execute(
                select(Ledger)
                .where(Ledger.group_id == user.group_id, Ledger.deleted_at.is_(None))
                .order_by(Ledger.created_at.desc())
            )
        )
        .scalars()
        .all()
    )
    items: list[DashboardLedgerItemOut] = []
    for ledger in ledgers:
        order = (
            await db.execute(
                select(Order).where(
                    Order.id == ledger.order_id, Order.group_id == user.group_id
                )
            )
        ).scalar_one_or_none()
        if order is None:
            continue
        rule_row = (
            await db.execute(
                select(PayoutRule).where(
                    PayoutRule.order_id == order.id, PayoutRule.group_id == user.group_id
                )
            )
        ).scalar_one_or_none()
        bom_rows = list(
            (
                await db.execute(
                    select(BomLine).where(
                        BomLine.order_id == order.id, BomLine.group_id == user.group_id
                    )
                )
            )
            .scalars()
            .all()
        )
        materials, other_exp, leader_stipend, domain_rule, _ = _extract_waterfall_and_rule(
            order, rule_row, bom_rows
        )
        group_fund_paise = (order.order_value_paise * domain_rule.group_fund_pct) // 100
        lines = list(
            (
                await db.execute(
                    select(LedgerLine).where(
                        LedgerLine.ledger_id == ledger.id,
                        LedgerLine.group_id == user.group_id,
                        LedgerLine.deleted_at.is_(None),
                    )
                )
            )
            .scalars()
            .all()
        )
        disputes = (
            list(
                (
                    await db.execute(
                        select(Dispute).where(
                            Dispute.group_id == user.group_id,
                            Dispute.ledger_line_id.in_([ln.id for ln in lines]),
                            Dispute.deleted_at.is_(None),
                        )
                    )
                )
                .scalars()
                .all()
            )
            if lines
            else []
        )
        quorum = await _compute_quorum_status(
            db, ledger=ledger, lines=lines, disputes=disputes, now_ms=now_ms
        )
        batch = (
            await db.execute(
                select(PayoutBatch).where(
                    PayoutBatch.ledger_id == ledger.id,
                    PayoutBatch.group_id == user.group_id,
                )
            )
        ).scalar_one_or_none()
        batch_out: PayoutBatchOut | None = None
        if batch is not None:
            txns = list(
                (
                    await db.execute(
                        select(PayoutTxn).where(PayoutTxn.batch_id == batch.id)
                    )
                )
                .scalars()
                .all()
            )
            batch_out = _serialize_payout_batch(batch, txns)

        items.append(
            DashboardLedgerItemOut(
                ledger_id=ledger.id,
                order_id=ledger.order_id,
                product_name=order.product_name,
                status=ledger.status,
                verified=ledger.verified,
                device_result_hash=ledger.device_result_hash,
                server_result_hash=ledger.server_result_hash,
                waterfall=DashboardWaterfallOut(
                    order_value_paise=order.order_value_paise,
                    materials_paise=materials,
                    other_expenses_paise=other_exp,
                    group_fund_paise=group_fund_paise,
                    leader_stipend_paise=leader_stipend,
                    pool_paise=ledger.pool_paise,
                ),
                total_gross_paise=ledger.total_gross_paise,
                total_net_paise=ledger.total_net_paise,
                residual_to_fund_paise=ledger.residual_to_fund_paise,
                quorum=quorum,
                payout_batch=batch_out,
            )
        )
    return DashboardLedgersOut(items=items, disclaimer=SIMULATED_UPI_DISCLAIMER)


async def pay_member_upi(
    db: AsyncSession,
    *,
    ledger_id: str,
    member_id: str | None,
    upi_app: str,
    user: CurrentUser,
    now_ms: int,
) -> PayoutBatchOut:
    ledger = (
        await db.execute(
            select(Ledger).where(
                Ledger.id == ledger_id,
                Ledger.group_id == user.group_id,
                Ledger.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if ledger is None:
        raise AppError(
            code="NOT_FOUND",
            message="Ledger not found.",
            message_ta="பட்டுவாடா கணக்கு கிடைக்கவில்லை.",
            status_code=status.HTTP_404_NOT_FOUND,
        )

    lines = list(
        (
            await db.execute(
                select(LedgerLine).where(
                    LedgerLine.ledger_id == ledger.id,
                    LedgerLine.group_id == user.group_id,
                    LedgerLine.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
    )
    net_by_member: dict[str, int] = {}
    for ln in lines:
        if ln.member_id is None:
            continue
        net_by_member[ln.member_id] = net_by_member.get(ln.member_id, 0) + ln.amount_paise

    target_ids = (
        [member_id]
        if member_id is not None
        else [mid for mid in sorted(net_by_member.keys()) if net_by_member[mid] > 0]
    )
    if not target_ids:
        raise AppError(
            code="NO_PAYABLE_LINES",
            message="No payable member lines found.",
            message_ta="செலுத்த வேண்டிய உறுப்பினர் வரிகள் இல்லை.",
            status_code=status.HTTP_409_CONFLICT,
        )

    batch_row = (
        await db.execute(
            select(PayoutBatch).where(
                PayoutBatch.group_id == user.group_id,
                PayoutBatch.ledger_id == ledger.id,
            )
        )
    ).scalar_one_or_none()
    if batch_row is None:
        batch_row = PayoutBatch(
            id=f"pb_{uuid.uuid4().hex[:16]}",
            group_id=user.group_id,
            ledger_id=ledger.id,
            status="partial",
            provider=f"SIMULATED_{upi_app.upper()}",
            idempotency_key=f"{ledger.id}:{ledger.rule_version}",
            version=1,
            created_at=now_ms,
            updated_at=now_ms,
            origin_device_id=user.device_id,
        )
        db.add(batch_row)
        txn_rows: list[PayoutTxn] = []
    else:
        txn_rows = list(
            (
                await db.execute(
                    select(PayoutTxn).where(PayoutTxn.batch_id == batch_row.id)
                )
            )
            .scalars()
            .all()
        )

    app_tag = "".join(ch for ch in upi_app.upper() if ch.isalnum())[:8] or "UPI"
    paid_by_member: dict[str, int] = {}
    for t in txn_rows:
        if t.status == "done":
            paid_by_member[t.member_id] = paid_by_member.get(t.member_id, 0) + t.amount_paise
    paid_count = 0
    paid_amount_paise = 0

    # Work keeps arriving after a payout, so pay only what is still outstanding.
    for mid in target_ids:
        amt = max(0, net_by_member.get(mid, 0) - paid_by_member.get(mid, 0))
        if amt <= 0:
            continue
        unfinished = next(
            (t for t in txn_rows if t.member_id == mid and t.status != "done"), None
        )
        provider_ref = f"SIM_{app_tag}_{uuid.uuid4().hex[:8].upper()}"
        if unfinished is not None:
            unfinished.amount_paise = amt
            unfinished.status = "done"
            unfinished.provider_ref = provider_ref
            unfinished.attempts += 1
            unfinished.version += 1
            unfinished.updated_at = now_ms
        else:
            txn_row = PayoutTxn(
                id=f"pt_{uuid.uuid4().hex[:16]}",
                group_id=user.group_id,
                batch_id=batch_row.id,
                member_id=mid,
                amount_paise=amt,
                status="done",
                provider_ref=provider_ref,
                attempts=1,
                last_error=None,
                receipt_spoken_at=None,
                version=1,
                created_at=now_ms,
                updated_at=now_ms,
                origin_device_id=user.device_id,
            )
            db.add(txn_row)
            txn_rows.append(txn_row)
        paid_by_member[mid] = paid_by_member.get(mid, 0) + amt
        paid_count += 1
        paid_amount_paise += amt

    payable_members = {mid for mid, val in net_by_member.items() if val > 0}
    all_paid = len(payable_members) > 0 and all(
        paid_by_member.get(mid, 0) >= net_by_member[mid] for mid in payable_members
    )
    batch_row.status = "done" if all_paid else "partial"
    batch_row.version += 1
    batch_row.updated_at = now_ms
    if all_paid and ledger.status != "paid":
        ledger.status = "paid"
        ledger.version += 1
        ledger.updated_at = now_ms

    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind=user.role,
        action="pay_member_simulated_upi",
        entity="payout_batch",
        entity_id=batch_row.id,
        before_data=None,
        after_data={
            "member_id": member_id or "all_pending",
            "upi_app": upi_app,
            "paid_count": paid_count,
            "amount_paise": paid_amount_paise,
            "order_id": ledger.order_id,
            "batch_status": batch_row.status,
        },
        device_id=user.device_id,
    )
    await db.commit()
    return _serialize_payout_batch(batch_row, txn_rows)
