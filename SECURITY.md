# Security Policy

## Reporting a vulnerability

Please do not open a public issue. Use GitHub's private reporting: **Security → Report a vulnerability** on [quannh287/pocketdesk](https://github.com/quannh287/pocketdesk/security/advisories/new).

Include what you found, how to reproduce it, and the affected commit. This is a personal project; expect a first reply within about a week.

## Scope

- Pairing, TLS pinning and session handling (`core/crates/session`, `transport-lan`).
- Command permissions, approvals and audit (`core/crates/app`).
- Handling of secrets such as the ADO PAT (Keychain).

Design: [ADR 0004](docs/adr/0004-security-pairing-and-secrets.md). The pairing design has not had an independent review yet, so findings there are especially welcome.

## Supported versions

Only `main` and the latest release, [v0.1.0-beta](https://github.com/quannh287/pocketdesk/releases/tag/v0.1.0-beta) (pre-release). Phase 11 of the [roadmap](docs/roadmap.md) (security hardening) is not finished, so do not use either for sensitive data.
