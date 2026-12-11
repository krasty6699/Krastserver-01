#!/bin/bash
# ES: Avisos de Telegram: falta la luz / vuelve / batería baja. Los mensajes esperan en una cola y salen cuando vuelve la red.
# EN: Telegram alerts: power lost / restored / low battery. Messages wait in a queue and are sent when the network is back.
# IT: Avvisi Telegram: manca la corrente / torna / batteria bassa. I messaggi aspettano in coda e partono quando torna la rete.
# ----------------------------------------------------------------------
# =====================================================================
# krasty-power-alert.sh (krastserver-01, 26/11/2026)
# Avvisi Telegram sulla corrente: manca / torna / batteria bassa.
# Lanciato ogni minuto da krasty-power-alert.timer (root).
# Perché una CODA: quando salta la corrente di solito muore anche il router, quindi l'avviso
# non può partire subito. Ogni messaggio (con l'ora dentro) resta in $DIR/coda finché
# notify-telegram.sh non riesce a mandarlo: anche dopo uno spegnimento per batteria scarica.
# Nato dal blackout del 25/11 (19:00-23:20): il server è rimasto a batteria 4 h 20 min
# e l'abbiamo scoperto solo leggendo i log.
# 27/11: testi degli avvisi con "NON si riaccende da solo" (BIOS senza Power On AC, WoL inutile
# se spento a batteria: misurato col link di ether2 sul MikroTik).
# Test (nessun effetto sullo stato vero):
#   POWER_STATE_DIR=/run/kpa-test POWER_FAKE_ONLINE=0 POWER_FAKE_CAP=60 POWER_NOTIFY=/bin/echo krasty-power-alert.sh
# =====================================================================
set -uo pipefail
DIR="${POWER_STATE_DIR:-/var/lib/krasty-power}"
NOTIFY="${POWER_NOTIFY:-/usr/local/bin/notify-telegram.sh}"
TAG="${POWER_LOG_TAG:-krasty-power}"   # nei test: krasty-power-test
SOGLIE=(25 15)            # avvisi di batteria bassa (lo spegnimento è al 10%: UPower.conf.d)
umask 077
mkdir -p "$DIR/coda" || exit 1

# --- leggo alimentatore e batteria per TIPO (non per nome: ACAD/BAT1 dipendono dal portatile)
online=""; cap=""
for p in /sys/class/power_supply/*; do
  case "$(cat "$p/type" 2>/dev/null)" in
    Mains)   online=$(cat "$p/online" 2>/dev/null) ;;
    Battery) cap=$(cat "$p/capacity" 2>/dev/null) ;;
  esac
done
online="${POWER_FAKE_ONLINE:-$online}"; cap="${POWER_FAKE_CAP:-$cap}"
[[ "$online" =~ ^[01]$ ]] || { logger -t "$TAG" "stato alimentatore illeggibile: '$online'"; exit 1; }
[[ "$cap" =~ ^[0-9]+$ ]] || cap="?"

ora(){ date '+%d/%m %H:%M'; }
accoda(){  # $1 = testo; anche nel syslog, così resta traccia se Telegram non arriva mai
  logger -t "$TAG" "$(printf '%s' "$1" | tr '\n' ' ')"
  printf '%s\n' "$1" > "$DIR/coda/$(date +%s%N).txt"
}

prima=$(cat "$DIR/stato" 2>/dev/null || echo "")
if [ -z "$prima" ]; then
  echo "$online" > "$DIR/stato"            # primo avvio: registro e basta, nessun messaggio
elif [ "$online" != "$prima" ]; then
  echo "$online" > "$DIR/stato"
  if [ "$online" = 0 ]; then
    date +%s > "$DIR/dal"
    accoda "🔌 <b>SIN corriente</b> en krastserver-01 desde las $(ora)
🔋 con batería: ${cap}% (apagado limpio automático al 10%)
⚠️ si se apaga, NO se vuelve a encender solo: habrá que pulsar el botón + ssh krasty-unlock"
  else
    dur="?"
    if [ -r "$DIR/dal" ]; then
      s=$(( $(date +%s) - $(cat "$DIR/dal") )); dur="$((s/3600)) h $(( (s%3600)/60 )) min"
    fi
    accoda "🔌 <b>Corriente RESTABLECIDA</b> en krastserver-01 a las $(ora)
⏱ con batería durante: $dur
🔋 batería: ${cap}%, cargando"
    rm -f "$DIR/dal" "$DIR"/avviso-*
  fi
fi

# --- batteria bassa mentre manca la corrente: un avviso per soglia
if [ "$online" = 0 ] && [ "$cap" != "?" ]; then
  for t in "${SOGLIE[@]}"; do
    if [ "$cap" -le "$t" ] && [ ! -e "$DIR/avviso-$t" ]; then
      touch "$DIR/avviso-$t"
      accoda "🪫 <b>Batería al ${cap}%</b> en krastserver-01 ($(ora)), todavía sin corriente.
Al 10% UPower apaga el servidor de forma limpia.
⚠️ Después del apagado NO se vuelve a encender solo, ni al volver la corriente ni por red
(la BIOS no tiene «Power On AC»; apagado con batería, la tarjeta de red se queda sin corriente: prueba del 27/11).
Habrá que pulsar el botón y desbloquear LUKS (ssh krasty-unlock)."
      break
    fi
  done
fi

# --- svuoto la coda in ordine; al primo invio fallito mi fermo (riprovo tra un minuto).
# Senza rete non ci provo nemmeno: notify-telegram.sh scriverebbe un FAILED al minuto nel suo log.
ls "$DIR"/coda/*.txt >/dev/null 2>&1 || exit 0
[ -n "${POWER_NOTIFY:-}" ] || timeout 5 getent hosts api.telegram.org >/dev/null || exit 0
for f in "$DIR"/coda/*.txt; do
  [ -e "$f" ] || break
  if "$NOTIFY" "$(cat "$f")" >/dev/null 2>&1; then rm -f "$f"; else break; fi
done
exit 0
