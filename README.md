# Idempotent Stripe webhook in .NET 10

The same event delivered twice must produce one effect. This repository is the smallest runnable proof of that, and the companion code for the article on duplicates, out-of-order events and concurrent delivery.

## Run it in two minutes

```bash
git clone https://github.com/rafengenharia/stripe-webhook-idempotent-dotnet
cd stripe-webhook-idempotent-dotnet
dotnet test
```

No Stripe account, no network, no Docker. The suite includes the replay test: the same signed event is posted twice, and the paid-invoice count must stay at 1.

## Against a real test account

```bash
export Stripe__WebhookSecret=whsec_...
dotnet run --project src
stripe listen --forward-to localhost:5000/stripe/webhook
stripe trigger invoice.paid
stripe events resend evt_...
```

After the resend, the paid-invoice count is still 1.

## What the tests prove, and what they do not

They prove the handler verifies the signature before reading the payload, records the event once, applies the effect once, and answers 200 to the duplicate.

They do not prove behaviour under real network conditions, and stripe-mock does not redeliver events. For that, use a test-mode endpoint and the resend button in the dashboard.

## The article

"Stripe webhooks in .NET: duplicates, out-of-order events, and two deliveries at the same moment" walks through the receipts table, the conditional transitions, the outbox keys and the concurrency fix this code implements.

## Where this fits

This sample covers one problem. The full toolkit covers the billing layer around it: subscription lifecycle, plan changes with proration, usage reporting, read models, outbound webhooks and operations. See [stripe-billing-toolkit](https://github.com/rafengenharia/stripe-billing-toolkit).
