# LinkedIn post drafts

Three variants. Pick whichever matches the energy of the day. All written in the practitioner voice you've been using on previous posts — no emoji, no "I'm excited to announce," no marketing language. The audience is engineers who'll click on the repo if the technical hook lands.

---

## Variant 1 — The thesis post (recommended)

In payments, an SLO breach isn't an SLO breach. It's basis points of revenue,
decline-rate impact on a specific issuer, or a regulatory reporting risk.

Most observability stacks I've worked with stop at the four golden signals
and leave the business mapping as a problem for the dashboards team — or,
more often, for nobody. The result is on-call engineers who can tell you
the auth service is degraded but can't tell you whose money is on the line.

Spent the weekend building a small full-stack service that does the inline
version. Every OpenTelemetry metric carries issuer_id, bin, currency, status
as bounded attributes. A separate counter tracks revenue at risk, distinct
from approved revenue. A React dashboard polls the KPI API every 5 seconds
and shows per-issuer health, approval rate over time, and decline-reason mix
in a single view.

Stack: Go 1.23, AWS SDK v2 (SQS + DynamoDB), OpenTelemetry SDK with the
slog bridge, React + Vite + TypeScript + Recharts on the front. Three
processes — HTTP server, SQS worker, dashboard — sharing internal packages
and the same Docker Compose. Runs locally on LocalStack with one
`docker compose up`.

A few patterns I'd defend in a code review:

— W3C trace context propagated through SQS message attributes so the
  worker continues the trace from the publisher's span

— DynamoDB ADD expressions for KPI counters, which are commutative and
  don't need a distributed lock

— Bounded metric cardinality discipline — auth.id lives on every span
  but never on a metric

— Persist-then-publish as the pragmatic outbox; the full transactional
  outbox is flagged as the production upgrade path

— Frontend uses one custom 60-line polling hook instead of pulling in
  React Query for two endpoints

Repo with README, architecture notes, and tests:
github.com/[your-handle]/auth-impact

Happy to argue about any of it.

---

## Variant 2 — The technical hook

DynamoDB `ADD` expressions are underrated.

Built a small Go service this weekend — card auth event ingestion, per-issuer KPI rollup, OpenTelemetry instrumentation enriched with business attributes. Runs on the Pismo / Visa stack: Go, AWS, OTel.

The KPI table gets written by potentially many concurrent worker instances all consuming from the same SQS queue. Three ways to keep counters consistent:

1. Read-modify-write with optimistic concurrency control. Works. Hot issuers see write conflicts and thrash.
2. Distributed lock per (issuer, hour) bucket. Solves consistency. Adds a coordination dependency and a new failure mode.
3. DynamoDB UpdateItem with `ADD` on the counter columns. Increments are commutative. Two workers processing the same message produce the same final state. No coordination, no conflict, no extra moving parts.

Option 3 wins for this workload because every auth event lands in a deterministic (issuer, hour) bucket and the underlying KPI fields are sums. The consumer-side idempotency requirement is satisfied at the SQS layer (visibility timeout dedupe) plus the auth-id layer (one auth → one SQS message).

The other thing this codebase shows is what it costs to put trace context across an SQS boundary. Without injection on publish and extraction on consume, your trace stops at SendMessage and the worker shows up as a disconnected root span. With it — and it's about 15 lines of Go — your traces stay connected through the async path.

Repo + architecture notes: github.com/[your-handle]/auth-impact

---

## Variant 3 — Short

If you're building business-aligned observability for a payments platform, the question is which attributes go on metrics vs. spans.

`auth.id`: span attribute (one trace per event). Never a metric label.
`issuer_id`, `bin`, `status`, `currency`: metric attributes. Bounded cardinality, business-meaningful, queryable in dashboards.

That distinction is the difference between a useful telemetry stack and a $30K/month surprise on your APM bill.

Built a Go service this weekend showing the patterns — SQS-fed KPI rollup with OpenTelemetry instrumentation, runnable locally on LocalStack. Notes in the README on transactional outbox tradeoffs, cardinality discipline, and what would change for production.

github.com/[your-handle]/auth-impact

---

## Notes on posting

**Image to attach.** Two strong options: (1) a screenshot of the dashboard at `localhost:5173` showing the per-issuer health grid with one card flagged "Degraded" and the approval-rate chart ticking down — that visual tells the entire thesis in one frame; (2) a screenshot of the OTel collector's stdout showing a span with the business attributes attached. Option 1 is more accessible to non-engineers (recruiters, hiring managers); option 2 is more credible to engineers. If you want both, lead with option 1 and reply to your own post with option 2.

**Where to drop the link.** First comment is the LinkedIn convention, but the algorithm seems to have stopped punishing in-post links for engineering content. Either is fine.

**Tagging.** Tag the OpenTelemetry GitHub org and the AWS Go SDK if you've interacted with them. Don't tag Anthropic, Pismo, or Visa unless you have a real relationship with someone there — it reads as desperate.

**Replies.** People who comment "looks great" are not the audience. People who comment "why didn't you use the actual outbox pattern" are the audience — engage with those substantively. The architecture.md file already pre-empts most of those questions, so you can answer with a link to a specific section.

**Cross-post.** This thesis is much better suited to LinkedIn than X. If you want a tech-Twitter version, lead with Variant 2's option-3 DynamoDB ADD argument as a thread, with one tweet per option.
