#!/usr/bin/env bash
# fix_nvidia.sh — get the NVIDIA kernel module loaded on kernel 6.17-oem.
# Safe-by-default: exits cleanly at each failure point, does not touch /home or X config.
# Recovery: Timeshift snapshot 2026-04-16_10-18-10 (tag: ondemand).
#
# Run with: sudo bash fix_nvidia.sh
set -u

log() { echo -e "\033[1;32m[NVIDIA-FIX]\033[0m $*"; }
warn() { echo -e "\033[1;33m[NVIDIA-FIX WARN]\033[0m $*"; }
fail() { echo -e "\033[1;31m[NVIDIA-FIX FAIL]\033[0m $*"; exit 1; }

[ "$(id -u)" = "0" ] || fail "must run as root (sudo bash fix_nvidia.sh)"

KERNEL=$(uname -r)
log "running kernel: $KERNEL"
log "installed NVIDIA packages:"
dpkg -l | grep -E "^ii.*nvidia-" | awk '{print "    " $2 "  " $3}'

# --- early out if it already works ---
if nvidia-smi 2>&1 | grep -q "NVIDIA"; then
    log "nvidia-smi already works — nothing to fix."
    nvidia-smi | head -12
    exit 0
fi

log "nvidia-smi fails; checking for the nvidia kernel module..."
if modprobe -n -v nvidia 2>&1 | grep -q "not found"; then
    log "nvidia module NOT built for kernel $KERNEL — need DKMS rebuild."
else
    log "module might exist; trying modprobe first"
    if modprobe nvidia 2>&1; then
        log "modprobe loaded it!  running nvidia-smi..."
        nvidia-smi | head -12 && exit 0
    fi
fi

# --- install linux-headers for this kernel if missing ---
HDR_PKG="linux-headers-$KERNEL"
if ! dpkg -s "$HDR_PKG" >/dev/null 2>&1; then
    log "installing $HDR_PKG"
    apt-get update -qq || warn "apt update had issues (maybe offline); continuing"
    apt-get install -y "$HDR_PKG" || fail "could not install headers"
fi

# --- install DKMS variant of the nvidia driver ---
DKMS_PKG="nvidia-dkms-580-open"
if ! dpkg -s "$DKMS_PKG" >/dev/null 2>&1; then
    log "installing $DKMS_PKG (triggers DKMS build)"
    apt-get install -y "$DKMS_PKG" dkms || fail "could not install $DKMS_PKG"
else
    log "$DKMS_PKG already installed"
fi

# --- force DKMS to build for current kernel ---
log "dkms status:"
dkms status 2>&1 | grep -i nvidia || true
log "forcing dkms autoinstall for kernel $KERNEL"
dkms autoinstall -k "$KERNEL" 2>&1 | tail -20

# --- try to load ---
log "depmod + modprobe"
depmod -a "$KERNEL" 2>&1 | tail -5
if modprobe nvidia 2>&1; then
    log "nvidia module loaded."
else
    warn "modprobe nvidia failed"
    log "dkms make.log tail (for diagnosis):"
    find /var/lib/dkms -name make.log 2>/dev/null | head -1 | xargs -I{} tail -30 {} 2>/dev/null
    fail "could not load module — see Timeshift rollback if anything else seems off"
fi

# --- verify ---
log "nvidia-smi:"
nvidia-smi | head -15 || fail "module loaded but nvidia-smi fails"

log ""
log "SUCCESS — NVIDIA driver live on kernel $KERNEL."
log "next step: tell AI assistant 'driver works' so the local UE5 run can proceed."
