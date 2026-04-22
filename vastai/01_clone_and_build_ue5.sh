#!/usr/bin/env bash
# =============================================================================
# Step 1/5: Clone UE5 source from GitHub + compile on Vast.ai
# =============================================================================
# Prereqs:
#   - Epic↔GitHub account linked at https://www.unrealengine.com/en-US/ue-on-github
#   - Accepted the invite at https://github.com/EpicGames
#   - GitHub personal access token with `repo` scope
#
# Usage:
#   export GH_USER=your-github-username
#   export GH_PAT=ghp_xxxxx           # classic PAT, repo scope
#   export UE_BRANCH=5.4              # 5.4 is most AirSim-compatible
#   bash 01_clone_and_build_ue5.sh
#
# Time:  ~2-3 hrs on RTX 4090 (CPU-bound, GPU unused for compile)
# Disk:  ~100 GB for full build
# =============================================================================
set -euo pipefail

: "${WORKSPACE:=/workspace}"
: "${UE_BRANCH:=5.4}"
: "${GH_USER:?set GH_USER to your GitHub username}"
: "${GH_PAT:?set GH_PAT to a GitHub PAT with repo scope}"

UE_DIR="${WORKSPACE}/UnrealEngine"
mkdir -p "${WORKSPACE}"

log() { echo -e "\033[0;32m[UE-BUILD]\033[0m $*"; }
err() { echo -e "\033[0;31m[ERR]\033[0m $*" >&2; }

# ── 1. System deps ──────────────────────────────────────────────────────────
log "1/4  Installing build deps"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
    git git-lfs build-essential clang-14 lld-14 cmake ninja-build \
    wget curl unzip mono-complete \
    libvulkan1 vulkan-tools mesa-vulkan-drivers \
    libgl1-mesa-glx libgl1-mesa-dri libegl1-mesa \
    libxkbcommon0 libxrandr2 libxinerama1 libxcursor1 libxi6 \
    xvfb x11-xserver-utils \
    python3 python3-pip ffmpeg \
    >/dev/null

# ── 2. Clone UE5 source ────────────────────────────────────────────────────
log "2/4  Cloning UE ${UE_BRANCH} (private repo)"
if [ ! -d "${UE_DIR}" ]; then
    git clone --depth 1 --branch "${UE_BRANCH}" \
        "https://${GH_USER}:${GH_PAT}@github.com/EpicGames/UnrealEngine.git" \
        "${UE_DIR}"
else
    log "  Already cloned, skipping"
fi

cd "${UE_DIR}"

# ── 3. Setup: download prebuilt binaries (GPU toolchain, Mono, etc) ────────
log "3/4  Running Setup.sh (downloads ~15 GB prebuilt deps)"
./Setup.sh

log "  GenerateProjectFiles"
./GenerateProjectFiles.sh

# ── 4. Compile ──────────────────────────────────────────────────────────────
log "4/4  Compiling UE5 Editor (2-3 hrs, CPU-bound)"
# Build everything needed for editor + packaging:
make UnrealEditor -j"$(nproc)"
make UnrealPak    -j"$(nproc)"    # for cooking content
make ShaderCompileWorker -j"$(nproc)"

log "UE5 build complete."
log "  Editor binary: ${UE_DIR}/Engine/Binaries/Linux/UnrealEditor"
log ""
log "Next: bash 02_download_assets.sh"
