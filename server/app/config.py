from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Server configuration loaded from environment variables (docs/08 §4, 23, 27)."""

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    # Database & Auth
    database_url: str = "sqlite+aiosqlite:///./kuralvi_dev.db"
    jwt_secret: str = "dev-insecure-jwt-secret"
    job_secret: str = "dev-insecure-job-secret"

    # Groq (only cloud LLM provider, and STT fallback; server-side only)
    groq_api_key: str = ""
    groq_model_primary: str = "openai/gpt-oss-120b"
    groq_model_fallback: str = "llama-3.1-8b-instant"
    groq_stt_model: str = "whisper-large-v3-turbo"
    ai_daily_request_budget_per_group: int = 200
    ai_daily_budget_paise: int = 500
    global_daily_model_limit: int = 1000

    # Sarvam (speech in six languages; server-side only)
    sarvam_api_key: str = ""
    sarvam_base_url: str = "https://api.sarvam.ai"
    sarvam_stt_model: str = "saaras:v4"
    sarvam_tts_model: str = "bulbul:v3"
    sarvam_tts_speaker: str = "kavitha"
    sarvam_translate_model: str = "mayura:v1"
    speech_daily_request_budget_per_group: int = 400
    speech_daily_budget_paise: int = 2000

    # Lyzr (optional web coordinator, off by default)
    lyzr_enabled: bool = False
    lyzr_api_key: str = ""
    lyzr_base_url: str = "https://agent-prod.studio.lyzr.ai"
    lyzr_agent_id_coordinator: str = ""

    # Simulated / Sandbox Modes
    otp_mode: str = "simulated"
    upi_mode: str = "simulated"

    # Push, Errors, CORS
    fcm_service_account_json: str = ""
    sentry_dsn: str = ""
    cors_origins: str = "http://localhost:8080,http://localhost:3000,http://localhost:5173"

    @property
    def cors_origin_list(self) -> list[str]:
        return [origin.strip() for origin in self.cors_origins.split(",") if origin.strip()]


@lru_cache
def get_settings() -> Settings:
    return Settings()
