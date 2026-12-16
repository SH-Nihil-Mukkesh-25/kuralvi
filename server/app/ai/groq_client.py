from __future__ import annotations

import io
import json
import time
import uuid
import wave
from pathlib import Path
from typing import Any, cast

import httpx
from fastapi import status
from groq import APIStatusError, APITimeoutError, AsyncGroq, RateLimitError
from groq.types.chat import ChatCompletionMessageParam
from groq.types.chat.completion_create_params import ResponseFormatResponseFormatJsonObject
from sqlalchemy.ext.asyncio import AsyncSession

from app.ai.guards import (
    AiBudgetManager,
    CircuitBreaker,
    CloudUnavailable,
    get_budget_manager,
    get_circuit_breaker,
    strip_json_fences,
    validate_and_ground_nlu,
)
from app.config import Settings, get_settings
from app.errors import AppError
from app.models import AiCall
from app.observability import (
    AI_CALLS_TOTAL,
    AI_COST_PAISE_TOTAL,
    AI_FALLBACK_TOTAL,
    AI_LATENCY_MS,
    get_logger,
)

logger = get_logger(__name__)
STT_TAMIL_PROMPT = "ஆர்டர், பைகள், நாட்கள், ரூபாய், முடித்தேன்"
PROMPTS_DIR = Path(__file__).resolve().parent / "prompts"
_JSON_RESPONSE_FORMAT: ResponseFormatResponseFormatJsonObject = {"type": "json_object"}


def load_prompt(name: str) -> str:
    """Load versioned markdown prompt body from server/app/ai/prompts/<name>.md."""
    raw = (PROMPTS_DIR / f"{name}.md").read_text(encoding="utf-8")
    if raw.startswith("---"):
        parts = raw.split("---", 2)
        if len(parts) == 3:
            return parts[2].strip()
    return raw.strip()


def _parse_retry_after(exc: RateLimitError) -> float:
    headers = getattr(getattr(exc, "response", None), "headers", None)
    if headers is None:
        return 60.0
    raw = headers.get("retry-after") or headers.get("Retry-After")
    if not raw:
        return 60.0
    try:
        return max(1.0, float(raw))
    except ValueError:
        return 60.0


def _estimate_cost_paise(tokens_in: int, tokens_out: int) -> int:
    # Conservative nominal cost tracking (integer paise, min 1 paise per cloud call)
    total = tokens_in + (tokens_out * 2)
    return max(1, (total + 999) // 1000)


class GroqGateway:
    """Groq gateway with primary/fallback models, breaker, budget & metadata logging."""

    def __init__(
        self,
        *,
        settings: Settings | None = None,
        budget: AiBudgetManager | None = None,
        breaker: CircuitBreaker | None = None,
        client: AsyncGroq | None = None,
    ) -> None:
        self.settings = settings or get_settings()
        self.budget = budget or get_budget_manager()
        self.breaker = breaker or get_circuit_breaker()
        self._injected_client = client

    def _build_client(self) -> AsyncGroq:
        if self._injected_client is not None:
            return self._injected_client
        if not self.settings.groq_api_key:
            raise CloudUnavailable("GROQ_API_KEY is not configured.")
        return AsyncGroq(
            api_key=self.settings.groq_api_key,
            timeout=8.0,
            max_retries=0,
        )

    @property
    def models(self) -> list[str]:
        primary = self.settings.groq_model_primary
        fallback = self.settings.groq_model_fallback
        if fallback and fallback != primary:
            return [primary, fallback]
        return [primary]

    async def _log_call(
        self,
        db: AsyncSession | None,
        *,
        group_id: str,
        kind: str,
        model: str,
        latency_ms: int,
        tokens_in: int,
        tokens_out: int,
        fallback: bool,
        result_label: str,
    ) -> None:
        cost_paise = _estimate_cost_paise(tokens_in, tokens_out) if result_label == "ok" else 0
        AI_CALLS_TOTAL.labels(provider="groq", kind=kind, result=result_label).inc()
        AI_LATENCY_MS.observe(latency_ms)
        if cost_paise > 0:
            AI_COST_PAISE_TOTAL.inc(cost_paise)
        if fallback:
            AI_FALLBACK_TOTAL.inc()

        logger.info(
            "ai_call_metadata",
            provider="groq",
            kind=kind,
            model=model,
            group_id=group_id,
            latency_ms=latency_ms,
            tokens_in=tokens_in,
            tokens_out=tokens_out,
            fallback=fallback,
            result=result_label,
        )
        if db is not None:
            db.add(
                AiCall(
                    id=f"aic_{uuid.uuid4().hex[:20]}",
                    group_id=group_id,
                    kind=kind,
                    provider="groq",
                    model=model,
                    latency_ms=latency_ms,
                    tokens_in=tokens_in,
                    tokens_out=tokens_out,
                    cost_paise=cost_paise,
                    fallback=fallback,
                    at=int(time.time() * 1000),
                )
            )

    async def extract_nlu(
        self,
        *,
        db: AsyncSession | None,
        group_id: str,
        utterance: str,
        lang_hint: str = "ta",
    ) -> dict[str, Any]:
        """Extract NLU slots matching shared/schemas/nlu.json + T-GROQ-3 number guard."""
        self.budget.check_and_reserve(group_id, estimated_paise=1)
        system_prompt = load_prompt("extraction")
        client = self._build_client()
        messages: list[ChatCompletionMessageParam] = [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": f"[{lang_hint}] {utterance}"},
        ]

        for idx, model in enumerate(self.models):
            if self.breaker.is_open(model):
                continue
            started = time.perf_counter()
            fallback_used = idx > 0
            try:
                resp = await client.chat.completions.create(
                    model=model,
                    messages=messages,
                    temperature=0,
                    response_format=_JSON_RESPONSE_FORMAT,
                    max_tokens=300,
                )
                latency_ms = int((time.perf_counter() - started) * 1000)
                content = resp.choices[0].message.content or ""
                grounded = validate_and_ground_nlu(content, utterance)
                usage = getattr(resp, "usage", None)
                tokens_in = int(getattr(usage, "prompt_tokens", 0) or 0)
                tokens_out = int(getattr(usage, "completion_tokens", 0) or 0)
                self.breaker.record_success(model)
                await self._log_call(
                    db,
                    group_id=group_id,
                    kind="extract",
                    model=model,
                    latency_ms=latency_ms,
                    tokens_in=tokens_in,
                    tokens_out=tokens_out,
                    fallback=fallback_used,
                    result_label="ok",
                )
                return {
                    **grounded,
                    "provider": f"groq:{model}",
                    "latency_ms": latency_ms,
                }
            except RateLimitError as exc:
                latency_ms = int((time.perf_counter() - started) * 1000)
                retry_s = _parse_retry_after(exc)
                self.breaker.cool_down(model, retry_s)
                await self._log_call(
                    db,
                    group_id=group_id,
                    kind="extract",
                    model=model,
                    latency_ms=latency_ms,
                    tokens_in=0,
                    tokens_out=0,
                    fallback=fallback_used,
                    result_label="rate_limited",
                )
            except (
                APITimeoutError,
                APIStatusError,
                httpx.HTTPError,
                ValueError,
                json.JSONDecodeError,
            ):
                latency_ms = int((time.perf_counter() - started) * 1000)
                self.breaker.record_failure(model)
                await self._log_call(
                    db,
                    group_id=group_id,
                    kind="extract",
                    model=model,
                    latency_ms=latency_ms,
                    tokens_in=0,
                    tokens_out=0,
                    fallback=fallback_used,
                    result_label="error",
                )

        raise CloudUnavailable("All Groq models failed or circuit breakers are open.")

    async def chat_json(
        self,
        *,
        db: AsyncSession | None,
        group_id: str,
        kind: str,
        messages: list[dict[str, str]],
        max_tokens: int = 350,
    ) -> tuple[str, str, int]:
        """Run JSON-mode completion across Groq models; returns (content, model, ms)."""
        self.budget.check_and_reserve(group_id, estimated_paise=1)
        client = self._build_client()

        for idx, model in enumerate(self.models):
            if self.breaker.is_open(model):
                continue
            started = time.perf_counter()
            fallback_used = idx > 0
            try:
                resp = await client.chat.completions.create(
                    model=model,
                    messages=cast(list[ChatCompletionMessageParam], messages),
                    temperature=0,
                    response_format=_JSON_RESPONSE_FORMAT,
                    max_tokens=max_tokens,
                )
                latency_ms = int((time.perf_counter() - started) * 1000)
                content = strip_json_fences(resp.choices[0].message.content or "")
                usage = getattr(resp, "usage", None)
                tokens_in = int(getattr(usage, "prompt_tokens", 0) or 0)
                tokens_out = int(getattr(usage, "completion_tokens", 0) or 0)
                self.breaker.record_success(model)
                await self._log_call(
                    db,
                    group_id=group_id,
                    kind=kind,
                    model=model,
                    latency_ms=latency_ms,
                    tokens_in=tokens_in,
                    tokens_out=tokens_out,
                    fallback=fallback_used,
                    result_label="ok",
                )
                return content, model, latency_ms
            except RateLimitError as exc:
                latency_ms = int((time.perf_counter() - started) * 1000)
                self.breaker.cool_down(model, _parse_retry_after(exc))
                await self._log_call(
                    db,
                    group_id=group_id,
                    kind=kind,
                    model=model,
                    latency_ms=latency_ms,
                    tokens_in=0,
                    tokens_out=0,
                    fallback=fallback_used,
                    result_label="rate_limited",
                )
            except (APITimeoutError, APIStatusError, httpx.HTTPError, ValueError):
                latency_ms = int((time.perf_counter() - started) * 1000)
                self.breaker.record_failure(model)
                await self._log_call(
                    db,
                    group_id=group_id,
                    kind=kind,
                    model=model,
                    latency_ms=latency_ms,
                    tokens_in=0,
                    tokens_out=0,
                    fallback=fallback_used,
                    result_label="error",
                )

        raise CloudUnavailable("All Groq models failed or circuit breakers are open.")

    async def explain_text(
        self,
        *,
        db: AsyncSession | None,
        group_id: str,
        text: str,
        language: str = "ta",
    ) -> tuple[str, str, int]:
        """Paraphrase explanation in simple Tamil/English; returns (text, model, latency_ms)."""
        self.budget.check_and_reserve(group_id, estimated_paise=1)
        system_prompt = load_prompt("explanation")
        client = self._build_client()
        messages: list[ChatCompletionMessageParam] = [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": f"language={language}\n{text}"},
        ]

        for idx, model in enumerate(self.models):
            if self.breaker.is_open(model):
                continue
            started = time.perf_counter()
            fallback_used = idx > 0
            try:
                resp = await client.chat.completions.create(
                    model=model,
                    messages=messages,
                    temperature=0,
                    max_tokens=220,
                )
                latency_ms = int((time.perf_counter() - started) * 1000)
                out_text = (resp.choices[0].message.content or "").strip()
                usage = getattr(resp, "usage", None)
                tokens_in = int(getattr(usage, "prompt_tokens", 0) or 0)
                tokens_out = int(getattr(usage, "completion_tokens", 0) or 0)
                self.breaker.record_success(model)
                await self._log_call(
                    db,
                    group_id=group_id,
                    kind="explain",
                    model=model,
                    latency_ms=latency_ms,
                    tokens_in=tokens_in,
                    tokens_out=tokens_out,
                    fallback=fallback_used,
                    result_label="ok",
                )
                return out_text, model, latency_ms
            except RateLimitError as exc:
                latency_ms = int((time.perf_counter() - started) * 1000)
                self.breaker.cool_down(model, _parse_retry_after(exc))
                await self._log_call(
                    db,
                    group_id=group_id,
                    kind="explain",
                    model=model,
                    latency_ms=latency_ms,
                    tokens_in=0,
                    tokens_out=0,
                    fallback=fallback_used,
                    result_label="rate_limited",
                )
            except (APITimeoutError, APIStatusError, httpx.HTTPError, ValueError):
                latency_ms = int((time.perf_counter() - started) * 1000)
                self.breaker.record_failure(model)
                await self._log_call(
                    db,
                    group_id=group_id,
                    kind="explain",
                    model=model,
                    latency_ms=latency_ms,
                    tokens_in=0,
                    tokens_out=0,
                    fallback=fallback_used,
                    result_label="error",
                )

        raise CloudUnavailable("Groq explanation unavailable.")

    async def transcribe_audio(
        self,
        *,
        db: AsyncSession | None,
        group_id: str,
        audio_bytes: bytes,
        filename: str = "utt.wav",
        language: str = "ta",
    ) -> dict[str, Any]:
        """Transcribe <=15 s 16 kHz mono audio using Groq Whisper (Tamil adds a vocabulary hint)."""
        if not audio_bytes or len(audio_bytes) > 1_048_576:
            raise AppError(
                code="VALIDATION_ERROR",
                message="Audio upload must be non-empty and <= 1 MB.",
                message_ta="ஒலிப்பதிவு 1 MB-க்குள் இருக்க வேண்டும்.",
                status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            )

        if audio_bytes[:4] == b"RIFF":
            try:
                with wave.open(io.BytesIO(audio_bytes), "rb") as wf:
                    channels = wf.getnchannels()
                    rate = wf.getframerate()
                    frames = wf.getnframes()
                    duration_s = frames / float(rate or 1)
            except wave.Error as exc:
                raise AppError(
                    code="VALIDATION_ERROR",
                    message="Malformed WAV audio file.",
                    message_ta="தவறான WAV ஒலி கோப்பு.",
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                ) from exc

            if channels != 1 or rate != 16000 or duration_s > 15.0:
                raise AppError(
                    code="VALIDATION_ERROR",
                    message="Audio must be 16 kHz mono WAV and <= 15 seconds.",
                    message_ta="ஒலி 16 kHz mono மற்றும் 15 வினாடிகளுக்குள் இருக்க வேண்டும்.",
                    status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
                    details={
                        "channels": channels,
                        "sample_rate": rate,
                        "duration_s": round(duration_s, 2),
                    },
                )

        self.budget.check_and_reserve(group_id, estimated_paise=1)
        stt_model = self.settings.groq_stt_model
        if self.breaker.is_open(stt_model):
            raise CloudUnavailable("Groq STT circuit breaker is open.")

        client = self._build_client()
        started = time.perf_counter()
        try:
            resp = await client.audio.transcriptions.create(
                file=(filename, audio_bytes),
                model=stt_model,
                language=language,
                temperature=0,
                response_format="verbose_json",
                prompt=STT_TAMIL_PROMPT if language == "ta" else "",
            )
            latency_ms = int((time.perf_counter() - started) * 1000)
            transcript = str(getattr(resp, "text", "") or "").strip()
            self.breaker.record_success(stt_model)
            await self._log_call(
                db,
                group_id=group_id,
                kind="stt",
                model=stt_model,
                latency_ms=latency_ms,
                tokens_in=0,
                tokens_out=0,
                fallback=False,
                result_label="ok",
            )
            return {
                "transcript": transcript,
                "confidence": 0.88 if transcript else 0.0,
                "provider": f"groq:{stt_model}",
                "latency_ms": latency_ms,
            }
        except RateLimitError as exc:
            latency_ms = int((time.perf_counter() - started) * 1000)
            self.breaker.cool_down(stt_model, _parse_retry_after(exc))
            await self._log_call(
                db,
                group_id=group_id,
                kind="stt",
                model=stt_model,
                latency_ms=latency_ms,
                tokens_in=0,
                tokens_out=0,
                fallback=False,
                result_label="rate_limited",
            )
            raise CloudUnavailable("Groq STT rate limited.") from exc
        except (APITimeoutError, APIStatusError, httpx.HTTPError, ValueError) as exc:
            latency_ms = int((time.perf_counter() - started) * 1000)
            self.breaker.record_failure(stt_model)
            await self._log_call(
                db,
                group_id=group_id,
                kind="stt",
                model=stt_model,
                latency_ms=latency_ms,
                tokens_in=0,
                tokens_out=0,
                fallback=False,
                result_label="error",
            )
            raise CloudUnavailable("Groq STT failed.") from exc
