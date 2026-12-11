#!/bin/bash
# ES: Control semanal de integridad de los paquetes (dpkg --verify) con resumen por Telegram, y carpeta temporal privada por usuario
# ES: (libpam-tmpdir) con interruptor de 10 min. Detecta las sesiones a través del túnel con loginctl.
# EN: Weekly package integrity check (dpkg --verify) with a Telegram summary, and a private temporary folder per user
# EN: (libpam-tmpdir) with a 10-minute switch. Detects sessions through the tunnel with loginctl.
# IT: Controllo settimanale dell'integrità dei pacchetti (dpkg --verify) con riassunto Telegram, e cartella temporanea privata per utente
# IT: (libpam-tmpdir) con interruttore di 10 min. Riconosce le sessioni via tunnel con loginctl.
# ----------------------------------------------------------------------
# =====================================================================
# Punto 5 dell'audit (24/11/2026)
# Da lanciare come root:  sudo -i ; bash ~krasty/punto1/audit/punto5.sh 2>&1 | tee ~krasty/punto1/audit/punto5.log
#  A) controllo settimanale di integrita' dei pacchetti (dpkg --verify) con riassunto Telegram
#     + Lynis informato (skip-test PKGS-7370 motivato: debsums sarebbe un doppione)
#  B) libpam-tmpdir: cartella temporanea privata per ogni utente.
#     Tocca PAM (il login) -> INTERRUTTORE: rollback automatico tra 10 minuti se non fermato
#     dopo che Claude ha verificato un NUOVO login SSH da KrasDebi.
# =====================================================================
set -euo pipefail
set +H
export DEBIAN_FRONTEND=noninteractive

TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/audit
BK=/root/punto5-pre-$TS.tar.gz
RB=/root/punto5-rollback-$TS.sh
RB_PAM=/root/punto5-rollback-pam-$TS.sh
PRF=/etc/lynis/custom.prf

echo "== [0] Controlli"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
[ "$(hostname)" = "krastserver-01" ] || { echo "ERRORE: va lanciato sul server"; exit 1; }
# Da dove arrivano le sessioni di krasty? (who -m non funziona su Ubuntu 26.04: uso loginctl)
echo "sessioni di krasty (RemoteHost):"
LOOP=0
for s in $(loginctl list-sessions --no-legend | awk '$3=="krasty"{print $1}'); do
  rh=$(loginctl show-session "$s" -p RemoteHost --value); echo "   sessione $s da ${rh:-locale}"
  case "$rh" in 127.*|::1) LOOP=1;; esac
done
[ "$LOOP" -eq 0 ] || { echo "ERRORE: c'e' una sessione via tunnel (127.0.0.1): lavora dalla LAN"; exit 1; }
[ -s "$W/pkg-verify-check.sh" ] && bash -n "$W/pkg-verify-check.sh" && echo "sintassi pkg-verify-check OK"
if pgrep -x apt-get >/dev/null || pgrep -x dpkg >/dev/null; then echo "ERRORE: apt/dpkg in esecuzione"; exit 1; fi
echo "OK"

echo "== [1] Backup + rollback"
tar czf "$BK" /etc/pam.d $( [ -f "$PRF" ] && echo "$PRF" ) 2>&1 | grep -v "Removing leading" || true
gzip -t "$BK" && echo "   backup: $BK"; chmod 600 "$BK"
cat > "$RB_PAM" <<EOF
#!/bin/bash
# Rollback SOLO di libpam-tmpdir (creato $TS) - usato anche dal timer automatico
pam-auth-update --package --remove tmpdir 2>/dev/null
DEBIAN_FRONTEND=noninteractive apt-get purge -y libpam-tmpdir </dev/null
logger -t krasty-pam-rollback "rollback libpam-tmpdir eseguito"
echo "rollback libpam-tmpdir eseguito"
EOF
cat > "$RB" <<EOF
#!/bin/bash
# Rollback completo punto 5 (creato $TS)
set -u
bash "$RB_PAM"
rm -f /etc/cron.d/pkg-verify-check /usr/local/bin/pkg-verify-check.sh
tar xzpf "$BK" -C / $( [ -f "$PRF" ] && echo "${PRF#/}" ) 2>/dev/null || rm -f "$PRF"
echo "rollback completo"
EOF
chmod 700 "$RB" "$RB_PAM"; echo "   rollback: $RB   (solo PAM: $RB_PAM)"

echo "== [A] Controllo settimanale di integrita' dei pacchetti"
install -o root -g root -m 755 "$W/pkg-verify-check.sh" /usr/local/bin/pkg-verify-check.sh
cat > /etc/cron.d/pkg-verify-check <<'EOF'
# 24/11/2026: integrita' dei file dei pacchetti (dpkg --verify) con riassunto Telegram
# Mercoledi' 04:30: nessun altro lavoro pesante (completo mar/ven 04:00, rkhunter dom 04:00)
30 4 * * 3 root /usr/local/bin/pkg-verify-check.sh >> /var/log/pkg-verify-check.log 2>&1
EOF
chmod 644 /etc/cron.d/pkg-verify-check
echo "   prima esecuzione ADESSO (qualche minuto, poi arriva il messaggio Telegram):"
/usr/local/bin/pkg-verify-check.sh 2>&1 | tee -a /var/log/pkg-verify-check.log | sed 's/^/   /'
[ -f "$PRF" ] || { echo "# Profilo locale Lynis krastserver-01" > "$PRF"; chmod 640 "$PRF"; }
grep -q "PKGS-7370" "$PRF" || cat >> "$PRF" <<'EOF'
# 24/11/2026: debsums non installato di proposito: /usr/local/bin/pkg-verify-check.sh
# fa lo stesso controllo con dpkg --verify ogni mercoledi' (riassunto su Telegram)
skip-test=PKGS-7370
EOF
echo "   Lynis: $(grep -c '^skip-test' "$PRF") test saltati con motivazione in $PRF"

echo "== [B] libpam-tmpdir (con interruttore)"
apt-get install -y libpam-tmpdir </dev/null >/dev/null && echo "   installato: $(dpkg-query -W -f='${Version}' libpam-tmpdir)"
pam-auth-update --package --enable tmpdir 2>/dev/null || true
echo "   righe PAM attive:"; grep -H "pam_tmpdir" /etc/pam.d/common-session* | sed 's/^/     /'
systemd-run --quiet --unit=krasty-pam-rollback --on-active=10min /bin/bash "$RB_PAM"
echo
echo "################################################################"
echo "  INTERRUTTORE ATTIVO: tra 10 minuti libpam-tmpdir si toglie da solo."
echo "  1) Di' a Claude di verificare un NUOVO login SSH da KrasDebi (e il TMPDIR privato)."
echo "  2) Solo se Claude conferma, fermalo con:  systemctl stop krasty-pam-rollback.timer"
echo "  NON chiudere questa sessione finche' non hai fatto il punto 2."
echo "################################################################"
systemctl list-timers --no-pager | grep krasty-pam-rollback || true
echo "== FATTO (resta il punto 2). Rollback completo: bash $RB"
