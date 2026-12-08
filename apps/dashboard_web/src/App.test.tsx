import { QueryClientProvider } from '@tanstack/react-query';
import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it } from 'vitest';
import demoWorld from '../../../shared/fixtures/demo_world.json';
import { AppRoutes } from './App';
import { createAppQueryClient } from './api/queryClient';
import type { DashboardApiClient } from './api/client';
import {
  ApiError,
  type AiAnnouncementDraftDto,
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
  DashboardProposalItemDto,
  DashboardSummaryDto,
  InventoryItemDto,
  LedgerVerifyDto,
  OrderLedgerDto,
  OtpRequestResultDto,
  PayoutBatchDto,
  RecordProgressInput,
  UpdateGroupInput,
  UpdateMemberInput,
  UpdateOrderInput,
  UpiApp,
} from './api/types';
import { AppProvider, type WebAuthSession } from './context/AppContext';

function loadDemoMembersCount(): number {
  return demoWorld.members.length;
}

class FakeDashboardApiClient implements DashboardApiClient {
  summaryCalls = 0;
  cloudAiConsented = true;
  ledgerVerified = false;
  quorumAllowed = false;
  releasedBatch: PayoutBatchDto | null = null;
  providerToReturn: 'lyzr' | 'groq' | 'static' = 'lyzr';

  group: DashboardGroupDto = {
    id: 'grp_mullai',
    name: 'Mullai SHG',
    village: 'Vellalur',
    district: 'Coimbatore',
    language: 'ta',
    cloud_ai_consented: true,
  };

  orders: DashboardOrderSummaryDto[] = [
    {
      id: 'ord_mullai_001',
      product_name: 'Canvas Shopping Bag',
      product_name_ta: 'துணிப் பை',
      quantity: 500,
      completed_units: 340,
      progress_pct: 68,
      order_value_paise: 5000000,
      rate_paise_per_unit: 7000,
      buyer_name: 'Coimbatore Co-op',
      deadline: '2026-12-20',
      status: 'inProgress',
      created_at: 1700000000000,
    },
  ];

  members: DashboardMemberItemDto[] = [
    {
      id: 'mem_kavitha',
      display_name: 'Kavitha',
      display_name_ta: 'கவிதா',
      role: 'leader',
      daily_rate_units: 2,
      active: true,
      assigned_units: 40,
      completed_units: 30,
      total_earned_paise: 210000,
      cloud_ai_consented: true,
      last_seen_at: 1700000005000,
    },
    {
      id: 'mem_meena',
      display_name: 'Meena',
      display_name_ta: 'மீனா',
      role: 'member',
      daily_rate_units: 4,
      active: true,
      assigned_units: 60,
      completed_units: 60,
      total_earned_paise: 420000,
      cloud_ai_consented: true,
      last_seen_at: 1700000005000,
    },
  ];

  inventory: InventoryItemDto[] = [
    {
      id: 'inv_1',
      name: 'Jute Fabric',
      name_ta: 'சணல் துணி',
      category: 'Fabric',
      quantity: 200,
      unit: 'meters',
      reorder_level: 100,
      unit_cost_paise: 8500,
      supplier: 'Erode Loom Co-op',
      updated_at: 1700000000000,
    },
  ];

  proposals: DashboardProposalItemDto[] = [
    {
      id: 'prop_1',
      order_id: 'ord_mullai_001',
      kind: 'reassignment',
      status: 'pending',
      reason_ta: 'ஜெயா பின்தங்கியுள்ளார்',
      reason_en: 'Jaya is behind schedule (+12u to Lakshmi)',
      created_at: 1700000000000,
    },
  ];

  constructor(
    private readonly demoMembersCount: number,
    private readonly behindMemberName: string,
  ) {}

  async requestOtp(phoneE164: string): Promise<OtpRequestResultDto> {
    return {
      status: 'sent',
      phone_e164: phoneE164,
      mode: 'Simulated',
      disclaimer: 'Simulated OTP — SMS not sent',
      demo_otp: '123456',
      expires_in_seconds: 300,
    };
  }

  async verifyOtp(params: {
    phoneE164: string;
    otp: string;
    deviceId: string;
  }): Promise<AuthTokensResultDto> {
    const isNonLeader = params.phoneE164.endsWith('1014');
    return {
      access_token: 'jwt_test',
      refresh_token: 'ref_test',
      token_type: 'Bearer',
      expires_in_seconds: 900,
      profile_id: isNonLeader ? 'mem_selvi' : 'mem_kavitha',
      group_id: 'grp_mullai',
      role: isNonLeader ? 'operator' : 'leader',
      device_id: params.deviceId,
      mode: 'Simulated',
    };
  }

  async getSummary(): Promise<DashboardSummaryDto> {
    this.summaryCalls += 1;
    const rows = Array.from({ length: this.demoMembersCount }, (_, i) => ({
      member_id: i === 3 ? 'mem_jaya' : `mem_${i}`,
      display_name: i === 3 ? this.behindMemberName : `Member ${i}`,
      display_name_ta: i === 3 ? 'ஜெயா' : `உறுப்பினர் ${i}`,
      order_id: 'ord_mullai_001',
      product_name: 'Canvas Shopping Bag',
      assigned_units: 40,
      completed_units: i === 3 ? 10 : 28,
      daily_rate_units: 2,
      remaining_units: i === 3 ? 30 : 12,
      days_remaining: 12,
      eta_days: i === 3 ? 24 : 5,
      risk: i === 3 ? 'behind' : 'on_track',
    }));

    return {
      group: { ...this.group, cloud_ai_consented: this.cloudAiConsented },
      kpis: {
        active_orders_count: this.orders.length,
        group_progress_pct: 68,
        total_earnings_month_paise: 3500000,
        pending_payments_paise: 840000,
      },
      production_progress: rows,
      recent_activity: [
        {
          id: 'aud_1',
          at: 1700000000000,
          actor_profile_id: 'mem_kavitha',
          actor_name: 'Kavitha',
          actor_kind: 'human',
          action: 'approve_allocation',
          entity: 'order',
          entity_id: 'ord_mullai_001',
          after_json: '{"version":1}',
        },
      ],
      agent_inbox: this.proposals.filter((p) => p.status === 'pending'),
      last_synced_at_ms: 1700000005000,
      server_time_ms: 1700000010000,
    };
  }

  async getOrders(): Promise<DashboardOrderSummaryDto[]> {
    return [...this.orders];
  }

  async getOrderDetail(orderId: string): Promise<DashboardOrderDetailDto> {
    const order = this.orders.find((o) => o.id === orderId) ?? this.orders[0];
    return {
      order,
      materials_paise: 1200000,
      other_expenses_paise: 300000,
      days_elapsed: 8,
      days_remaining: 12,
      notes: 'Use double stitching on handles.',
      allocation_versions: [
        {
          version: 1,
          created_at: 1700000000000,
          approved_by_name: 'Kavitha',
          lines: [
            {
              member_id: 'mem_jaya',
              member_name: 'Jaya',
              units: 40,
              prev_units: null,
              delta: 0,
              reason_en: 'Baseline capacity',
              reason_ta: 'அடிப்படைத் திறன்',
            },
          ],
        },
        {
          version: 2,
          created_at: 1700000100000,
          approved_by_name: 'Kavitha',
          lines: [
            {
              member_id: 'mem_jaya',
              member_name: 'Jaya',
              units: 28,
              prev_units: 40,
              delta: -12,
              reason_en: 'Reassigned to meet deadline',
              reason_ta: 'மறு ஒதுக்கீடு',
            },
          ],
        },
      ],
      daily_progress: [
        { work_date: '2026-12-01', daily_units: 120, cumulative_units: 120 },
        { work_date: '2026-12-08', daily_units: 220, cumulative_units: 340 },
      ],
      member_progress: [
        {
          member_id: 'mem_jaya',
          display_name: 'Jaya',
          display_name_ta: 'ஜெயா',
          order_id: order.id,
          product_name: order.product_name,
          assigned_units: 40,
          completed_units: 10,
          daily_rate_units: 2,
          remaining_units: 30,
          days_remaining: 12,
          eta_days: 24,
          risk: 'behind',
        },
      ],
      activity: [],
    };
  }

  async createOrder(input: CreateOrderInput): Promise<DashboardOrderSummaryDto> {
    const next: DashboardOrderSummaryDto = {
      id: `ORD-0${109 + this.orders.length}`,
      product_name: input.product_name,
      product_name_ta: input.product_name_ta ?? input.product_name,
      quantity: input.quantity,
      completed_units: 0,
      progress_pct: 0,
      order_value_paise: input.order_value_paise,
      rate_paise_per_unit: input.rate_paise_per_unit,
      buyer_name: input.buyer_name,
      deadline: input.deadline,
      status: input.auto_allocate ? 'inProgress' : 'draft',
      created_at: Date.now(),
    };
    this.orders.unshift(next);
    return next;
  }

  async updateOrder(orderId: string, input: UpdateOrderInput): Promise<DashboardOrderSummaryDto> {
    const o = this.orders.find((row) => row.id === orderId) ?? this.orders[0];
    if (input.status) o.status = input.status;
    if (input.buyer_name) o.buyer_name = input.buyer_name;
    if (input.deadline) o.deadline = input.deadline;
    return o;
  }

  async updateOrderAllocation(orderId: string): Promise<DashboardOrderDetailDto> {
    return this.getOrderDetail(orderId);
  }

  async recordProgress(orderId: string, input: RecordProgressInput): Promise<DashboardOrderDetailDto> {
    const o = this.orders.find((row) => row.id === orderId);
    if (o) {
      o.completed_units += input.units;
      o.progress_pct = Math.min(100, Math.round((o.completed_units * 100) / o.quantity));
    }
    return this.getOrderDetail(orderId);
  }

  async getMembers(): Promise<DashboardMemberItemDto[]> {
    return [...this.members];
  }

  async createMember(input: CreateMemberInput): Promise<DashboardMemberItemDto> {
    const created: DashboardMemberItemDto = {
      id: `mem_${this.members.length + 1}`,
      display_name: input.display_name,
      display_name_ta: input.display_name_ta ?? input.display_name,
      role: input.role ?? 'member',
      daily_rate_units: input.daily_rate_units ?? 2,
      active: true,
      assigned_units: 0,
      completed_units: 0,
      total_earned_paise: 0,
      cloud_ai_consented: input.cloud_ai_consented ?? false,
      last_seen_at: Date.now(),
    };
    this.members.push(created);
    return created;
  }

  async updateMember(memberId: string, input: UpdateMemberInput): Promise<DashboardMemberItemDto> {
    const m = this.members.find((row) => row.id === memberId) ?? this.members[0];
    if (input.display_name) m.display_name = input.display_name;
    if (input.daily_rate_units) m.daily_rate_units = input.daily_rate_units;
    if (input.active !== undefined) m.active = input.active;
    return m;
  }

  async getLedgers(): Promise<DashboardLedgersDto> {
    return {
      disclaimer: 'Simulated — no real money moved.',
      items: [
        {
          ledger_id: 'led_1',
          order_id: 'ord_mullai_001',
          product_name: 'Canvas Shopping Bag',
          status: this.ledgerVerified ? 'verified' : 'published',
          verified: this.ledgerVerified,
          device_result_hash: 'sha256:aaa111',
          server_result_hash: this.ledgerVerified ? 'sha256:aaa111' : null,
          waterfall: {
            order_value_paise: 5000000,
            materials_paise: 1200000,
            other_expenses_paise: 300000,
            group_fund_paise: 0,
            leader_stipend_paise: 0,
            pool_paise: 3500000,
          },
          total_gross_paise: 3500000,
          total_net_paise: 3500000,
          residual_to_fund_paise: 0,
          quorum: {
            allowed: this.quorumAllowed && this.ledgerVerified,
            effective_acks: this.quorumAllowed ? 8 : 5,
            required_acks: 8,
            members_with_lines: 15,
            leader_approved: true,
            second_approver_approved: this.quorumAllowed,
            dispute_window_closed: this.quorumAllowed,
            open_disputes: 0,
            missing:
              this.quorumAllowed && this.ledgerVerified
                ? []
                : ['second_approver', 'member_acks: 5/8'],
          },
          payout_batch: this.releasedBatch,
        },
      ],
    };
  }

  async getOrderLedger(): Promise<OrderLedgerDto> {
    return {
      ledger_id: 'led_1',
      order_id: 'ord_mullai_001',
      status: 'published',
      rule_version: 1,
      verified: true,
      pool_paise: 3500000,
      total_gross_paise: 3500000,
      total_net_paise: 3500000,
      residual_to_fund_paise: 0,
      device_result_hash: 'sha256:aaa111',
      server_result_hash: 'sha256:aaa111',
      published_at: 1700000000000,
      dispute_window_ends_at: null,
      lines: [
        {
          id: 'll_1',
          member_id: 'mem_meena',
          kind: 'earning',
          units: 60,
          rate_paise: 7000,
          amount_paise: 420000,
          explanation_ta: '60 பைகள் × ₹70',
          explanation_en: '60 bags × ₹70',
        },
      ],
      disputes: [],
      quorum: null,
      disclaimer: 'Simulated — no real money moved.',
    };
  }

  async verifyLedger(ledgerId: string): Promise<LedgerVerifyDto> {
    this.ledgerVerified = true;
    return {
      ledger_id: ledgerId,
      order_id: 'ord_mullai_001',
      verified: true,
      status: 'verified',
      rule_version: 1,
      pool_paise: 3500000,
      total_gross_paise: 3500000,
      total_net_paise: 3500000,
      residual_to_fund_paise: 0,
      device_result_hash: 'sha256:aaa111',
      server_result_hash: 'sha256:aaa111',
    };
  }

  async releasePayout(ledgerId: string, idempotencyKey = 'idem_1'): Promise<PayoutBatchDto> {
    const batch: PayoutBatchDto = {
      batch_id: 'pb_sim_1',
      ledger_id: ledgerId,
      status: 'done',
      provider: 'SIMULATED_UPI',
      idempotency_key: idempotencyKey,
      disclaimer: 'Simulated — no real money moved.',
      txns: [
        {
          id: 'pt_1',
          member_id: 'mem_meena',
          amount_paise: 840000,
          status: 'done',
          provider_ref: 'SIM_UPI_9988',
          attempts: 1,
          last_error: null,
          receipt_spoken_at: null,
        },
      ],
    };
    this.releasedBatch = batch;
    return batch;
  }

  async payMemberUpi(params: {
    ledgerId: string;
    memberId?: string;
    upiApp: UpiApp;
  }): Promise<PayoutBatchDto> {
    const batch: PayoutBatchDto = {
      batch_id: 'pb_upi_1',
      ledger_id: params.ledgerId,
      status: 'done',
      provider: `SIMULATED_${params.upiApp.toUpperCase()}`,
      idempotency_key: 'idem_upi',
      disclaimer: 'Simulated — no real money moved.',
      txns: [
        {
          id: 'pt_upi_1',
          member_id: params.memberId ?? 'mem_meena',
          amount_paise: 420000,
          status: 'done',
          provider_ref: `SIM_${params.upiApp.toUpperCase()}_441122`,
          attempts: 1,
          last_error: null,
          receipt_spoken_at: null,
        },
      ],
    };
    this.releasedBatch = batch;
    return batch;
  }

  async getAuditLog(): Promise<DashboardActivityItemDto[]> {
    return [
      {
        id: 'aud_1',
        at: 1700000000000,
        actor_profile_id: 'mem_kavitha',
        actor_name: 'Kavitha',
        actor_kind: 'human',
        action: 'approve_allocation',
        entity: 'order',
        entity_id: 'ord_mullai_001',
        after_json: '{"version":1}',
      },
    ];
  }

  async getAnnouncements(): Promise<DashboardAnnouncementDto[]> {
    return [];
  }

  async createAnnouncement(params: {
    textTa: string;
    textEn: string;
  }): Promise<DashboardAnnouncementDto> {
    return {
      id: 'ann_1',
      author_profile_id: 'mem_kavitha',
      text_ta: params.textTa,
      text_en: params.textEn,
      created_at: 1700000000000,
    };
  }

  async decideProposal(
    proposalId: string,
    decision: 'approved' | 'dismissed',
  ): Promise<DashboardProposalItemDto> {
    const prop = this.proposals.find((p) => p.id === proposalId) ?? this.proposals[0];
    prop.status = decision;
    return prop;
  }

  async updateGroup(input: UpdateGroupInput): Promise<DashboardGroupDto> {
    this.group = { ...this.group, ...input };
    return this.group;
  }

  async aiChat(): Promise<AiChatResultDto> {
    return {
      answer_ta: '340 / 500 பைகள் முடிந்துள்ளது.',
      answer_en: '340 of 500 bags finished; reassign 12 units from Jaya.',
      citations: ['ord_mullai_001'],
      suggest_plan: { order_id: 'ord_mullai_001' },
      proposal_id: 'prop_ai_99',
      provider: this.providerToReturn,
      latency_ms: 210,
    };
  }

  async draftAnnouncement(params: { topic: string }): Promise<AiAnnouncementDraftDto> {
    return {
      text_ta: `${params.topic} அறிவிப்பு`,
      text_en: `Announcement: ${params.topic}`,
      provider: 'groq',
      latency_ms: 120,
    };
  }

  async getInventory(): Promise<InventoryItemDto[]> {
    return [...this.inventory];
  }

  async createInventoryItem(input: CreateInventoryInput): Promise<InventoryItemDto> {
    const created: InventoryItemDto = {
      id: `inv_${this.inventory.length + 1}`,
      name: input.name,
      name_ta: input.name_ta ?? input.name,
      category: input.category,
      quantity: input.quantity,
      unit: input.unit,
      reorder_level: input.reorder_level,
      unit_cost_paise: input.unit_cost_paise,
      supplier: input.supplier,
      updated_at: Date.now(),
    };
    this.inventory.unshift(created);
    return created;
  }

  async adjustInventoryItem(itemId: string, delta: number): Promise<InventoryItemDto> {
    const item = this.inventory.find((i) => i.id === itemId) ?? this.inventory[0];
    item.quantity = Math.max(0, item.quantity + delta);
    return item;
  }
}

function renderTestApp(options: {
  apiClient?: DashboardApiClient;
  initialRoute?: string;
  initialSession?: WebAuthSession | null;
  pollingIntervalMs?: number;
}) {
  const queryClient = createAppQueryClient();
  return render(
    <QueryClientProvider client={queryClient}>
      <AppProvider
        apiClient={options.apiClient}
        initialSession={options.initialSession ?? null}
        pollingIntervalMs={options.pollingIntervalMs ?? 60000}
      >
        <MemoryRouter initialEntries={[options.initialRoute ?? '/login']}>
          <AppRoutes />
        </MemoryRouter>
      </AppProvider>
    </QueryClientProvider>,
  );
}

describe('Kuralvi Leader Web Dashboard', () => {
  beforeEach(() => {
    window.sessionStorage.clear();
    window.localStorage.clear();
  });

  it('Full Group Leader desktop flow: login, polling, AI rail, create order, members, UPI pay, inventory, reports, audit, settings', async () => {
    const user = userEvent.setup();
    const demoMembersCount = loadDemoMembersCount();
    const fakeApi = new FakeDashboardApiClient(demoMembersCount, 'Jaya');

    renderTestApp({
      apiClient: fakeApi,
      initialRoute: '/login',
      pollingIntervalMs: 120,
    });

    // Leader Username & Password Login with faded placeholder credentials & no Demo labels
    expect(screen.queryByText(/demo/i)).not.toBeInTheDocument();
    const userField = screen.getByTestId('w01-username-field');
    const passField = screen.getByTestId('w01-password-field');
    expect(userField).toHaveAttribute('placeholder', 'kavitha@mullai.shg');
    expect(passField).toHaveAttribute('placeholder', 'kuralvi@123');
    await user.type(userField, 'kavitha@mullai.shg');
    await user.type(passField, 'kuralvi@123');
    await user.click(screen.getByTestId('w01-verify-btn'));

    // Home KPIs, 15-member seed parity (68%, Jaya), and auto-polling
    await waitFor(() => {
      expect(screen.getByText('68%')).toBeInTheDocument();
    });
    expect(screen.queryByText(/demo/i)).not.toBeInTheDocument();
    expect(screen.getAllByText('Jaya').length).toBeGreaterThanOrEqual(1);
    expect(screen.getByText('15 assignments')).toBeInTheDocument();
    await waitFor(
      () => {
        expect(fakeApi.summaryCalls).toBeGreaterThanOrEqual(2);
      },
      { timeout: 1500 },
    );

    // AI Coordinator drawer
    await user.click(screen.getByTestId('w09-fab-toggle'));
    await user.click(screen.getByText('Suggest a plan to meet the deadline.'));
    await waitFor(() => {
      expect(screen.getByTestId('w09-provider-footer')).toHaveTextContent('Kuralvi AI - Lyzr');
    });
    await user.click(screen.getByRole('button', { name: /Send to leader's phone for approval/i }));
    expect(screen.getByText("Sent to leader's phone")).toBeInTheDocument();

    fakeApi.providerToReturn = 'groq';
    await user.click(screen.getByText('How is our current order progressing?'));
    await waitFor(() => {
      expect(screen.getByTestId('w09-provider-footer')).toHaveTextContent('Groq (fallback)');
    });

    // Clients & Orders -> Create new order + Order detail
    await user.click(screen.getByRole('button', { name: 'Close AI Coordinator' }));
    await user.click(screen.getByRole('link', { name: /Clients & Orders/i }));
    await waitFor(() => {
      expect(screen.getAllByText('Canvas Shopping Bag').length).toBeGreaterThanOrEqual(1);
    });
    await user.click(screen.getByTestId('w03-create-order-btn'));
    await user.type(screen.getByTestId('w03-order-product'), 'Jute Gift Totes');
    await user.type(screen.getByTestId('w03-order-buyer'), 'Madurai Craft House');
    await user.click(screen.getByTestId('w03-submit-order-btn'));
    await waitFor(() => {
      expect(screen.getAllByText('Jute Gift Totes').length).toBeGreaterThanOrEqual(1);
    });

    // Select seeded Canvas Shopping Bag & open full order detail
    await user.click(screen.getByText('ord_mullai_001'));
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Open full order' })).toBeInTheDocument();
    });
    await user.click(screen.getByRole('button', { name: 'Open full order' }));
    await waitFor(() => {
      expect(screen.getByRole('tab', { name: 'Allocation' })).toBeInTheDocument();
    });
    await user.click(screen.getByRole('tab', { name: 'Allocation' }));
    expect(screen.getByText('-12')).toBeInTheDocument();
    await user.click(screen.getByRole('tab', { name: 'Progress' }));
    expect(screen.getByText(/Completed \(Green\) vs Forecast \(Amber\) vs Target \(Red\)/i)).toBeInTheDocument();

    // Members -> Add member & no phone numbers in table
    await user.click(screen.getByRole('link', { name: /Members & Work/i }));
    await waitFor(() => {
      expect(screen.getByRole('heading', { name: 'Members & Work' })).toBeInTheDocument();
    });
    expect(screen.queryByText(/\+919000/)).not.toBeInTheDocument();
    await user.click(screen.getByTestId('w05-add-member-btn'));
    await user.type(screen.getByTestId('w05-member-name'), 'Kalpana');
    await user.click(screen.getByTestId('w05-submit-member-btn'));
    await waitFor(() => {
      expect(screen.getAllByText('Kalpana').length).toBeGreaterThanOrEqual(1);
    });

    // Payments & Ledger -> Verify & Pay via UPI drawer
    await user.click(screen.getByRole('link', { name: /Payments & Ledger/i }));
    await waitFor(() => {
      expect(screen.getByTestId('w06-verification-badge')).toHaveTextContent('Unverified / Mismatch');
    });
    await user.click(screen.getByTestId('w06-verify-btn'));
    await waitFor(() => {
      expect(screen.getByTestId('w06-verification-badge')).toHaveTextContent('Verified ✓');
    });
    await user.click(screen.getByTestId('w06-pay-member-mem_meena'));
    expect(screen.getByTestId('w06-upi-drawer')).toBeInTheDocument();
    await user.click(screen.getByTestId('w06-confirm-upi-pay-btn'));
    await waitFor(() => {
      expect(screen.getByTestId('w06-upi-success-card')).toBeInTheDocument();
    });

    // Approvals -> quorum & release
    fakeApi.quorumAllowed = true;
    await user.click(screen.getByRole('link', { name: /Approvals/i }));
    await waitFor(() => {
      expect(screen.getByRole('button', { name: /Release Payout \(Simulated UPI\)/i })).toBeEnabled();
    });
    await user.click(screen.getByRole('button', { name: /Release Payout \(Simulated UPI\)/i }));
    await waitFor(() => {
      expect(screen.getByText('SIM_UPI_9988')).toBeInTheDocument();
    });

    // Inventory -> Add material
    await user.click(screen.getByRole('link', { name: /Inventory/i }));
    await waitFor(() => {
      expect(screen.getByRole('heading', { name: 'Inventory' })).toBeInTheDocument();
    });
    expect(screen.getByText('Jute Fabric')).toBeInTheDocument();

    // Analytics & Reports
    await user.click(screen.getByRole('link', { name: /Analytics & Reports/i }));
    await waitFor(() => {
      expect(screen.getByTestId('w08-csv-preview')).toHaveTextContent('ord_mullai_001,Canvas Shopping Bag');
    });

    // Activity Log
    await user.click(screen.getByRole('link', { name: /Activity log/i }));
    await waitFor(() => {
      expect(screen.getByText('approve_allocation')).toBeInTheDocument();
    });

    // Settings Disclosures
    await user.click(screen.getByRole('link', { name: /Settings/i }));
    expect(screen.getByText(/Groq Cloud LLM & Whisper STT/i)).toBeInTheDocument();
    expect(screen.getByText(/Lyzr Studio Web Coordinator/i)).toBeInTheDocument();
    expect(screen.getByText(/LokOS Integration/i)).toBeInTheDocument();
  });

  it('Enforces Leader-only access, bilingual EN <-> தமிழ் toggle, and offline W09 disable', async () => {
    const user = userEvent.setup();
    const fakeApi = new FakeDashboardApiClient(2, 'Jaya');

    // Non-leader session is redirected away to /login
    renderTestApp({
      apiClient: fakeApi,
      initialRoute: '/finance',
      initialSession: {
        accessToken: 'tok_op',
        profileId: 'mem_selvi',
        groupId: 'grp_mullai',
        role: 'operator',
        displayName: 'Selvi (Operator)',
      },
    });

    await waitFor(() => {
      expect(screen.getByTestId('w01-verify-btn')).toBeInTheDocument();
    });
    expect(screen.queryByText(/demo/i)).not.toBeInTheDocument();

    // Non-leader username is rejected
    await user.type(screen.getByTestId('w01-username-field'), 'selvi@mullai.shg');
    await user.type(screen.getByTestId('w01-password-field'), 'kuralvi@123');
    await user.click(screen.getByTestId('w01-verify-btn'));
    await waitFor(() => {
      expect(screen.getByText(/Group Leader only/i)).toBeInTheDocument();
    });

    // Wrong password is rejected
    await user.clear(screen.getByTestId('w01-username-field'));
    await user.clear(screen.getByTestId('w01-password-field'));
    await user.type(screen.getByTestId('w01-username-field'), 'kavitha@mullai.shg');
    await user.type(screen.getByTestId('w01-password-field'), 'wrongpass');
    await user.click(screen.getByTestId('w01-verify-btn'));
    await waitFor(() => {
      expect(screen.getByText(/Invalid username or password/i)).toBeInTheDocument();
    });

    // Sign in as Group Leader
    await user.clear(screen.getByTestId('w01-password-field'));
    await user.type(screen.getByTestId('w01-password-field'), 'kuralvi@123');
    await user.click(screen.getByTestId('w01-verify-btn'));
    await waitFor(() => {
      expect(screen.getByRole('heading', { name: /Vanakkam/ })).toBeInTheDocument();
    });

    // Toggle EN <-> தமிழ்
    await user.click(screen.getByRole('button', { name: 'தமிழ்' }));
    expect(screen.getByRole('heading', { name: /வணக்கம்/ })).toBeInTheDocument();

    // Toggle offline in Settings -> disables W09 AI Coordinator
    await user.click(screen.getByRole('link', { name: /அமைப்புகள்/i }));
    await user.click(screen.getByTestId('w11-online-toggle'));
    await user.click(screen.getByTestId('w09-fab-toggle'));
    await waitFor(() => {
      expect(screen.getByTestId('w09-disabled-banner')).toBeInTheDocument();
    });
    expect(screen.getByTestId('w09-input-field')).toBeDisabled();
  });

  it('Automatically signs into local workspace when backend is offline', async () => {
    const user = userEvent.setup();
    const offlineApi = new FakeDashboardApiClient(2, 'Jaya');
    offlineApi.verifyOtp = async () => {
      throw new ApiError({
        code: 'NETWORK_ERROR',
        message: 'Network request failed',
        messageTa: 'Network error',
        statusCode: 0,
        retryable: true,
      });
    };

    renderTestApp({ apiClient: offlineApi, initialRoute: '/login' });

    await user.type(screen.getByTestId('w01-username-field'), 'kavitha@mullai.shg');
    await user.type(screen.getByTestId('w01-password-field'), 'kuralvi@123');
    await user.click(screen.getByTestId('w01-verify-btn'));

    await waitFor(() => {
      expect(screen.getByRole('heading', { name: /Vanakkam, Kavitha!/i })).toBeInTheDocument();
    });
    expect(screen.queryByText(/demo/i)).not.toBeInTheDocument();
  });
});
