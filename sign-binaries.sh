#!/usr/bin/env bash
set -euo pipefail

# ---------------------------------------------------------------------------
# sign-binaries.sh
#
# Authenticode-signs Windows binaries (.exe / .dll) using a key stored in
# Google Cloud KMS and a code-signing certificate (.cer).
#
# Signing is performed by jsign, which has native Cloud KMS support and
# embeds the signature directly into the PE binary (no separate .sig file).
#
# Usage:
#   sign-binaries.sh [OPTIONS] --patchwork-dir <DIR> [--exe <FILE>]
#
# Required (or env vars):
#   --patchwork-dir DIR    Root of the patchwork plugin folder  ($PATCHWORK_DIR)
#   --cert          FILE   Code-signing certificate .cer file   ($SIGN_CERT)
#   -p, --project   ID     GCP project ID                       ($KMS_PROJECT)
#   -r, --keyring   NAME   KMS key ring name                    ($KMS_KEYRING)
#   -k, --key       NAME   KMS key name   (default: globalsign) ($KMS_KEY)
#
# Optional:
#   --exe           FILE   Extra Windows binary to sign (e.g. the Godot .exe)
#   -l, --location  LOC    KMS location   (default: global)     ($KMS_LOCATION)
#   -v, --version   N      Key version    (default: 1)          ($KMS_KEY_VERSION)
#       --tsaurl    URL    Timestamp server URL
#       --overwrite        Re-sign already-signed binaries
#   -q, --quiet            Suppress progress messages
#   -h, --help             Show this help
#
# Example:
#   sign-binaries.sh \
#     --patchwork-dir ./patchwork \
#     --exe ./godot.windows.editor.x86_64.exe \
#     --cert ./OS20251031421485.cer
# ---------------------------------------------------------------------------

# ---- defaults ---------------------------------------------------------------
KMS_PROJECT="${KMS_PROJECT:-beckett-godot}"
KMS_LOCATION="${KMS_LOCATION:-global}"
KMS_KEYRING="${KMS_KEYRING:-globalsign}"
KMS_KEY="${KMS_KEY:-globalsign}"
KMS_KEY_VERSION="${KMS_KEY_VERSION:-1}"
SIGN_CERT="${SIGN_CERT:-}"
PATCHWORK_DIR="${PATCHWORK_DIR:-}"
EXTRA_EXE=""
# GlobalSign's RFC 3161 timestamp server
TSA_URL="http://rfc3161timestamp.globalsign.com/advanced"
OVERWRITE=false
QUIET=false

# ---- helpers ----------------------------------------------------------------
log()  { [[ "$QUIET" == false ]] && echo "[sign-binaries] $*" >&2 || true; }
err()  { echo "[sign-binaries] ERROR: $*" >&2; }
die()  { err "$*"; exit 1; }

usage() {
  sed -n '/^# Usage:/,/^# ----/{ /^# ----/!p }' "$0" | sed 's/^# \?//'
  exit 0
}

check_deps() {
  local missing=()
  for cmd in gcloud jsign; do
    command -v "$cmd" &>/dev/null || missing+=("$cmd")
  done
  if [[ ${#missing[@]} -gt 0 ]]; then
    err "Missing required tools: ${missing[*]}"
    if [[ " ${missing[*]} " == *" jsign "* ]]; then
      echo "  Install jsign with: brew install jsign" >&2
    fi
    exit 1
  fi
}

# ---- argument parsing -------------------------------------------------------
while [[ $# -gt 0 ]]; do
  case "$1" in
    --patchwork-dir)  PATCHWORK_DIR="$2";   shift 2 ;;
    --exe)            EXTRA_EXE="$2";       shift 2 ;;
    --cert)           SIGN_CERT="$2";       shift 2 ;;
    -p|--project)     KMS_PROJECT="$2";     shift 2 ;;
    -l|--location)    KMS_LOCATION="$2";    shift 2 ;;
    -r|--keyring)     KMS_KEYRING="$2";     shift 2 ;;
    -k|--key)         KMS_KEY="$2";         shift 2 ;;
    -v|--version)     KMS_KEY_VERSION="$2"; shift 2 ;;
    --tsaurl)         TSA_URL="$2";         shift 2 ;;
    --overwrite)      OVERWRITE=true;       shift   ;;
    -q|--quiet)       QUIET=true;           shift   ;;
    -h|--help)        usage ;;
    *) die "Unknown argument: $1" ;;
  esac
done

# ---- validation -------------------------------------------------------------
check_deps

[[ -n "$KMS_PROJECT"   ]] || die "GCP project not set. Use -p / --project or \$KMS_PROJECT."
[[ -n "$KMS_KEYRING"   ]] || die "Key ring not set. Use -r / --keyring or \$KMS_KEYRING."
[[ -n "$PATCHWORK_DIR" ]] || die "Patchwork directory not set. Use --patchwork-dir or \$PATCHWORK_DIR."
[[ -d "$PATCHWORK_DIR" ]] || die "Patchwork directory not found: $PATCHWORK_DIR"
[[ -n "$SIGN_CERT"     ]] || die "Certificate not set. Use --cert or \$SIGN_CERT."
[[ -f "$SIGN_CERT"     ]] || die "Certificate file not found: $SIGN_CERT"

# ---- gcloud authentication --------------------------------------------------
ensure_gcloud_auth() {
  local active_account
  active_account=$(gcloud auth list \
    --filter=status:ACTIVE \
    --format="value(account)" \
    2>/dev/null | head -1)

  if [[ -z "$active_account" ]]; then
    log "No active gcloud account found. Launching browser login..."
    gcloud auth login
    active_account=$(gcloud auth list \
      --filter=status:ACTIVE \
      --format="value(account)" \
      2>/dev/null | head -1)
    [[ -n "$active_account" ]] \
      || die "gcloud authentication failed. Please run 'gcloud auth login' manually."
  fi

  log "Authenticated as: $active_account"
  gcloud config set project "$KMS_PROJECT" --quiet
}

ensure_gcloud_auth

# ---- get access token for jsign ---------------------------------------------
log "Fetching access token..."
ACCESS_TOKEN="$(gcloud auth print-access-token)"

# ---- discover Windows binaries ----------------------------------------------
log "Discovering Windows binaries in: $PATCHWORK_DIR"

WINDOWS_BINARIES=()
while IFS= read -r f; do
  WINDOWS_BINARIES+=("$f")
done < <(
  find "$PATCHWORK_DIR" \
    -not \( -path '*/.git/*' -prune \) \
    -type f \
    \( -name '*.dll' -o -name '*.exe' \) \
    | grep '/windows/' \
    | sort
)

if [[ -n "$EXTRA_EXE" ]]; then
  [[ -f "$EXTRA_EXE" ]] || die "Extra .exe not found: $EXTRA_EXE"
  WINDOWS_BINARIES+=("$EXTRA_EXE")
fi

[[ ${#WINDOWS_BINARIES[@]} -gt 0 ]] \
  || die "No Windows binaries found in $PATCHWORK_DIR (and no --exe given)."

log "Found ${#WINDOWS_BINARIES[@]} binary/binaries to sign:"
for b in "${WINDOWS_BINARIES[@]}"; do
  log "  $b"
done

# ---- signing loop -----------------------------------------------------------
PASS=0
FAIL=0

# Key ring resource path (without the key version — jsign handles versioning)
KMS_KEYSTORE="projects/${KMS_PROJECT}/locations/${KMS_LOCATION}/keyRings/${KMS_KEYRING}"

for binary in "${WINDOWS_BINARIES[@]}"; do
  # Skip already-signed binaries unless --overwrite is set
  if [[ "$OVERWRITE" == false ]]; then
    if jsign --verify "$binary" &>/dev/null 2>&1; then
      log "SKIP  $(basename "$binary")  (already signed; use --overwrite to re-sign)"
      continue
    fi
  fi

  log "Signing $(basename "$binary") ..."

  if jsign \
      --storetype GOOGLECLOUD \
      --storepass "$ACCESS_TOKEN" \
      --keystore "$KMS_KEYSTORE" \
      --alias "$KMS_KEY" \
      --certfile "$SIGN_CERT" \
      --tsaurl "$TSA_URL" \
      --tsmode RFC3161 \
      --replace \
      "$binary"; then
    log "  OK: $(basename "$binary")"
    (( PASS++ )) || true
  else
    err "Signing failed: $binary"
    (( FAIL++ )) || true
  fi
done

# ---- summary ----------------------------------------------------------------
echo ""
log "Signed: $PASS  |  Failed: $FAIL  |  Skipped: $(( ${#WINDOWS_BINARIES[@]} - PASS - FAIL ))"
[[ $FAIL -eq 0 ]] || exit 1
