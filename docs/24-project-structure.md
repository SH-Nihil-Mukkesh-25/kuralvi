# 24 — Project Structure (Flutter + Python)

One Git repo. Dart side is a **pub workspace** so the phone app and the web dashboard share the domain engine, design system, API client and translations.

```
kuralvi/
├── pubspec.yaml                    # workspace root: lists apps/* and packages/*
├── melos.yaml                      # optional: scripts (bootstrap, test:all, gen)
├── analysis_options.yaml           # very_good_analysis
├── docs/                           # these design docs
├── shared/
│   ├── schemas/                    # JSON Schemas: ops, tools, nlu output (used by Dart + Python)
│   └── fixtures/golden/            # ledger/allocation/costing fixtures (Dart + Python tests)
│
├── packages/
│   ├── kuralvi_domain/             # PURE Dart, no Flutter: money, costing, allocation, forecast,
│   │   ├── lib/src/...             #   reassignment, ledger, quorum, order state machine
│   │   └── test/                   #   reads ../../shared/fixtures/golden
│   ├── kuralvi_ui/                 # design tokens (15), ThemeData, ThemeExtension, widgets:
│   │   └── lib/src/widgets/        #   MicButton, ConfirmCard, ProgressCard, MoneyCard, ProposalCard,
│   │                               #   SyncStateIcon, QuorumChecklist, PinPad, StatusChip, RoadmapBanner
│   ├── kuralvi_api/                # dio client, freezed DTOs, auth interceptor, error mapping (05)
│   └── kuralvi_l10n/               # ARB files (ta, en) + generated localizations, Tamil number verbaliser
│
├── apps/
│   ├── mobile/                     # Android app (Flutter)
│   │   ├── android/                # minSdk 29, mic permission, FCM, abiFilters arm64-v8a, armeabi-v7a
│   │   ├── lib/
│   │   │   ├── main.dart
│   │   │   ├── app/                # bootstrap, router (11), providers
│   │   │   ├── core/
│   │   │   │   ├── db/             # Drift tables (04), DAOs, migrations, SQLCipher
│   │   │   │   ├── oplog/          # OpWriter, UUIDv7
│   │   │   │   ├── sync/           # SyncWorker (workmanager), conflict handler
│   │   │   │   ├── auth/           # profiles, PIN (argon2 via native), token store
│   │   │   │   └── audit/
│   │   │   ├── voice/              # recorder, VAD, stt/ (sherpa_onnx, cloud), tts/
│   │   │   ├── nlu/                # grammar/, slm/ (flutter_gemma), cloud_nlu.dart, nlu_router.dart
│   │   │   ├── agent/              # orchestrator FSM, tools/, proposals, case_memory
│   │   │   ├── models/             # model_registry: download, sha256, tier detection
│   │   │   └── features/
│   │   │       ├── shared/         # S01–S08
│   │   │       ├── member/         # M01–M12
│   │   │       ├── leader/         # L00–L18
│   │   │       └── assisted/       # L13 operator flows
│   │   ├── assets/                 # earcons, fonts (offline), illustrations, fixed-phrase audio
│   │   ├── test/  integration_test/
│   │   └── pubspec.yaml
│   │
│   └── dashboard_web/              # Flutter Web dashboard (14)
│       ├── lib/
│       │   ├── main.dart  router.dart
│       │   ├── layout/             # sidebar, top bar, AI coordinator rail
│       │   └── pages/              # W01–W11 + roadmap pages
│       ├── web/                    # index.html, manifest, icons
│       └── pubspec.yaml
│
├── server/                         # Python backend
│   ├── pyproject.toml  uv.lock  Dockerfile  alembic.ini
│   ├── app/
│   │   ├── main.py                 # FastAPI app, middleware (request id, CORS, rate limit), routers
│   │   ├── config.py               # pydantic-settings (08 §4)
│   │   ├── db.py                   # async engine (asyncpg), session
│   │   ├── models/                 # SQLAlchemy models (04)
│   │   ├── schemas/                # Pydantic DTOs (05)
│   │   ├── auth/                   # OTP (simulated), JWT, RBAC deps
│   │   ├── groups/
│   │   ├── sync/                   # push/pull, idempotent apply, conflict
│   │   ├── domain/                 # Python mirror of kuralvi_domain (pure)
│   │   ├── ledgers/                # verify, release, quorum
│   │   ├── payments/               # UPI URI/QR builder, payment records, receipts (PDF)
│   │   ├── clients/  analytics/  chat/  search/
│   │   ├── ai/                     # groq_client.py, prompts/, extract, explain, chat (LangGraph)
│   │   ├── speech/                 # Groq Whisper STT proxy
│   │   ├── notify/                 # FCM sender
│   │   ├── dashboard/              # read models
│   │   ├── jobs/                   # daily_monitor (called by GitHub Actions cron)
│   │   ├── audit/
│   │   └── observability.py        # structlog, sentry, prometheus
│   ├── migrations/                 # Alembic
│   ├── scripts/seed_demo.py
│   └── tests/                      # unit, api, golden fixtures, security
│
├── bench/                          # 50-phrase Tamil set (audio + labels), run_bench, groq_smoke.py
└── .github/workflows/
    ├── ci.yml                      # dart analyze+test (workspace), pytest, fixtures parity
    ├── deploy-web.yml              # flutter build web → Cloudflare Pages
    ├── build-apk.yml               # signed release APK → GitHub Release
    ├── cron-daily-monitor.yml      # 08:00 IST → POST /v1/jobs/daily-monitor
    └── cron-backup.yml             # nightly pg_dump
```

## Package dependency rules
```
kuralvi_domain   ← depends on nothing (pure Dart)
kuralvi_l10n     ← intl
kuralvi_ui       ← flutter, kuralvi_l10n
kuralvi_api      ← dio, freezed, kuralvi_domain (DTO ↔ domain mapping)
apps/mobile      ← all packages + device plugins
apps/dashboard_web ← kuralvi_domain, kuralvi_ui, kuralvi_api, kuralvi_l10n (NO device plugins)
server/app/domain ← mirrors kuralvi_domain; parity enforced by shared/fixtures/golden
```
`apps/dashboard_web` must not import `sherpa_onnx`, `flutter_gemma`, `drift` native libs, or `workmanager` (they don't support web).

## Local dev commands
```bash
# Dart
dart pub get                                   # at repo root (workspace)
dart run build_runner build -d                 # in packages needing codegen
flutter test packages/kuralvi_domain
flutter run -d <android-device> -t apps/mobile/lib/main.dart
flutter run -d chrome  (inside apps/dashboard_web)

# Python
cd server && uv sync && uv run alembic upgrade head
uv run uvicorn app.main:app --reload
uv run pytest
uv run python -m scripts.seed_demo
```
