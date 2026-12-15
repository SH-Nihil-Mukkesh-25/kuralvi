"""Server-owned ledgers: keep one computed ledger per order that has accepted work.

The website and the phone both read what is owed from here, so an order must not need a
device-published ledger before its payouts show up. Money is integer paise and comes from the
same deterministic `compute_ledger` the phone uses.
"""

from __future__ import annotations

import uuid
from dataclasses import dataclass

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.errors import AppError
from app.ledger.service import _sync_verified_ledger_lines, recompute_order_ledger_result
from app.models import Ledger, LedgerLine, Order, PayoutBatch, PayoutTxn
from app.observability import get_logger

SERVER_LEDGER_ORIGIN = "server"

logger = get_logger(__name__)


@dataclass(frozen=True)
class MemberBalance:
    """What one member earned and was paid on one order."""

    ledger_id: str
    order_id: str
    member_id: str
    net_paise: int
    paid_paise: int

    @property
    def outstanding_paise(self) -> int:
        return max(0, self.net_paise - self.paid_paise)


async def load_member_balances(
    db: AsyncSession, *, group_id: str, ledger_id: str | None = None
) -> list[MemberBalance]:
    """Net earnings minus completed (Simulated) payouts, per ledger and member."""
    ledger_stmt = select(Ledger).where(Ledger.group_id == group_id, Ledger.deleted_at.is_(None))
    line_stmt = select(LedgerLine).where(
        LedgerLine.group_id == group_id,
        LedgerLine.deleted_at.is_(None),
        LedgerLine.member_id.is_not(None),
    )
    txn_stmt = (
        select(PayoutBatch.ledger_id, PayoutTxn.member_id, PayoutTxn.amount_paise)
        .join(PayoutTxn, PayoutTxn.batch_id == PayoutBatch.id)
        .where(PayoutBatch.group_id == group_id, PayoutTxn.status == "done")
    )
    if ledger_id is not None:
        ledger_stmt = ledger_stmt.where(Ledger.id == ledger_id)
        line_stmt = line_stmt.where(LedgerLine.ledger_id == ledger_id)
        txn_stmt = txn_stmt.where(PayoutBatch.ledger_id == ledger_id)

    orders_by_ledger = {
        ledger.id: ledger.order_id for ledger in (await db.execute(ledger_stmt)).scalars().all()
    }
    net: dict[tuple[str, str], int] = {}
    for line in (await db.execute(line_stmt)).scalars().all():
        if line.ledger_id in orders_by_ledger and line.member_id is not None:
            key = (line.ledger_id, line.member_id)
            net[key] = net.get(key, 0) + line.amount_paise
    paid: dict[tuple[str, str], int] = {}
    for txn_ledger_id, member_id, amount in (await db.execute(txn_stmt)).all():
        key = (txn_ledger_id, member_id)
        paid[key] = paid.get(key, 0) + int(amount)

    return [
        MemberBalance(
            ledger_id=lid,
            order_id=orders_by_ledger[lid],
            member_id=mid,
            net_paise=amount,
            paid_paise=paid.get((lid, mid), 0),
        )
        for (lid, mid), amount in sorted(net.items())
    ]


async def refresh_server_ledger(
    db: AsyncSession, *, order: Order, now_ms: int
) -> Ledger | None:
    """Create or recompute the server-owned ledger for [order]. The caller commits.

    Ledgers published by a device keep their own hash check and are left alone. Returns None
    when the order's figures cannot produce a valid ledger (for example pay above order value).
    """
    await db.flush()
    ledger = (
        await db.execute(
            select(Ledger).where(
                Ledger.order_id == order.id,
                Ledger.group_id == order.group_id,
                Ledger.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if ledger is not None and ledger.origin_device_id != SERVER_LEDGER_ORIGIN:
        return ledger

    try:
        computed, server_hash, _, _, _ = await recompute_order_ledger_result(
            db, order=order, group_id=order.group_id
        )
    except AppError as exc:
        logger.warning("server_ledger_not_computable", order_id=order.id, error=exc.message)
        return None

    if ledger is None:
        ledger = Ledger(
            id=f"led_{uuid.uuid4().hex[:16]}",
            group_id=order.group_id,
            order_id=order.id,
            created_at=now_ms,
            version=0,
            published_at=now_ms,
            dispute_window_ends_at=None,
            deleted_at=None,
            origin_device_id=SERVER_LEDGER_ORIGIN,
        )
        db.add(ledger)
    ledger.rule_version = computed.rule_version
    ledger.pool_paise = computed.pool_paise
    ledger.total_gross_paise = computed.total_gross_paise
    ledger.total_net_paise = computed.total_net_paise
    ledger.residual_to_fund_paise = computed.residual_to_fund_paise
    ledger.input_hash = server_hash
    ledger.device_result_hash = server_hash
    ledger.server_result_hash = server_hash
    ledger.verified = True
    ledger.status = "verified"
    ledger.version += 1
    ledger.updated_at = now_ms
    await db.flush()
    await _sync_verified_ledger_lines(db, ledger=ledger, computed=computed, now_ms=now_ms)
    await db.flush()
    await _refresh_paid_status(db, ledger=ledger, now_ms=now_ms)
    return ledger


async def _refresh_paid_status(db: AsyncSession, *, ledger: Ledger, now_ms: int) -> None:
    """New work on a paid order reopens it until the extra amount is paid too."""
    balances = await load_member_balances(db, group_id=ledger.group_id, ledger_id=ledger.id)
    settled = any(b.net_paise > 0 for b in balances) and all(
        b.outstanding_paise == 0 for b in balances
    )
    if settled:
        ledger.status = "paid"
    batch = (
        await db.execute(select(PayoutBatch).where(PayoutBatch.ledger_id == ledger.id))
    ).scalar_one_or_none()
    if batch is not None:
        batch.status = "done" if settled else "partial"
        batch.updated_at = now_ms
