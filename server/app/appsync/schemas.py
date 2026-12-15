from __future__ import annotations

from typing import Annotated, Literal

from pydantic import BaseModel, Field

MAX_OPS_PER_REQUEST = 100

OpId = Annotated[str, Field(min_length=8, max_length=64)]
EntityId = Annotated[str, Field(min_length=1, max_length=64)]


class AppGroupOut(BaseModel):
    id: str
    name: str
    village: str
    district: str
    state: str
    leader_id: str


class AppMemberOut(BaseModel):
    id: str
    display_name: str
    display_name_ta: str
    role: str
    skills: list[str]
    phone_e164: str
    active: bool
    cloud_ai_consented: bool


class AppAllocationOut(BaseModel):
    member_id: str
    assigned_units: int
    completed_units: int


class AppOrderOut(BaseModel):
    id: str
    product_name: str
    product_name_ta: str
    quantity: int
    unit: str
    rate_paise_per_unit: int
    order_value_paise: int
    buyer_name: str
    created_at: int
    deadline: str
    completed_at: int | None
    status: Literal["draft", "active", "completed"]
    intake_channel: str
    transcript: str | None
    notes: str | None
    allocations: list[AppAllocationOut]


class AppPaymentOut(BaseModel):
    id: str
    order_id: str
    member_id: str
    amount_paise: int
    status: Literal["paid", "due"]
    paid_at: int | None
    method: str


class AppProgressOut(BaseModel):
    id: str
    order_id: str
    member_id: str
    units: int
    transcript: str
    reported_at: int


class AppAnnouncementOut(BaseModel):
    id: str
    text_ta: str
    text_en: str
    created_at: int


class AppActivityOut(BaseModel):
    id: str
    at: int
    action: str
    order_id: str | None
    member_id: str | None
    units: int | None
    amount_paise: int | None


class AppSnapshotOut(BaseModel):
    server_time_ms: int
    group: AppGroupOut
    members: list[AppMemberOut]
    orders: list[AppOrderOut]
    payments: list[AppPaymentOut]
    progress: list[AppProgressOut]
    announcements: list[AppAnnouncementOut]
    activity: list[AppActivityOut]


class AppAllocationIn(BaseModel):
    member_id: EntityId
    units: int = Field(ge=0, le=100_000)


class CreateOrderOp(BaseModel):
    type: Literal["create_order"]
    op_id: OpId
    order_id: EntityId
    product_name: str = Field(min_length=1, max_length=200)
    product_name_ta: str = Field(default="", max_length=200)
    quantity: int = Field(ge=1, le=100_000)
    unit: str = Field(default="pcs", min_length=1, max_length=32)
    rate_paise_per_unit: int = Field(ge=0)
    order_value_paise: int = Field(ge=0)
    buyer_name: str = Field(default="", max_length=200)
    deadline: str = Field(pattern=r"^\d{4}-\d{2}-\d{2}$")
    created_at: int = Field(ge=0)
    is_draft: bool = False
    by_voice: bool = False
    transcript: str | None = Field(default=None, max_length=2000)
    notes: str | None = Field(default=None, max_length=2000)
    allocations: list[AppAllocationIn] = Field(default_factory=list, max_length=200)


class SaveAllocationOp(BaseModel):
    type: Literal["save_allocation"]
    op_id: OpId
    order_id: EntityId
    allocations: list[AppAllocationIn] = Field(max_length=200)


class CancelOrderOp(BaseModel):
    type: Literal["cancel_order"]
    op_id: OpId
    order_id: EntityId


class UpdateOrderOp(BaseModel):
    type: Literal["update_order"]
    op_id: OpId
    order_id: EntityId
    buyer_name: str = Field(max_length=200)
    rate_paise_per_unit: int = Field(ge=0)
    order_value_paise: int = Field(ge=0)
    deadline: str = Field(pattern=r"^\d{4}-\d{2}-\d{2}$")
    notes: str | None = Field(default=None, max_length=2000)


class CompleteOrderOp(BaseModel):
    type: Literal["complete_order"]
    op_id: OpId
    order_id: EntityId


class AddProgressOp(BaseModel):
    type: Literal["add_progress"]
    op_id: OpId
    order_id: EntityId
    member_id: EntityId
    units: int = Field(ge=1, le=100_000)
    transcript: str = Field(default="", max_length=2000)
    reported_at: int = Field(ge=0)


class PayMemberOp(BaseModel):
    type: Literal["pay_member"]
    op_id: OpId
    order_id: EntityId
    member_id: EntityId | None = None


class AddMemberOp(BaseModel):
    type: Literal["add_member"]
    op_id: OpId
    member_id: EntityId
    display_name: str = Field(min_length=1, max_length=200)
    phone: str = Field(min_length=6, max_length=32)
    skills: list[str] = Field(default_factory=list, max_length=20)


class SetConsentOp(BaseModel):
    """Records one member's own yes or no to cloud voice, taken on the phone."""

    type: Literal["set_consent"]
    op_id: OpId
    member_id: EntityId
    granted: bool


AppOp = Annotated[
    CreateOrderOp
    | SaveAllocationOp
    | CancelOrderOp
    | UpdateOrderOp
    | CompleteOrderOp
    | AddProgressOp
    | PayMemberOp
    | AddMemberOp
    | SetConsentOp,
    Field(discriminator="type"),
]


class AppOpsIn(BaseModel):
    ops: list[AppOp] = Field(min_length=1, max_length=MAX_OPS_PER_REQUEST)


class AppOpResultOut(BaseModel):
    op_id: str
    status: Literal["applied", "duplicate", "rejected"]
    error_code: str | None = None
    # Set when the server had to renumber an order created offline.
    order_id: str | None = None


class AppOpsOut(BaseModel):
    results: list[AppOpResultOut]
    snapshot: AppSnapshotOut
