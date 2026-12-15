"""Sarvam AI speech gateway (server-side only): STT, TTS and the translation both need."""

from __future__ import annotations

import time
import uuid
from dataclasses import dataclass
from typing import Any

import httpx
from sqlalchemy.ext.asyncio import AsyncSession

from app.ai.guards import (
    AiBudgetManager,
    CircuitBreaker,
    CloudUnavailable,
    get_budget_manager,
    get_circuit_breaker,
)
from app.config import Settings, get_settings
from app.models import AiCall
from app.observability import AI_CALLS_TOTAL, AI_COST_PAISE_TOTAL, AI_LATENCY_MS, get_logger

logger = get_logger(__name__)

PROVIDER = "sarvam"
# Speech languages offered to members, by short code.
SARVAM_LOCALES: dict[str, str] = {
    "ta": "ta-IN",
    "hi": "hi-IN",
    "en": "en-IN",
    "ml": "ml-IN",
    "kn": "kn-IN",
    "te": "te-IN",
}
# List prices (docs/22): STT Rs 0.49 per minute, TTS Rs 3 and translate Rs 2 per 1,000 chars.
STT_PAISE_PER_MINUTE = 49
TTS_PAISE_PER_1000_CHARS = 300
TRANSLATE_PAISE_PER_1000_CHARS = 200
QUOTA_COOL_DOWN_SECONDS = 600.0
DEFAULT_RETRY_AFTER_SECONDS = 60.0
TIMEOUT_SECONDS = 12.0


@dataclass(frozen=True)
class SarvamResult:
    body: dict[str, Any]
    latency_ms: int


def _ceil_div(amount: int, per: int) -> int:
    return max(1, (amount + per - 1) // per)


def _retry_after(response: httpx.Response) -> float:
    try:
        return max(1.0, float(response.headers.get("retry-after", "")))
    except ValueError:
        return DEFAULT_RETRY_AFTER_SECONDS


class SarvamGateway:
    def __init__(
        self,
        *,
        settings: Settings | None = None,
        budget: AiBudgetManager | None = None,
        breaker: CircuitBreaker | None = None,
    ) -> None:
        self.settings = settings or get_settings()
        self.budget = budget or get_budget_manager()
        self.breaker = breaker or get_circuit_breaker()

    @property
    def configured(self) -> bool:
        return bool(self.settings.sarvam_api_key)

    async def transcribe(
        self,
        *,
        db: AsyncSession,
        group_id: str,
        audio_bytes: bytes,
        duration_ms: int,
        language: str,
    ) -> tuple[str, int]:
        """Return the transcript in the spoken language's own script, and the latency."""
        model = self.settings.sarvam_stt_model
        result = await self._post(
            db=db,
            group_id=group_id,
            path="/speech-to-text",
            kind="stt",
            model=model,
            cost_paise=_ceil_div(duration_ms * STT_PAISE_PER_MINUTE, 60_000),
            files={"file": ("utt.wav", audio_bytes, "audio/wav")},
            data={
                "model": model,
                "mode": "transcribe",
                "language_code": SARVAM_LOCALES[language],
            },
        )
        return str(result.body.get("transcript") or "").strip(), result.latency_ms

    async def synthesize(
        self, *, db: AsyncSession, group_id: str, text: str, language: str, pace: float
    ) -> tuple[str, int]:
        """Return base64 WAV audio and the latency."""
        model = self.settings.sarvam_tts_model
        result = await self._post(
            db=db,
            group_id=group_id,
            path="/text-to-speech",
            kind="tts",
            model=model,
            cost_paise=_ceil_div(len(text) * TTS_PAISE_PER_1000_CHARS, 1000),
            json={
                "text": text,
                "language_code": SARVAM_LOCALES[language],
                "model": model,
                "speaker": self.settings.sarvam_tts_speaker,
                "pace": pace,
                "speech_sample_rate": 22050,
                "output_audio_codec": "wav",
            },
        )
        audios = result.body.get("audios")
        if not isinstance(audios, list) or not audios or not isinstance(audios[0], str):
            raise CloudUnavailable("Sarvam returned no audio.")
        return audios[0], result.latency_ms

    async def translate(
        self, *, db: AsyncSession, group_id: str, text: str, source: str, target: str
    ) -> str:
        model = self.settings.sarvam_translate_model
        result = await self._post(
            db=db,
            group_id=group_id,
            path="/translate",
            kind="translate",
            model=model,
            cost_paise=_ceil_div(len(text) * TRANSLATE_PAISE_PER_1000_CHARS, 1000),
            json={
                "input": text,
                "source_language_code": SARVAM_LOCALES[source],
                "target_language_code": SARVAM_LOCALES[target],
                "model": model,
                "mode": "formal",
                "numerals_format": "international",
            },
        )
        translated = str(result.body.get("translated_text") or "").strip()
        if not translated:
            raise CloudUnavailable("Sarvam returned no translation.")
        return translated

    async def _post(
        self,
        *,
        db: AsyncSession,
        group_id: str,
        path: str,
        kind: str,
        model: str,
        cost_paise: int,
        **request: Any,
    ) -> SarvamResult:
        if not self.configured:
            raise CloudUnavailable("SARVAM_API_KEY is not configured.")
        target = f"{PROVIDER}:{model}"
        if self.breaker.is_open(target):
            raise CloudUnavailable("Sarvam circuit breaker is open.")
        self.budget.reserve_speech(group_id, estimated_paise=cost_paise)

        started = time.perf_counter()
        result_label = "error"
        try:
            async with httpx.AsyncClient(
                base_url=self.settings.sarvam_base_url, timeout=TIMEOUT_SECONDS
            ) as client:
                response = await client.post(
                    path,
                    headers={"api-subscription-key": self.settings.sarvam_api_key},
                    **request,
                )
            if response.status_code in (402, 429):
                result_label = "rate_limited"
                delay = (
                    QUOTA_COOL_DOWN_SECONDS
                    if response.status_code == 402
                    else _retry_after(response)
                )
                self.breaker.cool_down(target, delay)
                raise CloudUnavailable(f"Sarvam refused with {response.status_code}.")
            response.raise_for_status()
            body = response.json()
            if not isinstance(body, dict):
                raise ValueError("Sarvam response must be a JSON object.")
            self.breaker.record_success(target)
            result_label = "ok"
            return SarvamResult(body, int((time.perf_counter() - started) * 1000))
        except (httpx.HTTPError, ValueError) as exc:
            self.breaker.record_failure(target)
            raise CloudUnavailable(f"Sarvam {kind} failed.") from exc
        finally:
            self._log_call(
                db,
                group_id=group_id,
                kind=kind,
                model=model,
                latency_ms=int((time.perf_counter() - started) * 1000),
                cost_paise=cost_paise if result_label == "ok" else 0,
                result_label=result_label,
            )

    def _log_call(
        self,
        db: AsyncSession,
        *,
        group_id: str,
        kind: str,
        model: str,
        latency_ms: int,
        cost_paise: int,
        result_label: str,
    ) -> None:
        """Metadata only: never the audio, the words or the key."""
        AI_CALLS_TOTAL.labels(provider=PROVIDER, kind=kind, result=result_label).inc()
        AI_LATENCY_MS.observe(latency_ms)
        if cost_paise > 0:
            AI_COST_PAISE_TOTAL.inc(cost_paise)
        logger.info(
            "ai_call_metadata",
            provider=PROVIDER,
            kind=kind,
            model=model,
            group_id=group_id,
            latency_ms=latency_ms,
            result=result_label,
        )
        db.add(
            AiCall(
                id=f"aic_{uuid.uuid4().hex[:20]}",
                group_id=group_id,
                kind=kind,
                provider=PROVIDER,
                model=model,
                latency_ms=latency_ms,
                tokens_in=0,
                tokens_out=0,
                cost_paise=cost_paise,
                fallback=False,
                at=int(time.time() * 1000),
            )
        )
