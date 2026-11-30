# Idempotent Stripe webhook in .NET 8
Companion code for the article. Run: `dotnet run --project src` with `Stripe__WebhookSecret=whsec_...`,
then `stripe listen --forward-to localhost:5000/stripe/webhook` and `stripe trigger invoice.paid`.
Send the same event twice (`stripe events resend evt_...`): PaidInvoices must stay at 1.
Tests: `dotnet test tests/Tests.csproj` (includes the replay test).

License: MIT, see [LICENSE](LICENSE). Copyright (c) 2026 Ricardo Ferreira.

## Skills e padrões / Engineering standards

Este projeto segue as skills centrais SDD .NET: repositório [`rafengenharia/sdd-dotnet-skills`](https://github.com/rafengenharia/sdd-dotnet-skills), pasta `.ai/Skills/`. As mudanças de skill são feitas no repositório central.

This project follows the central SDD .NET skills: repository [`rafengenharia/sdd-dotnet-skills`](https://github.com/rafengenharia/sdd-dotnet-skills), folder `.ai/Skills/`. Skill changes are made in the central repo.
