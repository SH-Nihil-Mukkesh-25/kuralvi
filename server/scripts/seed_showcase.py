"""Seed the server with the demo data the phone app ships with.

Run from `server/`:  uv run python -m scripts.seed_showcase [--replace]

`--replace` moves an existing SQLite dev database aside, then builds and seeds a new one.
Stop the API server first: Windows does not allow moving a database that is open.
"""

from __future__ import annotations

import argparse
import asyncio
import json
import subprocess
import sys
import time
from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from typing import Any

from argon2 import PasswordHasher
from sqlalchemy import select
from sqlalchemy.engine import make_url
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import get_settings
from app.dashboard.service import dump_costing_snapshot
from app.db import async_session_factory, engine
from app.ledger.server_ledger import refresh_server_ledger
from app.ledger.service import append_server_audit_log
from app.models import (
    AllocationLine,
    Announcement,
    Approval,
    Consent,
    Group,
    Member,
    Order,
    PayoutBatch,
    PayoutTxn,
    ProgressEntry,
)

SERVER_ROOT = Path(__file__).resolve().parents[1]
SHOWCASE_FIXTURE = SERVER_ROOT.parent / "shared" / "fixtures" / "mullai_showcase.json"
SEED_DEVICE = "seed-showcase"
DEMO_PIN = "1234"
HOUR_MS = 3_600_000
DAY_MS = 24 * HOUR_MS
MAX_ID_LENGTH = 64
_PIN_HASHER = PasswordHasher(time_cost=2, memory_cost=1024, parallelism=1)


def _stamp(at_ms: int) -> dict[str, Any]:
    return {
        "version": 1,
        "created_at": at_ms,
        "updated_at": at_ms,
        "deleted_at": None,
        "origin_device_id": SEED_DEVICE,
    }


def _utc_date(at_ms: int) -> date:
    return datetime.fromtimestamp(at_ms / 1000, tz=UTC).date()


async def _ensure_leader_cloud_ai_consent(
    db: AsyncSession, *, group_id: str, leader_ids: list[str], at_ms: int
) -> bool:
    added = False
    for mid in leader_ids:
        existing = (
            await db.execute(
                select(Consent.id).where(
                    Consent.group_id == group_id,
                    Consent.member_id == mid,
                    Consent.purpose == "cloud_ai",
                    Consent.deleted_at.is_(None),
                )
            )
        ).scalar_one_or_none()
        if existing is not None:
            continue
        db.add(
            Consent(
                id=f"con_cloud_ai_{mid}",
                group_id=group_id,
                member_id=mid,
                purpose="cloud_ai",
                granted=True,
                method="tap",
                witness_profile_id=None,
                transcript_hash="seed-showcase-cloud-ai",
                granted_at=at_ms,
                revoked_at=None,
                **_stamp(at_ms),
            )
        )
        added = True
    return added


async def seed_showcase(db: AsyncSession, *, now_ms: int | None = None) -> dict[str, Any]:
    """Create the group once; a second call changes nothing."""
    world = json.loads(SHOWCASE_FIXTURE.read_text(encoding="utf-8"))
    now = now_ms if now_ms is not None else int(time.time() * 1000)
    group_id = str(world["group"]["id"])
    leader_ids = [str(m["id"]) for m in world["members"] if str(m["role"]) == "leader"]
    exists = (
        await db.execute(select(Group.id).where(Group.id == group_id))
    ).scalar_one_or_none()
    if exists is not None:
        if await _ensure_leader_cloud_ai_consent(
            db, group_id=group_id, leader_ids=leader_ids, at_ms=now - 60 * DAY_MS
        ):
            await db.commit()
        return {"status": "already_seeded", "group_id": group_id}

    _add_group_and_members(db, world, now=now)
    await _ensure_leader_cloud_ai_consent(
        db, group_id=group_id, leader_ids=leader_ids, at_ms=now - 60 * DAY_MS
    )
    orders = _add_orders(db, world, now=now)
    _add_progress_and_announcements(db, world, now=now)
    await db.flush()
    await _add_ledgers_and_payouts(db, world, orders, now=now)
    await _add_audit_trail(db, world, now=now)
    await db.commit()
    return {
        "status": "seeded",
        "group_id": group_id,
        "members": len(world["members"]),
        "orders": len(orders),
        "progress_entries": len(world["progress"]),
        "payouts": len(world["payouts"]),
    }


def _add_group_and_members(db: AsyncSession, world: dict[str, Any], *, now: int) -> None:
    group = world["group"]
    start = now - 60 * DAY_MS
    db.add(
        Group(
            id=group["id"],
            name=group["name"],
            village=group["village"],
            district=group["district"],
            state=group["state"],
            language=group["language"],
            timezone=group["timezone"],
            settings_json=json.dumps(group["settings"], separators=(",", ":"), sort_keys=True),
            upi_vpa_masked="mullai***@okaxis",
            **_stamp(start),
        )
    )
    pin_hash = _PIN_HASHER.hash(DEMO_PIN)
    for index, raw in enumerate(world["members"]):
        db.add(
            Member(
                id=raw["id"],
                group_id=group["id"],
                display_name=raw["display_name"],
                display_name_ta=raw["display_name_ta"],
                phone_e164=raw["phone_e164"],
                role=raw["role"],
                skills_json=json.dumps(raw["skills"]),
                daily_rate_units=int(raw["daily_rate_units"]),
                pin_hash=pin_hash,
                active=True,
                **_stamp(start + index),
            )
        )


def _add_orders(db: AsyncSession, world: dict[str, Any], *, now: int) -> list[Order]:
    group_id = world["group"]["id"]
    orders: list[Order] = []
    for raw in world["orders"]:
        created = now - int(raw["created_days_ago"]) * DAY_MS
        snap: dict[str, Any] = {
            "materials_paise": int(raw["materials_paise"]),
            "other_expenses_paise": int(raw["other_expenses_paise"]),
            "unit": raw["unit"],
        }
        if raw["completed_days_ago"] is not None:
            snap["completed_at"] = now - int(raw["completed_days_ago"]) * DAY_MS
        deadline = _utc_date(now) + timedelta(days=int(raw["deadline_in_days"]))
        order = Order(
            id=raw["id"],
            group_id=group_id,
            product_name=raw["product_name"],
            product_name_ta=raw["product_name_ta"],
            quantity=int(raw["quantity"]),
            order_value_paise=int(raw["order_value_paise"]),
            rate_paise_per_unit=int(raw["rate_paise_per_unit"]),
            buyer_name=raw["buyer_name"],
            deadline=deadline.isoformat(),
            status=raw["status"],
            intake_channel=raw["intake_channel"],
            intake_transcript=raw["intake_transcript"],
            costing_snapshot_json=dump_costing_snapshot(snap),
            **_stamp(created),
        )
        db.add(order)
        orders.append(order)
        for index, line in enumerate(raw["allocations"]):
            db.add(
                AllocationLine(
                    id=f"al_seed_{raw['id']}_{index}",
                    group_id=group_id,
                    order_id=raw["id"],
                    member_id=line["member_id"],
                    units=int(line["units"]),
                    reason_ta="தலைவர் ஒதுக்கீடு",
                    reason_en="Leader allocation",
                    allocation_version=1,
                    **_stamp(created + index),
                )
            )
    return orders


def _add_progress_and_announcements(
    db: AsyncSession, world: dict[str, Any], *, now: int
) -> None:
    group = world["group"]
    for index, entry in enumerate(world["progress"]):
        at = now - int(entry["hours_ago"]) * HOUR_MS
        db.add(
            ProgressEntry(
                id=f"prg_seed_{index:03d}",
                group_id=group["id"],
                order_id=entry["order_id"],
                member_id=entry["member_id"],
                work_date=_utc_date(at).isoformat(),
                units=int(entry["units"]),
                accepted_units=int(entry["units"]),
                channel="voice",
                transcript=entry["transcript"],
                reported_by_profile_id=entry["member_id"],
                **_stamp(at),
            )
        )
    for item in world["announcements"]:
        db.add(
            Announcement(
                id=item["id"],
                group_id=group["id"],
                author_profile_id=group["leader_id"],
                text_ta=item["text_ta"],
                text_en=item["text_en"],
                **_stamp(now - int(item["days_ago"]) * DAY_MS),
            )
        )


async def _add_ledgers_and_payouts(
    db: AsyncSession, world: dict[str, Any], orders: list[Order], *, now: int
) -> None:
    for order in orders:
        hours = min(int(p["hours_ago"]) for p in world["progress"] if p["order_id"] == order.id)
        at = now - hours * HOUR_MS
        ledger = await refresh_server_ledger(db, order=order, now_ms=at)
        if ledger is None:
            raise RuntimeError(f"Showcase order {order.id} has no valid ledger")
        payouts = [p for p in world["payouts"] if p["order_id"] == order.id]
        if not payouts:
            continue
        batch_id = f"pb_seed_{order.id}"
        db.add(
            PayoutBatch(
                id=batch_id,
                group_id=order.group_id,
                ledger_id=ledger.id,
                status="partial",
                provider="SIMULATED_UPI",
                idempotency_key=f"{ledger.id}:{ledger.rule_version}",
                **_stamp(at),
            )
        )
        for payout in payouts:
            short = str(payout["member_id"]).removeprefix("mem_")
            db.add(
                PayoutTxn(
                    id=f"pt_seed_{order.id}_{short}",
                    group_id=order.group_id,
                    batch_id=batch_id,
                    member_id=payout["member_id"],
                    amount_paise=int(payout["amount_paise"]),
                    status="done",
                    provider_ref=f"SIM_UPI_{order.id}_{short}".upper(),
                    attempts=1,
                    **_stamp(now - int(payout["days_ago"]) * DAY_MS),
                )
            )
        _add_approvals(db, world, order=order, ledger_id=ledger.id, at=at)
        await refresh_server_ledger(db, order=order, now_ms=at)


def _add_approvals(
    db: AsyncSession, world: dict[str, Any], *, order: Order, ledger_id: str, at: int
) -> None:
    """Paid demo orders carry the group approval the product requires."""
    approvals = [
        (m["id"], m["role"], "approve") for m in world["members"] if m["role"] != "member"
    ]
    workers = {p["member_id"] for p in world["progress"] if p["order_id"] == order.id}
    approvals += [(member_id, "member_ack", "ack") for member_id in sorted(workers)]
    for member_id, role, decision in approvals:
        db.add(
            Approval(
                id=f"apr_{order.id}_{role}_{member_id}"[:MAX_ID_LENGTH],
                group_id=order.group_id,
                ledger_id=ledger_id,
                profile_id=member_id,
                role_at_approval=role,
                decision=decision,
                pin_verified=True,
                decided_at=at,
                **_stamp(at),
            )
        )


def _audit_events(
    world: dict[str, Any], *, now: int
) -> list[tuple[int, str, str, str, str, dict[str, Any]]]:
    leader = world["group"]["leader_id"]
    created = [
        (
            now - int(raw["created_days_ago"]) * DAY_MS,
            leader,
            "create_order",
            "order",
            raw["id"],
            {"product_name": raw["product_name"], "quantity": raw["quantity"]},
        )
        for raw in world["orders"]
    ]
    worked = [
        (
            now - int(entry["hours_ago"]) * HOUR_MS,
            entry["member_id"],
            "record_progress",
            "order",
            entry["order_id"],
            {key: entry[key] for key in ("member_id", "order_id", "units")},
        )
        for entry in world["progress"]
    ]
    paid = [
        (
            now - int(payout["days_ago"]) * DAY_MS,
            leader,
            "pay_member_simulated_upi",
            "payout_batch",
            f"pb_seed_{payout['order_id']}",
            {key: payout[key] for key in ("member_id", "order_id", "amount_paise")},
        )
        for payout in world["payouts"]
    ]
    return sorted([*created, *worked, *paid], key=lambda event: event[0])


async def _add_audit_trail(db: AsyncSession, world: dict[str, Any], *, now: int) -> None:
    for at, actor, action, entity, entity_id, after in _audit_events(world, now=now):
        await append_server_audit_log(
            db,
            group_id=world["group"]["id"],
            now_ms=at,
            actor_profile_id=actor,
            actor_kind="human",
            action=action,
            entity=entity,
            entity_id=entity_id,
            before_data=None,
            after_data=after,
            device_id=SEED_DEVICE,
        )
        await db.flush()


def sqlite_file(database_url: str) -> Path | None:
    url = make_url(database_url)
    if not url.drivername.startswith("sqlite") or not url.database:
        return None
    return Path(url.database).resolve()


def move_aside(db_file: Path) -> Path:
    """Keep the old database under a new name; its audit log stays intact."""
    stamp = datetime.now(tz=UTC).strftime("%Y%m%d%H%M%S")
    backup = db_file.with_name(f"{db_file.stem}.backup-{stamp}{db_file.suffix}")
    db_file.rename(backup)
    return backup


async def _seed_and_report() -> None:
    try:
        async with async_session_factory() as session:
            print(json.dumps(await seed_showcase(session)))
    finally:
        await engine.dispose()


def main() -> None:
    parser = argparse.ArgumentParser(description="Seed the shared demo data.")
    parser.add_argument(
        "--replace", action="store_true", help="move the old dev database aside first"
    )
    args = parser.parse_args()
    if args.replace:
        db_file = sqlite_file(get_settings().database_url)
        if db_file is None:
            parser.error("--replace only works with a SQLite development database")
        if db_file.exists():
            try:
                print(f"Previous data kept at: {move_aside(db_file)}")
            except PermissionError:
                parser.error("The database is in use. Stop the API server and try again.")
        subprocess.run(
            [sys.executable, "-m", "alembic", "upgrade", "head"], cwd=SERVER_ROOT, check=True
        )
    asyncio.run(_seed_and_report())


if __name__ == "__main__":
    main()
