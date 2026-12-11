#!/bin/bash
# ES: Pasos 4 y 5 (hechos juntos): instala el bot v2 y su unidad aislada; verifica capacidades, seccomp y lo que el bot ve dentro del aislamiento.
# EN: Steps 4 and 5 (done together): installs bot v2 and its sandboxed unit; checks capabilities, seccomp and what the bot can see inside the sandbox.
# IT: Passi 4 e 5 (fatti insieme): installa il bot v2 e la sua unità isolata; verifica capability, seccomp e cosa vede il bot dentro la sandbox.
# ----------------------------------------------------------------------
# =====================================================================
# krasty-bot - PASSAGGIO 5: installa bot v2 + unit non privilegiata con sandbox
# Da lanciare come root con:  sudo -i ; bash ~krasty/punto1/bot/bot-step5.sh 2>&1 | tee ~krasty/punto1/bot/step5.log
# Ferma il bot vecchio e avvia il nuovo. Rollback pronto in un comando.
# =====================================================================
set -euo pipefail
set +H

TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/bot
BOT=/usr/local/bin/krasty-bot.py
UNIT=/etc/systemd/system/krasty-bot.service
BK=/root/krasty-bot-pre-v2-$TS.tar.gz
RB=/root/krasty-bot-rollback-v2-$TS.sh
SHA_BOT_V1=450922228d9e03ba57d1e36a5396fb24d6927a0c7528b8981ad38093421aedd2

echo "== [0] Controlli preliminari"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
echo "$SHA_BOT_V1  $BOT" | sha256sum -c -
[ -s "$W/krasty-bot.v2.py" ] || { echo "ERRORE: manca $W/krasty-bot.v2.py"; exit 1; }
python3 -I -m py_compile "$W/krasty-bot.v2.py" && echo "compilazione v2 OK"
rm -rf "$W/__pycache__"
[ -s /etc/krasty-bot/bot.env ] || { echo "ERRORE: manca /etc/krasty-bot/bot.env (passaggio 1)"; exit 1; }
getent passwd krasty-bot >/dev/null || { echo "ERRORE: manca utente krasty-bot"; exit 1; }
[ -f /etc/polkit-1/rules.d/50-krasty-bot.rules ] || { echo "ERRORE: manca regola polkit (passaggio 2)"; exit 1; }
echo "OK"

echo "== [1] Backup"
tar czf "$BK" "$UNIT" "$BOT" 2>&1 | grep -v "Removing leading" || true
gzip -t "$BK" && tar tzf "$BK"
chmod 600 "$BK"
echo "Backup: $BK"

echo "== [2] Script di rollback (rimette il bot v1 come root)"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback passaggio 5 (creato $TS)
set -eu
tar xzpf "$BK" -C /
systemctl daemon-reload
systemctl restart krasty-bot
sleep 3
systemctl --no-pager status krasty-bot | head -5
EOF
chmod 700 "$RB"
echo "Rollback: $RB"

echo "== [3] Installo il bot v2"
install -o root -g root -m 755 "$W/krasty-bot.v2.py" "$BOT"
sha256sum "$BOT"

echo "== [4] Scrivo la nuova unit"
cat > "$UNIT" <<'EOF'
# krasty-bot v2 (23/11/2026) - utente non privilegiato + sandbox systemd
# Azioni privilegiate SOLO via unit krasty-backup-*.service autorizzate da polkit
# (/etc/polkit-1/rules.d/50-krasty-bot.rules)
[Unit]
Description=Krasty Telegram Bot krastserver-01 (v2, non privilegiato)
After=network-online.target
Wants=network-online.target
# Se crasha in loop: max 5 avvii in 10 minuti, poi systemd si ferma
StartLimitIntervalSec=600
StartLimitBurst=5

[Service]
Type=simple
User=krasty-bot
Group=krasty-bot
# -I = modalita' isolata: ignora PYTHON* dall'ambiente e la cartella corrente
ExecStart=/usr/bin/python3 -I /usr/local/bin/krasty-bot.py
Restart=on-failure
RestartSec=15

# --- Segreti: systemd copia il file (root 600) in una dir privata del servizio ---
LoadCredential=bot.env:/etc/krasty-bot/bot.env

# --- Niente privilegi, mai ---
NoNewPrivileges=yes
CapabilityBoundingSet=
AmbientCapabilities=
RestrictSUIDSGID=yes

# --- Filesystem: tutto in sola lettura, /home e /root invisibili ---
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
UMask=0077
InaccessiblePaths=-/etc/krasty-bot -/etc/krasty-secrets -/var/backups -/var/www

# --- Kernel e sistema ---
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectClock=yes
ProtectHostname=yes
LockPersonality=yes
RestrictRealtime=yes
RestrictNamespaces=yes
MemoryDenyWriteExecute=yes
RemoveIPC=yes

# --- Rete: solo IPv4/IPv6 (Telegram) e socket UNIX (D-Bus/journal) ---
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6

# --- Syscall: solo quelle di un normale servizio ---
SystemCallArchitectures=native
SystemCallFilter=@system-service
SystemCallFilter=~@privileged @resources
SystemCallErrorNumber=EPERM

[Install]
WantedBy=multi-user.target
EOF
chmod 644 "$UNIT"
systemd-analyze verify "$UNIT" 2>&1 | grep -v "xfs_scrub" || true

echo "== [5] Riavvio: si ferma il v1 (root) e parte il v2 (krasty-bot)"
systemctl daemon-reload
systemctl restart krasty-bot
sleep 6
systemctl --no-pager status krasty-bot | head -12 || true
if ! systemctl is-active --quiet krasty-bot; then
  echo "!! il bot NON e' attivo. Journal:"
  journalctl -u krasty-bot --since "-1min" --no-pager | tail -20
  echo "!! Per tornare al v1:  bash $RB"
  exit 1
fi

echo "== [6] Verifiche"
PID=$(systemctl show krasty-bot -p MainPID --value)
echo "-- processo:"; ps -o user,group,pid,cmd -p "$PID"
echo "-- capability effettive (atteso 0000000000000000):"; grep CapEff /proc/$PID/status
echo "-- NoNewPrivs (atteso 1):"; grep NoNewPrivs /proc/$PID/status
echo "-- seccomp (atteso 2 = filtro attivo):"; grep -E "^Seccomp:" /proc/$PID/status
echo "-- journal dall'avvio:"; journalctl -u krasty-bot --since "-1min" --no-pager -o cat | tail -8
echo "-- token nel journal dall'avvio del v2 (atteso 0):"
journalctl -u krasty-bot --since "-1min" --no-pager | grep -cE "bot[0-9]{8,10}:[A-Za-z0-9_-]{30,}" || true
echo "-- dentro la sandbox: cosa vede il bot? (nsenter nel mount namespace del processo)"
for f in /root/.backup-secrets /etc/krasty-bot/bot.env /var/log/borg-critico.log; do
  if nsenter -t "$PID" -m -S "$(id -u krasty-bot)" -G "$(id -g krasty-bot)" cat "$f" >/dev/null 2>&1; then
    echo "   LEGGIBILE: $f"
  else
    echo "   negato:    $f"
  fi
done
echo "   (atteso: negato, negato, LEGGIBILE)"

echo "== [7] Punteggio sandbox (prima: 9.6 UNSAFE)"
systemd-analyze security krasty-bot --no-pager | tail -1

echo "== FATTO. Ora prova da Telegram: /stato, /help, /backup"
echo "   Rollback se serve:  bash $RB"
