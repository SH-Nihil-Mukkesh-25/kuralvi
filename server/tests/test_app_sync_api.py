"""The website and the phone app must read and change the same data."""

from __future__ import annotations

import time
from pathlib import Path
from typing import Any

import pytest
from httpx import AsyncClient
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from app.auth.service import create_access_token
from scripts.seed_showcase import move_aside, seed_showcase, sqlite_file

Client = tuple[AsyncClient, async_sessionmaker[AsyncSession]]


def _headers(role: str = "leader", profile_id: str = "mem_kavitha") -> dict[str, str]:
    token = create_access_token(
        profile_id=profile_id,
        group_id="grp_mullai",
        role=role,
        device_id="dev_phone",
        phone_e164="+919000001000",
    )
    return {"Authorization": f"Bearer {token}", "X-App-Version": "0.1.0"}


async def _seed(client: Client) -> AsyncClient:
    http, session_factory = client
    async with session_factory() as db:
        assert (await seed_showcase(db))["status"] == "seeded"
    return http


async def _get(http: AsyncClient, path: str) -> dict[str, Any]:
    res = await http.get(path, headers=_headers())
    assert res.status_code == 200, res.text
    return res.json()


async def _ops(http: AsyncClient, *ops: dict[str, Any]) -> dict[str, Any]:
    res = await http.post("/v1/app/ops", headers=_headers(), json={"ops": list(ops)})
    assert res.status_code == 200, res.text
    return res.json()


def _due_total(snapshot: dict[str, Any]) -> int:
    return sum(p["amount_paise"] for p in snapshot["payments"] if p["status"] == "due")


def _order(snapshot: dict[str, Any], order_id: str) -> dict[str, Any]:
    return next(o for o in snapshot["orders"] if o["id"] == order_id)


def _progress_op(op_id: str, order_id: str, member_id: str, units: int) -> dict[str, Any]:
    return {
        "type": "add_progress",
        "op_id": op_id,
        "order_id": order_id,
        "member_id": member_id,
        "units": units,
        "transcript": "done",
        "reported_at": int(time.time() * 1000),
    }


def _create_op(op_id: str, order_id: str, **extra: Any) -> dict[str, Any]:
    return {
        "type": "create_order",
        "op_id": op_id,
        "order_id": order_id,
        "product_name": "Cloth Bag",
        "quantity": 20,
        "unit": "bags",
        "rate_paise_per_unit": 4000,
        "order_value_paise": 160_000,
        "buyer_name": "Town Store",
        "deadline": "2099-01-01",
        "created_at": int(time.time() * 1000),
        **extra,
    }


@pytest.mark.asyncio
async def test_website_and_phone_show_the_same_seeded_figures(client: Client) -> None:
    http = await _seed(client)

    snapshot = await _get(http, "/v1/app/snapshot")
    summary = await _get(http, "/v1/dashboard/summary")
    web_orders = (await _get(http, "/v1/dashboard/orders"))["items"]
    web_members = (await _get(http, "/v1/dashboard/members"))["items"]

    assert _due_total(snapshot) == summary["kpis"]["pending_payments_paise"] == 1_019_000
    assert summary["kpis"]["revenue_month_paise"] == 3_600_000
    active = [o for o in snapshot["orders"] if o["status"] == "active"]
    assert len(active) == summary["kpis"]["active_orders_count"] == 2
    assert [m["id"] for m in snapshot["members"]] == [m["id"] for m in web_members]
    assert len(web_members) == 15
    assert {
        o["id"]: sum(a["completed_units"] for a in o["allocations"]) for o in snapshot["orders"]
    } == {o["id"]: o["completed_units"] for o in web_orders}
    assert snapshot["group"]["village"] == summary["group"]["village"] == "Perur"
    assert _order(snapshot, "ORD-0108")["unit"] == "bags"


@pytest.mark.asyncio
async def test_seed_is_idempotent_and_settled_orders_are_paid(client: Client) -> None:
    http = await _seed(client)
    _, session_factory = client
    async with session_factory() as db:
        assert (await seed_showcase(db))["status"] == "already_seeded"

    ledgers = (await _get(http, "/v1/dashboard/ledgers"))["items"]
    status_by_order = {item["order_id"]: item["status"] for item in ledgers}
    assert status_by_order == {
        "ORD-0108": "verified",
        "ORD-0109": "verified",
        "ORD-0107": "paid",
        "ORD-0105": "paid",
    }


@pytest.mark.asyncio
async def test_snapshot_and_ops_are_leader_only(client: Client) -> None:
    http = await _seed(client)
    member = _headers(role="member", profile_id="mem_meena")
    assert (await http.get("/v1/app/snapshot", headers=member)).status_code == 403
    res = await http.post(
        "/v1/app/ops",
        headers=member,
        json={"ops": [_progress_op("op_member_1", "ORD-0108", "mem_meena", 5)]},
    )
    assert res.status_code == 403


@pytest.mark.asyncio
async def test_phone_progress_reaches_website_once(client: Client) -> None:
    http = await _seed(client)
    before = await _get(http, "/v1/dashboard/orders/ORD-0108")
    op = _progress_op("op_progress_1", "ORD-0108", "mem_lakshmi", 10)

    first = await _ops(http, op)
    again = await _ops(http, op)

    assert first["results"][0]["status"] == "applied"
    assert again["results"][0]["status"] == "duplicate"
    detail = await _get(http, "/v1/dashboard/orders/ORD-0108")
    assert detail["order"]["completed_units"] == before["order"]["completed_units"] + 10
    summary = await _get(http, "/v1/dashboard/summary")
    expected = 1_019_000 + 10 * detail["order"]["rate_paise_per_unit"]
    assert summary["kpis"]["pending_payments_paise"] == expected
    assert _due_total(again["snapshot"]) == expected


@pytest.mark.asyncio
async def test_website_progress_and_payment_reach_phone(client: Client) -> None:
    http = await _seed(client)
    res = await http.post(
        "/v1/dashboard/orders/ORD-0109/progress",
        headers=_headers(),
        json={"member_id": "mem_jaya", "units": 5},
    )
    assert res.status_code == 200
    snapshot = await _get(http, "/v1/app/snapshot")

    def jaya() -> list[tuple[str, int]]:
        return [
            (p["status"], p["amount_paise"])
            for p in snapshot["payments"]
            if p["order_id"] == "ORD-0109" and p["member_id"] == "mem_jaya"
        ]

    owed = jaya()
    assert [status for status, _ in owed] == ["due"]
    ledgers = (await _get(http, "/v1/dashboard/ledgers"))["items"]
    ledger_id = next(i["ledger_id"] for i in ledgers if i["order_id"] == "ORD-0109")
    res = await http.post(
        f"/v1/ledgers/{ledger_id}/pay-member",
        headers={**_headers(), "Idempotency-Key": "web_pay_jaya"},
        json={"member_id": "mem_jaya"},
    )
    assert res.status_code == 200, res.text

    snapshot = await _get(http, "/v1/app/snapshot")
    assert jaya() == [("paid", owed[0][1])]


@pytest.mark.asyncio
async def test_work_after_a_payout_is_owed_and_paid_separately(client: Client) -> None:
    http = await _seed(client)

    def amounts(snapshot: dict[str, Any], status: str) -> list[int]:
        return sorted(
            p["amount_paise"]
            for p in snapshot["payments"]
            if p["order_id"] == "ORD-0108"
            and p["member_id"] == "mem_meena"
            and p["status"] == status
        )

    body = await _ops(http, _progress_op("op_meena_more", "ORD-0108", "mem_meena", 10))
    already_paid = amounts(body["snapshot"], "paid")
    owed = amounts(body["snapshot"], "due")
    assert len(already_paid) == 1
    assert len(owed) == 1

    pay = {
        "type": "pay_member",
        "op_id": "op_pay_meena",
        "order_id": "ORD-0108",
        "member_id": "mem_meena",
    }
    body = await _ops(http, pay, {**pay, "op_id": "op_pay_meena_2"})
    assert amounts(body["snapshot"], "due") == []
    assert amounts(body["snapshot"], "paid") == sorted([*already_paid, *owed])


@pytest.mark.asyncio
async def test_offline_order_with_taken_number_is_renumbered(client: Client) -> None:
    http = await _seed(client)
    original = _order(await _get(http, "/v1/app/snapshot"), "ORD-0109")["product_name"]
    create = _create_op("op_create_1", "ORD-0109")
    body = await _ops(
        http,
        create,
        {
            "type": "save_allocation",
            "op_id": "op_alloc_1",
            "order_id": "ORD-0109",
            "allocations": [{"member_id": "mem_devi", "units": 20}],
        },
        _progress_op("op_prog_new", "ORD-0109", "mem_devi", 20),
    )
    assert [r["status"] for r in body["results"]] == ["applied"] * 3
    assert body["results"][0]["order_id"] == "ORD-0110"
    created = _order(body["snapshot"], "ORD-0110")
    assert created["status"] == "completed"
    assert created["allocations"] == [
        {"member_id": "mem_devi", "assigned_units": 20, "completed_units": 20}
    ]
    assert _order(body["snapshot"], "ORD-0109")["product_name"] == original
    # A lost response must still tell the phone the final number.
    assert (await _ops(http, create))["results"][0]["order_id"] == "ORD-0110"


@pytest.mark.asyncio
async def test_order_edit_cancel_member_and_consent(client: Client) -> None:
    http = await _seed(client)
    update = {
        "type": "update_order",
        "op_id": "op_update_1",
        "order_id": "ORD-0109",
        "buyer_name": "New Buyer",
        "rate_paise_per_unit": 7_000,
        "order_value_paise": 2_400_000,
        "deadline": "2099-02-01",
        "notes": "Pack in tens",
    }
    body = await _ops(
        http,
        update,
        _create_op("op_create_x", "ORD-0150", is_draft=True),
        {"type": "cancel_order", "op_id": "op_cancel_x", "order_id": "ORD-0150"},
        {
            "type": "add_member",
            "op_id": "op_member_x",
            "member_id": "mem_new_1",
            "display_name": "Subha",
            "phone": "98422 20001",
            "skills": ["stitching"],
        },
        {
            "type": "set_consent",
            "op_id": "op_consent_x",
            "member_id": "mem_meena",
            "granted": True,
        },
    )
    assert [r["status"] for r in body["results"]] == ["applied"] * 5
    snapshot = body["snapshot"]
    edited = _order(snapshot, "ORD-0109")
    assert (edited["buyer_name"], edited["notes"]) == ("New Buyer", "Pack in tens")
    summary = await _get(http, "/v1/dashboard/summary")
    assert _due_total(snapshot) == summary["kpis"]["pending_payments_paise"] > 1_019_000
    assert all(o["id"] != "ORD-0150" for o in snapshot["orders"])
    added = next(m for m in snapshot["members"] if m["id"] == "mem_new_1")
    assert (added["phone_e164"], added["skills"]) == ("+919842220001", ["stitching"])
    assert next(m for m in snapshot["members"] if m["id"] == "mem_meena")["cloud_ai_consented"]


@pytest.mark.asyncio
async def test_rejected_op_does_not_block_later_ops(client: Client) -> None:
    http = await _seed(client)
    body = await _ops(
        http,
        {"type": "cancel_order", "op_id": "op_bad_cancel", "order_id": "ORD-0108"},
        {"type": "complete_order", "op_id": "op_bad_done", "order_id": "ORD-0108"},
        _progress_op("op_bad_member", "ORD-0108", "mem_nobody", 5),
        _progress_op("op_good_after", "ORD-0108", "mem_selvi", 5),
    )
    assert [(r["status"], r["error_code"]) for r in body["results"]] == [
        ("rejected", "ORDER_HAS_PROGRESS"),
        ("rejected", "ORDER_NOT_FINISHED"),
        ("rejected", "MEMBER_NOT_FOUND"),
        ("applied", None),
    ]


@pytest.mark.asyncio
async def test_web_order_numbers_follow_the_highest(client: Client) -> None:
    http = await _seed(client)
    res = await http.post(
        "/v1/dashboard/orders",
        headers=_headers(),
        json={
            "product_name": "Bamboo Basket",
            "buyer_name": "TN Crafts",
            "quantity": 10,
            "rate_paise_per_unit": 5000,
            "order_value_paise": 100_000,
            "deadline": "2099-01-01",
        },
    )
    assert res.status_code == 201, res.text
    assert res.json()["id"] == "ORD-0110"


def test_replace_keeps_the_old_database(tmp_path: Path) -> None:
    db_file = tmp_path / "dev.db"
    db_file.write_bytes(b"old")
    backup = move_aside(db_file)
    assert backup.read_bytes() == b"old"
    assert not db_file.exists()
    assert sqlite_file(f"sqlite+aiosqlite:///{db_file.as_posix()}") == db_file.resolve()
    assert sqlite_file("postgresql+asyncpg://u@h/db") is None
