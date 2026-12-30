FROM ubuntu:26.04

ARG SLICER_CORE_TAG=slicer-core-v1
ARG SLICER_BUNDLE_URL=""

ENV DEBIAN_FRONTEND=noninteractive \
    USE_XVFB=0 \
    NATIVE_SLICER_LIB=/opt/roamforge_slicer/libroamforge_slicer.so \
    PATH="/opt/venv/bin:${PATH}"

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      python3 \
      python3-venv \
      libgmp10 \
      libmpfr6 \
      libstdc++6 \
      zlib1g \
      libssl3 \
      libzstd1 \
      libgomp1 \
    && rm -rf /var/lib/apt/lists/* \
       /usr/share/doc \
       /usr/share/man \
       /usr/share/info \
       /usr/share/locale

# Download the prebuilt headless OrcaSlicer core (libslic3r) for Linux x64.
RUN set -eux; \
    URL="${SLICER_BUNDLE_URL}"; \
    if [ -z "${URL}" ]; then \
      URL="https://github.com/grimmdev/RoamForge/releases/download/${SLICER_CORE_TAG}/roamforge-slicer-linux-x64.tar.gz"; \
    fi; \
    mkdir -p /opt/roamforge_slicer; \
    curl -fsSL "${URL}" | tar -xz -C /opt/roamforge_slicer; \
    ls -lh /opt/roamforge_slicer/libroamforge_slicer.so

WORKDIR /app
COPY requirements.txt .
RUN python3 -m venv /opt/venv \
    && /opt/venv/bin/pip install --no-cache-dir -r requirements.txt
COPY app.py .
COPY static ./static

EXPOSE 8088
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8088"]
