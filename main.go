// Command worker consumes auth events from SQS and updates per-issuer
// KPI buckets in DynamoDB. It also emits OpenTelemetry metrics labeled
// with business attributes (issuer_id, bin, currency, status).
//
// Run alongside the server; both can scale horizontally.
package main

import (
	"context"
	"log/slog"
	"os"
	"os/signal"
	"syscall"

	"github.com/nivedan/auth-impact/internal/config"
	"github.com/nivedan/auth-impact/internal/kpi"
	"github.com/nivedan/auth-impact/internal/observability"
	"github.com/nivedan/auth-impact/internal/queue"
	"github.com/nivedan/auth-impact/internal/store"
)

func main() {
	if err := run(); err != nil {
		slog.Error("worker failed", "err", err)
		os.Exit(1)
	}
}

func run() error {
	rootCtx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	cfg, err := config.Load()
	if err != nil {
		return err
	}

	shutdownOtel, err := observability.Setup(rootCtx, cfg.ServiceName+"-worker", cfg.OTLPEndpoint, cfg.LogLevel)
	if err != nil {
		slog.Warn("otel setup failed, continuing without telemetry", "err", err)
		shutdownOtel = func(context.Context) error { return nil }
	}
	defer func() {
		// Best-effort flush on exit.
		shutdownCtx, cancel := context.WithTimeout(context.Background(), cfg.ShutdownTimeout)
		defer cancel()
		_ = shutdownOtel(shutdownCtx)
	}()

	aws, err := config.NewAWSClients(rootCtx, cfg)
	if err != nil {
		return err
	}

	kpiStore := store.NewDynamoStore(aws.DDB, cfg.DDBAuthsTable, cfg.DDBKPITable)
	processor, err := kpi.NewProcessor(kpiStore)
	if err != nil {
		return err
	}

	consumer := queue.NewConsumer(aws.SQS, cfg.SQSQueueURL, processor, cfg.WorkerPollInterval)

	slog.Info("worker starting", "queue", cfg.SQSQueueURL)
	if err := consumer.Run(rootCtx); err != nil {
		return err
	}
	slog.Info("worker stopped cleanly")
	return nil
}
