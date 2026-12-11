#!/bin/bash
# ES: Paso 3, sin reiniciar cloudflared: parada más rápida (TimeoutStopSec), watchdog que ignora los estados de transición, y borrado seguro de cert.pem.
# EN: Step 3, without restarting cloudflared: faster stop (TimeoutStopSec), a watchdog that ignores transition states, and secure deletion of cert.pem.
# IT: Passo 3, senza riavviare cloudflared: arresto più rapido (TimeoutStopSec), watchdog che ignora gli stati di transizione, e cancellazione sicura di cert.pem.
# ----------------------------------------------------------------------
# =====================================================================
# cloudflared - PASSAGGIO 3 (NESSUN restart di cloudflared):
#   a) TimeoutStopSec=40s nel drop-in (vale dal prossimo riavvio)
#   b) watchdog v2.1: ignora gli stati di transizione
#   c) rimozione di cert.pem dal server (dopo che l'hai salvato altrove)
# Da lanciare come root:  sudo -i ; bash ~krasty/punto1/cf/cf-step3.sh 2>&1 | tee ~krasty/punto1/cf/step3.log
# =====================================================================
set -euo pipefail
set +H

TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/cf
DROPIN=/etc/systemd/system/cloudflared.service.d/hardening.conf
WD=/usr/local/bin/krasty-watchdog.sh
CERT=/etc/cloudflared/cert.pem
BK=/root/cf-step3-pre-$TS.tar.gz
RB=/root/cf-step3-rollback-$TS.sh
SHA_WD_ORIG=60dbf00a0bc4a654af86772a61c692ed45078271fdfaf50c5920b4fe3caae458

echo "== [0] Controlli preliminari"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
echo "$SHA_WD_ORIG  $WD" | sha256sum -c -
cmp -s "$W/hardening.conf" "$DROPIN" && echo "drop-in installato = copia di lavoro: OK" \
  || { echo "ERRORE: $DROPIN diverso dalla copia in $W"; exit 1; }
grep -q '^TimeoutStopSec=' "$DROPIN" && { echo "ERRORE: TimeoutStopSec gia' presente"; exit 1; }
bash -n "$W/watchdog.new.sh" && echo "sintassi watchdog v2.1 OK"
CFPID=$(systemctl show cloudflared -p MainPID --value)
echo "cloudflared PID $CFPID (deve restare lo stesso fino alla fine)"
echo "OK"

echo "== [1] Backup (watchdog + drop-in; cert.pem NO: lo scopo e' toglierlo dal server)"
tar czf "$BK" "$WD" "$DROPIN" 2>&1 | grep -v "Removing leading" || true
gzip -t "$BK" && tar tzf "$BK"; chmod 600 "$BK"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback passaggio 3 cloudflared (creato $TS). Nessun restart di cloudflared.
set -eu
tar xzpf "$BK" -C /
systemctl daemon-reload
echo "ripristinati watchdog e drop-in. cert.pem: rimetterlo dalla copia nel password manager (root:root 600)."
EOF
chmod 700 "$RB"
echo "Backup: $BK   Rollback: $RB"

echo "== [a] TimeoutStopSec=40s nel drop-in"
cat >> "$DROPIN" <<'EOF'

# --- Arresto: grace period di cloudflared 30 s + margine. Se resta appeso, SIGKILL dopo 40 s
#     (prima: default 90 s -> ~90 s di downtime al restart del 23/11 16:48) ---
TimeoutStopSec=40s
EOF
cp "$DROPIN" "$W/hardening.conf"
systemctl daemon-reload
echo "TimeoutStopUSec ora: $(systemctl show cloudflared -p TimeoutStopUSec --value)  (atteso 40s)"
[ "$(systemctl show cloudflared -p MainPID --value)" = "$CFPID" ] && echo "cloudflared NON riavviato: OK"

echo "== [b] Watchdog v2.1"
install -o root -g root -m 755 "$W/watchdog.new.sh" "$WD"
bash -n "$WD" && echo "installato, sintassi OK"
T=$(mktemp -d)
wdtest() {  # wdtest <titolo> [FAKE_STATE]
  echo "-- test: $1"
  rm -rf "$T/state"
  env WATCHDOG_DRYRUN=1 WATCHDOG_STATE="$T/state" WATCHDOG_LOCK="$T/lock" \
      WATCHDOG_NOTIFY=/bin/true WATCHDOG_URL=http://127.0.0.1:8080/portfolio/ \
      ${2:+WATCHDOG_FAKE_STATE=$2} bash "$WD" | sed 's/^/   /'
  echo "   (fine)"
}
wdtest "tutto sano: atteso NESSUN output"
wdtest "deactivating: attese 3 righe 'transizione', NESSUN riavvio" deactivating
wdtest "failed: attesi 3 'riavvio ... (dry-run: NON eseguito)'"     failed
rm -rf "$T"
[ "$(systemctl show cloudflared -p MainPID --value)" = "$CFPID" ] && echo "cloudflared NON riavviato: OK"

echo "== [c] cert.pem"
if [ ! -e "$CERT" ]; then
  echo "cert.pem gia' assente, niente da fare"
else
  echo "   $(stat -c '%n  %U:%G %a  %s byte' "$CERT")"
  echo "   sha256: $(sha256sum "$CERT" | cut -d' ' -f1)"
  echo "   (annota lo sha256 accanto alla copia: servira' a verificarla in futuro)"
  read -rp "   Hai salvato il contenuto di cert.pem nel password manager/USB? Scrivi SI per rimuoverlo: " OKCERT
  if [ "$OKCERT" = "SI" ]; then
    shred -u "$CERT"
    [ ! -e "$CERT" ] && echo "   cert.pem rimosso (shred)"
    cloudflared tunnel --config /etc/cloudflared/config.yml ingress validate >/dev/null && echo "   config ancora valida senza cert.pem: OK"
  else
    echo "   cert.pem LASCIATO al suo posto (risposta: '$OKCERT')"
  fi
fi

echo "== Stato finale"
systemctl show cloudflared -p ActiveState,MainPID,NRestarts --no-pager
[ "$(systemctl show cloudflared -p MainPID --value)" = "$CFPID" ] && echo "cloudflared mai riavviato in questo passaggio: OK"
echo "== FATTO. Rollback:  bash $RB"
