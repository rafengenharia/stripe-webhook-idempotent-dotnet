## What and why
Spec, issue or ADR this implements:

## Skills checklist (skills centrais: rafengenharia/sdd-dotnet-skills, .ai/Skills/). Mark each item or write "n/a" with a reason.
- [ ] architecture-guardian: dependencies point inward, providers only behind ports, no pattern without a stated problem (problem -> pattern, Refactoring.Guru entry)
- [ ] clean-code-gof: names say intent, methods small (complexity <= 10), no `!` suppression, CancellationToken on async, format and 0 warnings
- [ ] review-process: diff matches the spec, nothing beyond it; new behavior has tests that fail without the change; structure-only and behavior changes are not mixed
- [ ] domain-driven-design: glossary updated, invariants in the domain, ports/ACL for external systems, TimeProvider for time
- [ ] security-audit-observability and logging-observability: every new or changed log line checked against the NEVER-LOG list
- [ ] dotnet-security-guardian: Security Report in the PR body (NuGet Audit build, vulnerable packages, authorization and tenant tests, new attack surface), or "n/a" with a reason
- [ ] privacy-compliance: PR privacy checklist (skills:privacy-compliance/references/pr-privacy-checklist.md) answered when the feature touches personal data, logging or attack surface, or "n/a" with a reason
- [ ] testing-strategy: SonarCloud gate holds. Declare coverage of the new code here: ___% (target >= 90%)
- [ ] dependency-management: no new package, or the new package is justified (Microsoft first; otherwise consolidated, widely used; evidence: downloads, publisher, license, last release)
- [ ] documentation-standards: docs updated for this change (README, architecture, ADR, glossary, OpenAPI, runbook, CHANGELOG), or "no doc change needed" with the reason
- [ ] Maintainability test: could a mid-level .NET dev who never saw this repo change this safely in 30 minutes?

## VERIFIED / ASSUMED / BLOCKED (skills centrais: copilot-verification.md)
- VERIFIED:
- ASSUMED:
- BLOCKED:
