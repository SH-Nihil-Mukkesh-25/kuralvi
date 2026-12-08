import demoWorld from '../../../../shared/fixtures/demo_world.json';
import type { DashboardApiClient } from './client';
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
  DashboardAllocationVersionDto,
  DashboardAnnouncementDto,
  DashboardDailyProgressPointDto,
  DashboardGroupDto,
  DashboardLedgerItemDto,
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
  PayoutTxnDto,
  RecordProgressInput,
  UpdateAllocationInput,
  UpdateGroupInput,
  UpdateMemberInput,
  UpdateOrderInput,
  UpiApp,
} from './types';

const DEMO_STORAGE_KEY = 'kuralvi_leader_demo_v1';

interface DemoOrderState {
  summary: DashboardOrderSummaryDto;
  materials_paise: number;
  other_expenses_paise: number;
  notes: string;
  days_elapsed: number;
  allocation_versions: DashboardAllocationVersionDto[];
  daily_progress: DashboardDailyProgressPointDto[];
  member_progress: DashboardProgressRowDto[];
  activity: DashboardActivityItemDto[];
}

interface DemoLedgerState {
  item: DashboardLedgerItemDto;
  orderLedger: OrderLedgerDto;
}

interface DemoDbState {
  group: DashboardGroupDto;
  members: DashboardMemberItemDto[];
  orders: DemoOrderState[];
  ledgers: DemoLedgerState[];
  announcements: DashboardAnnouncementDto[];
  proposals: DashboardProposalItemDto[];
  audit: DashboardActivityItemDto[];
  last_synced_at_ms: number;
}

function isoDaysFromNow(days: number): string {
  const d = new Date(Date.now() + days * 86_400_000);
  return d.toISOString().slice(0, 10);
}

function createSeedState(): DemoDbState {
  const now = Date.now();
  const group: DashboardGroupDto = {
    id: demoWorld.group.id,
    name: 'Mullai SHG',
    village: demoWorld.group.village,
    district: demoWorld.group.district,
    language: 'en',
    cloud_ai_consented: true,
  };

  const members: DashboardMemberItemDto[] = demoWorld.members.map((m, idx) => ({
    id: m.id,
    display_name: m.display_name,
    display_name_ta: m.display_name_ta,
    role: m.role,
    daily_rate_units: m.daily_rate_units,
    active: true,
    assigned_units: idx < 5 ? [120, 100, 100, 100, 80][idx] : 40,
    completed_units: idx < 5 ? [60, 40, 35, 50, 20][idx] : 28,
    total_earned_paise: idx === 0 ? 385000 : idx === 1 ? 343000 : idx === 2 ? 420000 : idx === 3 ? 280000 : 315000,
    cloud_ai_consented: true,
    last_seen_at: now - (idx + 1) * 1800_000,
  }));

  const ord0108MemberRows: DashboardProgressRowDto[] = [
    {
      member_id: 'mem_meena',
      display_name: 'Meena',
      display_name_ta: 'மீனா',
      order_id: 'ORD-0108',
      product_name: 'Jute Bags (Handicraft)',
      assigned_units: 120,
      completed_units: 60,
      daily_rate_units: 8,
      remaining_units: 60,
      days_remaining: 9,
      eta_days: 8,
      risk: 'on_track',
    },
    {
      member_id: 'mem_lakshmi',
      display_name: 'Lakshmi',
      display_name_ta: 'லட்சுமி',
      order_id: 'ORD-0108',
      product_name: 'Jute Bags (Handicraft)',
      assigned_units: 100,
      completed_units: 40,
      daily_rate_units: 7,
      remaining_units: 60,
      days_remaining: 9,
      eta_days: 9,
      risk: 'on_track',
    },
    {
      member_id: 'mem_revathi',
      display_name: 'Revathi',
      display_name_ta: 'ரேவதி',
      order_id: 'ORD-0108',
      product_name: 'Jute Bags (Handicraft)',
      assigned_units: 100,
      completed_units: 35,
      daily_rate_units: 5,
      remaining_units: 65,
      days_remaining: 9,
      eta_days: 13,
      risk: 'behind',
    },
    {
      member_id: 'mem_anitha',
      display_name: 'Kalyani',
      display_name_ta: 'கல்யாணி',
      order_id: 'ORD-0108',
      product_name: 'Jute Bags (Handicraft)',
      assigned_units: 100,
      completed_units: 50,
      daily_rate_units: 8,
      remaining_units: 50,
      days_remaining: 9,
      eta_days: 7,
      risk: 'on_track',
    },
    {
      member_id: 'mem_selvi',
      display_name: 'Selvi',
      display_name_ta: 'செல்வி',
      order_id: 'ORD-0108',
      product_name: 'Jute Bags (Handicraft)',
      assigned_units: 80,
      completed_units: 20,
      daily_rate_units: 4,
      remaining_units: 60,
      days_remaining: 9,
      eta_days: 15,
      risk: 'behind',
    },
  ];

  const ord0108: DemoOrderState = {
    summary: {
      id: 'ORD-0108',
      product_name: 'Jute Bags (Handicraft)',
      product_name_ta: 'சணல் கைப்பைகள்',
      quantity: 500,
      completed_units: 205,
      progress_pct: 41,
      order_value_paise: 5000000,
      rate_paise_per_unit: 7000,
      buyer_name: 'TN Handicrafts Emporium',
      deadline: isoDaysFromNow(9),
      status: 'inProgress',
      created_at: now - 10 * 86_400_000,
    },
    materials_paise: 1200000,
    other_expenses_paise: 300000,
    notes: 'Use natural jute with inner cotton lining. Send 10 samples before final dispatch.',
    days_elapsed: 11,
    allocation_versions: [
      {
        version: 1,
        created_at: now - 10 * 86_400_000,
        approved_by_name: 'Kavitha',
        lines: ord0108MemberRows.map((r) => ({
          member_id: r.member_id,
          member_name: r.display_name,
          units: r.assigned_units,
          prev_units: null,
          delta: 0,
          reason_en: 'Initial capacity split approved by leader',
          reason_ta: 'திறன் அடிப்படையில் ஆரம்ப ஒதுக்கீடு',
        })),
      },
    ],
    daily_progress: [
      { work_date: isoDaysFromNow(-24), daily_units: 35, cumulative_units: 35 },
      { work_date: isoDaysFromNow(-17), daily_units: 55, cumulative_units: 90 },
      { work_date: isoDaysFromNow(-10), daily_units: 60, cumulative_units: 150 },
      { work_date: isoDaysFromNow(-3), daily_units: 55, cumulative_units: 205 },
    ],
    member_progress: ord0108MemberRows,
    activity: [
      {
        id: 'aud_0108_1',
        at: now - 5 * 3600_000,
        actor_profile_id: 'mem_meena',
        actor_name: 'Meena',
        actor_kind: 'human',
        action: 'report_progress',
        entity: 'order',
        entity_id: 'ORD-0108',
        after_json: '{"units":10}',
      },
    ],
  };

  const ord0107: DemoOrderState = {
    summary: {
      id: 'ORD-0107',
      product_name: 'Cotton Kurtis (Textile)',
      product_name_ta: 'பருத்தி குர்திகள்',
      quantity: 300,
      completed_units: 210,
      progress_pct: 70,
      order_value_paise: 9600000,
      rate_paise_per_unit: 25000,
      buyer_name: 'Poompuhar Retail',
      deadline: isoDaysFromNow(14),
      status: 'inProgress',
      created_at: now - 14 * 86_400_000,
    },
    materials_paise: 1500000,
    other_expenses_paise: 400000,
    notes: 'Include handloom care wash tag on every kurti.',
    days_elapsed: 14,
    allocation_versions: [
      {
        version: 1,
        created_at: now - 14 * 86_400_000,
        approved_by_name: 'Kavitha',
        lines: [
          {
            member_id: 'mem_priya',
            member_name: 'Priya',
            units: 150,
            prev_units: null,
            delta: 0,
            reason_en: 'Tailoring lead capacity',
            reason_ta: 'தையல் திறன்',
          },
          {
            member_id: 'mem_devi',
            member_name: 'Devi',
            units: 150,
            prev_units: null,
            delta: 0,
            reason_en: 'Tailoring team share',
            reason_ta: 'தையல் குழு பங்கு',
          },
        ],
      },
    ],
    daily_progress: [
      { work_date: isoDaysFromNow(-21), daily_units: 50, cumulative_units: 50 },
      { work_date: isoDaysFromNow(-14), daily_units: 75, cumulative_units: 125 },
      { work_date: isoDaysFromNow(-7), daily_units: 85, cumulative_units: 210 },
    ],
    member_progress: [
      {
        member_id: 'mem_priya',
        display_name: 'Priya',
        display_name_ta: 'பிரியா',
        order_id: 'ORD-0107',
        product_name: 'Cotton Kurtis (Textile)',
        assigned_units: 150,
        completed_units: 115,
        daily_rate_units: 8,
        remaining_units: 35,
        days_remaining: 14,
        eta_days: 5,
        risk: 'on_track',
      },
      {
        member_id: 'mem_devi',
        display_name: 'Devi',
        display_name_ta: 'தேவி',
        order_id: 'ORD-0107',
        product_name: 'Cotton Kurtis (Textile)',
        assigned_units: 150,
        completed_units: 95,
        daily_rate_units: 7,
        remaining_units: 55,
        days_remaining: 14,
        eta_days: 8,
        risk: 'on_track',
      },
    ],
    activity: [],
  };

  const ord0106: DemoOrderState = {
    summary: {
      id: 'ORD-0106',
      product_name: 'Handmade Pouches (Handicraft)',
      product_name_ta: 'கைவினைப் பைகள்',
      quantity: 1000,
      completed_units: 0,
      progress_pct: 0,
      order_value_paise: 6200000,
      rate_paise_per_unit: 4500,
      buyer_name: 'Kalanjiyam Exports',
      deadline: isoDaysFromNow(18),
      status: 'draft',
      created_at: now - 3 * 86_400_000,
    },
    materials_paise: 1100000,
    other_expenses_paise: 250000,
    notes: 'Export zipper pouch batch — confirm shade card before cutting.',
    days_elapsed: 3,
    allocation_versions: [],
    daily_progress: [],
    member_progress: [],
    activity: [],
  };

  const ord0105: DemoOrderState = {
    summary: {
      id: 'ORD-0105',
      product_name: 'Cotton Sarees (Textile)',
      product_name_ta: 'பருத்தி சேலைகள்',
      quantity: 100,
      completed_units: 82,
      progress_pct: 82,
      order_value_paise: 10500000,
      rate_paise_per_unit: 85000,
      buyer_name: 'Tamil Nadu Textiles Corp',
      deadline: isoDaysFromNow(4),
      status: 'inProgress',
      created_at: now - 20 * 86_400_000,
    },
    materials_paise: 1400000,
    other_expenses_paise: 300000,
    notes: 'Quality check zari borders before folding.',
    days_elapsed: 20,
    allocation_versions: [],
    daily_progress: [
      { work_date: isoDaysFromNow(-18), daily_units: 25, cumulative_units: 25 },
      { work_date: isoDaysFromNow(-11), daily_units: 32, cumulative_units: 57 },
      { work_date: isoDaysFromNow(-4), daily_units: 25, cumulative_units: 82 },
    ],
    member_progress: [
      {
        member_id: 'mem_kala',
        display_name: 'Kala',
        display_name_ta: 'கலா',
        order_id: 'ORD-0105',
        product_name: 'Cotton Sarees (Textile)',
        assigned_units: 50,
        completed_units: 42,
        daily_rate_units: 3,
        remaining_units: 8,
        days_remaining: 4,
        eta_days: 3,
        risk: 'on_track',
      },
      {
        member_id: 'mem_uma',
        display_name: 'Uma',
        display_name_ta: 'உமா',
        order_id: 'ORD-0105',
        product_name: 'Cotton Sarees (Textile)',
        assigned_units: 50,
        completed_units: 40,
        daily_rate_units: 3,
        remaining_units: 10,
        days_remaining: 4,
        eta_days: 4,
        risk: 'on_track',
      },
    ],
    activity: [],
  };

  const ord0104: DemoOrderState = {
    summary: {
      id: 'ORD-0104',
      product_name: 'Embroidered Tote Bags',
      product_name_ta: 'எம்பிராய்டரி தோள்பைகள்',
      quantity: 200,
      completed_units: 200,
      progress_pct: 100,
      order_value_paise: 3600000,
      rate_paise_per_unit: 12000,
      buyer_name: 'Namma Oor Crafts',
      deadline: isoDaysFromNow(-4),
      status: 'completed',
      created_at: now - 28 * 86_400_000,
    },
    materials_paise: 700000,
    other_expenses_paise: 200000,
    notes: 'Delivered to Trichy showroom.',
    days_elapsed: 24,
    allocation_versions: [],
    daily_progress: [
      { work_date: isoDaysFromNow(-26), daily_units: 60, cumulative_units: 60 },
      { work_date: isoDaysFromNow(-19), daily_units: 70, cumulative_units: 130 },
      { work_date: isoDaysFromNow(-12), daily_units: 70, cumulative_units: 200 },
    ],
    member_progress: [],
    activity: [],
  };

  const led0108Lines = [
    {
      id: 'll_0108_1',
      member_id: 'mem_meena',
      kind: 'earning',
      units: 60,
      rate_paise: 7000,
      amount_paise: 420000,
      explanation_ta: '60 சணல் பைகள் × ₹70 = ₹4,200',
      explanation_en: '60 jute bags × ₹70 = ₹4,200',
    },
    {
      id: 'll_0108_2',
      member_id: 'mem_lakshmi',
      kind: 'earning',
      units: 70,
      rate_paise: 7000,
      amount_paise: 490000,
      explanation_ta: '70 சணல் பைகள் × ₹70 = ₹4,900',
      explanation_en: '70 jute bags × ₹70 = ₹4,900',
    },
    {
      id: 'll_0108_3',
      member_id: 'mem_revathi',
      kind: 'earning',
      units: 55,
      rate_paise: 7000,
      amount_paise: 385000,
      explanation_ta: '55 சணல் பைகள் × ₹70 = ₹3,850',
      explanation_en: '55 jute bags × ₹70 = ₹3,850',
    },
    {
      id: 'll_0108_4',
      member_id: 'mem_selvi',
      kind: 'earning',
      units: 45,
      rate_paise: 7000,
      amount_paise: 315000,
      explanation_ta: '45 சணல் பைகள் × ₹70 = ₹3,150',
      explanation_en: '45 jute bags × ₹70 = ₹3,150',
    },
    {
      id: 'll_0108_5',
      member_id: 'mem_anitha',
      kind: 'earning',
      units: 50,
      rate_paise: 7000,
      amount_paise: 350000,
      explanation_ta: '50 சணல் பைகள் × ₹70 = ₹3,500',
      explanation_en: '50 jute bags × ₹70 = ₹3,500',
    },
  ];

  const led0108Txns: PayoutTxnDto[] = [
    {
      id: 'pt_0108_meena',
      member_id: 'mem_meena',
      amount_paise: 420000,
      status: 'done',
      provider_ref: 'SIM_GPAY_78451230',
      attempts: 1,
      last_error: null,
      receipt_spoken_at: null,
    },
    {
      id: 'pt_0108_revathi',
      member_id: 'mem_revathi',
      amount_paise: 385000,
      status: 'done',
      provider_ref: 'SIM_PHONEPE_78451211',
      attempts: 1,
      last_error: null,
      receipt_spoken_at: null,
    },
  ];

  const led0108: DemoLedgerState = {
    item: {
      ledger_id: 'led_0108',
      order_id: 'ORD-0108',
      product_name: 'Jute Bags (Handicraft)',
      status: 'verified',
      verified: true,
      device_result_hash: 'sha256:9f82a4c1d07b',
      server_result_hash: 'sha256:9f82a4c1d07b',
      waterfall: {
        order_value_paise: 5000000,
        materials_paise: 1200000,
        other_expenses_paise: 300000,
        group_fund_paise: 250000,
        leader_stipend_paise: 150000,
        pool_paise: 3100000,
      },
      total_gross_paise: 1960000,
      total_net_paise: 1960000,
      residual_to_fund_paise: 1140000,
      quorum: {
        allowed: true,
        effective_acks: 5,
        required_acks: 3,
        members_with_lines: 5,
        leader_approved: true,
        second_approver_approved: true,
        dispute_window_closed: true,
        open_disputes: 0,
        missing: [],
      },
      payout_batch: {
        batch_id: 'pb_0108',
        ledger_id: 'led_0108',
        status: 'partial',
        provider: 'SIMULATED_UPI',
        idempotency_key: 'led_0108:1',
        txns: led0108Txns,
        disclaimer: 'Simulated — no real money moved.',
      },
    },
    orderLedger: {
      ledger_id: 'led_0108',
      order_id: 'ORD-0108',
      status: 'verified',
      rule_version: 1,
      verified: true,
      pool_paise: 3100000,
      total_gross_paise: 1960000,
      total_net_paise: 1960000,
      residual_to_fund_paise: 1140000,
      device_result_hash: 'sha256:9f82a4c1d07b',
      server_result_hash: 'sha256:9f82a4c1d07b',
      published_at: now - 2 * 86_400_000,
      dispute_window_ends_at: null,
      lines: led0108Lines,
      disputes: [],
      quorum: null,
      disclaimer: 'Simulated — no real money moved.',
    },
  };

  const led0104: DemoLedgerState = {
    item: {
      ledger_id: 'led_0104',
      order_id: 'ORD-0104',
      product_name: 'Embroidered Tote Bags',
      status: 'paid',
      verified: true,
      device_result_hash: 'sha256:4c18de22b910',
      server_result_hash: 'sha256:4c18de22b910',
      waterfall: {
        order_value_paise: 3600000,
        materials_paise: 700000,
        other_expenses_paise: 200000,
        group_fund_paise: 200000,
        leader_stipend_paise: 100000,
        pool_paise: 2400000,
      },
      total_gross_paise: 2400000,
      total_net_paise: 2400000,
      residual_to_fund_paise: 0,
      quorum: {
        allowed: true,
        effective_acks: 4,
        required_acks: 2,
        members_with_lines: 4,
        leader_approved: true,
        second_approver_approved: true,
        dispute_window_closed: true,
        open_disputes: 0,
        missing: [],
      },
      payout_batch: {
        batch_id: 'pb_0104',
        ledger_id: 'led_0104',
        status: 'done',
        provider: 'SIMULATED_UPI',
        idempotency_key: 'led_0104:1',
        txns: [
          {
            id: 'pt_0104_1',
            member_id: 'mem_lakshmi',
            amount_paise: 1155000,
            status: 'done',
            provider_ref: 'SIM_GPAY_66109921',
            attempts: 1,
            last_error: null,
            receipt_spoken_at: null,
          },
          {
            id: 'pt_0104_2',
            member_id: 'mem_priya',
            amount_paise: 1245000,
            status: 'done',
            provider_ref: 'SIM_PAYTM_66109944',
            attempts: 1,
            last_error: null,
            receipt_spoken_at: null,
          },
        ],
        disclaimer: 'Simulated — no real money moved.',
      },
    },
    orderLedger: {
      ledger_id: 'led_0104',
      order_id: 'ORD-0104',
      status: 'paid',
      rule_version: 1,
      verified: true,
      pool_paise: 2400000,
      total_gross_paise: 2400000,
      total_net_paise: 2400000,
      residual_to_fund_paise: 0,
      device_result_hash: 'sha256:4c18de22b910',
      server_result_hash: 'sha256:4c18de22b910',
      published_at: now - 8 * 86_400_000,
      dispute_window_ends_at: null,
      lines: [
        {
          id: 'll_0104_1',
          member_id: 'mem_lakshmi',
          kind: 'earning',
          units: 95,
          rate_paise: 12000,
          amount_paise: 1155000,
          explanation_ta: '95 பைகள் முடித்ததற்கு ₹11,550',
          explanation_en: '95 bags completed — ₹11,550',
        },
        {
          id: 'll_0104_2',
          member_id: 'mem_priya',
          kind: 'earning',
          units: 105,
          rate_paise: 12000,
          amount_paise: 1245000,
          explanation_ta: '105 பைகள் முடித்ததற்கு ₹12,450',
          explanation_en: '105 bags completed — ₹12,450',
        },
      ],
      disputes: [],
      quorum: null,
      disclaimer: 'Simulated — no real money moved.',
    },
  };

  return {
    group,
    members,
    orders: [ord0108, ord0107, ord0106, ord0105, ord0104],
    ledgers: [led0108, led0104],
    announcements: [
      {
        id: 'ann_demo_1',
        author_profile_id: 'mem_kavitha',
        text_ta: 'நாளை காலை 10 மணிக்கு சணல் பை மாதிரி ஆய்வுக் கூட்டம் நடைபெறும்.',
        text_en: 'Quality sample inspection tomorrow at 10 AM for the TN Handicrafts Jute Bags batch.',
        created_at: now - 3600_000 * 6,
      },
      {
        id: 'ann_demo_2',
        author_profile_id: 'mem_kavitha',
        text_ta: 'மீனா மற்றும் ரேவதி ஆகியோருக்கு சணல் பை பட்டுவாடா UPI மூலம் அனுப்பப்பட்டுள்ளது.',
        text_en: 'Payouts for Meena and Revathi have been released via Simulated UPI.',
        created_at: now - 86_400_000,
      },
    ],
    proposals: [
      {
        id: 'prop_demo_1',
        order_id: 'ORD-0108',
        kind: 'reassignment',
        status: 'pending',
        reason_ta: 'செல்வி 20 பைகள் பின்தங்கியுள்ளார். கல்யாணிக்கு 15 பைகள் மாற்றப் பரிந்துரைக்கப்படுகிறது.',
        reason_en: 'Selvi is behind on ORD-0108. Move 15 jute bags to Kalyani to finish on time.',
        created_at: now - 5400_000,
      },
      {
        id: 'prop_demo_2',
        order_id: 'ORD-0107',
        kind: 'allocation',
        status: 'pending',
        reason_ta: 'பூம்புகார் குர்தி ஆர்டருக்கு பிரியா தினசரி இலக்கை 2 யூனிட் உயர்த்தலாம்.',
        reason_en: 'Cotton Kurtis batch is 70% complete; Priya can take 10 overflow pieces.',
        created_at: now - 9000_000,
      },
    ],
    audit: [
      {
        id: 'aud_demo_1',
        at: now - 3600_000 * 2,
        actor_profile_id: 'mem_meena',
        actor_name: 'Meena',
        actor_kind: 'human',
        action: 'report_progress',
        entity: 'order',
        entity_id: 'ORD-0108',
        after_json: '{"units":10,"channel":"voice"}',
      },
      {
        id: 'aud_demo_2',
        at: now - 3600_000 * 5,
        actor_profile_id: 'mem_kavitha',
        actor_name: 'Kavitha',
        actor_kind: 'human',
        action: 'verify_ledger',
        entity: 'ledger',
        entity_id: 'led_0108',
        after_json: '{"verified":true}',
      },
      {
        id: 'aud_demo_3',
        at: now - 86_400_000,
        actor_profile_id: 'kuralvi_ai',
        actor_name: 'Kuralvi AI',
        actor_kind: 'agent',
        action: 'propose_reassignment',
        entity: 'proposal',
        entity_id: 'prop_demo_1',
        after_json: '{"units":15}',
      },
      {
        id: 'aud_demo_4',
        at: now - 2 * 86_400_000,
        actor_profile_id: 'mem_kavitha',
        actor_name: 'Kavitha',
        actor_kind: 'human',
        action: 'approve_allocation',
        entity: 'order',
        entity_id: 'ORD-0108',
        after_json: '{"version":1,"members":5}',
      },
    ],
    last_synced_at_ms: now,
  };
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
      (o) => o.summary.status !== 'completed' && o.summary.status !== 'paid',
    );
    const totalQty = activeOrders.reduce((s, o) => s + o.summary.quantity, 0);
    const totalDone = activeOrders.reduce((s, o) => s + o.summary.completed_units, 0);
    const groupProgressPct = totalQty > 0 ? Math.min(100, Math.round((totalDone * 100) / totalQty)) : 0;

    let pendingPaise = 0;
    let totalEarningsMonthPaise = 0;
    for (const l of state.ledgers) {
      totalEarningsMonthPaise += l.item.total_net_paise;
      const paidIds = new Set(
        (l.item.payout_batch?.txns ?? []).filter((t) => t.status === 'done').map((t) => t.member_id),
      );
      for (const line of l.orderLedger.lines) {
        if (line.member_id && !paidIds.has(line.member_id)) {
          pendingPaise += line.amount_paise;
        }
      }
    }

    const progressRows = activeOrders.flatMap((o) => o.member_progress);
    const pendingProposals = state.proposals.filter((p) => p.status === 'pending');

    return {
      group: state.group,
      kpis: {
        active_orders_count: activeOrders.length,
        group_progress_pct: groupProgressPct,
        total_earnings_month_paise: totalEarningsMonthPaise,
        pending_payments_paise: pendingPaise,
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
    const nextNum = 109 + state.orders.length;
    const orderId = `ORD-${String(nextNum).padStart(4, '0')}`;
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

    if (input.status !== undefined) target.summary.status = input.status;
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
    }

    this.pushAudit(state, 'record_progress', 'order', orderId, {
      member: mem?.display_name ?? input.member_id,
      units: input.units,
    });
    this.write(state);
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
    const match = state.ledgers.find((l) => l.item.order_id === orderId) ?? state.ledgers[0];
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
    const lines = match.orderLedger.lines.filter((ln) => ln.member_id);
    const targets = params.memberId
      ? lines.filter((ln) => ln.member_id === params.memberId)
      : lines;

    for (const ln of targets) {
      const mid = ln.member_id!;
      const existing = batch.txns.find((t) => t.member_id === mid);
      const ref = `SIM_${params.upiApp.toUpperCase()}_${Math.floor(10000000 + Math.random() * 89999999)}`;
      if (existing) {
        if (existing.status !== 'done') {
          existing.status = 'done';
          existing.provider_ref = ref;
          existing.attempts += 1;
        }
      } else {
        batch.txns.push({
          id: `pt_${Date.now().toString(36)}_${mid}`,
          member_id: mid,
          amount_paise: ln.amount_paise,
          status: 'done',
          provider_ref: ref,
          attempts: 1,
          last_error: null,
          receipt_spoken_at: null,
        });
        const mem = state.members.find((m) => m.id === mid);
        if (mem) mem.total_earned_paise += ln.amount_paise;
      }
    }

    const allPaid = lines.every((ln) =>
      batch.txns.some((t) => t.member_id === ln.member_id && t.status === 'done'),
    );
    batch.status = allPaid ? 'done' : 'partial';
    batch.provider = `SIMULATED_${params.upiApp.toUpperCase()}`;
    if (allPaid) match.item.status = 'paid';

    this.pushAudit(state, 'pay_member_simulated_upi', 'payout_batch', batch.batch_id, {
      member_id: params.memberId ?? 'all_pending',
      upi_app: params.upiApp,
    });
    this.write(state);
    return { ...batch, txns: [...batch.txns] };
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
    prop.status = decision;
    this.pushAudit(state, `proposal_${decision}`, 'proposal', proposalId, { decision });
    this.write(state);
    return { ...prop };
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
    const done = ord?.summary.completed_units ?? 205;
    const qty = ord?.summary.quantity ?? 500;
    const q = params.message.toLowerCase();

    if (q.includes('earning') || q.includes('month') || q.includes('revenue')) {
      return {
        answer_ta: 'இந்த மாதம் ₹43,600 மொத்த மதிப்பில் ₹19,600 உறுப்பினர் ஊதியமாகக் கணக்கிடப்பட்டுள்ளது.',
        answer_en:
          'This month has ₹43,600 net ledger earnings across ORD-0108 and ORD-0104, with ₹11,550 still pending via Simulated UPI.',
        citations: ['led_0108', 'led_0104'],
        suggest_plan: null,
        proposal_id: null,
        provider: 'lyzr',
        latency_ms: 185,
      };
    }

    if (q.includes('plan') || q.includes('deadline') || q.includes('reassign')) {
      return {
        answer_ta: 'செல்வியின் 15 சணல் பைகளை கல்யாணிக்கு மாற்றினால் காலக்கெடுவுக்கு முன் முடிக்கலாம்.',
        answer_en: `Move 15 jute bags from Selvi (4/day) to Kalyani (8/day) on ${ord?.summary.id ?? 'ORD-0108'} to finish 2 days ahead of deadline.`,
        citations: [ord?.summary.id ?? 'ORD-0108', 'mem_selvi'],
        suggest_plan: { order_id: ord?.summary.id ?? 'ORD-0108', move_units: 15 },
        proposal_id: 'prop_demo_1',
        provider: 'lyzr',
        latency_ms: 210,
      };
    }

    return {
      answer_ta: `${ord?.summary.id ?? 'ORD-0108'} ஆர்டரில் ${done}/${qty} யூனிட்கள் முடிந்துள்ளன.`,
      answer_en: `${ord?.summary.product_name ?? 'Current order'} (${ord?.summary.id ?? 'ORD-0108'}) is at ${done} / ${qty} units (${ord?.summary.progress_pct ?? 41}%).`,
      citations: [ord?.summary.id ?? 'ORD-0108'],
      suggest_plan: null,
      proposal_id: null,
      provider: 'lyzr',
      latency_ms: 160,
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
