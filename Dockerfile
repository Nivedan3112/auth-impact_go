# syntax=docker/dockerfile:1
FROM golang:1.23-alpine AS builder
WORKDIR /src

# Cache modules separately from source — standard Go build optimization.
COPY go.mod go.sum* ./
RUN go mod download

COPY . .

# Build both binaries. -trimpath strips local paths from the binary;
# -ldflags '-s -w' strips debug info to shrink the image.
ARG TARGETOS=linux
ARG TARGETARCH=amd64
RUN CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} \
    go build -trimpath -ldflags='-s -w' -o /out/server ./cmd/server
RUN CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} \
    go build -trimpath -ldflags='-s -w' -o /out/worker ./cmd/worker

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=builder /out/server /usr/local/bin/server
COPY --from=builder /out/worker /usr/local/bin/worker
USER nonroot:nonroot
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/server"]
