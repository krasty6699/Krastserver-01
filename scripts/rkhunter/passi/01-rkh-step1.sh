#!/bin/bash
# ES: rkhunter con los hashes de dpkg y el nuevo script de aviso, con medición antes/después (dos controles completos).
# EN: rkhunter with dpkg hashes and the new alert script, with a before/after measurement (two full checks).
# IT: rkhunter con gli hash di dpkg e il nuovo script di avviso, con misura prima/dopo (due controlli completi).
# ----------------------------------------------------------------------
# =====================================================================
# rkhunter: PKGMGR=DPKG + nuovo rkhunter-check.sh (prima/dopo)
# Da lanciare come root:  sudo -i ; bash ~krasty/punto1/rkh/rkh-step1.sh 2>&1 | tee ~krasty/punto1/rkh/step1.log
# Durata ~8 minuti (due controlli completi). Nessun servizio toccato.
# =====================================================================
set -euo pipefail
set +H

TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/rkh
LOCAL=/etc/rkhunter.conf.local
SCRIPT=/usr/local/bin/rkhunter-check.sh
CRONF=/etc/cron.d/rkhunter-check
BK=/root/rkhunter-pre-pkgmgr-$TS.tar.gz
RB=/root/rkhunter-rollback-pkgmgr-$TS.sh

echo "== [0] Controlli preliminari"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
bash -n "$W/rkhunter-check.sh" && echo "sintassi nuovo script OK"
grep -q '^PKGMGR=' $LOCAL /etc/rkhunter.conf && { echo "ERRORE: PKGMGR gia' impostato"; grep -n '^PKGMGR=' $LOCAL /etc/rkhunter.conf; exit 1; }
if pgrep -x rkhunter >/dev/null; then echo "ERRORE: rkhunter gia' in esecuzione"; exit 1; fi
echo "OK"

echo "== [1] Backup (config locale, script, cron, database proprieta')"
tar czf "$BK" $LOCAL $SCRIPT $CRONF /var/lib/rkhunter/db/rkhunter.dat 2>&1 | grep -v "Removing leading" || true
gzip -t "$BK" && tar tzf "$BK"; chmod 600 "$BK"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback rkhunter PKGMGR (creato $TS)
set -eu
tar xzpf "$BK" -C /
echo "ripristinati rkhunter.conf.local, rkhunter-check.sh, cron e rkhunter.dat"
EOF
chmod 700 "$RB"
echo "Backup: $BK   Rollback: $RB"

echo "== [2] Controllo PRIMA (config attuale): attesi falsi allarmi dall'apt upgrade di oggi"
rkhunter --cronjob --report-warnings-only 2>&1 | grep -v '^[[:space:]]*$' | head -40 || true
echo "   (fine controllo prima)"

echo "== [3] PKGMGR=DPKG + verifica config + nuovo database"
cat >> $LOCAL <<'EOF'
# 23/11/2026: per i file dei pacchetti usa gli hash registrati da dpkg (niente falsi
# allarmi dopo apt upgrade; le modifiche fatte FUORI da apt restano visibili)
PKGMGR=DPKG
EOF
cat $LOCAL
rkhunter -C && echo "config OK (rkhunter -C)"
rkhunter --propupd --nocolors 2>&1 | tail -3

echo "== [4] Installo rkhunter-check.sh v2"
install -o root -g root -m 755 "$W/rkhunter-check.sh" $SCRIPT
rm -fv /tmp/rkhunter-report.txt
echo "cron (invariato): $(cat $CRONF)"

echo "== [5] Controllo DOPO con il nuovo script (ti arriva il messaggio Telegram)"
$SCRIPT
echo "   esito nel log:"
grep -A11 "System checks summary" /var/log/rkhunter.log | sed -E "s/^\[[0-9:]+\] //" | grep -E "checked|Suspect|Possible"
echo "   righe Warning nel log: $(grep -c "Warning:" /var/log/rkhunter.log || true)"
ls -l /tmp/rkhunter* 2>/dev/null || echo "   nessun file rkhunter in /tmp: OK"

echo "== FATTO. Rollback:  bash $RB"
