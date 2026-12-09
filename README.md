# Idempotent Stripe webhook in .NET 10

> **Warning (2026-12-08):** the companion article describes the .NET 8 version of this code. The repository now targets .NET 10 (LTS); the last .NET 8 commit is `d0c5121`.
Companion code for the article. Run: `dotnet run --project src` with `Stripe__WebhookSecret=whsec_...`,
then `stripe listen --forward-to localhost:5000/stripe/webhook` and `stripe trigger invoice.paid`.
Send the same event twice (`stripe events resend evt_...`): PaidInvoices must stay at 1.
Tests: `dotnet test tests/Tests.csproj` (includes the replay test).

License: MIT, see [LICENSE](LICENSE). Copyright (c) 2026 Ricardo Ferreira.

## Skills e padrões / Engineering standards

Este projeto segue as skills centrais SDD .NET: repositório central privado, separado deste, pasta `.ai/Skills/` (não existe neste repositório). As mudanças de skill são feitas no repositório central.

This project follows the central SDD .NET skills: private central repository, separate from this one, folder `.ai/Skills/` (not present in this repo). Skill changes are made in the central repo.
