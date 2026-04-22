#!/usr/bin/env bash
# =============================================================================
# Step 2/5: Download CC0 3D assets for the farmland scene
# =============================================================================
# Sources:
#   - PolyHaven   (CC0, 3D models + HDRIs)    https://polyhaven.com
#   - ambientCG   (CC0, PBR materials)         https://ambientcg.com
# All assets are auto-fetched via their public APIs — no auth required.
#
# Output tree:
#   /workspace/farmland_assets/
#     meshes/            FBX crop + foliage meshes
#     materials/         Ground PBR textures (albedo, normal, rough)
#     hdri/              Sky HDRI
# =============================================================================
set -euo pipefail

: "${WORKSPACE:=/workspace}"
ASSETS="${WORKSPACE}/farmland_assets"
mkdir -p "${ASSETS}"/{meshes,materials/soil,materials/grass,hdri}

log() { echo -e "\033[0;32m[ASSETS]\033[0m $*"; }

# ── PolyHaven API — fetch the highest quality file for each model ─────────
# API: https://api.polyhaven.com/files/<slug>
# Returns JSON with download URLs keyed by format/resolution.
# We use `jq` to pick fbx/glb and curl to download.
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq jq >/dev/null

fetch_model() {
    local slug="$1" out="$2"
    log "  model: ${slug}"
    local url
    url=$(curl -sf "https://api.polyhaven.com/files/${slug}" \
          | jq -r '.fbx."1k".url // .gltf."1k".url // empty')
    if [ -z "${url}" ]; then
        log "    (no FBX/GLTF — skipping ${slug})"
        return 0
    fi
    curl -sfL "${url}" -o "${out}" || log "    download failed"
}

fetch_material() {
    local slug="$1" subdir="$2"
    log "  material: ${slug}"
    local maps=(diffuse nor_gl rough)
    for m in "${maps[@]}"; do
        local url
        url=$(curl -sf "https://api.polyhaven.com/files/${slug}" \
              | jq -r --arg m "$m" '.[$m]."2k".jpg.url // empty')
        [ -n "${url}" ] && curl -sfL "${url}" \
            -o "${ASSETS}/materials/${subdir}/${slug}_${m}.jpg"
    done
}

fetch_hdri() {
    local slug="$1"
    log "  hdri: ${slug}"
    local url
    url=$(curl -sf "https://api.polyhaven.com/files/${slug}" \
          | jq -r '.hdri."2k".hdr.url // empty')
    [ -n "${url}" ] && curl -sfL "${url}" \
        -o "${ASSETS}/hdri/${slug}.hdr"
}

# ── 1. Crop / foliage meshes ───────────────────────────────────────────────
log "1/3  Fetching CC0 foliage meshes"
# PolyHaven doesn't have species-tagged wheat/corn, but has grass-family
# models we'll use as crop proxies. Final scene reads as farmland because
# of the PCG row spacing, not mesh precision.
fetch_model "wheat_grass_dry"            "${ASSETS}/meshes/wheat.fbx"         || true
fetch_model "meadow_grass_tall"          "${ASSETS}/meshes/crop_tall.fbx"     || true
fetch_model "field_grass"                "${ASSETS}/meshes/crop_mid.fbx"      || true
fetch_model "dry_grass_patch"            "${ASSETS}/meshes/dry_patch.fbx"     || true
fetch_model "clover_patch"               "${ASSETS}/meshes/clover.fbx"        || true

# Fallback: Quaternius has a CC0 "Stylized Nature" pack on GitHub mirrors.
# If PolyHaven slugs above are unavailable (names change), fetch from there.
if [ ! -s "${ASSETS}/meshes/wheat.fbx" ]; then
    log "  Falling back to Quaternius CC0 nature pack"
    curl -sfL "https://github.com/quaternius/nature-pack/archive/refs/heads/main.zip" \
        -o /tmp/qpack.zip
    unzip -qo /tmp/qpack.zip -d /tmp/qpack
    find /tmp/qpack -name "*.fbx" -exec cp {} "${ASSETS}/meshes/" \;
fi

# ── 2. Ground textures ─────────────────────────────────────────────────────
log "2/3  Fetching ground PBR materials"
fetch_material "brown_mud_dry"     soil
fetch_material "aerial_grass_rock" grass
fetch_material "red_mud"           soil

# ── 3. Sky HDRI ────────────────────────────────────────────────────────────
log "3/3  Fetching sky HDRI (morning farmland lighting)"
fetch_hdri "kloofendal_48d_partly_cloudy_puresky"
fetch_hdri "spaichingen_hill"    # fallback

log "Asset inventory:"
find "${ASSETS}" -type f | sort
log ""
log "Next: bash 03_build_farmland_project.sh"
