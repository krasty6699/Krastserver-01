#!/bin/bash
# ES: Corrige un efecto secundario: al purgar postfix, apt instaló otro servidor de correo. Ahora la simulación se rechaza si contiene CUALQUIER "Inst".
# EN: Fixes a side effect: purging postfix made apt install another mail server. Now the simulation is rejected if it contains ANY "Inst".
# IT: Corregge un effetto collaterale: togliendo postfix, apt aveva installato un altro server di posta. Ora la simulazione è rifiutata se contiene QUALSIASI "Inst".
# ----------------------------------------------------------------------
# togli-mta.sh — corregge un effetto collaterale di pulizia-residui.sh (24/11/2026)
# Il purge di postfix ha fatto installare courier-mta (+ 12 dipendenze) perché bsd-mailx
# DIPENDE da "default-mta | mail-transport-agent". Courier è partito in ascolto su *:25/465/587
# (bloccato da UFW, ma è un servizio inutile). Nessuno usa "mail": smartd -> Telegram
# (-m <nomailer> -M exec), mdadm senza array, nessuno script usa mail/sendmail.
# ERRORE del controllo precedente: leggeva solo le righe "Purg" della simulazione, non "Inst".
# Qui la simulazione deve contenere SOLO Purg/Remv dei pacchetti attesi: qualsiasi "Inst" -> stop.
# Uso (sudo -i): bash togli-mta.sh (dry-run) | bash togli-mta.sh --apply
set -uo pipefail
MODE=dry; [ "${1:-}" = "--apply" ] && MODE=apply
TS=$(date +%Y%m%d-%H%M%S); LOG=/root/togli-mta-apt-$TS.log
PURGE=(bsd-mailx courier-mta courier-base courier-authdaemon courier-authlib courier-authlib-userdb)
# dipendenze installate automaticamente insieme a courier alle 15:56 (history.log)
AUTODEP="libnet-cidr-perl libcourier-unicode10 expect tcl-expect gnutls-bin libunbound8 libgnutls-dane0t64 libevent-2.1-7t64"
say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; exit 1; }

say "=== togli-mta.sh  modalità: $MODE ==="
[ "$(id -u)" -eq 0 ] && [ "$(hostname)" = krastserver-01 ] || die "serve root su krastserver-01"
fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 && die "apt/dpkg occupato"
echo "   porte di posta in ascolto ORA:"; ss -tlnH | grep -E ':(25|465|587|143|993|110|995)\b' | sed 's/^/      /' || echo "      nessuna"
echo "   unità courier:"; systemctl list-units --all --no-legend 'courier*' | sed 's/^/      /'

check_sim() {  # $1 = descrizione, $2 = elenco ammesso, resto = comando di simulazione
  local what="$1" allowed=" $2 "; shift 2
  local sim; sim=$("$@" 2>&1 | grep -E '^(Inst|Purg|Remv|Conf)' | grep -v '^Conf')
  echo "   simulazione $what:"; echo "$sim" | sed 's/^/      /'
  echo "$sim" | grep -q '^Inst' && die "la simulazione $what INSTALLEREBBE qualcosa: mi fermo"
  local p; for p in $(echo "$sim" | awk '{print $2}'); do
    case "$allowed" in *" ${p%%:*} "*) ;; *) die "la simulazione $what toglierebbe anche '$p' (non previsto)";; esac
  done
  return 0
}
check_sim "purge" "${PURGE[*]}" apt-get -s purge "${PURGE[@]}"

if [ "$MODE" = dry ]; then
  echo "   autoremove DOPO il purge (non simulabile ora con precisione): ammessi solo -> $AUTODEP"
  say "DRY-RUN: farei apt-get purge ${PURGE[*]} ; poi autoremove SOLO se la sua simulazione contiene esclusivamente le dipendenze di courier"
  say "Nessuna modifica. Per applicare: --apply"; exit 0
fi

DEBIAN_FRONTEND=noninteractive apt-get purge -y "${PURGE[@]}" </dev/null > "$LOG" 2>&1 && say "purge OK (log $LOG)" || die "purge fallito: vedi $LOG"
if check_sim "autoremove" "$AUTODEP" apt-get -s autoremove; then
  DEBIAN_FRONTEND=noninteractive apt-get autoremove -y </dev/null >> "$LOG" 2>&1 && say "autoremove OK"
fi

say "=== Verifiche"
ss -tlnH | grep -E ':(25|465|587|143|993|110|995)\b' && say "!! ci sono ancora porte di posta in ascolto" || say "nessuna porta di posta in ascolto: OK"
echo "   pacchetti MTA rimasti: $(dpkg -l | awk '/^ii/ && $2 ~ /^(courier|postfix|exim4|sendmail|nullmailer|msmtp-mta|dma|bsd-mailx)/ {print $2}' | tr '\n' ' ')"
say "unità fallite: $(systemctl --failed --no-legend | wc -l)"
say "=== FATTO. (Per rimettere il comando mail servirebbe un MTA: non farlo senza un motivo.)"
