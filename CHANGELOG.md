# Changelog

All notable changes to this project are documented here.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Changed
- README: security scan redone on v0.2.0 with SkillSpector v2.14.0 (41 findings, all false
  positives), now including the raw scores and the scanner's partial coverage

## [0.2.0] - 2026-12-30

### Security
- **Reinstall `guard-destructive.sh` and `guard-secrets.sh` if you copied them.** Both could miss
  a match early in a very long command: `grep -q` exited first, and under `pipefail` the broken
  pipe read as "no match", so the command went through unchecked. On Linux the destructive
  guard also failed outright on commands over 128 KB

### Changed
- **Constitution: unit tests are now required for every created or changed function**, reversing
  the earlier "do not generate unit tests unless explicitly asked". Projects that relied on the
  old rule should override it in their own `AGENTS.md`

### Added
- `pr-review`: test section — coverage, assertions that cannot fail, weakened or skipped tests,
  and a severity table for test findings
- `debugging`: observing every boundary in a multi-component chain, tracing a bad value back to
  its origin, diffing against a working sibling, and stopping after three failed fixes
- `load-modules.sh` hook with `load-modules.conf`: holds a matching tool call until the module
  covering that work is loaded, for Claude Code. Not active until wired in, see `docs/hooks.md`
- `THIRD-PARTY-NOTICES.md`: attribution for ideas adapted from obra/superpowers (MIT)

### Fixed
- README: the Claude Code adapter was marked verified without saying that description matching
  can fail to select a module; measured numbers added
- README: stale module count, and four modules missing from the maturity table
- CONTRIBUTING: described fingerprint suppression that `.gitleaksignore` no longer uses

## [0.1.1] - 2026-12-07

### Added
- README: security scan section with NVIDIA SkillSpector results (static analysis,
  no malicious content, all findings reviewed as false positives)

### Security
- CI verifies the SHA-256 of the downloaded gitleaks and shfmt binaries before installing
  them with `sudo`

## [0.1.0] - 2026-10-18

First public release. Extracted from a working single-agent setup and generalised.

### Added
- Neutral core: 19 modules under `core/modules/`, agent-independent
- Constitution (`AGENTS.md`) holding only cross-domain rules
- Language modules: `java-backend`, `go-backend`, `node-backend`, `python-backend`, `php-backend`
- Cross-cutting modules: `backend-patterns`, `api-contract`, `auth-implementation`,
  `db-operations`, `pg-review`, `iac-review`, `devops-pipeline`, `security-audit`,
  `blue-team-detection`, `pr-review`, `lsp-tooling`
- Adapters for Claude Code, Cursor, GitHub Copilot, Windsurf, opencode, and the
  cross-client Agent Skills standard (`scripts/render.py`). opencode modules render as
  `.opencode/agents/*.md` subagents rather than `opencode.json` `instructions` globs,
  which would load every module on every request
- `agent-skills` adapter emitting `.agents/skills/<name>/SKILL.md` per the
  [Agent Skills specification](https://agentskills.io/specification). One adapter covers
  every compliant client — Codex, Gemini CLI, VS Code, Junie, Amp, goose, Roo Code and
  Zed among them — instead of one adapter each
- `scripts/validate.sh` enforces the Agent Skills limits: name charset and length, and a
  1024-character description ceiling checked against the **rendered** output, since the
  adapter appends glob metadata to the description after the source-side check
- Hooks: post-edit formatter, staged-secret guard, destructive-command guard, plus an
  agent-independent git `pre-commit`
- `scripts/validate.sh` — frontmatter checks, build check, and hook behaviour tests that
  use real triggers
- `scripts/validate.sh` also covers the install path: every committed script carrying a
  shebang must be mode `100755` **in the index**, and `install.sh` must copy an adapter
  into a clean target in full. Both are invisible in a working tree that already has the
  bits set locally, which is how the mode bug above survived
- CI running shellcheck, shfmt, ruff, validation, and a secret scan
- Constitution gains **Robust** and **Maintainable** rules under coding standards —
  timeouts, resource cleanup on error paths, idempotent retries, honest names,
  minimal diffs, and stated migration paths for public-contract changes
- `blue-team-detection` gains an **Observability** section: choosing between a log, a
  metric and a trace, cardinality limits on metric labels, correlation ids born at the
  edge, clock synchronisation as a forensic requirement, and retention sized to real
  attacker dwell time
- `devops-pipeline` gains a **Deployment and runtime health** section: liveness versus
  readiness probes, SLOs and error budgets as a release gate, canary promotion driven by
  an SLI rather than a timer, rehearsed rollback, and burn-rate alerting on symptoms
- `debugging` module — a language-agnostic investigation method: evidence before
  hypothesis, bisecting by input, commit or layer, a language-server query loop in place
  of guessing, falsifiable predictions, one change at a time, verification before claiming
  a fix, and the criteria for stopping and asking for data
- `java-backend` is no longer Spring-only. It now detects the framework first — Spring
  Boot, Quarkus, Micronaut, Vert.x, Helidon, plain Jakarta EE, Ktor — and treats the
  paradigm (blocking, Reactor, Mutiny, coroutine, virtual threads) as a separate axis,
  because the same framework runs several
- `go-backend` gains router and data-layer detection (net/http, chi, gin, echo, fiber,
  gRPC; database/sql, pgx, sqlc, GORM) and a data-access section covering the unbounded
  default connection pool, `rows.Err()`, and pgx behind PgBouncer in transaction mode
- Symptom-to-cause tables in `java-backend` and `go-backend`, so the language module is
  reachable while debugging rather than only while writing code
- `api-contract` module — REST contract design and drift prevention: spec-first versus
  code-first, generated client types instead of hand-written ones, the RFC 9457 Problem
  Details error shape with a stable machine-branchable `type`, offset versus cursor
  pagination and why a cursor key needs a tiebreaker, `Idempotency-Key` on state-changing
  `POST`, the additive-versus-breaking change list, and failing CI when regenerated output
  differs from what is committed
- `auth-implementation` module — building authentication rather than reviewing it: choosing
  session cookies versus JWT versus a delegated IdP before choosing a library, the
  `__Host-` cookie prefix against subdomain cookie tossing, OAuth 2.1 `state`/PKCE/`nonce`
  and exact-match `redirect_uri`, refresh token rotation with reuse detection that revokes
  the family, password and MFA storage rules, and object-level authorisation with step-up
  on sensitive operations
- `node-backend`, `python-backend`, and `php-backend` gain the detection step and
  symptom-to-cause table that `java-backend` and `go-backend` already had, so all five
  language modules now open the same way: read the manifest, then map the symptom. Node
  detection distinguishes Express 4 from Express 5 async error handling; Python detection
  separates blocking from async drivers; PHP detection flags long-running runtimes where
  shared-nothing no longer holds
- `css-styling` module — the styling layer: detecting Tailwind v3 versus v4 before writing
  syntax that fails silently in the wrong one, CSS-first `@theme` configuration and why a
  plain `:root` custom property produces no utility class, the v3-to-v4 renames that shift
  sizes or remove focus rings without an error, dynamic class names that never generate
  (the usual cause of "works in dev, missing in production"), `tailwind-merge` for class
  conflicts, cva variants, class-based dark mode, and the SSR traps in CSS-in-JS
- `frontend-quality` module — measurable page quality: Core Web Vitals thresholds judged at
  the 75th percentile of real users rather than one Lighthouse run, a symptom table for
  LCP/INP/CLS, bundle budgets enforced as a build failure, and practical WCAG 2.2 AA —
  the first rule of ARIA, keyboard reachability, overlay focus return, form label and error
  association, contrast and target size
- Scope widened from backend-only to backend plus two frontend concerns. The README said
  there was "nothing here about frontend"; that is no longer true, and the sentence now
  states what is still excluded — mobile, data science — and why there are no
  framework-specific frontend modules
- Failure modes from two production frontend projects built with these modules, written
  framework-neutral: `css-styling` gains the flex `min-width: auto` trap behind content cut
  off beside a sidebar, self-referencing custom properties, and canvas libraries that ignore
  theme tokens; `frontend-quality` gains locale-consistent formatting and money that never
  passes through `Number`; `node-backend` gains the `fetch()` timeout that fires during the
  body stream and exits the process from a microtask; `auth-implementation` gains a
  backend-for-frontend section; `debugging` gains three anti-patterns about hidden symptoms
  and unmeasured UI fixes
- `CONTRIBUTING.md` still declined all frontend modules after the scope was widened; it now
  declines only framework-specific ones

### Fixed
- `scripts/install.sh` was committed with mode `100644`, so the command the README
  documents failed with `permission denied` on every fresh clone. The script itself was
  correct — only the mode in the git index was wrong

### Notes
- Only the Claude Code adapter has been verified in a running tool. The other five are
  generated but unverified — see the support matrix in the README.
- `java-backend`, `pg-review`, `pr-review`, `security-audit`, `lsp-tooling`,
  `css-styling`, and `frontend-quality` come from daily use. The remaining modules are newer and have had less exposure.
- Within `java-backend`, only the Spring Boot content is daily use. The Quarkus,
  Micronaut, Vert.x, Helidon, and Ktor entries are researched rather than lived, and stay
  limited to detection markers and each framework's known failure modes.

[Unreleased]: https://github.com/xkecebur/agent-config-core/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/xkecebur/agent-config-core/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/xkecebur/agent-config-core/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/xkecebur/agent-config-core/releases/tag/v0.1.0
