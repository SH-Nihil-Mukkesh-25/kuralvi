from __future__ import annotations

from typing import Any, Literal

from pydantic import BaseModel, Field


class AiExtractIn(BaseModel):
    utterance: str = Field(min_length=1, max_length=2000)
    lang_hint: str = Field(default="ta", max_length=16)
    expected_intents: list[str] = Field(default_factory=list)
    context: dict[str, Any] = Field(default_factory=dict)


class AiExtractOut(BaseModel):
    intent: str
    confidence: float
    slots: dict[str, Any]
    missing: list[str]
    provider: str
    latency_ms: int


class AiExplainIn(BaseModel):
    text: str = Field(min_length=1, max_length=2000)
    language: str = Field(default="ta", max_length=16)


class AiExplainOut(BaseModel):
    text: str
    ai_explanation: bool
    fallback: bool
    provider: str
    latency_ms: int


SpeechLanguage = Literal["ta", "hi", "en", "ml", "kn", "te"]


class SpeechSttOut(BaseModel):
    transcript: str
    confidence: float
    provider: str
    latency_ms: int
    language: SpeechLanguage = "ta"
    # Tamil or English wording for the phone's command rules; null when unavailable.
    command_text: str | None = None


class SpeechTtsIn(BaseModel):
    text: str = Field(min_length=1, max_length=900)
    source_language: Literal["ta", "en"] = "ta"
    language: SpeechLanguage = "ta"
    pace: float = Field(default=0.9, ge=0.5, le=2.0)
    speaker_id: str | None = Field(default=None, max_length=64)


class SpeechTtsOut(BaseModel):
    audio_base64: str
    mime_type: str
    # What was really spoken: the source language when translation was not safe.
    language: SpeechLanguage
    spoken_text: str
    provider: str
    latency_ms: int


class ChatTurnIn(BaseModel):
    role: Literal["user", "assistant"]
    content: str = Field(min_length=1, max_length=2000)


class AiChatIn(BaseModel):
    message: str = Field(min_length=1, max_length=2000)
    session_id: str | None = Field(default=None, max_length=128)
    history: list[ChatTurnIn] = Field(default_factory=list, max_length=16)


class AiChatOut(BaseModel):
    answer_ta: str
    answer_en: str
    citations: list[str]
    suggest_plan: dict[str, Any] | None = None
    proposal_id: str | None = None
    tools_used: list[str] = Field(default_factory=list)
    workflow_result: WorkflowRunOut | None = None
    provider: str
    latency_ms: int


class AiAnnouncementDraftIn(BaseModel):
    topic: str = Field(min_length=1, max_length=500)


class AiAnnouncementDraftOut(BaseModel):
    text_ta: str
    text_en: str
    provider: str
    latency_ms: int


WorkflowKind = Literal[
    "deadline_rescue",
    "daily_checkin",
    "smart_order",
    "payout_prep",
    "voice_batch_progress",
    "order_closeout",
    "inventory_restock",
    "buyer_quote_guard",
    "quorum_chaser",
    "weekly_report",
]


class WorkflowStepOut(BaseModel):
    agent: str
    label_en: str
    label_ta: str
    detail_en: str
    detail_ta: str
    status: Literal["done", "warning", "ready"] = "done"


class WorkflowRunIn(BaseModel):
    workflow: WorkflowKind
    order_id: str | None = Field(default=None, max_length=64)
    instruction: str | None = Field(default=None, max_length=1000)
    inventory_items: list[dict[str, Any]] | None = None


class WorkflowRunOut(BaseModel):
    workflow: WorkflowKind
    title_en: str
    title_ta: str
    summary_en: str
    summary_ta: str
    steps: list[WorkflowStepOut]
    proposal_id: str | None = None
    proposal_kind: str | None = None
    action_label_en: str
    action_label_ta: str
    preview: dict[str, Any] = Field(default_factory=dict)
    clicks_saved: int = 0
    provider: str = "deterministic"
    latency_ms: int = 0
