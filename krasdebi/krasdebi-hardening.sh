#!/bin/bash
# ES: Hardening del PC de administración: fuera paquetes no oficiales, servidor SSH, Webmin y Apache apagados, firewall cerrado en entrada,
# ES: actualizaciones de seguridad automáticas. El puesto desde el que se administra el servidor también es superficie de ataque.
# EN: Hardening of the admin PC: unofficial packages removed, SSH server, Webmin and Apache off, inbound firewall closed,
# EN: automatic security updates. The machine you administer the server from is attack surface too.
# IT: Hardening del PC di amministrazione: via i pacchetti non ufficiali, server SSH, Webmin e Apache spenti, firewall chiuso in entrata,
# IT: aggiornamenti di sicurezza automatici. Anche la postazione da cui si amministra il server è superficie d'attacco.
# ----------------------------------------------------------------------
# =====================================================================
# KrasDebi - hardening della postazione di amministrazione (23/11/2026)
# Da lanciare su KrasDebi (NON sul server!), in un altro terminale:
#   sudo bash ~/Krastserver-01-Docs/krasdebi/krasdebi-hardening.sh 2>&1 | tee ~/Krastserver-01-Docs/krasdebi/hardening.log
# Cosa fa (risposte dell'utente: SSH no, Webmin no, Apache no, KDE Connect no, snap via):
#   1) rimuove gli snap Claude NON ufficiali   2) spegne il server SSH di KrasDebi
#   3) rimuove Webmin/Usermin                    4) spegne Apache
#   5) firewall ufw: tutto chiuso in entrata     6) aggiornamenti di sicurezza automatici
# Il client ssh (KrasDebi -> server) NON viene toccato.
# =====================================================================
set -euo pipefail
set +H
export DEBIAN_FRONTEND=noninteractive

TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/Krastserver-01-Docs/krasdebi
BK=/root/krasdebi-pre-hardening-$TS.tar.gz
RB=/root/krasdebi-rollback-$TS.sh

echo "== [0] Controlli preliminari"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo)"; exit 1; }
[ "$(hostname)" = "KrasDebi" ] || { echo "ERRORE: questo script va lanciato su KrasDebi, non su $(hostname)"; exit 1; }
if pgrep -x apt-get >/dev/null || pgrep -x apt >/dev/null || pgrep -x dpkg >/dev/null; then
  echo "ERRORE: apt/dpkg gia' in esecuzione, riprova dopo"; exit 1
fi
echo "Porte in ascolto PRIMA:"; ss -tulnH | awk '{print "   ", $1, $5}' | sort -u
echo "OK"

echo "== [1] Backup configurazioni + script di rollback"
tar czf "$BK" /etc/ssh /etc/apache2 /etc/apt/sources.list.d /etc/webmin /etc/usermin 2>&1 | grep -v "Removing leading\|Eliminando" || true
gzip -t "$BK" && echo "   backup OK: $BK ($(tar tzf "$BK" | wc -l) file)"
chmod 600 "$BK"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback hardening KrasDebi (creato $TS). Gli snap Claude NON vengono reinstallati.
set -u
ufw --force disable 2>/dev/null || true
systemctl enable --now ssh.service apache2.service
tar xzpf "$BK" -C / etc/apt/sources.list.d
apt-get update </dev/null && apt-get install -y webmin usermin </dev/null
echo "rollback completato (unattended-upgrades lasciato: si toglie con 'apt purge unattended-upgrades')"
EOF
chmod 700 "$RB"; echo "   rollback: $RB"

echo "== [2] Snap Claude NON ufficiali"
for s in claude-code claudeai-desktop; do
  if snap list "$s" >/dev/null 2>&1; then
    snap remove --purge "$s" && echo "   rimosso: $s (--purge: niente snapshot con dati/credenziali)"
  else echo "   $s: gia' assente"; fi
done
rm -rf /home/krasty/snap/claude-code /home/krasty/snap/claudeai-desktop
echo "   claude in uso: $(command -v claude) -> $(dpkg -S "$(command -v claude)" 2>/dev/null | cut -d: -f1)"

echo "== [3] Server SSH di KrasDebi: spento (il client ssh resta)"
systemctl disable --now ssh.service ssh.socket 2>&1 | sed 's/^/   /' || true
printf "   ssh.service: %s / %s\n" "$(systemctl is-active ssh.service || true)" "$(systemctl is-enabled ssh.service || true)"
command -v ssh >/dev/null && echo "   client ssh presente: $(ssh -V 2>&1)"

echo "== [4] Webmin e Usermin: rimossi"
systemctl disable --now webmin usermin 2>/dev/null || true
apt-get purge -y webmin usermin </dev/null
mkdir -p /root/apt-sources-disattivati
mv -v /etc/apt/sources.list.d/webmin-stable.sources /root/apt-sources-disattivati/ 2>/dev/null || true
echo "   repository webmin disattivato (copia in /root/apt-sources-disattivati/)"

echo "== [5] Apache: spento"
systemctl disable --now apache2 2>&1 | sed 's/^/   /' || true
printf "   apache2: %s / %s\n" "$(systemctl is-active apache2 || true)" "$(systemctl is-enabled apache2 || true)"

echo "== [6] Firewall ufw: tutto chiuso in entrata, uscita libera"
apt-get install -y ufw </dev/null >/dev/null
ufw default deny incoming
ufw default allow outgoing
ufw logging low
ufw --force enable
ufw status verbose | sed 's/^/   /'

echo "== [7] Aggiornamenti di sicurezza automatici"
apt-get install -y unattended-upgrades apt-listchanges </dev/null >/dev/null
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
echo "   origini consentite (default Debian = solo sicurezza):"
grep -E '^\s*"origin=' /etc/apt/apt.conf.d/50unattended-upgrades | sed 's/^/     /'
echo "   prova a secco:"
unattended-upgrade --dry-run 2>&1 | tail -3 | sed 's/^/     /'

echo "== [8] Verifica finale"
echo "Porte in ascolto DOPO (da 0.0.0.0/[::]/* = raggiungibili dalla LAN, ma ora filtrate da ufw):"
ss -tulnH | awk '{print "   ", $1, $5}' | sort -u
echo "Snap Claude rimasti: $(snap list 2>/dev/null | grep -ci claude || true)"
echo "== FATTO. Rollback: sudo bash $RB"
