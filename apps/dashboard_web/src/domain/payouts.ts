import type { LedgerLineDto, PayoutTxnDto } from '../api/types';

export interface MemberPayout {
  memberId: string;
  earnedPaise: number;
  paidPaise: number;
  outstandingPaise: number;
  /** Latest completed (Simulated) payment, for the receipt. */
  lastPaidTxn: PayoutTxnDto | null;
}

/**
 * What each member earned, was paid and is still owed on one ledger, in integer paise.
 * Work can arrive after a payment, so one completed payment does not mean "fully paid".
 */
export function memberPayouts(
  lines: readonly LedgerLineDto[],
  txns: readonly PayoutTxnDto[],
): Map<string, MemberPayout> {
  const result = new Map<string, MemberPayout>();
  for (const line of lines) {
    if (!line.member_id) continue;
    const memberId = line.member_id;
    const earnedPaise = (result.get(memberId)?.earnedPaise ?? 0) + line.amount_paise;
    const done = txns.filter((t) => t.member_id === memberId && t.status === 'done');
    const paidPaise = done.reduce((sum, t) => sum + t.amount_paise, 0);
    result.set(memberId, {
      memberId,
      earnedPaise,
      paidPaise,
      outstandingPaise: Math.max(0, earnedPaise - paidPaise),
      lastPaidTxn: done[done.length - 1] ?? null,
    });
  }
  return result;
}

export function totalOutstandingPaise(payouts: ReadonlyMap<string, MemberPayout>): number {
  let total = 0;
  for (const p of payouts.values()) total += p.outstandingPaise;
  return total;
}
