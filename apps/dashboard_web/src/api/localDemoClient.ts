import { formatPaiseInr } from '../domain/money';
import { memberPayouts } from '../domain/payouts';
import type { DashboardApiClient } from './client';
import {
  buildDemoLedger,
  COMPLETED_STATUSES,
  createSeedState,
  type DemoDbState,
  type DemoLedgerState,
  type DemoOrderState,
} from './demoSeed';
import {
  addInventoryItemToStore,
  adjustInventoryInStore,
  loadInventoryItems,
  resetInventoryStore,
} from './inventoryStore';
import type {
  AiAnnouncementDraftDto,
  AiChatResultDto,
  AuthTokensResultDto,
  CreateInventoryInput,
  CreateMemberInput,
  CreateOrderInput,
  DashboardActivityItemDto,
  DashboardAnnouncementDto,
  DashboardGroupDto,
  DashboardLedgersDto,
  DashboardMemberItemDto,
  DashboardOrderDetailDto,
  DashboardOrderSummaryDto,
  DashboardProgressRowDto,
  DashboardProposalItemDto,
  DashboardSummaryDto,
  InventoryItemDto,
  LedgerVerifyDto,
  OrderLedgerDto,
  OtpRequestResultDto,
  PayoutBatchDto,
  RecordProgressInput,
  UpdateAllocationInput,
  UpdateGroupInput,
  UpdateMemberInput,
  UpdateOrderInput,
  UpiApp,
  WorkflowKind,
  WorkflowRunResultDto,
} from './types';

const DEMO_STORAGE_KEY = 'kuralvi_leader_demo_v2';
const REVENUE_WINDOW_MS = 30 * 86_400_000;
const FIRST_ORDER_NUMBER = 101;

/** Same highest-plus-one numbering as the server and the phone. */
function nextOrderId(orders: readonly DemoOrderState[]): string {
  const numbers = orders.map((o) => Number(/^ORD-(\d+)$/.exec(o.summary.id)?.[1] ?? 0));
  const next = Math.max(FIRST_ORDER_NUMBER - 1, ...numbers) + 1;
  return `ORD-${String(next).padStart(4, '0')}`;
}

function payoutsOf(ledger: DemoLedgerState) {
  return memberPayouts(ledger.orderLedger.lines, ledger.item.payout_batch?.txns ?? []);
}

/** Recompute one order's ledger after its work or its payments changed. */
function withRefreshedLedger(state: DemoDbState, orderId: string): DemoDbState {
  const order = state.orders.find((o) => o.summary.id === orderId);
  if (!order) return state;
  const index = state.ledgers.findIndex((l) => l.item.order_id === orderId);
  const batch = index >= 0 ? state.ledgers[index].item.payout_batch : null;
  const next = buildDemoLedger(order, batch, Date.now());
  if (!next) return state;
  const ledgers =
    index >= 0
      ? state.ledgers.map((l, i) => (i === index ? next : l))
      : [next, ...state.ledgers];
  return { ...state, ledgers };
}

function loadDemoState(): DemoDbState {
  try {
    const raw = window.localStorage.getItem(DEMO_STORAGE_KEY);
    if (raw) {
      return JSON.parse(raw) as DemoDbState;
    }
  } catch {
    // Fall back to fresh seed
  }
  const seed = createSeedState();
  saveDemoState(seed);
  return seed;
}

function saveDemoState(state: DemoDbState): void {
  try {
    window.localStorage.setItem(DEMO_STORAGE_KEY, JSON.stringify(state));
  } catch {
    // Ignore storage quota issues
  }
}

export function resetLocalDemoState(): void {
  const seed = createSeedState();
  saveDemoState(seed);
  resetInventoryStore();
}

export class LocalDemoApiClient implements DashboardApiClient {
  private read(): DemoDbState {
    return loadDemoState();
  }

  private write(next: DemoDbState): void {
    next.last_synced_at_ms = Date.now();
    saveDemoState(next);
  }

  private pushAudit(
    state: DemoDbState,
    action: string,
    entity: string,
    entityId: string,
    after: Record<string, unknown>,
  ): void {
    state.audit.unshift({
      id: `aud_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 6)}`,
      at: Date.now(),
      actor_profile_id: 'mem_kavitha',
      actor_name: 'Kavitha',
      actor_kind: 'human',
      action,
      entity,
      entity_id: entityId,
      after_json: JSON.stringify(after),
    });
  }

  async requestOtp(phoneE164: string): Promise<OtpRequestResultDto> {
    return {
      status: 'sent',
      phone_e164: phoneE164,
      mode: 'Simulated',
      disclaimer: 'Simulated verification — SMS not sent',
      demo_otp: '123456',
      expires_in_seconds: 300,
    };
  }

  async verifyOtp(params: {
    phoneE164: string;
    otp: string;
    deviceId: string;
  }): Promise<AuthTokensResultDto> {
    return {
      access_token: 'local_leader_jwt',
      refresh_token: 'local_leader_refresh',
      token_type: 'Bearer',
      expires_in_seconds: 1800,
      profile_id: 'mem_kavitha',
      group_id: 'grp_mullai',
      role: 'leader',
      device_id: params.deviceId,
      mode: 'Local',
    };
  }

  async getSummary(): Promise<DashboardSummaryDto> {
    const state = this.read();
    const activeOrders = state.orders.filter(
      (o) => !COMPLETED_STATUSES.has(o.summary.status) && o.summary.status !== 'draft',
    );
    const totalQty = activeOrders.reduce((s, o) => s + o.summary.quantity, 0);
    const totalDone = activeOrders.reduce((s, o) => s + o.summary.completed_units, 0);
    const groupProgressPct = totalQty > 0 ? Math.min(100, Math.round((totalDone * 100) / totalQty)) : 0;

    let pendingPaise = 0;
    let totalEarningsMonthPaise = 0;
    for (const l of state.ledgers) {
      totalEarningsMonthPaise += l.item.total_net_paise;
      for (const p of payoutsOf(l).values()) pendingPaise += p.outstandingPaise;
    }
    const revenueMonthPaise = state.orders
      .filter((o) => o.completed_at !== null && o.completed_at >= Date.now() - REVENUE_WINDOW_MS)
      .reduce((sum, o) => sum + o.summary.order_value_paise, 0);

    const progressRows = activeOrders.flatMap((o) => o.member_progress);
    const pendingProposals = state.proposals.filter((p) => p.status === 'pending');

    return {
      group: state.group,
      kpis: {
        active_orders_count: activeOrders.length,
        group_progress_pct: groupProgressPct,
        total_earnings_month_paise: totalEarningsMonthPaise,
        pending_payments_paise: pendingPaise,
        revenue_month_paise: revenueMonthPaise,
      },
      production_progress: progressRows,
      recent_activity: state.audit.slice(0, 12),
      agent_inbox: pendingProposals,
      last_synced_at_ms: state.last_synced_at_ms,
      server_time_ms: Date.now(),
    };
  }

  async getOrders(): Promise<DashboardOrderSummaryDto[]> {
    const state = this.read();
    return state.orders.map((o) => ({ ...o.summary }));
  }

  async getOrderDetail(orderId: string): Promise<DashboardOrderDetailDto> {
    const state = this.read();
    const found = state.orders.find((o) => o.summary.id === orderId) ?? state.orders[0];
    const deadlineMs = Date.parse(`${found.summary.deadline}T00:00:00`);
    const daysRemaining = Number.isNaN(deadlineMs)
      ? 10
      : Math.max(0, Math.ceil((deadlineMs - Date.now()) / 86_400_000));
    return {
      order: { ...found.summary },
      materials_paise: found.materials_paise,
      other_expenses_paise: found.other_expenses_paise,
      days_elapsed: found.days_elapsed,
      days_remaining: daysRemaining,
      notes: found.notes,
      allocation_versions: found.allocation_versions,
      daily_progress: found.daily_progress,
      member_progress: found.member_progress,
      activity: found.activity,
    };
  }

  async createOrder(input: CreateOrderInput): Promise<DashboardOrderSummaryDto> {
    const state = this.read();
    const orderId = nextOrderId(state.orders);
    const productEn = input.product_name.trim();
    const productTa = input.product_name_ta?.trim() || productEn;
    const activeMembers = state.members.filter((m) => m.active);
    const shouldAllocate = input.auto_allocate ?? true;

    const summary: DashboardOrderSummaryDto = {
      id: orderId,
      product_name: productEn,
      product_name_ta: productTa,
      quantity: input.quantity,
      completed_units: 0,
      progress_pct: 0,
      order_value_paise: input.order_value_paise,
      rate_paise_per_unit: input.rate_paise_per_unit,
      buyer_name: input.buyer_name.trim(),
      deadline: input.deadline,
      status: shouldAllocate ? 'inProgress' : 'draft',
      created_at: Date.now(),
    };

    const allocMembers = activeMembers.slice(0, Math.min(5, activeMembers.length));
    const memberProgress: DashboardProgressRowDto[] = [];
    const allocLines = [];

    if (shouldAllocate && allocMembers.length > 0) {
      const weights = allocMembers.map((m) => Math.max(1, m.daily_rate_units));
      const sumW = weights.reduce((s, w) => s + w, 0);
      const shares = weights.map((w) => Math.floor((input.quantity * w) / sumW));
      let rem = input.quantity - shares.reduce((s, u) => s + u, 0);
      let idx = 0;
      while (rem > 0) {
        shares[idx % shares.length] += 1;
        rem -= 1;
        idx += 1;
      }
      for (let i = 0; i < allocMembers.length; i += 1) {
        const m = allocMembers[i];
        const units = shares[i];
        if (units <= 0) continue;
        allocLines.push({
          member_id: m.id,
          member_name: m.display_name,
          units,
          prev_units: null,
          delta: 0,
          reason_en: `Capacity share (${m.daily_rate_units}/day)`,
          reason_ta: `திறன் பங்கு (${m.daily_rate_units}/நாள்)`,
        });
        memberProgress.push({
          member_id: m.id,
          display_name: m.display_name,
          display_name_ta: m.display_name_ta,
          order_id: orderId,
          product_name: productEn,
          assigned_units: units,
          completed_units: 0,
          daily_rate_units: Math.max(1, m.daily_rate_units),
          remaining_units: units,
          days_remaining: 14,
          eta_days: Math.ceil(units / Math.max(1, m.daily_rate_units)),
          risk: 'on_track',
        });
      }
    }

    const detail: DemoOrderState = {
      summary,
      materials_paise: input.materials_paise ?? 0,
      other_expenses_paise: input.other_expenses_paise ?? 0,
      notes: input.notes ?? '',
      days_elapsed: 1,
      completed_at: null,
      allocation_versions:
        allocLines.length > 0
          ? [
              {
                version: 1,
                created_at: Date.now(),
                approved_by_name: 'Kavitha',
                lines: allocLines,
              },
            ]
          : [],
      daily_progress: [],
      member_progress: memberProgress,
      activity: [],
    };

    state.orders.unshift(detail);
    this.pushAudit(state, 'create_order', 'order', orderId, {
      product_name: productEn,
      quantity: input.quantity,
      buyer_name: summary.buyer_name,
    });
    this.write(state);
    return { ...summary };
  }

  async updateOrder(orderId: string, input: UpdateOrderInput): Promise<DashboardOrderSummaryDto> {
    const state = this.read();
    const target = state.orders.find((o) => o.summary.id === orderId);
    if (!target) throw new Error(`Order ${orderId} not found`);

    if (input.status !== undefined) {
      target.summary.status = input.status;
      if (COMPLETED_STATUSES.has(input.status)) target.completed_at ??= Date.now();
    }
    if (input.buyer_name !== undefined) target.summary.buyer_name = input.buyer_name.trim();
    if (input.deadline !== undefined) target.summary.deadline = input.deadline;
    if (input.notes !== undefined) target.notes = input.notes.trim();

    this.pushAudit(state, 'update_order', 'order', orderId, {
      status: target.summary.status,
      deadline: target.summary.deadline,
    });
    this.write(state);
    return { ...target.summary };
  }

  async updateOrderAllocation(
    orderId: string,
    input: UpdateAllocationInput,
  ): Promise<DashboardOrderDetailDto> {
    const state = this.read();
    const target = state.orders.find((o) => o.summary.id === orderId);
    if (!target) throw new Error(`Order ${orderId} not found`);

    const memberMap = new Map(state.members.map((m) => [m.id, m]));
    const prevVersion = target.allocation_versions[target.allocation_versions.length - 1];
    const prevMap = new Map((prevVersion?.lines ?? []).map((l) => [l.member_id, l.units]));
    const nextVer = (prevVersion?.version ?? 0) + 1;

    const existingProgMap = new Map(target.member_progress.map((p) => [p.member_id, p]));
    const newLines = input.lines
      .filter((l) => l.units > 0)
      .map((l) => {
        const mem = memberMap.get(l.member_id);
        const prev = prevMap.has(l.member_id) ? (prevMap.get(l.member_id) ?? 0) : null;
        return {
          member_id: l.member_id,
          member_name: mem?.display_name ?? l.member_id,
          units: l.units,
          prev_units: nextVer > 1 ? prev : null,
          delta: nextVer > 1 ? l.units - (prev ?? 0) : 0,
          reason_en: l.reason_en ?? 'Leader allocation',
          reason_ta: l.reason_ta ?? 'தலைவர் ஒதுக்கீடு',
        };
      });

    target.allocation_versions.push({
      version: nextVer,
      created_at: Date.now(),
      approved_by_name: 'Kavitha',
      lines: newLines,
    });

    target.member_progress = newLines.map((ln) => {
      const mem = memberMap.get(ln.member_id);
      const prevRow = existingProgMap.get(ln.member_id);
      const done = prevRow?.completed_units ?? 0;
      const rate = Math.max(1, mem?.daily_rate_units ?? 2);
      const rem = Math.max(0, ln.units - done);
      const daysLeft = prevRow?.days_remaining ?? 10;
      const eta = Math.ceil(rem / rate);
      return {
        member_id: ln.member_id,
        display_name: mem?.display_name ?? ln.member_name,
        display_name_ta: mem?.display_name_ta ?? ln.member_name,
        order_id: orderId,
        product_name: target.summary.product_name,
        assigned_units: ln.units,
        completed_units: done,
        daily_rate_units: rate,
        remaining_units: rem,
        days_remaining: daysLeft,
        eta_days: eta,
        risk: eta > daysLeft ? 'behind' : 'on_track',
      };
    });

    this.pushAudit(state, 'update_allocation', 'order', orderId, {
      version: nextVer,
      members: newLines.length,
    });
    this.write(state);
    return this.getOrderDetail(orderId);
  }

  async recordProgress(
    orderId: string,
    input: RecordProgressInput,
  ): Promise<DashboardOrderDetailDto> {
    const state = this.read();
    const target = state.orders.find((o) => o.summary.id === orderId);
    if (!target) throw new Error(`Order ${orderId} not found`);

    const mem = state.members.find((m) => m.id === input.member_id);
    const workDate = input.work_date || new Date().toISOString().slice(0, 10);

    let row = target.member_progress.find((r) => r.member_id === input.member_id);
    if (!row && mem) {
      row = {
        member_id: mem.id,
        display_name: mem.display_name,
        display_name_ta: mem.display_name_ta,
        order_id: orderId,
        product_name: target.summary.product_name,
        assigned_units: input.units,
        completed_units: 0,
        daily_rate_units: mem.daily_rate_units,
        remaining_units: input.units,
        days_remaining: 10,
        eta_days: 5,
        risk: 'on_track',
      };
      target.member_progress.push(row);
    }
    if (row) {
      row.completed_units += input.units;
      row.remaining_units = Math.max(0, row.assigned_units - row.completed_units);
      row.eta_days = Math.ceil(row.remaining_units / Math.max(1, row.daily_rate_units));
      row.risk = row.eta_days > row.days_remaining ? 'behind' : 'on_track';
    }

    target.summary.completed_units += input.units;
    target.summary.progress_pct =
      target.summary.quantity > 0
        ? Math.min(100, Math.round((target.summary.completed_units * 100) / target.summary.quantity))
        : 0;
    if (target.summary.status === 'draft') {
      target.summary.status = 'inProgress';
    }
    if (
      target.summary.completed_units >= target.summary.quantity &&
      !COMPLETED_STATUSES.has(target.summary.status)
    ) {
      target.summary.status = 'completed';
      target.completed_at = Date.now();
    }

    const lastCum = target.daily_progress[target.daily_progress.length - 1]?.cumulative_units ?? 0;
    const existingPt = target.daily_progress.find((d) => d.work_date === workDate);
    if (existingPt) {
      existingPt.daily_units += input.units;
      existingPt.cumulative_units += input.units;
    } else {
      target.daily_progress.push({
        work_date: workDate,
        daily_units: input.units,
        cumulative_units: lastCum + input.units,
      });
    }

    if (mem) {
      mem.completed_units += input.units;
      mem.total_earned_paise += input.units * target.summary.rate_paise_per_unit;
    }

    this.pushAudit(state, 'record_progress', 'order', orderId, {
      member: mem?.display_name ?? input.member_id,
      units: input.units,
    });
    this.write(withRefreshedLedger(state, orderId));
    return this.getOrderDetail(orderId);
  }

  async getMembers(): Promise<DashboardMemberItemDto[]> {
    return this.read().members.map((m) => ({ ...m }));
  }

  async createMember(input: CreateMemberInput): Promise<DashboardMemberItemDto> {
    const state = this.read();
    const nameEn = input.display_name.trim();
    const nameTa = input.display_name_ta?.trim() || nameEn;
    const next: DashboardMemberItemDto = {
      id: `mem_${Date.now().toString(36)}`,
      display_name: nameEn,
      display_name_ta: nameTa,
      role: input.role ?? 'member',
      daily_rate_units: input.daily_rate_units ?? 2,
      active: true,
      assigned_units: 0,
      completed_units: 0,
      total_earned_paise: 0,
      cloud_ai_consented: input.cloud_ai_consented ?? false,
      last_seen_at: Date.now(),
    };
    state.members.push(next);
    this.pushAudit(state, 'add_member', 'member', next.id, {
      display_name: nameEn,
      role: next.role,
    });
    this.write(state);
    return { ...next };
  }

  async updateMember(
    memberId: string,
    input: UpdateMemberInput,
  ): Promise<DashboardMemberItemDto> {
    const state = this.read();
    const m = state.members.find((row) => row.id === memberId);
    if (!m) throw new Error(`Member ${memberId} not found`);

    if (input.display_name !== undefined) m.display_name = input.display_name.trim();
    if (input.display_name_ta !== undefined) m.display_name_ta = input.display_name_ta.trim();
    if (input.role !== undefined) m.role = input.role;
    if (input.daily_rate_units !== undefined) m.daily_rate_units = input.daily_rate_units;
    if (input.active !== undefined) m.active = input.active;
    if (input.cloud_ai_consented !== undefined) m.cloud_ai_consented = input.cloud_ai_consented;

    this.pushAudit(state, 'update_member', 'member', memberId, {
      display_name: m.display_name,
      active: m.active,
      daily_rate_units: m.daily_rate_units,
    });
    this.write(state);
    return { ...m };
  }

  async getLedgers(): Promise<DashboardLedgersDto> {
    const state = this.read();
    return {
      items: state.ledgers.map((l) => l.item),
      disclaimer: 'Simulated UPI — Sandbox mode (no real money moved).',
    };
  }

  async getOrderLedger(orderId: string): Promise<OrderLedgerDto> {
    const state = this.read();
    const match = state.ledgers.find((l) => l.item.order_id === orderId);
    if (!match) throw new Error(`No ledger for ${orderId} yet`);
    return match.orderLedger;
  }

  async verifyLedger(ledgerId: string): Promise<LedgerVerifyDto> {
    const state = this.read();
    const match = state.ledgers.find((l) => l.item.ledger_id === ledgerId) ?? state.ledgers[0];
    match.item.verified = true;
    match.item.status = 'verified';
    match.item.server_result_hash = match.item.device_result_hash;
    match.orderLedger.verified = true;
    this.pushAudit(state, 'verify_ledger', 'ledger', ledgerId, { verified: true });
    this.write(state);
    return {
      ledger_id: match.item.ledger_id,
      order_id: match.item.order_id,
      verified: true,
      status: match.item.status,
      rule_version: match.orderLedger.rule_version,
      pool_paise: match.item.waterfall.pool_paise,
      total_gross_paise: match.item.total_gross_paise,
      total_net_paise: match.item.total_net_paise,
      residual_to_fund_paise: match.item.residual_to_fund_paise,
      device_result_hash: match.item.device_result_hash,
      server_result_hash: match.item.device_result_hash,
    };
  }

  async releasePayout(ledgerId: string, idempotencyKey = 'demo_release'): Promise<PayoutBatchDto> {
    return this.payMemberUpi({ ledgerId, upiApp: 'GPay', idempotencyKey });
  }

  async payMemberUpi(params: {
    ledgerId: string;
    memberId?: string;
    upiApp: UpiApp;
    idempotencyKey?: string;
  }): Promise<PayoutBatchDto> {
    const state = this.read();
    const match =
      state.ledgers.find((l) => l.item.ledger_id === params.ledgerId) ?? state.ledgers[0];

    if (!match.item.payout_batch) {
      match.item.payout_batch = {
        batch_id: `pb_${match.item.ledger_id}`,
        ledger_id: match.item.ledger_id,
        status: 'partial',
        provider: `SIMULATED_${params.upiApp.toUpperCase()}`,
        idempotency_key: params.idempotencyKey ?? `${match.item.ledger_id}:1`,
        txns: [],
        disclaimer: 'Simulated — no real money moved.',
      };
    }

    const batch = match.item.payout_batch;
    const owed = [...payoutsOf(match).values()].filter(
      (p) =>
        p.outstandingPaise > 0 &&
        (params.memberId === undefined || p.memberId === params.memberId),
    );
    for (const { memberId, outstandingPaise } of owed) {
      batch.txns.push({
        id: `pt_${Date.now().toString(36)}_${batch.txns.length}_${memberId}`,
        member_id: memberId,
        amount_paise: outstandingPaise,
        status: 'done',
        provider_ref: `SIM_${params.upiApp.toUpperCase()}_${Math.floor(10000000 + Math.random() * 89999999)}`,
        attempts: 1,
        last_error: null,
        receipt_spoken_at: null,
      });
    }
    batch.provider = `SIMULATED_${params.upiApp.toUpperCase()}`;

    this.pushAudit(state, 'pay_member_simulated_upi', 'payout_batch', batch.batch_id, {
      member_id: params.memberId ?? 'all_pending',
      upi_app: params.upiApp,
    });
    const next = withRefreshedLedger(state, match.item.order_id);
    this.write(next);
    const saved = next.ledgers.find((l) => l.item.ledger_id === match.item.ledger_id);
    return { ...(saved?.item.payout_batch ?? batch) };
  }

  async getAuditLog(): Promise<DashboardActivityItemDto[]> {
    return [...this.read().audit];
  }

  async getAnnouncements(): Promise<DashboardAnnouncementDto[]> {
    return [...this.read().announcements];
  }

  async createAnnouncement(params: {
    textTa: string;
    textEn: string;
  }): Promise<DashboardAnnouncementDto> {
    const state = this.read();
    const next: DashboardAnnouncementDto = {
      id: `ann_${Date.now().toString(36)}`,
      author_profile_id: 'mem_kavitha',
      text_ta: params.textTa,
      text_en: params.textEn,
      created_at: Date.now(),
    };
    state.announcements.unshift(next);
    this.pushAudit(state, 'publish_announcement', 'announcement', next.id, {
      text_en: params.textEn,
    });
    this.write(state);
    return next;
  }

  async decideProposal(
    proposalId: string,
    decision: 'approved' | 'dismissed',
  ): Promise<DashboardProposalItemDto> {
    const state = this.read();
    const prop = state.proposals.find((p) => p.id === proposalId);
    if (!prop) throw new Error(`Proposal ${proposalId} not found`);
    const wasPending = prop.status === 'pending';
    prop.status = decision;
    if (wasPending && decision === 'approved') {
      const payload = (prop as DashboardProposalItemDto & { payload?: Record<string, unknown> }).payload;
      if (payload?.announcement && typeof payload.announcement === 'object') {
        const ann = payload.announcement as { text_ta?: string; text_en?: string };
        state.announcements.unshift({
          id: `ann_${Date.now().toString(36)}`,
          author_profile_id: 'mem_kavitha',
          text_ta: ann.text_ta || ann.text_en || prop.reason_ta,
          text_en: ann.text_en || ann.text_ta || prop.reason_en,
          created_at: Date.now(),
        });
      }
      if (prop.kind === 'workflow_smart_order' && payload?.order && typeof payload.order === 'object') {
        const ord = payload.order as {
          product_name: string;
          product_name_ta: string;
          buyer_name: string;
          quantity: number;
          order_value_paise: number;
          rate_paise_per_unit: number;
          materials_paise: number;
          other_expenses_paise: number;
          deadline: string;
        };
        this.write(state);
        await this.createOrder({
          product_name: ord.product_name,
          product_name_ta: ord.product_name_ta,
          buyer_name: ord.buyer_name,
          quantity: ord.quantity,
          order_value_paise: ord.order_value_paise,
          rate_paise_per_unit: ord.rate_paise_per_unit,
          materials_paise: ord.materials_paise,
          other_expenses_paise: ord.other_expenses_paise,
          deadline: ord.deadline,
          auto_allocate: true,
        });
        return { ...prop };
      }
      if (prop.kind === 'workflow_payout_prep') {
        for (const l of state.ledgers) {
          l.item.verified = true;
          l.item.status = 'verified';
        }
      }
      if (prop.kind === 'workflow_order_closeout' && prop.order_id) {
        const ord = state.orders.find((o) => o.summary.id === prop.order_id);
        if (ord) ord.summary.status = 'completed';
      }
    }
    this.pushAudit(state, `proposal_${decision}`, 'proposal', proposalId, { decision });
    this.write(state);
    return { ...prop };
  }

  async runWorkflow(params: {
    workflow: WorkflowKind;
    orderId?: string;
    instruction?: string;
    inventoryItems?: InventoryItemDto[];
  }): Promise<WorkflowRunResultDto> {
    const state = this.read();
    const now = Date.now();
    const propId = `prp_local_${now.toString(36)}`;
    const activeOrder =
      state.orders.find((o) => o.summary.id === params.orderId) ??
      state.orders.find((o) => !COMPLETED_STATUSES.has(o.summary.status)) ??
      state.orders[0];

    if (params.workflow === 'voice_batch_progress') {
      const text = (params.instruction || '').trim() || 'Meena 6, Revathi 5, Jaya 4';
      const entries = state.members
        .slice(0, 3)
        .map((m, idx) => ({ member_id: m.id, name: m.display_name.split(' ')[0], units: 6 - idx }));
      const totalUnits = entries.reduce((s, e) => s + e.units, 0);
      state.proposals.unshift({
        id: propId,
        order_id: activeOrder?.summary.id ?? 'group',
        kind: 'workflow_batch_progress',
        status: 'pending',
        reason_en: `Log +${totalUnits} units for ${entries.length} members`,
        reason_ta: `${entries.length} உறுப்பினர்களுக்கு +${totalUnits} யூனிட்கள் பதிவு`,
        created_at: now,
        payload: { entries, transcript: text },
      } as DashboardProposalItemDto);
      this.write(state);
      return {
        workflow: 'voice_batch_progress',
        title_en: 'Batch Progress Ready to Log',
        title_ta: 'மொத்த பணி பதிவு தயார்',
        summary_en: `Parsed +${totalUnits} units across ${entries.length} members.`,
        summary_ta: `${entries.length} உறுப்பினர்களுக்கு +${totalUnits} யூனிட்கள் பதிவு செய்யத் தயார்.`,
        steps: [
          {
            agent: 'Batch Speech Parser',
            label_en: `Parsed ${entries.length} entries`,
            label_ta: `${entries.length} பதிவுகள் பிரித்தெடுக்கப்பட்டன`,
            detail_en: entries.map((e) => `${e.name}: +${e.units}`).join(', '),
            detail_ta: entries.map((e) => `${e.name}: +${e.units}`).join(', '),
            status: 'ready',
          },
        ],
        proposal_id: propId,
        proposal_kind: 'workflow_batch_progress',
        action_label_en: `Approve & Log ${entries.length} Progress Entries`,
        action_label_ta: `ஏற்று ${entries.length} பதிவுகளைச் சேமி`,
        preview: { entries },
        clicks_saved: entries.length * 3,
        provider: 'offline-local',
        latency_ms: 0,
      };
    }

    if (params.workflow === 'weekly_report') {
      const { kpis } = await this.getSummary();
      const csvLines = [
        'member_id,member_name,earned_inr',
        ...state.members.map((m) => `${m.id},"${m.display_name}",${Math.trunc(m.total_earned_paise / 100)}`),
      ].join('\n');
      const summaryEn = `Weekly Federation Report (LokOS Sandbox): ${state.orders.length} orders, earnings ${formatPaiseInr(kpis.total_earnings_month_paise)}.`;
      const summaryTa = `வாராந்திர அறிக்கை (LokOS Sandbox): ${state.orders.length} ஆர்டர்கள், ஊதியம் ${formatPaiseInr(kpis.total_earnings_month_paise)}.`;
      state.proposals.unshift({
        id: propId,
        order_id: activeOrder?.summary.id ?? 'group',
        kind: 'workflow_weekly_report',
        status: 'pending',
        reason_en: summaryEn,
        reason_ta: summaryTa,
        created_at: now,
        payload: { announcement: { text_en: summaryEn, text_ta: summaryTa } },
      } as DashboardProposalItemDto);
      this.write(state);
      return {
        workflow: 'weekly_report',
        title_en: 'Weekly Federation Report Ready (LokOS Sandbox)',
        title_ta: 'வாராந்திர கூட்டமைப்பு அறிக்கை தயார் (LokOS Sandbox)',
        summary_en: summaryEn,
        summary_ta: summaryTa,
        steps: [
          {
            agent: 'Federation Data Compiler',
            label_en: `Compiled ${state.orders.length} orders`,
            label_ta: `${state.orders.length} ஆர்டர்கள் தொகுக்கப்பட்டன`,
            detail_en: summaryEn,
            detail_ta: summaryTa,
            status: 'ready',
          },
        ],
        proposal_id: propId,
        proposal_kind: 'workflow_weekly_report',
        action_label_en: 'Approve: Archive Report & Share Summary',
        action_label_ta: 'ஏற்கவும்: அறிக்கையைப் பதிவு செய்',
        preview: {
          csv: csvLines,
          filename: 'kuralvi_federation_report.csv',
          announcement: { text_en: summaryEn, text_ta: summaryTa },
        },
        clicks_saved: 10,
        provider: 'offline-local',
        latency_ms: 0,
      };
    }

    if (params.workflow === 'inventory_restock') {
      const items = params.inventoryItems ?? loadInventoryItems();
      const low = items
        .filter((it) => it.quantity <= it.reorder_level)
        .map((it) => ({
          id: it.id,
          name: it.name,
          order_qty: Math.max(20, it.reorder_level * 2 - it.quantity),
          unit: it.unit,
          estimated_cost_paise: Math.max(20, it.reorder_level * 2 - it.quantity) * it.unit_cost_paise,
        }));
      const announcement = {
        text_en: `Inventory restock planned for ${low.length} low-stock SKU(s).`,
        text_ta: `${low.length} குறைந்த சரக்கு பொருட்களை நிரப்பத் திட்டம் தயார்.`,
      };
      state.proposals.unshift({
        id: propId,
        order_id: activeOrder?.summary.id ?? 'group',
        kind: 'workflow_inventory_restock',
        status: 'pending',
        reason_en: announcement.text_en,
        reason_ta: announcement.text_ta,
        created_at: now,
        payload: { restock_items: low, announcement },
      } as DashboardProposalItemDto);
      this.write(state);
      return {
        workflow: 'inventory_restock',
        title_en: 'Inventory Restock Plan Ready',
        title_ta: 'சரக்கு நிரப்புதல் தயார்',
        summary_en: announcement.text_en,
        summary_ta: announcement.text_ta,
        steps: [
          {
            agent: 'BOM & Stock Auditor',
            label_en: `Audited ${items.length} materials`,
            label_ta: `${items.length} மூலப்பொருட்கள் சரிபார்க்கப்பட்டன`,
            detail_en: `${low.length} item(s) at or below reorder threshold.`,
            detail_ta: `${low.length} பொருட்கள் குறைந்த நிலையில் உள்ளன.`,
            status: low.length > 0 ? 'warning' : 'done',
          },
        ],
        proposal_id: low.length > 0 ? propId : null,
        proposal_kind: 'workflow_inventory_restock',
        action_label_en: 'Approve: Restock Inventory & Notify',
        action_label_ta: 'ஏற்கவும்: சரக்கு நிரப்பி அறிவி',
        preview: { restock_items: low, announcement },
        clicks_saved: 7,
        provider: 'offline-local',
        latency_ms: 0,
      };
    }

    if (params.workflow === 'order_closeout' || params.workflow === 'buyer_quote_guard' || params.workflow === 'quorum_chaser') {
      const kind =
        params.workflow === 'order_closeout'
          ? 'workflow_order_closeout'
          : params.workflow === 'buyer_quote_guard'
            ? 'workflow_buyer_quote'
            : 'announcement';
      const titleEn =
        params.workflow === 'order_closeout'
          ? 'Order Closeout Plan Ready'
          : params.workflow === 'buyer_quote_guard'
            ? 'Margin Audit: OK (Sandbox Quote)'
            : 'Quorum Chaser Ready';
      const summaryEn =
        params.workflow === 'order_closeout'
          ? `Ready to close out ${activeOrder?.summary.product_name ?? 'active order'}, verify final ledger, and notify the group.`
          : params.workflow === 'buyer_quote_guard'
            ? `Audited ${activeOrder?.summary.product_name ?? 'active order'} margin and prepared a Sandbox counter-quote.`
            : 'Checked payout quorum (Leader + Selvi + member acks) and prepared a bilingual reminder.';
      const announcement = { text_en: summaryEn, text_ta: summaryEn };
      state.proposals.unshift({
        id: propId,
        order_id: activeOrder?.summary.id ?? 'group',
        kind,
        status: 'pending',
        reason_en: summaryEn,
        reason_ta: summaryEn,
        created_at: now,
        payload: { announcement },
      } as DashboardProposalItemDto);
      this.write(state);
      return {
        workflow: params.workflow,
        title_en: titleEn,
        title_ta: titleEn,
        summary_en: summaryEn,
        summary_ta: summaryEn,
        steps: [
          {
            agent: 'Kuralvi Agent',
            label_en: titleEn,
            label_ta: titleEn,
            detail_en: summaryEn,
            detail_ta: summaryEn,
            status: 'ready',
          },
        ],
        proposal_id: propId,
        proposal_kind: kind,
        action_label_en: 'Approve & Execute',
        action_label_ta: 'ஏற்று செயல்படுத்து',
        preview: { announcement },
        clicks_saved: 6,
        provider: 'offline-local',
        latency_ms: 0,
      };
    }

    if (params.workflow === 'smart_order') {
      const text = (params.instruction || '').trim() || '300 Jute Shopping Bags for Madras Crafts in 15 days at 120 rupees each';
      const qtyMatch = text.match(/\b(\d{2,5})\b/);
      const quantity = qtyMatch ? Math.max(20, Number(qtyMatch[1])) : 300;
      const orderValuePaise = quantity * 12000;
      const ratePaise = 7800;
      const materialsPaise = Math.trunc((orderValuePaise * 24) / 100);
      const deadline = new Date(now + 15 * 86400000).toISOString().slice(0, 10);
      const orderPayload = {
        product_name: 'Handcrafted Jute Bags',
        product_name_ta: 'சணல் பைகள்',
        buyer_name: 'Madras Crafts Partner',
        quantity,
        order_value_paise: orderValuePaise,
        rate_paise_per_unit: ratePaise,
        materials_paise: materialsPaise,
        other_expenses_paise: Math.trunc((orderValuePaise * 4) / 100),
        deadline,
      };
      const announcement = {
        text_en: `New order created: ${quantity} ${orderPayload.product_name} due ${deadline}. Check My Work for your fair allocation.`,
        text_ta: `புதிய ஆர்டர்: ${quantity} ${orderPayload.product_name_ta} (${deadline}). உங்கள் ஒதுக்கீட்டைச் சரிபார்க்கவும்.`,
      };
      state.proposals.unshift({
        id: propId,
        order_id: null,
        kind: 'workflow_smart_order',
        status: 'pending',
        reason_en: `Create & auto-allocate ${quantity} ${orderPayload.product_name}`,
        reason_ta: `${quantity} ${orderPayload.product_name_ta} உருவாக்கம்`,
        created_at: now,
        payload: { order: orderPayload, announcement },
      } as DashboardProposalItemDto);
      this.write(state);
      return {
        workflow: 'smart_order',
        title_en: 'Smart Order Plan Ready',
        title_ta: 'புதிய ஆர்டர் திட்டம் தயார்',
        summary_en: `Costed ${quantity} × ${orderPayload.product_name} (${formatPaiseInr(orderValuePaise)}, margin OK) and split across ${state.members.length} members.`,
        summary_ta: `${quantity} ${orderPayload.product_name_ta} (${formatPaiseInr(orderValuePaise)}) — ${state.members.length} உறுப்பினர்களுக்குப் பகிரத் தயார்.`,
        steps: [
          {
            agent: 'Order Intake Extractor',
            label_en: 'Extracted order details',
            label_ta: 'ஆர்டர் விவரங்கள் பிரித்தெடுக்கப்பட்டன',
            detail_en: `${quantity} units · ${formatPaiseInr(orderValuePaise)} · Due ${deadline}`,
            detail_ta: `${quantity} யூனிட்கள் · ${formatPaiseInr(orderValuePaise)}`,
            status: 'done',
          },
          {
            agent: 'BOM Costing Guard',
            label_en: 'Deterministic costing: OK',
            label_ta: 'செலவு சரிபார்ப்பு: OK',
            detail_en: `Member rate ${formatPaiseInr(ratePaise)}/unit · Materials ${formatPaiseInr(materialsPaise)}`,
            detail_ta: `கூலி ${formatPaiseInr(ratePaise)}/யூனிட்`,
            status: 'done',
          },
        ],
        proposal_id: propId,
        proposal_kind: 'workflow_smart_order',
        action_label_en: 'Approve: Create Order, Allocate & Notify',
        action_label_ta: 'ஏற்கவும்: உருவாக்கு, பகிர் & அறிவி',
        preview: { order: orderPayload, costing: { status: 'OK' }, announcement },
        clicks_saved: 12,
        provider: 'offline-local',
        latency_ms: 0,
      };
    }

    if (params.workflow === 'payout_prep') {
      const { kpis } = await this.getSummary();
      const announcement = {
        text_en: `Payout audit ready: ${formatPaiseInr(kpis.pending_payments_paise)} pending. Please review My Earnings before Simulated UPI payout.`,
        text_ta: `ஊதிய சரிபார்ப்பு தயார்: ${formatPaiseInr(kpis.pending_payments_paise)} நிலுவையில் உள்ளது.`,
      };
      state.proposals.unshift({
        id: propId,
        order_id: activeOrder?.summary.id ?? null,
        kind: 'workflow_payout_prep',
        status: 'pending',
        reason_en: 'Verify ledgers & notify members',
        reason_ta: 'பேரேடுகளை சரிபார்த்து அறிவிக்கவும்',
        created_at: now,
        payload: { announcement },
      } as DashboardProposalItemDto);
      this.write(state);
      return {
        workflow: 'payout_prep',
        title_en: 'Payout Audit & Verification Ready',
        title_ta: 'ஊதிய தணிக்கை தயார்',
        summary_en: `Reconciled ${state.ledgers.length} ledger(s). ${formatPaiseInr(kpis.pending_payments_paise)} pending across members.`,
        summary_ta: `${state.ledgers.length} பேரேடுகள் சரிபார்க்கப்பட்டன. நிலுவை ${formatPaiseInr(kpis.pending_payments_paise)}.`,
        steps: [
          {
            agent: 'Ledger Reconciler',
            label_en: `Audited ${state.ledgers.length} ledger(s)`,
            label_ta: `${state.ledgers.length} பேரேடுகள் சரிபார்க்கப்பட்டன`,
            detail_en: `Pending payout total: ${formatPaiseInr(kpis.pending_payments_paise)} (Simulated UPI).`,
            detail_ta: `நிலுவை ஊதியம்: ${formatPaiseInr(kpis.pending_payments_paise)}.`,
            status: 'ready',
          },
        ],
        proposal_id: propId,
        proposal_kind: 'workflow_payout_prep',
        action_label_en: 'Approve: Verify Ledgers & Notify Group',
        action_label_ta: 'ஏற்கவும்: சரிபார் & அறிவி',
        preview: { total_unpaid_paise: kpis.pending_payments_paise, announcement },
        clicks_saved: 6,
        provider: 'offline-local',
        latency_ms: 0,
      };
    }

    const announcement =
      params.workflow === 'deadline_rescue'
        ? {
            text_en: `Deadline rescue update for ${activeOrder?.summary.product_name ?? 'active order'}: sharing pending units so we finish on time.`,
            text_ta: `${activeOrder?.summary.product_name_ta ?? 'ஆர்டர்'} காலக்கெடு புதுப்பிப்பு: நிலுவை பணிகள் பகிரப்படுகின்றன.`,
          }
        : {
            text_en: `Daily check-in for ${activeOrder?.summary.product_name ?? 'active order'}: please log today's units before 6 PM.`,
            text_ta: `${activeOrder?.summary.product_name_ta ?? 'ஆர்டர்'} தினசரி நினைவூட்டல்: மாலை 6 மணிக்குள் இன்றைய வேலையைப் பதிவு செய்யவும்.`,
          };

    state.proposals.unshift({
      id: propId,
      order_id: activeOrder?.summary.id ?? null,
      kind: params.workflow === 'deadline_rescue' ? 'workflow_deadline_rescue' : 'announcement',
      status: 'pending',
      reason_en: announcement.text_en,
      reason_ta: announcement.text_ta,
      created_at: now,
      payload: { announcement },
    } as DashboardProposalItemDto);
    this.write(state);
    return {
      workflow: params.workflow,
      title_en: params.workflow === 'deadline_rescue' ? 'Deadline Rescue Ready' : 'Morning Briefing & Check-in Ready',
      title_ta: params.workflow === 'deadline_rescue' ? 'காலக்கெடு மீட்பு தயார்' : 'தினசரி நினைவூட்டல் தயார்',
      summary_en: announcement.text_en,
      summary_ta: announcement.text_ta,
      steps: [
        {
          agent: params.workflow === 'deadline_rescue' ? 'Rebalance Optimizer' : 'Attendance Scanner',
          label_en: 'Scanned active group orders',
          label_ta: 'செயலில் உள்ள ஆர்டர்கள் சரிபார்க்கப்பட்டன',
          detail_en: announcement.text_en,
          detail_ta: announcement.text_ta,
          status: 'ready',
        },
      ],
      proposal_id: propId,
      proposal_kind: params.workflow === 'deadline_rescue' ? 'workflow_deadline_rescue' : 'announcement',
      action_label_en:
        params.workflow === 'deadline_rescue'
          ? 'Approve: Rebalance & Notify Group'
          : 'Approve & Broadcast Check-in',
      action_label_ta: 'ஏற்று செயல்படுத்து',
      preview: { announcement },
      clicks_saved: params.workflow === 'deadline_rescue' ? 8 : 6,
      provider: 'offline-local',
      latency_ms: 0,
    };
  }

  async updateGroup(input: UpdateGroupInput): Promise<DashboardGroupDto> {
    const state = this.read();
    if (input.name !== undefined) state.group.name = input.name.trim();
    if (input.village !== undefined) state.group.village = input.village.trim();
    if (input.district !== undefined) state.group.district = input.district.trim();
    if (input.language !== undefined) state.group.language = input.language.trim();
    this.pushAudit(state, 'update_group', 'group', state.group.id, {
      name: state.group.name,
      village: state.group.village,
    });
    this.write(state);
    return { ...state.group };
  }

  async aiChat(params: { message: string }): Promise<AiChatResultDto> {
    const state = this.read();
    const ord = state.orders[0];
    const done = ord?.summary.completed_units ?? 0;
    const qty = ord?.summary.quantity ?? 0;
    const q = params.message.toLowerCase();

    if (q.includes('earning') || q.includes('month') || q.includes('revenue')) {
      const { kpis } = await this.getSummary();
      const earned = formatPaiseInr(kpis.total_earnings_month_paise);
      const pending = formatPaiseInr(kpis.pending_payments_paise);
      return {
        answer_ta: `உறுப்பினர் ஊதியம் மொத்தம் ${earned}. இதில் ${pending} இன்னும் வழங்கப்பட வேண்டும்.`,
        answer_en: `Members have earned ${earned} in total, with ${pending} still pending via Simulated UPI.`,
        citations: state.ledgers.map((l) => l.item.order_id),
        suggest_plan: null,
        proposal_id: null,
        provider: 'offline-demo',
        latency_ms: 0,
      };
    }

    if (q.includes('plan') || q.includes('deadline') || q.includes('reassign')) {
      const behind = state.orders
        .filter((o) => !COMPLETED_STATUSES.has(o.summary.status))
        .flatMap((o) => o.member_progress)
        .filter((row) => row.risk === 'behind');
      const names = behind.map((row) => `${row.display_name} (${row.remaining_units})`).join(', ');
      const namesTa = behind.map((row) => `${row.display_name_ta} (${row.remaining_units})`).join(', ');
      return {
        answer_ta: names ? `பின்தங்கியவர்கள், மீதமுள்ள யூனிட்கள்: ${namesTa}.` : 'அனைவரும் திட்டப்படி உள்ளனர்.',
        answer_en: names
          ? `Behind schedule, with units left: ${names}. Change the allocation on the order page.`
          : 'Everyone is on pace for the deadline.',
        citations: [...new Set(behind.map((row) => row.order_id))],
        suggest_plan: null,
        proposal_id: null,
        provider: 'offline-demo',
        latency_ms: 0,
      };
    }

    return {
      answer_ta: `${ord?.summary.id ?? ''} ஆர்டரில் ${done}/${qty} யூனிட்கள் முடிந்துள்ளன.`,
      answer_en: `${ord?.summary.product_name ?? 'Current order'} (${ord?.summary.id ?? ''}) is at ${done} / ${qty} units (${ord?.summary.progress_pct ?? 0}%).`,
      citations: ord ? [ord.summary.id] : [],
      suggest_plan: null,
      proposal_id: null,
      provider: 'offline-demo',
      latency_ms: 0,
    };
  }

  async draftAnnouncement(params: { topic: string }): Promise<AiAnnouncementDraftDto> {
    const clean = params.topic.trim();
    return {
      text_ta: `${clean} குறித்து: உறுப்பினர்கள் அனைவரும் தயவுசெய்து தங்கள் பணியைச் சரிபார்க்கவும்.`,
      text_en: `Update on ${clean}: All members please review your schedule and report today's progress before 6 PM.`,
      provider: 'groq',
      latency_ms: 140,
    };
  }

  async getInventory(): Promise<InventoryItemDto[]> {
    return loadInventoryItems();
  }

  async createInventoryItem(input: CreateInventoryInput): Promise<InventoryItemDto> {
    const state = this.read();
    const created = addInventoryItemToStore(input);
    this.pushAudit(state, 'add_inventory', 'inventory', created.id, {
      name: created.name,
      quantity: created.quantity,
    });
    this.write(state);
    return created;
  }

  async adjustInventoryItem(
    itemId: string,
    delta: number,
    note?: string,
  ): Promise<InventoryItemDto> {
    const state = this.read();
    const updated = adjustInventoryInStore(itemId, delta);
    this.pushAudit(state, 'adjust_inventory', 'inventory', itemId, {
      delta,
      new_quantity: updated.quantity,
      ...(note ? { note } : {}),
    });
    this.write(state);
    return updated;
  }
}
