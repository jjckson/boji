# Security Policy

Boji handles personal workout, nutrition, body-weight, and photo records alongside OAuth-authorized AI agents. We treat data isolation and governed writes as first-class security boundaries.

## Security Architecture Summary

- **Per-account SQLite isolation**: self-hosted deployments keep data exclusively on user-owned hardware; multi-account hosted hubs store each account in an isolated directory (`accounts/<accountID>/`) with its own SQLite database and attachments.
- **OAuth 2.1 + PKCE S256 & hashed tokens**: remote MCP connections use single-use invitations, PKCE S256, and resource-bound access tokens. SQLite stores only token hashes; iOS/macOS credentials stay in system Keychain.
- **Phone-side least-privilege approvals**: every agent connection requires explicit iPhone confirmation with read-only vs. read/write permissions and per-kind scopes (`workout`, `meal`, `body`, `page`, `profile`).
- **Optimistic concurrency & reversibility**: external writes require `taskID`, `expectedVersion`, and idempotent `requestID`, with full task-scoped audit history and one-tap rollback.
- **Strict public gateway boundary**: the public gateway exposes only protected MCP and OAuth routes—never owner admin, device pairing, or local worker APIs.

---

## Reporting a Vulnerability

**Please do not open public GitHub issues for suspected security vulnerabilities.**

Instead, report them privately via either:

1. **GitHub Security Advisories**: use the "Report a vulnerability" button in the repository's **Security** tab; or
2. **Email**: send details to **hello@getboji.com** with `[SECURITY]` in the subject line.

Please include:
- A clear description of the vulnerability and potential impact;
- Steps to reproduce or a minimal proof of concept;
- Affected file paths, endpoints, or versions.

We aim to acknowledge reports within **72 hours** and coordinate remediation before public disclosure.

---

## Out of Scope / User Responsibility

- Self-hosted server OS hardening, TLS certificates, firewall rules, and private backup storage managed by the operator.
- Third-party AI platforms (Claude, ChatGPT, Grok Bot, etc.) after a user explicitly authorizes them to read approved scopes.
- Local Debug builds using plain HTTP on a private LAN (production online connections always require HTTPS).
