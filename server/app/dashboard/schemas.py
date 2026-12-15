from __future__ import annotations

from pydantic import BaseModel, Field


class DashboardGroupOut(BaseModel):
    id: str
    name: str
    village: str
    district: str
    language: str
    cloud_ai_consented: bool


class DashboardKpisOut(BaseModel):
    active_orders_count: int
    group_progress_pct: int
    total_earnings_month_paise: int
    pending_payments_paise: int
    revenue_month_paise: int = 0


class DashboardProgressRowOut(BaseModel):
    member_id: str
    display_name: str
    display_name_ta: str
    order_id: str
    product_name: str
    assigned_units: int
    completed_units: int
    daily_rate_units: int
    remaining_units: int
    days_remaining: int
    eta_days: int | None
    risk: str


class DashboardActivityItemOut(BaseModel):
    id: str
    at: int
    actor_profile_id: str
    actor_name: str
    actor_kind: str
    action: str
    entity: str
    entity_id: str
    after_json: str | None


class DashboardProposalItemOut(BaseModel):
    id: str
    order_id: str | None
    kind: str
    status: str
    reason_ta: str
    reason_en: str
    created_at: int


class DashboardSummaryOut(BaseModel):
    group: DashboardGroupOut
    kpis: DashboardKpisOut
    production_progress: list[DashboardProgressRowOut]
    recent_activity: list[DashboardActivityItemOut]
    agent_inbox: list[DashboardProposalItemOut]
    last_synced_at_ms: int
    server_time_ms: int


class DashboardOrderSummaryOut(BaseModel):
    id: str
    product_name: str
    product_name_ta: str
    quantity: int
    completed_units: int
    progress_pct: int
    order_value_paise: int
    rate_paise_per_unit: int
    buyer_name: str
    deadline: str
    status: str
    created_at: int


class DashboardOrdersOut(BaseModel):
    items: list[DashboardOrderSummaryOut]


class DashboardAllocationLineOut(BaseModel):
    member_id: str
    member_name: str
    units: int
    prev_units: int | None
    delta: int
    reason_en: str
    reason_ta: str


class DashboardAllocationVersionOut(BaseModel):
    version: int
    created_at: int
    approved_by_name: str
    lines: list[DashboardAllocationLineOut]


class DashboardDailyProgressPointOut(BaseModel):
    work_date: str
    daily_units: int
    cumulative_units: int


class DashboardOrderDetailOut(BaseModel):
    order: DashboardOrderSummaryOut
    materials_paise: int
    other_expenses_paise: int
    days_elapsed: int
    days_remaining: int
    notes: str | None = None
    allocation_versions: list[DashboardAllocationVersionOut]
    daily_progress: list[DashboardDailyProgressPointOut]
    member_progress: list[DashboardProgressRowOut]
    activity: list[DashboardActivityItemOut]


class DashboardMemberItemOut(BaseModel):
    id: str
    display_name: str
    display_name_ta: str
    role: str
    daily_rate_units: int
    active: bool
    assigned_units: int
    completed_units: int
    total_earned_paise: int
    cloud_ai_consented: bool
    last_seen_at: int | None


class DashboardMembersOut(BaseModel):
    items: list[DashboardMemberItemOut]


class DashboardAuditOut(BaseModel):
    items: list[DashboardActivityItemOut]


class DashboardAnnouncementIn(BaseModel):
    text_ta: str = Field(min_length=1, max_length=1000)
    text_en: str = Field(min_length=1, max_length=1000)


class DashboardAnnouncementOut(BaseModel):
    id: str
    author_profile_id: str
    text_ta: str
    text_en: str
    created_at: int


class DashboardAnnouncementsOut(BaseModel):
    items: list[DashboardAnnouncementOut]


class CreateOrderIn(BaseModel):
    product_name: str = Field(min_length=1, max_length=200)
    product_name_ta: str = ""
    buyer_name: str = Field(min_length=1, max_length=200)
    buyer_phone: str | None = None
    quantity: int = Field(ge=1, le=100_000)
    rate_paise_per_unit: int = Field(ge=0)
    order_value_paise: int = Field(ge=0)
    materials_paise: int = Field(default=0, ge=0)
    other_expenses_paise: int = Field(default=0, ge=0)
    deadline: str = Field(min_length=8, max_length=16)
    notes: str | None = None
    auto_allocate: bool = True


class UpdateOrderIn(BaseModel):
    status: str | None = None
    buyer_name: str | None = None
    deadline: str | None = None
    notes: str | None = None


class AllocationLineIn(BaseModel):
    member_id: str = Field(min_length=1, max_length=64)
    units: int = Field(ge=0)
    reason_en: str = "Leader allocation"
    reason_ta: str = "தலைவர் ஒதுக்கீடு"


class UpdateAllocationIn(BaseModel):
    lines: list[AllocationLineIn]


class RecordProgressIn(BaseModel):
    member_id: str = Field(min_length=1, max_length=64)
    units: int = Field(ge=1, le=100_000)
    work_date: str | None = None
    notes: str | None = None


class CreateMemberIn(BaseModel):
    display_name: str = Field(min_length=1, max_length=200)
    display_name_ta: str = ""
    phone_e164: str = Field(min_length=6, max_length=32)
    role: str = "member"
    daily_rate_units: int = Field(default=2, ge=1, le=1000)
    cloud_ai_consented: bool = False


class UpdateMemberIn(BaseModel):
    display_name: str | None = None
    display_name_ta: str | None = None
    role: str | None = None
    daily_rate_units: int | None = Field(default=None, ge=1, le=1000)
    active: bool | None = None
    cloud_ai_consented: bool | None = None


class DecideProposalIn(BaseModel):
    decision: str = Field(pattern="^(approved|dismissed)$")


class UpdateGroupIn(BaseModel):
    name: str | None = None
    village: str | None = None
    district: str | None = None
    language: str | None = None
