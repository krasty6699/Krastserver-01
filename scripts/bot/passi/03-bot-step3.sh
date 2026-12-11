#!/bin/bash
# ES: Paso 3: bloqueo compartido (flock) entre las dos copias y encendido del enchufe dentro del bloqueo; prueba simulada del bloqueo.
# EN: Step 3: shared lock (flock) between the two backups and plug power-on inside the lock; simulated lock test.
# IT: Passo 3: lock condiviso (flock) tra i due backup e accensione della presa dentro il lock; test simulato del lock.
# ----------------------------------------------------------------------
# =====================================================================
# krasty-bot - PASSAGGIO 3: lock condiviso + accensione P110 negli script di backup
# Da lanciare come root con:  sudo -i ; bash ~krasty/punto1/bot/bot-step3.sh 2>&1 | tee ~krasty/punto1/bot/step3.log
# NON avvia nessun backup.
# =====================================================================
set -euo pipefail
set +H

TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/bot
BIN=/usr/local/bin
UDIR=/etc/systemd/system
BK=/root/backup-script-pre-lock-$TS.tar.gz
RB=/root/backup-script-rollback-lock-$TS.sh
SHA_CRIT_ORIG=0c91ec686f8f6a28f25732a596c3bb695084339feec2871c1753019d4acfd121
SHA_COMP_ORIG=db9c1c1576d39a99a56d14cdfb1c33cca088f775bb7a1ac1343c31c2dccea0df

echo "== [0] Controlli preliminari"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
if pgrep -f "backup-(critico|completo)\.sh" >/dev/null || pgrep -x borg >/dev/null; then
  echo "ERRORE: c'e' un backup/borg in esecuzione, riprova dopo"; exit 1
fi
echo "$SHA_CRIT_ORIG  $BIN/backup-critico.sh"  | sha256sum -c -
echo "$SHA_COMP_ORIG  $BIN/backup-completo.sh" | sha256sum -c -
for f in critico.new.sh completo.new.sh; do
  [ -s "$W/$f" ] || { echo "ERRORE: manca $W/$f"; exit 1; }
  bash -n "$W/$f" && echo "sintassi OK: $f"
done
grep -q '^ExecStartPre=/usr/bin/python3 /usr/local/bin/tapo-on.py$' $UDIR/krasty-backup-critico.service
grep -q '^ExecStartPre=/usr/bin/python3 /usr/local/bin/tapo-on.py$' $UDIR/krasty-backup-completo.service
[ ! -e /run/krasty-backup.lock ] || echo "nota: /run/krasty-backup.lock esiste gia' (innocuo)"
echo "OK"

echo "== [1] Backup (regola M/12)"
tar czf "$BK" $BIN/backup-critico.sh $BIN/backup-completo.sh \
    $UDIR/krasty-backup-critico.service $UDIR/krasty-backup-completo.service 2>&1 | grep -v "Removing leading" || true
gzip -t "$BK" && tar tzf "$BK"
chmod 600 "$BK"
echo "Backup: $BK"

echo "== [2] Script di rollback"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback passaggio 3 (creato $TS): rimette script e unit com'erano
set -eu
tar xzpf "$BK" -C /
systemctl daemon-reload
echo "ripristinati:"; tar tzf "$BK"
EOF
chmod 700 "$RB"
echo "Rollback: $RB"

echo "== [3] Installo i nuovi script (stessi permessi di prima)"
install -o root -g root -m 755 "$W/critico.new.sh"  $BIN/backup-critico.sh
install -o root -g root -m 750 "$W/completo.new.sh" $BIN/backup-completo.sh
ls -l $BIN/backup-critico.sh $BIN/backup-completo.sh
bash -n $BIN/backup-critico.sh && bash -n $BIN/backup-completo.sh && echo "sintassi installati OK"
grep -c "LOCK_FILE=\"/run/krasty-backup.lock\"" $BIN/backup-critico.sh $BIN/backup-completo.sh

echo "== [4] Tolgo ExecStartPre=tapo-on dalle unit (ora lo fa lo script, dentro il lock)"
for k in critico completo; do
  sed -i '/^# Accende il box USB/d; /^ExecStartPre=\/usr\/bin\/python3 \/usr\/local\/bin\/tapo-on.py$/d' $UDIR/krasty-backup-$k.service
  grep -q ExecStartPre $UDIR/krasty-backup-$k.service && echo "!! ExecStartPre ancora presente in $k" || echo "OK $k: ExecStartPre rimosso"
done
systemctl daemon-reload
systemctl cat krasty-backup-critico.service | sed -n '/\[Service\]/,$p'

echo "== [5] Test del meccanismo di lock (senza lanciare backup)"
LOCK=/run/krasty-backup.lock
flock "$LOCK" sleep 8 &          # simulo un backup che tiene il lock per 8 s
sleep 1
if flock -n "$LOCK" true; then echo "  !! PROBLEMA: lock preso mentre era occupato"
else echo "  OK: secondo processo respinto mentre il lock e' occupato (flock -n)"; fi
t0=$(date +%s); flock -w 15 "$LOCK" true; t1=$(date +%s)
echo "  OK: secondo processo ha atteso $((t1-t0)) s e poi ha preso il lock (flock -w)"
wait
ls -l "$LOCK"

echo "== FATTO. Nessun backup avviato. Prossimo cron: critico 03:00."
