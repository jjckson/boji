<div align="center">

# Boji (波吉)

**An open fitness workspace for you and your Personal Agent. Log on iPhone, use MCP for governed changes and use the CLI to check records and handle assigned requests.**

[English](README.md) · [简体中文](README.zh-CN.md) · [Website](https://getboji.com) · [Docs](https://getboji.com/docs/) · [Agent Skill](docs/skills/boji/SKILL.md)

[![License: Apache-2.0](https://img.shields.io/badge/License-Apache_2.0-121412.svg)](LICENSE)
[![MCP Remote + OAuth 2.1](https://img.shields.io/badge/MCP-OAuth_2.1_%2B_PKCE-D2F53C.svg?labelColor=121412)](CONNECT_YOUR_AGENT.md)
[![iOS 18+](https://img.shields.io/badge/iOS-18%2B_SwiftUI-5B5F58.svg)](#ios-app)
[![Node 24+](https://img.shields.io/badge/Node-24.15%2B_SQLite-5B5F58.svg)](#5-minute-quickstart)

</div>

---

## Why Boji?

Start a request from a workout or the Personal Agent tab on your iPhone. Choose the connection, review the linked records and keep training. Your agent runs in your own client or Worker. Boji keeps the discussion, questions and proposed changes together. You can review the full change before accepting it.

A connection can check its [assigned inbox](docs/AGENT_WORKSPACE.md) manually, on an external schedule or after a webhook. Transferring a request shares a summary you approve. Existing record permissions remain separate.

1. **For humans (native iPhone + Watch)**: an offline-first, low-friction strength & nutrition tracker designed for the gym floor—86 exercises with offline vector animations, tactile RPE dial, Apple HealthKit & Live Activities, and zero third-party trackers.
2. **For personal agents (governed MCP backend)**: a structured SQLite data layer exposed via remote MCP + OAuth 2.1 where **every AI write is scoped, version-checked, auditable, and checked for newer edits before undo**.

```text
  Your Personal Agent                   Boji Open Stack (Self-Host or Cloud)
  ┌─────────────────────────┐          ┌──────────────────────────────────────────┐
  │ Claude / ChatGPT / dots │  OAuth   │  Public MCP Gateway  (OAuth 2.1 + PKCE)  │
  │ Codex / Grok Bot /      │◄────────►│  · Single-use invites & scoped links     │
  │ OpenClaw / Custom MCP   │  + MCP   │  · Resource-bound tokens, zero admin API │
  └─────────────────────────┘          └────────────────────┬─────────────────────┘
               ▲                                            │
    Webhooks + │ get_changes_since(cursor)                  ▼
               │                       ┌──────────────────────────────────────────┐
               └───────────────────────┤  Fastify + SQLite Data Service           │
                                       │  · 25+ typed MCP tools (Zod schemas)     │
                                       │  · expectedVersion + requestID locking   │
                                       │  · Task-scoped audit log & batch undo    │
                                       └────────────────────┬─────────────────────┘
                                                            │ Bidirectional sync
                                                            ▼
                                       ┌──────────────────────────────────────────┐
                                       │  Boji Native iOS App (SwiftUI/SwiftData) │
                                       │  · Phone approvals & global write pause  │
                                       │  · Offline workouts, meals, HealthKit    │
                                       └──────────────────────────────────────────┘
```

---

## Key Capabilities

### Native iOS Fitness & Nutrition Workspace
- **Built for real lifting sessions**: flexible cycle or weekday training programs, compact gym logging, tactile 0–10 RPE dial, mid-session equipment swaps preserving completed sets, and automatic session closeout.
- **86 standard exercises with offline vector demos**: primary/secondary muscle highlights, plus gym machine placard photo matching.
- **Strict data honesty (`targets ≠ actuals`)**: planned targets stay separate from actual completed sets; uncompleted or skipped sets are never counted as volume, and unknown nutrition values stay `null` with provenance labels (`user` / `label` / `agent_estimate`).
- **Apple ecosystem integration**: HealthKit workout writeback & weight sync, Lock Screen & Dynamic Island Live Activities, and Apple Watch heart-rate mirroring.
- **Zero lock-in**: import Strong & Hevy CSV exports (with automatic lb/mi conversion and deduplication) and export full JSON or workout/meal CSV anytime.

### Governed Personal Agent & MCP Backend
- **25+ typed MCP tools** (`service/mcp.ts`) with Zod validation, `outputSchema`, and `structuredContent`: `get_context`, `get_workout_progress`, `get_training_volume`, `get_personal_records`, `get_exercise_history`, `get_exercise_alternatives`, `replace_workout_exercise`, `update_training_set`, `save_workout`, `save_meal`, `save_page`, `get_phone_delivery`, and more.
- **Phone-approved least privilege**: approve every connection on your iPhone with read-only vs. read/write permissions and per-kind scopes (`workout`, `meal`, `body`, `page`, `profile`).
- **No silent overwrites**: external writes require `begin_external_task`, `expectedVersion`, and an idempotent `requestID`; concurrent phone edits trigger `version_conflict` instead of clobbering data.
- **Task-scoped audit & one-tap undo**: review exact before/after diffs per agent task and roll back multi-record writes in one tap, or toggle a global pause switch.
- **Always-on agent primitives**: outbound webhooks when workouts, meals, or weigh-ins finish, paired with `get_changes_since(cursor)` incremental reads and an open [`SKILL.md`](docs/skills/boji/SKILL.md) compatible with Claude Skills, Codex, OpenClaw, and Grok Bot.

---

## Try the CLI

After installing dependencies, run `./boji workout next --demo` to compare a scheduled workout with its original template. Run `./boji --help` for more commands. The demo uses synthetic records. On macOS, use `--provider codex` or `--provider claude` in place of `--demo` to query a paired desktop connection. See the [workspace guide (Chinese)](docs/AGENT_WORKSPACE.md).

## 5-Minute Quickstart

Boji requires **no LLM API key** and **no mandatory cloud server**—run it locally via Docker or natively on macOS.

### Option 1: Docker Compose (Data & MCP Service)

```sh
git clone https://github.com/jjckson/boji.git
cd boji
cp .env.example .env
docker compose up -d
```

The service listens on `http://127.0.0.1:8787` with SQLite data persisted in `./private-data`.

### Option 2: Native macOS Local Service

Requires **Node.js 24.15+**, **pnpm**, and **Xcode** (for building the iOS 18+ app).

```sh
git clone https://github.com/jjckson/boji.git
cd boji
pnpm install --frozen-lockfile
pnpm build
pnpm test
pnpm install:mac --service-only
```

### Connect Your Desktop Agent (Codex / Claude Code)

```sh
# Local Codex (credentials stored in macOS Keychain, never plaintext config)
pnpm install:desktop --provider=codex --scope=user
pnpm connection:check --provider=codex

# Local Claude Code
pnpm install:desktop --provider=claude --scope=user
pnpm connection:check --provider=claude
```

### Build & Pair the iOS App

1. Open `ios/Boji.xcodeproj` in Xcode, choose your own Signing Team and iPhone, and run `Boji`.
2. Generate a single-use 10-minute pairing QR code:
   ```sh
   pnpm pair:qr http://your-mac-hostname.local:8787
   # Or your self-hosted HTTPS domain:
   pnpm pair:qr https://your-domain.example
   ```
3. Scan the QR code inside **Boji → Settings & Sync** and confirm.

For remote cloud agents (Claude Web/Desktop/Duet, ChatGPT / dots, Grok Bot) over HTTPS OAuth 2.1, see [CONNECT_YOUR_AGENT.md](CONNECT_YOUR_AGENT.md) and the live protocol reference at [getboji.com/docs/#protocol](https://getboji.com/docs/#protocol).

---

## Open-Source Ecosystem

Boji is designed to grow as an open protocol and community ecosystem rather than a walled garden:

| Track | What You Can Build | Starting Point |
| --- | --- | --- |
| **Agent Skills** | Coaching methodologies in pure Markdown (`SKILL.md`): powerlifting peaking, hypertrophy volume audits, cut nutrition review, rehab swaps | [`docs/skills/boji/SKILL.md`](docs/skills/boji/SKILL.md) |
| **Alternative Clients** | Android, Web dashboard, Raycast, or CLI clients speaking the same REST sync API & MCP server | [`service/mcp.ts`](service/mcp.ts) |
| **Data Importers** | Converters for Garmin, Strava, Whoop, Oura, or MyFitnessPal alongside existing Strong/Hevy CSV import | [`service/import-export.ts`](service/import-export.ts) |
| **Always-On Automations** | Grok Bot routines, OpenClaw workflows, n8n, or Telegram/Discord post-workout debrief bots | [`docs/AGENT_ECOSYSTEM_RESEARCH.md`](docs/AGENT_ECOSYSTEM_RESEARCH.md) |

---

## Open Source & Sustainability Model

Inspired by Obsidian:

- **Open Source / Self-Host (Free Forever)**: full data service, MCP server, OAuth 2.1 gateway, webhooks, official `SKILL.md`, full JSON/CSV import & export, and native iOS source code under Apache-2.0.
- **Boji Cloud + App Store (Planned, Optional)**: for lifters who want App Store installation, managed per-account isolated SQLite sync, stable HTTPS MCP gateway, APNs silent wakeups, and automated snapshots—always with one-click full export back to self-hosting.

See [ROADMAP.md](ROADMAP.md) for current milestones.

---

## Repository Structure

```text
ios/                Native SwiftUI + SwiftData iOS app, Watch app, Live Activity widgets
service/            Fastify + SQLite data service, MCP server, OAuth 2.1 gateway, multi-account hub
shared/             Shared 86-exercise catalog (exercises.json) and media source manifest
docs/skills/boji/   Official open Agent Skill (SKILL.md)
website/            Decoupled static website & docs for getboji.com
worker/             Optional local macOS Codex SDK execution worker
scripts/            Pairing, backup/restore, desktop MCP installers, and validation suites
tests/              Automated unit & integration test suite
```

### Backup & Restore

```sh
pnpm backup
pnpm restore <backup-dir> <new-empty-data-dir>
```

---

## Documentation

- [Connect Your Agent](CONNECT_YOUR_AGENT.md) — Local Mac, Docker, Codex, Claude, and remote OAuth setup
- [MCP Tool & Contract Reference](https://getboji.com/docs/#protocol) — MCP tools (`service/mcp.ts`), `expectedVersion` locking, task lifecycle, and units
- [Official Agent Skill](docs/skills/boji/SKILL.md) — `SKILL.md` for Claude, Codex, OpenClaw, and Grok Bot
- [Product Roadmap](ROADMAP.md) — Current baseline and Stage 0–3 evolution
- [Contributing Guide](CONTRIBUTING.md) — How to contribute code, Skills, or clients
- [Security Policy](SECURITY.md) — Security boundaries and responsible disclosure

---

## License & Attributions

- **Source code**: Licensed under the [Apache License 2.0](LICENSE).
- **Third-party exercise media** (not re-licensed under Apache-2.0; see [NOTICE](NOTICE)):
  - Exercise data by [RepDB (repdb.co)](https://repdb.co). Free-tier illustrations are used for in-app display under [`ios/Boji/ExerciseMedia/RepDB-LICENSE.txt`](ios/Boji/ExerciseMedia/RepDB-LICENSE.txt) (no standalone dataset redistribution or generative-AI derivation).
  - Selected posture reference photos (`machine-row`, `reverse-pec-deck`) from [Free Exercise DB](https://github.com/yuhonas/free-exercise-db) (public domain / Unlicense).
  - File-by-file provenance and SHA-256 hashes are tracked in [`shared/exercise-media-sources.json`](shared/exercise-media-sources.json).
