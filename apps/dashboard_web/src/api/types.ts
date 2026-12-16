export interface OtpRequestResultDto {
  status: string;
  phone_e164: string;
  mode: string;
  disclaimer: string;
  demo_otp: string;
  expires_in_seconds: number;
}

export interface AuthTokensResultDto {
  access_token: string;
  refresh_token: string;
  token_type: string;
  expires_in_seconds: number;
  profile_id: string;
  group_id: string;
  role: string;
  device_id: string;
  mode: string;
}

export interface DashboardGroupDto {
  id: string;
  name: string;
  village: string;
  district: string;
  language: string;
  cloud_ai_consented: boolean;
}

export interface DashboardKpisDto {
  active_orders_count: number;
  group_progress_pct: number;
  total_earnings_month_paise: number;
  pending_payments_paise: number;
  /** Value of orders completed in the last 30 days; older servers do not send it. */
  revenue_month_paise?: number;
}

export interface DashboardProgressRowDto {
  member_id: string;
  display_name: string;
  display_name_ta: string;
  order_id: string;
  product_name: string;
  assigned_units: number;
  completed_units: number;
  daily_rate_units: number;
  remaining_units: number;
  days_remaining: number;
  eta_days: number | null;
  risk: string;
}

export interface DashboardActivityItemDto {
  id: string;
  at: number;
  actor_profile_id: string;
  actor_name: string;
  actor_kind: string;
  action: string;
  entity: string;
  entity_id: string;
  after_json: string | null;
}

export interface DashboardProposalItemDto {
  id: string;
  order_id: string | null;
  kind: string;
  status: string;
  reason_ta: string;
  reason_en: string;
  created_at: number;
}

export interface DashboardSummaryDto {
  group: DashboardGroupDto;
  kpis: DashboardKpisDto;
  production_progress: DashboardProgressRowDto[];
  recent_activity: DashboardActivityItemDto[];
  agent_inbox: DashboardProposalItemDto[];
  last_synced_at_ms: number;
  server_time_ms: number;
}

export interface DashboardOrderSummaryDto {
  id: string;
  product_name: string;
  product_name_ta: string;
  quantity: number;
  completed_units: number;
  progress_pct: number;
  order_value_paise: number;
  rate_paise_per_unit: number;
  buyer_name: string;
  deadline: string;
  status: string;
  created_at: number;
}

export interface DashboardAllocationLineDto {
  member_id: string;
  member_name: string;
  units: number;
  prev_units: number | null;
  delta: number;
  reason_en: string;
  reason_ta: string;
}

export interface DashboardAllocationVersionDto {
  version: number;
  created_at: number;
  approved_by_name: string;
  lines: DashboardAllocationLineDto[];
}

export interface DashboardDailyProgressPointDto {
  work_date: string;
  daily_units: number;
  cumulative_units: number;
}

export interface DashboardOrderDetailDto {
  order: DashboardOrderSummaryDto;
  materials_paise: number;
  other_expenses_paise: number;
  days_elapsed: number;
  days_remaining: number;
  notes?: string | null;
  allocation_versions: DashboardAllocationVersionDto[];
  daily_progress: DashboardDailyProgressPointDto[];
  member_progress: DashboardProgressRowDto[];
  activity: DashboardActivityItemDto[];
}

export interface DashboardMemberItemDto {
  id: string;
  display_name: string;
  display_name_ta: string;
  role: string;
  daily_rate_units: number;
  active: boolean;
  assigned_units: number;
  completed_units: number;
  total_earned_paise: number;
  cloud_ai_consented: boolean;
  last_seen_at: number | null;
}

export interface DashboardAnnouncementDto {
  id: string;
  author_profile_id: string;
  text_ta: string;
  text_en: string;
  created_at: number;
}

export interface LedgerLineDto {
  id: string;
  member_id: string | null;
  kind: string;
  units: number | null;
  rate_paise: number | null;
  amount_paise: number;
  explanation_ta: string;
  explanation_en: string;
}

export interface DisputeDto {
  id: string;
  ledger_line_id: string;
  raised_by_member_id: string;
  reason_code: string;
  voice_transcript: string | null;
  claimed_units: number | null;
  status: string;
  resolution_note: string | null;
}

export interface QuorumStatusDto {
  allowed: boolean;
  effective_acks: number;
  required_acks: number;
  members_with_lines: number;
  leader_approved: boolean;
  second_approver_approved: boolean;
  dispute_window_closed: boolean;
  open_disputes: number;
  missing: string[];
}

export interface OrderLedgerDto {
  ledger_id: string;
  order_id: string;
  status: string;
  rule_version: number;
  verified: boolean;
  pool_paise: number;
  total_gross_paise: number;
  total_net_paise: number;
  residual_to_fund_paise: number;
  device_result_hash: string;
  server_result_hash: string | null;
  published_at: number | null;
  dispute_window_ends_at: number | null;
  lines: LedgerLineDto[];
  disputes: DisputeDto[];
  quorum: QuorumStatusDto | null;
  disclaimer: string;
}

export interface LedgerVerifyDto {
  ledger_id: string;
  order_id: string;
  verified: boolean;
  status: string;
  rule_version: number;
  pool_paise: number;
  total_gross_paise: number;
  total_net_paise: number;
  residual_to_fund_paise: number;
  device_result_hash: string;
  server_result_hash: string;
}

export interface PayoutTxnDto {
  id: string;
  member_id: string;
  amount_paise: number;
  status: string;
  provider_ref: string | null;
  attempts: number;
  last_error: string | null;
  receipt_spoken_at: number | null;
}

export interface PayoutBatchDto {
  batch_id: string;
  ledger_id: string;
  status: string;
  provider: string;
  idempotency_key: string;
  txns: PayoutTxnDto[];
  disclaimer: string;
}

export interface DashboardWaterfallDto {
  order_value_paise: number;
  materials_paise: number;
  other_expenses_paise: number;
  group_fund_paise: number;
  leader_stipend_paise: number;
  pool_paise: number;
}

export interface DashboardLedgerItemDto {
  ledger_id: string;
  order_id: string;
  product_name: string;
  status: string;
  verified: boolean;
  device_result_hash: string;
  server_result_hash: string | null;
  waterfall: DashboardWaterfallDto;
  total_gross_paise: number;
  total_net_paise: number;
  residual_to_fund_paise: number;
  quorum: QuorumStatusDto;
  payout_batch: PayoutBatchDto | null;
}

export interface DashboardLedgersDto {
  items: DashboardLedgerItemDto[];
  disclaimer: string;
}

export interface ChatHistoryTurnDto {
  role: 'user' | 'assistant';
  content: string;
}

export interface AiChatResultDto {
  answer_ta: string;
  answer_en: string;
  citations: string[];
  suggest_plan: Record<string, unknown> | null;
  proposal_id: string | null;
  tools_used?: string[];
  workflow_result?: WorkflowRunResultDto | null;
  provider: string;
  latency_ms: number;
}

export interface SpeechSttResultDto {
  transcript: string;
  confidence: number;
  provider: string;
  latency_ms: number;
  language: string;
  command_text: string | null;
}

export interface SpeechTtsResultDto {
  audio_base64: string;
  mime_type: string;
  language: string;
  spoken_text: string;
  provider: string;
  latency_ms: number;
}

export type WorkflowKind =
  | 'deadline_rescue'
  | 'daily_checkin'
  | 'smart_order'
  | 'payout_prep'
  | 'voice_batch_progress'
  | 'order_closeout'
  | 'inventory_restock'
  | 'buyer_quote_guard'
  | 'quorum_chaser'
  | 'weekly_report';

export interface WorkflowStepDto {
  agent: string;
  label_en: string;
  label_ta: string;
  detail_en: string;
  detail_ta: string;
  status: 'done' | 'warning' | 'ready';
}

export interface WorkflowRunResultDto {
  workflow: WorkflowKind;
  title_en: string;
  title_ta: string;
  summary_en: string;
  summary_ta: string;
  steps: WorkflowStepDto[];
  proposal_id: string | null;
  proposal_kind: string | null;
  action_label_en: string;
  action_label_ta: string;
  preview: Record<string, unknown>;
  clicks_saved: number;
  provider: string;
  latency_ms: number;
}

export interface AiAnnouncementDraftDto {
  text_ta: string;
  text_en: string;
  provider: string;
  latency_ms: number;
}

export type UpiApp = 'GPay' | 'PhonePe' | 'Paytm';

export interface InventoryItemDto {
  id: string;
  name: string;
  name_ta: string;
  category: string;
  quantity: number;
  unit: string;
  reorder_level: number;
  unit_cost_paise: number;
  supplier: string;
  updated_at: number;
}

export interface CreateInventoryInput {
  name: string;
  name_ta?: string;
  category: string;
  quantity: number;
  unit: string;
  reorder_level: number;
  unit_cost_paise: number;
  supplier: string;
}

export interface CreateOrderInput {
  product_name: string;
  product_name_ta?: string;
  buyer_name: string;
  buyer_phone?: string;
  quantity: number;
  rate_paise_per_unit: number;
  order_value_paise: number;
  materials_paise?: number;
  other_expenses_paise?: number;
  deadline: string;
  notes?: string;
  auto_allocate?: boolean;
}

export interface UpdateOrderInput {
  status?: string;
  buyer_name?: string;
  deadline?: string;
  notes?: string;
}

export interface UpdateAllocationInput {
  lines: Array<{
    member_id: string;
    units: number;
    reason_en?: string;
    reason_ta?: string;
  }>;
}

export interface RecordProgressInput {
  member_id: string;
  units: number;
  work_date?: string;
  notes?: string;
}

export interface CreateMemberInput {
  display_name: string;
  display_name_ta?: string;
  phone_e164: string;
  role?: string;
  daily_rate_units?: number;
  cloud_ai_consented?: boolean;
}

export interface UpdateMemberInput {
  display_name?: string;
  display_name_ta?: string;
  role?: string;
  daily_rate_units?: number;
  active?: boolean;
  cloud_ai_consented?: boolean;
}

export interface UpdateGroupInput {
  name?: string;
  village?: string;
  district?: string;
  language?: string;
}

export interface ApiErrorEnvelope {
  error?: {
    code?: string;
    message?: string;
    message_ta?: string;
    details?: Record<string, unknown>;
    retryable?: boolean;
    request_id?: string;
  };
}

export class ApiError extends Error {
  readonly code: string;
  readonly messageTa: string;
  readonly statusCode: number;
  readonly retryable: boolean;
  readonly requestId?: string;
  readonly details: Record<string, unknown>;

  constructor(params: {
    code: string;
    message: string;
    messageTa: string;
    statusCode: number;
    retryable?: boolean;
    requestId?: string;
    details?: Record<string, unknown>;
  }) {
    super(params.message);
    this.name = 'ApiError';
    this.code = params.code;
    this.messageTa = params.messageTa;
    this.statusCode = params.statusCode;
    this.retryable = params.retryable ?? false;
    this.requestId = params.requestId;
    this.details = params.details ?? {};
  }
}
