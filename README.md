<p align="center">
  <img src="docs/images/banner.png" alt="Kuralvi: fair pay she can see, hear and question. A voice-first app and website for women's Self-Help Groups." width="100%">
</p>

<h1 align="center">Kuralvi (குரல்வி)</h1>

<p align="center">
  <strong>Voice-first order and payout platform for women's Self-Help Groups.</strong><br>
  From "we got a bulk order" to "every member was paid fairly, and she can hear why."
</p>

<p align="center">
  <a href="#demo-video">Demo video</a> |
  <a href="#screenshots">Screenshots</a> |
  <a href="#how-it-works">How it works</a> |
  <a href="#quick-start">Quick start</a> |
  <a href="#architecture">Architecture</a> |
  <a href="#prototype-status">Prototype status</a> |
  <a href="#documentation">Documentation</a>
</p>

---

## Demo video

<p align="center">
  <a href="https://youtu.be/L95YuEIkQec">
    <img src="docs/images/demo-video.png" alt="Watch the Kuralvi demo video on YouTube: She can hear why" width="88%">
  </a>
</p>

<p align="center">
  <strong>Meena stitched 24 bags. Nobody could tell her what she earned. Kuralvi can.</strong>
</p>

<p align="center">
  <a href="https://youtu.be/eeqr-YKdCvI"><img src="https://img.shields.io/badge/Watch_on_YouTube-0B4A39?style=for-the-badge&logo=youtube&logoColor=white" alt="Watch on YouTube"></a>
</p>

<div align="center">

| [0:00](https://youtu.be/eeqr-YKdCvI) | [0:51](https://youtu.be/eeqr-YKdCvI?t=51) | [1:25](https://youtu.be/eeqr-YKdCvI?t=85) | [1:40](https://youtu.be/eeqr-YKdCvI?t=100) | [2:04](https://youtu.be/eeqr-YKdCvI?t=124) | [2:30](https://youtu.be/eeqr-YKdCvI?t=150) |
|:---:|:---:|:---:|:---:|:---:|:---:|
| The problem | Order by voice | Five languages | Works offline | "Why this amount?" | Web console |

</div>

<p align="center">
  <sub>Demo data. Voices are AI-generated. UPI payments and the missed-call line are simulated.</sub>
</p>

---

## The problem

When a Self-Help Group (SHG) takes a bulk order, the work is shared by many women working from home. Prices are guessed, work is split by word of mouth, delays are noticed late, and members receive an amount without knowing how it was worked out.

## The solution

Kuralvi keeps one shared record of the whole order, through two connected products:

| Product | Who it is for | What it does |
|---|---|---|
| **Mobile app** (Android) | Group leaders and members | Take orders by voice, check costs, share work, report progress, and see and hear earnings. Core work continues without internet. |
| **Website** | Group leaders | See orders, members, stock, payments, approvals and reports in one place. |

### What makes it different

- **Pay that explains itself.** A member can ask "Why this amount?" and hear the answer in Tamil or English.
- **Built for limited reading.** Voice, pictures, large buttons and read-aloud screens. A trusted helper, the Digital Sakhi, can assist after the member agrees aloud.
- **AI assists, people decide.** AI understands speech and prepares proposals. Fixed rules calculate all money, and people approve.
- **Shared approval.** The group payout needs the leader, a second approver and at least half of the members, with no open disputes.
- **Offline first.** Orders, progress and earnings are kept in an encrypted database on the phone and sync later.

---

## Screenshots

All screens show demo data for a fictional group, Mullai SHG.

### Mobile app: group leader

| Home | Spoken order, understood | Cost and margin check | Progress and delay alert |
|:---:|:---:|:---:|:---:|
| <img src="docs/images/app-leader-home.png" alt="Leader home with pending payments and members who need attention" width="200"> | <img src="docs/images/app-confirm-order.png" alt="Order for 500 jute bags with quantity, deadline and rate ready to confirm" width="200"> | <img src="docs/images/app-costing.png" alt="Costing screen warning of a thin margin and suggesting a better price" width="200"> | <img src="docs/images/app-order-progress.png" alt="Order progress at 41 percent with a suggestion to move work between members" width="200"> |

### Mobile app: group member

| My work, in pictures | Why this amount? | Earnings in Tamil |
|:---:|:---:|:---:|
| <img src="docs/images/app-my-work.png" alt="Member work screen showing 60 of 120 bags done with bag pictures" width="200"> | <img src="docs/images/app-why-this-amount.png" alt="Explanation of earnings: 24 bags at 70 rupees each" width="200"> | <img src="docs/images/app-earnings-tamil.png" alt="Member earnings screen in Tamil" width="200"> |

### Website

**Dashboard:** orders, group progress, pending payments and ten AI assistants that prepare work for approval.

<img src="docs/images/web-dashboard.png" alt="Website dashboard with key figures and ten AI assistants" width="100%">

| Orders and clients | Payments and ledger |
|:---:|:---:|
| <img src="docs/images/web-orders.png" alt="Orders list with order details and assigned members" width="100%"> | <img src="docs/images/web-payments.png" alt="Member payments with a simulated UPI payment panel" width="100%"> |
| **Group approval** | **Reports** |
| <img src="docs/images/web-approvals.png" alt="Group approval checklist before a simulated payout" width="100%"> | <img src="docs/images/web-reports.png" alt="Revenue and weekly production charts" width="100%"> |

---

## How it works

```mermaid
flowchart LR
    A["1. Speak<br/>Leader says the order"] --> B["2. Check<br/>Cost and margin"]
    B --> C["3. Share<br/>Work split by capacity"]
    C --> D["4. Track<br/>Daily progress and delays"]
    D --> E["5. Review<br/>Members hear, agree or dispute"]
    E --> F["6. Approve<br/>Group payout released"]
```

1. **Speak.** The leader says or types an order. Kuralvi shows what it understood, and nothing is saved until she confirms.
2. **Check.** Materials, member pay and overheads are added up. A thin margin or a loss is flagged with a suggested price.
3. **Share.** Work is suggested from each member's capacity. The leader can change it before approving.
4. **Track.** Members report progress by voice or keypad. When someone falls behind, Kuralvi suggests moving work.
5. **Review.** Each member sees and hears her own share, then agrees or raises a dispute.
6. **Approve.** The phone's and server's calculations must match, and the approval rules must be met, before the group payout is released.

### AI assistants on the website

Each assistant prepares a proposal for the leader to approve.

| Area | Assistants |
|---|---|
| Daily work | Voice batch logger, deadline rescue, morning brief |
| Orders and stock | One-line smart order, order closeout, inventory restock, buyer margin guard |
| Money and reports | Payout audit, approval chaser, federation report |

---

## Architecture

```mermaid
flowchart TB
    subgraph Phone["Mobile app (Flutter)"]
        UI["Leader and member screens"] --> Voice["Voice and command rules"]
        UI --> Rules["Payout rules (Dart)"]
        Voice --> Store[("Encrypted local database")]
        Rules --> Store
    end
    subgraph Web["Website (React)"]
        Dash["Leader dashboard"]
    end
    subgraph Server["Server (FastAPI)"]
        API["Sync, ledger and dashboard APIs"] --> PyRules["Payout rules (Python)"]
        API --> DB[("SQLite or PostgreSQL")]
        API --> AI["AI gateway"]
        API --> UPI["Simulated UPI"]
    end
    Store <-->|"sync when online"| API
    Dash <--> API
    AI --> Ext["Groq, Sarvam AI, optional Lyzr"]
```

**Design rules**

- **Exact money.** Amounts are whole paise, never decimals. The Dart and Python rules are checked against the same 24 test cases.
- **Grounded AI.** Simple command rules run first. If AI extracts a number that is not in what the person said, that number is dropped.
- **Traceable records.** Each activity entry is linked to the one before it by a SHA-256 hash, so later changes can be detected.
- **Private by design.** AI keys stay on the server, cloud AI needs consent, and raw audio is not stored by default.

### Tech stack

| Part | Main tools |
|---|---|
| Mobile app | Flutter 3.47.8, Dart, Riverpod, GoRouter, Drift with SQLCipher, Workmanager |
| Website | React 19, TypeScript 5, Vite 6, Tailwind CSS 4, TanStack Query and Table, Recharts |
| Server | Python 3.12, FastAPI, SQLAlchemy 2, Alembic, Pydantic 2 |
| Cloud AI | Groq (GPT-OSS 120B, Llama 3.1 8B, Whisper), Sarvam AI (Saaras, Bulbul, Mayura), optional Lyzr |
| Testing | Flutter Test, Vitest, Pytest, Hypothesis, Glados |

### Project structure

```text
kuralvi/
  apps/
    mobile/            Android app for leaders and members
    dashboard_web/     Website for group leaders
  packages/
    kuralvi_domain/    Costing, work split, forecast and payout rules
    kuralvi_l10n/      Tamil and English text, and spoken numbers
    kuralvi_ui/        Shared colours, fonts and components
    kuralvi_api/       Typed API client
  server/              FastAPI backend, database migrations and AI gateway
  shared/              Test cases, demo data and JSON schemas
  bench/               Tamil voice benchmark and AI smoke tests
  scripts/             Dependency, secret and calculation checks
  docs/                Product, design and engineering documents
```

---

## Quick start

**You need:** Python 3.12 or later with [uv](https://docs.astral.sh/uv/), Node.js 24, and Flutter 3.47.8 with an Android emulator or phone.

### 1. Server

```bash
cp server/.env.example server/.env
cd server
uv sync
uv run python -m scripts.seed_showcase --replace
uv run uvicorn app.main:app --reload
```

`--replace` moves any existing local SQLite database aside, creates a new one and fills it with demo data. Stop the server before running it. Then check `http://localhost:8000/healthz`.

### 2. Website

```bash
cd apps/dashboard_web
npm install
npm run dev
```

Open `http://localhost:3000` and sign in with the demo account:

| Username | Password |
|---|---|
| `kavitha@mullai.shg` | `kuralvi@123` |

If the server is not running, the website opens a local demo workspace.

### 3. Mobile app

```bash
dart pub get
cd apps/mobile
flutter run --dart-define=KURALVI_API_BASE_URL=http://10.0.2.2:8000
```

`10.0.2.2` is how an Android emulator reaches your computer. On a real phone, use your computer's network address instead.

### Main settings

Set these in `server/.env`. See [`server/.env.example`](server/.env.example) for the full list.

| Variable | Purpose |
|---|---|
| `DATABASE_URL` | SQLite by default, or a PostgreSQL address |
| `JWT_SECRET`, `JOB_SECRET` | Change both before any deployment |
| `GROQ_API_KEY` | Optional. Enables cloud language understanding |
| `SARVAM_API_KEY` | Optional. Enables Indian-language speech and translation |
| `LYZR_ENABLED`, `LYZR_API_KEY` | Optional. Enables the Lyzr coordinator |
| `OTP_MODE`, `UPI_MODE` | Keep as `simulated` |

Never commit real keys.

---

## Tests and checks

```bash
# From the project root
dart analyze --fatal-infos
flutter test packages/kuralvi_domain
flutter test packages/kuralvi_l10n
flutter test packages/kuralvi_ui
flutter test packages/kuralvi_api
flutter test apps/mobile
python scripts/check_dependencies.py
python scripts/check_secrets.py
python scripts/check_parity.py
```

```bash
# Website
cd apps/dashboard_web
npm run lint
npm run typecheck
npm test
npm run build
```

```bash
# Server
cd server
uv run ruff check .
uv run pytest
```

GitHub Actions is set up to run these checks. See [`.github/workflows/ci.yml`](.github/workflows/ci.yml).

---

## Prototype status

Kuralvi is a hackathon prototype. No real money moves, and no real member data is used.

| Feature | Status |
|---|---|
| Orders, costing, work split, progress and payout calculation | Built |
| Offline storage and later sync | Built |
| Cloud speech and language AI | Built. Needs internet, consent and an API key |
| UPI payments | Simulated |
| OTP sign-in | Simulated. No SMS is sent |
| Missed-call line for basic phones | Simulated. No call is placed |
| WhatsApp and buyer quotes | Sandbox only |
| LokOS records | Sandbox format. Nothing is sent to LokOS |
| On-phone Tamil speech recognition and Gemma 3 1B | Integrated, but model downloads are not finalised |
| ONDC, GeM and eSARAS | Planned |

### Known limitations

- Payments to a single member do not yet require group approval. The group payout does.
- Some detailed costing and payout screens in the app need extra demo data that a normal build does not include.
- Tamil voice accuracy has not been measured yet.
- Some labels on the Tamil website are still in English.

---

## Documentation

| Document | What it covers |
|---|---|
| [Documentation guide](docs/README.md) | Where to start |
| [Product specification](docs/01-product-spec.md) | Users, needs and features |
| [System architecture](docs/02-hld-architecture.md) | Components, data flow and scaling |
| [AI models and voice](docs/06-ai-models-voice.md) | Speech, language and testing plan |
| [Offline sync](docs/09-offline-sync.md) | How phones and server stay in step |
| [Security and privacy](docs/16-security-privacy.md) | Consent, storage and simulated services |
| [Website guide](apps/dashboard_web/README.md) | Website setup and scripts |
| [Deviations](docs/DEVIATIONS.md) | Changes from the original design |
| [Engineering rules](CLAUDE.md) | Rules every change must follow |

---

## Team Harrington

- P Dakshin Raj
- SH Nihil Mukkesh
