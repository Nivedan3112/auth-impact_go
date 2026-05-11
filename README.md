# auth-impact

A small Go service that emits **business-aligned observability** signals from card authorization events. Built to demonstrate the patterns I think payments platforms should ship by default — OpenTelemetry instrumentation enriched with business attributes (issuer, BIN, status), a per-issuer KPI view, and the transactional outbox plumbing that holds it all together.

The stack is deliberately the same as Pismo's: **Go, AWS (SQS + DynamoDB), OpenTelemetry, Terraform-friendly env config**. Runs locally on LocalStack with one command.

## Why this exists

In a payments platform, an SLO breach isn't an SLO breach — it's basis points of revenue, decline-rate impact on a specific issuer, or regulatory reporting risk. Most observability stacks I've worked with stop at the four golden signals (latency, traffic, errors, saturation) and leave the business mapping as a problem for the dashboards team or, more often, for nobody. This service shows what it looks like to put that mapping inline:

- Every metric carries `issuer_id`, `bin`, `currency`, and `status` as attributes
- A separate counter tracks **revenue at risk** (declined amount), distinct from approved revenue
- The KPI API surfaces approval rate and average latency per issuer in a single GET
- Logs are correlated to traces via the OpenTelemetry `slog` bridge, so an alert links straight to the offending span

The point isn't the tool — it's the discipline of treating business attributes as first-class telemetry citizens, not an enrichment step bolted on later.

## Architecture

```
                    ┌─────────────────┐         ┌──────────────┐
                    │   React + Vite  │ ──────▶ │  HTTP API    │
                    │   dashboard     │  poll   │              │
                    │   (web/)        │   5s    │              │
                    └─────────────────┘         │              │
                                                 │              │
                    ┌─────────────────┐  POST   │              │
                    │  Issuer / mock  │ ──────▶ │ auth-impact  │
                    │     client      │         │ HTTP server  │
                    └─────────────────┘         └──────┬───────┘
                                                       │
                                       ┌───────────────┼───────────────┐
                                       │               │               │
                                       ▼               ▼               ▼
                                ┌──────────┐   ┌──────────────┐   ┌──────────┐
                                │ DynamoDB │   │ auth-events  │   │ OTel     │
                                │  auths   │   │ SQS queue    │   │ traces   │
                                └──────────┘   └──────┬───────┘   └──────────┘
                                                      │
                                                      ▼
                                               ┌──────────────┐
                                               │ auth-impact  │ ──▶ DynamoDB
                                               │   worker     │     kpi_by_issuer
                                               └──────────────┘
```

Two Go binaries (`server`, `worker`) sharing internal packages, plus a React + Vite dashboard in `web/`. All three can scale horizontally — the server is stateless, the worker uses SQS visibility timeouts plus idempotent KPI updates (DynamoDB `ADD` expressions) for at-least-once delivery without coordination, and the dashboard is a static SPA.

## Quick start

```bash
# bring up LocalStack, the OTel collector, both Go services, and the dashboard
make docker-up

# in a second terminal, send 50 simulated auth events
make seed

# open the dashboard
open http://localhost:5173

# or, if you'd rather see the raw KPI JSON
curl -s http://localhost:8080/v1/kpi/issuer/issuer_chase | jq
```

The dashboard polls every 5 seconds. Run `make seed` a few times and you'll see the line chart fill in.

You'll see something like:

```json
{
  "issuer_id": "issuer_chase",
  "bucket_start": "2026-05-09T12:00:00Z",
  "approved_count": 12,
  "declined_count": 1,
  "approved_amount": 287400,
  "declined_amount": 4200,
  "approval_rate": 0.923,
  "avg_latency_ms": 91.4,
  "updated_at": "2026-05-09T12:23:11Z"
}
```

The OTel collector's stdout (visible in `docker compose logs otel-collector`) shows every span and metric in real time, with the business attributes attached.

## API

| Method | Path                      | What                                     |
| ------ | ------------------------- | ---------------------------------------- |
| POST   | `/v1/auth`                | Ingest an auth event                     |
| GET    | `/v1/kpi/issuer/{id}`     | Latest KPI snapshot for an issuer        |
| GET    | `/healthz`                | Liveness check                           |
| GET    | `/readyz`                 | Readiness check                          |

`POST /v1/auth` accepts:

```json
{
  "issuer_id": "issuer_chase",
  "bin": "411111",
  "amount_minor": 1500,
  "currency": "USD",
  "status": "APPROVED",
  "latency_ms": 85
}
```

`amount_minor` is in cents — there are no floats in this codebase. `bin` is the first six digits of the PAN; the full PAN is never logged or stored, since this isn't where you handle PCI-scope data.

## Project layout

```
cmd/
  server/             HTTP API entry point
  worker/             SQS consumer entry point
internal/
  domain/             Auth, KPI types and validation
  config/             env-var config + AWS client factory
  observability/      OpenTelemetry traces, metrics, slog bridge
  store/              AuthStore + KPIStore interfaces, DynamoDB impl
  queue/              SQS publisher and long-poll consumer
  kpi/                Business KPI processor with metric emission
  httpapi/            Handlers and middleware
web/                  React + Vite + TS dashboard
  src/components/     Header, KpiBar, IssuerGrid, charts, drill-down
  src/api/            client + format helpers
  src/hooks/          usePolling
deploy/
  localstack/         init script for SQS queue + DDB tables
  otel-collector.yaml local collector config
examples/
  seed.sh             realistic auth-event generator
```

`internal/` is intentional — these aren't APIs I'd want a downstream module to import. The boundary lives at `cmd/`.

## Frontend

The dashboard in `web/` is a small React + Vite + TypeScript SPA. It polls the Go backend's `/v1/kpi/issuer/{id}` endpoint every 5 seconds for each issuer and renders:

- **Aggregate KPI bar** — total auths, approval rate, **revenue at risk** (the headline business number, in amber), and average latency
- **Per-issuer health grid** — one card per issuer with health pill (Healthy / Degraded / Critical based on approval rate thresholds), click to drill down
- **Issuer detail panel** — full KPI breakdown plus per-issuer approval and latency sparklines
- **Approval rate over time** — multi-line chart synthesized client-side from polled snapshots
- **Latency by issuer** — p50 / avg / p99 bar chart (p50 and p99 estimated from average until a histogram endpoint exists; honestly labeled as such)
- **Decline reasons donut** — distribution of decline reasons from the seed mix

Design choices worth noticing:

- **No Tailwind.** CSS variables and component-scoped styles. The whole design system fits in one 80-line file.
- **Mono-everywhere for numbers.** JetBrains Mono with tabular figures so columns don't dance when values change every poll. Inter for the few non-numeric labels.
- **Accent discipline.** A single warm amber is reserved for "this needs your attention." Overuse and the signal dies.
- **Polling, not SWR or React Query.** A custom 60-line `usePolling` hook covers cancellation, error tracking, and stale-data detection. Two endpoints don't justify the dependency.
- **Honest empty states.** "no declines yet", "needs 2+ polls" — never a fake skeleton implying data that isn't there.

```bash
# inside Docker (full stack)
make docker-up                # dashboard at http://localhost:5173

# or standalone (against a `make run-server`)
cd web && npm install && npm run dev
```

Build a static production bundle:
```bash
make web-build  # outputs to web/dist/
```

## Things worth noticing in the code

A few patterns I'd defend in a code review:

- **Trace context propagation across SQS.** Look at `internal/queue/publisher.go` — the publisher injects the W3C trace context into SQS message attributes; the consumer extracts it. Without this, your trace stops at the publish call and the worker shows up as a disconnected root span.
- **Idempotent KPI updates.** The DynamoDB `UpdateItem` uses `ADD` on missing items, which creates the row on first write. Combined with at-least-once SQS delivery, the system tolerates duplicate consumption without double-counting because each auth event lands in a deterministic (issuer, hour) bucket and the underlying counters are sums — but the design assumes auths are deduplicated upstream by ID, which is what an idempotency key at the gateway buys you.
- **Bounded metric cardinality.** `auth.id` is a span attribute (one trace per auth) but never a metric label. Putting unbounded IDs on metrics is the cardinality bug every observability platform punishes.
- **Tee log handler.** `observability.teeHandler` fans `slog` records to both stdout (for `docker logs`) and the OTel bridge (for the collector). The single source of truth for log structure stays in one place.
- **Persist before publish.** The HTTP handler writes to DynamoDB *first*, then publishes to SQS. If publish fails, the event is on disk — a reconciler can replay. The reverse failure mode (published-but-not-recorded) is much worse.

## Tests

```bash
make test
```

Unit tests cover domain validation, the HTTP handler happy path and validation failures, and the KPI processor with an in-memory store fake. Integration tests against LocalStack would be the obvious next step.

## What's missing on purpose

This is a portfolio project, not a production service. Things you'd want before running this at Pismo scale:

- **Idempotency keys at the gateway** — currently the server generates an ID if absent. Real production needs a client-supplied key persisted in the same transaction as the auth.
- **Outbox-style publish.** Persist-then-publish is the pragmatic version; the real outbox would write the event to a `outbox` table in the same transaction as the auth, with a relay (DynamoDB Streams or Debezium) reading and publishing.
- **Reconciliation worker** for `UNKNOWN` statuses (network timeouts).
- **Dead-letter queue** for poison messages.
- **Multi-region replication** via DynamoDB Global Tables.

Each of these would add ~50-200 lines to this codebase. Happy to talk through any of them.

## Running individual pieces

If you don't want the full Docker stack:

```bash
# in one shell
docker compose up localstack otel-collector

# in another
make run-server

# in a third
make run-worker

# in a fourth
make seed
```

## Built with

- Go 1.23 stdlib `net/http` (no router library — Go 1.22+ ServeMux pattern matching is sufficient)
- AWS SDK for Go v2
- OpenTelemetry SDK + `otelhttp` + `otelslog` bridge
- DynamoDB and SQS via LocalStack 3.8
- OpenTelemetry Collector (contrib, debug exporter)

## License

MIT — see `LICENSE`.
