#!/bin/bash
# ES: sysctl corregidos en su origen (UFW y apport los sobrescribían al arrancar), reglas de auditd y criptografía SSH moderna,
# ES: con un "interruptor": vuelta atrás automática de SSH a los 10 min si no se confirma una nueva conexión.
# ES: Límite conocido: la comprobación "¿a través del túnel?" usa `who -m`, siempre vacío en Ubuntu 26.04 (corregido después con loginctl).
# EN: sysctl values fixed at the source (UFW and apport overwrote them at boot), auditd rules and modern SSH cryptography,
# EN: with a "dead man's switch": automatic SSH rollback after 10 min unless a new connection is confirmed.
# EN: Known limitation: the "through the tunnel?" check uses `who -m`, always empty on Ubuntu 26.04 (later fixed with loginctl).
# IT: sysctl corretti alla fonte (UFW e apport li riscrivevano all'avvio), regole auditd e crittografia SSH moderna,
# IT: con un "interruttore": rollback automatico di SSH dopo 10 min se non si conferma una nuova connessione.
# IT: Limite noto: il controllo "via tunnel?" usa `who -m`, sempre vuoto su Ubuntu 26.04 (corretto dopo con loginctl).
# ----------------------------------------------------------------------
# =====================================================================
# Punto 2 dell'audit (24/11/2026): auditd + sysctl applicati davvero + crittografia SSH
# Da lanciare come root:  sudo -i ; bash ~krasty/punto1/audit/auditd-sysctl-ssh.sh 2>&1 | tee ~krasty/punto1/audit/punto2.log
#  A) sysctl: log_martians=1 (corretto alla fonte in /etc/ufw/sysctl.conf), suid_dumpable=0 (apport disattivato+mascherato)
#  B) auditd: chi/quando modifica sudoers, chiavi SSH, utenti, cron, systemd, script, segreti + comandi root degli umani
#  C) SSH: solo KEX/MAC moderni + ClientAliveInterval. INTERRUTTORE: rollback automatico tra 10 min
#     se non viene fermato DOPO che Claude ha verificato una nuova connessione da KrasDebi.
# Le sessioni SSH aperte NON cadono (reload). Tieni aperta questa sessione fino alla fine.
# =====================================================================
set -euo pipefail
set +H
export DEBIAN_FRONTEND=noninteractive

TS=$(date +%Y%m%d-%H%M%S)
ARCH=/root/punto2-$TS
BK=/root/punto2-pre-$TS.tar.gz
RB=/root/punto2-rollback-$TS.sh
RB_SSH=/root/punto2-rollback-ssh-$TS.sh
SSHF=/etc/ssh/sshd_config.d/40-krasty-crypto.conf
RULES=/etc/audit/rules.d/50-krasty.rules

echo "== [0] Controlli"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
[ "$(hostname)" = "krastserver-01" ] || { echo "ERRORE: va lanciato sul server"; exit 1; }
FROM=$(who -m 2>/dev/null | sed -n 's/.*(\(.*\)).*/\1/p'); echo "sessione da: ${FROM:-console}"
case "$FROM" in 127.*|::1|localhost*) echo "ERRORE: sei collegato via tunnel: usa la LAN (ssh krasty)"; exit 1;; esac
[ ! -e "$SSHF" ] || { echo "ERRORE: $SSHF esiste gia'"; exit 1; }
if pgrep -x apt-get >/dev/null || pgrep -x dpkg >/dev/null; then echo "ERRORE: apt/dpkg in esecuzione"; exit 1; fi
sshd -t && echo "sshd -t OK (prima)"
echo "PRIMA: log_martians=$(sysctl -n net.ipv4.conf.all.log_martians) suid_dumpable=$(sysctl -n fs.suid_dumpable) apport=$(systemctl is-active apport)"
echo "OK"

echo "== [1] Backup + rollback"
mkdir -p "$ARCH"
tar czf "$BK" /etc/ufw/sysctl.conf /etc/default/apport /etc/ssh 2>&1 | grep -v "Removing leading" || true
gzip -t "$BK" && echo "   backup: $BK"; chmod 600 "$BK"
cat > "$RB_SSH" <<EOF
#!/bin/bash
# Rollback SOLO della parte SSH (creato $TS) - usato anche dal timer automatico
rm -f "$SSHF"
sshd -t && systemctl reload ssh.service
logger -t krasty-ssh-rollback "rollback SSH eseguito: rimosso $SSHF"
echo "rollback SSH eseguito"
EOF
cat > "$RB" <<EOF
#!/bin/bash
# Rollback completo punto 2 (creato $TS)
set -u
bash "$RB_SSH"
tar xzpf "$BK" -C / etc/ufw/sysctl.conf etc/default/apport
systemctl unmask apport.service; systemctl enable --now apport.service
systemctl disable --now auditd 2>/dev/null; rm -f "$RULES"
systemctl restart systemd-sysctl
echo "rollback completo (auditd disattivato; per toglierlo: apt purge auditd)"
EOF
chmod 700 "$RB" "$RB_SSH"; echo "   rollback: $RB   (solo SSH: $RB_SSH)"

echo "== [A] sysctl applicati alla fonte"
sed -i 's|^net/ipv4/conf/all/log_martians=0|net/ipv4/conf/all/log_martians=1  # 24/11/2026 krasty|; s|^net/ipv4/conf/default/log_martians=0|net/ipv4/conf/default/log_martians=1  # 24/11/2026 krasty|' /etc/ufw/sysctl.conf
grep -n "log_martians" /etc/ufw/sysctl.conf | sed 's/^/   ufw: /'
sed -i 's/^enabled=1/enabled=0/' /etc/default/apport
systemctl disable --now apport.service 2>&1 | sed 's/^/   /' || true
systemctl mask apport.service 2>&1 | sed 's/^/   /'
systemctl restart systemd-sysctl            # riapplica TUTTI i file sysctl.d (suid_dumpable=0, log_martians=1, core_pattern)
sysctl -w net.ipv4.conf.all.log_martians=1 net.ipv4.conf.default.log_martians=1 >/dev/null
echo "   DOPO: log_martians=$(sysctl -n net.ipv4.conf.all.log_martians) suid_dumpable=$(sysctl -n fs.suid_dumpable) apport=$(systemctl is-active apport || true)/$(systemctl is-enabled apport || true)"
echo "   core_pattern: $(cat /proc/sys/kernel/core_pattern)"

echo "== [B] auditd"
apt-get install -y auditd </dev/null >/dev/null && echo "   auditd installato: $(dpkg-query -W -f='${Version}' auditd)"
cp -p /etc/audit/auditd.conf "$ARCH/"
sed -i 's/^max_log_file = .*/max_log_file = 25/; s/^num_logs = .*/num_logs = 8/' /etc/audit/auditd.conf
grep -E "^(max_log_file|num_logs|max_log_file_action) " /etc/audit/auditd.conf | sed 's/^/   /'
cat > "$RULES" <<'EOF'
## krastserver-01 (24/11/2026) - chi e quando tocca le cose che contano.
## Cerca con: ausearch -k <chiave> -i      Riepiloghi: aureport -k --summary
# -i: se un percorso non esiste, salta QUELLA regola e carica le altre (senza, auditctl si ferma al primo errore)
-i
# Privilegi e identita'
-w /etc/sudoers -p wa -k sudoers
-w /etc/sudoers.d/ -p wa -k sudoers
-w /etc/passwd -p wa -k identita
-w /etc/shadow -p wa -k identita
-w /etc/group -p wa -k identita
-w /etc/gshadow -p wa -k identita
-w /etc/polkit-1/rules.d/ -p wa -k polkit
# SSH: configurazione e chiavi autorizzate
-w /etc/ssh/sshd_config -p wa -k sshd
-w /etc/ssh/sshd_config.d/ -p wa -k sshd
-w /root/.ssh/ -p wa -k chiavi-ssh
-w /home/krasty/.ssh/ -p wa -k chiavi-ssh
# BREAKGLASS_USER non accede mai: si sorveglia tutta la home, cosi' si vede anche la CREAZIONE di .ssh/
-w /home/BREAKGLASS_USER/ -p wa -k chiavi-ssh
# Persistenza: cron, systemd, script locali
-w /etc/crontab -p wa -k cron
-w /etc/cron.d/ -p wa -k cron
-w /var/spool/cron/ -p wa -k cron
-w /etc/systemd/system/ -p wa -k systemd
-w /usr/local/bin/ -p wa -k script-locali
-w /usr/local/sbin/ -p wa -k script-locali
# Segreti: anche la LETTURA (atteso: i backup ogni notte)
-w /root/.backup-secrets -p rwa -k segreti
-w /etc/krasty-bot/ -p rwa -k segreti
-w /etc/cloudflared/ -p wa -k cloudflared
-w /var/www/nextcloud/config/config.php -p wa -k nextcloud-config
# Moduli del kernel
-a always,exit -F arch=b64 -S init_module,finit_module,delete_module -k moduli-kernel
# Comandi eseguiti come root da un UMANO (auid = utente che ha fatto login; cron/servizi esclusi)
-a always,exit -F arch=b64 -S execve -F euid=0 -F auid>=1000 -F auid!=unset -k comandi-root
-a always,exit -F arch=b32 -S execve -F euid=0 -F auid>=1000 -F auid!=unset -k comandi-root
EOF
chmod 640 "$RULES"
augenrules --load >/dev/null 2>&1 || true
systemctl enable --now auditd >/dev/null 2>&1
echo "   auditd: $(systemctl is-active auditd), regole caricate: $(auditctl -l | grep -vc '^No rules')"
echo "-- test positivo: creo e cancello un file in /usr/local/bin"
touch /usr/local/bin/.krasty-audit-test && rm -f /usr/local/bin/.krasty-audit-test; sleep 1
ausearch -k script-locali -ts recent -i 2>/dev/null | grep -E "type=PATH|type=SYSCALL" | grep -oE "name=[^ ]*krasty-audit-test|auid=[a-z]+ |comm=[a-z]+" | sort -u | sed 's/^/   /'

echo "== [C] SSH: crittografia moderna (con interruttore)"
cat > "$SSHF" <<'EOF'
# 24/11/2026: solo algoritmi moderni (letto PRIMA di sshd_config: in SSH vince il primo valore)
# KEX: niente curve NIST (ecdh-sha2-nistp*); restano ibridi post-quantistici + curve25519
KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org
# MAC: solo encrypt-then-mac a 256+ bit (via hmac-sha1 e umac-64)
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com,umac-128-etm@openssh.com
# Chiude le sessioni "morte" (client sparito) dopo 300 s x ClientAliveCountMax 2 = 10 min
ClientAliveInterval 300
EOF
chmod 644 "$SSHF"
if ! sshd -t; then echo "!! sshd -t FALLITO: rimuovo il file"; rm -f "$SSHF"; exit 1; fi
systemctl reload ssh.service && echo "   reload ssh OK (le sessioni aperte restano)"
sshd -T | grep -E "^(kexalgorithms|macs|clientaliveinterval|clientalivecountmax) " | sed 's/^/   /'
systemd-run --quiet --unit=krasty-ssh-rollback --on-active=10min /bin/bash "$RB_SSH"
echo
echo "################################################################"
echo "  INTERRUTTORE ATTIVO: tra 10 minuti la modifica SSH si annulla da sola."
echo "  1) Di' a Claude di verificare una NUOVA connessione da KrasDebi."
echo "  2) Solo se Claude conferma che funziona, fermalo con:"
echo "        systemctl stop krasty-ssh-rollback.timer"
echo "  NON chiudere questa sessione finche' non hai fatto il punto 2."
echo "################################################################"
systemctl list-timers --no-pager | grep krasty-ssh-rollback || true
echo "== FATTO (resta il punto 2 qui sopra). Rollback completo: bash $RB"
