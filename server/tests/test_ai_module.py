from __future__ import annotations

import io
import json
import struct
import time
import wave
from typing import Any

import httpx
import pytest
import respx
from httpx import AsyncClient
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from app.auth.service import create_access_token
from app.models import (
    AiCall,
    AllocationLine,
    Announcement,
    AuditLog,
    Consent,
    Group,
    Member,
    Order,
    ProgressEntry,
    Proposal,
    SyncChange,
)


def _make_wav_bytes(*, duration_sec: float, sample_rate: int = 16000) -> bytes:
    buf = io.BytesIO()
    n_frames = int(duration_sec * sample_rate)
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(struct.pack("<" + "h" * n_frames, *([0] * n_frames)))
    return buf.getvalue()


async def _seed_ai_group(
    session_factory: async_sessionmaker[AsyncSession],
    *,
    group_id: str = "grp_ai_test",
    grant_cloud_consent: bool = True,
) -> dict[str, str]:
    now_ms = int(time.time() * 1000)
    created_ms = now_ms - (8 * 86_400_000)
    order_id = f"ord_{group_id}"
    leader_id = f"mem_kavitha_{group_id}"
    behind_id = f"mem_jaya_{group_id}"
    donor_id = f"mem_meena_{group_id}"

    async with session_factory() as db:
        db.add(
            Group(
                id=group_id,
                name="Mullai SHG",
                village="Thondamuthur",
                district="Coimbatore",
                state="Tamil Nadu",
                settings_json=json.dumps({"dispute_window_seconds": 120}),
                version=1,
                created_at=created_ms,
                updated_at=now_ms,
                origin_device_id="dev_test",
            )
        )
        db.add_all(
            [
                Member(
                    id=leader_id,
                    group_id=group_id,
                    display_name="Kavitha",
                    display_name_ta="கவிதா",
                    phone_e164="+919999900001",
                    role="leader",
                    skills_json='["stitching"]',
                    daily_rate_units=3,
                    pin_hash="hash",
                    version=1,
                    created_at=created_ms,
                    updated_at=now_ms,
                    origin_device_id="dev_test",
                ),
                Member(
                    id=behind_id,
                    group_id=group_id,
                    display_name="Jaya",
                    display_name_ta="ஜெயா",
                    phone_e164="+919999900002",
                    role="member",
                    skills_json='["stitching"]',
                    daily_rate_units=2,
                    pin_hash="hash",
                    version=1,
                    created_at=created_ms,
                    updated_at=now_ms,
                    origin_device_id="dev_test",
                ),
                Member(
                    id=donor_id,
                    group_id=group_id,
                    display_name="Meena",
                    display_name_ta="மீனா",
                    phone_e164="+919999900003",
                    role="member",
                    skills_json='["stitching"]',
                    daily_rate_units=4,
                    pin_hash="hash",
                    version=1,
                    created_at=created_ms,
                    updated_at=now_ms,
                    origin_device_id="dev_test",
                ),
            ]
        )
        db.add(
            Order(
                id=order_id,
                group_id=group_id,
                product_name="Cloth Bag",
                product_name_ta="துணிப் பை",
                quantity=100,
                order_value_paise=1000000,
                rate_paise_per_unit=7000,
                deadline="2026-12-25",
                status="inProgress",
                intake_channel="voice",
                version=1,
                created_at=created_ms,
                updated_at=now_ms,
                origin_device_id="dev_test",
            )
        )
        db.add_all(
            [
                AllocationLine(
                    id=f"al_{behind_id}",
                    group_id=group_id,
                    order_id=order_id,
                    member_id=behind_id,
                    units=50,
                    reason_ta="Reason TA",
                    reason_en="Reason EN",
                    allocation_version=1,
                    version=1,
                    created_at=created_ms,
                    updated_at=now_ms,
                    origin_device_id="dev_test",
                ),
                AllocationLine(
                    id=f"al_{donor_id}",
                    group_id=group_id,
                    order_id=order_id,
                    member_id=donor_id,
                    units=50,
                    reason_ta="Reason TA",
                    reason_en="Reason EN",
                    allocation_version=1,
                    version=1,
                    created_at=created_ms,
                    updated_at=now_ms,
                    origin_device_id="dev_test",
                ),
                ProgressEntry(
                    id=f"pr_{behind_id}",
                    group_id=group_id,
                    order_id=order_id,
                    member_id=behind_id,
                    work_date="2026-12-03",
                    units=8,
                    accepted_units=8,
                    channel="voice",
                    reported_by_profile_id=behind_id,
                    version=1,
                    created_at=created_ms,
                    updated_at=now_ms,
                    origin_device_id="dev_test",
                ),
                ProgressEntry(
                    id=f"pr_{donor_id}",
                    group_id=group_id,
                    order_id=order_id,
                    member_id=donor_id,
                    work_date="2026-12-03",
                    units=45,
                    accepted_units=45,
                    channel="voice",
                    reported_by_profile_id=donor_id,
                    version=1,
                    created_at=created_ms,
                    updated_at=now_ms,
                    origin_device_id="dev_test",
                ),
            ]
        )
        for member_id in (leader_id, behind_id, donor_id):
            db.add(
                Consent(
                    id=f"cns_cloud_{member_id}",
                    group_id=group_id,
                    member_id=member_id,
                    purpose="cloud_ai",
                    granted=grant_cloud_consent,
                    method="tap",
                    transcript_hash="hash_cloud_consent",
                    granted_at=now_ms,
                    revoked_at=None if grant_cloud_consent else now_ms,
                    version=1,
                    created_at=now_ms,
                    updated_at=now_ms,
                    origin_device_id="dev_test",
                )
            )
        await db.commit()

    return {
        "group_id": group_id,
        "order_id": order_id,
        "leader_id": leader_id,
        "behind_id": behind_id,
        "donor_id": donor_id,
    }


def _auth_headers(
    *,
    profile_id: str,
    group_id: str,
    role: str = "leader",
    idem: str | None = None,
) -> dict[str, str]:
    token = create_access_token(
        profile_id=profile_id,
        group_id=group_id,
        role=role,
        device_id="dev_test",
    )
    headers = {"Authorization": f"Bearer {token}"}
    if idem is not None:
        headers["Idempotency-Key"] = idem
    return headers


@pytest.fixture(autouse=True)
def _reset_ai_runtime(monkeypatch: pytest.MonkeyPatch) -> Any:
    monkeypatch.setenv("GROQ_API_KEY", "test_groq_key_placeholder")
    monkeypatch.setenv("GROQ_MODEL_PRIMARY", "openai/gpt-oss-120b")
    monkeypatch.setenv("GROQ_MODEL_FALLBACK", "llama-3.1-8b-instant")
    monkeypatch.setenv("GROQ_STT_MODEL", "whisper-large-v3-turbo")
    monkeypatch.setenv("SARVAM_API_KEY", "")
    monkeypatch.setenv("LYZR_ENABLED", "true")
    monkeypatch.setenv("LYZR_API_KEY", "test_lyzr_key_placeholder")
    monkeypatch.setenv("LYZR_BASE_URL", "https://agent-prod.studio.lyzr.ai")
    monkeypatch.setenv("LYZR_AGENT_ID_COORDINATOR", "agent_test_123")
    monkeypatch.setenv("AI_DAILY_REQUEST_BUDGET_PER_GROUP", "200")
    monkeypatch.setenv("AI_DAILY_BUDGET_PAISE", "500")

    from app.config import get_settings

    get_settings.cache_clear()
    from app.ai.guards import reset_ai_runtime_state

    reset_ai_runtime_state()
    yield
    get_settings.cache_clear()
    reset_ai_runtime_state()


@pytest.fixture
def ai_respx() -> Any:
    with respx.mock(assert_all_called=False) as mock:
        mock.route(host="testserver").pass_through()
        mock.route(host="test").pass_through()
        yield mock


@pytest.mark.asyncio
async def test_t_groq_6_and_t_lyzr_7_consent_false_returns_403_zero_outbound_calls(
    client: tuple[AsyncClient, async_sessionmaker[AsyncSession]],
    ai_respx: respx.MockRouter,
) -> None:
    http_client, session_factory = client
    ids = await _seed_ai_group(
        session_factory,
        group_id="grp_no_consent",
        grant_cloud_consent=False,
    )
    headers = _auth_headers(
        profile_id=ids["leader_id"],
        group_id=ids["group_id"],
        role="leader",
        idem="idem_consent_1",
    )

    ext_mock = ai_respx.post("https://api.groq.com/openai/v1/chat/completions")
    lyzr_mock = ai_respx.post("https://agent-prod.studio.lyzr.ai/v3/inference/chat/")

    r_ext = await http_client.post(
        "/v1/ai/extract",
        headers=headers,
        json={"utterance": "500 பை 20 நாள்"},
    )
    assert r_ext.status_code == 403

    r_exp = await http_client.post(
        "/v1/ai/explain",
        headers={**headers, "Idempotency-Key": "idem_consent_2"},
        json={
            "text": "120 units x 70 = 8400 rupees",
            "language": "ta",
        },
    )
    assert r_exp.status_code == 403

    wav = _make_wav_bytes(duration_sec=2.0)
    r_stt = await http_client.post(
        "/v1/speech/stt",
        headers={**headers, "Idempotency-Key": "idem_consent_3"},
        files={"audio": ("utt.wav", wav, "audio/wav")},
    )
    assert r_stt.status_code == 403

    r_chat = await http_client.post(
        "/v1/ai/chat",
        headers={**headers, "Idempotency-Key": "idem_consent_4"},
        json={"message": "Suggest a plan to meet the deadline"},
    )
    assert r_chat.status_code == 403

    r_ann = await http_client.post(
        "/v1/ai/draft-announcement",
        headers={**headers, "Idempotency-Key": "idem_consent_5"},
        json={"topic": "Quality check meeting tomorrow at 9 AM"},
    )
    assert r_ann.status_code == 403
    assert ext_mock.call_count == 0
    assert lyzr_mock.call_count == 0


@pytest.mark.asyncio
async def test_t_groq_1_429_falls_back_to_second_model_and_logs_metadata(
    client: tuple[AsyncClient, async_sessionmaker[AsyncSession]],
    ai_respx: respx.MockRouter,
) -> None:
    http_client, session_factory = client
    ids = await _seed_ai_group(session_factory, group_id="grp_groq_1")
    headers = _auth_headers(
        profile_id=ids["leader_id"],
        group_id=ids["group_id"],
        idem="idem_g1",
    )

    valid_json = {
        "intent": "create_order",
        "product": "cloth bag",
        "quantity": 500,
        "deadline_days": 20,
        "price_per_unit_rupees": 100,
        "total_price_rupees": None,
        "member_name": None,
        "units": None,
        "work_date": None,
    }

    call_models: list[str] = []

    def _groq_handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content.decode("utf-8"))
        model = body["model"]
        call_models.append(model)
        if model == "openai/gpt-oss-120b":
            return httpx.Response(
                429,
                headers={"Retry-After": "45"},
                json={"error": {"message": "rate limit"}},
            )
        return httpx.Response(
            200,
            json={
                "id": "chatcmpl_fb",
                "choices": [{"message": {"content": json.dumps(valid_json)}}],
                "usage": {"prompt_tokens": 110, "completion_tokens": 45},
            },
        )

    ai_respx.post("https://api.groq.com/openai/v1/chat/completions").mock(
        side_effect=_groq_handler
    )
    resp = await http_client.post(
        "/v1/ai/extract",
        headers=headers,
        json={"utterance": "500 cloth bag 20 days 100 rupees"},
    )
    assert resp.status_code == 200
    data = resp.json()
    assert data["intent"] == "create_order"
    assert data["slots"]["quantity"] == 500
    assert data["slots"]["price_per_unit_paise"] == 10000
    assert data["provider"] == "groq:llama-3.1-8b-instant"

    assert call_models == ["openai/gpt-oss-120b", "llama-3.1-8b-instant"]
    async with session_factory() as db:
        ai_rows = (
            await db.execute(select(AiCall).where(AiCall.group_id == ids["group_id"]))
        ).scalars().all()
        assert len(ai_rows) >= 1
        assert ai_rows[-1].fallback is True
        assert ai_rows[-1].model == "llama-3.1-8b-instant"


@pytest.mark.asyncio
async def test_t_groq_2_both_models_fail_returns_503_cloud_unavailable(
    client: tuple[AsyncClient, async_sessionmaker[AsyncSession]],
    ai_respx: respx.MockRouter,
) -> None:
    http_client, session_factory = client
    ids = await _seed_ai_group(session_factory, group_id="grp_groq_2")
    headers = _auth_headers(
        profile_id=ids["leader_id"],
        group_id=ids["group_id"],
        idem="idem_g2",
    )

    ai_respx.post("https://api.groq.com/openai/v1/chat/completions").mock(
        return_value=httpx.Response(503, json={"error": {"message": "down"}})
    )
    resp = await http_client.post(
        "/v1/ai/extract",
        headers=headers,
        json={"utterance": "500 bags"},
    )
    assert resp.status_code == 503
    assert resp.json()["error"]["code"] == "CLOUD_UNAVAILABLE"


@pytest.mark.asyncio
async def test_t_groq_3_extract_drops_ungrounded_and_computed_numbers(
    client: tuple[AsyncClient, async_sessionmaker[AsyncSession]],
    ai_respx: respx.MockRouter,
) -> None:
    http_client, session_factory = client
    ids = await _seed_ai_group(session_factory, group_id="grp_groq_3")
    headers = _auth_headers(
        profile_id=ids["leader_id"],
        group_id=ids["group_id"],
        idem="idem_g3",
    )

    hallucinated = {
        "intent": "create_order",
        "product": "bag",
        "quantity": 500,
        "deadline_days": 20,
        "price_per_unit_rupees": 999,
        "total_price_rupees": 50000,
        "member_name": None,
        "units": None,
        "work_date": None,
    }
    ai_respx.post("https://api.groq.com/openai/v1/chat/completions").mock(
        return_value=httpx.Response(
            200,
            json={
                "choices": [{"message": {"content": json.dumps(hallucinated)}}],
                "usage": {"prompt_tokens": 90, "completion_tokens": 40},
            },
        )
    )
    resp = await http_client.post(
        "/v1/ai/extract",
        headers=headers,
        json={"utterance": "ஐநூறு பை ஆர்டர் இருபது நாள்"},
    )
    assert resp.status_code == 200
    data = resp.json()
    # ஐநூறு (500) & இருபது (20) are grounded; 999 and 50000 were NOT spoken
    assert data["slots"]["quantity"] == 500
    assert data["slots"]["deadline_days"] == 20
    assert data["slots"].get("price_per_unit_paise") is None
    assert data["slots"].get("total_price_paise") is None
    assert "price" in data["missing"]


@pytest.mark.asyncio
async def test_t_groq_4_explain_rejects_changed_number_returns_deterministic(
    client: tuple[AsyncClient, async_sessionmaker[AsyncSession]],
    ai_respx: respx.MockRouter,
) -> None:
    http_client, session_factory = client
    ids = await _seed_ai_group(session_factory, group_id="grp_groq_4")
    headers = _auth_headers(
        profile_id=ids["leader_id"],
        group_id=ids["group_id"],
        idem="idem_g4_bad",
    )
    deterministic = "120 bags x 70 rupees = 8400 rupees."

    ai_respx.post("https://api.groq.com/openai/v1/chat/completions").mock(
        return_value=httpx.Response(
            200,
            json={
                "choices": [
                    {
                        "message": {
                            "content": "நீங்கள் 120 பைக்கு 70 ரூபாய் படி 8500 ரூபாய் பெறுவீர்கள்."
                        }
                    }
                ],
                "usage": {"prompt_tokens": 60, "completion_tokens": 25},
            },
        )
    )
    resp = await http_client.post(
        "/v1/ai/explain",
        headers=headers,
        json={"text": deterministic, "language": "ta"},
    )
    assert resp.status_code == 200
    body = resp.json()
    assert body["text"] == deterministic
    assert body["fallback"] is True
    assert body["ai_explanation"] is False

    # Valid paraphrase preserving exact number set
    ai_respx.post("https://api.groq.com/openai/v1/chat/completions").mock(
        return_value=httpx.Response(
            200,
            json={
                "choices": [
                    {
                        "message": {
                            "content": "120 பைகள் x 70 ரூபாய் = 8400 ரூபாய் உங்கள் கணக்கு."
                        }
                    }
                ],
                "usage": {"prompt_tokens": 60, "completion_tokens": 25},
            },
        )
    )
    resp_ok = await http_client.post(
        "/v1/ai/explain",
        headers={**headers, "Idempotency-Key": "idem_g4_ok"},
        json={"text": deterministic, "language": "ta"},
    )
    assert resp_ok.status_code == 200
    body_ok = resp_ok.json()
    assert "8400" in body_ok["text"]
    assert body_ok["fallback"] is False
    assert body_ok["ai_explanation"] is True


@pytest.mark.asyncio
async def test_t_groq_5_budget_exhausted_and_global_soft_stop_return_429(
    client: tuple[AsyncClient, async_sessionmaker[AsyncSession]],
    ai_respx: respx.MockRouter,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    http_client, session_factory = client
    monkeypatch.setenv("AI_DAILY_REQUEST_BUDGET_PER_GROUP", "1")
    from app.config import get_settings

    get_settings.cache_clear()

    ids = await _seed_ai_group(session_factory, group_id="grp_groq_5")
    headers = _auth_headers(
        profile_id=ids["leader_id"],
        group_id=ids["group_id"],
        idem="idem_g5_1",
    )
    payload = {
        "intent": "report_progress",
        "product": "bag",
        "quantity": None,
        "deadline_days": None,
        "price_per_unit_rupees": None,
        "total_price_rupees": None,
        "member_name": None,
        "units": 30,
        "work_date": "today",
    }

    ai_respx.post("https://api.groq.com/openai/v1/chat/completions").mock(
        return_value=httpx.Response(
            200,
            json={
                "choices": [{"message": {"content": json.dumps(payload)}}],
                "usage": {"prompt_tokens": 50, "completion_tokens": 25},
            },
        )
    )
    r1 = await http_client.post(
        "/v1/ai/extract",
        headers=headers,
        json={"utterance": "30 bags today"},
    )
    assert r1.status_code == 200

    r2 = await http_client.post(
        "/v1/ai/extract",
        headers={**headers, "Idempotency-Key": "idem_g5_2"},
        json={"utterance": "20 bags today"},
    )
    assert r2.status_code == 429
    assert r2.json()["error"]["code"] == "RATE_LIMITED"


@pytest.mark.asyncio
async def test_stt_groq_whisper_and_duration_guard(
    client: tuple[AsyncClient, async_sessionmaker[AsyncSession]],
    ai_respx: respx.MockRouter,
) -> None:
    http_client, session_factory = client
    ids = await _seed_ai_group(session_factory, group_id="grp_stt")
    headers = _auth_headers(
        profile_id=ids["behind_id"],
        group_id=ids["group_id"],
        role="member",
        idem="idem_stt_1",
    )

    long_wav = _make_wav_bytes(duration_sec=16.5)
    r_too_long = await http_client.post(
        "/v1/speech/stt",
        headers=headers,
        files={"audio": ("utt.wav", long_wav, "audio/wav")},
    )
    assert r_too_long.status_code == 422

    ok_wav = _make_wav_bytes(duration_sec=2.0)
    route = ai_respx.post("https://api.groq.com/openai/v1/audio/transcriptions").mock(
        return_value=httpx.Response(
            200,
            json={"text": "இன்று 30 பைகள் முடித்தேன்", "duration": 2.0},
        )
    )
    r_ok = await http_client.post(
        "/v1/speech/stt",
        headers={**headers, "Idempotency-Key": "idem_stt_2"},
        files={"audio": ("utt.wav", ok_wav, "audio/wav")},
    )
    assert r_ok.status_code == 200
    assert "30" in r_ok.json()["transcript"]
    assert r_ok.json()["provider"] == "groq:whisper-large-v3-turbo"
    req_body = route.calls[0].request.content.decode("utf-8", errors="ignore")
    assert "whisper-large-v3-turbo" in req_body


@pytest.mark.asyncio
async def test_t_lyzr_1_2_8_9_10_coordinator_and_safety(
    client: tuple[AsyncClient, async_sessionmaker[AsyncSession]],
    ai_respx: respx.MockRouter,
) -> None:
    http_client, session_factory = client
    ids = await _seed_ai_group(session_factory, group_id="grp_lyzr")
    headers = _auth_headers(
        profile_id=ids["leader_id"],
        group_id=ids["group_id"],
        role="leader",
        idem="idem_lyzr_1",
    )

    # T-LYZR-1 + T-LYZR-10 + no phone numbers in snapshot
    captured_payloads: list[dict[str, Any]] = []

    def _lyzr_valid(request: httpx.Request) -> httpx.Response:
        assert request.headers["x-api-key"] == "test_lyzr_key_placeholder"
        payload = json.loads(request.content.decode("utf-8"))
        captured_payloads.append(payload)
        assert "+9199999" not in payload["message"]
        return httpx.Response(
            200,
            json={
                "response": json.dumps(
                    {
                        "answer_ta": "ஜெயா 8 பைகள் மட்டுமே முடித்துள்ளார். பரிந்துரை உருவாக்கப்பட்டது.",
                        "answer_en": "Jaya has completed 8 of 50 bags; plan suggested.",
                        "citations": [ids["order_id"], ids["behind_id"]],
                        "suggest_plan": {
                            "order_id": ids["order_id"],
                            "reason": "deadline risk",
                        },
                    }
                )
            },
        )

    ai_respx.post("https://agent-prod.studio.lyzr.ai/v3/inference/chat/").mock(
        side_effect=_lyzr_valid
    )
    r1 = await http_client.post(
        "/v1/ai/chat",
        headers=headers,
        json={"message": "Suggest a plan to meet the deadline"},
    )
    assert r1.status_code == 200
    body = r1.json()
    assert body["provider"] == "lyzr"
    assert body["proposal_id"] is not None
    assert "agent_id" in captured_payloads[0]

    # Check DB: deterministic Proposal saved, SyncChange queued for Kavitha,
    # AuditLog written, and AllocationLines untouched
    async with session_factory() as db:
        prop = (
            await db.execute(select(Proposal).where(Proposal.id == body["proposal_id"]))
        ).scalar_one()
        assert prop.kind == "reassignment"
        assert prop.status == "pending"
        assert prop.created_by == "agent"
        sync_row = (
            await db.execute(
                select(SyncChange).where(
                    SyncChange.entity == "proposal",
                    SyncChange.entity_id == prop.id,
                )
            )
        ).scalar_one()
        assert sync_row.group_id == ids["group_id"]
        aud = (
            await db.execute(
                select(AuditLog).where(
                    AuditLog.group_id == ids["group_id"],
                    AuditLog.entity == "proposal",
                )
            )
        ).scalar_one()
        assert aud.actor_kind == "agent"
        allocs = (
            await db.execute(
                select(AllocationLine).where(AllocationLine.order_id == ids["order_id"])
            )
        ).scalars().all()
        assert all(a.allocation_version == 1 for a in allocs)

    # T-LYZR-2 fenced JSON stripped
    fenced = (
        "```json\n"
        + json.dumps(
            {
                "answer_ta": "மொத்தம் 53 பைகள் முடிந்துள்ளது.",
                "answer_en": "53 of 100 bags completed.",
                "citations": [ids["order_id"]],
                "suggest_plan": None,
            }
        )
        + "\n```"
    )
    ai_respx.post("https://agent-prod.studio.lyzr.ai/v3/inference/chat/").mock(
        return_value=httpx.Response(200, json={"response": fenced})
    )
    r2 = await http_client.post(
        "/v1/ai/chat",
        headers={**headers, "Idempotency-Key": "idem_lyzr_2"},
        json={"message": "How is our order progressing?"},
    )
    assert r2.status_code == 200
    assert r2.json()["provider"] == "lyzr"
    assert "53" in r2.json()["answer_en"]

    # T-LYZR-8 number not in snapshot dropped
    ai_respx.post("https://agent-prod.studio.lyzr.ai/v3/inference/chat/").mock(
        return_value=httpx.Response(
            200,
            json={
                "response": json.dumps(
                    {
                        "answer_ta": "53 பைகள் மற்றும் 98765 போனஸ்.",
                        "answer_en": "53 bags done and 98765 extra rupees.",
                        "citations": [ids["order_id"]],
                        "suggest_plan": None,
                    }
                )
            },
        )
    )
    r8 = await http_client.post(
        "/v1/ai/chat",
        headers={**headers, "Idempotency-Key": "idem_lyzr_8"},
        json={"message": "Summarize progress"},
    )
    assert r8.status_code == 200
    assert "98765" not in r8.json()["answer_en"]
    assert "98765" not in r8.json()["answer_ta"]

    # T-LYZR-9 hallucinated member_id rejected -> falls back to Groq without mem_ghost
    ai_respx.post("https://agent-prod.studio.lyzr.ai/v3/inference/chat/").mock(
        return_value=httpx.Response(
            200,
            json={
                "response": json.dumps(
                    {
                        "answer_ta": "mem_ghost தாமதமானார்",
                        "answer_en": "mem_ghost is behind.",
                        "citations": ["mem_ghost"],
                        "suggest_plan": None,
                    }
                )
            },
        )
    )
    ai_respx.post("https://api.groq.com/openai/v1/chat/completions").mock(
        return_value=httpx.Response(
            200,
            json={
                "choices": [
                    {
                        "message": {
                            "role": "assistant",
                            "content": json.dumps(
                                {
                                    "answer_ta": "53 பைகள் முடிந்துள்ளது.",
                                    "answer_en": "53 bags completed so far.",
                                    "citations": [ids["order_id"]],
                                    "suggest_plan": None,
                                }
                            ),
                        }
                    }
                ],
                "usage": {"prompt_tokens": 80, "completion_tokens": 35, "total_tokens": 115},
            },
        )
    )
    r9 = await http_client.post(
        "/v1/ai/chat",
        headers={**headers, "Idempotency-Key": "idem_lyzr_9"},
        json={"message": "Who is behind?"},
    )
    assert r9.status_code == 200
    assert r9.json()["provider"] == "groq"
    assert "mem_ghost" not in json.dumps(r9.json())


@pytest.mark.asyncio
async def test_t_lyzr_3_4_5_6_fallback_chain_to_groq_and_static(
    client: tuple[AsyncClient, async_sessionmaker[AsyncSession]],
    ai_respx: respx.MockRouter,
) -> None:
    http_client, session_factory = client
    ids = await _seed_ai_group(session_factory, group_id="grp_lyzr_fb")
    headers = _auth_headers(
        profile_id=ids["leader_id"],
        group_id=ids["group_id"],
        role="leader",
        idem="idem_l3",
    )
    groq_ok_resp = httpx.Response(
        200,
        json={
            "choices": [
                {
                    "message": {
                        "role": "assistant",
                        "content": json.dumps(
                            {
                                "answer_ta": "53 பைகள் முடிந்துள்ளது.",
                                "answer_en": "53 of 100 bags done.",
                                "citations": [ids["order_id"]],
                                "suggest_plan": None,
                            }
                        ),
                    }
                }
            ],
            "usage": {"prompt_tokens": 90, "completion_tokens": 35, "total_tokens": 125},
        },
    )

    # T-LYZR-3 invalid JSON -> Groq
    ai_respx.post("https://agent-prod.studio.lyzr.ai/v3/inference/chat/").mock(
        return_value=httpx.Response(200, json={"response": "not-json at all"})
    )
    ai_respx.post("https://api.groq.com/openai/v1/chat/completions").mock(
        return_value=groq_ok_resp
    )
    r3 = await http_client.post(
        "/v1/ai/chat", headers=headers, json={"message": "status?"}
    )
    assert r3.status_code == 200
    assert r3.json()["provider"] == "groq"

    # T-LYZR-4 schema violation -> Groq
    ai_respx.post("https://agent-prod.studio.lyzr.ai/v3/inference/chat/").mock(
        return_value=httpx.Response(
            200, json={"response": json.dumps({"unexpected_key": 1})}
        )
    )
    ai_respx.post("https://api.groq.com/openai/v1/chat/completions").mock(
        return_value=groq_ok_resp
    )
    r4 = await http_client.post(
        "/v1/ai/chat",
        headers={**headers, "Idempotency-Key": "idem_l4"},
        json={"message": "status?"},
    )
    assert r4.status_code == 200
    assert r4.json()["provider"] == "groq"

    # T-LYZR-5 timeout (1 retry) -> Groq
    lyzr_route = ai_respx.post(
        "https://agent-prod.studio.lyzr.ai/v3/inference/chat/"
    ).mock(side_effect=httpx.ReadTimeout("timed out"))
    lyzr_calls_before_r5 = len(lyzr_route.calls)
    ai_respx.post("https://api.groq.com/openai/v1/chat/completions").mock(
        return_value=groq_ok_resp
    )
    r5 = await http_client.post(
        "/v1/ai/chat",
        headers={**headers, "Idempotency-Key": "idem_l5"},
        json={"message": "status?"},
    )
    assert r5.status_code == 200
    assert r5.json()["provider"] == "groq"
    assert len(lyzr_route.calls) - lyzr_calls_before_r5 == 2

    # T-LYZR-6 both fail -> static deterministic fallback
    ai_respx.post("https://agent-prod.studio.lyzr.ai/v3/inference/chat/").mock(
        return_value=httpx.Response(503, json={"error": "down"})
    )
    ai_respx.post("https://api.groq.com/openai/v1/chat/completions").mock(
        return_value=httpx.Response(503, json={"error": "down"})
    )
    r6 = await http_client.post(
        "/v1/ai/chat",
        headers={**headers, "Idempotency-Key": "idem_l6"},
        json={"message": "status?"},
    )
    assert r6.status_code == 200
    b6 = r6.json()
    assert b6["provider"] == "static"
    assert (
        b6["answer_en"]
        == "I can't reach the AI right now - the dashboard data above is current."
    )


@pytest.mark.asyncio
async def test_announcement_draft_is_editable_and_does_not_auto_send(
    client: tuple[AsyncClient, async_sessionmaker[AsyncSession]],
    ai_respx: respx.MockRouter,
) -> None:
    http_client, session_factory = client
    ids = await _seed_ai_group(session_factory, group_id="grp_ann")
    headers = _auth_headers(
        profile_id=ids["leader_id"],
        group_id=ids["group_id"],
        role="leader",
        idem="idem_ann_1",
    )

    ai_respx.post("https://agent-prod.studio.lyzr.ai/v3/inference/chat/").mock(
        return_value=httpx.Response(503, json={"error": "down"})
    )
    ai_respx.post("https://api.groq.com/openai/v1/chat/completions").mock(
        return_value=httpx.Response(
            200,
            json={
                "choices": [
                    {
                        "message": {
                            "content": json.dumps(
                                {
                                    "text_ta": "நாளை காலை 9 மணிக்கு பைகள் சரிபார்க்கும் கூட்டம்.",
                                    "text_en": "Bag inspection meeting tomorrow at 9 AM.",
                                }
                            )
                        }
                    }
                ],
                "usage": {"prompt_tokens": 70, "completion_tokens": 30},
            },
        )
    )
    resp = await http_client.post(
        "/v1/ai/draft-announcement",
        headers=headers,
        json={"topic": "Bag inspection meeting tomorrow at 9 AM"},
    )
    assert resp.status_code == 200
    body = resp.json()
    assert body["provider"] == "groq"
    assert "9" in body["text_en"]

    # Leader edits before sending -> no Announcement row created automatically
    async with session_factory() as db:
        rows = (
            await db.execute(
                select(Announcement).where(Announcement.group_id == ids["group_id"])
            )
        ).scalars().all()
        assert rows == []
