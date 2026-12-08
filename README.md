# Kuralvi (குரல்வி)

**An offline-first, Tamil-first voice-driven agentic assistant for Women's Self-Help Group (SHG) order fulfilment and transparent fair pay.**

> From *"we got a bulk order"* to *"every member was paid fairly, and she can hear why."*

- **Offline-First & Encrypted:** 25-table encrypted Drift + SQLCipher store on Android with single-write-path `OpWriter`, SHA-256 hash-chained audit logs, and automatic background sync (`Workmanager`).
- **Tamil-First Voice & Local SLM:** 16 kHz mono PCM + ZCR/RMS VAD capture, `sherpa_onnx` / Android SpeechRecognizer STT, `flutter_tts` + `speakNumbers` Tamil verbalisation, rule-based NLU (`RulesNluGrammar`), and schema-constrained Gemma 3 1B int4 (`flutter_gemma`).
- **Deterministic Integer-Paise Fair Pay:** Zero floating-point money maths across Dart (`kuralvi_domain`), Python (`server/app/domain`), and TypeScript (`apps/dashboard_web/src/domain/money.ts`), verified byte-for-byte via 24 golden fixtures.
- **Role-Specific UX:** Hub-and-spoke Member Android screens + Digital Sakhi assisted mode + Simulated Missed-Call IVR (`apps/mobile`), alongside a full Group Leader Web Console (`apps/dashboard_web`).

---

## Table of Contents

- [Architecture Overview](#architecture-overview)
- [Monorepo Structure](#monorepo-structure)
- [Core Capabilities & Features](#core-capabilities--features)
  - [Deterministic Domain Engine & Parity](#deterministic-domain-engine--parity)
  - [Android Mobile App (`apps/mobile`)](#android-mobile-app-appsmobile)
  - [Group Leader Web Dashboard (`apps/dashboard_web`)](#group-leader-web-dashboard-appsdashboard_web)
  - [FastAPI Backend & Cloud AI (`server/`)](#fastapi-backend--cloud-ai-server)
- [Tech Stack & Pinned Toolchain](#tech-stack--pinned-toolchain)
- [Quick Start & Local Development](#quick-start--local-development)
- [Testing, Linting & Quality Gates](#testing-linting--quality-gates)
- [Security, Privacy & Engineering Invariants](#security-privacy--engineering-invariants)
- [Mocks, Sandboxes & External Integrations Disclosure](#mocks-sandboxes--external-integrations-disclosure)
- [Remaining Hardware & Operational Checklist](#remaining-hardware--operational-checklist)
- [Documentation Index](#documentation-index)

---

## Architecture Overview

### 1. Multi-Client, Offline-First System Architecture

```mermaid
flowchart TB
    subgraph Mobile["Android Mobile App (apps/mobile · Flutter)"]
        MemberUI["Member Hub-and-Spoke (M01–M12)<br/>Digital Sakhi Mode · Simulated IVR"]
        LeaderUI["Leader / Approver / Operator (L00–L19)<br/>Onboarding (S01–S08)"]
        Voice["Voice & Hybrid NLU<br/>16 kHz PCM + VAD · sherpa_onnx / SpeechRecognizer<br/>RulesNluGrammar + Gemma 3 1B int4 (flutter_gemma)"]
        Agent["Agent Core<br/>10-State OrchestratorFsm · ApprovalGate (PIN)<br/>16 Typed Tools · CaseMemory · ADR-23 Monitor"]
        WritePath["OpWriter (Single Write Path)"]
        DB[("SQLCipher Drift DB<br/>25 Tables + Hash-Chained audit_log")]
        SyncWorker["SyncWorker (Workmanager + Backoff)"]
    end

    subgraph Shared["Shared Dart Workspace Packages"]
        Domain["kuralvi_domain (Pure Dart · Integer Paise)"]
        L10n["kuralvi_l10n (ta/en ARB + speakNumbers)"]
        UiPkg["kuralvi_ui (WCAG AA · 56dp/48dp · Tamil Fonts)"]
        ApiPkg["kuralvi_api (Dio + Typed DTOs)"]
    end

    subgraph Web["Group Leader Web Console (apps/dashboard_web · React 19 + TS + Vite)"]
        WebUI["10 Leader Routes + AI Coordinator Rail<br/>Offline Local Workspace Fallback"]
    end

    subgraph Server["FastAPI Backend (server/)"]
        API["Auth/OTP/QR · /v1/sync/{push,pull,ack}<br/>/v1/ledgers/* · /v1/dashboard/* · /v1/ai/*"]
        PyDomain["server/app/domain (Byte-for-Byte Parity w/ Dart)"]
        PG[("PostgreSQL / SQLite + Alembic<br/>Immutable audit_log Triggers")]
        CloudAI["Groq LLM + Whisper STT · Optional Lyzr LangGraph"]
        SimUPI["SimulatedUpiAdapter<br/>(3x Retries · Zero VPA · Simulated Only)"]
    end

    MemberUI --> Voice
    LeaderUI --> Voice
    Voice --> Agent --> WritePath --> DB
    MemberUI --> Agent
    LeaderUI --> Agent
    WritePath --> Domain
    DB --> SyncWorker --> ApiPkg --> API
    WebUI --> API
    API --> PyDomain --> PG
    API --> CloudAI
    API --> SimUPI
```

### 2. Order-to-Fair-Pay Lifecycle

```mermaid
flowchart LR
    Intake["F1: Voice Order Intake<br/>L02 · L03 ConfirmCard"] --> Cost["F2: BOM Costing & Allocation<br/>L04 THIN/LOSS · L05 Auto/Manual"]
    Cost --> Track["F3/F4: Offline Progress & Monitor<br/>M04/M05 · L06/L07 Reassign · IVR/Sakhi"]
    Track --> Compute["F5: Device Ledger Compute<br/>L08 Publish (Dispute Window)"]
    Compute --> MemberRev["Member Review & Disputes<br/>M06 Auto-Speak · M07 Why? · M08 Dispute · M09 Agree"]
    MemberRev --> Verify["Server Hash Verify<br/>POST /v1/ledgers/{id}/verify"]
    Verify -->|"Match (Phone = Server ✓)"| Quorum["F6: Quorum Gate (L09)<br/>Leader + 2nd Approver + >=50% Member Acks"]
    Verify -->|"LEDGER_MISMATCH"| Block["Blocked + Alert Metric<br/>(ledger_mismatch_total)"]
    Quorum -->|"Online-Only + PIN"| Release["SIMULATED_UPI Batch<br/>M06 Spoken Receipt (speakNumbers)"]
```

---

## Monorepo Structure

```text
kuralvi/
├── apps/
│   ├── mobile/                 # Offline-first Flutter Android app (Member, Sakhi, IVR, Leader, Approver, Operator)
│   └── dashboard_web/          # React 19 + TypeScript + Vite + Tailwind CSS v4 Group Leader Web Console
├── packages/
│   ├── kuralvi_domain/         # Pure Dart deterministic integer-paise costing, allocation, forecast & ledger engine
│   ├── kuralvi_l10n/           # Tamil (ta) & English (en) ARB translations + Tamil number parser & speakNumbers
│   ├── kuralvi_ui/             # WCAG AA accessible design tokens, components & bundled Tamil/English fonts
│   └── kuralvi_api/            # Typed Dio HTTP client gateways (sync, auth, ledger/payout, dashboard, AI)
├── server/                     # FastAPI backend, Alembic migrations, Python domain parity module & AI routers
├── shared/
│   ├── fixtures/               # 24 golden JSON fixtures + demo_world.json (shared by Dart, Python & Web)
│   └── schemas/                # JSON schemas (e.g., schema-constrained NLU extraction in nlu.json)
├── bench/                      # 50x3 Tamil voice benchmark runner (run_bench.dart) & Groq/Lyzr smoke scripts
├── scripts/                    # Dependency, secret-scan & cross-language SHA-256 parity checks
└── docs/                       # Product specs, architecture docs, traceability matrix & implementation tracker
```

---

## Core Capabilities & Features

### Deterministic Domain Engine & Parity
- **Zero floating-point money math:** All calculations across [`packages/kuralvi_domain`](packages/kuralvi_domain), [`server/app/domain`](server/app/domain), and [`apps/dashboard_web/src/domain/money.ts`](apps/dashboard_web/src/domain/money.ts) use integer paise.
- **Covered algorithms:** BOM order costing (`OK` / `THIN` / `LOSS` alerts), capacity-capped fair work allocation, daily production pace forecasting, delay-based reassignment proposals, waterfall ledger payout distribution with rounding-to-group-fund, and payout quorum verification.
- **Cross-language verification:** 24 golden fixtures + property-based tests (`glados` in Dart, `hypothesis` in Python) checked byte-for-byte by [`scripts/check_parity.py`](scripts/check_parity.py).

### Android Mobile App (`apps/mobile`)
- **Member Experience (`M01–M12`, Hub-and-Spoke Comfort Redesign):**
  - Calm Hub Home (`M03`) without bottom navigation bars, FAB clutter, or red error styling; single primary voice CTA (*"Tell today's work"*), full-width Speakable rows (`My money`, `Messages`, `Call leader`), and large touch targets (`>= 56 dp` primary, `>= 48 dp` secondary).
  - Voice/stepper daily progress reporting (`M04`/`M05`), **My Work** assignment breakdown (`M05`), **My Earnings** + spoken **"Why this amount?"** (`M06`–`M07`), PIN-gated disputes (`M08`), payout agreement (`M09`), Announcements with heard receipts (`M10`), Records (`M11`), and **Me** (`M12`) with persistent text scaling (`1.0×` / `1.2×` / `1.4×`).
- **Accessibility & Last-Mile Modes:**
  - **Digital Sakhi Assisted Mode (`SakhiModeScreen`):** A trained helper unlocks with her own PIN, selects the member being assisted, and logs witnessed verbal consent before acting on her behalf.
  - **Simulated Missed-Call IVR (`SimulatedIvrScreen`):** Simulates a missed-call callback script reading work/money details and accepting keypad digit progress entry (tagged `[Simulated IVR]` in the audit trail; no real telephony call is placed).
- **Leader, Approver & Operator (`L00–L19`):**
  - Group setup (`L00`), KPI & Leader Today overview (`L01`), voice order intake & confirmation (`L02`–`L03`), BOM costing & Sandbox buyer quote (`L04`), Auto/Manual allocation & infeasibility guards (`L05`), behind-first order detail & delay reassignment (`L06`–`L07`), ledger publish + single-line dispute resolution + server hash verification (`L08`), Approver Mode & online-only `SIMULATED_UPI` quorum payout release (`L09`), Assisted Witnessed Entry (`L13`), Sync Center conflict diff (`L14`), Announcements (`L15`), versioned rules (`L17`), hash-chained activity feed (`L18`), and Payments (`L19`).
- **Onboarding (`S01–S08`):** Language selector, offline `KV1.` QR/code group join, shared-phone multi-profile `Argon2id` 4-digit PIN with 3-strike lockout, playback-gated DPDP consent naming Groq & Lyzr, model tiering (`T1`/`T2`/`T3`) + Wi-Fi SHA-256 download, mic check with keypad fallback, Settings/Disclosures, and Help.
- **Voice, SLM & Offline Agent Core:**
  - Tap-only 16 kHz mono PCM + ZCR/RMS VAD recorder (zero raw audio saved by default), swappable STT (`sherpa_onnx` IndicConformer-ta, Android `SpeechRecognizer`, retry-once keypad fallback), `DeviceTtsEngine` + Tamil `speakNumbers`.
  - Hybrid NLU: `RulesNluGrammar` (9 intents) + Gemma 3 1B int4 (`flutter_gemma 0.12.6`) constrained by [`shared/schemas/nlu.json`](shared/schemas/nlu.json), `T-NLU-3` numeric hallucination guard, lazy load after STT, 60 s idle eviction, and OOM auto-disable.
  - 10-state `OrchestratorFsm`, 16 typed `OpWriter`-only tools, PIN-gated expiring proposals (`ApprovalGate`), `<= 200`-turn `CaseMemoryService`, bilingual `AgentRecovery`, and `ADR-23` 08:00 `OrderMonitor`.

### Group Leader Web Dashboard (`apps/dashboard_web`)
Desktop & responsive Group Leader console built with React 19, TypeScript, Vite, Tailwind CSS v4, Recharts, and TanStack Query/Table (see [`apps/dashboard_web/README.md`](apps/dashboard_web/README.md)):

| Route | Screen | Key Capabilities |
|---|---|---|
| `/login` | Leader Sign-In | Split brand/auth card with Group Leader credential validation, EN/தமிழ் switch, and automatic offline local workspace fallback |
| `/` | Dashboard Home | 4 pastel KPI tiles, 6-month Production & Revenue chart, Monthly Goal card, AI Coordinator card, Orders Due Soon, Pending Member Payouts, Activity timeline, Production Progress table |
| `/orders`, `/orders/:orderId` | Clients & Orders | Orders/Clients tabs, SVG product thumbnails, coral Create Order modal, member allocation editor, profitability & 5-step pipeline panel, order detail charts |
| `/members`, `/members/:memberId` | Members & Work | Member roster with capacity, progress bars, active/AI consent badges, Add/Edit Member flows |
| `/finance`, `/finance/:ledgerId` | Payments & Ledger | Order verification hash check, Member Payments with `Pay via UPI` drawer (GPay/PhonePe/Paytm simulation + receipt modal), Transaction Ledger, Pool Waterfall Breakdown |
| `/approvals` | Approvals & Quorum | Quorum checklist (Leader + 2nd Approver + >=50% Member Acks) & Simulated UPI batch payout release |
| `/announcements` | Group Chat | Broadcast bilingual announcements & draft messages with AI assistance |
| `/inventory` | Inventory | Material SKU list, low-stock alerts, Restock/Use quantity adjustments, Add Material modal |
| `/reports` | Analytics & Reports | Period filter (`7`/`30`/`90`/`all`), stacked Revenue Over Time (`By Product`/`By Client`), Weekly Production Output, Member Leaderboard, Top Earners, Fulfillment Metrics, CSV export |
| `/audit` | Activity Log | Hash-chained audit event log with actor filter, search, and CSV export |
| `/settings` | Settings | SHG group profile editor, online/offline connectivity switch, local data reset, and external integration disclosures |

- **Live Sync & AI Rail:** 15-second summary polling while online, slide-over **AI Coordinator** panel (`W09`, Lyzr with Groq fallback, PII-minimized snapshots, read-only), `Ctrl+K` global search modal, and zero-overflow responsive tables.

### FastAPI Backend & Cloud AI (`server/`)
- **Auth & Groups (`/v1/auth/*`, `/v1/devices/register`, `/v1/groups*`):** Simulated OTP issuance & verification, JWT access/refresh token rotation, device registration, `KV1.` QR join metadata, and group tenancy RBAC guards.
- **Offline Sync Engine (`/v1/sync/push`, `/v1/sync/pull`, `/v1/sync/ack`):** Idempotent operation ingestion, conflict handling, server cursor pull, and client acknowledgement.
- **Ledger & Simulated Payouts (`/v1/orders/{order_id}/ledger`, `/v1/ledgers/{ledger_id}/*`, `/v1/payout-batches/{batch_id}`):** Server-side deterministic ledger hash verification (`LEDGER_MISMATCH` blocking), `SimulatedUpiAdapter` payout batch/single-member execution (3× retries, zero VPA storage), and line receipt retrieval.
- **Dashboard Read & Leader Write APIs (`/v1/dashboard/*`):** Summary read models plus Group Leader write endpoints for creating/updating orders, updating allocations, recording member progress, managing members, deciding AI proposals, updating group profile, and posting announcements.
- **Consent-Gated Cloud AI (`/v1/ai/extract`, `/v1/ai/explain`, `/v1/ai/chat`, `/v1/ai/draft-announcement`, `/v1/speech/stt`):** Server-side-only keys for Groq (`openai/gpt-oss-120b` primary → `llama-3.1-8b-instant` fallback, `whisper-large-v3-turbo` STT) and optional Lyzr Web Coordinator (`LYZR_ENABLED=true`), with circuit breakers, per-group request/paise budgets, and strict exclusion of financial write tools.
- **Scheduled Jobs & Health (`/v1/jobs/daily-monitor`, `/healthz`, `/readyz`, Prometheus metrics):** Automated deadline/pace monitoring and readiness probes.

---

## Tech Stack & Pinned Toolchain

| Component | Stack / Pinned Version | Details |
|---|---|---|
| **Mobile App** | Flutter `3.47.8` · Dart `^3.10.0` (`>=3.10`) | Riverpod, GoRouter, Drift + SQLCipher, `flutter_secure_storage`, Workmanager, `sherpa_onnx`, `flutter_tts`, `flutter_gemma`, `very_good_analysis` |
| **Web Dashboard** | React `19.1` · TypeScript `5.8` · Vite `6` · Node `24.x` | Tailwind CSS v4, React Router v7, TanStack Query v5, TanStack Table v8, Recharts, Lucide, `@fontsource/noto-sans-tamil` / `baloo-thambi-2` |
| **Backend Server** | Python `>=3.12` (`3.12.5`) · `uv 0.7.8` | FastAPI, Uvicorn, Pydantic v2, SQLAlchemy 2 (asyncpg / aiosqlite), Alembic, PyJWT, Argon2id, SlowAPI, Structlog, Prometheus, Sentry, Groq, LangGraph |
| **Repo Verification** | Vitest, Pytest, `glados`, `hypothesis` | Ruff, Mypy, ESLint, Dart/Flutter Analyzer, custom Python dependency/secret/parity scripts |

---

## Quick Start & Local Development

### Prerequisites & Environment Configuration

1. Install **Python `>=3.12` + `uv`**, **Node.js `24.x`**, and **Flutter `3.47.8`** (with Dart `^3.10.0`).
2. Copy [`server/.env.example`](server/.env.example) to `server/.env` (never commit real secrets; templates contain no secrets):

```bash
cp server/.env.example server/.env
```

Key environment variables (see [`.env.example`](.env.example) for the complete reference):

| Variable | Default / Example | Purpose |
|---|---|---|
| `DATABASE_URL` | `sqlite+aiosqlite:///./kuralvi_dev.db` | Local SQLite dev DB or PostgreSQL `postgresql+asyncpg://...` |
| `JWT_SECRET`, `JOB_SECRET` | Change before production | JWT signing secret & daily monitor job auth token |
| `OTP_MODE`, `UPI_MODE` | `simulated`, `simulated` | Keeps OTP & UPI explicitly sandboxed |
| `CORS_ORIGINS` | `http://localhost:8080,http://localhost:3000` | Allowed origins for local mobile/web clients |
| `GROQ_API_KEY` | *(empty by default)* | Optional server-side Groq key for Cloud LLM & Whisper STT |
| `LYZR_ENABLED`, `LYZR_API_KEY` | `false`, *(empty)* | Optional Lyzr Studio coordinator integration |

### 1. Run the FastAPI Backend (`server/`)

```bash
cd server
uv sync
uv run alembic upgrade head
uv run python -m scripts.seed_demo
uv run uvicorn app.main:app --reload
```

Verify health at `http://localhost:8000/healthz` and `http://localhost:8000/readyz`.

### 2. Run the Group Leader Web Dashboard (`apps/dashboard_web/`)

```bash
cd apps/dashboard_web
npm install
npm run dev
```

Open **`http://localhost:3000`** in your browser. If the backend server is offline, signing in with the Group Leader credentials automatically activates the seeded local Mullai SHG workspace.

**Group Leader Login Credentials:**
- **Username:** `kavitha@mullai.shg` (also accepts `kavitha` or `+919000001000`)
- **Password:** `kuralvi@123`

### 3. Run the Flutter Mobile App (`apps/mobile/`)

```bash
# At repository root — resolve all pub workspace dependencies
dart pub get

# Generate Drift database code if modifying schema/tables
cd apps/mobile && dart run build_runner build -d

# Launch on an Android emulator or device
flutter run -d <android-device> -t apps/mobile/lib/main.dart --dart-define=KURALVI_API_BASE_URL=http://10.0.2.2:8000
```

---

## Testing, Linting & Quality Gates

### Backend (`server/`)
```bash
cd server
uv run ruff check .
uv run pytest -v
```

### Web Dashboard (`apps/dashboard_web/`)
```bash
cd apps/dashboard_web
npm run typecheck
npm run lint
npm test
npm run build
```

### Dart Packages & Flutter App (`packages/*` & `apps/mobile/`)
```bash
dart test packages/kuralvi_domain
dart test packages/kuralvi_api
cd packages/kuralvi_l10n && flutter test
cd ../../packages/kuralvi_ui && flutter test
cd ../../apps/mobile && flutter analyze --fatal-infos && flutter test
```

### Repository Guards (Run at Repo Root)
```bash
python scripts/check_dependencies.py   # Package boundary & kuralvi_ui token isolation
python scripts/check_secrets.py        # Secret scan across repo & built web bundle
python scripts/check_parity.py         # Dart vs Python SHA-256 parity across 24 fixtures
```

---

## Security, Privacy & Engineering Invariants

Detailed invariants live in [`CLAUDE.md`](CLAUDE.md) and [`docs/16-security-privacy.md`](docs/16-security-privacy.md):
- **Integer-Paise Money Math:** Floating-point arithmetic is banned in financial domain logic; residual rounding goes transparently to the group fund.
- **Single-Write-Path & Immutable Audit Chain:** All local writes go through `OpWriter` -> `op_log` + SHA-256 hash-chained `audit_log`; PostgreSQL enforces `audit_log` immutability via `UPDATE`/`DELETE` triggers.
- **Encrypted Device Storage & Shared-Phone Auth:** 25-table Drift + SQLCipher database keyed from Android Keystore (`flutter_secure_storage`), `Argon2id` 4-digit PINs with 3-strike lockout, and RBAC-filtered read repositories (`T-SEC-1`).
- **Explicit Consent & Data Minimization:** Playback-gated DPDP consent records (`core_records`, `cloud_ai`, `share_with_lender`, witnessed `assisted`), zero raw audio stored by default, zero UPI VPA IDs stored, PII-minimized web coordinator snapshots, and all Cloud AI keys restricted strictly to `server/`.

---

## Mocks, Sandboxes & External Integrations Disclosure

Per [`docs/16-security-privacy.md`](docs/16-security-privacy.md) §6, every simulated or sandboxed capability is explicitly labelled in both code and UI:

| Integration | Current Status |
|---|---|
| **OTP Authentication** | Simulated (fixed sandbox OTP `123456`; no live SMS sent) |
| **UPI Payouts** | Simulated (`SimulatedUpiAdapter` / `SIMULATED_UPI` — zero real money moved; zero VPAs stored) |
| **Missed-Call IVR** | Simulated UI workflow (`SimulatedIvrScreen`, `[Simulated IVR]` audit tag; no real PSTN/telephony call) |
| **WhatsApp / Buyer Quotes** | Sandbox status only (in-app and local `kuralvi://` notifications are real) |
| **Groq Cloud LLM & Whisper STT** | Real when online + consented (server-side only; off/fallback when offline) |
| **Lyzr Studio Web Coordinator** | Real when online + consented (`LYZR_ENABLED=true`; falls back to Groq/local insights when off) |
| **LokOS Integration** | Sandbox / mock format (records are not transmitted to live SRLM LokOS servers) |
| **ONDC / GeM / eSARAS** | Roadmap only |

---

## Remaining Hardware & Operational Checklist

- Live API smoke validation of [`bench/groq_smoke.py`](bench/groq_smoke.py) and [`bench/lyzr_smoke.py`](bench/lyzr_smoke.py) with supplied `GROQ_API_KEY` / `LYZR_API_KEY`.
- Physical 4 GB Android Argon2id timing calibration ([`docs/PIN_TUNING.md`](docs/PIN_TUNING.md)), 50×3 Tamil WAV voice benchmarks ([`bench/run_bench.dart`](bench/run_bench.dart)), and Android release APK build verification.
- Human sign-off on [`docs/MODEL_LICENCES.md`](docs/MODEL_LICENCES.md) and [`docs/ACCOUNTS_CHECKLIST.md`](docs/ACCOUNTS_CHECKLIST.md).

---

## Documentation Index

- [`CLAUDE.md`](CLAUDE.md) — Engineering invariants & non-negotiables
- [`apps/dashboard_web/README.md`](apps/dashboard_web/README.md) — Web dashboard setup, login & scripts
- [`docs/implementation/README.md`](docs/implementation/README.md) — Phase-wise implementation tracker
- [`docs/24-project-structure.md`](docs/24-project-structure.md) — Monorepo layout & package rules
- [`docs/TRACEABILITY.md`](docs/TRACEABILITY.md) — `FR-01..FR-18` requirements traceability matrix
- [`docs/16-security-privacy.md`](docs/16-security-privacy.md) — Security, privacy & mock disclosure policy
- [`docs/DEVIATIONS.md`](docs/DEVIATIONS.md) — Logged deviations from initial specifications
- [`docs/ACCOUNTS_CHECKLIST.md`](docs/ACCOUNTS_CHECKLIST.md) — External accounts & human setup checklist
