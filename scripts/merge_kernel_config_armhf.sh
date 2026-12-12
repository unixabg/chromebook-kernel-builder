#!/usr/bin/env bash
# =============================================================================
# scripts/merge_kernel_config_armhf.sh
#
# Builds the kernel .config for an armhf (32-bit ARM) Chromebook family,
# following hexdump0815's readme.<flavor> as recorded in configs/armhf_flavors.conf:
#
#   1. merge_config.sh -m <BASE> <FRAGMENTS...>   (exactly as in the readme)
#   2. make olddefconfig
#      -> snapshot .config.hexdump-stage (compared with hexdump's shipped config)
#   3. configs/platform/<platform>.cfg   (optional, our own layer)
#   4. configs/device/<family>.cfg       (optional, our own layer)
#
# Needs ARCH=arm and CROSS_COMPILE (e.g. arm-linux-gnueabihf-) in the
# environment, so kconfig sees the same toolchain as the build.
#
# Usage:
#   ARMHF_EXT_DIR=<hexdump tree> ARMHF_KCO_DIR=<kernel-config-options> \
#     scripts/merge_kernel_config_armhf.sh --kernel-src DIR --platform P --codename FAMILY
#
# ARMHF_FLAVOR, ARMHF_BASE and ARMHF_FRAGMENTS may be exported by the workflow;
# otherwise they are read from configs/armhf_flavors.conf.
# =============================================================================
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
log() { echo "[merge_config_armhf] $*"; }

KSRC="" PLATFORM="" CODENAME=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --kernel-src) KSRC="$2"; shift 2 ;;
        --platform)   PLATFORM="$2"; shift 2 ;;
        --codename)   CODENAME="$2"; shift 2 ;;
        *) log "ERROR: unknown argument $1"; exit 1 ;;
    esac
done
[[ -n "$KSRC" && -n "$PLATFORM" ]] || { log "ERROR: --kernel-src and --platform are required"; exit 1; }
[[ "${ARCH:-}" == "arm" ]] || { log "ERROR: ARCH=arm must be set (got '${ARCH:-}')"; exit 1; }
[[ -n "${CROSS_COMPILE:-}" || "$(uname -m)" == armv7* ]] || \
    { log "ERROR: CROSS_COMPILE must be set for a cross build (e.g. arm-linux-gnueabihf-)"; exit 1; }

EXT_DIR="${ARMHF_EXT_DIR:-}"
KCO_DIR="${ARMHF_KCO_DIR:-}"
[[ -d "$EXT_DIR" ]] || { log "ERROR: ARMHF_EXT_DIR (hexdump tree) not found: '${EXT_DIR}'"; exit 1; }
[[ -d "$KCO_DIR" ]] || { log "ERROR: ARMHF_KCO_DIR (kernel-config-options) not found: '${KCO_DIR}'"; exit 1; }

if [[ -z "${ARMHF_FLAVOR:-}" ]]; then
    ROW=$(grep -v '^\s*#' "${REPO_DIR}/configs/armhf_flavors.conf" | grep "^${PLATFORM}|" || true)
    [[ -n "$ROW" ]] || { log "ERROR: platform '$PLATFORM' not in configs/armhf_flavors.conf"; exit 1; }
    IFS='|' read -r _ ARMHF_FLAVOR _ ARMHF_BASE ARMHF_FRAGMENTS _ <<< "$ROW"
fi
FLAVOR="$ARMHF_FLAVOR"
log "Platform ${PLATFORM} -> flavor ${FLAVOR}"

resolve() { # <token> <kind: base|fragment> -> absolute path
    local tok="$1" kind="$2" path
    case "$tok" in
        arch:*) [[ "$kind" == base ]] || { log "ERROR: arch: is only valid as BASE ($tok)"; exit 1; }
                path="${KSRC}/arch/arm/configs/${tok#arch:}" ;;
        misc:*) if [[ "$kind" == base ]]; then path="${EXT_DIR}/misc.${FLAVOR}/misc/${tok#misc:}"
                else path="${EXT_DIR}/misc.${FLAVOR}/options/${tok#misc:}"; fi ;;
        kco:*)  [[ "$kind" == fragment ]] || { log "ERROR: kco: is only valid as a fragment ($tok)"; exit 1; }
                path="${KCO_DIR}/${tok#kco:}" ;;
        *) log "ERROR: unknown token '$tok' (use arch:, misc: or kco:)"; exit 1 ;;
    esac
    [[ -f "$path" ]] || { log "ERROR: $kind not found: $path"; exit 1; }
    echo "$path"
}

BASE_FILE=$(resolve "$ARMHF_BASE" base)
FRAGS=()
IFS=',' read -ra toks <<< "$ARMHF_FRAGMENTS"
for t in "${toks[@]}"; do FRAGS+=("$(resolve "$t" fragment)"); done

cd "$KSRC"
log "Base: ${ARMHF_BASE}"
for t in "${toks[@]}"; do log "  + ${t}"; done
scripts/kconfig/merge_config.sh -m "$BASE_FILE" "${FRAGS[@]}"
make olddefconfig
# Snapshot of hexdump0815's recipe only, before our own layers - the
# workflow compares this with hexdump's shipped config.<flavor>-<version>.
cp .config .config.hexdump-stage
log "hexdump stage saved: .config.hexdump-stage"

# hexdump0815's options set CONFIG_LOCALVERSION="-stb-<flavor>"; clear it
# so the release is named <x.y.z>-velvet-<family> by the build's
# LOCALVERSION alone, as on arm64.
scripts/config --file .config --set-str LOCALVERSION ""
make olddefconfig

# Our own layers (optional): platform, then device family
for frag in "${REPO_DIR}/configs/platform/${PLATFORM}.cfg" \
            ${CODENAME:+"${REPO_DIR}/configs/device/${CODENAME}.cfg"}; do
    if [[ -f "$frag" ]] && grep -q '^CONFIG_\|^# CONFIG_' "$frag"; then
        log "Applying $(basename "$frag")"
        scripts/kconfig/merge_config.sh -m .config "$frag"
        make olddefconfig
    fi
done
log "Done: $(grep -c '^CONFIG_' .config) options set"
