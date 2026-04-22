#!/usr/bin/env bash
# =============================================================================
# Step 7/7: Package the finished setup as a reusable Docker image
# =============================================================================
# Produces a self-contained runtime image that can replay the farmland demo
# on any Linux host with an NVIDIA GPU. Does NOT include the UE5 editor
# (that'd be ~100 GB); only the packaged Shipping binary.
#
# Output: /workspace/farmland-runtime-image.tar   (~1-2 GB)
# =============================================================================
set -euo pipefail

: "${WORKSPACE:=/workspace}"
OUT="${WORKSPACE}/farmland-runtime"
mkdir -p "${OUT}/farmland" "${OUT}/settings"

log() { echo -e "\033[0;32m[DOCKER]\033[0m $*"; }

log "1/3  Collecting runtime artifacts"
# Copy the packaged Shipping build
cp -r "${WORKSPACE}/FarmlandPackaged/LinuxNoEditor/"* "${OUT}/farmland/"
# Copy the AirSim settings + demo recording script
cp "${WORKSPACE}/airsim_farmland_settings.json" "${OUT}/settings/settings.json"
cp "${WORKSPACE}/vastai/05_deploy_and_record.sh" "${OUT}/settings/run_demo.sh"
cp "${WORKSPACE}/vastai/06_add_overlays.py"      "${OUT}/settings/add_overlays.py"

log "2/3  Writing Dockerfile"
cat > "${OUT}/Dockerfile" <<'DOCKERFILE'
# Runtime image for the AirSim Farmland demo.
# Base: CUDA 12.2 runtime (smaller than devel).
FROM nvidia/cuda:12.2.0-runtime-ubuntu22.04

ENV DEBIAN_FRONTEND=noninteractive
ENV DISPLAY=:99

RUN apt-get update && apt-get install -y --no-install-recommends \
      python3 python3-pip \
      xvfb libvulkan1 vulkan-tools mesa-vulkan-drivers \
      libgl1-mesa-glx libegl1 libxkbcommon0 \
      libxrandr2 libxinerama1 libxcursor1 libxi6 \
      ffmpeg ca-certificates \
    && rm -rf /var/lib/apt/lists/*

RUN pip install --no-cache-dir \
      msgpack-rpc-python cosysairsim airsim \
      opencv-python numpy

# Packaged farmland binary + config
COPY farmland/  /opt/farmland/
COPY settings/  /opt/farmland-config/

# AirSim expects settings at ~/Documents/AirSim/settings.json
RUN mkdir -p /root/Documents/AirSim \
 && cp /opt/farmland-config/settings.json /root/Documents/AirSim/settings.json

# Make everything executable
RUN find /opt/farmland -name '*.sh' -exec chmod +x {} \;

WORKDIR /opt/farmland

# Entrypoint: start Xvfb, launch the binary, record the demo, annotate
CMD ["/bin/bash", "-c", "\
    Xvfb :99 -screen 0 1920x1080x24 +extension GLX +render -noreset & \
    sleep 2; \
    bash /opt/farmland-config/run_demo.sh \
"]
DOCKERFILE

log "3/3  Building Docker image"
cd "${OUT}"
apt-get install -y -qq docker.io >/dev/null 2>&1 || true
docker build -t airsim-farmland:runtime .

log "Saving image to tarball"
docker save airsim-farmland:runtime -o "${WORKSPACE}/farmland-runtime-image.tar"

# Push to GitHub Container Registry so user can docker-pull from anywhere
if [ -n "${GH_USER:-}" ] && [ -n "${GH_PAT:-}" ]; then
    log "Pushing to ghcr.io"
    GHCR_IMG="ghcr.io/${GH_USER,,}/airsim-farmland:latest"
    echo "${GH_PAT}" | docker login ghcr.io -u "${GH_USER}" --password-stdin
    docker tag airsim-farmland:runtime "${GHCR_IMG}"
    docker push "${GHCR_IMG}" && log "  pushed: ${GHCR_IMG}" \
        || log "  GHCR push failed — tarball is still the fallback"
fi

log "Done."
log "  Dockerfile:        ${OUT}/Dockerfile"
log "  Image tarball:     ${WORKSPACE}/farmland-runtime-image.tar"
log "  Image size:        $(du -h ${WORKSPACE}/farmland-runtime-image.tar | cut -f1)"
log ""
log "To run anywhere with nvidia-docker:"
log "  docker pull ${GHCR_IMG:-ghcr.io/${GH_USER,,}/airsim-farmland:latest}"
log "  docker run --gpus all --rm -v \$PWD/output:/opt/farmland-config/output \\"
log "         ghcr.io/${GH_USER,,}/airsim-farmland:latest"
