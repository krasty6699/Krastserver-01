#!/bin/bash
# ES: Reenvía a Telegram los avisos de salud del disco (SMART), con escape del texto para el modo HTML.
# EN: Forwards disk health (SMART) alerts to Telegram, escaping the text for HTML mode.
# IT: Inoltra su Telegram gli avvisi sulla salute del disco (SMART), con escape del testo per la modalità HTML.
# ----------------------------------------------------------------------
# smartd-notify.sh — inoltra gli avvisi di smartd su Telegram
# Creato 23/11/2026. Chiamato da smartd (-M exec) con le variabili SMARTD_*.
set -uo pipefail

NOTIFY="/usr/local/bin/notify-telegram.sh"

# parse_mode=HTML: escape dei caratteri speciali
esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

DEV=$(printf '%s' "${SMARTD_DEVICEINFO:-${SMARTD_DEVICE:-?}}" | esc)
# nome del tipo (fisso, da smartd) → spagnolo, con l'originale tra parentesi per cercarlo in man smartd.conf
case "${SMARTD_FAILTYPE:-?}" in
    EmailTest)                  TIPO_ES="prueba" ;;
    Health)                     TIPO_ES="fallo de salud SMART" ;;
    CurrentPendingSector)       TIPO_ES="sectores pendientes de reasignar" ;;
    OfflineUncorrectableSector) TIPO_ES="sectores ilegibles" ;;
    ErrorCount)                 TIPO_ES="errores registrados por el disco" ;;
    SelfTest)                   TIPO_ES="autotest fallido" ;;
    Temperature)                TIPO_ES="temperatura" ;;
    FailedOpenDevice|FailedReadSmart*|FailedHealthCheck) TIPO_ES="no se puede leer el disco" ;;
    *)                          TIPO_ES="" ;;
esac
TYPE=$(printf '%s' "${SMARTD_FAILTYPE:-?}" | esc)
[ -n "$TIPO_ES" ] && TYPE="$TIPO_ES ($TYPE)"
MSG=$(printf '%s' "${SMARTD_MESSAGE:-sin detalles}" | esc)

if [ "${SMARTD_FAILTYPE:-}" = "EmailTest" ]; then
    TITLE="🧪 <b>SMART: aviso de prueba</b>"
else
    TITLE="💽 <b>SMART: ATENCIÓN disco</b>"
fi

"$NOTIFY" "$TITLE en krastserver-01
🕒 $(date '+%Y-%m-%d %H:%M')
Disco: $DEV
Tipo: $TYPE
$MSG"
