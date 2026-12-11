#!/bin/bash
# =====================================================================
# hardening-krasdebi.sh (27/11/2026) — pacchetto 1 dopo il primo Lynis di KrasDebi (67)
#  1) sysctl: /etc/sysctl.d/90-krasdebi-hardening.conf (ptrace_scope=1 protegge l'ssh-agent, ecc.)
#     + /etc/ufw/sysctl.conf log_martians 0->1 (UFW lo riscrive all'avvio: stessa trappola del server)
#  2) /etc/modprobe.d/disable-rare-protocols.conf (dccp, sctp, rds, tipc: come sul server)
#  3) pacchetti Debian: libpam-tmpdir, needrestart
#  4) purge dei pacchetti "rc" (solo configurazioni rimaste: vecchi kernel, mariadb/mysql-common)
#  5) UFW: le risposte UDP dalla LAN verso le porte effimere (32768-60999) restano BLOCCATE
#     ma non vengono più registrate (rumore: un apparecchio di casa che risponde alle ricerche in rete)
# Uso:  sudo bash ~/Krastserver-01-Docs/scripts/krasdebi/hardening-krasdebi.sh            (dry-run)
#       sudo bash ~/Krastserver-01-Docs/scripts/krasdebi/hardening-krasdebi.sh --apply
#       con: 2>&1 | tee ~/Krastserver-01-Docs/krasdebi/<dry|apply>-hardening.log
# =====================================================================
set -uo pipefail
MODE=dry; [ "${1:-}" = "--apply" ] && MODE=apply
TS=$(date +%Y%m%d-%H%M%S)
REPO=/home/krasty/Krastserver-01-Docs
BK=/root/krasdebi-hardening-pre-$TS.tar.gz
RB=/root/krasdebi-hardening-rollback-$TS.sh
SYS=/etc/sysctl.d/90-krasdebi-hardening.conf
MPD=/etc/modprobe.d/disable-rare-protocols.conf
UFWS=/etc/ufw/sysctl.conf
AFTER=/etc/ufw/after.rules
REGOLA='-A ufw-after-input -s LAN_SUBNET -p udp --dport 32768:60999 -j ufw-skip-to-policy-input'
say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; exit 1; }
export PATH=/usr/sbin:/sbin:$PATH

say "=== hardening-krasdebi.sh  modalità: $MODE ==="
[ "$(id -u)" -eq 0 ] || die "serve sudo"
[ "$(hostname)" = KrasDebi ] || die "va lanciato su KrasDebi"
for f in "$SYS" "$MPD"; do [ ! -e "$f" ] || die "$f esiste già"; done
[ -r "$REPO/server/etc/modprobe.d/disable-rare-protocols.conf" ] || die "manca la copia del file del server nel repo"
grep -q -- '--dport 32768:60999' "$AFTER" && die "la regola UFW c'è già"
NC=$(grep -c '^COMMIT' "$AFTER" || true); [ "$NC" -eq 1 ] || die "$AFTER: attesi 1 COMMIT, trovati $NC"
[ "$(grep -c '^net/ipv4/conf/\(all\|default\)/log_martians=0' "$UFWS" || true)" -eq 2 ] || die "$UFWS diverso dall'atteso"
ufw status | grep -q 'Status: active' || die "UFW non attivo"
ping -c1 -W2 ROUTER_LAN_IP >/dev/null || die "rete già giù prima di iniziare"
say "controlli: OK"

cat > /tmp/krasdebi-sysctl.$$ <<'EOF'
# 90-krasdebi-hardening.conf (27/11/2026) — da Lynis (KRNL-6000), scelto valore per valore
# un processo non legge la memoria di un altro (es. ssh-agent) se non è suo figlio
kernel.yama.ptrace_scope = 1
# niente indirizzi del kernel ai non-root (aiutano gli exploit)
kernel.kptr_restrict = 2
# rende più difficile sfruttare il compilatore BPF
net.core.bpf_jit_harden = 2
# niente caricamento automatico di "line discipline" (vecchie CVE)
dev.tty.ldisc_autoload = 0
# FIFO in cartelle condivise (/tmp): niente scherzi tra utenti
fs.protected_fifos = 2
# i programmi setuid non lasciano core dump con segreti
fs.suid_dumpable = 0
# registra pacchetti con indirizzi impossibili
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1
# 2 = "loose" e non 1: c'è anche wg0, strict può scartare traffico buono
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
# NON cambiati di proposito: kernel.sysrq (utile per salvare un desktop bloccato),
# kernel.modules_disabled (bloccherebbe chiavette, Wi-Fi, ecc.), unprivileged_bpf_disabled (già 2)
EOF
say "--- sysctl: valori attuali → nuovi"
grep -E '^[a-z]' /tmp/krasdebi-sysctl.$$ | while read -r k _ v _; do printf '   %-40s %s → %s\n' "$k" "$(sysctl -n "$k" 2>&1)" "$v"; done
say "--- pacchetti rc da purgare: $(dpkg -l | awk '/^rc/{print $2}' | wc -l)"; dpkg -l | awk '/^rc/{print "   "$2}'
say "--- simulazione installazione:"
SIM=$(apt-get -s install libpam-tmpdir needrestart </dev/null 2>&1)
grep -E '^(Inst|Remv|Purg)' <<<"$SIM" | sed 's/^/   /'
grep -q '^Remv\|^Purg' <<<"$SIM" && die "la simulazione rimuoverebbe pacchetti: mi fermo"
say "--- regola UFW da aggiungere prima del COMMIT di $AFTER:"; echo "   $REGOLA"

if [ "$MODE" = dry ]; then rm -f /tmp/krasdebi-sysctl.$$; say "=== DRY-RUN finito: nessuna modifica ==="; exit 0; fi

# ---------- backup + rollback ----------
tar czf "$BK" -C / etc/sysctl.d etc/modprobe.d etc/ufw etc/pam.d || die "backup fallito"
gzip -t "$BK" && tar tzf "$BK" >/dev/null || die "backup illeggibile"; chmod 600 "$BK"
cat > "$RB" <<EOF
#!/bin/bash
# rollback di hardening-krasdebi.sh ($TS) — sudo bash $RB
set -u
export PATH=/usr/sbin:/sbin:\$PATH
rm -f $SYS $MPD
DEBIAN_FRONTEND=noninteractive apt-get purge -y libpam-tmpdir needrestart </dev/null
tar xzf $BK -C /
ufw reload
sysctl --system >/dev/null
echo "rollback fatto (i pacchetti rc purgati non tornano: erano solo configurazioni di pacchetti già rimossi)"
EOF
chmod 700 "$RB"; bash -n "$RB" || die "rollback con errori"
say "backup $BK, rollback $RB"
rollback(){ say "!!! ROLLBACK: $*"; bash "$RB"; exit 2; }

# 1) sysctl
install -m 644 /tmp/krasdebi-sysctl.$$ "$SYS"; rm -f /tmp/krasdebi-sysctl.$$
sed -i 's#^net/ipv4/conf/all/log_martians=0#net/ipv4/conf/all/log_martians=1#; s#^net/ipv4/conf/default/log_martians=0#net/ipv4/conf/default/log_martians=1#' "$UFWS"
sysctl -p "$SYS" >/dev/null || rollback "sysctl -p fallito"
# 2) protocolli rari
install -m 644 "$REPO/server/etc/modprobe.d/disable-rare-protocols.conf" "$MPD"
# 3) pacchetti (needrestart in modalità "solo elenco": non riavvia niente da solo adesso)
NEEDRESTART_MODE=l DEBIAN_FRONTEND=noninteractive apt-get install -y libpam-tmpdir needrestart </dev/null || rollback "installazione fallita"
# 4) purge rc
RC=$(dpkg -l | awk '/^rc/{print $2}'); [ -z "$RC" ] || dpkg --purge $RC >/dev/null || say "ATTENZIONE: purge rc non completo"
# 5) UFW
sed -i "0,/^COMMIT/s##$REGOLA\n\nCOMMIT#" "$AFTER"
[ "$(grep -c -- '--dport 32768:60999' "$AFTER")" -eq 1 ] || rollback "regola UFW non inserita"
ufw reload >/dev/null || rollback "ufw reload fallito"

# ---------- verifiche ----------
ERR=0
while read -r k _ v _; do r=$(sysctl -n "$k"); [ "$r" = "$v" ] && say "OK  $k = $r" || { say "NO  $k = $r (atteso $v)"; ERR=1; }; done < <(grep -E '^[a-z]' "$SYS")
IPT=$(iptables -S ufw-after-input 2>&1); grep -q -- '--dport 32768:60999' <<<"$IPT" && say "OK  regola UFW attiva" || { say "NO  regola UFW"; ERR=1; }
ufw status | grep -q 'Status: active' && say "OK  UFW attivo" || { say "NO  UFW"; ERR=1; }
ping -c1 -W2 ROUTER_LAN_IP >/dev/null && getent hosts debian.org >/dev/null && say "OK  rete e DNS" || rollback "rete o DNS giù"
say "OK  pacchetti: $(dpkg -l libpam-tmpdir needrestart | awk '/^ii/{printf "%s ", $2}')| rc rimasti: $(dpkg -l | awk '/^rc/' | wc -l)"
say "nota: libpam-tmpdir vale dal PROSSIMO login; ptrace_scope=1 vale subito"
[ "$ERR" -eq 0 ] && say "=== FATTO. Backup $BK  rollback $RB ===" || say "=== FATTO CON AVVISI (vedi NO) — rollback: $RB ==="
