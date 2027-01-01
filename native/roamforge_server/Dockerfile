# Multi-stage Dockerfile for the headless Rust RoamForge server + MCP + LAN proxy + web UI.
FROM rust:1-slim-bookworm AS builder
WORKDIR /build
COPY native/roamforge_core ./roamforge_core
COPY native/roamforge_server ./roamforge_server
WORKDIR /build/roamforge_server
RUN cargo build --release

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=builder /build/roamforge_server/target/release/roamforge_server /usr/local/bin/roamforge_server
COPY server/static /app/static
ENV PORT=8787
ENV STATIC_DIR=/app/static
EXPOSE 8787
CMD ["roamforge_server"]
