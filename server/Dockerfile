FROM python:3.15-slim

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
      RELEASE_JSON="$(curl -fsSL https://api.github.com/repos/OrcaSlicer/OrcaSlicer/releases/latest)"; \
      if [ "${TARGETARCH}" = "arm64" ]; then \
        URL="$(printf '%s' "${RELEASE_JSON}" \
          | jq -r '.assets[] | select(.name | test("Linux.*AppImage$") and contains("aarch64")) | .browser_download_url' \
          | head -n 1)"; \
      else \
        URL="$(printf '%s' "${RELEASE_JSON}" \
          | jq -r '.assets[] | select(.name | test("Linux.*AppImage$") and (contains("aarch64") | not) and (contains("arm64") | not)) | .browser_download_url' \
          | head -n 1)"; \
      fi; \
    fi; \
    if [ -z "${URL}" ] || [ "${URL}" = "null" ]; then \
      echo "Could not find OrcaSlicer Linux AppImage URL for TARGETARCH=${TARGETARCH}" >&2; \
      exit 1; \
    fi; \
    curl -fsSL "${URL}" -o /tmp/orca.AppImage; \
    chmod +x /tmp/orca.AppImage; \
    cd /tmp && ./orca.AppImage --appimage-extract; \
    mv /tmp/squashfs-root /opt/orcaslicer; \
    rm -f /tmp/orca.AppImage; \
    rm -rf \
      /opt/orcaslicer/resources/hms \
      /opt/orcaslicer/resources/tools \
      /opt/orcaslicer/resources/i18n \
      /opt/orcaslicer/resources/images \
      /opt/orcaslicer/resources/fonts \
      /opt/orcaslicer/resources/web \
      /opt/orcaslicer/resources/textures \
      /opt/orcaslicer/resources/handy_models \
      /opt/orcaslicer/resources/calib \
      /opt/orcaslicer/resources/tooltip \
      /usr/share/icons \
      /usr/share/doc \
      /usr/share/man \
      /usr/share/info \
      /usr/share/locale

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py .
COPY static ./static

EXPOSE 8088
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8088"]
