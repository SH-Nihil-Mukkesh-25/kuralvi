from __future__ import annotations

import asyncio
import json
import operator
import time
import uuid
from datetime import UTC, date, datetime
from typing import Annotated, Any, TypedDict

import httpx
from langchain_core.messages import AIMessage, BaseMessage, HumanMessage, SystemMessage, ToolMessage
from langchain_core.tools import tool
from langchain_groq import ChatGroq
from langgraph.graph import END, START, StateGraph
from pydantic import SecretStr
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.ai.groq_client import GroqGateway, load_prompt
from app.ai.guards import (
    CloudUnavailable,
    collect_snapshot_numbers,
    strip_json_fences,
    validate_and_sanitize_coordinator_payload,
)
from app.ai.lyzr_client import LyzrClient
from app.ai.workflows import run_agentic_workflow
from app.auth.deps import CurrentUser
from app.config import Settings, get_settings
from app.domain.forecast import MemberProgress, forecast_order
from app.domain.money import Err
from app.domain.reassignment import (
    ReassignBehindMember,
    ReassignDonor,
    propose_reassignment,
)
from app.errors import AppError
from app.ledger.service import append_server_audit_log
from app.models import (
    AiCall,
    AllocationLine,
    Ledger,
    LedgerLine,
    Member,
    Order,
    ProgressEntry,
    Proposal,
    SyncChange,
)
from app.observability import (
    AI_CALLS_TOTAL,
    AI_COST_PAISE_TOTAL,
    AI_FALLBACK_TOTAL,
    AI_LATENCY_MS,
    get_logger,
)
from app.sync.service import GROUP_LEADER_ONLY_OWNER, serialize_row

logger = get_logger(__name__)

STATIC_COORDINATOR_MESSAGE_EN = (
    "I can't reach the AI right now - the dashboard data above is current."
)
STATIC_COORDINATOR_MESSAGE_TA = (
    "தற்போது AI சேவையை அணுக முடியவில்லை - மேலே உள்ள டாஷ்போர்டு தகவல்கள் தற்போதையவை."
)


VALID_WORKFLOW_NAMES = frozenset(
    {
        "deadline_rescue",
        "daily_checkin",
        "smart_order",
        "payout_prep",
        "voice_batch_progress",
        "order_closeout",
        "inventory_restock",
        "buyer_quote_guard",
        "quorum_chaser",
        "weekly_report",
    }
)


class _GraphState(TypedDict):
    messages: Annotated[list[BaseMessage], operator.add]
    hops: int
    suggested_plan_order_id: str | None
    announcement_topic: str | None
    workflow_request: dict[str, Any] | None
    tools_used: list[str]


class CoordinatorService:
    """Web Coordinator (W09) & announcement drafting over Lyzr -> Groq LangGraph -> Static."""

    def __init__(
        self,
        *,
        settings: Settings | None = None,
        groq_gateway: GroqGateway | None = None,
        lyzr_client: LyzrClient | None = None,
    ) -> None:
        self.settings = settings or get_settings()
        self.groq = groq_gateway or GroqGateway(settings=self.settings)
        self.lyzr = lyzr_client or LyzrClient(settings=self.settings)

    async def build_snapshot(
        self,
        db: AsyncSession,
        *,
        user: CurrentUser,
    ) -> dict[str, Any]:
        """Build a role-scoped, PII-minimized read-only snapshot (IDs + first names only)."""
        today = datetime.now(tz=UTC).date()
        members = (
            await db.execute(
                select(Member).where(
                    Member.group_id == user.group_id,
                    Member.deleted_at.is_(None),
                )
            )
        ).scalars().all()
        member_first_names = {
            m.id: m.display_name.split()[0] if m.display_name.strip() else m.id
            for m in members
        }
        member_rates = {m.id: m.daily_rate_units for m in members}

        orders = (
            await db.execute(
                select(Order).where(
                    Order.group_id == user.group_id,
                    Order.deleted_at.is_(None),
                )
            )
        ).scalars().all()

        order_summaries: list[dict[str, Any]] = []
        for order in orders:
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
            active_allocs = [a for a in allocs if a.allocation_version == latest_ver]

            progress_rows = (
                await db.execute(
                    select(ProgressEntry).where(
                        ProgressEntry.group_id == user.group_id,
                        ProgressEntry.order_id == order.id,
                        ProgressEntry.deleted_at.is_(None),
                    )
                )
            ).scalars().all()

            completed_by_member: dict[str, int] = {}
            last_report_by_member: dict[str, date] = {}
            for p in progress_rows:
                completed_by_member[p.member_id] = (
                    completed_by_member.get(p.member_id, 0) + p.units
                )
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

            forecast_by_member: dict[str, dict[str, Any]] = {}
            if forecast_inputs:
                f_res = forecast_order(
                    members=forecast_inputs,
                    days_elapsed=days_elapsed,
                    days_remaining=days_remaining,
                )
                if not isinstance(f_res, Err):
                    for mf in f_res.value.members:
                        forecast_by_member[mf.member_id] = {
                            "at_risk": mf.at_risk,
                            "days_late": mf.days_late,
                            "eta_days": mf.eta_days,
                        }

            member_progress_list = []
            for alloc in active_allocs:
                if user.role == "member" and alloc.member_id != user.profile_id:
                    continue
                done = completed_by_member.get(alloc.member_id, 0)
                fc = forecast_by_member.get(
                    alloc.member_id, {"at_risk": False, "days_late": 0, "eta_days": 0}
                )
                member_progress_list.append(
                    {
                        "member_id": alloc.member_id,
                        "first_name": member_first_names.get(alloc.member_id, alloc.member_id),
                        "allocated_units": alloc.units,
                        "completed_units": done,
                        "daily_rate_units": member_rates.get(alloc.member_id, 2),
                        "at_risk": fc["at_risk"],
                        "days_late": fc["days_late"],
                    }
                )

            total_completed = sum(completed_by_member.values())
            remaining_units = max(0, order.quantity - total_completed)
            progress_pct = (total_completed * 100) // max(1, order.quantity)
            order_summaries.append(
                {
                    "order_id": order.id,
                    "product_name": order.product_name,
                    "status": order.status,
                    "quantity": order.quantity,
                    "completed_units": total_completed,
                    "remaining_units": remaining_units,
                    "progress_pct": progress_pct,
                    "deadline": order.deadline,
                    "days_elapsed": days_elapsed,
                    "days_remaining": days_remaining,
                    "members_progress": member_progress_list,
                }
            )

        ledgers = (
            await db.execute(
                select(Ledger).where(
                    Ledger.group_id == user.group_id,
                    Ledger.deleted_at.is_(None),
                )
            )
        ).scalars().all()
        earnings_lines: list[dict[str, Any]] = []
        total_month_net_paise = 0
        for ledger in ledgers:
            lines = (
                await db.execute(
                    select(LedgerLine).where(
                        LedgerLine.ledger_id == ledger.id,
                        LedgerLine.deleted_at.is_(None),
                    )
                )
            ).scalars().all()
            for ln in lines:
                if user.role == "member" and ln.member_id != user.profile_id:
                    continue
                if ln.member_id is None:
                    continue
                total_month_net_paise += ln.amount_paise
                earnings_lines.append(
                    {
                        "member_id": ln.member_id,
                        "first_name": member_first_names.get(ln.member_id, ln.member_id),
                        "kind": ln.kind,
                        "amount_paise": ln.amount_paise,
                    }
                )

        visible_members = [
            {
                "member_id": m.id,
                "first_name": member_first_names[m.id],
                "daily_rate_units": m.daily_rate_units,
            }
            for m in members
            if user.role != "member" or m.id == user.profile_id
        ]

        return {
            "group_id": user.group_id,
            "members": visible_members,
            "orders": order_summaries,
            "month_earnings": {
                "total_net_paise": total_month_net_paise,
                "total_net_rupees": total_month_net_paise // 100,
                "lines": earnings_lines,
            },
        }

    async def _create_deterministic_reassignment_proposal(
        self,
        db: AsyncSession,
        *,
        user: CurrentUser,
        order_id: str | None,
        reason: str,
    ) -> dict[str, Any] | None:
        """Run deterministic propose_reassignment and queue Proposal (T-LYZR-10)."""
        today = datetime.now(tz=UTC).date()
        now_ms = int(time.time() * 1000)

        target_order: Order | None = None
        if order_id:
            row = (
                await db.execute(
                    select(Order).where(
                        Order.id == order_id,
                        Order.group_id == user.group_id,
                        Order.deleted_at.is_(None),
                    )
                )
            ).scalar_one_or_none()
            target_order = row
        if target_order is None:
            target_order = (
                await db.execute(
                    select(Order)
                    .where(
                        Order.group_id == user.group_id,
                        Order.deleted_at.is_(None),
                        Order.status.in_(("confirmed", "allocated", "inProgress")),
                    )
                    .order_by(Order.created_at.desc())
                    .limit(1)
                )
            ).scalar_one_or_none()
        if target_order is None:
            return None

        members = (
            await db.execute(
                select(Member).where(
                    Member.group_id == user.group_id,
                    Member.deleted_at.is_(None),
                    Member.active.is_(True),
                )
            )
        ).scalars().all()
        member_rates = {m.id: m.daily_rate_units for m in members}
        member_names = {
            m.id: m.display_name.split()[0] if m.display_name.strip() else m.id
            for m in members
        }

        allocs = (
            await db.execute(
                select(AllocationLine).where(
                    AllocationLine.group_id == user.group_id,
                    AllocationLine.order_id == target_order.id,
                    AllocationLine.deleted_at.is_(None),
                )
            )
        ).scalars().all()
        if not allocs:
            return None
        latest_ver = max(a.allocation_version for a in allocs)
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
        for p in progress_rows:
            completed_by_member[p.member_id] = (
                completed_by_member.get(p.member_id, 0) + p.units
            )

        created_d = datetime.fromtimestamp(target_order.created_at / 1000, tz=UTC).date()
        days_elapsed = max(1, (today - created_d).days)
        try:
            days_remaining = max(0, (date.fromisoformat(target_order.deadline) - today).days)
        except ValueError:
            days_remaining = 0

        # Pick most-behind allocated member deterministically
        ranked = sorted(
            active_allocs,
            key=lambda a: (
                completed_by_member.get(a.member_id, 0) / max(1, a.units),
                a.member_id,
            ),
        )
        behind_alloc = ranked[0]
        behind_in = ReassignBehindMember(
            member_id=behind_alloc.member_id,
            allocated_units=behind_alloc.units,
            completed_units=completed_by_member.get(behind_alloc.member_id, 0),
        )
        donors_in = [
            ReassignDonor(
                member_id=a.member_id,
                allocated_units=a.units,
                completed_units=completed_by_member.get(a.member_id, 0),
                capacity_left=max(
                    member_rates.get(a.member_id, 2) * 20,
                    a.units + 20,
                ),
            )
            for a in active_allocs
            if a.member_id != behind_alloc.member_id
        ]
        res = propose_reassignment(
            behind=behind_in,
            donors=donors_in,
            days_elapsed=days_elapsed,
            days_remaining=days_remaining,
        )
        if isinstance(res, Err):
            return None

        plan = res.value
        payload = {
            "kind": "reassignment",
            "order_id": target_order.id,
            "product_name": target_order.product_name,
            "from_member_id": behind_in.member_id,
            "from_member_name": member_names.get(behind_in.member_id, behind_in.member_id),
            "deficit": plan.deficit,
            "moved_total": plan.moved_total,
            "unassigned_deficit": plan.unassigned_deficit,
            "partial": plan.partial,
            "suggest_buyer_extension": plan.suggest_buyer_extension,
            "moves": [
                {
                    "from_member_id": m.from_member_id,
                    "from_name": member_names.get(m.from_member_id, m.from_member_id),
                    "to_member_id": m.to_member_id,
                    "to_name": member_names.get(m.to_member_id, m.to_member_id),
                    "units": m.units,
                }
                for m in plan.moves
            ],
            "new_allocations": plan.new_allocations,
            "reason": reason,
        }
        prop_id = f"prp_{uuid.uuid4().hex[:20]}"
        expires_at = now_ms + (12 * 3600 * 1000)
        reasons_obj = {
            "en": reason,
            "ta": f"{target_order.product_name_ta} காலக்கெடு திட்டம்",
            "summary": reason,
        }
        proposal = Proposal(
            id=prop_id,
            group_id=user.group_id,
            order_id=target_order.id,
            kind="reassignment",
            payload_json=json.dumps(payload, separators=(",", ":"), sort_keys=True),
            reasons_json=json.dumps(reasons_obj, separators=(",", ":"), ensure_ascii=False),
            status="pending",
            created_by="agent",
            decided_by_profile_id=None,
            decided_at=None,
            expires_at=expires_at,
            version=1,
            created_at=now_ms,
            updated_at=now_ms,
            deleted_at=None,
            origin_device_id="server-coordinator",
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
                data_json=json.dumps(
                    serialize_row(proposal), separators=(",", ":"), sort_keys=True
                ),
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
            action="propose_reassignment",
            entity="proposal",
            entity_id=proposal.id,
            before_data=None,
            after_data=payload,
            device_id="server-coordinator",
        )
        await db.flush()
        return {"proposal_id": prop_id, **payload}

    async def _create_announcement_proposal(
        self,
        db: AsyncSession,
        *,
        user: CurrentUser,
        topic: str,
    ) -> dict[str, Any]:
        """Draft a bilingual announcement and queue a pending Proposal for leader approval."""
        now_ms = int(time.time() * 1000)
        draft = await self.draft_announcement(db, user=user, topic=topic)
        payload = {
            "kind": "announcement",
            "topic": topic,
            "text_ta": str(draft.get("text_ta") or topic),
            "text_en": str(draft.get("text_en") or topic),
        }
        prop_id = f"prp_{uuid.uuid4().hex[:20]}"
        expires_at = now_ms + (12 * 3600 * 1000)
        reasons_obj = {
            "en": f"Group announcement: {topic}",
            "ta": f"குழு அறிவிப்பு: {topic}",
            "summary": topic,
        }
        proposal = Proposal(
            id=prop_id,
            group_id=user.group_id,
            order_id="group",
            kind="announcement",
            payload_json=json.dumps(payload, separators=(",", ":"), ensure_ascii=False),
            reasons_json=json.dumps(reasons_obj, separators=(",", ":"), ensure_ascii=False),
            status="pending",
            created_by="agent",
            decided_by_profile_id=None,
            decided_at=None,
            expires_at=expires_at,
            version=1,
            created_at=now_ms,
            updated_at=now_ms,
            deleted_at=None,
            origin_device_id="server-coordinator",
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
                data_json=json.dumps(
                    serialize_row(proposal), separators=(",", ":"), sort_keys=True
                ),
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
            action="propose_announcement",
            entity="proposal",
            entity_id=proposal.id,
            before_data=None,
            after_data=payload,
            device_id="server-coordinator",
        )
        await db.flush()
        return {"proposal_id": prop_id, **payload}

    async def _run_groq_langgraph(
        self,
        db: AsyncSession | None,
        *,
        user: CurrentUser,
        message: str,
        snapshot: dict[str, Any],
        history: list[dict[str, str]] | None = None,
    ) -> tuple[dict[str, Any], int, list[str], str | None, dict[str, Any] | None]:
        """Execute bounded LangGraph (route -> call_tools -> answer, max 3 hops, 12s timeout)."""
        if not self.settings.groq_api_key:
            raise CloudUnavailable("GROQ_API_KEY not configured.")
        self.groq.budget.check_and_reserve(user.group_id, estimated_paise=1)

        orders_by_id = {o["order_id"]: o for o in snapshot.get("orders", [])}

        @tool
        def get_order_status(order_id: str | None = None) -> str:
            """Read-only status and progress counts for an active order."""
            if order_id and order_id in orders_by_id:
                return json.dumps(orders_by_id[order_id], ensure_ascii=False)
            return json.dumps(snapshot.get("orders", []), ensure_ascii=False)

        @tool
        def get_member_progress(member_id: str | None = None) -> str:
            """Read-only per-member progress and delay risk for the group."""
            items = []
            for o in snapshot.get("orders", []):
                for mp in o.get("members_progress", []):
                    if member_id is None or mp["member_id"] == member_id:
                        items.append({"order_id": o["order_id"], **mp})
            return json.dumps(items, ensure_ascii=False)

        @tool
        def get_month_earnings() -> str:
            """Read-only summary of deterministically computed earnings in integer paise."""
            return json.dumps(snapshot.get("month_earnings", {}), ensure_ascii=False)

        @tool
        def draft_announcement(topic: str) -> str:
            """Create a non-binding announcement draft suggestion for the leader."""
            return json.dumps({"draft_topic": topic, "requires_leader_edit": True})

        @tool
        def suggest_plan_to_meet_deadline(order_id: str | None = None) -> str:
            """Flag an order so the server creates a deterministic Proposal for the leader."""
            target = order_id or (next(iter(orders_by_id), None))
            return json.dumps({"suggest_plan": {"order_id": target, "reason": "deadline risk"}})

        @tool
        def trigger_leader_workflow(workflow: str, instruction: str = "") -> str:
            """Queue one of the 10 SHG agentic workflows for 1-tap human approval."""
            wf = workflow.strip()
            if wf not in VALID_WORKFLOW_NAMES:
                return json.dumps({"error": f"Unknown workflow {wf}"})
            return json.dumps(
                {
                    "queued_workflow": wf,
                    "instruction": instruction.strip(),
                    "requires_human_tap": True,
                }
            )

        tools = [
            get_order_status,
            get_member_progress,
            get_month_earnings,
            draft_announcement,
            suggest_plan_to_meet_deadline,
            trigger_leader_workflow,
        ]
        tool_map = {t.name: t for t in tools}

        coord_prompt = load_prompt("coordinator")
        started = time.perf_counter()

        for idx, model in enumerate(self.groq.models):
            if self.groq.breaker.is_open(model):
                continue
            fallback_used = idx > 0
            http_async = httpx.AsyncClient(timeout=12.0)
            try:
                llm = ChatGroq(
                    model=model,
                    api_key=SecretStr(self.settings.groq_api_key),
                    temperature=0,
                    max_tokens=900,
                    max_retries=0,
                    http_async_client=http_async,
                ).bind_tools(tools)

                async def _route_node(state: _GraphState, _llm: Any = llm) -> dict[str, Any]:
                    resp = await _llm.ainvoke(state["messages"])
                    return {"messages": [resp]}

                def _tool_node(state: _GraphState) -> dict[str, Any]:
                    last_msg = state["messages"][-1]
                    calls = getattr(last_msg, "tool_calls", []) or []
                    out_msgs: list[BaseMessage] = []
                    plan_order_id = state.get("suggested_plan_order_id")
                    ann_topic = state.get("announcement_topic")
                    wf_req = state.get("workflow_request")
                    used = list(state.get("tools_used", []))
                    for tc in calls:
                        name = str(tc.get("name", ""))
                        args = tc.get("args", {}) or {}
                        fn = tool_map.get(name)
                        result_str = fn.invoke(args) if fn is not None else "{}"
                        if name and name not in used:
                            used.append(name)
                        if name == "suggest_plan_to_meet_deadline":
                            plan_order_id = args.get("order_id") or next(iter(orders_by_id), None)
                        if name == "draft_announcement":
                            raw_topic = str(args.get("topic") or "").strip()
                            if raw_topic:
                                ann_topic = raw_topic
                        if name == "trigger_leader_workflow":
                            wf_name = str(args.get("workflow") or "").strip()
                            if wf_name in VALID_WORKFLOW_NAMES:
                                wf_req = {
                                    "workflow": wf_name,
                                    "instruction": str(args.get("instruction") or "").strip(),
                                }
                        out_msgs.append(
                            ToolMessage(
                                content=str(result_str),
                                tool_call_id=str(tc.get("id", f"tc_{name}")),
                            )
                        )
                    return {
                        "messages": out_msgs,
                        "hops": state.get("hops", 0) + 1,
                        "suggested_plan_order_id": plan_order_id,
                        "announcement_topic": ann_topic,
                        "workflow_request": wf_req,
                        "tools_used": used,
                    }

                def _should_continue(state: _GraphState) -> str:
                    last_msg = state["messages"][-1]
                    calls = getattr(last_msg, "tool_calls", []) or []
                    if calls and state.get("hops", 0) < 3:
                        return "call_tools"
                    return "finish"

                graph = StateGraph(_GraphState)
                graph.add_node("route", _route_node)
                graph.add_node("call_tools", _tool_node)
                graph.add_edge(START, "route")
                graph.add_conditional_edges(
                    "route",
                    _should_continue,
                    {"call_tools": "call_tools", "finish": END},
                )
                graph.add_edge("call_tools", "route")
                compiled = graph.compile()

                convo_messages: list[BaseMessage] = [SystemMessage(content=coord_prompt)]
                for turn in (history or [])[-8:]:
                    content = str(turn.get("content") or "").strip()
                    if not content:
                        continue
                    if turn.get("role") == "assistant":
                        convo_messages.append(AIMessage(content=content))
                    else:
                        convo_messages.append(HumanMessage(content=content))
                convo_messages.append(
                    HumanMessage(
                        content=json.dumps(
                            {"question": message, "snapshot": snapshot},
                            ensure_ascii=False,
                        )
                    )
                )
                init_state: _GraphState = {
                    "messages": convo_messages,
                    "hops": 0,
                    "suggested_plan_order_id": None,
                    "announcement_topic": None,
                    "workflow_request": None,
                    "tools_used": [],
                }
                final_state = await asyncio.wait_for(compiled.ainvoke(init_state), timeout=18.0)
                last = final_state["messages"][-1]
                raw_content = (
                    last.content
                    if isinstance(last, AIMessage)
                    else str(getattr(last, "content", ""))
                )
                raw_text = strip_json_fences(
                    raw_content if isinstance(raw_content, str) else json.dumps(raw_content)
                )
                latency_ms = int((time.perf_counter() - started) * 1000)

                self.groq.breaker.record_success(model)
                AI_CALLS_TOTAL.labels(provider="groq", kind="chat", result="ok").inc()
                AI_LATENCY_MS.observe(latency_ms)
                AI_COST_PAISE_TOTAL.inc(1)
                if fallback_used:
                    AI_FALLBACK_TOTAL.inc()
                if db is not None:
                    db.add(
                        AiCall(
                            id=f"aic_{uuid.uuid4().hex[:20]}",
                            group_id=user.group_id,
                            kind="chat",
                            provider="groq",
                            model=model,
                            latency_ms=latency_ms,
                            tokens_in=0,
                            tokens_out=0,
                            cost_paise=1,
                            fallback=fallback_used,
                            at=int(time.time() * 1000),
                        )
                    )

                allowed_nums = collect_snapshot_numbers(snapshot)
                known_members = {m["member_id"] for m in snapshot.get("members", [])}
                known_orders = {o["order_id"] for o in snapshot.get("orders", [])}
                validated = validate_and_sanitize_coordinator_payload(
                    raw_text,
                    allowed_numbers=allowed_nums,
                    known_member_ids=known_members,
                    known_order_ids=known_orders,
                )
                if (
                    validated["suggest_plan"] is None
                    and final_state.get("suggested_plan_order_id") is not None
                ):
                    validated["suggest_plan"] = {
                        "order_id": final_state["suggested_plan_order_id"],
                        "reason": "deadline risk",
                    }
                return (
                    validated,
                    latency_ms,
                    list(final_state.get("tools_used", [])),
                    final_state.get("announcement_topic"),
                    final_state.get("workflow_request"),
                )
            except (
                TimeoutError,
                httpx.HTTPError,
                ValueError,
                json.JSONDecodeError,
                Exception,
            ) as exc:
                logger.warning(
                    "groq_langgraph_failed",
                    model=model,
                    error_type=type(exc).__name__,
                )
                self.groq.breaker.record_failure(model)
                continue
            finally:
                await http_async.aclose()

        raise CloudUnavailable("Groq LangGraph coordinator failed.")

    async def chat(
        self,
        db: AsyncSession,
        *,
        user: CurrentUser,
        message: str,
        session_id: str | None = None,
        history: list[dict[str, str]] | None = None,
    ) -> dict[str, Any]:
        """Run Coordinator chain: Lyzr -> Groq LangGraph -> Static fallback."""
        snapshot = await self.build_snapshot(db, user=user)
        allowed_nums = collect_snapshot_numbers(snapshot)
        known_members = {m["member_id"] for m in snapshot.get("members", [])}
        known_orders = {o["order_id"] for o in snapshot.get("orders", [])}

        validated: dict[str, Any] | None = None
        provider_used = "static"
        latency_ms = 0
        tools_used: list[str] = []
        announcement_topic: str | None = None
        workflow_request: dict[str, Any] | None = None

        if self.settings.lyzr_enabled and self.settings.lyzr_api_key:
            try:
                context_msg = json.dumps(
                    {"question": message, "snapshot": snapshot},
                    ensure_ascii=False,
                )
                raw_lyzr, latency_ms = await self.lyzr.infer(
                    db=db,
                    group_id=user.group_id,
                    user_id=user.profile_id,
                    session_id=session_id or f"sess_{user.group_id}_{user.profile_id}",
                    message=context_msg,
                    kind="chat",
                    system_prompt_variables={
                        "group_id": user.group_id,
                        "role": user.role,
                    },
                )
                validated = validate_and_sanitize_coordinator_payload(
                    raw_lyzr,
                    allowed_numbers=allowed_nums,
                    known_member_ids=known_members,
                    known_order_ids=known_orders,
                )
                provider_used = "lyzr"
                tools_used = ["lyzr_coordinator"]
            except (CloudUnavailable, AppError, ValueError, json.JSONDecodeError):
                validated = None

        if validated is None:
            try:
                validated, latency_ms, tools_used, announcement_topic, workflow_request = (
                    await self._run_groq_langgraph(
                        db,
                        user=user,
                        message=message,
                        snapshot=snapshot,
                        history=history,
                    )
                )
                provider_used = "groq"
            except (CloudUnavailable, AppError, ValueError, json.JSONDecodeError):
                validated = {
                    "answer_ta": STATIC_COORDINATOR_MESSAGE_TA,
                    "answer_en": STATIC_COORDINATOR_MESSAGE_EN,
                    "citations": [],
                    "suggest_plan": None,
                }
                provider_used = "static"

        proposal_id: str | None = None
        deterministic_plan: dict[str, Any] | None = None
        workflow_result: dict[str, Any] | None = None

        if workflow_request is not None:
            wf_kind = workflow_request["workflow"]
            wf_out = await run_agentic_workflow(
                db,
                user=user,
                workflow=wf_kind,
                instruction=workflow_request.get("instruction") or message,
            )
            workflow_result = wf_out.model_dump()
            proposal_id = wf_out.proposal_id
            if wf_out.proposal_id is not None:
                deterministic_plan = {
                    "proposal_id": wf_out.proposal_id,
                    "kind": wf_out.proposal_kind or wf_kind,
                    **wf_out.preview,
                }
        elif validated.get("suggest_plan") is not None:
            sp = validated["suggest_plan"]
            target_order_id = sp.get("order_id") if isinstance(sp, dict) else None
            reason = (
                str(sp.get("reason", "Meet order deadline"))
                if isinstance(sp, dict)
                else "Meet order deadline"
            )
            deterministic_plan = await self._create_deterministic_reassignment_proposal(
                db,
                user=user,
                order_id=target_order_id,
                reason=reason,
            )
            if deterministic_plan is not None:
                proposal_id = deterministic_plan["proposal_id"]
        elif announcement_topic:
            deterministic_plan = await self._create_announcement_proposal(
                db,
                user=user,
                topic=announcement_topic,
            )
            proposal_id = deterministic_plan["proposal_id"]

        await db.commit()
        return {
            "answer_ta": validated["answer_ta"],
            "answer_en": validated["answer_en"],
            "citations": validated["citations"],
            "suggest_plan": deterministic_plan,
            "proposal_id": proposal_id,
            "tools_used": tools_used,
            "workflow_result": workflow_result,
            "provider": provider_used,
            "latency_ms": latency_ms,
        }

    async def draft_announcement(
        self,
        db: AsyncSession,
        *,
        user: CurrentUser,
        topic: str,
    ) -> dict[str, Any]:
        """Draft an editable bilingual announcement via Lyzr -> Groq -> local template."""
        prompt = (
            "Write a short, polite announcement for a Women's SHG in Tamil and English. "
            "Return ONLY JSON: {\"text_ta\": str, \"text_en\": str}."
        )
        if self.settings.lyzr_enabled and self.settings.lyzr_api_key:
            try:
                raw, latency_ms = await self.lyzr.infer(
                    db=db,
                    group_id=user.group_id,
                    user_id=user.profile_id,
                    session_id=f"ann_{user.group_id}",
                    message=json.dumps({"task": "draft_announcement", "topic": topic}),
                    kind="announcement",
                )
                parsed = json.loads(strip_json_fences(raw))
                if isinstance(parsed.get("text_ta"), str) and isinstance(
                    parsed.get("text_en"), str
                ):
                    await db.commit()
                    return {
                        "text_ta": parsed["text_ta"],
                        "text_en": parsed["text_en"],
                        "provider": "lyzr",
                        "latency_ms": latency_ms,
                    }
            except (CloudUnavailable, AppError, ValueError, json.JSONDecodeError):
                pass

        try:
            raw_groq, _model, latency_ms = await self.groq.chat_json(
                db=db,
                group_id=user.group_id,
                kind="announcement",
                messages=[
                    {"role": "system", "content": prompt},
                    {"role": "user", "content": topic},
                ],
                max_tokens=220,
            )
            parsed = json.loads(raw_groq)
            await db.commit()
            return {
                "text_ta": str(parsed.get("text_ta") or topic),
                "text_en": str(parsed.get("text_en") or topic),
                "provider": "groq",
                "latency_ms": latency_ms,
            }
        except (CloudUnavailable, AppError, ValueError, json.JSONDecodeError):
            return {
                "text_ta": topic,
                "text_en": topic,
                "provider": "static",
                "latency_ms": 0,
            }
