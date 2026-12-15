from __future__ import annotations

import json
import re
import time
from collections import deque
from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Any

from fastapi import status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import get_settings
from app.errors import AppError
from app.models import Consent
from app.observability import AI_BREAKER_OPEN

_ALLOWED_NLU_INTENTS = frozenset(
    {
        "create_order",
        "report_progress",
        "ask_earnings",
        "ask_status",
        "confirm",
        "deny",
        "edit",
        "dispute",
        "unknown",
    }
)
_NLU_REQUIRED_KEYS = frozenset(
    {
        "intent",
        "product",
        "quantity",
        "deadline_days",
        "price_per_unit_rupees",
        "total_price_rupees",
        "member_name",
        "units",
        "work_date",
    }
)
_COORDINATOR_REQUIRED_KEYS = frozenset(
    {"answer_ta", "answer_en", "citations", "suggest_plan"}
)

_NUMBER_RE = re.compile(r"\d+(?:,\d+)*(?:\.\d+)?")
_ENTITY_ID_RE = re.compile(r"\b(mem_[a-zA-Z0-9_]+|ord_[a-zA-Z0-9_]+)\b")
_ISO_DATE_RE = re.compile(r"^(\d{4})-(\d{2})-(\d{2})$")

_TAMIL_ONES: dict[str, int] = {
    "பூஜ்ஜியம்": 0,
    "ஒன்று": 1,
    "ஒண்ணு": 1,
    "ஒரு": 1,
    "இரண்டு": 2,
    "ரெண்டு": 2,
    "இரு": 2,
    "மூன்று": 3,
    "மூணு": 3,
    "நான்கு": 4,
    "நாலு": 4,
    "ஐந்து": 5,
    "அஞ்சு": 5,
    "ஆறு": 6,
    "ஏழு": 7,
    "எட்டு": 8,
    "ஒன்பது": 9,
}

_TAMIL_TEENS: dict[str, int] = {
    "பத்து": 10,
    "பதினொன்று": 11,
    "பன்னிரண்டு": 12,
    "பதிமூன்று": 13,
    "பதினான்கு": 14,
    "பதினைந்து": 15,
    "பதினாறு": 16,
    "பதினேழு": 17,
    "பதினெட்டு": 18,
    "பத்தொன்பது": 19,
}

_TAMIL_TENS: dict[str, int] = {
    "இருபது": 20,
    "இருபத்து": 20,
    "இருவது": 20,
    "முப்பது": 30,
    "முப்பத்து": 30,
    "நாற்பது": 40,
    "நாற்பத்து": 40,
    "நாப்பது": 40,
    "ஐம்பது": 50,
    "ஐம்பத்து": 50,
    "அன்பது": 50,
    "அறுபது": 60,
    "அறுபத்து": 60,
    "எழுபது": 70,
    "எழுபத்து": 70,
    "எண்பது": 80,
    "எண்பத்து": 80,
    "தொண்ணூறு": 90,
    "தொண்ணூற்று": 90,
}

_TAMIL_HUNDREDS: dict[str, int] = {
    "நூறு": 100,
    "நூற்று": 100,
    "நூத்தி": 100,
    "இருநூறு": 200,
    "இருநூற்று": 200,
    "முந்நூறு": 300,
    "முந்நூற்று": 300,
    "நானூறு": 400,
    "நானூற்று": 400,
    "ஐநூறு": 500,
    "ஐநூற்று": 500,
    "அறுநூறு": 600,
    "அறுநூற்று": 600,
    "எழுநூறு": 700,
    "எழுநூற்று": 700,
    "எண்ணூறு": 800,
    "எண்ணூற்று": 800,
    "தொள்ளாயிரம்": 900,
    "தொள்ளாயிரத்து": 900,
}

_TAMIL_THOUSANDS: dict[str, int] = {
    "ஆயிரம்": 1000,
    "ஆயிரத்து": 1000,
    "இரண்டாயிரம்": 2000,
    "மூவாயிரம்": 3000,
    "நான்காயிரம்": 4000,
    "ஐயாயிரம்": 5000,
    "ஆறாயிரம்": 6000,
    "ஏழாயிரம்": 7000,
    "எட்டாயிரம்": 8000,
    "எட்டாயிரத்து": 8000,
    "ஒன்பதாயிரம்": 9000,
}

_ENGLISH_NUMBERS: dict[str, int] = {
    "one": 1,
    "two": 2,
    "three": 3,
    "four": 4,
    "five": 5,
    "six": 6,
    "seven": 7,
    "eight": 8,
    "nine": 9,
    "ten": 10,
    "fifteen": 15,
    "twenty": 20,
    "thirty": 30,
    "forty": 40,
    "fifty": 50,
    "sixty": 60,
    "seventy": 70,
    "eighty": 80,
    "ninety": 90,
    "hundred": 100,
    "thousand": 1000,
}


class CloudUnavailable(Exception):
    """Raised when all configured cloud models/providers are unavailable."""


class CircuitBreaker:
    """Per-model/provider circuit breaker (5 failures/60 s -> open 2 min; 429 retry-after)."""

    def __init__(
        self,
        *,
        failure_threshold: int = 5,
        window_seconds: float = 60.0,
        open_seconds: float = 120.0,
    ) -> None:
        self.failure_threshold = failure_threshold
        self.window_seconds = window_seconds
        self.open_seconds = open_seconds
        self._failures: dict[str, deque[float]] = {}
        self._open_until: dict[str, float] = {}

    def reset(self) -> None:
        for target in list(self._open_until.keys()):
            AI_BREAKER_OPEN.labels(target=target).set(0)
        self._failures.clear()
        self._open_until.clear()

    def is_open(self, target: str, *, now: float | None = None) -> bool:
        t = time.monotonic() if now is None else now
        until = self._open_until.get(target, 0.0)
        opened = t < until
        AI_BREAKER_OPEN.labels(target=target).set(1 if opened else 0)
        return opened

    def cool_down(
        self, target: str, retry_after_seconds: float, *, now: float | None = None
    ) -> None:
        t = time.monotonic() if now is None else now
        delay = max(1.0, min(float(retry_after_seconds), 600.0))
        until = max(self._open_until.get(target, 0.0), t + delay)
        self._open_until[target] = until
        AI_BREAKER_OPEN.labels(target=target).set(1)

    def record_failure(self, target: str, *, now: float | None = None) -> bool:
        t = time.monotonic() if now is None else now
        dq = self._failures.setdefault(target, deque())
        dq.append(t)
        cutoff = t - self.window_seconds
        while dq and dq[0] < cutoff:
            dq.popleft()
        if len(dq) >= self.failure_threshold:
            self._open_until[target] = t + self.open_seconds
            AI_BREAKER_OPEN.labels(target=target).set(1)
            return True
        return False

    def record_success(self, target: str) -> None:
        self._failures.pop(target, None)
        self._open_until.pop(target, None)
        AI_BREAKER_OPEN.labels(target=target).set(0)


@dataclass
class AiBudgetManager:
    """Per-group daily request/paise cap plus global 80% soft stop."""

    _group_requests: dict[tuple[str, str], int] = field(default_factory=dict)
    _group_paise: dict[tuple[str, str], int] = field(default_factory=dict)
    _global_requests: dict[str, int] = field(default_factory=dict)
    _speech_requests: dict[tuple[str, str], int] = field(default_factory=dict)
    _speech_paise: dict[tuple[str, str], int] = field(default_factory=dict)

    def reset(self) -> None:
        self._group_requests.clear()
        self._group_paise.clear()
        self._global_requests.clear()
        self._speech_requests.clear()
        self._speech_paise.clear()

    @staticmethod
    def _today_key() -> str:
        return datetime.now(tz=UTC).date().isoformat()

    def check_and_reserve(self, group_id: str, *, estimated_paise: int = 1) -> None:
        settings = get_settings()
        day = self._today_key()
        key = (day, group_id)

        global_soft_cap = max(1, int(settings.global_daily_model_limit * 0.8))
        if self._global_requests.get(day, 0) >= global_soft_cap:
            raise AppError(
                code="RATE_LIMITED",
                message="Global daily AI soft limit (80%) reached.",
                message_ta="இன்றைய AI பயன்பாட்டு வரம்பு எட்டப்பட்டது. உள்ளூர் குரல் வசதி தொடரும்.",
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                retryable=True,
                details={"scope": "global_soft_stop"},
            )

        if self._group_requests.get(key, 0) >= settings.ai_daily_request_budget_per_group:
            raise AppError(
                code="RATE_LIMITED",
                message="Group daily AI request budget exhausted.",
                message_ta="உங்கள் குழுவின் இன்றைய AI வரம்பு முடிந்தது. ஆஃப்லைன் குரல் வசதி செயல்படும்.",
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                retryable=True,
                details={"scope": "group_requests"},
            )

        if self._group_paise.get(key, 0) + estimated_paise > settings.ai_daily_budget_paise:
            raise AppError(
                code="RATE_LIMITED",
                message="Group daily AI cost budget exhausted.",
                message_ta="இன்றைய AI செலவு வரம்பு முடிந்தது. ஆஃப்லைன் குரல் வசதி செயல்படும்.",
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                retryable=True,
                details={"scope": "group_paise"},
            )

        self._group_requests[key] = self._group_requests.get(key, 0) + 1
        self._group_paise[key] = self._group_paise.get(key, 0) + estimated_paise
        self._global_requests[day] = self._global_requests.get(day, 0) + 1

    def reserve_speech(self, group_id: str, *, estimated_paise: int) -> None:
        """Speech is priced per second and character, so it has its own daily caps."""
        settings = get_settings()
        key = (self._today_key(), group_id)
        requests = self._speech_requests.get(key, 0) + 1
        paise = self._speech_paise.get(key, 0) + estimated_paise
        if (
            requests > settings.speech_daily_request_budget_per_group
            or paise > settings.speech_daily_budget_paise
        ):
            raise AppError(
                code="RATE_LIMITED",
                message="Group daily speech budget exhausted.",
                message_ta="இன்றைய குரல் சேவை வரம்பு முடிந்தது. போனின் குரல் வசதி தொடரும்.",
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                retryable=True,
                details={"scope": "group_speech"},
            )
        self._speech_requests[key] = requests
        self._speech_paise[key] = paise


_DEFAULT_BREAKER = CircuitBreaker()
_DEFAULT_BUDGET = AiBudgetManager()


def get_circuit_breaker() -> CircuitBreaker:
    return _DEFAULT_BREAKER


def get_budget_manager() -> AiBudgetManager:
    return _DEFAULT_BUDGET


def reset_ai_runtime_state() -> None:
    _DEFAULT_BREAKER.reset()
    _DEFAULT_BUDGET.reset()


async def require_cloud_ai_consent(
    db: AsyncSession,
    *,
    group_id: str,
    member_id: str,
) -> None:
    """Enforce DPDP `cloud_ai` consent strictly before any provider call (T-GROQ-6, T-LYZR-7)."""
    row = (
        await db.execute(
            select(Consent)
            .where(
                Consent.group_id == group_id,
                Consent.member_id == member_id,
                Consent.purpose == "cloud_ai",
                Consent.deleted_at.is_(None),
            )
            .order_by(Consent.updated_at.desc(), Consent.created_at.desc())
            .limit(1)
        )
    ).scalar_one_or_none()
    if row is None or not row.granted or row.revoked_at is not None:
        raise AppError(
            code="CLOUD_CONSENT_REQUIRED",
            message="Explicit cloud AI consent is required before calling cloud AI.",
            message_ta="மேகக்கணி AI பயன்படுத்த உங்கள் சம்மதம் தேவை.",
            status_code=status.HTTP_403_FORBIDDEN,
            details={"purpose": "cloud_ai"},
        )


def strip_json_fences(raw_text: str) -> str:
    """Strip markdown ```json ... ``` wrappers if returned by an LLM (T-LYZR-2)."""
    text = raw_text.strip()
    if text.startswith("```"):
        lines = text.splitlines()
        if lines and lines[0].startswith("```"):
            lines = lines[1:]
        if lines and lines[-1].strip().startswith("```"):
            lines = lines[:-1]
        return "\n".join(lines).strip()
    return text


def extract_numbers_from_text(text: str) -> set[int]:
    """Extract all digit numbers plus Tamil/English number words spoken in text."""
    found: set[int] = set()
    for token in _NUMBER_RE.findall(text):
        cleaned = token.replace(",", "")
        try:
            if "." in cleaned:
                found.add(int(float(cleaned)))
            else:
                found.add(int(cleaned))
        except ValueError:
            pass

    words = [
        re.sub(r"^[,₹.!?;:\"'()]+|[,₹.!?;:\"'()]+$", "", w.lower())
        for w in text.split()
    ]
    current_compound = 0
    for w in words:
        if not w:
            continue
        if w in _TAMIL_THOUSANDS:
            val = _TAMIL_THOUSANDS[w]
            found.add(val)
            current_compound += val
            continue
        if w in _TAMIL_HUNDREDS:
            val = _TAMIL_HUNDREDS[w]
            found.add(val)
            current_compound += val
            continue
        if w in _TAMIL_TENS:
            val = _TAMIL_TENS[w]
            found.add(val)
            current_compound += val
            continue
        if w in _TAMIL_TEENS:
            val = _TAMIL_TEENS[w]
            found.add(val)
            current_compound += val
            found.add(current_compound)
            current_compound = 0
            continue
        if w in _TAMIL_ONES:
            val = _TAMIL_ONES[w]
            found.add(val)
            current_compound += val
            found.add(current_compound)
            continue
        if w in _ENGLISH_NUMBERS:
            val = _ENGLISH_NUMBERS[w]
            found.add(val)
            current_compound += val
            found.add(current_compound)
            continue
        if current_compound > 0:
            found.add(current_compound)
            current_compound = 0
    if current_compound > 0:
        found.add(current_compound)
    return found


def validate_and_ground_nlu(raw_content: str, transcript: str) -> dict[str, Any]:
    """Validate against shared/schemas/nlu.json and enforce T-GROQ-3 number cross-check."""
    parsed = json.loads(strip_json_fences(raw_content))
    if not isinstance(parsed, dict):
        raise ValueError("NLU payload must be a JSON object.")

    keys = set(parsed.keys())
    if keys != _NLU_REQUIRED_KEYS:
        raise ValueError(f"NLU keys mismatch: {sorted(keys)}")

    intent = parsed.get("intent")
    if not isinstance(intent, str) or intent not in _ALLOWED_NLU_INTENTS:
        raise ValueError(f"Unsupported NLU intent: {intent!r}")

    for str_key in ("product", "member_name", "work_date"):
        val = parsed.get(str_key)
        if val is not None and not isinstance(val, str):
            raise ValueError(f"{str_key} must be string or null.")
    if parsed.get("work_date") is not None:
        wd = str(parsed["work_date"])
        if wd not in {"today", "yesterday"} and _ISO_DATE_RE.match(wd) is None:
            parsed["work_date"] = None

    grounded_nums = extract_numbers_from_text(transcript)
    int_mins = {
        "quantity": 1,
        "deadline_days": 1,
        "price_per_unit_rupees": 0,
        "total_price_rupees": 0,
        "units": 1,
    }
    clean_int_slots: dict[str, int | None] = {}
    for key, min_val in int_mins.items():
        val = parsed.get(key)
        if val is None:
            clean_int_slots[key] = None
            continue
        if isinstance(val, bool) or not isinstance(val, int) or val < min_val:
            raise ValueError(f"{key} must be integer >= {min_val} or null.")
        # T-GROQ-3: number must appear in transcript, else drop slot
        clean_int_slots[key] = val if val in grounded_nums else None

    slots: dict[str, Any] = {}
    if parsed["product"] is not None:
        slots["product"] = parsed["product"]
    if clean_int_slots["quantity"] is not None:
        slots["quantity"] = clean_int_slots["quantity"]
    if clean_int_slots["deadline_days"] is not None:
        slots["deadline_days"] = clean_int_slots["deadline_days"]
    if clean_int_slots["price_per_unit_rupees"] is not None:
        slots["price_per_unit_paise"] = clean_int_slots["price_per_unit_rupees"] * 100
    if clean_int_slots["total_price_rupees"] is not None:
        slots["total_price_paise"] = clean_int_slots["total_price_rupees"] * 100
    if parsed["member_name"] is not None:
        slots["member_name"] = parsed["member_name"]
    if clean_int_slots["units"] is not None:
        slots["units"] = clean_int_slots["units"]
    if parsed["work_date"] is not None:
        slots["work_date"] = parsed["work_date"]

    missing: list[str] = []
    if intent == "create_order":
        if "product" not in slots:
            missing.append("product")
        if "quantity" not in slots:
            missing.append("quantity")
        if "deadline_days" not in slots:
            missing.append("deadline_days")
        if "price_per_unit_paise" not in slots and "total_price_paise" not in slots:
            missing.append("price")
    elif intent == "report_progress":
        if "units" not in slots:
            missing.append("units")

    return {
        "intent": intent,
        "confidence": 0.90 if not missing else 0.78,
        "slots": slots,
        "missing": missing,
    }


def _normalized_number_tokens(text: str) -> list[str]:
    return [tok.replace(",", "") for tok in _NUMBER_RE.findall(text)]


def explanation_numbers_match(original_text: str, candidate_text: str) -> bool:
    """Return True iff the set of numeric tokens in candidate equals original (T-GROQ-4)."""
    orig = set(_normalized_number_tokens(original_text))
    cand = set(_normalized_number_tokens(candidate_text))
    return orig == cand


def collect_snapshot_numbers(snapshot: Any) -> set[int]:
    """Collect all integer numbers present in a serialized coordinator snapshot."""
    text = json.dumps(snapshot, ensure_ascii=False)
    return extract_numbers_from_text(text)


def _strip_ungrounded_numbers(text: str, allowed_numbers: set[int]) -> str:
    def _replace(match: re.Match[str]) -> str:
        raw = match.group(0).replace(",", "")
        try:
            num = int(float(raw)) if "." in raw else int(raw)
        except ValueError:
            return "[—]"
        if num in allowed_numbers:
            return match.group(0)
        return "[—]"

    cleaned = _NUMBER_RE.sub(_replace, text)
    return re.sub(r"\s{2,}", " ", cleaned).strip()


def validate_and_sanitize_coordinator_payload(
    raw_content: str,
    *,
    allowed_numbers: set[int],
    known_member_ids: set[str],
    known_order_ids: set[str],
) -> dict[str, Any]:
    """Validate coordinator JSON against coordinator_response.json (T-LYZR-1..4,8,9)."""
    parsed = json.loads(strip_json_fences(raw_content))
    if not isinstance(parsed, dict):
        raise ValueError("Coordinator response must be a JSON object.")
    if set(parsed.keys()) != _COORDINATOR_REQUIRED_KEYS:
        raise ValueError("Coordinator response keys do not match coordinator_response.json.")

    answer_ta = parsed.get("answer_ta")
    answer_en = parsed.get("answer_en")
    citations = parsed.get("citations")
    suggest_plan = parsed.get("suggest_plan")

    if not isinstance(answer_ta, str) or not isinstance(answer_en, str):
        raise ValueError("answer_ta and answer_en must be strings.")
    if not isinstance(citations, list) or not all(isinstance(c, str) for c in citations):
        raise ValueError("citations must be a list of strings.")
    if suggest_plan is not None and not isinstance(suggest_plan, dict):
        raise ValueError("suggest_plan must be object or null.")

    known_entities = known_member_ids | known_order_ids
    for cit in citations:
        if cit.startswith("mem_") and cit not in known_member_ids:
            raise ValueError(f"Unknown member_id in citations: {cit}")
        if cit not in known_entities:
            raise ValueError(f"Unknown entity citation: {cit}")

    for txt in (answer_ta, answer_en):
        for ref_id in _ENTITY_ID_RE.findall(txt):
            if ref_id.startswith("mem_") and ref_id not in known_member_ids:
                raise ValueError(f"Hallucinated member_id in answer: {ref_id}")
            if ref_id.startswith("ord_") and ref_id not in known_order_ids:
                raise ValueError(f"Unknown order_id in answer: {ref_id}")

    if isinstance(suggest_plan, dict):
        for key in ("member_id", "from_member_id", "to_member_id", "target_member_id"):
            val = suggest_plan.get(key)
            if isinstance(val, str) and val not in known_member_ids:
                raise ValueError(f"Hallucinated member_id in suggest_plan: {val}")
        ord_val = suggest_plan.get("order_id")
        if isinstance(ord_val, str) and ord_val not in known_order_ids:
            raise ValueError(f"Unknown order_id in suggest_plan: {ord_val}")

    safe_ta = _strip_ungrounded_numbers(answer_ta, allowed_numbers)
    safe_en = _strip_ungrounded_numbers(answer_en, allowed_numbers)

    return {
        "answer_ta": safe_ta,
        "answer_en": safe_en,
        "citations": citations,
        "suggest_plan": suggest_plan,
    }
