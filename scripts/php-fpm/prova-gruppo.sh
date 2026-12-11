#!/bin/bash
# ============================================================
# prova-gruppo.sh — bisezione della sandbox di php8.5-fpm (29/11/2026 notte)
# Il drop-in completo dello strato 1 ha bloccato Nextcloud (29/11 18:26: 20 worker in ciclo
# infinito senza syscall). Questo script applica UN SOLO gruppo di protezioni come SONDA:
#   drop-in temporaneo → restart → test-uso-vero.sh 4 volte a 20 s di distanza
#   → SEMPRE: drop-in tolto e restart (si torna alla base, passi o non passi)
# Così si trova quale protezione rompe PHP, con il danno massimo di un paio di minuti.
#
#   Uso (sudo -i):  bash ~krasty/punto1/php-fpm/prova-gruppo.sh G0|G1|G2|G3|G4|G5|<riga singola>   (G0 = controllo senza protezioni)
#   sempre con  2>&1 | tee ~krasty/punto1/php-fpm/prova-<gruppo>.log
#   Si può anche provare una sola riga, es.: ... prova-gruppo.sh 'PrivateDevices=yes'
# ============================================================
set -uo pipefail
export LC_ALL=C

G="${1:-}"
UNIT=php8.5-fpm.service
DIR=/etc/systemd/system/php8.5-fpm.service.d
DROPIN=$DIR/10-krasty-prova.conf
TEST=/home/krasty/punto1/php-fpm/test-uso-vero.sh
TEST_SHA=165c92fe7379e4e7ade359a696763ff2d6b80d492835a33abfd736fdb0b81e3b
GIRI="${GIRI:-4}"; PAUSA=20     # GIRI=6 bash prova-gruppo.sh ... per prove più lunghe

case "$G" in
  G0) RIGHE='# GRUPPO DI CONTROLLO (placebo): nessuna protezione, stesso riavvio e stessi giri' ;;
  G1) RIGHE='NoNewPrivileges=yes
LockPersonality=yes
RestrictRealtime=yes
RestrictSUIDSGID=yes
ProtectHostname=yes
ProtectClock=yes' ;;
  G2) RIGHE='ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
RestrictNamespaces=yes' ;;
  G3) RIGHE='PrivateDevices=yes' ;;
  G4) RIGHE='SystemCallArchitectures=native
SystemCallFilter=@system-service
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK' ;;
  G5) RIGHE='CapabilityBoundingSet=CAP_SETUID CAP_SETGID CAP_CHOWN CAP_KILL CAP_DAC_OVERRIDE' ;;
  TUTTO) RIGHE='# lo strato 1 COMPLETO, identico al drop-in che ha bloccato Nextcloud il 29/11 alle 18:26
NoNewPrivileges=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectClock=yes
ProtectHostname=yes
RestrictNamespaces=yes
RestrictRealtime=yes
RestrictSUIDSGID=yes
LockPersonality=yes
SystemCallArchitectures=native
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK
SystemCallFilter=@system-service
CapabilityBoundingSet=CAP_SETUID CAP_SETGID CAP_CHOWN CAP_KILL CAP_DAC_OVERRIDE' ;;
  *=*) RIGHE="$G"; G="riga" ;;
  *) echo "uso: $0 G0|G1|G2|G3|G4|G5|TUTTO|'Opzione=valore'"; exit 1 ;;
esac

echo "prova-gruppo.sh — $G — $(date -u '+%F %T') UTC"
echo "$RIGHE" | sed 's/^/     /'
[ "$(id -u)" -eq 0 ] && [ "$HOME" = /root ] || { echo "serve sudo -i"; exit 1; }
[ ! -e "$DIR" ] || { echo "ERRORE: $DIR esiste già (drop-in rimasto?): mi fermo"; ls -la "$DIR"; exit 1; }
[ -z "$(systemctl show "$UNIT" -p DropInPaths --value)" ] || { echo "ERRORE: l'unità ha già drop-in"; exit 1; }
[ "$(sha256sum "$TEST" | cut -c1-64)" = "$TEST_SHA" ] || { echo "ERRORE: test-uso-vero.sh non è quello atteso (sha)"; exit 1; }
systemctl is-active --quiet "$UNIT" || { echo "ERRORE: $UNIT non attivo"; exit 1; }

# verifica sintassi del drop-in su una copia (systemd IGNORA in silenzio le opzioni scritte male)
T="$(mktemp -d)"
cp /usr/lib/systemd/system/$UNIT "$T/$UNIT"; mkdir "$T/$UNIT.d"; printf '[Service]\n%s\n' "$RIGHE" > "$T/$UNIT.d/10.conf"
VER="$(SYSTEMD_UNIT_PATH="$T:" systemd-analyze verify "$T/$UNIT" 2>&1 || true)"; rm -rf "$T"
if grep -qiE 'unknown|invalid|failed to parse' <<<"$VER"; then echo "$VER"; echo "ERRORE: opzione non valida"; exit 1; fi
echo "  [OK]  sintassi del drop-in verificata"

torna_alla_base() {
  rm -f "$DROPIN"; rmdir "$DIR" 2>/dev/null || true
  systemctl daemon-reload
  systemctl restart "$UNIT"; sleep 3
  if systemctl is-active --quiet "$UNIT" && [ -z "$(systemctl show "$UNIT" -p DropInPaths --value)" ]; then
    echo "  [OK]  tornato alla base: drop-in tolto, $UNIT attivo"
  else
    echo "  [!!!] ATTENZIONE: ritorno alla base NON verificato — controllare subito $UNIT"
  fi
}
trap torna_alla_base EXIT     # qualunque cosa succeda (anche Ctrl-C), si torna alla base

install -d -m 755 "$DIR"
printf '# SONDA TEMPORANEA di prova-gruppo.sh (%s) — viene tolta alla fine\n[Service]\n%s\n' "$G" "$RIGHE" > "$DROPIN"
INIZIO_J="$(date '+%F %T')"
systemctl daemon-reload
if ! systemctl restart "$UNIT"; then
  echo "  [FALLITO] php-fpm NON parte con questo gruppo:"
  journalctl -u "$UNIT" --since "$INIZIO_J" --no-pager | grep -E 'ERROR|WARNING|denied' | sed 's/^/     /'
  echo "RISULTATO $G: NON PARTE"; exit 1
fi
sleep 3
echo "  [OK]  php-fpm partito col gruppo $G; esposizione: $(systemd-analyze security "$UNIT" --no-pager | tail -1 | sed 's/.*: //')"

GIROLOG="$(mktemp /root/prova-giro.XXXXXX)"   # niente nomi fissi in /tmp per uno script root
ESITO=0
for i in $(seq 1 $GIRI); do
  echo; echo "-------- giro $i di $GIRI --------"
  if bash "$TEST" > "$GIROLOG" 2>&1; then
    echo "  [OK]  test di uso vero: TUTTO OK"
  else
    ESITO=1; echo "  [FALLITO] test di uso vero:"; grep -E 'FALLITO|RISULTATO' "$GIROLOG" | sed 's/^/     /'
    break
  fi
  [ "$i" -lt "$GIRI" ] && sleep "$PAUSA"
done
rm -f "$GIROLOG"
JE="$(journalctl -u "$UNIT" --since "$INIZIO_J" --no-pager | grep -E 'ERROR|WARNING|denied' || true)"
[ -z "$JE" ] || { echo "  journal di php-fpm:"; echo "$JE" | sed 's/^/     /'; }

echo
if [ "$ESITO" = 0 ]; then echo "RISULTATO $G: PASSA ($GIRI giri di uso vero in $(( (GIRI-1)*PAUSA ))+ s)"; else echo "RISULTATO $G: ROMPE NEXTCLOUD"; fi
# il trap riporta alla base
exit $ESITO
