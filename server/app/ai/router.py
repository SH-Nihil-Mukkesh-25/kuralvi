from __future__ import annotations

from email.parser import BytesParser
from email.policy import default as email_default
from typing import Annotated

from fastapi import APIRouter, Depends, Query, Request, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.ai.coordinator import CoordinatorService
from app.ai.groq_client import GroqGateway
from app.ai.guards import (
    CloudUnavailable,
    explanation_numbers_match,
    require_cloud_ai_consent,
)
from app.ai.schemas import (
    AiAnnouncementDraftIn,
    AiAnnouncementDraftOut,
    AiChatIn,
    AiChatOut,
    AiExplainIn,
    AiExplainOut,
    AiExtractIn,
    AiExtractOut,
    SpeechLanguage,
    SpeechSttOut,
    SpeechTtsIn,
    SpeechTtsOut,
    WorkflowRunIn,
    WorkflowRunOut,
)
from app.ai.speech import resolve_speaker_id, synthesize_speech, transcribe_speech
from app.ai.workflows import run_agentic_workflow
from app.auth.deps import CurrentUser, require_roles
from app.db import get_db
from app.errors import AppError, require_idempotency_key
from app.observability import AI_FALLBACK_TOTAL
from app.rate_limit import limiter

router = APIRouter(tags=["ai"])


@router.post("/v1/ai/extract", response_model=AiExtractOut)
@limiter.limit("30/minute")
async def ai_extract_endpoint(
    request: Request,
    payload: AiExtractIn,
    user: Annotated[
        CurrentUser, Depends(require_roles("leader", "approver", "member", "operator"))
    ],
    db: Annotated[AsyncSession, Depends(get_db)],
) -> AiExtractOut:
    require_idempotency_key(request)
    await require_cloud_ai_consent(db, group_id=user.group_id, member_id=user.profile_id)
    try:
        res = await GroqGateway().extract_nlu(
            db=db,
            group_id=user.group_id,
            utterance=payload.utterance,
            lang_hint=payload.lang_hint,
        )
        await db.commit()
        return AiExtractOut(**res)
    except CloudUnavailable as exc:
        raise AppError(
            code="CLOUD_UNAVAILABLE",
            message="Cloud extraction is currently unavailable; use local voice/keypad.",
            message_ta="மேகக்கணி AI இப்போது கிடைக்கவில்லை; உள்ளூர் குரல் அல்லது விசைப்பலகையைப் பயன்படுத்தவும்.",
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            retryable=True,
        ) from exc


@router.post("/v1/ai/explain", response_model=AiExplainOut)
@limiter.limit("30/minute")
async def ai_explain_endpoint(
    request: Request,
    payload: AiExplainIn,
    user: Annotated[
        CurrentUser, Depends(require_roles("leader", "approver", "member", "operator"))
    ],
    db: Annotated[AsyncSession, Depends(get_db)],
) -> AiExplainOut:
    require_idempotency_key(request)
    await require_cloud_ai_consent(db, group_id=user.group_id, member_id=user.profile_id)
    try:
        out_text, model, latency_ms = await GroqGateway().explain_text(
            db=db,
            group_id=user.group_id,
            text=payload.text,
            language=payload.language,
        )
        await db.commit()
        if not out_text or not explanation_numbers_match(payload.text, out_text):
            AI_FALLBACK_TOTAL.inc()
            return AiExplainOut(
                text=payload.text,
                ai_explanation=False,
                fallback=True,
                provider="deterministic",
                latency_ms=latency_ms,
            )
        return AiExplainOut(
            text=out_text,
            ai_explanation=True,
            fallback=False,
            provider=f"groq:{model}",
            latency_ms=latency_ms,
        )
    except CloudUnavailable:
        AI_FALLBACK_TOTAL.inc()
        return AiExplainOut(
            text=payload.text,
            ai_explanation=False,
            fallback=True,
            provider="deterministic",
            latency_ms=0,
        )


def _extract_audio_from_request(content_type: str, raw_body: bytes) -> tuple[bytes, str]:
    """Extract WAV/FLAC bytes from multipart/form-data (stdlib BytesParser) or raw body."""
    if "multipart/form-data" in content_type.lower():
        mime_msg = (
            f"Content-Type: {content_type}\r\nMIME-Version: 1.0\r\n\r\n".encode("latin-1")
            + raw_body
        )
        parsed = BytesParser(policy=email_default).parsebytes(mime_msg)
        for part in parsed.iter_parts():
            if part.get_content_disposition() == "form-data":
                payload = part.get_payload(decode=True)
                if isinstance(payload, bytes) and payload:
                    return payload, part.get_filename() or "utt.wav"
        return b"", "utt.wav"
    return raw_body, "utt.wav"


@router.post("/v1/speech/stt", response_model=SpeechSttOut)
@limiter.limit("30/minute")
async def speech_stt_endpoint(
    request: Request,
    user: Annotated[
        CurrentUser, Depends(require_roles("leader", "approver", "member", "operator"))
    ],
    db: Annotated[AsyncSession, Depends(get_db)],
    language: SpeechLanguage = "ta",
    speaker_id: Annotated[str | None, Query(max_length=64)] = None,
) -> SpeechSttOut:
    require_idempotency_key(request)
    member_id = await resolve_speaker_id(db, user=user, speaker_id=speaker_id)
    await require_cloud_ai_consent(db, group_id=user.group_id, member_id=member_id)
    raw_body = await request.body()
    audio_bytes, filename = _extract_audio_from_request(
        request.headers.get("content-type", ""),
        raw_body,
    )
    try:
        res = await transcribe_speech(
            db,
            group_id=user.group_id,
            audio_bytes=audio_bytes,
            filename=filename,
            language=language,
        )
        await db.commit()
        return SpeechSttOut(**res)
    except CloudUnavailable as exc:
        raise AppError(
            code="CLOUD_UNAVAILABLE",
            message="Cloud STT is currently unavailable.",
            message_ta="மேகக்கணி பேச்சு-உரை சேவை இப்போது கிடைக்கவில்லை.",
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            retryable=True,
        ) from exc


@router.post("/v1/speech/tts", response_model=SpeechTtsOut)
@limiter.limit("60/minute")
async def speech_tts_endpoint(
    request: Request,
    payload: SpeechTtsIn,
    user: Annotated[
        CurrentUser, Depends(require_roles("leader", "approver", "member", "operator"))
    ],
    db: Annotated[AsyncSession, Depends(get_db)],
) -> SpeechTtsOut:
    require_idempotency_key(request)
    member_id = await resolve_speaker_id(db, user=user, speaker_id=payload.speaker_id)
    await require_cloud_ai_consent(db, group_id=user.group_id, member_id=member_id)
    try:
        res = await synthesize_speech(
            db,
            group_id=user.group_id,
            text=payload.text,
            source=payload.source_language,
            target=payload.language,
            pace=payload.pace,
        )
        await db.commit()
        return SpeechTtsOut(**res)
    except CloudUnavailable as exc:
        raise AppError(
            code="CLOUD_UNAVAILABLE",
            message="Cloud speech is currently unavailable; use the phone's own voice.",
            message_ta="மேகக்கணி குரல் இப்போது கிடைக்கவில்லை; போனின் குரலைப் பயன்படுத்தவும்.",
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            retryable=True,
        ) from exc


@router.post("/v1/ai/chat", response_model=AiChatOut)
@limiter.limit("30/minute")
async def ai_chat_endpoint(
    request: Request,
    payload: AiChatIn,
    user: Annotated[CurrentUser, Depends(require_roles("leader", "approver", "operator"))],
    db: Annotated[AsyncSession, Depends(get_db)],
) -> AiChatOut:
    require_idempotency_key(request)
    await require_cloud_ai_consent(db, group_id=user.group_id, member_id=user.profile_id)
    res = await CoordinatorService().chat(
        db,
        user=user,
        message=payload.message,
        session_id=payload.session_id,
        history=[{"role": h.role, "content": h.content} for h in payload.history],
    )
    return AiChatOut(**res)


@router.post("/v1/ai/draft-announcement", response_model=AiAnnouncementDraftOut)
@limiter.limit("30/minute")
async def draft_announcement_endpoint(
    request: Request,
    payload: AiAnnouncementDraftIn,
    user: Annotated[CurrentUser, Depends(require_roles("leader"))],
    db: Annotated[AsyncSession, Depends(get_db)],
) -> AiAnnouncementDraftOut:
    require_idempotency_key(request)
    await require_cloud_ai_consent(db, group_id=user.group_id, member_id=user.profile_id)
    res = await CoordinatorService().draft_announcement(
        db,
        user=user,
        topic=payload.topic,
    )
    return AiAnnouncementDraftOut(**res)


@router.post("/v1/ai/workflows/run", response_model=WorkflowRunOut)
@limiter.limit("30/minute")
async def ai_workflow_run_endpoint(
    request: Request,
    payload: WorkflowRunIn,
    user: Annotated[CurrentUser, Depends(require_roles("leader", "approver", "operator"))],
    db: Annotated[AsyncSession, Depends(get_db)],
) -> WorkflowRunOut:
    require_idempotency_key(request)
    return await run_agentic_workflow(
        db,
        user=user,
        workflow=payload.workflow,
        order_id=payload.order_id,
        instruction=payload.instruction,
        inventory_items=payload.inventory_items,
    )
