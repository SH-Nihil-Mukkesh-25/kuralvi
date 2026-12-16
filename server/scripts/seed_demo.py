from __future__ import annotations

import asyncio
import json
import uuid
from datetime import UTC, date, datetime, time, timedelta
from pathlib import Path
from typing import Any

from argon2 import PasswordHasher
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.db import async_session_factory
from app.domain.allocation import MemberCapacity, propose_allocation
from app.domain.money import Err
from app.models import (
    AllocationLine,
    Consent,
    Group,
    Member,
    Order,
    ProgressEntry,
    SyncChange,
)
from app.sync.service import serialize_row

_PIN_HASHER = PasswordHasher(time_cost=2, memory_cost=1024, parallelism=1)
_DEFAULT_DEMO_WORLD = (
    Path(__file__).resolve().parents[2] / "shared" / "fixtures" / "demo_world.json"
)
_FALLBACK_DEMO_WORLD = Path(__file__).resolve().with_name("demo_world.json")


def _resolve_demo_world_path(demo_world_path: Path | None) -> Path:
    if demo_world_path is not None:
        return demo_world_path
    if _DEFAULT_DEMO_WORLD.is_file():
        return _DEFAULT_DEMO_WORLD
    return _FALLBACK_DEMO_WORLD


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
        consent = Consent(
            id=f"con_cloud_ai_{mid}",
            group_id=group_id,
            member_id=mid,
            purpose="cloud_ai",
            granted=True,
            method="tap",
            witness_profile_id=None,
            transcript_hash="seed-demo-cloud-ai",
            granted_at=at_ms,
            revoked_at=None,
            version=1,
            created_at=at_ms,
            updated_at=at_ms,
            deleted_at=None,
            origin_device_id="seed-demo",
        )
        db.add(consent)
        db.add(
            SyncChange(
                group_id=group_id,
                entity="consent",
                entity_id=consent.id,
                owner_member_id=mid,
                version=1,
                data_json=json.dumps(
                    serialize_row(consent), separators=(",", ":"), sort_keys=True
                ),
                deleted=False,
                created_at=at_ms,
            )
        )
        added = True
    return added


async def seed_demo_world(
    db: AsyncSession,
    *,
    demo_world_path: Path | None = None,
    as_of: date | None = None,
) -> dict[str, Any]:
    """Idempotently seed Mullai SHG, 15 members, demo order, allocations, and Day 1..8 progress."""
    fixture_path = _resolve_demo_world_path(demo_world_path)
    world = json.loads(fixture_path.read_text(encoding="utf-8"))
    grp_raw = world["group"]
    members_raw = world["members"]
    order_raw = world["demo_order"]
    group_id = str(grp_raw["id"])
    leader_ids = [str(m["id"]) for m in members_raw if str(m["role"]) == "leader"]

    existing_group = (
        await db.execute(select(Group).where(Group.id == group_id))
    ).scalar_one_or_none()
    if existing_group is not None:
        if await _ensure_leader_cloud_ai_consent(
            db,
            group_id=group_id,
            leader_ids=leader_ids,
            at_ms=existing_group.created_at,
        ):
            await db.commit()
        return {
            "status": "already_seeded",
            "group_id": group_id,
            "order_id": str(order_raw["id"]),
        }

    today = as_of or datetime.now(tz=UTC).date()
    days_elapsed = 8
    deadline_days = int(order_raw["deadline_days"])
    days_remaining = deadline_days - days_elapsed
    created_date = today - timedelta(days=days_elapsed)
    deadline_date = today + timedelta(days=days_remaining)
    created_ms = int(datetime.combine(created_date, time(9, 0), tzinfo=UTC).timestamp() * 1000)

    group = Group(
        id=group_id,
        name=str(grp_raw["name"]),
        village=str(grp_raw["village"]),
        district=str(grp_raw["district"]),
        state=str(grp_raw["state"]),
        language=str(grp_raw["language"]),
        timezone=str(grp_raw["timezone"]),
        settings_json=json.dumps(grp_raw["settings"], separators=(",", ":"), sort_keys=True),
        upi_vpa_masked="mullai***@okaxis",
        version=1,
        created_at=created_ms,
        updated_at=created_ms,
        deleted_at=None,
        origin_device_id="seed-demo",
    )
    db.add(group)
    db.add(
        SyncChange(
            group_id=group_id,
            entity="group",
            entity_id=group_id,
            owner_member_id=None,
            version=1,
            data_json=json.dumps(serialize_row(group), separators=(",", ":"), sort_keys=True),
            deleted=False,
            created_at=created_ms,
        )
    )

    demo_pin_hash = _PIN_HASHER.hash("1234")
    capacities: list[MemberCapacity] = []
    for idx, m in enumerate(members_raw):
        mid = str(m["id"])
        rate = int(m["daily_rate_units"])
        cap20 = int(m["capacity_20d"])
        member = Member(
            id=mid,
            group_id=group_id,
            display_name=str(m["display_name"]),
            display_name_ta=str(m["display_name_ta"]),
            phone_e164=f"+91900000{1000 + idx}",
            role=str(m["role"]),
            skills_json='["stitching"]',
            daily_rate_units=rate,
            pin_hash=demo_pin_hash,
            failed_pin_attempts=0,
            locked_until_ms=None,
            voice_name_audio_ref=None,
            active=True,
            version=1,
            created_at=created_ms,
            updated_at=created_ms,
            deleted_at=None,
            origin_device_id="seed-demo",
        )
        db.add(member)
        db.add(
            SyncChange(
                group_id=group_id,
                entity="member",
                entity_id=mid,
                owner_member_id=mid,
                version=1,
                data_json=json.dumps(serialize_row(member), separators=(",", ":"), sort_keys=True),
                deleted=False,
                created_at=created_ms,
            )
        )
        capacities.append(
            MemberCapacity(
                member_id=mid,
                name=str(m["display_name"]),
                daily_rate_units=rate,
                available_days=deadline_days,
                capacity_units=cap20,
                recent_units=int(m["recent_units"]),
            )
        )

    quantity = int(order_raw["quantity"])
    order_id = str(order_raw["id"])
    order = Order(
        id=order_id,
        group_id=group_id,
        product_name=str(order_raw["product_name"]),
        product_name_ta=str(order_raw["product_name_ta"]),
        quantity=quantity,
        order_value_paise=int(order_raw["order_value_paise"]),
        rate_paise_per_unit=int(order_raw["rate_paise_per_unit"]),
        buyer_name="Coimbatore Co-op Emporium",
        buyer_phone=None,
        deadline=deadline_date.isoformat(),
        status="inProgress",
        intake_channel="voice",
        intake_transcript=None,
        intake_confidence_bps=9500,
        costing_snapshot_json=json.dumps(
            {
                "materials_paise": int(order_raw["materials_paise"]),
                "other_expenses_paise": int(order_raw["other_expenses_paise"]),
            },
            separators=(",", ":"),
            sort_keys=True,
        ),
        version=1,
        created_at=created_ms,
        updated_at=created_ms,
        deleted_at=None,
        origin_device_id="seed-demo",
    )
    db.add(order)
    db.add(
        SyncChange(
            group_id=group_id,
            entity="order",
            entity_id=order_id,
            owner_member_id=None,
            version=1,
            data_json=json.dumps(serialize_row(order), separators=(",", ":"), sort_keys=True),
            deleted=False,
            created_at=created_ms,
        )
    )

    alloc_res = propose_allocation(
        members=capacities,
        quantity=quantity,
        fairness_cap_bps=int(grp_raw["settings"]["fairness_cap_bps"]),
    )
    if isinstance(alloc_res, Err):
        raise RuntimeError(f"Allocation failed for demo world: {alloc_res.error.message}")

    alloc_map: dict[str, int] = {}
    for line in alloc_res.value.lines:
        alloc_map[line.member_id] = line.units
        alloc_row = AllocationLine(
            id=f"alc_{uuid.uuid4().hex[:16]}",
            group_id=group_id,
            order_id=order_id,
            member_id=line.member_id,
            units=line.units,
            reason_ta=line.reason_en,
            reason_en=line.reason_en,
            allocation_version=1,
            version=1,
            created_at=created_ms,
            updated_at=created_ms,
            deleted_at=None,
            origin_device_id="seed-demo",
        )
        db.add(alloc_row)
        db.add(
            SyncChange(
                group_id=group_id,
                entity="allocation_line",
                entity_id=alloc_row.id,
                owner_member_id=line.member_id,
                version=1,
                data_json=json.dumps(
                    serialize_row(alloc_row), separators=(",", ":"), sort_keys=True
                ),
                deleted=False,
                created_at=created_ms,
            )
        )

    # Day 1..8 progress (~68% = 340 / 500; behind member Jaya = 10 / 40)
    behind_id = str(order_raw["behind_schedule_member_id"])
    completed_by_member: dict[str, int] = {}
    tier_25_idx = 0
    for m in members_raw:
        mid = str(m["id"])
        alloc = alloc_map[mid]
        if mid == behind_id:
            target = alloc // 4
        elif mid == "mem_meena":
            target = 24
        elif mid == "mem_revathi":
            target = 23
        elif alloc == 40:
            target = 30
        elif alloc == 35:
            target = 28
        else:
            target = 17 if tier_25_idx < 3 else 16
            tier_25_idx += 1
        completed_by_member[mid] = target

    total_completed = 0
    entries_created = 0
    for mid, target in completed_by_member.items():
        base_daily = target // days_elapsed
        rem = target % days_elapsed
        for day_offset in range(days_elapsed):
            today_units = base_daily + (1 if rem > 0 else 0)
            if rem > 0:
                rem -= 1
            if today_units <= 0:
                continue
            work_date = (created_date + timedelta(days=day_offset)).isoformat()
            entry = ProgressEntry(
                id=f"prg_{uuid.uuid4().hex[:16]}",
                group_id=group_id,
                order_id=order_id,
                member_id=mid,
                work_date=work_date,
                units=today_units,
                accepted_units=None,
                channel="voice",
                transcript=None,
                stt_confidence_bps=9400,
                reported_by_profile_id=mid,
                version=1,
                created_at=created_ms + day_offset * 86_400_000,
                updated_at=created_ms + day_offset * 86_400_000,
                deleted_at=None,
                origin_device_id="seed-demo",
            )
            db.add(entry)
            db.add(
                SyncChange(
                    group_id=group_id,
                    entity="progress_entry",
                    entity_id=entry.id,
                    owner_member_id=mid,
                    version=1,
                    data_json=json.dumps(
                        serialize_row(entry), separators=(",", ":"), sort_keys=True
                    ),
                    deleted=False,
                    created_at=entry.created_at,
                )
            )
            total_completed += today_units
            entries_created += 1

    await _ensure_leader_cloud_ai_consent(
        db,
        group_id=group_id,
        leader_ids=leader_ids,
        at_ms=created_ms,
    )
    await db.commit()
    return {
        "status": "seeded",
        "group_id": group_id,
        "order_id": order_id,
        "member_count": len(members_raw),
        "total_allocated": alloc_res.value.total_allocated,
        "total_completed": total_completed,
        "progress_entries_created": entries_created,
    }


async def _main() -> None:
    async with async_session_factory() as session:
        summary = await seed_demo_world(session)
        print(json.dumps(summary))


if __name__ == "__main__":
    asyncio.run(_main())
