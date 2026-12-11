#!/bin/bash
# ============================================================
# php-fpm-guardiano.sh v2 (30/11/2026) — guardiano GENERICO di php8.5-fpm
# Perché: il 29/11 18:26 e il 30/11 ~00:11 Nextcloud si è bloccato minuti dopo un restart di
# php-fpm (20 worker in ciclo infinito senza syscall), la seconda volta SENZA sandbox. Sospettato il
# JIT di OPcache (spento il 30/11 00:24), non provato. krasty-watchdog vede solo i servizi SPENTI,
# non quelli accesi ma bloccati: questo guardiano copre quel buco.
# Ogni minuto (php-fpm-guardiano.timer):
#   OK = status.php risponde con Nextcloud vero entro 15 s E nessun worker bloccato
#        (a vuoto in DUE misure a 10 s, CPU alta senza I/O: rilevatore v4 di test-uso-vero.sh)
#   2 controlli falliti DI FILA → diagnosi (perf 3 s sul worker bloccato, /proc, log php-fpm)
#        → restart di php8.5-fpm → verifica → avviso Telegram
#   freno: max 3 restart in un'ora, poi solo avvisi (serve una persona)
#   pausa: se esiste /run/php-fpm-guardiano/pausa non fa niente (lavori in corso)
# Prove: GUARDIANO_DRYRUN=1 (non riavvia, non avvisa)  GUARDIANO_FINTO_GUASTO=1  GUARDIANO_STATO=/dir
#        GUARDIANO_SOLO_DIAG=1 (scrive solo una diagnosi di prova: verifica che perf funzioni)
# ============================================================
set -uo pipefail
export LC_ALL=C

UNIT=php8.5-fpm.service
STATO="${GUARDIANO_STATO:-/run/php-fpm-guardiano}"
DIAGDIR=/var/log/php-fpm-guardiano
LOG=/var/log/php-fpm-guardiano.log
DRY="${GUARDIANO_DRYRUN:-0}"
FINTO="${GUARDIANO_FINTO_GUASTO:-0}"
SOLO_DIAG="${GUARDIANO_SOLO_DIAG:-0}"   # prova: SOLO la diagnosi su un worker sano (niente restart, niente avviso)
NOTIFY="${GUARDIANO_NOTIFY:-/usr/local/bin/notify-telegram.sh}"
MAX_RESTART_ORA=3
H='Host: nextkrasty.xyz'

log() { local m="$*"; [ "$DRY" = 1 ] && m="[DRY-RUN] $m"; echo "$(date -u '+%F %T') $m" | tee -a "$LOG"; logger -t php-fpm-guardiano -- "$m"; }

# --- rilevatore dei worker bloccati (identico a test-uso-vero.sh v4, provato con controlli + e −)
tick() { awk '{print $14+$15}' "/proc/$1/stat" 2>/dev/null || echo 0; }
nio()  { awk '/^sys(cr|cw):/{n+=$2} END{print n+0}' "/proc/$1/io" 2>/dev/null || echo 0; }
cpu_spin() { local p; declare -A a b
  for p in "$@"; do a[$p]=$(tick "$p"); b[$p]=$(nio "$p"); done
  sleep 2
  for p in "$@"; do [ $(( $(tick "$p") - ${a[$p]} )) -gt 100 ] && [ "$(nio "$p")" = "${b[$p]}" ] && echo "$p"; done
  return 0; }
bloccati() { local s1; s1="$(cpu_spin "$@")"; [ -z "$s1" ] && return 0; sleep 8; cpu_spin $s1; }

install -d -m 700 "$STATO"
[ -e "$STATO/pausa" ] && exit 0
systemctl is-active --quiet "$UNIT" || exit 0     # spento/in avvio: se ne occupa systemd/krasty-watchdog

# --- il controllo
MOTIVO=""; B=""
if [ "$SOLO_DIAG" = 1 ]; then
  MOTIVO="PRUEBA del diagnóstico (ningún fallo)"
elif [ "$FINTO" = 1 ]; then
  MOTIVO="fallo FALSO (prueba del guardián)"
else
  BODY="$(curl -sS -H "$H" --max-time 15 http://127.0.0.1:8080/status.php 2>&1 || true)"
  grep -qF '"installed":true,"maintenance":false' <<<"$BODY" || MOTIVO="status.php no responde como Nextcloud: '${BODY:0:120}'"
  mapfile -t W < <(pgrep -u www-data -f '^php-fpm: pool ' || true)
  if [ "${#W[@]}" -gt 0 ]; then
    B="$(bloccati "${W[@]}")"
    [ -z "$B" ] || MOTIVO="${MOTIVO:+$MOTIVO; }workers bloqueados: $(tr '\n' ' ' <<<"$B")"
  fi
fi

[ "$SOLO_DIAG" = 1 ] && { RECENTI=0; DRY=0; }
N="$(cat "$STATO/fallimenti" 2>/dev/null || echo 0)"
[ "$SOLO_DIAG" = 1 ] && N=1
if [ -z "$MOTIVO" ]; then
  [ "$N" = 0 ] || log "controllo di nuovo OK dopo $N fallimento/i"
  echo 0 > "$STATO/fallimenti"; exit 0
fi
N=$((N+1)); echo "$N" > "$STATO/fallimenti"
log "controllo FALLITO ($N/2): $MOTIVO"
[ "$N" -ge 2 ] || exit 0
[ "$SOLO_DIAG" = 1 ] || echo 0 > "$STATO/fallimenti"

# --- freno: quanti restart nell'ultima ora?
ORA="$(date +%s)"
touch "$STATO/restart"
RECENTI="$(awk -v o="$ORA" '$1 > o-3600' "$STATO/restart" | wc -l)"
if [ "$RECENTI" -ge "$MAX_RESTART_ORA" ]; then
  log "già $RECENTI restart nell'ultima ora: NON riavvio, serve una persona"
  [ "$DRY" = 1 ] || "$NOTIFY" "🛑 <b>php-fpm bloqueado otra vez</b> pero ya hubo $RECENTI reinicios en la última hora: el guardián YA NO reinicia.\nMotivo: ${MOTIVO:0:200}\nHace falta intervenir a mano (journalctl -t php-fpm-guardiano)." || true
  exit 0
fi

# --- diagnosi PRIMA del restart (la prova che manca: dove gira il worker?)
TS="$(date +%Y%m%d-%H%M%S)"
DIAG="$DIAGDIR/diag-$TS.txt"
if [ "$DRY" = 1 ]; then
  log "farei: diagnosi in $DIAG, restart di $UNIT, avviso Telegram"
  exit 0
fi
install -d -m 750 "$DIAGDIR"
{
  echo "== $TS — motivo: $MOTIVO"
  echo "== stato di php-fpm"; systemctl show "$UNIT" -p StatusText -p ActiveEnterTimestamp
  echo "== worker"; ps -o pid,stat,etime,pcpu,wchan:20,args -u www-data | grep -E 'PID|php-fpm'
  # il worker bloccato; se il blocco era solo "status.php non risponde", il worker php-fpm con più CPU
  # (NON "il processo www-data con più CPU": anche Apache gira come www-data)
  P="$(head -1 <<<"$B")"
  if [ -z "$P" ]; then
    PIDS="$(pgrep -d, -u www-data -f '^php-fpm: pool ' || true)"
    [ -n "$PIDS" ] && P="$(ps -o pid= --sort=-pcpu -p "$PIDS" | head -1 | tr -d ' ')"
  fi
  if [ -n "$P" ]; then
    echo "== worker $P: thread $(ls /proc/$P/task 2>/dev/null | wc -l), syscall $(cut -d' ' -f1 /proc/$P/syscall 2>/dev/null), wchan $(cat /proc/$P/wchan 2>/dev/null)"
    echo "== perf (3 s) sul worker $P: le funzioni dove passa il tempo"
    timeout 20 perf record -q -o "$DIAGDIR/perf-$TS.data" -p "$P" -- sleep 3 2>&1 | tail -3
    timeout 30 perf report -q -i "$DIAGDIR/perf-$TS.data" --stdio --sort dso,sym 2>&1 | head -40
    rm -f "$DIAGDIR/perf-$TS.data"
  fi
  echo "== /var/log/php8.5-fpm.log (ultime 15 righe)"; tail -15 /var/log/php8.5-fpm.log
  echo "== opcache effettivo"; php-fpm8.5 -i 2>&1 | grep -E '^opcache\.(enable|jit|jit_buffer_size) '
} > "$DIAG" 2>&1
chmod 640 "$DIAG"
ls -1t "$DIAGDIR"/diag-*.txt 2>/dev/null | tail -n +21 | xargs -r rm -f     # tiene le ultime 20 diagnosi

if [ "$SOLO_DIAG" = 1 ]; then echo "diagnosi di prova scritta in $DIAG"; exit 0; fi

# --- restart e verifica
echo "$ORA" >> "$STATO/restart"
systemctl restart "$UNIT"
sleep 5
DOPO="$(curl -sS -H "$H" --max-time 15 http://127.0.0.1:8080/status.php 2>&1 || true)"   # in variabile: niente SIGPIPE
OK="NO"; grep -qF '"installed":true' <<<"$DOPO" && OK="sí"
log "restart fatto ($((RECENTI+1))° nell'ultima ora): $UNIT $(systemctl is-active "$UNIT"), Nextcloud risponde: $OK, diagnosi: $DIAG"
"$NOTIFY" "⚠️ <b>php-fpm estaba bloqueado</b>: reiniciado por el guardián.\nMotivo: ${MOTIVO:0:200}\nNextcloud responde: $OK\nDiagnóstico (perf): $DIAG" || true
exit 0
