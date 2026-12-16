import showcase from '../../../../shared/fixtures/mullai_showcase.json';
import { memberPayouts, totalOutstandingPaise } from '../domain/payouts';
import type {
  DashboardActivityItemDto,
  DashboardAllocationVersionDto,
  DashboardAnnouncementDto,
  DashboardDailyProgressPointDto,
  DashboardGroupDto,
  DashboardLedgerItemDto,
  DashboardMemberItemDto,
  DashboardOrderSummaryDto,
  DashboardProgressRowDto,
  DashboardProposalItemDto,
  LedgerLineDto,
  OrderLedgerDto,
  PayoutBatchDto,
} from './types';

/**
 * Offline demo data for the website. It is built from the fixture that also seeds the server
 * and that the phone app's seed is tested against, so all three show the same figures.
 */

const HOUR_MS = 3_600_000;
const DAY_MS = 24 * HOUR_MS;
const UNSIGNED_DEMO_HASH = 'demo:not-hashed';
export const COMPLETED_STATUSES: ReadonlySet<string> = new Set(['completed', 'delivered', 'paid']);

export interface DemoOrderState {
  summary: DashboardOrderSummaryDto;
  materials_paise: number;
  other_expenses_paise: number;
  notes: string;
  days_elapsed: number;
  completed_at: number | null;
  allocation_versions: DashboardAllocationVersionDto[];
  daily_progress: DashboardDailyProgressPointDto[];
  member_progress: DashboardProgressRowDto[];
  activity: DashboardActivityItemDto[];
}

export interface DemoLedgerState {
  item: DashboardLedgerItemDto;
  orderLedger: OrderLedgerDto;
}

export interface DemoDbState {
  group: DashboardGroupDto;
  members: DashboardMemberItemDto[];
  orders: DemoOrderState[];
  ledgers: DemoLedgerState[];
  announcements: DashboardAnnouncementDto[];
  proposals: DashboardProposalItemDto[];
  audit: DashboardActivityItemDto[];
  last_synced_at_ms: number;
}

type ShowcaseOrder = (typeof showcase.orders)[number];

function isoDate(ms: number): string {
  return new Date(ms).toISOString().slice(0, 10);
}

function nameOf(memberId: string): string {
  return showcase.members.find((m) => m.id === memberId)?.display_name ?? memberId;
}

/** Piece-rate ledger for an order's accepted units; null while no work is recorded. */
export function buildDemoLedger(
  order: DemoOrderState,
  batch: PayoutBatchDto | null,
  now: number,
): DemoLedgerState | null {
  const worked = order.member_progress.filter((row) => row.completed_units > 0);
  if (worked.length === 0) return null;
  const { summary } = order;
  const rate = summary.rate_paise_per_unit;
  const ledgerId = `led_${summary.id}`;
  const lines: LedgerLineDto[] = worked.map((row) => ({
    id: `${ledgerId}_${row.member_id}`,
    member_id: row.member_id,
    kind: 'member',
    units: row.completed_units,
    rate_paise: rate,
    amount_paise: row.completed_units * rate,
    explanation_ta: `${row.completed_units} × ₹${Math.trunc(rate / 100)}`,
    explanation_en: `${row.completed_units} units × ₹${Math.trunc(rate / 100)}`,
  }));
  const netPaise = lines.reduce((sum, l) => sum + l.amount_paise, 0);
  const poolPaise =
    summary.order_value_paise - order.materials_paise - order.other_expenses_paise;
  const settled = totalOutstandingPaise(memberPayouts(lines, batch?.txns ?? [])) === 0;
  const status = settled ? 'paid' : 'verified';
  const quorum = {
    allowed: true,
    effective_acks: worked.length,
    required_acks: Math.ceil(worked.length / 2),
    members_with_lines: worked.length,
    leader_approved: true,
    second_approver_approved: true,
    dispute_window_closed: true,
    open_disputes: 0,
    missing: [],
  };
  const common = {
    ledger_id: ledgerId,
    order_id: summary.id,
    status,
    verified: true,
    device_result_hash: UNSIGNED_DEMO_HASH,
    server_result_hash: UNSIGNED_DEMO_HASH,
    total_gross_paise: netPaise,
    total_net_paise: netPaise,
    residual_to_fund_paise: poolPaise - netPaise,
    quorum,
  };
  return {
    item: {
      ...common,
      product_name: summary.product_name,
      waterfall: {
        order_value_paise: summary.order_value_paise,
        materials_paise: order.materials_paise,
        other_expenses_paise: order.other_expenses_paise,
        group_fund_paise: 0,
        leader_stipend_paise: 0,
        pool_paise: poolPaise,
      },
      payout_batch: batch ? { ...batch, status: settled ? 'done' : 'partial' } : null,
    },
    orderLedger: {
      ...common,
      rule_version: 1,
      pool_paise: poolPaise,
      published_at: now,
      dispute_window_ends_at: null,
      lines,
      disputes: [],
      disclaimer: 'Simulated UPI — Sandbox mode (no real money moved).',
    },
  };
}

function seedBatch(orderId: string): PayoutBatchDto | null {
  const payouts = showcase.payouts.filter((p) => p.order_id === orderId);
  if (payouts.length === 0) return null;
  const ledgerId = `led_${orderId}`;
  return {
    batch_id: `pb_${ledgerId}`,
    ledger_id: ledgerId,
    status: 'partial',
    provider: 'SIMULATED_UPI',
    idempotency_key: `${ledgerId}:1`,
    txns: payouts.map((p) => ({
      id: `pt_${orderId}_${p.member_id}`,
      member_id: p.member_id,
      amount_paise: p.amount_paise,
      status: 'done',
      provider_ref: `SIM_UPI_${orderId}_${p.member_id.replace('mem_', '')}`.toUpperCase(),
      attempts: 1,
      last_error: null,
      receipt_spoken_at: null,
    })),
    disclaimer: 'Simulated — no real money moved.',
  };
}

function seedProgressRows(raw: ShowcaseOrder): DashboardProgressRowDto[] {
  const daysRemaining = Math.max(0, raw.deadline_in_days);
  return raw.allocations.map((line) => {
    const member = showcase.members.find((m) => m.id === line.member_id);
    const rate = Math.max(1, member?.daily_rate_units ?? 1);
    const done = showcase.progress
      .filter((p) => p.order_id === raw.id && p.member_id === line.member_id)
      .reduce((sum, p) => sum + p.units, 0);
    const remaining = Math.max(0, line.units - done);
    const eta = Math.ceil(remaining / rate);
    return {
      member_id: line.member_id,
      display_name: member?.display_name ?? line.member_id,
      display_name_ta: member?.display_name_ta ?? line.member_id,
      order_id: raw.id,
      product_name: raw.product_name,
      assigned_units: line.units,
      completed_units: done,
      daily_rate_units: rate,
      remaining_units: remaining,
      days_remaining: daysRemaining,
      eta_days: eta,
      risk: eta > daysRemaining ? 'behind' : 'on_track',
    };
  });
}

function seedDailyProgress(orderId: string, now: number): DashboardDailyProgressPointDto[] {
  const byDay = new Map<string, number>();
  for (const p of showcase.progress.filter((entry) => entry.order_id === orderId)) {
    const day = isoDate(now - p.hours_ago * HOUR_MS);
    byDay.set(day, (byDay.get(day) ?? 0) + p.units);
  }
  let cumulative = 0;
  return [...byDay.entries()]
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([work_date, daily_units]) => {
      cumulative += daily_units;
      return { work_date, daily_units, cumulative_units: cumulative };
    });
}

function seedOrder(raw: ShowcaseOrder, now: number): DemoOrderState {
  const rows = seedProgressRows(raw);
  const done = rows.reduce((sum, r) => sum + r.completed_units, 0);
  const createdAt = now - raw.created_days_ago * DAY_MS;
  return {
    summary: {
      id: raw.id,
      product_name: raw.product_name,
      product_name_ta: raw.product_name_ta,
      quantity: raw.quantity,
      completed_units: done,
      progress_pct: Math.min(100, Math.round((done * 100) / raw.quantity)),
      order_value_paise: raw.order_value_paise,
      rate_paise_per_unit: raw.rate_paise_per_unit,
      buyer_name: raw.buyer_name,
      deadline: isoDate(now + raw.deadline_in_days * DAY_MS),
      status: raw.status,
      created_at: createdAt,
    },
    materials_paise: raw.materials_paise,
    other_expenses_paise: raw.other_expenses_paise,
    notes: '',
    days_elapsed: raw.created_days_ago,
    completed_at: raw.completed_days_ago === null ? null : now - raw.completed_days_ago * DAY_MS,
    allocation_versions: [
      {
        version: 1,
        created_at: createdAt,
        approved_by_name: nameOf(showcase.group.leader_id),
        lines: raw.allocations.map((line) => ({
          member_id: line.member_id,
          member_name: nameOf(line.member_id),
          units: line.units,
          prev_units: null,
          delta: 0,
          reason_en: 'Leader allocation',
          reason_ta: 'தலைவர் ஒதுக்கீடு',
        })),
      },
    ],
    daily_progress: seedDailyProgress(raw.id, now),
    member_progress: rows,
    activity: [],
  };
}

function seedAudit(now: number): DashboardActivityItemDto[] {
  const entry = (
    id: string,
    at: number,
    actorId: string,
    action: string,
    entity: string,
    entityId: string,
    after: Record<string, unknown>,
  ): DashboardActivityItemDto => ({
    id,
    at,
    actor_profile_id: actorId,
    actor_name: nameOf(actorId),
    actor_kind: 'human',
    action,
    entity,
    entity_id: entityId,
    after_json: JSON.stringify(after),
  });
  const leader = showcase.group.leader_id;
  return [
    ...showcase.orders.map((o) =>
      entry(`aud_${o.id}`, now - o.created_days_ago * DAY_MS, leader, 'create_order', 'order', o.id, {
        product_name: o.product_name,
        quantity: o.quantity,
      }),
    ),
    ...showcase.progress.map((p, i) =>
      entry(`aud_prg_${i}`, now - p.hours_ago * HOUR_MS, p.member_id, 'record_progress', 'order', p.order_id, {
        member_id: p.member_id,
        units: p.units,
      }),
    ),
    ...showcase.payouts.map((p, i) =>
      entry(
        `aud_pay_${i}`,
        now - p.days_ago * DAY_MS,
        leader,
        'pay_member_simulated_upi',
        'payout_batch',
        `pb_led_${p.order_id}`,
        { member_id: p.member_id, amount_paise: p.amount_paise },
      ),
    ),
  ].sort((a, b) => b.at - a.at);
}

export function createSeedState(): DemoDbState {
  const now = Date.now();
  const orders = showcase.orders.map((raw) => seedOrder(raw, now));
  const ledgers = orders.flatMap((o) => buildDemoLedger(o, seedBatch(o.summary.id), now) ?? []);
  const allRows = orders.flatMap((o) => o.member_progress);
  return {
    group: {
      id: showcase.group.id,
      name: showcase.group.name,
      village: showcase.group.village,
      district: showcase.group.district,
      language: showcase.group.language,
      // The offline assistant answers inside the browser, so no cloud consent is involved.
      cloud_ai_consented: true,
    },
    members: showcase.members.map((m) => {
      const own = allRows.filter((r) => r.member_id === m.id);
      return {
        id: m.id,
        display_name: m.display_name,
        display_name_ta: m.display_name_ta,
        role: m.role,
        daily_rate_units: m.daily_rate_units,
        active: true,
        assigned_units: own.reduce((sum, r) => sum + r.assigned_units, 0),
        completed_units: own.reduce((sum, r) => sum + r.completed_units, 0),
        total_earned_paise: ledgers
          .flatMap((l) => l.orderLedger.lines)
          .filter((l) => l.member_id === m.id)
          .reduce((sum, l) => sum + l.amount_paise, 0),
        cloud_ai_consented: m.role === 'leader',
        last_seen_at: null,
      };
    }),
    orders,
    ledgers,
    announcements: showcase.announcements.map((a) => ({
      id: a.id,
      author_profile_id: showcase.group.leader_id,
      text_ta: a.text_ta,
      text_en: a.text_en,
      created_at: now - a.days_ago * DAY_MS,
    })),
    proposals: [],
    audit: seedAudit(now),
    last_synced_at_ms: now,
  };
}
