#!/bin/bash
# ES: Instala la rotación de los logs propios y el límite del journal; prueba en seco con logrotate -d antes de aplicar.
# EN: Installs the custom log rotation and the journal limit; dry run with logrotate -d before applying.
# IT: Installa la rotazione dei log propri e il limite del journal; prova a secco con logrotate -d prima di applicare.
# ----------------------------------------------------------------------
# =====================================================================
# logrotate per i log custom + limite al journal
# Da lanciare come root:  sudo -i ; bash ~krasty/punto1/logs/logs-step1.sh 2>&1 | tee ~krasty/punto1/logs/step1.log
# Unico servizio riavviato: systemd-journald (innocuo).
# =====================================================================
set -euo pipefail
set +H

TS=$(date +%Y%m%d-%H%M%S)
LR=/etc/logrotate.d/krasty
JDIR=/etc/systemd/journald.conf.d
JCONF=$JDIR/krasty.conf
RB=/root/logs-rollback-$TS.sh
AIDEREP=/var/log/aide/krasty-update-20261123-171303.log

echo "== [0] Controlli preliminari"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
[ ! -e "$LR" ] && [ ! -e "$JCONF" ] || { echo "ERRORE: $LR o $JCONF esistono gia'"; exit 1; }
grep -rlE "borg-critico|krasty-watchdog|restore-test-cron" /etc/logrotate.d/ && { echo "ERRORE: gia' gestiti da un'altra regola"; exit 1; } || true
journalctl --disk-usage
echo "OK"

echo "== [1] Rollback (sono solo file nuovi: basta toglierli)"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback logrotate/journal (creato $TS)
set -u
rm -f "$LR" "$JCONF"
rmdir "$JDIR" 2>/dev/null || true
systemctl restart systemd-journald
echo "rimossi $LR e $JCONF, journald riavviato con i default"
EOF
chmod 700 "$RB"; echo "Rollback: $RB"

echo "== [2] Regola logrotate per i log custom"
cat > "$LR" <<'EOF'
# 23/11/2026 - log custom di krastserver-01 (vedi krastserver-docs/CLAUDE.md)
# Log lenti: si ruotano a 1 MB (non a calendario). Cosi' la coda letta da /stato del
# bot (borg-critico.log) non si svuota ogni primo del mese.
# Permessi 0644: krasty-bot (non nel gruppo adm) deve poterli leggere.
# Gli script li aprono in append a ogni esecuzione -> 'create' basta, niente copytruncate.
/var/log/borg-critico.log
/var/log/borg-completo.log
/var/log/borg-notify-fail.log
/var/log/restore-test-cron.log
/var/log/krasty-watchdog.log
{
    # /var/log e' scrivibile dal gruppo syslog: logrotate vuole sapere con che identita' lavorare
    su root root
    size 1M
    rotate 6
    compress
    delaycompress
    missingok
    notifempty
    create 0644 root root
}
EOF
chmod 644 "$LR"
echo "-- prova a secco (logrotate -d: dice cosa farebbe, NON fa niente):"
logrotate -d "$LR" 2>&1 | grep -E "considering log|log needs rotating|log does not need|error" | sed 's/^/   /'

echo "== [3] Limite al journal"
mkdir -p "$JDIR"
cat > "$JCONF" <<'EOF'
# 23/11/2026 - tetto esplicito al journal (prima: default 10% del filesystem, max 4G)
[Journal]
SystemMaxUse=1G
MaxRetentionSec=6month
EOF
chmod 644 "$JCONF"
echo "-- configurazione effettiva (tutti i file uniti):"
systemd-analyze cat-config systemd/journald.conf | grep -vE "^#|^$" | sed 's/^/   /'
T0=$(date '+%Y-%m-%d %H:%M:%S')
systemctl restart systemd-journald
sleep 2
systemctl is-active systemd-journald
echo "-- cosa dice journald all'avvio (dimensione e nuovo limite):"
journalctl -u systemd-journald --since "$T0" --no-pager -o cat | grep -iE "journal.*(max|is )" | sed 's/^/   /'

echo "== [4] Comprimo il report AIDE di oggi (30 MB, letto e approvato)"
if [ -f "$AIDEREP" ]; then
  gzip -9 "$AIDEREP" && ls -l "$AIDEREP.gz"
fi

echo "== FATTO. Rollback:  bash $RB"
