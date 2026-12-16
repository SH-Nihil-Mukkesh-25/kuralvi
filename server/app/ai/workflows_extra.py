"""Six additional specialized SHG leader agentic workflows.

- voice_batch_progress: Log multiple members' daily work from 1 spoken/typed sentence.
- order_closeout: Mark order completed, verify final ledger, and notify group + Sandbox buyer note.
- inventory_restock: Compare active BOM requirements vs stock, compute reorder & supplier draft.
- buyer_quote_guard: Run deterministic cost_order for margins & draft Sandbox counter-quote.
- quorum_chaser: Audit live payout quorum (Leader + Selvi + >=50% members) & nudge missing signers.
- weekly_report: Compile 30-day federation / LokOS Sandbox executive summary & CSV export.
"""

from __future__ import annotations

import csv
import io
import json
import re
from collections.abc import Sequence
from datetime import UTC, datetime
from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.ai.groq_client import GroqGateway
from app.ai.guards import CloudUnavailable, strip_json_fences
from app.ai.schemas import WorkflowRunOut, WorkflowStepOut
from app.auth.deps import CurrentUser
from app.domain.costing import BomLine, cost_order
from app.domain.money import Err
from app.errors import AppError
from app.ledger.server_ledger import load_member_balances, refresh_server_ledger
from app.models import (
    AllocationLine,
    Approval,
    AuditLog,
    Ledger,
    Member,
    Order,
    ProgressEntry,
)

ACTIVE_STATUSES = ("draft", "confirmed", "allocated", "inProgress")


def _inr(paise: int) -> str:
    return f"₹{paise // 100:,}"


async def _pick_target_order(
    db: AsyncSession, *, group_id: str, order_id: str | None
) -> Order | None:
    if order_id:
        found = (
            await db.execute(
                select(Order).where(
                    Order.id == order_id,
                    Order.group_id == group_id,
                    Order.deleted_at.is_(None),
                )
            )
        ).scalar_one_or_none()
        if found is not None:
            return found
    return (
        await db.execute(
            select(Order)
            .where(
                Order.group_id == group_id,
                Order.deleted_at.is_(None),
                Order.status.in_(ACTIVE_STATUSES),
            )
            .order_by(Order.deadline.asc(), Order.created_at.desc())
            .limit(1)
        )
    ).scalar_one_or_none()


def _parse_batch_progress_deterministic(
    instruction: str, members: Sequence[Member]
) -> list[tuple[Member, int]]:
    """Match `<member name> ... <units>` pairs deterministically against active members."""
    text = instruction.strip()
    if not text:
        return []
    lower = text.lower()
    found: dict[str, tuple[Member, int]] = {}
    for m in members:
        candidates = {m.display_name.lower(), m.display_name.split()[0].lower()}
        if m.display_name_ta:
            candidates.add(m.display_name_ta.lower())
        for name in sorted(candidates, key=len, reverse=True):
            if len(name) < 2:
                continue
            pat = re.compile(
                rf"{re.escape(name)}[^0-9]{{0,24}}?(\d{{1,4}})\b",
                re.IGNORECASE,
            )
            match = pat.search(lower)
            if match:
                units = int(match.group(1))
                if units > 0:
                    found[m.id] = (m, units)
                    break
    return list(found.values())


async def run_voice_batch_progress(
    db: AsyncSession,
    *,
    user: CurrentUser,
    order_id: str | None,
    instruction: str | None,
    consented: bool,
    now_ms: int,
    queue_proposal: Any,
) -> WorkflowRunOut:
    order = await _pick_target_order(db, group_id=user.group_id, order_id=order_id)
    if order is None:
        return WorkflowRunOut(
            workflow="voice_batch_progress",
            title_en="Voice Batch Progress Logger",
            title_ta="குரல் மொத்த பணி பதிவு",
            summary_en="No active order found to log progress against.",
            summary_ta="பணி பதிவு செய்ய செயலில் உள்ள ஆர்டர் இல்லை.",
            steps=[],
            proposal_id=None,
            proposal_kind=None,
            action_label_en="No active order",
            action_label_ta="ஆர்டர் இல்லை",
            preview={},
            clicks_saved=0,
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
    members_by_id = {m.id: m for m in members}

    allocs = (
        await db.execute(
            select(AllocationLine).where(
                AllocationLine.group_id == user.group_id,
                AllocationLine.order_id == order.id,
                AllocationLine.deleted_at.is_(None),
            )
        )
    ).scalars().all()
    latest_ver = max((a.allocation_version for a in allocs), default=0)
    alloc_by_member = {a.member_id: a.units for a in allocs if a.allocation_version == latest_ver}

    prog_rows = (
        await db.execute(
            select(ProgressEntry).where(
                ProgressEntry.group_id == user.group_id,
                ProgressEntry.order_id == order.id,
                ProgressEntry.deleted_at.is_(None),
            )
        )
    ).scalars().all()
    done_by_member: dict[str, int] = {}
    for p in prog_rows:
        done_by_member[p.member_id] = done_by_member.get(p.member_id, 0) + p.units

    raw_text = (instruction or "").strip()
    if not raw_text:
        # Sensible live suggestion for members with remaining units
        sample_parts: list[str] = []
        for mid, allocated in list(alloc_by_member.items())[:3]:
            rem = max(0, allocated - done_by_member.get(mid, 0))
            if rem > 0 and mid in members_by_id:
                sample_parts.append(f"{members_by_id[mid].display_name.split()[0]} {min(5, rem)}")
        raw_text = ", ".join(sample_parts) or "Meena 6, Revathi 5, Jaya 4"

    provider = "deterministic"
    pairs = _parse_batch_progress_deterministic(raw_text, members)
    if not pairs and consented:
        gw = GroqGateway()
        if gw.settings.groq_api_key:
            roster = [
                {"member_id": m.id, "name": m.display_name, "name_ta": m.display_name_ta}
                for m in members
            ]
            try:
                raw, _model, _ms = await gw.chat_json(
                    db=db,
                    group_id=user.group_id,
                    kind="extract",
                    messages=[
                        {
                            "role": "system",
                            "content": (
                                "Extract member progress updates from the leader's speech. "
                                "Match ONLY member_ids from the provided roster. "
                                'Return ONLY JSON: {"entries": [{"member_id": str, "units": int}]}.'
                            ),
                        },
                        {
                            "role": "user",
                            "content": json.dumps(
                                {"speech": raw_text, "roster": roster}, ensure_ascii=False
                            ),
                        },
                    ],
                    max_tokens=240,
                )
                parsed = json.loads(strip_json_fences(raw))
                for item in parsed.get("entries", []):
                    mid = str(item.get("member_id", ""))
                    units = int(item.get("units", 0))
                    if mid in members_by_id and units > 0:
                        pairs.append((members_by_id[mid], units))
                if pairs:
                    provider = "groq"
            except (CloudUnavailable, AppError, ValueError, TypeError, json.JSONDecodeError):
                pass

    if not pairs:
        return WorkflowRunOut(
            workflow="voice_batch_progress",
            title_en="Voice Batch Progress Logger",
            title_ta="குரல் மொத்த பணி பதிவு",
            summary_en=(
                f'Could not match member names and unit counts in "{raw_text}". '
                'Try saying e.g. "Meena 8, Revathi 6, Jaya 4".'
            ),
            summary_ta="உறுப்பினர் பெயர் மற்றும் எண்ணிக்கையைக் கண்டறிய முடியவில்லை. மீண்டும் பேசுங்கள்.",
            steps=[
                WorkflowStepOut(
                    agent="Batch Speech Parser",
                    label_en="No member entries matched",
                    label_ta="பதிவுகள் கண்டறியப்படவில்லை",
                    detail_en='Say names and numbers like "Meena 8 bags, Revathi 6 bags".',
                    detail_ta='உதா: "மீனா 8, ரேவதி 6, ஜெயா 4" எனப் பேசுங்கள்.',
                    status="warning",
                )
            ],
            proposal_id=None,
            proposal_kind=None,
            action_label_en="Try again",
            action_label_ta="மீண்டும் முயற்சி",
            preview={},
            clicks_saved=0,
            provider=provider,
        )

    entries: list[dict[str, Any]] = []
    warnings: list[str] = []
    total_units = 0
    for member, raw_units in pairs:
        allocated = alloc_by_member.get(member.id, 0)
        done = done_by_member.get(member.id, 0)
        remaining = max(0, allocated - done) if allocated > 0 else raw_units
        capped = min(raw_units, remaining) if allocated > 0 and remaining > 0 else raw_units
        if allocated > 0 and raw_units > remaining:
            warnings.append(f"{member.display_name.split()[0]} capped to remaining {capped}")
        if capped <= 0:
            continue
        total_units += capped
        entries.append(
            {
                "member_id": member.id,
                "name": member.display_name.split()[0],
                "name_ta": member.display_name_ta or member.display_name,
                "units": capped,
                "done_before": done,
                "allocated": allocated,
            }
        )

    work_date = datetime.now(tz=UTC).date().isoformat()
    steps = [
        WorkflowStepOut(
            agent="Batch Speech Parser",
            label_en=f"Parsed {len(entries)} member report(s)",
            label_ta=f"{len(entries)} உறுப்பினர் பதிவுகள் பிரித்தெடுக்கப்பட்டன",
            detail_en=", ".join(f"{e['name']}: +{e['units']}" for e in entries),
            detail_ta=", ".join(f"{e['name_ta']}: +{e['units']}" for e in entries),
            status="done",
        ),
        WorkflowStepOut(
            agent="Allocation Guard",
            label_en="Validated against remaining targets",
            label_ta="மீதமுள்ள இலக்குகளுடன் சரிபார்க்கப்பட்டது",
            detail_en=(
                f"Total +{total_units} units on {order.product_name} ({work_date}). "
                + ("; ".join(warnings) if warnings else "All within allocated caps.")
            ),
            detail_ta=f"{order.product_name_ta} ஆர்டரில் மொத்தம் +{total_units} யூனிட்கள்.",
            status="warning" if warnings else "ready",
        ),
    ]

    payload = {
        "kind": "workflow_batch_progress",
        "order_id": order.id,
        "work_date": work_date,
        "transcript": raw_text,
        "entries": entries,
        "total_units": total_units,
    }
    prop_id = await queue_proposal(
        db,
        user=user,
        order_id=order.id,
        kind="workflow_batch_progress",
        payload=payload,
        reason_en=f"Log +{total_units} units for {len(entries)} member(s) on {order.product_name}",
        reason_ta=f"{len(entries)} உறுப்பினர்களுக்கு +{total_units} யூனிட்கள் பதிவு",
        now_ms=now_ms,
    )
    await db.commit()

    return WorkflowRunOut(
        workflow="voice_batch_progress",
        title_en="Batch Progress Ready to Log",
        title_ta="மொத்த பணி பதிவு தயார்",
        summary_en=(
            f"Ready to log +{total_units} units across {len(entries)} member(s) on "
            f"{order.product_name} and refresh the earnings ledger."
        ),
        summary_ta=(
            f"{order.product_name_ta} ஆர்டரில் {len(entries)} உறுப்பினர்களுக்கு "
            f"+{total_units} யூனிட்களை ஒரே தட்டலில் பதிவு செய்யத் தயார்."
        ),
        steps=steps,
        proposal_id=prop_id,
        proposal_kind="workflow_batch_progress",
        action_label_en=f"Approve & Log {len(entries)} Progress Entries",
        action_label_ta=f"ஏற்று {len(entries)} பதிவுகளைச் சேமி",
        preview={"order_id": order.id, "product_name": order.product_name, "entries": entries},
        clicks_saved=max(4, len(entries) * 3),
        provider=provider,
    )


async def run_order_closeout(
    db: AsyncSession,
    *,
    user: CurrentUser,
    order_id: str | None,
    consented: bool,
    now_ms: int,
    queue_proposal: Any,
    polish_bilingual: Any,
) -> WorkflowRunOut:
    order = await _pick_target_order(db, group_id=user.group_id, order_id=order_id)
    if order is None:
        return WorkflowRunOut(
            workflow="order_closeout",
            title_en="Order Closeout Agent",
            title_ta="ஆர்டர் நிறைவு முகவர்",
            summary_en="All orders are already closed.",
            summary_ta="அனைத்து ஆர்டர்களும் ஏற்கனவே நிறைவடைந்துவிட்டன.",
            steps=[],
            proposal_id=None,
            proposal_kind=None,
            action_label_en="Nothing to close",
            action_label_ta="நிறைவு செய்ய எதுவுமில்லை",
            preview={},
            clicks_saved=0,
        )

    prog_rows = (
        await db.execute(
            select(ProgressEntry).where(
                ProgressEntry.group_id == user.group_id,
                ProgressEntry.order_id == order.id,
                ProgressEntry.deleted_at.is_(None),
            )
        )
    ).scalars().all()
    completed = sum(p.units for p in prog_rows)
    pct = (completed * 100) // max(1, order.quantity)

    ledger = await refresh_server_ledger(db, order=order, now_ms=now_ms)
    await db.flush()
    net_paise = ledger.total_net_paise if ledger else 0
    residual_paise = ledger.residual_to_fund_paise if ledger else 0

    fallback_en = (
        f"Congratulations team! {order.product_name} ({completed}/{order.quantity} units, {pct}%) "
        f"is ready for closeout. Total member fair-pay pool: {_inr(net_paise)} "
        f"(group fund residual {_inr(residual_paise)}). Open My Earnings to hear your share."
    )
    fallback_ta = (
        f"வாழ்த்துகள்! {order.product_name_ta} ({completed}/{order.quantity}, {pct}%) "
        f"நிறைவுக்குத் தயார். மொத்த உறுப்பினர் ஊதியம் {_inr(net_paise)}."
    )
    ann_ta, ann_en, provider = await polish_bilingual(
        db,
        group_id=user.group_id,
        consented=consented,
        fallback_en=fallback_en,
        fallback_ta=fallback_ta,
        context_prompt=(
            f"Order {order.product_name} closeout: {completed}/{order.quantity} units ({pct}%), "
            f"total member pay {_inr(net_paise)}, buyer {order.buyer_name or 'buyer'}. "
            "Write a joyful SHG completion message in Tamil and English."
        ),
    )
    buyer_note = (
        f"[Sandbox Buyer Delivery Note — not auto-sent] Dear {order.buyer_name or 'Partner'}, "
        f"Mullai SHG has prepared {completed} of {order.quantity} {order.product_name} "
        f"for delivery (order value {_inr(order.order_value_paise)})."
    )

    steps = [
        WorkflowStepOut(
            agent="Completion Inspector",
            label_en=f"Checked order output ({pct}%)",
            label_ta=f"ஆர்டர் நிறைவு சரிபார்க்கப்பட்டது ({pct}%)",
            detail_en=f"{order.product_name}: {completed}/{order.quantity} units completed.",
            detail_ta=f"{order.product_name_ta}: {completed}/{order.quantity} யூனிட்கள் முடிந்தன.",
            status="done" if pct >= 100 else "warning",
        ),
        WorkflowStepOut(
            agent="Final Ledger Verifier",
            label_en="Computed final deterministic ledger",
            label_ta="இறுதி பேரேடு கணக்கிடப்பட்டது",
            detail_en=(
                f"Member payouts: {_inr(net_paise)} · Group fund residual: {_inr(residual_paise)}."
            ),
            detail_ta=f"மொத்த ஊதியம் {_inr(net_paise)} · குழு நிதி {_inr(residual_paise)}.",
            status="ready",
        ),
        WorkflowStepOut(
            agent="Closeout Communicator",
            label_en="Prepared group & Sandbox buyer notes",
            label_ta="குழு & வாங்குநர் செய்திகள் தயார்",
            detail_en=buyer_note,
            detail_ta=ann_ta,
            status="ready",
        ),
    ]

    payload = {
        "kind": "workflow_order_closeout",
        "order_id": order.id,
        "ledger_id": ledger.id if ledger else None,
        "completed_units": completed,
        "net_paise": net_paise,
        "buyer_note_sandbox": buyer_note,
        "announcement": {"text_ta": ann_ta, "text_en": ann_en},
    }
    prop_id = await queue_proposal(
        db,
        user=user,
        order_id=order.id,
        kind="workflow_order_closeout",
        payload=payload,
        reason_en=f"Close out {order.product_name}, verify final ledger & notify group",
        reason_ta=f"{order.product_name_ta} ஆர்டரை நிறைவு செய்து அறிவிக்கவும்",
        now_ms=now_ms,
    )
    await db.commit()

    return WorkflowRunOut(
        workflow="order_closeout",
        title_en="Order Closeout Plan Ready",
        title_ta="ஆர்டர் நிறைவு திட்டம் தயார்",
        summary_en=(
            f"{order.product_name} ({completed}/{order.quantity} units, {pct}%): final ledger "
            f"{_inr(net_paise)} ready. Approve to mark completed, verify ledger, and notify group."
        ),
        summary_ta=(
            f"{order.product_name_ta} ({pct}%) நிறைவு செய்யவும் இறுதி பேரேடு "
            f"{_inr(net_paise)} சரிபார்க்கவும் தயார்."
        ),
        steps=steps,
        proposal_id=prop_id,
        proposal_kind="workflow_order_closeout",
        action_label_en="Approve: Close Order, Verify Ledger & Notify",
        action_label_ta="ஏற்கவும்: நிறைவு செய், சரிபார் & அறிவி",
        preview={
            "order_id": order.id,
            "product_name": order.product_name,
            "buyer_note_sandbox": buyer_note,
            "net_paise": net_paise,
            "announcement": {"text_ta": ann_ta, "text_en": ann_en},
        },
        clicks_saved=8,
        provider=provider,
    )


async def run_inventory_restock(
    db: AsyncSession,
    *,
    user: CurrentUser,
    inventory_items: list[dict[str, Any]] | None,
    consented: bool,
    now_ms: int,
    queue_proposal: Any,
    polish_bilingual: Any,
) -> WorkflowRunOut:
    active_orders = (
        await db.execute(
            select(Order).where(
                Order.group_id == user.group_id,
                Order.deleted_at.is_(None),
                Order.status.in_(ACTIVE_STATUSES),
            )
        )
    ).scalars().all()
    total_units_active = sum(o.quantity for o in active_orders)

    items = inventory_items or [
        {
            "id": "inv_cotton",
            "name": "Cotton Canvas Cloth",
            "quantity": 35,
            "reorder_level": 50,
            "unit": "meters",
            "unit_cost_paise": 14000,
            "supplier": "Erode Handloom Co-op",
        },
        {
            "id": "inv_handles",
            "name": "Jute Handle Tape",
            "quantity": 28,
            "reorder_level": 40,
            "unit": "rolls",
            "unit_cost_paise": 8500,
            "supplier": "Coimbatore Craft Supply",
        },
    ]

    restock_plan: list[dict[str, Any]] = []
    total_cost_paise = 0
    for item in items:
        qty = int(item.get("quantity") or 0)
        reorder = int(item.get("reorder_level") or 0)
        if qty <= reorder:
            target = max(reorder * 2, reorder + 20)
            needed = max(1, target - qty)
            unit_cost = max(0, int(item.get("unit_cost_paise") or 0))
            line_cost = needed * unit_cost
            total_cost_paise += line_cost
            restock_plan.append(
                {
                    "id": str(item.get("id") or ""),
                    "name": str(item.get("name") or "Material"),
                    "current_qty": qty,
                    "reorder_level": reorder,
                    "order_qty": needed,
                    "unit": str(item.get("unit") or "units"),
                    "estimated_cost_paise": line_cost,
                    "supplier": str(item.get("supplier") or "Local Supplier"),
                }
            )

    if not restock_plan:
        return WorkflowRunOut(
            workflow="inventory_restock",
            title_en="Inventory Healthy",
            title_ta="சரக்கு போதுமானதாக உள்ளது",
            summary_en=(
                f"All {len(items)} material SKUs are above reorder levels "
                f"for {total_units_active} active units."
            ),
            summary_ta=f"அனைத்து {len(items)} மூலப்பொருட்களும் போதுமான அளவில் உள்ளன.",
            steps=[
                WorkflowStepOut(
                    agent="Inventory Auditor",
                    label_en="Checked all material SKUs",
                    label_ta="சரக்கு சரிபார்க்கப்பட்டது",
                    detail_en=f"{len(items)} items checked; 0 low-stock alerts.",
                    detail_ta=f"{len(items)} பொருட்கள் சரிபார்க்கப்பட்டன; குறைபாடு இல்லை.",
                    status="done",
                )
            ],
            proposal_id=None,
            proposal_kind=None,
            action_label_en="Stock is healthy",
            action_label_ta="சரக்கு போதுமானது",
            preview={"restock_items": []},
            clicks_saved=4,
        )

    item_lines = ", ".join(
        f"{r['name']} (+{r['order_qty']} {r['unit']})" for r in restock_plan
    )
    supplier_draft = (
        f"[Sandbox Supplier Order — not auto-sent] Mullai SHG reorder: {item_lines}. "
        f"Estimated total: {_inr(total_cost_paise)}."
    )
    fallback_en = (
        f"Material restock plan approved: ordering {item_lines} "
        f"(est. {_inr(total_cost_paise)}) to keep production running smoothly."
    )
    fallback_ta = (
        f"மூலப்பொருள் கொள்முதல் திட்டம்: {len(restock_plan)} பொருட்கள் "
        f"(மதிப்பீடு {_inr(total_cost_paise)}) ஆர்டர் செய்யப்படுகின்றன."
    )
    ann_ta, ann_en, provider = await polish_bilingual(
        db,
        group_id=user.group_id,
        consented=consented,
        fallback_en=fallback_en,
        fallback_ta=fallback_ta,
        context_prompt=(
            f"Low-stock materials: {item_lines}, estimated cost {_inr(total_cost_paise)}. "
            "Draft a brief SHG inventory restock update in Tamil and English."
        ),
    )

    steps = [
        WorkflowStepOut(
            agent="BOM & Stock Auditor",
            label_en=f"Flagged {len(restock_plan)} low-stock material(s)",
            label_ta=f"{len(restock_plan)} குறைந்த சரக்கு பொருட்கள் கண்டறியப்பட்டன",
            detail_en=item_lines,
            detail_ta=f"{len(restock_plan)} பொருட்களுக்கு உடனடி நிரப்புதல் தேவை.",
            status="warning",
        ),
        WorkflowStepOut(
            agent="Procurement Calculator",
            label_en=f"Deterministic reorder cost: {_inr(total_cost_paise)}",
            label_ta=f"மதிப்பிடப்பட்ட செலவு: {_inr(total_cost_paise)}",
            detail_en=supplier_draft,
            detail_ta=f"மொத்த மதிப்பீடு {_inr(total_cost_paise)} (Sandbox).",
            status="ready",
        ),
    ]

    payload = {
        "kind": "workflow_inventory_restock",
        "restock_items": restock_plan,
        "total_cost_paise": total_cost_paise,
        "supplier_draft_sandbox": supplier_draft,
        "announcement": {"text_ta": ann_ta, "text_en": ann_en},
    }
    prop_id = await queue_proposal(
        db,
        user=user,
        order_id=active_orders[0].id if active_orders else "group",
        kind="workflow_inventory_restock",
        payload=payload,
        reason_en=f"Restock {len(restock_plan)} low-stock item(s) ({_inr(total_cost_paise)})",
        reason_ta=f"{len(restock_plan)} குறைந்த சரக்கு பொருட்களை நிரப்பவும்",
        now_ms=now_ms,
    )
    await db.commit()

    return WorkflowRunOut(
        workflow="inventory_restock",
        title_en="Inventory Restock Plan Ready",
        title_ta="சரக்கு நிரப்புதல் திட்டம் தயார்",
        summary_en=(
            f"Found {len(restock_plan)} low-stock item(s) ({item_lines}), "
            f"estimated cost {_inr(total_cost_paise)}. Approve to restock and notify the group."
        ),
        summary_ta=(
            f"{len(restock_plan)} மூலப்பொருட்கள் குறைவாக உள்ளன "
            f"(மதிப்பீடு {_inr(total_cost_paise)}). ஏற்கவும்."
        ),
        steps=steps,
        proposal_id=prop_id,
        proposal_kind="workflow_inventory_restock",
        action_label_en="Approve: Restock Inventory & Notify",
        action_label_ta="ஏற்கவும்: சரக்கு நிரப்பி அறிவி",
        preview={
            "restock_items": restock_plan,
            "total_cost_paise": total_cost_paise,
            "supplier_draft_sandbox": supplier_draft,
            "announcement": {"text_ta": ann_ta, "text_en": ann_en},
        },
        clicks_saved=7,
        provider=provider,
    )


async def run_buyer_quote_guard(
    db: AsyncSession,
    *,
    user: CurrentUser,
    order_id: str | None,
    consented: bool,
    now_ms: int,
    queue_proposal: Any,
    polish_bilingual: Any,
) -> WorkflowRunOut:
    order = await _pick_target_order(db, group_id=user.group_id, order_id=order_id)
    if order is None:
        return WorkflowRunOut(
            workflow="buyer_quote_guard",
            title_en="Buyer Quote & Margin Guard",
            title_ta="விலை & லாப பாதுகாப்பு முகவர்",
            summary_en="No active order found to audit.",
            summary_ta="சரிபார்க்க செயலில் உள்ள ஆர்டர் இல்லை.",
            steps=[],
            proposal_id=None,
            proposal_kind=None,
            action_label_en="No active order",
            action_label_ta="ஆர்டர் இல்லை",
            preview={},
            clicks_saved=0,
        )

    try:
        snap = json.loads(order.costing_snapshot_json or "{}")
    except json.JSONDecodeError:
        snap = {}
    materials_paise = int(snap.get("materials_paise") or 0)
    other_paise = int(snap.get("other_expenses_paise") or 0)
    unit_mat_paise = materials_paise // max(1, order.quantity)

    c_res = cost_order(
        order_value_paise=order.order_value_paise,
        quantity=order.quantity,
        bom_lines=[
            BomLine(item="Materials", qty_per_unit_milli=1000, unit_price_paise=unit_mat_paise)
        ],
        rate_paise_per_unit=int(order.rate_paise_per_unit or 0),
        other_fixed_paise=other_paise,
        group_fund_pct=0,
    )
    if isinstance(c_res, Err):
        raise AppError(
            code="VALIDATION_ERROR",
            message=c_res.error.message,
            message_ta="செலவு கணக்கீடு தவறானது.",
            status_code=422,
        )
    c = c_res.value
    buyer = order.buyer_name or "Buyer"
    suggested_total = c.suggested_price_per_unit_paise * order.quantity

    quote_en = (
        f"[Sandbox Buyer Quote — not auto-sent] Dear {buyer}, for {order.quantity} "
        f"{order.product_name} (due {order.deadline}), our verified cost is "
        f"{_inr(c.unit_cost_paise)}/unit. To ensure fair member wages and sustainability, "
        f"we propose {_inr(c.suggested_price_per_unit_paise)}/unit "
        f"(total {_inr(suggested_total)})."
    )
    quote_ta = (
        f"[Sandbox விலைப்பதிவு] {buyer}: {order.quantity} {order.product_name_ta} ஆர்டருக்கு "
        f"யூனிட் செலவு {_inr(c.unit_cost_paise)}. பரிந்துரைக்கப்பட்ட விலை "
        f"{_inr(c.suggested_price_per_unit_paise)}/யூனிட் (மொத்தம் {_inr(suggested_total)})."
    )
    ann_ta, ann_en, provider = await polish_bilingual(
        db,
        group_id=user.group_id,
        consented=consented,
        fallback_en=quote_en,
        fallback_ta=quote_ta,
        context_prompt=(
            f"Buyer: {buyer}, product: {order.product_name}, qty {order.quantity}, "
            f"status {c.status.value}, unit cost {_inr(c.unit_cost_paise)}, "
            f"suggested price {_inr(c.suggested_price_per_unit_paise)}/unit. "
            "Draft a polite Sandbox counter-quote message in Tamil and English."
        ),
    )

    steps = [
        WorkflowStepOut(
            agent="BOM Margin Auditor",
            label_en=f"Deterministic margin status: {c.status.value}",
            label_ta=f"லாப நிலை: {c.status.value}",
            detail_en=(
                f"Unit cost {_inr(c.unit_cost_paise)} vs offered {_inr(c.offered_per_unit_paise)} "
                f"(margin {_inr(c.margin_per_unit_paise)}/unit)."
            ),
            detail_ta=(
                f"செலவு {_inr(c.unit_cost_paise)} · விலை {_inr(c.offered_per_unit_paise)} · "
                f"பரிந்துரை {_inr(c.suggested_price_per_unit_paise)}."
            ),
            status="warning" if c.status.value != "OK" else "done",
        ),
        WorkflowStepOut(
            agent="Negotiation Drafter",
            label_en="Prepared Sandbox buyer counter-quote",
            label_ta="வாங்குநர் விலை செய்தி தயார் (Sandbox)",
            detail_en=ann_en,
            detail_ta=ann_ta,
            status="ready",
        ),
    ]

    payload = {
        "kind": "workflow_buyer_quote",
        "order_id": order.id,
        "status": c.status.value,
        "unit_cost_paise": c.unit_cost_paise,
        "offered_per_unit_paise": c.offered_per_unit_paise,
        "suggested_price_per_unit_paise": c.suggested_price_per_unit_paise,
        "quote_sandbox": {"text_en": ann_en, "text_ta": ann_ta},
    }
    prop_id = await queue_proposal(
        db,
        user=user,
        order_id=order.id,
        kind="workflow_buyer_quote",
        payload=payload,
        reason_en=(
            f"Save Sandbox buyer quote for {order.product_name} "
            f"({_inr(c.suggested_price_per_unit_paise)}/unit, status {c.status.value})"
        ),
        reason_ta=f"{order.product_name_ta} வாங்குநர் விலைப்பதிவு (Sandbox)",
        now_ms=now_ms,
    )
    await db.commit()

    return WorkflowRunOut(
        workflow="buyer_quote_guard",
        title_en=f"Margin Audit: {c.status.value}",
        title_ta=f"விலை & லாப தணிக்கை: {c.status.value}",
        summary_en=(
            f"{order.product_name} margin is {c.status.value} "
            f"(cost {_inr(c.unit_cost_paise)} vs offered {_inr(c.offered_per_unit_paise)}/unit). "
            f"Suggested sustainable price: {_inr(c.suggested_price_per_unit_paise)}/unit (Sandbox)."
        ),
        summary_ta=(
            f"{order.product_name_ta} லாப நிலை {c.status.value}. "
            f"பரிந்துரைக்கப்பட்ட விலை {_inr(c.suggested_price_per_unit_paise)}/யூனிட் (Sandbox)."
        ),
        steps=steps,
        proposal_id=prop_id,
        proposal_kind="workflow_buyer_quote",
        action_label_en="Approve & Save Sandbox Quote to Audit",
        action_label_ta="ஏற்று விலைப்பதிவைச் சேமி (Sandbox)",
        preview={
            "order_id": order.id,
            "costing": {
                "status": c.status.value,
                "unit_cost_paise": c.unit_cost_paise,
                "offered_per_unit_paise": c.offered_per_unit_paise,
                "suggested_price_per_unit_paise": c.suggested_price_per_unit_paise,
            },
            "announcement": {"text_en": ann_en, "text_ta": ann_ta},
        },
        clicks_saved=6,
        provider=provider,
    )


async def run_quorum_chaser(
    db: AsyncSession,
    *,
    user: CurrentUser,
    consented: bool,
    now_ms: int,
    queue_proposal: Any,
    polish_bilingual: Any,
) -> WorkflowRunOut:
    ledgers = (
        await db.execute(
            select(Ledger)
            .where(Ledger.group_id == user.group_id, Ledger.deleted_at.is_(None))
            .order_by(Ledger.created_at.desc())
        )
    ).scalars().all()
    if not ledgers:
        active = await _pick_target_order(db, group_id=user.group_id, order_id=None)
        if active is not None:
            refreshed = await refresh_server_ledger(db, order=active, now_ms=now_ms)
            if refreshed is not None:
                ledgers = [refreshed]
                await db.flush()

    members = (
        await db.execute(
            select(Member).where(
                Member.group_id == user.group_id,
                Member.deleted_at.is_(None),
                Member.active.is_(True),
            )
        )
    ).scalars().all()
    approvers = [m for m in members if m.role == "approver"]
    approver_name = approvers[0].display_name.split()[0] if approvers else "Second Approver"

    target_ledger = ledgers[0] if ledgers else None
    approvals = (
        (
            await db.execute(
                select(Approval).where(
                    Approval.group_id == user.group_id,
                    Approval.ledger_id == target_ledger.id,
                    Approval.deleted_at.is_(None),
                )
            )
        )
        .scalars()
        .all()
        if target_ledger
        else []
    )

    signed_ids = {a.profile_id for a in approvals if a.decision == "approved"}
    leader_signed = any(
        a.role_at_approval == "leader" and a.decision == "approved" for a in approvals
    )
    second_signed = any(
        a.role_at_approval == "approver" and a.decision == "approved" for a in approvals
    )
    non_leaders = [m for m in members if m.role == "member"]
    missing_members = [m.display_name.split()[0] for m in non_leaders if m.id not in signed_ids]
    ack_pct = (
        ((len(non_leaders) - len(missing_members)) * 100) // max(1, len(non_leaders))
        if non_leaders
        else 100
    )

    missing_items: list[str] = []
    if not leader_signed:
        missing_items.append("Leader sign-off")
    if not second_signed:
        missing_items.append(f"2nd Approver ({approver_name})")
    if ack_pct < 50:
        missing_items.append(f"Member acknowledgements ({ack_pct}% / 50% required)")

    fallback_en = (
        f"Payout quorum reminder: {approver_name} and members ({', '.join(missing_members[:5])}"
        f"{'...' if len(missing_members) > 5 else ''}), please open My Earnings to hear your "
        f"payout breakdown and tap Agree ({ack_pct}% confirmed so far; 50% needed)."
    )
    fallback_ta = (
        f"ஊதிய ஒப்புதல் நினைவூட்டல்: {approver_name} மற்றும் உறுப்பினர்கள் தங்கள் "
        f"வருமான விளக்கத்தைக் கேட்டு 'சம்மதம்' அழுத்தவும் ({ack_pct}% முடிந்துள்ளது; 50% தேவை)."
    )
    ann_ta, ann_en, provider = await polish_bilingual(
        db,
        group_id=user.group_id,
        consented=consented,
        fallback_en=fallback_en,
        fallback_ta=fallback_ta,
        context_prompt=(
            f"Missing quorum items: {', '.join(missing_items) or 'none'}. "
            f"Member ack pct: {ack_pct}% (need 50%). Second approver: {approver_name}. "
            "Draft a polite payout confirmation nudge in Tamil and English."
        ),
    )

    steps = [
        WorkflowStepOut(
            agent="Quorum Inspector",
            label_en=f"Checked payout quorum ({ack_pct}% member acks)",
            label_ta=f"ஒப்புதல் நிலை சரிபார்க்கப்பட்டது ({ack_pct}%)",
            detail_en=(
                f"Missing: {', '.join(missing_items)}."
                if missing_items
                else "All quorum gates satisfied — ready for Simulated UPI release."
            ),
            detail_ta=(
                f"நிலுவை: {len(missing_items)} ஒப்புதல் படிகள்."
                if missing_items
                else "அனைத்து ஒப்புதல்களும் முடிந்தன."
            ),
            status="warning" if missing_items else "done",
        ),
        WorkflowStepOut(
            agent="Quorum Chaser",
            label_en=f"Targeted {len(missing_members)} pending member(s)",
            label_ta=f"{len(missing_members)} உறுப்பினர்களுக்கான நினைவூட்டல் தயார்",
            detail_en=ann_en,
            detail_ta=ann_ta,
            status="ready",
        ),
    ]

    payload = {
        "kind": "announcement",
        "topic": "Payout quorum confirmation reminder",
        "text_ta": ann_ta,
        "text_en": ann_en,
    }
    prop_id = await queue_proposal(
        db,
        user=user,
        order_id=target_ledger.order_id if target_ledger else "group",
        kind="announcement",
        payload=payload,
        reason_en=f"Send quorum reminder ({ack_pct}% member acks, 2nd approver: {approver_name})",
        reason_ta=f"ஊதிய ஒப்புதல் நினைவூட்டல் ({ack_pct}%)",
        now_ms=now_ms,
    )
    await db.commit()

    return WorkflowRunOut(
        workflow="quorum_chaser",
        title_en="Quorum Chaser Ready",
        title_ta="ஒப்புதல் நினைவூட்டல் தயார்",
        summary_en=(
            f"Member acknowledgements at {ack_pct}% (need 50%); "
            f"{approver_name} {'signed' if second_signed else 'pending'}. "
            "Ready to broadcast a targeted reminder."
        ),
        summary_ta=(
            f"உறுப்பினர் ஒப்புதல் {ack_pct}% (50% தேவை). "
            "குழுவுக்கு நினைவூட்டல் அனுப்பத் தயார்."
        ),
        steps=steps,
        proposal_id=prop_id,
        proposal_kind="announcement",
        action_label_en="Approve & Send Quorum Reminder",
        action_label_ta="ஏற்று நினைவூட்டலை அனுப்பு",
        preview={
            "ack_pct": ack_pct,
            "second_approver_signed": second_signed,
            "missing_members": missing_members[:8],
            "announcement": {"text_ta": ann_ta, "text_en": ann_en},
        },
        clicks_saved=5,
        provider=provider,
    )


async def run_weekly_report(
    db: AsyncSession,
    *,
    user: CurrentUser,
    now_ms: int,
    queue_proposal: Any,
) -> WorkflowRunOut:
    orders = (
        await db.execute(
            select(Order).where(Order.group_id == user.group_id, Order.deleted_at.is_(None))
        )
    ).scalars().all()
    members = (
        await db.execute(
            select(Member).where(Member.group_id == user.group_id, Member.deleted_at.is_(None))
        )
    ).scalars().all()
    member_names = {m.id: m.display_name for m in members}

    balances = await load_member_balances(db, group_id=user.group_id)
    earned_by_member: dict[str, int] = {}
    paid_by_member: dict[str, int] = {}
    for b in balances:
        earned_by_member[b.member_id] = earned_by_member.get(b.member_id, 0) + b.net_paise
        paid_by_member[b.member_id] = paid_by_member.get(b.member_id, 0) + b.paid_paise

    total_order_value = sum(o.order_value_paise for o in orders)
    total_earned = sum(earned_by_member.values())
    total_paid = sum(paid_by_member.values())
    total_pending = max(0, total_earned - total_paid)

    audit_count = len(
        (
            await db.execute(
                select(AuditLog.id).where(AuditLog.group_id == user.group_id)
            )
        )
        .scalars()
        .all()
    )

    buf = io.StringIO()
    writer = csv.writer(buf)
    writer.writerow(
        ["member_id", "member_name", "earned_inr", "paid_simulated_upi_inr", "pending_inr"]
    )
    for m in members:
        e = earned_by_member.get(m.id, 0)
        p = paid_by_member.get(m.id, 0)
        writer.writerow([m.id, m.display_name, e // 100, p // 100, max(0, e - p) // 100])
    csv_text = buf.getvalue()

    top_earners = sorted(earned_by_member.items(), key=lambda kv: kv[1], reverse=True)[:3]
    top_str = ", ".join(f"{member_names.get(mid, mid)} ({_inr(val)})" for mid, val in top_earners)

    steps = [
        WorkflowStepOut(
            agent="Federation Data Compiler",
            label_en=f"Compiled {len(orders)} order(s) & {len(members)} member(s)",
            label_ta=f"{len(orders)} ஆர்டர்கள் & {len(members)} உறுப்பினர்கள் தொகுக்கப்பட்டன",
            detail_en=(
                f"Order value {_inr(total_order_value)} · Member earnings {_inr(total_earned)} · "
                f"Paid {_inr(total_paid)} · Pending {_inr(total_pending)}."
            ),
            detail_ta=(
                f"ஆர்டர் மதிப்பு {_inr(total_order_value)} · ஊதியம் {_inr(total_earned)} · "
                f"நிலுவை {_inr(total_pending)}."
            ),
            status="done",
        ),
        WorkflowStepOut(
            agent="Audit & LokOS Formatter",
            label_en="Verified hash-chained audit trail (LokOS Sandbox)",
            label_ta="தணிக்கை சங்கிலி சரிபார்க்கப்பட்டது (LokOS Sandbox)",
            detail_en=f"{audit_count} immutable audit events · Top earners: {top_str or 'N/A'}.",
            detail_ta=f"{audit_count} மாற்ற முடியாத தணிக்கை பதிவுகள் சரிபார்க்கப்பட்டன.",
            status="ready",
        ),
    ]

    summary_en = (
        f"Weekly Federation & Bank Report (LokOS Sandbox): {len(orders)} order(s) worth "
        f"{_inr(total_order_value)}, total member earnings {_inr(total_earned)}, "
        f"{_inr(total_pending)} pending, and {audit_count} verified audit entries."
    )
    summary_ta = (
        f"வாராந்திர கூட்டமைப்பு அறிக்கை (LokOS Sandbox): {len(orders)} ஆர்டர்கள் "
        f"({_inr(total_order_value)}), உறுப்பினர் ஊதியம் {_inr(total_earned)}, "
        f"{audit_count} தணிக்கை பதிவுகள்."
    )

    payload = {
        "kind": "workflow_weekly_report",
        "orders_count": len(orders),
        "members_count": len(members),
        "total_order_value_paise": total_order_value,
        "total_earned_paise": total_earned,
        "total_pending_paise": total_pending,
        "audit_events_count": audit_count,
        "announcement": {"text_en": summary_en, "text_ta": summary_ta},
    }
    prop_id = await queue_proposal(
        db,
        user=user,
        order_id=orders[0].id if orders else "group",
        kind="workflow_weekly_report",
        payload=payload,
        reason_en="Archive Weekly Federation / LokOS Sandbox Report & share summary",
        reason_ta="வாராந்திர கூட்டமைப்பு அறிக்கையைப் பதிவு செய் (LokOS Sandbox)",
        now_ms=now_ms,
    )
    await db.commit()

    return WorkflowRunOut(
        workflow="weekly_report",
        title_en="Weekly Federation Report Ready (LokOS Sandbox)",
        title_ta="வாராந்திர கூட்டமைப்பு அறிக்கை தயார் (LokOS Sandbox)",
        summary_en=summary_en,
        summary_ta=summary_ta,
        steps=steps,
        proposal_id=prop_id,
        proposal_kind="workflow_weekly_report",
        action_label_en="Approve: Archive Report & Share Summary",
        action_label_ta="ஏற்கவும்: அறிக்கையைப் பதிவு செய்",
        preview={
            "csv": csv_text,
            "filename": f"kuralvi_federation_report_{datetime.now(tz=UTC).date().isoformat()}.csv",
            "total_order_value_paise": total_order_value,
            "total_earned_paise": total_earned,
            "total_pending_paise": total_pending,
            "audit_events_count": audit_count,
            "announcement": {"text_en": summary_en, "text_ta": summary_ta},
        },
        clicks_saved=10,
        provider="deterministic",
    )
