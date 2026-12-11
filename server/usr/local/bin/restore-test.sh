#!/usr/bin/env bash
# ES: Prueba de restauración desde la copia externa (BorgBase): lista, verificación de integridad opcional y extracción de muestra.
# ES: Compara los archivos restaurados con los originales y envía el informe por Telegram. Una copia no probada no es una copia.
# EN: Restore test from the off-site copy (BorgBase): listing, optional full integrity check and sample extraction.
# EN: Compares restored files with the live ones and sends the report via Telegram. An untested backup is not a backup.
# IT: Test di ripristino dalla copia off-site (BorgBase): elenco, verifica di integrità opzionale ed estrazione a campione.
# IT: Confronta i file ripristinati con quelli vivi e manda il report su Telegram. Un backup non provato non è un backup.
# ----------------------------------------------------------------------
# ============================================================================
# KRASTSERVER-01 — restore-test.sh (rev 29/10/2026 - v3)
# Test formale di restore Borg off-site (BorgBase) con notifica Telegram
# ============================================================================
set -Eeuo pipefail
# 24/11/2026: file creati da questo script leggibili SOLO da root. Se il test fallisce, la cartella
# /tmp/restore-test-* resta per l'ispezione e contiene config.php estratto (password del DB, secret).
umask 077

# ---------- CONFIG ----------
STAMP="$(date +%Y%m%d_%H%M%S)"
LOG_DIR="/root/restore-tests"
LOG_FILE="${LOG_DIR}/KRASTSERVER-01-RESTORE-TEST-${STAMP}.log"
SUMMARY_FILE="${LOG_DIR}/KRASTSERVER-01-RESTORE-TEST-${STAMP}.txt"
TMP_BASE="/tmp/restore-test-${STAMP}"
SECRETS_FILE="/root/.backup-secrets"

GLOB_CRITICO="nextcloud-*"
GLOB_COMPLETO="full-*"

MODE="quick"       # quick | full-check | dry-run
KEEP_TMP=0
FAIL=0

SAMPLE_PATHS_CRITICO=(
  "var/www/nextcloud/config/config.php"
  "var/www/nextcloud/.htaccess"
  "var/www/nextcloud/version.php"
)
SAMPLE_PATHS_COMPLETO=(
  "etc/fstab"
  "etc/hostname"
  "home/krasty/.ssh/authorized_keys"
)

# ---------- ARGS ----------
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)    MODE="dry-run" ;;
    --full-check) MODE="full-check" ;;
    --keep)       KEEP_TMP=1 ;;
    -h|--help)    sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "Argomento sconosciuto: $1"; exit 1 ;;
  esac
  shift
done

# ---------- LOGGING ----------
mkdir -p "$LOG_DIR"
exec > >(tee -a "$LOG_FILE") 2>&1

log()  { printf '\n[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '  \033[33m⚠\033[0m %s\n' "$*"; }
err()  { printf '  \033[31m✗\033[0m %s\n' "$*"; FAIL=1; }

# ---------- TRAP ----------
cleanup() {
  local rc=$?
  trap - EXIT
  log "Cleanup (rc=$rc, KEEP_TMP=$KEEP_TMP)"
  if [[ $KEEP_TMP -eq 0 && -d "$TMP_BASE" && $rc -eq 0 ]]; then
    rm -rf "$TMP_BASE"
    ok "TMP_BASE rimosso: $TMP_BASE"
  elif [[ -d "$TMP_BASE" ]]; then
    warn "TMP_BASE conservato per ispezione: $TMP_BASE"
  fi
  log "Log completo: $LOG_FILE"
  if [[ $rc -ne 0 ]]; then log "Test FALLITO (rc=$rc)"; fi
  exit $rc
}
trap cleanup EXIT

# ---------- PHASE 0: PRE-FLIGHT ----------
log "=== PHASE 0: Pre-flight ==="
if [[ $EUID -ne 0 ]]; then err "Esegui come root (sudo -i)"; exit 1; fi
ok "root"

command -v borg >/dev/null || { err "borg non installato"; exit 1; }
ok "borg: $(borg --version)"

[[ -r "$SECRETS_FILE" ]] || { err "Secrets non accessibile: $SECRETS_FILE"; exit 1; }
ok "Secrets accessibili"

# Caricamento sicuro (§B1: MAI `export $(cat)`)
set -a
# shellcheck disable=SC1090
source "$SECRETS_FILE"
set +a

[[ -n "${BORG_PASSPHRASE:-}"   ]] || { err "BORG_PASSPHRASE assente nei secrets";   exit 1; }
[[ -n "${BORG_REPO_REMOTE:-}"  ]] || { err "BORG_REPO_REMOTE assente nei secrets";  exit 1; }
ok "BORG_PASSPHRASE caricata"
ok "BORG_REPO_REMOTE ereditata"

OFFSITE_REPO="${BORG_REPO_REMOTE}"
printf '  → off-site: %s\n' "$(printf '%s' "$OFFSITE_REPO" | sed -E 's#(ssh://)[^@]+@#\1<id>@#')"

avail_kb=$(df --output=avail /tmp | tail -1 | tr -d ' ')
if [[ $avail_kb -gt 1048576 ]]; then ok "/tmp libero: $((avail_kb/1024)) MB"; else warn "/tmp libero basso: $((avail_kb/1024)) MB"; fi

if borg info "$OFFSITE_REPO" >/dev/null 2>&1; then
  ok "Connessione + handshake BorgBase OK"
else
  err "Impossibile raggiungere/handshake BorgBase"
  exit 1
fi

mkdir -p "$TMP_BASE"
ok "TMP_BASE creato: $TMP_BASE"

if [[ "$MODE" == "dry-run" ]]; then log "Dry-run attivo: verranno fatte solo lista+info"; fi

# ---------- PHASE A: LIST (borg 1.4.4-safe: --short) ----------
log "=== PHASE A: Elenco archives off-site ==="
export BORG_REPO="$OFFSITE_REPO"

log "Archivi $GLOB_CRITICO (off-site, ultimi 20):"
borg list --glob-archives "$GLOB_CRITICO" --last 20 --short || err "borg list critico fallito"

log "Archivi $GLOB_COMPLETO (off-site, ultimi 20):"
borg list --glob-archives "$GLOB_COMPLETO" --last 20 --short || err "borg list completo fallito"

LATEST_CRITICO=$(borg list --glob-archives "$GLOB_CRITICO"  --short 2>/dev/null | sort | tail -1 || true)
LATEST_COMPLETO=$(borg list --glob-archives "$GLOB_COMPLETO" --short 2>/dev/null | sort | tail -1 || true)
ok "Ultimo critico : ${LATEST_CRITICO:-<nessuno>}"
ok "Ultimo completo: ${LATEST_COMPLETO:-<nessuno>}"

if [[ -z "$LATEST_CRITICO" ]]; then err "Nessun archivio $GLOB_CRITICO trovato off-site"; exit 1; fi

# ---------- PHASE B, C, D (Salta se dry-run) ----------
if [[ "$MODE" != "dry-run" ]]; then
    # ---------- PHASE B: CHECK COMPLETO (opzionale) ----------
    if [[ "$MODE" == "full-check" ]]; then
      log "=== PHASE B: borg check --verify-data off-site ==="
      warn "Operazione LUNGA (ore). Verifica hash di tutti i chunk."
      if borg check --verify-data "$OFFSITE_REPO"; then
        ok "borg check --verify-data off-site PASS"
      else
        err "borg check --verify-data off-site FAIL"
      fi
    fi

    # ---------- PHASE C: EXTRACT SAMPLE ----------
    log "=== PHASE C: Estrazione campione off-site ==="

    extract_sample() {
      local archive="$1" dest="$2"; shift 2
      local paths=("$@")
      mkdir -p "$dest"
      log "Estrazione '$archive' -> $dest"
      borg list "${OFFSITE_REPO}::${archive}" >/dev/null || { err "borg list archivio fallito"; return 1; }
      ( cd "$dest" && borg extract --list "${OFFSITE_REPO}::${archive}" "${paths[@]}" )
    }

    CRIT_DIR="${TMP_BASE}/critico"
    extract_sample "$LATEST_CRITICO" "$CRIT_DIR" "${SAMPLE_PATHS_CRITICO[@]}" || err "Extract critico fallito"

    if [[ -n "$LATEST_COMPLETO" ]]; then
      COMP_DIR="${TMP_BASE}/completo"
      extract_sample "$LATEST_COMPLETO" "$COMP_DIR" "${SAMPLE_PATHS_COMPLETO[@]}" || err "Extract completo fallito"
    fi

    # ---------- PHASE D: VERIFY ----------
    log "=== PHASE D: Verifica contenuto estratto ==="

    verify_file() {
      local f="$1"
      if [[ -f "$f" && -s "$f" ]]; then
        local h sz
        h=$(sha256sum "$f" | awk '{print $1}')
        sz=$(stat -c%s "$f")
        ok "OK: ${f#${TMP_BASE}/}  (${sz} B, sha256=${h:0:16}…)"
      else
        err "MANCANTE o VUOTO: ${f#${TMP_BASE}/}"
      fi
    }

    for p in "${SAMPLE_PATHS_CRITICO[@]}"; do verify_file "${CRIT_DIR}/${p}"; done
    if [[ -n "$LATEST_COMPLETO" ]]; then
      for p in "${SAMPLE_PATHS_COMPLETO[@]}"; do verify_file "${COMP_DIR}/${p}"; done
    fi

    if [[ -f /var/www/nextcloud/config/config.php && -f "${CRIT_DIR}/var/www/nextcloud/config/config.php" ]]; then
      live_h=$(sha256sum /var/www/nextcloud/config/config.php | awk '{print $1}')
      rest_h=$(sha256sum "${CRIT_DIR}/var/www/nextcloud/config/config.php" | awk '{print $1}')
      if [[ "$live_h" == "$rest_h" ]]; then
        ok "config.php: hash combacia con live"
      else
        warn "config.php: hash diverso da live (atteso se modificato dopo l'ultimo backup)"
      fi
    fi
else
    log "=== PHASE B, C, D: Saltate (Modalità dry-run) ==="
fi

# ---------- PHASE E: SUMMARY E NOTIFICA ----------
log "=== PHASE E: Report ==="
{
  echo "KRASTSERVER-01 — RESTORE TEST REPORT"
  echo "Data:     $(date '+%Y-%m-%d %H:%M:%S %Z')"
  echo "Modalità: $MODE"
  echo "Host:     $(hostname)"
  echo "Repo:     $(printf '%s' "$OFFSITE_REPO" | sed -E 's#(ssh://)[^@]+@#\1<id>@#')"
  echo
  echo "Ultimo archivio critico : ${LATEST_CRITICO:-N/A}"
  echo "Ultimo archivio completo: ${LATEST_COMPLETO:-N/A}"
  echo
  echo "Esito: $([[ $FAIL -eq 0 ]] && echo 'PASS' || echo 'FAIL')"
  echo
  echo "Log completo: $LOG_FILE"
} > "$SUMMARY_FILE"
ok "Summary scritto: $SUMMARY_FILE"

if [[ $FAIL -eq 0 ]]; then
    log "🎉 TEST PASS"
    # Invia notifica con allegato
    /usr/local/bin/notify-telegram.sh "✅ <b>RESTORE TEST PASS</b> (rc=0)\nModo: $MODE" "$SUMMARY_FILE" || true
    exit 0
fi

log "❌ TEST FAIL"
# Invia notifica con allegato
/usr/local/bin/notify-telegram.sh "❌ <b>RESTORE TEST FAIL</b> (rc=1)\nModo: $MODE" "$SUMMARY_FILE" || true
exit 1
