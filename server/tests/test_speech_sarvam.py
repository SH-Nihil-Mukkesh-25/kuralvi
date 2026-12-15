"""Sarvam speech: six languages, consent, safe numbers and fallbacks (no real calls)."""

from __future__ import annotations

import json
from typing import Any

import httpx
import pytest
import respx
from httpx import AsyncClient
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from app.ai.guards import reset_ai_runtime_state
from app.config import get_settings
from app.models import AiCall, Consent
from tests.test_ai_module import _auth_headers, _make_wav_bytes, _seed_ai_group

Client = tuple[AsyncClient, async_sessionmaker[AsyncSession]]
KEY = "test_sarvam_key_placeholder"
STT = "https://api.sarvam.ai/speech-to-text"
TTS = "https://api.sarvam.ai/text-to-speech"
TRANSLATE = "https://api.sarvam.ai/translate"
GROQ_STT = "https://api.groq.com/openai/v1/audio/transcriptions"


@pytest.fixture(autouse=True)
def _runtime(monkeypatch: pytest.MonkeyPatch) -> Any:
    monkeypatch.setenv("SARVAM_API_KEY", KEY)
    monkeypatch.setenv("GROQ_API_KEY", "test_groq_key_placeholder")
    get_settings.cache_clear()
    reset_ai_runtime_state()
    yield
    get_settings.cache_clear()
    reset_ai_runtime_state()


@pytest.fixture
def mock_http() -> Any:
    with respx.mock(assert_all_called=False) as mock:
        mock.route(host="test").pass_through()
        yield mock


async def _stt(
    http: AsyncClient, ids: dict[str, str], idem: str, query: str = "", seconds: float = 2.0
) -> httpx.Response:
    return await http.post(
        f"/v1/speech/stt{query}",
        headers=_auth_headers(
            profile_id=ids["leader_id"], group_id=ids["group_id"], idem=idem
        ),
        files={"audio": ("utt.wav", _make_wav_bytes(duration_sec=seconds), "audio/wav")},
    )


async def _tts(
    http: AsyncClient, ids: dict[str, str], idem: str, **body: Any
) -> httpx.Response:
    return await http.post(
        "/v1/speech/tts",
        headers=_auth_headers(
            profile_id=ids["leader_id"], group_id=ids["group_id"], idem=idem
        ),
        json=body,
    )


@pytest.mark.asyncio
@pytest.mark.parametrize("language", ["ta", "hi", "en", "ml", "kn", "te"])
async def test_stt_sends_the_chosen_language(
    client: Client, mock_http: respx.MockRouter, language: str
) -> None:
    http, sessions = client
    ids = await _seed_ai_group(sessions)
    route = mock_http.post(STT).respond(json={"transcript": "30 done"})
    mock_http.post(TRANSLATE).respond(json={"translated_text": "Finished 30 bags"})

    res = await _stt(http, ids, f"idem_{language}", f"?language={language}")

    assert res.status_code == 200, res.text
    body = res.json()
    assert (body["transcript"], body["language"]) == ("30 done", language)
    assert body["provider"] == "sarvam:saaras:v4"
    needs_english = language not in {"ta", "en"}
    assert body["command_text"] == ("Finished 30 bags" if needs_english else "30 done")
    sent = route.calls[0].request
    assert sent.headers["api-subscription-key"] == KEY
    assert f"{language}-IN" in sent.content.decode("utf-8", errors="ignore")


@pytest.mark.asyncio
async def test_stt_drops_translation_that_changes_a_number(
    client: Client, mock_http: respx.MockRouter
) -> None:
    http, sessions = client
    ids = await _seed_ai_group(sessions)
    mock_http.post(STT).respond(json={"transcript": "30 बैग"})
    mock_http.post(TRANSLATE).respond(json={"translated_text": "13 bags"})
    res = await _stt(http, ids, "idem_num", "?language=hi")
    assert res.json()["transcript"] == "30 बैग"
    assert res.json()["command_text"] is None


@pytest.mark.asyncio
async def test_stt_falls_back_to_groq_in_the_same_language(
    client: Client, mock_http: respx.MockRouter
) -> None:
    http, sessions = client
    ids = await _seed_ai_group(sessions)
    sarvam = mock_http.post(STT).respond(402)
    groq = mock_http.post(GROQ_STT).respond(json={"text": "30 done", "duration": 2.0})

    first = await _stt(http, ids, "idem_fb1", "?language=te")
    second = await _stt(http, ids, "idem_fb2", "?language=te")

    assert first.json()["provider"].startswith("groq:")
    assert first.json()["command_text"] is None
    assert second.status_code == 200
    assert sarvam.call_count == 1, "quota refusal must cool the provider down"
    assert 'name="language"\r\n\r\nte' in groq.calls[0].request.content.decode(
        "utf-8", errors="ignore"
    )


@pytest.mark.asyncio
async def test_stt_rejects_long_audio_and_unknown_language_before_any_call(
    client: Client, mock_http: respx.MockRouter
) -> None:
    http, sessions = client
    ids = await _seed_ai_group(sessions)
    route = mock_http.post(STT).respond(json={"transcript": "x"})
    assert (await _stt(http, ids, "idem_long", seconds=16)).status_code == 422
    assert (await _stt(http, ids, "idem_lang", "?language=fr")).status_code == 422
    assert route.call_count == 0


@pytest.mark.asyncio
async def test_tts_translates_and_never_logs_words(
    client: Client, mock_http: respx.MockRouter
) -> None:
    http, sessions = client
    ids = await _seed_ai_group(sessions)
    mock_http.post(TRANSLATE).respond(json={"translated_text": "आपको ₹1,200 मिलेंगे"})
    speak = mock_http.post(TTS).respond(json={"audios": ["UklGRg=="]})

    res = await _tts(
        http, ids, "idem_tts", text="You will get ₹1,200", source_language="en", language="hi"
    )

    assert res.status_code == 200, res.text
    assert res.json()["audio_base64"] == "UklGRg=="
    assert res.json()["language"] == "hi"
    sent = json.loads(speak.calls[0].request.content)
    assert (sent["language_code"], sent["speaker"]) == ("hi-IN", "kavitha")
    assert sent["text"] == "आपको ₹1,200 मिलेंगे"
    async with sessions() as db:
        calls = (await db.execute(select(AiCall))).scalars().all()
    assert sorted((c.provider, c.kind) for c in calls) == [
        ("sarvam", "translate"),
        ("sarvam", "tts"),
    ]


@pytest.mark.asyncio
async def test_tts_speaks_original_when_translation_changes_money(
    client: Client, mock_http: respx.MockRouter
) -> None:
    http, sessions = client
    ids = await _seed_ai_group(sessions)
    mock_http.post(TRANSLATE).respond(json={"translated_text": "आपको ₹12,000 मिलेंगे"})
    mock_http.post(TTS).respond(json={"audios": ["UklGRg=="]})
    res = await _tts(
        http, ids, "idem_money", text="You will get ₹1,200", source_language="en", language="hi"
    )
    assert res.json()["language"] == "en"
    assert res.json()["spoken_text"] == "You will get ₹1,200"


@pytest.mark.asyncio
async def test_tts_unavailable_tells_phone_to_use_its_own_voice(
    client: Client, mock_http: respx.MockRouter, monkeypatch: pytest.MonkeyPatch
) -> None:
    http, sessions = client
    ids = await _seed_ai_group(sessions)
    mock_http.post(TTS).respond(500)
    assert (await _tts(http, ids, "idem_500", text="hello")).status_code == 503
    monkeypatch.setenv("SARVAM_API_KEY", "")
    get_settings.cache_clear()
    res = await _tts(http, ids, "idem_nokey", text="hello")
    assert res.status_code == 503
    assert KEY not in res.text


@pytest.mark.asyncio
async def test_speech_needs_the_speaking_members_own_consent(
    client: Client, mock_http: respx.MockRouter
) -> None:
    http, sessions = client
    ids = await _seed_ai_group(sessions)
    async with sessions() as db:
        await db.execute(
            update(Consent).where(Consent.member_id == ids["behind_id"]).values(granted=False)
        )
        await db.commit()
    route = mock_http.post(TTS).respond(json={"audios": ["UklGRg=="]})
    res = await _tts(http, ids, "idem_c1", text="hi", speaker_id=ids["behind_id"])
    assert res.status_code == 403
    assert res.json()["error"]["code"] == "CLOUD_CONSENT_REQUIRED"
    res = await _tts(http, ids, "idem_c2", text="hi", speaker_id="mem_of_another_group")
    assert res.status_code == 403
    assert route.call_count == 0


@pytest.mark.asyncio
async def test_speech_budget_stops_calls(
    client: Client, mock_http: respx.MockRouter, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("SPEECH_DAILY_BUDGET_PAISE", "1")
    get_settings.cache_clear()
    http, sessions = client
    ids = await _seed_ai_group(sessions)
    route = mock_http.post(TTS).respond(json={"audios": ["UklGRg=="]})
    res = await _tts(http, ids, "idem_budget", text="a long enough sentence")
    assert res.status_code == 429
    assert route.call_count == 0
