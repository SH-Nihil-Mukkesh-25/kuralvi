"""End-to-end tests for Kuralvi Multi-Agent Autopilot workflows and 1-tap human approval."""

from __future__ import annotations

from collections.abc import AsyncIterator
from pathlib import Path
from typing import Any

import pytest
import pytest_asyncio
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.auth.service import create_access_token
from app.config import get_settings
from app.db import Base, get_db
from app.main import create_app
from app.models import AllocationLine, Announcement, Ledger, Order, ProgressEntry
from scripts.seed_demo import seed_demo_world

Client = tuple[AsyncClient, async_sessionmaker[AsyncSession]]


@pytest_asyncio.fixture
async def workflow_client(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> AsyncIterator[Client]:
    monkeypatch.setenv("GROQ_API_KEY", "")
    monkeypatch.setenv("SARVAM_API_KEY", "")
    monkeypatch.setenv("LYZR_ENABLED", "false")
    get_settings.cache_clear()

    db_path = tmp_path / "workflows.db"
    engine = create_async_engine(f"sqlite+aiosqlite:///{db_path}", future=True)
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    sessions = async_sessionmaker(engine, expire_on_commit=False)

    async with sessions() as db:
        await seed_demo_world(db)

    app = create_app()

    async def _override_db() -> AsyncIterator[AsyncSession]:
        async with sessions() as session:
            yield session

    app.dependency_overrides[get_db] = _override_db
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as http:
        yield http, sessions
    await engine.dispose()
    get_settings.cache_clear()


def _leader_headers(idem: str) -> dict[str, str]:
    token = create_access_token(
        profile_id="mem_kavitha",
        group_id="grp_mullai",
        role="leader",
        device_id="web_test",
    )
    return {
        "Authorization": f"Bearer {token}",
        "X-App-Version": "0.1.0",
        "Idempotency-Key": idem,
    }


@pytest.mark.asyncio
async def test_deadline_rescue_workflow_proposes_and_executes_atomically(
    workflow_client: Client,
) -> None:
    http, sessions = workflow_client
    run_res = await http.post(
        "/v1/ai/workflows/run",
        headers=_leader_headers("wf_rescue_1"),
        json={"workflow": "deadline_rescue", "order_id": "ord_mullai_001"},
    )
    assert run_res.status_code == 200
    body: dict[str, Any] = run_res.json()
    assert body["workflow"] == "deadline_rescue"
    assert body["proposal_id"] is not None
    assert body["proposal_kind"] == "workflow_deadline_rescue"
    assert len(body["steps"]) == 3
    assert body["preview"]["moved_total"] > 0

    decide = await http.post(
        f"/v1/dashboard/proposals/{body['proposal_id']}/decide",
        headers=_leader_headers("wf_rescue_approve"),
        json={"decision": "approved"},
    )
    assert decide.status_code == 200
    assert decide.json()["status"] == "approved"

    async with sessions() as db:
        allocs = (
            await db.execute(
                select(AllocationLine).where(
                    AllocationLine.order_id == "ord_mullai_001",
                    AllocationLine.allocation_version == 2,
                )
            )
        ).scalars().all()
        assert len(allocs) > 0
        anns = (await db.execute(select(Announcement))).scalars().all()
        assert len(anns) >= 1


@pytest.mark.asyncio
async def test_daily_checkin_workflow_broadcasts_on_approval(
    workflow_client: Client,
) -> None:
    http, sessions = workflow_client
    run_res = await http.post(
        "/v1/ai/workflows/run",
        headers=_leader_headers("wf_checkin_1"),
        json={"workflow": "daily_checkin"},
    )
    assert run_res.status_code == 200
    body = run_res.json()
    assert body["proposal_id"] is not None
    assert body["proposal_kind"] == "announcement"
    assert body["preview"]["progress_pct"] == 68

    decide = await http.post(
        f"/v1/dashboard/proposals/{body['proposal_id']}/decide",
        headers=_leader_headers("wf_checkin_approve"),
        json={"decision": "approved"},
    )
    assert decide.status_code == 200
    async with sessions() as db:
        anns = (await db.execute(select(Announcement))).scalars().all()
        assert len(anns) >= 1


@pytest.mark.asyncio
async def test_smart_order_workflow_costs_allocates_and_creates_order(
    workflow_client: Client,
) -> None:
    http, sessions = workflow_client
    run_res = await http.post(
        "/v1/ai/workflows/run",
        headers=_leader_headers("wf_order_1"),
        json={
            "workflow": "smart_order",
            "instruction": (
                "300 Jute Shopping Bags for Madras Crafts in 15 days at 120 rupees each, "
                "materials 9000"
            ),
        },
    )
    assert run_res.status_code == 200
    body = run_res.json()
    assert body["proposal_id"] is not None
    assert body["proposal_kind"] == "workflow_smart_order"
    assert body["preview"]["order"]["quantity"] == 300
    assert body["preview"]["costing"]["status"] in ("OK", "THIN", "LOSS")
    allocs_preview = body["preview"]["allocations"]
    assert sum(a["units"] for a in allocs_preview) == 300

    decide = await http.post(
        f"/v1/dashboard/proposals/{body['proposal_id']}/decide",
        headers=_leader_headers("wf_order_approve"),
        json={"decision": "approved"},
    )
    assert decide.status_code == 200

    async with sessions() as db:
        orders = (await db.execute(select(Order))).scalars().all()
        assert len(orders) == 2
        created = next(o for o in orders if o.id != "ord_mullai_001")
        assert created.quantity == 300
        lines = (
            await db.execute(
                select(AllocationLine).where(AllocationLine.order_id == created.id)
            )
        ).scalars().all()
        assert sum(line.units for line in lines) == 300


@pytest.mark.asyncio
async def test_payout_prep_workflow_reconciles_and_verifies_ledgers(
    workflow_client: Client,
) -> None:
    http, sessions = workflow_client
    run_res = await http.post(
        "/v1/ai/workflows/run",
        headers=_leader_headers("wf_payout_1"),
        json={"workflow": "payout_prep"},
    )
    assert run_res.status_code == 200
    body = run_res.json()
    assert body["proposal_id"] is not None
    assert body["preview"]["ledgers_checked"] >= 1
    assert body["preview"]["total_unpaid_paise"] > 0

    decide = await http.post(
        f"/v1/dashboard/proposals/{body['proposal_id']}/decide",
        headers=_leader_headers("wf_payout_approve"),
        json={"decision": "approved"},
    )
    assert decide.status_code == 200

    async with sessions() as db:
        ledgers = (await db.execute(select(Ledger))).scalars().all()
        assert len(ledgers) >= 1
        assert all(led.status == "verified" for led in ledgers)


@pytest.mark.asyncio
async def test_voice_batch_progress_logs_multiple_members_atomically(
    workflow_client: Client,
) -> None:
    http, sessions = workflow_client
    async with sessions() as db:
        before_count = len((await db.execute(select(ProgressEntry))).scalars().all())

    run_res = await http.post(
        "/v1/ai/workflows/run",
        headers=_leader_headers("wf_batch_1"),
        json={
            "workflow": "voice_batch_progress",
            "order_id": "ord_mullai_001",
            "instruction": "Meena finished 5 bags, Revathi 4 bags, Jaya 6 bags",
        },
    )
    assert run_res.status_code == 200
    body = run_res.json()
    assert body["proposal_id"] is not None
    assert body["proposal_kind"] == "workflow_batch_progress"
    assert len(body["preview"]["entries"]) == 3

    decide = await http.post(
        f"/v1/dashboard/proposals/{body['proposal_id']}/decide",
        headers=_leader_headers("wf_batch_approve"),
        json={"decision": "approved"},
    )
    assert decide.status_code == 200

    async with sessions() as db:
        after_count = len((await db.execute(select(ProgressEntry))).scalars().all())
        assert after_count == before_count + 3


@pytest.mark.asyncio
async def test_order_closeout_marks_completed_and_verifies_ledger(
    workflow_client: Client,
) -> None:
    http, sessions = workflow_client
    run_res = await http.post(
        "/v1/ai/workflows/run",
        headers=_leader_headers("wf_close_1"),
        json={"workflow": "order_closeout", "order_id": "ord_mullai_001"},
    )
    assert run_res.status_code == 200
    body = run_res.json()
    assert body["proposal_id"] is not None
    assert "Sandbox" in body["preview"]["buyer_note_sandbox"]

    decide = await http.post(
        f"/v1/dashboard/proposals/{body['proposal_id']}/decide",
        headers=_leader_headers("wf_close_approve"),
        json={"decision": "approved"},
    )
    assert decide.status_code == 200

    async with sessions() as db:
        order = (
            await db.execute(select(Order).where(Order.id == "ord_mullai_001"))
        ).scalar_one()
        assert order.status == "completed"


@pytest.mark.asyncio
async def test_inventory_restock_buyer_quote_quorum_and_weekly_report(
    workflow_client: Client,
) -> None:
    http, _sessions = workflow_client

    inv_res = await http.post(
        "/v1/ai/workflows/run",
        headers=_leader_headers("wf_inv_1"),
        json={"workflow": "inventory_restock"},
    )
    assert inv_res.status_code == 200
    inv_body = inv_res.json()
    assert inv_body["proposal_id"] is not None
    assert len(inv_body["preview"]["restock_items"]) >= 1
    assert (
        await http.post(
            f"/v1/dashboard/proposals/{inv_body['proposal_id']}/decide",
            headers=_leader_headers("wf_inv_approve"),
            json={"decision": "approved"},
        )
    ).status_code == 200

    quote_res = await http.post(
        "/v1/ai/workflows/run",
        headers=_leader_headers("wf_quote_1"),
        json={"workflow": "buyer_quote_guard", "order_id": "ord_mullai_001"},
    )
    assert quote_res.status_code == 200
    quote_body = quote_res.json()
    assert quote_body["proposal_id"] is not None
    assert quote_body["preview"]["costing"]["status"] in ("OK", "THIN", "LOSS")
    assert (
        await http.post(
            f"/v1/dashboard/proposals/{quote_body['proposal_id']}/decide",
            headers=_leader_headers("wf_quote_approve"),
            json={"decision": "approved"},
        )
    ).status_code == 200

    quorum_res = await http.post(
        "/v1/ai/workflows/run",
        headers=_leader_headers("wf_quorum_1"),
        json={"workflow": "quorum_chaser"},
    )
    assert quorum_res.status_code == 200
    assert quorum_res.json()["proposal_id"] is not None

    rep_res = await http.post(
        "/v1/ai/workflows/run",
        headers=_leader_headers("wf_rep_1"),
        json={"workflow": "weekly_report"},
    )
    assert rep_res.status_code == 200
    rep_body = rep_res.json()
    assert rep_body["proposal_id"] is not None
    assert "member_id,member_name" in rep_body["preview"]["csv"]
    assert (
        await http.post(
            f"/v1/dashboard/proposals/{rep_body['proposal_id']}/decide",
            headers=_leader_headers("wf_rep_approve"),
            json={"decision": "approved"},
        )
    ).status_code == 200
