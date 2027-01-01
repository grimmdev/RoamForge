# Multi-stage Dockerfile for the headless Rust RoamForge server + MCP + LAN proxy + web UI.
FROM rust:1-slim-bookworm AS builder
WORKDIR /build
COPY native/roamforge_core ./roamforge_core
COPY native/roamforge_server ./roamforge_server
WORKDIR /build/roamforge_server
RUN cargo build --release

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl libgomp1 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=builder /build/roamforge_server/target/release/roamforge_server /usr/local/bin/roamforge_server
COPY server/static /app/static
RUN mkdir -p /data /opt/roamforge && \
    (curl -fsSL "https://github.com/grimmdev/RoamForge/releases/download/slicer-core-v1/roamforge-slicer-linux-x64.tar.gz" -o /tmp/slicer.tar.gz && \
     tar -xzf /tmp/slicer.tar.gz -C /opt/roamforge && \
     chmod 755 /opt/roamforge/*.so 2>/dev/null || true && \
     rm -f /tmp/slicer.tar.gz) || echo "warning: prebuilt linux slicer bundle not found yet"
ENV PORT=8787
ENV STATIC_DIR=/app/static
ENV STATE_FILE=/data/roamforge_state.enc.json
ENV STATE_KEY_FILE=/data/roamforge_state.key.json
ENV NATIVE_SLICER_LIB=/opt/roamforge/libroamforge_slicer.so
VOLUME ["/data"]
EXPOSE 8787
CMD ["roamforge_server"]
