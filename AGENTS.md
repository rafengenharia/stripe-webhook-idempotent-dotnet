rafengenharia
stripe-webhook-idempotent-dotnet
Type / to search
Repository navigation
Code
Issues
Pull requests
Agents
Actions
Projects
Security and quality
Insights
Settings
Files
48ee551
t
T
.github
gate-evidence
src
tests
tools
.gitignore
AGENTS.md
LICENSE
README.md
Breadcrumbs
stripe-webhook-idempotent-dotnet
/AGENTS.md
Latest commit
rafengenharia
and
Instinct Agent
docs: align the quality gate text with ci.yml and point to the privat…
efb7a2f
 · 
History
History
File metadata and controls
Preview
Code
Blame
31 lines (23 loc) · 4.05 KB
Raw
AGENTS.md - Idempotent Stripe webhook (.NET 10)

Sample code for an article by Ricardo Ferreira. Companion code for an idempotent Stripe webhook handler.

Instructions for AI coding agents and reviewers working in this repository. Read before writing code.

Order of authority: the central SDD skills (a separate private central repository, folder .ai/Skills/ there, not in this repo; referenced below with the prefix skills:), then this README.

Skills (central SDD skills, one folder per concern):

skills:dotnet-architecture-guardian/ (references: domain-driven-design.md, vertical-slices-and-adrs.md, clean-code-gof.md, portable-sql.md, datetime-culture.md): DDD strategy and tactics, layers, ports, C# conventions, complexity bar, ANSI/ISO SQL, dates by local country culture with TimeProvider.
skills:dotnet-quality-and-testing/ (references: testing-strategy.md, unit-testing-xunit.md): strategy, 90% coverage on new code, AAA, mock criteria.
skills:dotnet-code-reviewer/ (references: review-process.md, copilot-verification.md, git-workflow.md, security-audit-observability.md): how work is reviewed and branched; anti-hallucination rules for AI output, VERIFIED / ASSUMED / BLOCKED notes in every PR.
skills:dotnet-project-scaffolder/ (references: spec-workflow.md, configuration-options.md, dependency-management.md, twelve-factor.md, documentation-standards.md, logging-observability.md): spec workflow, Options pattern, dependency policy (Microsoft first), Twelve-Factor, documentation standards, safe logging.
skills:dotnet-operations-specialist/ (references: resilience-security.md): retries with idempotency, dead-letter, circuit breaker.
skills:dotnet-security-guardian/ (references: aspnetcore-hardening.md, authn-authz-csrf.md, data-protection-crypto-secrets.md, supply-chain-nuget.md, container-hardening.md, owasp-dotnet-checklist.md, sdl-and-threat-modeling.md, security-testing-and-reporting.md): application security aligned with Microsoft (SDL, ASP.NET Core, NuGet, containers) and OWASP. A change that touches HTTP endpoints, auth, secrets or dependencies carries a Security Report in the PR body.
skills:sonarqube-governance/: SonarQube metrics governance and quality gates.
skills:privacy-compliance/ (references: lgpd-gdpr-us-comparison.md, pr-privacy-checklist.md, breach-notification.md): privacy engineering (LGPD, GDPR, US state laws). Engineering guidance, not legal advice.

Standing rules (from the owner): .NET only; Microsoft libraries or the longest-lived ones first; coverage 90% on new code (measured by SonarCloud when the SONAR_TOKEN secret is configured; see Build and test); SQL ANSI/ISO with no vendor lock-in; dates and times by local country culture, never server date (use TimeProvider); logs follow Microsoft practices and never contain sensitive user data; infrastructure-agnostic, Twelve-Factor; documentation to market standards; every claim about an API or library verified against official docs; branches and PRs, never straight to main.

Skills apply to all projects

Rule from the project owner (2026-11-27): every skill applies to all current and future projects. The skills live centrally in a separate private central repository (.ai/Skills/); skill changes are made in the central repo.

Language rule (owner decision, 2026-12-02)

English for source code, identifiers, test names, comments, commit and PR titles and bodies, and docs. Customer-facing text, if any, comes from a per-language catalog, never hardcoded.

Build and test
dotnet test tests/Tests.csproj --collect:"XPlat Code Coverage"

CI (.github/workflows/ci.yml) runs the same tests plus SonarCloud: the Sonar steps run only when the SONAR_TOKEN secret is configured; without it they are skipped and CI does not check the quality gate or new-code coverage. When the secret is set, the quality gate and 90% new-code coverage fail the check on pull requests; if the gate status cannot be fetched the step passes without blocking. On pushes to main Sonar is informational only. Merge protection depends on the repository branch settings requiring the CI check.

## The eight working rules (owner, 2026-12-29)

1. Triple check only for new scope or high risk; a correction inside an approved scope goes straight in, with its test.
2. A task arrives complete: skill excerpt, data contract, one example, acceptance criteria, and the commands to run.
3. One blocking check command per repo - `bash tools/skills-gate.sh` plus this repo's test command. That is the CI while
   Actions is off; no other green counts.
4. A slice is up to 2 hours, 400 changed lines, 3 files; at most two slices in review per repo.
5. Every slice has a named reviewer; a small slice gets an answer within 30 minutes; the author never approves their own.
6. A defect that escapes: revert first, then block new slices in that repo until the cause is fixed and a test proves it.
7. Every screen change carries an integration test against the real contract, not a mock of it.
8. Measure per slice: time spent, first-pass approval, escaped defects. A pace claim without them is a guess.
