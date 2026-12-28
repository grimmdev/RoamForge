FROM python:3.12-slim

ARG ORCA_VERSION=v2.3.0
ARG ORCA_APPIMAGE_URL=""

ENV DEBIAN_FRONTEND=noninteractive \
    USE_XVFB=1 \
    ORCA_SLICER_BIN=/opt/orcaslicer/AppRun

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      jq \
      xvfb \
      libgl1 \
      libegl1 \
      libgomp1 \
      libgtk-3-0 \
      libwebkit2gtk-4.1-0 \
      libsecret-1-0 \
      libxkbcommon0 \
      libglib2.0-0 \
      libdbus-1-3 \
      fonts-dejavu-core \
    && rm -rf /var/lib/apt/lists/*

# Download and extract the official OrcaSlicer Linux AppImage matching the container arch (amd64/arm64).
ARG TARGETARCH
RUN set -eux; \
    URL="${ORCA_APPIMAGE_URL}"; \
    if [ -z "${URL}" ]; then \
      ARCH_RE="x86_64"; \
      if [ "${TARGETARCH}" = "arm64" ]; then ARCH_RE="aarch64"; fi; \
      URL="$(curl -fsSL https://api.github.com/repos/OrcaSlicer/OrcaSlicer/releases/latest \
        | jq -r --arg a "${ARCH_RE}" '.assets[] | select(.name | test("Linux.*" + $a + ".*AppImage$|Linux_AppImage_.*" + $a + ".*AppImage$")) | .browser_download_url' \
        | head -n 1)"; \
    fi; \
    curl -fsSL "${URL}" -o /tmp/orca.AppImage; \
    chmod +x /tmp/orca.AppImage; \
    cd /tmp && ./orca.AppImage --appimage-extract; \
    mv /tmp/squashfs-root /opt/orcaslicer; \
    rm -f /tmp/orca.AppImage

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py .

EXPOSE 8088
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8088"]
