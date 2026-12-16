import {
  addInventoryItemToStore,
  adjustInventoryInStore,
  loadInventoryItems,
} from './inventoryStore';
import {
  ApiError,
  type AiAnnouncementDraftDto,
  type AiChatResultDto,
  type ApiErrorEnvelope,
  type AuthTokensResultDto,
  type ChatHistoryTurnDto,
  type CreateInventoryInput,
  type CreateMemberInput,
  type CreateOrderInput,
  type DashboardActivityItemDto,
  type DashboardAnnouncementDto,
  type DashboardGroupDto,
  type DashboardLedgersDto,
  type DashboardMemberItemDto,
  type DashboardOrderDetailDto,
  type DashboardOrderSummaryDto,
  type DashboardProposalItemDto,
  type DashboardSummaryDto,
  type InventoryItemDto,
  type LedgerVerifyDto,
  type OrderLedgerDto,
  type OtpRequestResultDto,
  type PayoutBatchDto,
  type RecordProgressInput,
  type SpeechSttResultDto,
  type SpeechTtsResultDto,
  type UpdateAllocationInput,
  type UpdateGroupInput,
  type UpdateMemberInput,
  type UpdateOrderInput,
  type UpiApp,
  type WorkflowKind,
  type WorkflowRunResultDto,
} from './types';

export interface DashboardApiClient {
  requestOtp(phoneE164: string): Promise<OtpRequestResultDto>;
  verifyOtp(params: {
    phoneE164: string;
    otp: string;
    deviceId: string;
  }): Promise<AuthTokensResultDto>;
  getSummary(): Promise<DashboardSummaryDto>;
  getOrders(): Promise<DashboardOrderSummaryDto[]>;
  getOrderDetail(orderId: string): Promise<DashboardOrderDetailDto>;
  createOrder(input: CreateOrderInput): Promise<DashboardOrderSummaryDto>;
  updateOrder(orderId: string, input: UpdateOrderInput): Promise<DashboardOrderSummaryDto>;
  updateOrderAllocation(
    orderId: string,
    input: UpdateAllocationInput,
  ): Promise<DashboardOrderDetailDto>;
  recordProgress(orderId: string, input: RecordProgressInput): Promise<DashboardOrderDetailDto>;
  getMembers(): Promise<DashboardMemberItemDto[]>;
  createMember(input: CreateMemberInput): Promise<DashboardMemberItemDto>;
  updateMember(memberId: string, input: UpdateMemberInput): Promise<DashboardMemberItemDto>;
  getLedgers(): Promise<DashboardLedgersDto>;
  getOrderLedger(orderId: string): Promise<OrderLedgerDto>;
  verifyLedger(ledgerId: string, idempotencyKey?: string): Promise<LedgerVerifyDto>;
  releasePayout(ledgerId: string, idempotencyKey?: string): Promise<PayoutBatchDto>;
  payMemberUpi(params: {
    ledgerId: string;
    memberId?: string;
    upiApp: UpiApp;
    idempotencyKey?: string;
  }): Promise<PayoutBatchDto>;
  getAuditLog(): Promise<DashboardActivityItemDto[]>;
  getAnnouncements(): Promise<DashboardAnnouncementDto[]>;
  createAnnouncement(params: {
    textTa: string;
    textEn: string;
    idempotencyKey?: string;
  }): Promise<DashboardAnnouncementDto>;
  decideProposal(
    proposalId: string,
    decision: 'approved' | 'dismissed',
  ): Promise<DashboardProposalItemDto>;
  updateGroup(input: UpdateGroupInput): Promise<DashboardGroupDto>;
  aiChat(params: {
    message: string;
    sessionId?: string;
    history?: ChatHistoryTurnDto[];
    idempotencyKey?: string;
  }): Promise<AiChatResultDto>;
  draftAnnouncement(params: {
    topic: string;
    idempotencyKey?: string;
  }): Promise<AiAnnouncementDraftDto>;
  speechStt?(params: {
    audioBlob: Blob;
    language: 'ta' | 'en';
    idempotencyKey?: string;
  }): Promise<SpeechSttResultDto>;
  speechTts?(params: {
    text: string;
    sourceLanguage: 'ta' | 'en';
    language: 'ta' | 'en';
    pace?: number;
    idempotencyKey?: string;
  }): Promise<SpeechTtsResultDto>;
  runWorkflow?(params: {
    workflow: WorkflowKind;
    orderId?: string;
    instruction?: string;
    inventoryItems?: InventoryItemDto[];
    idempotencyKey?: string;
  }): Promise<WorkflowRunResultDto>;
  getInventory(): Promise<InventoryItemDto[]>;
  createInventoryItem(input: CreateInventoryInput): Promise<InventoryItemDto>;
  adjustInventoryItem(itemId: string, delta: number, note?: string): Promise<InventoryItemDto>;
}

function makeId(prefix: string): string {
  const rand =
    typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function'
      ? crypto.randomUUID().slice(0, 12)
      : `${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
  return `${prefix}_${rand}`;
}

export class HttpDashboardApiClient implements DashboardApiClient {
  private readonly baseUrl: string;
  private readonly getAccessToken: () => string | null;
  private readonly appVersion: string;

  constructor(params: {
    baseUrl: string;
    getAccessToken: () => string | null;
    appVersion?: string;
  }) {
    this.baseUrl = params.baseUrl.replace(/\/+$/, '');
    this.getAccessToken = params.getAccessToken;
    this.appVersion = params.appVersion ?? '0.1.0';
  }

  private async request<T>(
    path: string,
    options: {
      method?: 'GET' | 'POST' | 'PATCH';
      body?: unknown;
      idempotencyKey?: string;
      requireIdempotency?: boolean;
    } = {},
  ): Promise<T> {
    const method = options.method ?? 'GET';
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'X-App-Version': this.appVersion,
      'X-Request-Id': makeId('req'),
    };
    const token = this.getAccessToken();
    if (token) {
      headers.Authorization = `Bearer ${token}`;
    }
    if (options.requireIdempotency || options.idempotencyKey) {
      headers['Idempotency-Key'] = options.idempotencyKey ?? makeId('web_idem');
    }

    let response: Response;
    try {
      response = await fetch(`${this.baseUrl}${path}`, {
        method,
        headers,
        body: options.body !== undefined ? JSON.stringify(options.body) : undefined,
      });
    } catch (err) {
      throw new ApiError({
        code: 'NETWORK_ERROR',
        message: err instanceof Error ? err.message : 'Network request failed',
        messageTa: 'இணைய இணைப்பு தோல்வியடைந்தது. மீண்டும் முயற்சிக்கவும்.',
        statusCode: 0,
        retryable: true,
      });
    }

    const text = await response.text();
    let parsed: unknown = null;
    if (text) {
      try {
        parsed = JSON.parse(text);
      } catch {
        parsed = null;
      }
    }

    if (!response.ok) {
      const envelope = (parsed ?? {}) as ApiErrorEnvelope;
      const errObj = envelope.error;
      throw new ApiError({
        code: errObj?.code ?? `HTTP_${response.status}`,
        message: errObj?.message ?? response.statusText ?? 'Request failed',
        messageTa:
          errObj?.message_ta ??
          'கோரிக்கையை நிறைவேற்ற முடியவில்லை. மீண்டும் முயற்சிக்கவும்.',
        statusCode: response.status,
        retryable: errObj?.retryable ?? response.status >= 500,
        requestId: errObj?.request_id,
        details: errObj?.details,
      });
    }

    return parsed as T;
  }

  requestOtp(phoneE164: string): Promise<OtpRequestResultDto> {
    return this.request<OtpRequestResultDto>('/v1/auth/otp/request', {
      method: 'POST',
      body: { phone_e164: phoneE164 },
    });
  }

  verifyOtp(params: {
    phoneE164: string;
    otp: string;
    deviceId: string;
  }): Promise<AuthTokensResultDto> {
    return this.request<AuthTokensResultDto>('/v1/auth/otp/verify', {
      method: 'POST',
      body: {
        phone_e164: params.phoneE164,
        otp: params.otp,
        device_id: params.deviceId,
      },
    });
  }

  getSummary(): Promise<DashboardSummaryDto> {
    return this.request<DashboardSummaryDto>('/v1/dashboard/summary');
  }

  async getOrders(): Promise<DashboardOrderSummaryDto[]> {
    const res = await this.request<{ items: DashboardOrderSummaryDto[] }>(
      '/v1/dashboard/orders',
    );
    return res.items ?? [];
  }

  getOrderDetail(orderId: string): Promise<DashboardOrderDetailDto> {
    return this.request<DashboardOrderDetailDto>(`/v1/dashboard/orders/${orderId}`);
  }

  createOrder(input: CreateOrderInput): Promise<DashboardOrderSummaryDto> {
    return this.request<DashboardOrderSummaryDto>('/v1/dashboard/orders', {
      method: 'POST',
      body: {
        product_name: input.product_name,
        product_name_ta: input.product_name_ta ?? '',
        buyer_name: input.buyer_name,
        buyer_phone: input.buyer_phone,
        quantity: input.quantity,
        rate_paise_per_unit: input.rate_paise_per_unit,
        order_value_paise: input.order_value_paise,
        materials_paise: input.materials_paise ?? 0,
        other_expenses_paise: input.other_expenses_paise ?? 0,
        deadline: input.deadline,
        notes: input.notes,
        auto_allocate: input.auto_allocate ?? true,
      },
    });
  }

  updateOrder(orderId: string, input: UpdateOrderInput): Promise<DashboardOrderSummaryDto> {
    return this.request<DashboardOrderSummaryDto>(`/v1/dashboard/orders/${orderId}`, {
      method: 'PATCH',
      body: input,
    });
  }

  updateOrderAllocation(
    orderId: string,
    input: UpdateAllocationInput,
  ): Promise<DashboardOrderDetailDto> {
    return this.request<DashboardOrderDetailDto>(`/v1/dashboard/orders/${orderId}/allocation`, {
      method: 'POST',
      body: {
        lines: input.lines.map((l) => ({
          member_id: l.member_id,
          units: l.units,
          reason_en: l.reason_en ?? 'Leader allocation',
          reason_ta: l.reason_ta ?? 'தலைவர் ஒதுக்கீடு',
        })),
      },
    });
  }

  recordProgress(orderId: string, input: RecordProgressInput): Promise<DashboardOrderDetailDto> {
    return this.request<DashboardOrderDetailDto>(`/v1/dashboard/orders/${orderId}/progress`, {
      method: 'POST',
      body: input,
    });
  }

  async getMembers(): Promise<DashboardMemberItemDto[]> {
    const res = await this.request<{ items: DashboardMemberItemDto[] }>(
      '/v1/dashboard/members',
    );
    return res.items ?? [];
  }

  createMember(input: CreateMemberInput): Promise<DashboardMemberItemDto> {
    return this.request<DashboardMemberItemDto>('/v1/dashboard/members', {
      method: 'POST',
      body: input,
    });
  }

  updateMember(memberId: string, input: UpdateMemberInput): Promise<DashboardMemberItemDto> {
    return this.request<DashboardMemberItemDto>(`/v1/dashboard/members/${memberId}`, {
      method: 'PATCH',
      body: input,
    });
  }

  getLedgers(): Promise<DashboardLedgersDto> {
    return this.request<DashboardLedgersDto>('/v1/dashboard/ledgers');
  }

  getOrderLedger(orderId: string): Promise<OrderLedgerDto> {
    return this.request<OrderLedgerDto>(`/v1/orders/${orderId}/ledger`);
  }

  verifyLedger(ledgerId: string, idempotencyKey?: string): Promise<LedgerVerifyDto> {
    return this.request<LedgerVerifyDto>(`/v1/ledgers/${ledgerId}/verify`, {
      method: 'POST',
      requireIdempotency: true,
      idempotencyKey,
    });
  }

  releasePayout(ledgerId: string, idempotencyKey?: string): Promise<PayoutBatchDto> {
    return this.request<PayoutBatchDto>(`/v1/ledgers/${ledgerId}/release`, {
      method: 'POST',
      requireIdempotency: true,
      idempotencyKey,
    });
  }

  payMemberUpi(params: {
    ledgerId: string;
    memberId?: string;
    upiApp: UpiApp;
    idempotencyKey?: string;
  }): Promise<PayoutBatchDto> {
    return this.request<PayoutBatchDto>(`/v1/ledgers/${params.ledgerId}/pay-member`, {
      method: 'POST',
      requireIdempotency: true,
      idempotencyKey: params.idempotencyKey,
      body: {
        member_id: params.memberId ?? null,
        upi_app: params.upiApp,
      },
    });
  }

  async getAuditLog(): Promise<DashboardActivityItemDto[]> {
    const res = await this.request<{ items: DashboardActivityItemDto[] }>(
      '/v1/dashboard/audit',
    );
    return res.items ?? [];
  }

  async getAnnouncements(): Promise<DashboardAnnouncementDto[]> {
    const res = await this.request<{ items: DashboardAnnouncementDto[] }>(
      '/v1/dashboard/announcements',
    );
    return res.items ?? [];
  }

  createAnnouncement(params: {
    textTa: string;
    textEn: string;
    idempotencyKey?: string;
  }): Promise<DashboardAnnouncementDto> {
    return this.request<DashboardAnnouncementDto>('/v1/dashboard/announcements', {
      method: 'POST',
      requireIdempotency: true,
      idempotencyKey: params.idempotencyKey,
      body: {
        text_ta: params.textTa,
        text_en: params.textEn,
      },
    });
  }

  decideProposal(
    proposalId: string,
    decision: 'approved' | 'dismissed',
  ): Promise<DashboardProposalItemDto> {
    return this.request<DashboardProposalItemDto>(
      `/v1/dashboard/proposals/${proposalId}/decide`,
      {
        method: 'POST',
        body: { decision },
      },
    );
  }

  updateGroup(input: UpdateGroupInput): Promise<DashboardGroupDto> {
    return this.request<DashboardGroupDto>('/v1/dashboard/group', {
      method: 'PATCH',
      body: input,
    });
  }

  aiChat(params: {
    message: string;
    sessionId?: string;
    history?: ChatHistoryTurnDto[];
    idempotencyKey?: string;
  }): Promise<AiChatResultDto> {
    return this.request<AiChatResultDto>('/v1/ai/chat', {
      method: 'POST',
      requireIdempotency: true,
      idempotencyKey: params.idempotencyKey,
      body: {
        message: params.message,
        ...(params.sessionId ? { session_id: params.sessionId } : {}),
        ...(params.history && params.history.length > 0 ? { history: params.history } : {}),
      },
    });
  }

  draftAnnouncement(params: {
    topic: string;
    idempotencyKey?: string;
  }): Promise<AiAnnouncementDraftDto> {
    return this.request<AiAnnouncementDraftDto>('/v1/ai/draft-announcement', {
      method: 'POST',
      requireIdempotency: true,
      idempotencyKey: params.idempotencyKey,
      body: {
        topic: params.topic,
      },
    });
  }

  async speechStt(params: {
    audioBlob: Blob;
    language: 'ta' | 'en';
    idempotencyKey?: string;
  }): Promise<SpeechSttResultDto> {
    const form = new FormData();
    form.append('audio', params.audioBlob, 'utt.wav');
    const headers: Record<string, string> = {
      'X-App-Version': this.appVersion,
      'X-Request-Id': makeId('req'),
      'Idempotency-Key': params.idempotencyKey ?? makeId('web_stt'),
    };
    const token = this.getAccessToken();
    if (token) {
      headers.Authorization = `Bearer ${token}`;
    }

    let response: Response;
    try {
      response = await fetch(
        `${this.baseUrl}/v1/speech/stt?language=${encodeURIComponent(params.language)}`,
        {
          method: 'POST',
          headers,
          body: form,
        },
      );
    } catch (err) {
      throw new ApiError({
        code: 'NETWORK_ERROR',
        message: err instanceof Error ? err.message : 'Network request failed',
        messageTa: 'இணைய இணைப்பு தோல்வியடைந்தது.',
        statusCode: 0,
        retryable: true,
      });
    }

    const text = await response.text();
    const parsed = text ? (JSON.parse(text) as unknown) : null;
    if (!response.ok) {
      const envelope = parsed as ApiErrorEnvelope | null;
      throw new ApiError({
        code: envelope?.error?.code ?? `HTTP_${response.status}`,
        message: envelope?.error?.message ?? `STT failed (${response.status})`,
        messageTa: envelope?.error?.message_ta ?? 'குரல் உணர்தல் தோல்வியடைந்தது.',
        statusCode: response.status,
        retryable: Boolean(envelope?.error?.retryable),
      });
    }
    return parsed as SpeechSttResultDto;
  }

  speechTts(params: {
    text: string;
    sourceLanguage: 'ta' | 'en';
    language: 'ta' | 'en';
    pace?: number;
    idempotencyKey?: string;
  }): Promise<SpeechTtsResultDto> {
    return this.request<SpeechTtsResultDto>('/v1/speech/tts', {
      method: 'POST',
      requireIdempotency: true,
      idempotencyKey: params.idempotencyKey,
      body: {
        text: params.text,
        source_language: params.sourceLanguage,
        language: params.language,
        pace: params.pace ?? 0.95,
      },
    });
  }

  runWorkflow(params: {
    workflow: WorkflowKind;
    orderId?: string;
    instruction?: string;
    inventoryItems?: InventoryItemDto[];
    idempotencyKey?: string;
  }): Promise<WorkflowRunResultDto> {
    return this.request<WorkflowRunResultDto>('/v1/ai/workflows/run', {
      method: 'POST',
      requireIdempotency: true,
      idempotencyKey: params.idempotencyKey,
      body: {
        workflow: params.workflow,
        ...(params.orderId ? { order_id: params.orderId } : {}),
        ...(params.instruction ? { instruction: params.instruction } : {}),
        ...(params.inventoryItems ? { inventory_items: params.inventoryItems } : {}),
      },
    });
  }

  async getInventory(): Promise<InventoryItemDto[]> {
    return loadInventoryItems();
  }

  async createInventoryItem(input: CreateInventoryInput): Promise<InventoryItemDto> {
    return addInventoryItemToStore(input);
  }

  async adjustInventoryItem(itemId: string, delta: number): Promise<InventoryItemDto> {
    return adjustInventoryInStore(itemId, delta);
  }
}
