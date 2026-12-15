"""Speech in six languages: Sarvam first, Groq Whisper as the STT fallback."""

from __future__ import annotations

import io
import wave
from typing import Any

from fastapi import status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.ai.groq_client import GroqGateway
from app.ai.guards import CloudUnavailable, explanation_numbers_match
from app.ai.sarvam_client import PROVIDER, SarvamGateway
from app.auth.deps import CurrentUser
from app.errors import AppError
from app.models import Member

MAX_AUDIO_BYTES = 1_048_576
MAX_AUDIO_MS = 15_000
SAMPLE_RATE = 16_000
# The command rules on the phone understand Tamil and English only.
COMMAND_LANGUAGES = frozenset({"ta", "en"})
# Sarvam reports no confidence; same nominal value the Groq path uses.
NOMINAL_CONFIDENCE = 0.88
PROXY_ROLES = frozenset({"leader", "operator"})


def _audio_error(message: str, message_ta: str, details: dict[str, Any] | None = None) -> AppError:
    return AppError(
        code="VALIDATION_ERROR",
        message=message,
        message_ta=message_ta,
        status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
        details=details or {},
    )


def wav_duration_ms(audio_bytes: bytes) -> int:
    """Validate a 16 kHz mono WAV of at most 15 seconds and return its length."""
    if not audio_bytes or len(audio_bytes) > MAX_AUDIO_BYTES:
        raise _audio_error(
            "Audio upload must be non-empty and <= 1 MB.",
            "ஒலிப்பதிவு 1 MB-க்குள் இருக்க வேண்டும்.",
        )
    try:
        with wave.open(io.BytesIO(audio_bytes), "rb") as wf:
            channels, rate, frames = wf.getnchannels(), wf.getframerate(), wf.getnframes()
    except (wave.Error, EOFError) as exc:
        raise _audio_error("Malformed WAV audio file.", "தவறான WAV ஒலி கோப்பு.") from exc
    duration_ms = frames * 1000 // (rate or 1)
    if channels != 1 or rate != SAMPLE_RATE or duration_ms > MAX_AUDIO_MS:
        raise _audio_error(
            "Audio must be 16 kHz mono WAV and <= 15 seconds.",
            "ஒலி 16 kHz mono மற்றும் 15 வினாடிகளுக்குள் இருக்க வேண்டும்.",
            {"channels": channels, "sample_rate": rate, "duration_ms": duration_ms},
        )
    return duration_ms


async def resolve_speaker_id(
    db: AsyncSession, *, user: CurrentUser, speaker_id: str | None
) -> str:
    """Whose consent applies. On a shared phone the leader's session carries other members."""
    if speaker_id is None or speaker_id == user.profile_id:
        return user.profile_id
    in_group = (
        await db.execute(
            select(Member.id).where(
                Member.id == speaker_id,
                Member.group_id == user.group_id,
                Member.deleted_at.is_(None),
            )
        )
    ).scalar_one_or_none()
    if user.role not in PROXY_ROLES or in_group is None:
        raise AppError(
            code="FORBIDDEN",
            message="You cannot use speech on behalf of this member.",
            message_ta="இந்த உறுப்பினருக்காக குரல் வசதியைப் பயன்படுத்த முடியாது.",
            status_code=status.HTTP_403_FORBIDDEN,
        )
    return speaker_id


async def transcribe_speech(
    db: AsyncSession, *, group_id: str, audio_bytes: bytes, filename: str, language: str
) -> dict[str, Any]:
    sarvam = SarvamGateway()
    if not sarvam.configured:
        return await _groq_transcribe(
            db, group_id=group_id, audio_bytes=audio_bytes, filename=filename, language=language
        )
    duration_ms = wav_duration_ms(audio_bytes)
    try:
        transcript, latency_ms = await sarvam.transcribe(
            db=db,
            group_id=group_id,
            audio_bytes=audio_bytes,
            duration_ms=duration_ms,
            language=language,
        )
    except CloudUnavailable:
        return await _groq_transcribe(
            db, group_id=group_id, audio_bytes=audio_bytes, filename=filename, language=language
        )
    return {
        "transcript": transcript,
        "confidence": NOMINAL_CONFIDENCE if transcript else 0.0,
        "provider": f"{PROVIDER}:{sarvam.settings.sarvam_stt_model}",
        "latency_ms": latency_ms,
        "language": language,
        "command_text": await _command_text(
            sarvam, db, group_id=group_id, transcript=transcript, language=language
        ),
    }


async def _groq_transcribe(
    db: AsyncSession, *, group_id: str, audio_bytes: bytes, filename: str, language: str
) -> dict[str, Any]:
    result = await GroqGateway().transcribe_audio(
        db=db,
        group_id=group_id,
        audio_bytes=audio_bytes,
        filename=filename,
        language=language,
    )
    is_command_language = language in COMMAND_LANGUAGES
    return {
        **result,
        "language": language,
        "command_text": result["transcript"] if is_command_language else None,
    }


async def _command_text(
    sarvam: SarvamGateway, db: AsyncSession, *, group_id: str, transcript: str, language: str
) -> str | None:
    """English wording for the command rules, or None when its numbers cannot be trusted."""
    if not transcript or language in COMMAND_LANGUAGES:
        return transcript or None
    try:
        english = await sarvam.translate(
            db=db, group_id=group_id, text=transcript, source=language, target="en"
        )
    except (CloudUnavailable, AppError):
        return None
    return english if explanation_numbers_match(transcript, english) else None


async def synthesize_speech(
    db: AsyncSession, *, group_id: str, text: str, source: str, target: str, pace: float
) -> dict[str, Any]:
    """Speak [text] in [target]. A translation that changes any number is never spoken."""
    sarvam = SarvamGateway()
    spoken, language = text, source
    if source != target:
        try:
            translated = await sarvam.translate(
                db=db, group_id=group_id, text=text, source=source, target=target
            )
            if explanation_numbers_match(text, translated):
                spoken, language = translated, target
        except CloudUnavailable:
            pass  # The original wording is still correct, so speak that.
    audio_base64, latency_ms = await sarvam.synthesize(
        db=db, group_id=group_id, text=spoken, language=language, pace=pace
    )
    return {
        "audio_base64": audio_base64,
        "mime_type": "audio/wav",
        "language": language,
        "spoken_text": spoken,
        "provider": f"{PROVIDER}:{sarvam.settings.sarvam_tts_model}",
        "latency_ms": latency_ms,
    }
