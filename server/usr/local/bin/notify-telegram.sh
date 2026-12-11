#!/bin/bash
# ES: Envía avisos a Telegram (texto o archivo adjunto); lo usan copias de seguridad, vigilante y controles de integridad.
# ES: El token llega a curl por stdin (-K -), nunca en la línea de comandos: no aparece en ps ni en /proc/<pid>/cmdline.
# EN: Sends alerts to Telegram (text or attachment); used by backups, the watchdog and integrity checks.
# EN: The token reaches curl via stdin (-K -), never on the command line: it does not show up in ps or /proc/<pid>/cmdline.
# IT: Manda avvisi su Telegram (testo o allegato); lo usano backup, watchdog e controlli di integrità.
# IT: Il token arriva a curl via stdin (-K -), mai sulla riga di comando: non compare in ps né in /proc/<pid>/cmdline.
# ----------------------------------------------------------------------
# notify-telegram.sh — avvisi su Telegram (testo o allegato).
# 24/11/2026 v2: l'URL con il token arriva a curl via STDIN (-K -), non sulla riga di comando:
# prima era leggibile da ogni utente locale in /proc/<pid>/cmdline (ps aux) mentre curl girava.
set -e

SECRETS="/root/.backup-secrets"
[ -f "$SECRETS" ] && source "$SECRETS"

BOT_TOKEN="${TELEGRAM_BOT_TOKEN:-}"
CHAT_ID="${TELEGRAM_CHAT_ID:-}"

if [ -z "$BOT_TOKEN" ] || [ -z "$CHAT_ID" ]; then
    echo "[$(date)] notify-telegram: BOT_TOKEN o CHAT_ID mancanti" >&2
    exit 1
fi

# Controlla se l'ultimo argomento è un file
FILE=""
if [ -f "${!#}" ]; then
    FILE="${!#}"
    set -- "${@:1:$#-1}" # Rimuove il file dalla lista degli argomenti
fi

MSG="$*"
[ -z "$MSG" ] && MSG="Aviso de krastserver-01"

# TRUCCO FONDAMENTALE: Converte i \n letterali in veri ritorni a capo
MSG=$(printf "%b" "$MSG")

if [ -n "$FILE" ]; then
    # Invio come documento (allegato)
    RESP=$(printf 'url = "https://api.telegram.org/bot%s/sendDocument"\n' "$BOT_TOKEN" | curl -sS --fail --max-time 60 -K - \
      -X POST \
      -F "chat_id=${CHAT_ID}" \
      -F "document=@${FILE}" \
      -F "caption=${MSG}" \
      -F "parse_mode=HTML" 2>&1) || {
        echo "[$(date)] notify-telegram (file) FAILED: ${RESP:0:300}" | tee -a /var/log/borg-notify-fail.log >&2
        exit 1
      }
else
    # Invio come testo normale
    RESP=$(printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$BOT_TOKEN" | curl -sS --fail --max-time 10 -K - \
      -X POST \
      -d "chat_id=${CHAT_ID}" \
      --data-urlencode "text=${MSG}" \
      -d "parse_mode=HTML" 2>&1) || {
        echo "[$(date)] notify-telegram (testo) FAILED: ${RESP:0:300}" | tee -a /var/log/borg-notify-fail.log >&2
        exit 1
      }
fi
