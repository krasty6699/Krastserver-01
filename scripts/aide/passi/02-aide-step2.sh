#!/bin/bash
# ES: Paso 2: instala el resumen por Telegram y la aprobación manual de la línea base; elimina el script antiguo que dejaba informes en /tmp.
# EN: Step 2: installs the Telegram summary and the manual baseline approval; removes the old script that left reports in /tmp.
# IT: Passo 2: installa il riassunto Telegram e l'approvazione manuale della baseline; toglie il vecchio script che lasciava report in /tmp.
# ----------------------------------------------------------------------
# =====================================================================
# AIDE - PASSAGGIO 2: riassunto Telegram + via aide-check.sh + approvazione baseline
# Da lanciare come root:  sudo -i ; bash ~krasty/punto1/aide/aide-step2.sh 2>&1 | tee ~krasty/punto1/aide/step2.log
# =====================================================================
set -euo pipefail
set +H

TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/aide
SBIN=/usr/local/sbin
UNIT=/etc/systemd/system/aide-summary.service
DDIR=/etc/systemd/system/dailyaidecheck.service.d
DROPIN=$DDIR/krasty-summary.conf
BK=/root/aide-step2-pre-$TS.tar.gz
RB=/root/aide-step2-rollback-$TS.sh
REPORT=/var/log/aide/krasty-update-20261123-171303.log

echo "== [0] Controlli preliminari"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
for f in aide-accept aide-summary; do bash -n "$W/$f" && echo "sintassi OK: $f"; done
for f in $SBIN/aide-accept $SBIN/aide-summary $UNIT $DROPIN; do [ ! -e "$f" ] || { echo "ERRORE: $f esiste gia'"; exit 1; }; done
[ -r "$REPORT" ] || { echo "ERRORE: manca il report $REPORT"; exit 1; }
if pgrep -x aide >/dev/null; then echo "ERRORE: aide in esecuzione"; exit 1; fi
ls -l /var/lib/aide/aide.db /var/lib/aide/aide.db.new
echo "OK"

echo "== [1] Backup + rollback"
tar czf "$BK" /etc/cron.d/aide-check /usr/local/bin/aide-check.sh 2>&1 | grep -v "Removing leading" || true
gzip -t "$BK" && tar tzf "$BK"; chmod 600 "$BK"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback passaggio 2 AIDE (creato $TS). La baseline approvata si ripristina con
# la copia /var/lib/aide/aide.db.<data> creata da aide-accept.
set -eu
rm -f $SBIN/aide-accept $SBIN/aide-summary $UNIT $DROPIN
rmdir $DDIR 2>/dev/null || true
tar xzpf "$BK" -C /
systemctl daemon-reload
echo "ripristinati aide-check.sh e /etc/cron.d/aide-check; rimossi aide-summary/aide-accept"
EOF
chmod 700 "$RB"
echo "Backup: $BK   Rollback: $RB"

echo "== [2] Installo aide-accept e aide-summary (/usr/local/sbin, solo root)"
install -o root -g root -m 700 "$W/aide-accept"  $SBIN/aide-accept
install -o root -g root -m 700 "$W/aide-summary" $SBIN/aide-summary
ls -l $SBIN/aide-accept $SBIN/aide-summary

echo "== [3] Unit aide-summary + aggancio a dailyaidecheck (OnSuccess/OnFailure)"
cat > "$UNIT" <<'EOF'
# 23/11/2026 - riassunto Telegram del controllo AIDE giornaliero (vedi /usr/local/sbin/aide-summary)
[Unit]
Description=Riassunto Telegram del controllo AIDE giornaliero

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/aide-summary
EOF
mkdir -p "$DDIR"
cat > "$DROPIN" <<'EOF'
# 23/11/2026 - a fine controllo, comunque sia andato, manda il riassunto su Telegram
[Unit]
OnSuccess=aide-summary.service
OnFailure=aide-summary.service
EOF
chmod 644 "$UNIT" "$DROPIN"
systemctl daemon-reload
systemctl show dailyaidecheck.service -p OnSuccess,OnFailure --no-pager

echo "== [4] Tolgo il vecchio aide-check (cron domenicale) e il suo report in /tmp"
rm -v /etc/cron.d/aide-check /usr/local/bin/aide-check.sh
rm -fv /tmp/aide-report.txt

echo "== [5] Prova di aide-summary sul report dell'update di oggi (DRY-RUN: stampa, non invia)"
AIDE_SUMMARY_DRYRUN=1 $SBIN/aide-summary "$REPORT" | head -40
echo "(fine prova)"

echo "== [6] Approvazione della nuova baseline"
$SBIN/aide-accept || echo "(baseline NON approvata: puoi farlo dopo con 'aide-accept')"

echo "== FATTO. Rollback:  bash $RB"
