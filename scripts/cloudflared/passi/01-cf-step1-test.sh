#!/bin/bash
# ES: Paso 1: prueba el aislamiento en una RÉPLICA temporal del túnel, sin tocar el cloudflared real (ni reinicios ni cambios).
# EN: Step 1: tests the sandbox on a temporary REPLICA of the tunnel, without touching the real cloudflared (no restarts, no changes).
# IT: Passo 1: prova la sandbox su una REPLICA temporanea del tunnel, senza toccare il cloudflared vero (niente riavvii né modifiche).
# ----------------------------------------------------------------------
# =====================================================================
# cloudflared - PASSAGGIO 1: TEST della sandbox con una REPLICA temporanea
# Da lanciare come root con:  sudo -i ; bash ~krasty/punto1/cf/cf-step1-test.sh 2>&1 | tee ~krasty/punto1/cf/step1.log
# Il cloudflared vero NON viene toccato (niente restart, niente modifiche).
# =====================================================================
set -euo pipefail
set +H

W=/home/krasty/punto1/cf
CF=/etc/cloudflared
TUNNEL_ID=TUNNEL_ID
TEST_UNIT=/run/systemd/system/cloudflared-test.service   # /run = sparisce al reboot

echo "== [0] Controlli preliminari"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
[ -s "$W/hardening.conf" ] || { echo "ERRORE: manca $W/hardening.conf"; exit 1; }
[ -r "$CF/$TUNNEL_ID.json" ] || { echo "ERRORE: manca credenziale tunnel"; exit 1; }
systemctl is-active --quiet cloudflared || { echo "ERRORE: cloudflared non attivo, non testo ora"; exit 1; }
[ ! -e "$TEST_UNIT" ] || { echo "ERRORE: $TEST_UNIT esiste gia' (test precedente?)"; exit 1; }
echo "cloudflared attuale: PID $(systemctl show cloudflared -p MainPID --value), attivo"
echo "OK"

echo "== [1] Valido le regole ingress (lettura config, nessun effetto)"
cloudflared tunnel --config $CF/config.yml ingress validate

echo "== [2] Creo la unit di test = unit attuale + drop-in di hardening"
# La unit di test e' costruita dagli STESSI file che useremo davvero:
# [Service] della unit attuale + hardening.conf. Cosi' testiamo esattamente la config finale.
{
  echo "# TEST temporaneo (replica) - creato $(date)"
  echo "[Unit]"
  echo "Description=TEST cloudflared hardened (replica temporanea)"
  sed -n '/^\[Service\]/,/^\[Install\]/p' /etc/systemd/system/cloudflared.service | grep -v '^\[Install\]'
  grep -v '^\[Service\]' "$W/hardening.conf"
} > "$TEST_UNIT"
echo "--- unit di test:"; cat "$TEST_UNIT"
systemctl daemon-reload

echo "== [3] Avvio la replica di test (il tunnel vero continua a servire)"
T0=$(date '+%Y-%m-%d %H:%M:%S')
if ! systemctl start cloudflared-test; then
  echo "!! la replica di test NON e' partita. Journal:"
  journalctl -u cloudflared-test --since "$T0" --no-pager -o cat | tail -25
  rm -f "$TEST_UNIT"; systemctl daemon-reload; systemctl reset-failed cloudflared-test 2>/dev/null || true
  echo "Test FALLITO, nessun impatto sul tunnel vero."; exit 1
fi
sleep 15

echo "== [4] Verifiche sulla replica"
PID=$(systemctl show cloudflared-test -p MainPID --value)
echo "-- utente dinamico:"; ps -o user,uid,pid,cmd -p "$PID" | cut -c1-160
echo "-- CapEff (atteso 0000000000000000):"; grep CapEff /proc/$PID/status
echo "-- NoNewPrivs (atteso 1):"; grep NoNewPrivs /proc/$PID/status
echo "-- Seccomp (atteso 2):"; grep -E '^Seccomp:' /proc/$PID/status
echo "-- connessioni registrate verso Cloudflare (atteso 4):"
N=$(journalctl -u cloudflared-test --since "$T0" --no-pager -o cat | grep -c "Registered tunnel connection" || true)
echo "   $N"
echo "-- avvisi/errori della replica:"
journalctl -u cloudflared-test --since "$T0" --no-pager -o cat | grep -E " (WRN|ERR) " | head -15 || true
echo "-- dentro la sandbox: cosa vede? (atteso: negato, negato, negato, LEGGIBILE)"
for f in $CF/$TUNNEL_ID.json $CF/cert.pem /root/.backup-secrets $CF/config.yml; do
  if nsenter -t "$PID" -m -S "$(stat -c %u /proc/$PID)" -G "$(stat -c %g /proc/$PID)" cat "$f" >/dev/null 2>&1; then
    echo "   LEGGIBILE: $f"; else echo "   negato:    $f"; fi
done
echo "-- punteggio sandbox (attuale: 9.6 UNSAFE):"
systemd-analyze security cloudflared-test --no-pager | tail -1

echo "== [5] Fermo e cancello la replica di test"
systemctl stop cloudflared-test
rm -f "$TEST_UNIT"; systemctl daemon-reload; systemctl reset-failed cloudflared-test 2>/dev/null || true
echo "-- il cloudflared vero e' ancora li', mai toccato:"
systemctl show cloudflared -p MainPID,ActiveState,NRestarts --no-pager

if [ "$N" -ge 1 ]; then echo "== ESITO: TEST OK ($N connessioni registrate)"; else echo "== ESITO: TEST FALLITO (0 connessioni)"; fi
