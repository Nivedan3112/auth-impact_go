.PHONY: help build test lint run-server run-worker run-web docker-up docker-down seed clean web-install web-build

help: ## show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}'

build: ## build server and worker binaries
	go build -o bin/server ./cmd/server
	go build -o bin/worker ./cmd/worker

test: ## run unit tests with race detector
	go test -race -count=1 ./...

lint: ## run go vet and basic checks
	go vet ./...
	gofmt -l . | tee /dev/stderr | (! read)

run-server: ## run server against LocalStack (requires `make docker-up`)
	HTTP_ADDR=:8080 \
	AWS_REGION=us-east-1 \
	AWS_ENDPOINT_URL=http://localhost:4566 \
	AWS_ACCESS_KEY_ID=test \
	AWS_SECRET_ACCESS_KEY=test \
	DDB_AUTHS_TABLE=auths \
	DDB_KPI_TABLE=kpi_by_issuer \
	SQS_QUEUE_URL=http://localhost:4566/000000000000/auth-events \
	OTEL_EXPORTER_OTLP_ENDPOINT=localhost:4317 \
	go run ./cmd/server

run-worker: ## run worker against LocalStack
	AWS_REGION=us-east-1 \
	AWS_ENDPOINT_URL=http://localhost:4566 \
	AWS_ACCESS_KEY_ID=test \
	AWS_SECRET_ACCESS_KEY=test \
	DDB_AUTHS_TABLE=auths \
	DDB_KPI_TABLE=kpi_by_issuer \
	SQS_QUEUE_URL=http://localhost:4566/000000000000/auth-events \
	OTEL_EXPORTER_OTLP_ENDPOINT=localhost:4317 \
	go run ./cmd/worker

run-web: ## run the React dashboard against a local server (port 5173)
	cd web && npm run dev

web-install: ## install frontend dependencies
	cd web && npm install

web-build: ## build the frontend production bundle
	cd web && npm run build

docker-up: ## bring up the full stack (LocalStack + collector + server + worker + web)
	docker compose up --build

docker-down: ## tear down the local stack
	docker compose down -v

seed: ## send sample auth events to the running server
	./examples/seed.sh

clean: ## remove built binaries and frontend bundle
	rm -rf bin/ web/dist/
