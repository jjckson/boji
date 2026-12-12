# Contributing to Boji

Thank you for helping build an open, local-first fitness ecosystem for personal AI agents!

## Four High-Impact Ways to Contribute

1. **Agent Skills (`docs/skills/`)** — *No backend code required.*
   Submit a `SKILL.md` for powerlifting peaking, hypertrophy volume audits, nutrition reviews, rehab substitutions, or endurance/hybrid training. Every skill must respect Boji's canonical units (`kg`, `count`, `seconds`, `km`, `g`, `kcal`, RPE `0–10`) and never confuse planned `targets` with actual completed work.
2. **Data Importers & Exporters (`service/import-export.ts`)**
   Help expand migration support beyond Strong and Hevy CSV (e.g., Garmin, Strava, Whoop, Oura, MyFitnessPal) with deterministic deduplication and unit tests.
3. **Alternative Clients & Integrations**
   Build Android, Web, Raycast, CLI, or always-on webhook automations (Grok Bot, OpenClaw, n8n, Telegram/Discord) against the documented sync API and MCP server (`service/mcp.ts` & [getboji.com/docs/#protocol](https://getboji.com/docs/#protocol)).
4. **Core Service, MCP Protocol & Native iOS Improvements**
   Fix bugs, improve accessibility, expand `shared/exercises.json`, or harden OAuth 2.1 / MCP protocol compliance.

---

## Core Engineering Invariants

Before opening a pull request, please make sure your changes preserve these non-negotiable rules:

- **No in-app generic AI chatbox**: conversations belong in the user's own agent. Boji provides clean human logging and governed agent review/change surfaces.
- **Targets ≠ Actuals**: uncompleted (`completed=false`) or `skipped` sets must never be fabricated or counted as completed volume. Unknown values stay `null`.
- **No silent overwrites**: external writes must carry `taskID`, `expectedVersion`, and an idempotent `requestID`. Stale versions return `version_conflict`.
- **Zero third-party trackers**: never introduce external analytics, ad SDKs, or third-party font/script CDNs into the app or website.
- **Never commit private data or secrets**: no `.sqlite*`, `*.secret.json`, `.env`, private SSH keys, personal domains/IPs, or personal Apple signing profiles.
- **iOS Xcode project hygiene**: keep `ios/Boji.xcodeproj/project.pbxproj` valid (`plutil -lint`) and do not commit personal Development Team IDs or signing certificates.

---

## Local Development & Verification

Requirements: Node.js 24.15+, pnpm, and Xcode (for iOS changes).

```sh
pnpm install --frozen-lockfile
pnpm build
pnpm test
```

For website changes under `website/`:

```sh
pnpm site:build
```

For iOS builds without personal signing:

```sh
xcodebuild -project ios/Boji.xcodeproj -scheme Boji -destination 'generic/platform=iOS' -configuration Release CODE_SIGNING_ALLOWED=NO build
```

---

## Pull Request Checklist

- [ ] Focused, clean diff with clear description of *why* the change is needed.
- [ ] Unit or integration tests added/updated and `pnpm test` passes.
- [ ] No personal credentials, local paths, or unattributed third-party assets.
- [ ] Contributions are licensed under the [Apache License 2.0](LICENSE).

---

## 中文贡献简明指南

欢迎参与波吉开源生态共建！你可以从零代码的教练 `SKILL.md` 入手，也可以贡献数据导入导出（Garmin / Strava / Whoop 等）、多端客户端（Android / Web / CLI）、Webhook 自动化模板或核心服务端/iOS 改进。提交 PR 前请确认已通过 `pnpm build` 与 `pnpm test`，严格遵守「目标与实际分离」「乐观锁防覆盖」「零第三方追踪」与「不提交私人凭据/数据」四条底线。
