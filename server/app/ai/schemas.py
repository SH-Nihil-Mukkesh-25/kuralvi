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


class AiChatIn(BaseModel):
    message: str = Field(min_length=1, max_length=2000)
    session_id: str | None = Field(default=None, max_length=128)


class AiChatOut(BaseModel):
    answer_ta: str
    answer_en: str
    citations: list[str]
    suggest_plan: dict[str, Any] | None = None
    proposal_id: str | None = None
    provider: str
    latency_ms: int


class AiAnnouncementDraftIn(BaseModel):
    topic: str = Field(min_length=1, max_length=500)


class AiAnnouncementDraftOut(BaseModel):
    text_ta: str
    text_en: str
    provider: str
    latency_ms: int
