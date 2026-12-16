"""Multi-agent Autopilot workflows for the SHG Group Leader.

Every workflow combines deterministic domain maths (integer paise, costing, allocation,
forecasting, ledger reconciliation) with optional consent-gated Groq language synthesis,
and outputs ONE human-approved Proposal so the leader replaces 6-12 clicks with one tap.
"""

from __future__ import annotations

import json
import re
import time
import uuid
from datetime import UTC, date, datetime, timedelta
from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.ai.groq_client import GroqGateway
from app.ai.guards import CloudUnavailable, strip_json_fences
from app.ai.schemas import WorkflowKind, WorkflowRunOut, WorkflowStepOut
from app.ai.workflows_extra import (
    run_buyer_quote_guard,
    run_inventory_restock,
    run_order_closeout,
    run_quorum_chaser,
    run_voice_batch_progress,
    run_weekly_report,
)
from app.auth.deps import CurrentUser
from app.domain.allocation import MemberCapacity, propose_allocation
from app.domain.costing import BomLine, cost_order
from app.domain.forecast import MemberProgress, forecast_order
from app.domain.money import Err
from app.domain.reassignment import (
    ReassignBehindMember,
    ReassignDonor,
    propose_reassignment,
)
from app.errors import AppError
from app.ledger.server_ledger import load_member_balances, refresh_server_ledger
from app.ledger.service import append_server_audit_log
from app.models import (
    AllocationLine,
    Consent,
    Group,
    Ledger,
    Member,
    Order,
    ProgressEntry,
    Proposal,
    SyncChange,
)
from app.sync.service import GROUP_LEADER_ONLY_OWNER, serialize_row

ACTIVE_ORDER_STATUSES = ("draft", "confirmed", "allocated", "inProgress")


def _format_inr(paise: int) -> str:
    rupees = paise // 100
    return f"₹{rupees:,}"


async def _has_cloud_ai_consent(db: AsyncSession, *, group_id: str, member_id: str) -> bool:
    row = (
        await db.execute(
            select(Consent)
            .where(
                Consent.group_id == group_id,
                Consent.member_id == member_id,
                Consent.purpose == "cloud_ai",
                Consent.deleted_at.is_(None),
            )
            .order_by(Consent.updated_at.desc(), Consent.created_at.desc())
            .limit(1)
        )
    ).scalar_one_or_none()
    return bool(row is not None and row.granted and row.revoked_at is None)


async def _polish_bilingual_message(
    db: AsyncSession,
    *,
    group_id: str,
    consented: bool,
    fallback_en: str,
    fallback_ta: str,
    context_prompt: str,
) -> tuple[str, str, str]:
    """Use Groq to draft warm bilingual copy when consented & available; never invent numbers."""
    if not consented:
        return fallback_ta, fallback_en, "deterministic"
    gateway = GroqGateway()
    if not gateway.settings.groq_api_key:
        return fallback_ta, fallback_en, "deterministic"
    try:
        raw, _model, _ms = await gateway.chat_json(
            db=db,
            group_id=group_id,
            kind="announcement",
            messages=[
                {
                    "role": "system",
                    "content": (
                        "You write short, respectful announcements for a Tamil Nadu Women's SHG. "
                        "Keep ALL numbers, names, and product names identical to the input facts. "
                        'Return ONLY JSON: {"text_ta": str, "text_en": str}.'
                    ),
                },
                {"role": "user", "content": context_prompt},
            ],
            max_tokens=240,
        )
        parsed = json.loads(strip_json_fences(raw))
        text_ta = str(parsed.get("text_ta") or "").strip()
        text_en = str(parsed.get("text_en") or "").strip()
        if text_ta and text_en:
            return text_ta, text_en, "groq"
    except (CloudUnavailable, AppError, ValueError, json.JSONDecodeError):
        pass
    return fallback_ta, fallback_en, "deterministic"


async def _queue_workflow_proposal(
    db: AsyncSession,
    *,
    user: CurrentUser,
    order_id: str | None,
    kind: str,
    payload: dict[str, Any],
    reason_en: str,
    reason_ta: str,
    now_ms: int,
) -> str:
    prop_id = f"prp_{uuid.uuid4().hex[:20]}"
    reasons_obj = {"en": reason_en, "ta": reason_ta, "summary": reason_en}
    proposal = Proposal(
        id=prop_id,
        group_id=user.group_id,
        order_id=order_id or "group",
        kind=kind,
        payload_json=json.dumps(payload, separators=(",", ":"), ensure_ascii=False),
        reasons_json=json.dumps(reasons_obj, separators=(",", ":"), ensure_ascii=False),
        status="pending",
        created_by="agent",
        decided_by_profile_id=None,
        decided_at=None,
        expires_at=now_ms + (24 * 3600 * 1000),
        version=1,
        created_at=now_ms,
        updated_at=now_ms,
        deleted_at=None,
        origin_device_id="server-autopilot",
    )
    db.add(proposal)
    await db.flush()
    db.add(
        SyncChange(
            group_id=user.group_id,
            entity="proposal",
            entity_id=proposal.id,
            owner_member_id=GROUP_LEADER_ONLY_OWNER,
            version=proposal.version,
            data_json=json.dumps(serialize_row(proposal), separators=(",", ":"), sort_keys=True),
            deleted=False,
            created_at=now_ms,
        )
    )
    await append_server_audit_log(
        db,
        group_id=user.group_id,
        now_ms=now_ms,
        actor_profile_id=user.profile_id,
        actor_kind="agent",
        action=f"propose_{kind}",
        entity="proposal",
        entity_id=proposal.id,
        before_data=None,
        after_data={"kind": kind, "order_id": order_id, "summary": reason_en},
        device_id="server-autopilot",
    )
    await db.flush()
    return prop_id


def _parse_order_instruction_deterministic(instruction: str) -> dict[str, Any]:
    """Deterministic parser for natural 1-line order descriptions (English/Tamil digits)."""
    text = instruction.strip()
    lower = text.lower()

    qty_match = re.search(
        r"\b(\d{2,5})\s*(?:bags?|totes?|pieces?|pcs?|units?|packets?|jars?|sarees?|baskets?|pouches?|பைகள்?|எண்ணிக்கை)?\b",
        lower,
    )
    quantity = int(qty_match.group(1)) if qty_match else 300
    quantity = max(20, min(10_000, quantity))

    days_match = re.search(r"\b(\d{1,3})\s*(?:days?|d\b|நாட்கள்|நாள்)", lower)
    deadline_days = int(days_match.group(1)) if days_match else 15
    deadline_days = max(3, min(90, deadline_days))

    rate_match = re.search(
        r"(?:@|at|₹|rs\.?\s*|rupees?\s*)(\d{2,5})\s*(?:rupees?|rs\.?|₹)?\s*(?:per|each|/unit|/bag|/pc|ஒன்றுக்கு)?",
        lower,
    )
    if rate_match:
        unit_price_rupees = int(rate_match.group(1))
    else:
        trailing_rupees = re.search(r"(\d{2,5})\s*(?:rupees?|rs\.?|₹)", lower)
        unit_price_rupees = int(trailing_rupees.group(1)) if trailing_rupees else 110
    unit_price_rupees = max(10, min(25_000, unit_price_rupees))

    mat_match = re.search(
        r"(?:materials?|raw\s+material|cloth|fabric|பொருள்)\s*(?:cost|is|:)?\s*(?:₹|rs\.?\s*)?(\d{2,7})",
        lower,
    )
    order_value_paise = quantity * unit_price_rupees * 100
    if mat_match:
        materials_paise = int(mat_match.group(1)) * 100
    else:
        materials_paise = (order_value_paise * 24) // 100

    # Labour rate defaults to ~65% of selling price (leaving ~11% margin after 24% materials)
    rate_paise_per_unit = max(1000, ((unit_price_rupees * 65) // 100) * 100)
    other_expenses_paise = max(0, (order_value_paise * 4) // 100)

    buyer_match = re.search(
        r"\bfor\s+([A-Za-z0-9 &.'-]{3,45}?)"
        r"(?=\s+(?:in|within|at|@|for|with|materials?|by|\d)|[,.]|$)",
        text,
        re.IGNORECASE,
    )
    buyer_name = buyer_match.group(1).strip() if buyer_match else "Coimbatore Retail Partner"

    product_match = re.search(
        r"\b\d{2,5}\s+([A-Za-z][A-Za-z\s-]{2,36}?)(?=\s+(?:for|in|within|at|@|worth|with|materials?|by|\d)|[,.]|$)",
        text,
        re.IGNORECASE,
    )
    product_name = (
        product_match.group(1).strip().title() if product_match else "Handcrafted Cloth Tote Bags"
    )

    return {
        "product_name": product_name,
        "product_name_ta": product_name,
        "buyer_name": buyer_name,
        "quantity": quantity,
        "deadline_days": deadline_days,
        "unit_price_paise": unit_price_rupees * 100,
        "order_value_paise": order_value_paise,
        "rate_paise_per_unit": rate_paise_per_unit,
        "materials_paise": materials_paise,
        "other_expenses_paise": other_expenses_paise,
    }


async def _extract_order_instruction(
    db: AsyncSession,
    *,
    group_id: str,
    consented: bool,
    instruction: str,
) -> tuple[dict[str, Any], str]:
    base = _parse_order_instruction_deterministic(instruction)
    if not consented or not instruction.strip():
        return base, "deterministic"
    gateway = GroqGateway()
    if not gateway.settings.groq_api_key:
        return base, "deterministic"
    try:
        raw, _model, _ms = await gateway.chat_json(
            db=db,
            group_id=group_id,
            kind="extract",
            messages=[
                {
                    "role": "system",
                    "content": (
                        "Extract bulk order details from a Women's SHG leader's sentence. "
                        "Return ONLY JSON with keys: product_name (English string), "
                        "product_name_ta (Tamil string), buyer_name (string), "
                        "quantity (positive int), deadline_days (int 3..90), "
                        "unit_price_rupees (positive int), "
                        "materials_rupees (non-negative int or null)."
                    ),
                },
                {"role": "user", "content": instruction},
            ],
            max_tokens=220,
        )
        parsed = json.loads(strip_json_fences(raw))
        qty = int(parsed.get("quantity") or base["quantity"])
        qty = max(20, min(10_000, qty))
        days = int(parsed.get("deadline_days") or base["deadline_days"])
        days = max(3, min(90, days))
        unit_rs = int(parsed.get("unit_price_rupees") or (base["unit_price_paise"] // 100))
        unit_rs = max(10, min(25_000, unit_rs))
        order_value_paise = qty * unit_rs * 100
        mat_rs = parsed.get("materials_rupees")
        materials_paise = (
            max(0, int(mat_rs) * 100)
            if isinstance(mat_rs, (int, float)) and mat_rs >= 0
            else (order_value_paise * 24) // 100
        )
        rate_paise_per_unit = max(1000, ((unit_rs * 65) // 100) * 100)
        other_expenses_paise = max(0, (order_value_paise * 4) // 100)
        return (
            {
                "product_name": str(parsed.get("product_name") or base["product_name"]).strip(),
                "product_name_ta": str(
                    parsed.get("product_name_ta")
                    or parsed.get("product_name")
                    or base["product_name_ta"]
                ).strip(),
                "buyer_name": str(parsed.get("buyer_name") or base["buyer_name"]).strip(),
                "quantity": qty,
                "deadline_days": days,
                "unit_price_paise": unit_rs * 100,
                "order_value_paise": order_value_paise,
                "rate_paise_per_unit": rate_paise_per_unit,
                "materials_paise": materials_paise,
                "other_expenses_paise": other_expenses_paise,
            },
            "groq",
        )
    except (CloudUnavailable, AppError, ValueError, TypeError, json.JSONDecodeError):
        return base, "deterministic"


async def _run_deadline_rescue(
    db: AsyncSession,
    *,
    user: CurrentUser,
    order_id: str | None,
    consented: bool,
    now_ms: int,
) -> WorkflowRunOut:
    today = datetime.now(tz=UTC).date()
    steps: list[WorkflowStepOut] = []

    target_order: Order | None = None
    if order_id:
        target_order = (
            await db.execute(
                select(Order).where(
                    Order.id == order_id,
                    Order.group_id == user.group_id,
                    Order.deleted_at.is_(None),
                )
            )
        ).scalar_one_or_none()
    if target_order is None:
        target_order = (
            await db.execute(
                select(Order)
                .where(
                    Order.group_id == user.group_id,
                    Order.deleted_at.is_(None),
                    Order.status.in_(ACTIVE_ORDER_STATUSES),
                )
                .order_by(Order.deadline.asc(), Order.created_at.desc())
                .limit(1)
            )
        ).scalar_one_or_none()

    if target_order is None:
        return WorkflowRunOut(
            workflow="deadline_rescue",
            title_en="Deadline Rescue Agent",
            title_ta="காலக்கெடு மீட்பு முகவர்",
            summary_en="No active orders need rebalancing right now.",
            summary_ta="தற்போது மறுபகிர்வு தேவையான செயலில் உள்ள ஆர்டர்கள் இல்லை.",
            steps=[
                WorkflowStepOut(
                    agent="Forecast Monitor",
                    label_en="Scanned active orders",
                    label_ta="ஆர்டர்கள் சரிபார்க்கப்பட்டன",
                    detail_en="0 active orders found.",
                    detail_ta="செயலில் உள்ள ஆர்டர்கள் இல்லை.",
                    status="done",
                )
            ],
            proposal_id=None,
            proposal_kind=None,
            action_label_en="All clear",
            action_label_ta="எல்லாம் சரியாக உள்ளது",
            preview={},
            clicks_saved=0,
            provider="deterministic",
            latency_ms=0,
        )

    members = (
        await db.execute(
            select(Member).where(
                Member.group_id == user.group_id,
                Member.deleted_at.is_(None),
                Member.active.is_(True),
            )
        )
    ).scalars().all()
    member_names = {m.id: m.display_name.split()[0] or m.id for m in members}
    member_names_ta = {m.id: m.display_name_ta or m.display_name for m in members}
    member_rates = {m.id: m.daily_rate_units for m in members}

    allocs = (
        await db.execute(
            select(AllocationLine).where(
                AllocationLine.group_id == user.group_id,
                AllocationLine.order_id == target_order.id,
                AllocationLine.deleted_at.is_(None),
            )
        )
    ).scalars().all()
    latest_ver = max((a.allocation_version for a in allocs), default=0)
    active_allocs = [a for a in allocs if a.allocation_version == latest_ver]

    progress_rows = (
        await db.execute(
            select(ProgressEntry).where(
                ProgressEntry.group_id == user.group_id,
                ProgressEntry.order_id == target_order.id,
                ProgressEntry.deleted_at.is_(None),
            )
        )
    ).scalars().all()
    completed_by_member: dict[str, int] = {}
    last_report_by_member: dict[str, date] = {}
    for p in progress_rows:
        completed_by_member[p.member_id] = completed_by_member.get(p.member_id, 0) + p.units
        try:
            d = date.fromisoformat(p.work_date)
            if p.member_id not in last_report_by_member or d > last_report_by_member[p.member_id]:
                last_report_by_member[p.member_id] = d
        except ValueError:
            pass

    created_d = datetime.fromtimestamp(target_order.created_at / 1000, tz=UTC).date()
    days_elapsed = max(1, (today - created_d).days)
    try:
        days_remaining = max(0, (date.fromisoformat(target_order.deadline) - today).days)
    except ValueError:
        days_remaining = 0

    forecast_inputs = [
        MemberProgress(
            member_id=a.member_id,
            allocated_units=a.units,
            completed_units=completed_by_member.get(a.member_id, 0),
            days_since_last_report=max(
                0, (today - last_report_by_member.get(a.member_id, created_d)).days
            ),
        )
        for a in active_allocs
    ]
    at_risk_ids: list[str] = []
    if forecast_inputs:
        f_res = forecast_order(
            members=forecast_inputs,
            days_elapsed=days_elapsed,
            days_remaining=days_remaining,
        )
        if not isinstance(f_res, Err):
            at_risk_ids = [mf.member_id for mf in f_res.value.members if mf.at_risk]

    ranked = sorted(
        active_allocs,
        key=lambda a: (completed_by_member.get(a.member_id, 0) / max(1, a.units), a.member_id),
    )
    if not ranked:
        return WorkflowRunOut(
            workflow="deadline_rescue",
            title_en="Deadline Rescue Agent",
            title_ta="காலக்கெடு மீட்பு முகவர்",
            summary_en=f"{target_order.product_name} has no member allocations yet.",
            summary_ta=f"{target_order.product_name_ta} ஆர்டருக்கு ஒதுக்கீடுகள் இல்லை.",
            steps=[],
            proposal_id=None,
            proposal_kind=None,
            action_label_en="No allocations",
            action_label_ta="ஒதுக்கீடு இல்லை",
            preview={},
            clicks_saved=0,
        )

    behind_alloc = ranked[0]
    behind_name = member_names.get(behind_alloc.member_id, behind_alloc.member_id)
    behind_name_ta = member_names_ta.get(behind_alloc.member_id, behind_name)
    behind_done = completed_by_member.get(behind_alloc.member_id, 0)
    steps.append(
        WorkflowStepOut(
            agent="Forecast Monitor",
            label_en="Diagnosed pace risk",
            label_ta="வேக ஆபத்து கண்டறியப்பட்டது",
            detail_en=(
                f"{target_order.product_name}: {behind_name} is at "
                f"{behind_done}/{behind_alloc.units} units "
                f"({len(at_risk_ids)} member(s) flagged at risk, {days_remaining}d left)."
            ),
            detail_ta=(
                f"{target_order.product_name_ta}: {behind_name_ta} "
                f"{behind_done}/{behind_alloc.units} யூனிட்கள் முடித்துள்ளார் "
                f"({days_remaining} நாட்கள் மீதம்)."
            ),
            status="warning" if at_risk_ids else "done",
        )
    )

    behind_in = ReassignBehindMember(
        member_id=behind_alloc.member_id,
        allocated_units=behind_alloc.units,
        completed_units=behind_done,
    )
    donors_in = [
        ReassignDonor(
            member_id=a.member_id,
            allocated_units=a.units,
            completed_units=completed_by_member.get(a.member_id, 0),
            capacity_left=max(member_rates.get(a.member_id, 2) * 20, a.units + 20),
        )
        for a in active_allocs
        if a.member_id != behind_alloc.member_id
    ]
    r_res = propose_reassignment(
        behind=behind_in,
        donors=donors_in,
        days_elapsed=days_elapsed,
        days_remaining=days_remaining,
    )
    if isinstance(r_res, Err) or r_res.value.moved_total <= 0:
        steps.append(
            WorkflowStepOut(
                agent="Rebalance Optimizer",
                label_en="Group is on pace",
                label_ta="குழு திட்டப்படி உள்ளது",
                detail_en="No unit transfers are required to meet the deadline.",
                detail_ta="காலக்கெடுவை அடைய யூனிட் மாற்றம் தேவையில்லை.",
                status="done",
            )
        )
        return WorkflowRunOut(
            workflow="deadline_rescue",
            title_en="Deadline Rescue Agent",
            title_ta="காலக்கெடு மீட்பு முகவர்",
            summary_en=(
                f"All members on {target_order.product_name} are on pace "
                f"for {target_order.deadline}."
            ),
            summary_ta=f"{target_order.product_name_ta} ஆர்டரில் அனைவரும் திட்டப்படி உள்ளனர்.",
            steps=steps,
            proposal_id=None,
            proposal_kind=None,
            action_label_en="No changes needed",
            action_label_ta="மாற்றம் தேவையில்லை",
            preview={"order_id": target_order.id, "moves": []},
            clicks_saved=4,
            provider="deterministic",
        )

    plan = r_res.value
    moves = [
        {
            "from_member_id": m.from_member_id,
            "from_name": member_names.get(m.from_member_id, m.from_member_id),
            "to_member_id": m.to_member_id,
            "to_name": member_names.get(m.to_member_id, m.to_member_id),
            "units": m.units,
        }
        for m in plan.moves
    ]
    move_summary = ", ".join(f"{mv['to_name']} (+{mv['units']})" for mv in moves)
    steps.append(
        WorkflowStepOut(
            agent="Rebalance Optimizer",
            label_en="Computed fair unit transfers",
            label_ta="நியாயமான மறுபகிர்வு கணக்கிடப்பட்டது",
            detail_en=f"Move {plan.moved_total} units from {behind_name} → {move_summary}.",
            detail_ta=(
                f"{behind_name_ta}-இடமிருந்து {plan.moved_total} யூனிட்கள் மாற்றம்."
            ),
            status="ready",
        )
    )

    fallback_en = (
        f"Schedule update for {target_order.product_name}: {plan.moved_total} units from "
        f"{behind_name} are shared with {move_summary} so we finish on time "
        f"by {target_order.deadline}."
    )
    fallback_ta = (
        f"{target_order.product_name_ta} பணி புதுப்பிப்பு: {target_order.deadline}-க்குள் முடிக்க "
        f"{plan.moved_total} யூனிட்கள் சக உறுப்பினர்களுடன் பகிரப்பட்டுள்ளன."
    )
    ann_ta, ann_en, provider = await _polish_bilingual_message(
        db,
        group_id=user.group_id,
        consented=consented,
        fallback_en=fallback_en,
        fallback_ta=fallback_ta,
        context_prompt=(
            f"Order: {target_order.product_name} (deadline {target_order.deadline}). "
            f"Moving {plan.moved_total} units from {behind_name} to {move_summary}. "
            "Draft a kind, supportive SHG announcement."
        ),
    )
    steps.append(
        WorkflowStepOut(
            agent="Communications Drafter",
            label_en="Prepared bilingual group update",
            label_ta="இருமொழி குழு அறிவிப்பு தயார்",
            detail_en=ann_en,
            detail_ta=ann_ta,
            status="ready",
        )
    )

    rescue_reason = (
        f"Deadline rescue for {target_order.product_name}: move {plan.moved_total} units"
    )
    payload: dict[str, Any] = {
        "kind": "workflow_deadline_rescue",
        "order_id": target_order.id,
        "product_name": target_order.product_name,
        "moves": moves,
        "moved_total": plan.moved_total,
        "new_allocations": plan.new_allocations,
        "announcement": {"text_ta": ann_ta, "text_en": ann_en},
        "reason": rescue_reason,
    }
    prop_id = await _queue_workflow_proposal(
        db,
        user=user,
        order_id=target_order.id,
        kind="workflow_deadline_rescue",
        payload=payload,
        reason_en=rescue_reason,
        reason_ta=f"{target_order.product_name_ta} காலக்கெடு மறுபகிர்வு ({plan.moved_total} யூனிட்கள்)",
        now_ms=now_ms,
    )
    await db.commit()

    return WorkflowRunOut(
        workflow="deadline_rescue",
        title_en="Deadline Rescue Ready",
        title_ta="காலக்கெடு மீட்பு திட்டம் தயார்",
        summary_en=(
            f"Ready to move {plan.moved_total} units from {behind_name} to {move_summary} "
            f"and notify the group in Tamil & English."
        ),
        summary_ta=(
            f"{behind_name_ta}-இடமிருந்து {plan.moved_total} "
            "யூனிட்களை மாற்றி குழுவுக்கு அறிவிக்கத் தயார்."
        ),
        steps=steps,
        proposal_id=prop_id,
        proposal_kind="workflow_deadline_rescue",
        action_label_en="Approve: Rebalance & Notify Group",
        action_label_ta="ஏற்கவும்: மறுபகிர்வு & அறிவிப்பு",
        preview={
            "order_id": target_order.id,
            "product_name": target_order.product_name,
            "moves": moves,
            "moved_total": plan.moved_total,
            "announcement": {"text_ta": ann_ta, "text_en": ann_en},
        },
        clicks_saved=8,
        provider=provider,
    )


async def _run_daily_checkin(
    db: AsyncSession,
    *,
    user: CurrentUser,
    consented: bool,
    now_ms: int,
) -> WorkflowRunOut:
    today_iso = datetime.now(tz=UTC).date().isoformat()
    orders = (
        await db.execute(
            select(Order)
            .where(
                Order.group_id == user.group_id,
                Order.deleted_at.is_(None),
                Order.status.in_(ACTIVE_ORDER_STATUSES),
            )
            .order_by(Order.deadline.asc())
        )
    ).scalars().all()
    members = (
        await db.execute(
            select(Member).where(
                Member.group_id == user.group_id,
                Member.deleted_at.is_(None),
                Member.active.is_(True),
            )
        )
    ).scalars().all()
    member_names = {m.id: m.display_name.split()[0] or m.id for m in members}

    today_progress = (
        await db.execute(
            select(ProgressEntry).where(
                ProgressEntry.group_id == user.group_id,
                ProgressEntry.work_date == today_iso,
                ProgressEntry.deleted_at.is_(None),
            )
        )
    ).scalars().all()
    reported_today = {p.member_id for p in today_progress}
    not_reported = [member_names[m.id] for m in members if m.id not in reported_today]

    all_progress = (
        await db.execute(
            select(ProgressEntry).where(
                ProgressEntry.group_id == user.group_id,
                ProgressEntry.deleted_at.is_(None),
            )
        )
    ).scalars().all()
    done_by_order: dict[str, int] = {}
    for p in all_progress:
        done_by_order[p.order_id] = done_by_order.get(p.order_id, 0) + p.units

    total_qty = sum(o.quantity for o in orders)
    total_done = sum(done_by_order.get(o.id, 0) for o in orders)
    pct = (total_done * 100) // max(1, total_qty) if total_qty else 0
    lead_order = orders[0] if orders else None

    balances = await load_member_balances(db, group_id=user.group_id)
    unpaid_paise = sum(b.outstanding_paise for b in balances)

    steps = [
        WorkflowStepOut(
            agent="Attendance Scanner",
            label_en="Checked today's progress logs",
            label_ta="இன்றைய பணி பதிவுகள் சரிபார்க்கப்பட்டன",
            detail_en=(
                f"{len(reported_today)} of {len(members)} members reported today; "
                f"{len(not_reported)} pending check-in."
            ),
            detail_ta=(
                f"{len(members)} உறுப்பினர்களில் {len(reported_today)} பேர் இன்று பதிவு செய்துள்ளனர்; "
                f"{len(not_reported)} பேர் இன்னும் பதிவு செய்யவில்லை."
            ),
            status="warning" if not_reported else "done",
        ),
        WorkflowStepOut(
            agent="Operations Analyst",
            label_en="Summarized live SHG KPIs",
            label_ta="குழு செயல்பாட்டு நிலை தொகுக்கப்பட்டது",
            detail_en=(
                f"{len(orders)} active order(s) at {pct}% ({total_done}/{total_qty} units); "
                f"unpaid member earnings: {_format_inr(unpaid_paise)}."
            ),
            detail_ta=(
                f"{len(orders)} ஆர்டர்கள் {pct}% முடிந்துள்ளன ({total_done}/{total_qty}); "
                f"நிலுவை ஊதியம்: {_format_inr(unpaid_paise)}."
            ),
            status="done",
        ),
    ]

    order_ref = lead_order.product_name if lead_order else "our active order"
    order_ref_ta = lead_order.product_name_ta if lead_order else "நமது ஆர்டர்"
    deadline_ref = lead_order.deadline if lead_order else "this week"

    fallback_en = (
        f"Vanakkam sisters! Quick check-in for {order_ref} (deadline {deadline_ref}): "
        f"we are at {pct}% ({total_done}/{total_qty} units). Please log today's finished units "
        "by voice or keypad before 6 PM."
    )
    fallback_ta = (
        f"வணக்கம் சகோதரிகளே! {order_ref_ta} ஆர்டரில் {pct}% ({total_done}/{total_qty} யூனிட்கள்) "
        f"முடிந்துள்ளது (காலக்கெடு {deadline_ref}). "
        "மாலை 6 மணிக்குள் இன்றைய வேலையை குரல் வழியே பதிவு செய்யவும்."
    )
    ann_ta, ann_en, provider = await _polish_bilingual_message(
        db,
        group_id=user.group_id,
        consented=consented,
        fallback_en=fallback_en,
        fallback_ta=fallback_ta,
        context_prompt=(
            f"Active order: {order_ref}, progress {total_done}/{total_qty} ({pct}%), "
            f"deadline {deadline_ref}. {len(not_reported)} members have not logged today yet. "
            "Draft a warm evening check-in reminder in Tamil and English."
        ),
    )
    steps.append(
        WorkflowStepOut(
            agent="Check-in Nudge Drafter",
            label_en="Drafted bilingual check-in reminder",
            label_ta="இருமொழி நினைவூட்டல் தயார்",
            detail_en=ann_en,
            detail_ta=ann_ta,
            status="ready",
        )
    )

    payload = {
        "kind": "announcement",
        "topic": f"Daily check-in for {order_ref}",
        "text_ta": ann_ta,
        "text_en": ann_en,
    }
    prop_id = await _queue_workflow_proposal(
        db,
        user=user,
        order_id=lead_order.id if lead_order else None,
        kind="announcement",
        payload=payload,
        reason_en=f"Daily progress check-in reminder ({len(not_reported)} pending today)",
        reason_ta=f"தினசரி பணி நினைவூட்டல் ({len(not_reported)} பேர் இன்னும் பதிவு செய்யவில்லை)",
        now_ms=now_ms,
    )
    await db.commit()

    return WorkflowRunOut(
        workflow="daily_checkin",
        title_en="Morning Briefing & Check-in Ready",
        title_ta="தினசரி சுருக்கம் & நினைவூட்டல் தயார்",
        summary_en=(
            f"{len(orders)} active order(s) at {pct}% ({total_done}/{total_qty} units), "
            f"{len(not_reported)} member(s) haven't logged today, and {_format_inr(unpaid_paise)} "
            "is pending payout. Ready to broadcast a gentle reminder."
        ),
        summary_ta=(
            f"{len(orders)} ஆர்டர்கள் {pct}% முடிந்துள்ளன. {len(not_reported)} உறுப்பினர்கள் "
            f"இன்று பதிவு செய்யவில்லை; நிலுவை ஊதியம் {_format_inr(unpaid_paise)}."
        ),
        steps=steps,
        proposal_id=prop_id,
        proposal_kind="announcement",
        action_label_en="Approve & Broadcast Check-in",
        action_label_ta="ஏற்று நினைவூட்டலை அனுப்பு",
        preview={
            "not_reported_count": len(not_reported),
            "not_reported_names": not_reported[:8],
            "progress_pct": pct,
            "unpaid_paise": unpaid_paise,
            "announcement": {"text_ta": ann_ta, "text_en": ann_en},
        },
        clicks_saved=6,
        provider=provider,
    )


async def _run_smart_order(
    db: AsyncSession,
    *,
    user: CurrentUser,
    instruction: str | None,
    consented: bool,
    now_ms: int,
) -> WorkflowRunOut:
    raw_text = (instruction or "").strip() or (
        "300 Jute Shopping Bags for Madras Crafts Emporium in 15 days at 120 rupees each, "
        "materials 9000"
    )
    parsed, provider = await _extract_order_instruction(
        db, group_id=user.group_id, consented=consented, instruction=raw_text
    )

    quantity = int(parsed["quantity"])
    deadline_days = int(parsed["deadline_days"])
    order_value_paise = int(parsed["order_value_paise"])
    rate_paise_per_unit = int(parsed["rate_paise_per_unit"])
    materials_paise = int(parsed["materials_paise"])
    other_expenses_paise = int(parsed["other_expenses_paise"])
    deadline_iso = (datetime.now(tz=UTC).date() + timedelta(days=deadline_days)).isoformat()

    steps: list[WorkflowStepOut] = [
        WorkflowStepOut(
            agent="Order Intake Extractor",
            label_en="Extracted structured order fields",
            label_ta="ஆர்டர் விவரங்கள் பிரித்தெடுக்கப்பட்டன",
            detail_en=(
                f"{quantity} × {parsed['product_name']} for {parsed['buyer_name']} · "
                f"Value {_format_inr(order_value_paise)} · Due {deadline_iso}"
            ),
            detail_ta=(
                f"{quantity} × {parsed['product_name_ta']} ({parsed['buyer_name']}) · "
                f"மதிப்பு {_format_inr(order_value_paise)} · காலக்கெடு {deadline_iso}"
            ),
            status="done",
        )
    ]

    unit_material_paise = materials_paise // max(1, quantity)
    cost_res = cost_order(
        order_value_paise=order_value_paise,
        quantity=quantity,
        bom_lines=[
            BomLine(
                item="Materials",
                qty_per_unit_milli=1000,
                unit_price_paise=unit_material_paise,
            )
        ],
        rate_paise_per_unit=rate_paise_per_unit,
        other_fixed_paise=other_expenses_paise,
        group_fund_pct=0,
    )
    if isinstance(cost_res, Err):
        raise AppError(
            code="VALIDATION_ERROR",
            message=cost_res.error.message,
            message_ta="ஆர்டர் செலவு கணக்கீடு தவறானது.",
            status_code=422,
        )
    costing = cost_res.value
    steps.append(
        WorkflowStepOut(
            agent="BOM Costing Guard",
            label_en=f"Deterministic costing: {costing.status.value}",
            label_ta=f"செலவு சரிபார்ப்பு: {costing.status.value}",
            detail_en=(
                f"Unit cost {_format_inr(costing.unit_cost_paise)} vs offered "
                f"{_format_inr(costing.offered_per_unit_paise)} "
                f"(margin {_format_inr(costing.margin_per_unit_paise)}/unit, "
                f"member pay {_format_inr(rate_paise_per_unit)}/unit)."
            ),
            detail_ta=(
                f"யூனிட் செலவு {_format_inr(costing.unit_cost_paise)} · "
                f"விலை {_format_inr(costing.offered_per_unit_paise)} · "
                f"உறுப்பினர் கூலி {_format_inr(rate_paise_per_unit)}/யூனிட்."
            ),
            status="warning" if costing.status.value != "OK" else "done",
        )
    )

    group = (
        await db.execute(select(Group).where(Group.id == user.group_id, Group.deleted_at.is_(None)))
    ).scalar_one_or_none()
    fairness_cap_bps = 1500
    if group is not None:
        try:
            fairness_cap_bps = int(json.loads(group.settings_json).get("fairness_cap_bps", 1500))
        except (ValueError, TypeError, json.JSONDecodeError):
            fairness_cap_bps = 1500

    members = (
        await db.execute(
            select(Member).where(
                Member.group_id == user.group_id,
                Member.deleted_at.is_(None),
                Member.active.is_(True),
            )
        )
    ).scalars().all()
    capacities = [
        MemberCapacity(
            member_id=m.id,
            name=m.display_name,
            daily_rate_units=max(1, m.daily_rate_units),
            available_days=deadline_days,
            capacity_units=max(1, m.daily_rate_units) * deadline_days,
            recent_units=0,
        )
        for m in members
    ]
    alloc_res = propose_allocation(
        members=capacities,
        quantity=quantity,
        fairness_cap_bps=fairness_cap_bps,
    )
    if isinstance(alloc_res, Err):
        # Relax cap cleanly to capacity-only if fairness cap is too narrow for small teams
        alloc_res = propose_allocation(
            members=capacities,
            quantity=quantity,
            fairness_cap_bps=10000,
        )

    alloc_lines: list[dict[str, Any]] = []
    if not isinstance(alloc_res, Err):
        name_map = {m.id: m.display_name.split()[0] or m.id for m in members}
        alloc_lines = [
            {
                "member_id": ln.member_id,
                "name": name_map.get(ln.member_id, ln.member_id),
                "units": ln.units,
            }
            for ln in alloc_res.value.lines
            if ln.units > 0
        ]
        steps.append(
            WorkflowStepOut(
                agent="Fairness Allocator",
                label_en=f"Split {quantity} units across {len(alloc_lines)} members",
                label_ta=f"{len(alloc_lines)} உறுப்பினர்களுக்கு {quantity} யூனிட்கள் பகிரப்பட்டன",
                detail_en=", ".join(f"{a['name']}: {a['units']}" for a in alloc_lines[:6])
                + (f" +{len(alloc_lines) - 6} more" if len(alloc_lines) > 6 else ""),
                detail_ta=f"{len(alloc_lines)} உறுப்பினர்களுக்கு திறன் அடிப்படையில் நியாயமான பகிர்வு.",
                status="ready",
            )
        )
    else:
        steps.append(
            WorkflowStepOut(
                agent="Fairness Allocator",
                label_en="Capacity warning",
                label_ta="திறன் எச்சரிக்கை",
                detail_en=alloc_res.error.message,
                detail_ta="உறுப்பினர் திறன் அளவை விட ஆர்டர் அளவு அதிகம்.",
                status="warning",
            )
        )

    ann_en = (
        f"New bulk order started: {quantity} {parsed['product_name']} for {parsed['buyer_name']} "
        f"(deadline {deadline_iso}, member rate {_format_inr(rate_paise_per_unit)}/unit). "
        "Check My Work to view your fair allocation!"
    )
    ann_ta = (
        f"புதிய ஆர்டர் தொடங்கப்பட்டது: {quantity} {parsed['product_name_ta']} "
        f"(காலக்கெடு {deadline_iso}, கூலி {_format_inr(rate_paise_per_unit)}/யூனிட்). "
        "உங்கள் ஒதுக்கீட்டைச் சரிபார்க்கவும்."
    )

    planned_order_id = f"ord_{uuid.uuid4().hex[:12]}"
    payload = {
        "kind": "workflow_smart_order",
        "order": {
            "id": planned_order_id,
            "product_name": parsed["product_name"],
            "product_name_ta": parsed["product_name_ta"],
            "buyer_name": parsed["buyer_name"],
            "quantity": quantity,
            "order_value_paise": order_value_paise,
            "rate_paise_per_unit": rate_paise_per_unit,
            "materials_paise": materials_paise,
            "other_expenses_paise": other_expenses_paise,
            "deadline": deadline_iso,
        },
        "allocations": {a["member_id"]: a["units"] for a in alloc_lines},
        "allocation_preview": alloc_lines,
        "costing": {
            "status": costing.status.value,
            "unit_cost_paise": costing.unit_cost_paise,
            "offered_per_unit_paise": costing.offered_per_unit_paise,
            "margin_per_unit_paise": costing.margin_per_unit_paise,
            "suggested_price_per_unit_paise": costing.suggested_price_per_unit_paise,
        },
        "announcement": {"text_ta": ann_ta, "text_en": ann_en},
    }
    prop_id = await _queue_workflow_proposal(
        db,
        user=user,
        order_id=planned_order_id,
        kind="workflow_smart_order",
        payload=payload,
        reason_en=f"Create & auto-allocate {quantity} {parsed['product_name']}",
        reason_ta=f"{quantity} {parsed['product_name_ta']} ஆர்டர் உருவாக்கம் & பகிர்வு",
        now_ms=now_ms,
    )
    await db.commit()

    return WorkflowRunOut(
        workflow="smart_order",
        title_en="Smart Order Plan Ready",
        title_ta="புதிய ஆர்டர் திட்டம் தயார்",
        summary_en=(
            f"Costed {quantity} × {parsed['product_name']} ({_format_inr(order_value_paise)}, "
            f"margin {costing.status.value}) and fairly split across {len(alloc_lines)} members."
        ),
        summary_ta=(
            f"{quantity} {parsed['product_name_ta']} ({_format_inr(order_value_paise)}, "
            f"நிலை {costing.status.value}) — {len(alloc_lines)} உறுப்பினர்களுக்குப் பகிரத் தயார்."
        ),
        steps=steps,
        proposal_id=prop_id,
        proposal_kind="workflow_smart_order",
        action_label_en="Approve: Create Order, Allocate & Notify",
        action_label_ta="ஏற்கவும்: உருவாக்கு, பகிர் & அறிவி",
        preview={
            "order": payload["order"],
            "costing": payload["costing"],
            "allocations": alloc_lines,
            "announcement": payload["announcement"],
        },
        clicks_saved=12,
        provider=provider,
    )


async def _run_payout_prep(
    db: AsyncSession,
    *,
    user: CurrentUser,
    consented: bool,
    now_ms: int,
) -> WorkflowRunOut:
    orders = (
        await db.execute(
            select(Order).where(Order.group_id == user.group_id, Order.deleted_at.is_(None))
        )
    ).scalars().all()
    refreshed = 0
    for order in orders:
        led = await refresh_server_ledger(db, order=order, now_ms=now_ms)
        if led is not None:
            refreshed += 1
    await db.flush()

    ledgers = (
        await db.execute(
            select(Ledger).where(Ledger.group_id == user.group_id, Ledger.deleted_at.is_(None))
        )
    ).scalars().all()
    unverified_ids = [led.id for led in ledgers if led.status != "verified"]

    balances = await load_member_balances(db, group_id=user.group_id)
    total_earned = sum(b.net_paise for b in balances)
    total_paid = sum(b.paid_paise for b in balances)
    total_unpaid = sum(b.outstanding_paise for b in balances)
    unpaid_members = len({b.member_id for b in balances if b.outstanding_paise > 0})

    steps = [
        WorkflowStepOut(
            agent="Ledger Reconciler",
            label_en=f"Recomputed {refreshed} order ledger(s)",
            label_ta=f"{refreshed} ஆர்டர் பேரேடுகள் சரிபார்க்கப்பட்டன",
            detail_en=(
                f"{len(ledgers)} ledger(s) checked deterministically in integer paise; "
                f"{len(unverified_ids)} ready to mark verified."
            ),
            detail_ta=(
                f"{len(ledgers)} பேரேடுகள் துல்லியமாக கணக்கிடப்பட்டன; "
                f"{len(unverified_ids)} சரிபார்க்கத் தயார்."
            ),
            status="done",
        ),
        WorkflowStepOut(
            agent="Fair-Pay Auditor",
            label_en="Audited unpaid member balances",
            label_ta="நிலுவை ஊதியம் கணக்கிடப்பட்டது",
            detail_en=(
                f"Earned {_format_inr(total_earned)} · Paid {_format_inr(total_paid)} · "
                f"Pending {_format_inr(total_unpaid)} across {unpaid_members} member(s) "
                "(Simulated UPI release requires human tap)."
            ),
            detail_ta=(
                f"மொத்த ஊதியம் {_format_inr(total_earned)} · வழங்கப்பட்டது {_format_inr(total_paid)} · "
                f"நிலுவை {_format_inr(total_unpaid)} ({unpaid_members} உறுப்பினர்கள்)."
            ),
            status="ready" if total_unpaid > 0 else "done",
        ),
    ]

    fallback_en = (
        f"Payout review ready: {_format_inr(total_unpaid)} is pending across {unpaid_members} "
        "member(s). Please open My Earnings to hear your breakdown and confirm "
        "before Simulated UPI payout."
    )
    fallback_ta = (
        f"ஊதிய சரிபார்ப்பு தயார்: {unpaid_members} உறுப்பினர்களுக்கு {_format_inr(total_unpaid)} "
        "நிலுவையில் உள்ளது. உங்கள் வருமான விளக்கத்தைக் கேட்டு உறுதிப்படுத்தவும்."
    )
    ann_ta, ann_en, provider = await _polish_bilingual_message(
        db,
        group_id=user.group_id,
        consented=consented,
        fallback_en=fallback_en,
        fallback_ta=fallback_ta,
        context_prompt=(
            f"Pending payout total: {_format_inr(total_unpaid)} for {unpaid_members} members. "
            "Invite members and 2nd approver to hear and confirm their fair-pay ledger."
        ),
    )
    steps.append(
        WorkflowStepOut(
            agent="Approver Notifier",
            label_en="Prepared member & approver payout notice",
            label_ta="ஊதிய சரிபார்ப்பு அறிவிப்பு தயார்",
            detail_en=ann_en,
            detail_ta=ann_ta,
            status="ready",
        )
    )

    payload = {
        "kind": "workflow_payout_prep",
        "ledger_ids": unverified_ids,
        "total_unpaid_paise": total_unpaid,
        "unpaid_members": unpaid_members,
        "announcement": {"text_ta": ann_ta, "text_en": ann_en},
    }
    prop_id = await _queue_workflow_proposal(
        db,
        user=user,
        order_id=orders[0].id if orders else None,
        kind="workflow_payout_prep",
        payload=payload,
        reason_en=f"Verify {len(unverified_ids)} ledger(s) & notify {unpaid_members} member(s)",
        reason_ta=f"{len(unverified_ids)} பேரேடுகளை சரிபார்த்து {unpaid_members} பேருக்கு அறிவிக்கவும்",
        now_ms=now_ms,
    )
    await db.commit()

    return WorkflowRunOut(
        workflow="payout_prep",
        title_en="Payout Audit & Verification Ready",
        title_ta="ஊதிய தணிக்கை & சரிபார்ப்பு தயார்",
        summary_en=(
            f"Reconciled {len(ledgers)} ledger(s). {_format_inr(total_unpaid)} pending across "
            f"{unpaid_members} member(s). Approve to verify ledgers and notify approvers."
        ),
        summary_ta=(
            f"{len(ledgers)} பேரேடுகள் சரிபார்க்கப்பட்டன. {unpaid_members} உறுப்பினர்களுக்கு "
            f"{_format_inr(total_unpaid)} நிலுவையில் உள்ளது."
        ),
        steps=steps,
        proposal_id=prop_id,
        proposal_kind="workflow_payout_prep",
        action_label_en="Approve: Verify Ledgers & Notify Group",
        action_label_ta="ஏற்கவும்: சரிபார் & அறிவி",
        preview={
            "ledgers_checked": len(ledgers),
            "unverified_count": len(unverified_ids),
            "total_earned_paise": total_earned,
            "total_paid_paise": total_paid,
            "total_unpaid_paise": total_unpaid,
            "unpaid_members": unpaid_members,
            "announcement": {"text_ta": ann_ta, "text_en": ann_en},
        },
        clicks_saved=6,
        provider=provider,
    )


async def run_agentic_workflow(
    db: AsyncSession,
    *,
    user: CurrentUser,
    workflow: WorkflowKind,
    order_id: str | None = None,
    instruction: str | None = None,
    inventory_items: list[dict[str, Any]] | None = None,
) -> WorkflowRunOut:
    """Execute one of the 10 multi-agent SHG leader workflows and queue a 1-tap Proposal."""
    started = time.perf_counter()
    now_ms = int(time.time() * 1000)
    consented = await _has_cloud_ai_consent(
        db, group_id=user.group_id, member_id=user.profile_id
    )

    if workflow == "deadline_rescue":
        out = await _run_deadline_rescue(
            db, user=user, order_id=order_id, consented=consented, now_ms=now_ms
        )
    elif workflow == "daily_checkin":
        out = await _run_daily_checkin(db, user=user, consented=consented, now_ms=now_ms)
    elif workflow == "smart_order":
        out = await _run_smart_order(
            db, user=user, instruction=instruction, consented=consented, now_ms=now_ms
        )
    elif workflow == "payout_prep":
        out = await _run_payout_prep(db, user=user, consented=consented, now_ms=now_ms)
    elif workflow == "voice_batch_progress":
        out = await run_voice_batch_progress(
            db,
            user=user,
            order_id=order_id,
            instruction=instruction,
            consented=consented,
            now_ms=now_ms,
            queue_proposal=_queue_workflow_proposal,
        )
    elif workflow == "order_closeout":
        out = await run_order_closeout(
            db,
            user=user,
            order_id=order_id,
            consented=consented,
            now_ms=now_ms,
            queue_proposal=_queue_workflow_proposal,
            polish_bilingual=_polish_bilingual_message,
        )
    elif workflow == "inventory_restock":
        out = await run_inventory_restock(
            db,
            user=user,
            inventory_items=inventory_items,
            consented=consented,
            now_ms=now_ms,
            queue_proposal=_queue_workflow_proposal,
            polish_bilingual=_polish_bilingual_message,
        )
    elif workflow == "buyer_quote_guard":
        out = await run_buyer_quote_guard(
            db,
            user=user,
            order_id=order_id,
            consented=consented,
            now_ms=now_ms,
            queue_proposal=_queue_workflow_proposal,
            polish_bilingual=_polish_bilingual_message,
        )
    elif workflow == "quorum_chaser":
        out = await run_quorum_chaser(
            db,
            user=user,
            consented=consented,
            now_ms=now_ms,
            queue_proposal=_queue_workflow_proposal,
            polish_bilingual=_polish_bilingual_message,
        )
    elif workflow == "weekly_report":
        out = await run_weekly_report(
            db,
            user=user,
            now_ms=now_ms,
            queue_proposal=_queue_workflow_proposal,
        )
    else:
        raise AppError(
            code="VALIDATION_ERROR",
            message=f"Unsupported workflow: {workflow}",
            message_ta="தவறான பணிப்பாய்வு.",
            status_code=422,
        )

    out.latency_ms = int((time.perf_counter() - started) * 1000)
    return out
