#!/bin/bash
# ES: Vigilante (cron cada 5 min): reinicia Apache, PHP-FPM y cloudflared si fallan, pero CON LÍMITES por hora y avisando una sola vez.
# ES: No interviene en estados de transición (systemd ya lo gestiona) y tiene modo de prueba con estados simulados, sin reinicios reales.
# EN: Watchdog (cron every 5 min): restarts Apache, PHP-FPM and cloudflared when they fail, but WITH hourly LIMITS and a single alert.
# EN: It does not act on transition states (systemd already handles them) and has a test mode with simulated states, without real restarts.
# IT: Watchdog (cron ogni 5 min): riavvia Apache, PHP-FPM e cloudflared se cadono, ma CON LIMITI orari e un solo avviso.
# IT: Non interviene negli stati di transizione (ci pensa già systemd) e ha una modalità di test con stati simulati, senza riavvii veri.
# ----------------------------------------------------------------------
# ============================================================
# Krasty Watchdog v2.1 (23/11/2026) — cron root ogni 5 minuti
# Controlla servizi e sito locale, li riavvia CON LIMITI:
#   - max riavvii per servizio nell'ultima ora, poi si ferma e avvisa UNA volta
#   - il sito deve fallire 2 controlli di fila prima di riavviare Apache
#   - cloudflared: max 2 riavvii/ora (lezione 01/11: restart a raffica = tunnel down)
#   - avviso "tornato operativo" quando un servizio abbandonato si riprende
#   - v2.1: stati di TRANSIZIONE (activating/deactivating/...) = nessun intervento:
#     il servizio e' gia' in mano a systemd, che ha i suoi timeout (lezione 23/11 16:50)
# Test senza riavvii reali:
#   WATCHDOG_DRYRUN=1 WATCHDOG_STATE=/tmp/wd-test WATCHDOG_URL=... bash krasty-watchdog.sh
#   + WATCHDOG_FAKE_STATE=deactivating|failed|...  simula lo stato di TUTTI i servizi
#   + WATCHDOG_NOTIFY=/bin/true                     niente messaggi Telegram durante i test
# ============================================================
set -uo pipefail

exec 9>"${WATCHDOG_LOCK:-/run/krasty-watchdog.lock}"
flock -n 9 || exit 0            # un'esecuzione alla volta

NOTIFY="${WATCHDOG_NOTIFY:-/usr/local/bin/notify-telegram.sh}"
URL="${WATCHDOG_URL:-http://127.0.0.1:8080/portfolio/}"
STATE="${WATCHDOG_STATE:-/var/lib/krasty-watchdog}"
DRYRUN="${WATCHDOG_DRYRUN:-0}"
WINDOW=3600                      # finestra per contare i riavvii (1 ora)
SITE_FAILS_BEFORE_RESTART=2

declare -A MAX_RESTARTS=( [apache2]=3 [php8.5-fpm]=3 [cloudflared]=2 )

mkdir -p "$STATE" && chmod 700 "$STATE"
NOW=$(date +%s)
TAG=""; [ "$DRYRUN" = "1" ] && TAG="[TEST] "

log()   { echo "[$(date '+%F %T')] ${TAG}$*"; }
alert() {
    "$NOTIFY" "🚨 <b>${TAG}Watchdog</b> en krastserver-01
🕒 $(date '+%Y-%m-%d %H:%M:%S')
$1" >/dev/null 2>&1 || log "notifica Telegram fallita"
}

# Riavvii di un servizio nell'ultima ora (pulisce le voci vecchie)
recent_restarts() {
    local f="$STATE/$1.restarts"
    [ -f "$f" ] || { echo 0; return; }
    awk -v t=$((NOW - WINDOW)) '$1 >= t' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    wc -l < "$f"
}

# Riavvia rispettando il limite; ritorna 1 se il limite è raggiunto
try_restart() {
    local svc=$1 why=$2 max=${MAX_RESTARTS[$1]:-3} n
    n=$(recent_restarts "$svc")
    if [ "$n" -ge "$max" ]; then
        if [ ! -f "$STATE/$svc.gaveup" ]; then
            touch "$STATE/$svc.gaveup"
            log "$svc: $why — limite $max riavvii/ora raggiunto, smetto di riavviare"
            alert "⛔ <b>$svc</b>: $why
Ya $n reinicios en la última hora: <b>dejo de reiniciarlo</b>.
Hace falta una intervención manual."
        fi
        return 1
    fi
    echo "$NOW" >> "$STATE/$svc.restarts"
    log "$svc: $why — riavvio $((n + 1))/$max nell'ultima ora"
    if [ "$DRYRUN" = "1" ]; then
        log "(dry-run: systemctl restart $svc NON eseguito)"
        alert "♻️ <b>$svc</b>: $why → reinicio simulado ($((n + 1))/$max)"
        return 0
    fi
    systemctl restart "$svc"
    sleep 5
    if systemctl is-active --quiet "$svc"; then
        alert "♻️ <b>$svc</b>: $why → reiniciado con éxito ($((n + 1))/$max en la última hora)"
    else
        alert "❌ <b>$svc</b>: $why → reinicio FALLIDO"
    fi
}

# Servizio sano: se l'avevamo abbandonato, avvisa che è tornato
healthy() {
    local svc=$1
    if [ -f "$STATE/$svc.gaveup" ]; then
        rm -f "$STATE/$svc.gaveup"
        log "$svc: di nuovo operativo"
        alert "✅ <b>$svc</b> vuelve a estar operativo"
    fi
}

# Stato di un servizio secondo systemd (o simulato nei test)
state_of() {
    if [ -n "${WATCHDOG_FAKE_STATE:-}" ]; then echo "$WATCHDOG_FAKE_STATE"
    elif [ "$DRYRUN" = "1" ]; then echo active    # dry-run senza simulazione: tutto "sano"
    else systemctl show "$1" -p ActiveState --value; fi
}

# 1. Servizi
ALL_UP=1
for svc in php8.5-fpm apache2 cloudflared; do
    st=$(state_of "$svc")
    case "$st" in
        active)
            [ "$svc" != "apache2" ] && healthy "$svc"   # apache2 è "sano" solo se anche il sito risponde (sotto)
            ;;
        activating|deactivating|reloading|refreshing)
            # Avvio/arresto gia' in corso: systemd ha i suoi timeout (es. TimeoutStopSec) e
            # se fallisce lo stato diventa failed/inactive -> ci pensiamo al prossimo giro.
            ALL_UP=0
            log "$svc: stato '$st' (transizione in corso), nessun intervento: ricontrollo al prossimo giro"
            ;;
        *)
            ALL_UP=0
            try_restart "$svc" "servicio no activo ($st)" || true
            ;;
    esac
done

# 2. Sito locale (solo se i servizi web risultano attivi)
if [ "$ALL_UP" -eq 1 ]; then
    CODE=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 5 --max-time 15 "$URL")
    case "$CODE" in
        2??|3??)
            rm -f "$STATE/site.fails"
            healthy apache2
            ;;
        *)
            FAILS=$(( $(cat "$STATE/site.fails" 2>/dev/null || echo 0) + 1 ))
            echo "$FAILS" > "$STATE/site.fails"
            log "sito: HTTP $CODE (controllo fallito $FAILS/$SITE_FAILS_BEFORE_RESTART)"
            if [ "$FAILS" -ge "$SITE_FAILS_BEFORE_RESTART" ]; then
                rm -f "$STATE/site.fails"
                try_restart apache2 "el sitio no responde (HTTP $CODE) desde hace $FAILS controles" || true
            fi
            ;;
    esac
fi
exit 0
