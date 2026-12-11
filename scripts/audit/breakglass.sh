#!/bin/bash
# ES: Convierte una cuenta sin usar en cuenta de emergencia "break-glass": grupos mínimos, aviso por Telegram en cada sesión (PAM),
# ES: cada comando registrado por auditd e interruptor de 10 min por si PAM bloqueara los accesos.
# EN: Turns an unused account into a "break-glass" emergency account: minimal groups, Telegram alert on every session (PAM),
# EN: every command logged by auditd, and a 10-minute switch in case PAM locked out logins.
# IT: Trasforma un account inutilizzato in account di emergenza "break-glass": gruppi minimi, avviso Telegram a ogni sessione (PAM),
# IT: ogni comando registrato da auditd e interruttore di 10 min nel caso PAM bloccasse gli accessi.
# ----------------------------------------------------------------------
# =====================================================================
# Punto 3 dell'audit: BREAKGLASS_USER come account di emergenza "break-glass" (24/11/2026)
# Da lanciare come root:  sudo -i ; bash ~krasty/punto1/audit/breakglass.sh 2>&1 | tee ~krasty/punto1/audit/breakglass.log
#  A) gruppi ridotti al minimo: resta solo 'sudo' (via adm, lxd, cdrom, dip, plugdev, users)
#  B) avviso Telegram a ogni login di BREAKGLASS_USER (pam_exec via profilo pam-auth-update)
#  C) auditd: ogni comando eseguito da BREAKGLASS_USER (auid=1000) -> chiave 'breakglass'
#  D) test simulato + test reale con 'su' (manda 2 messaggi Telegram)
#  E) INTERRUTTORE PAM di 10 minuti (come per libpam-tmpdir)
# La password la reimposti TU dopo, con: passwd BREAKGLASS_USER
# =====================================================================
set -euo pipefail
set +H

TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/audit
U=BREAKGLASS_USER
PROF=/usr/share/pam-configs/breakglass-alert
RULES=/etc/audit/rules.d/50-krasty.rules
BK=/root/breakglass-pre-$TS.tar.gz
RB=/root/breakglass-rollback-$TS.sh
RB_PAM=/root/breakglass-rollback-pam-$TS.sh

echo "== [0] Controlli"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
[ "$(hostname)" = "krastserver-01" ] || { echo "ERRORE: va lanciato sul server"; exit 1; }
LOOP=0
for s in $(loginctl list-sessions --no-legend | awk '$3=="krasty"{print $1}'); do
  rh=$(loginctl show-session "$s" -p RemoteHost --value); echo "   sessione $s da ${rh:-locale}"
  case "$rh" in 127.*|::1) LOOP=1;; esac
done
[ "$LOOP" -eq 0 ] || { echo "ERRORE: sessione via tunnel: lavora dalla LAN"; exit 1; }
[ "$(id -u $U)" = "1000" ] || { echo "ERRORE: uid di $U inatteso"; exit 1; }
id krasty | grep -q '(sudo)' || { echo "ERRORE: krasty NON e' in sudo: non tocco l'altro admin"; exit 1; }
[ ! -e "$PROF" ] || { echo "ERRORE: $PROF esiste gia'"; exit 1; }
bash -n "$W/breakglass-alert.sh" && echo "sintassi breakglass-alert OK"
echo "PRIMA: $(id $U)"
echo "OK"

echo "== [1] Backup + rollback"
ORIG_GROUPS=$(id -nG $U | tr ' ' ',')
tar czf "$BK" /etc/pam.d /etc/group /etc/gshadow "$RULES" 2>&1 | grep -v "Removing leading" || true
gzip -t "$BK" && echo "   backup: $BK"; chmod 600 "$BK"
cat > "$RB_PAM" <<EOF
#!/bin/bash
# Rollback SOLO del modulo PAM breakglass (creato $TS) - usato anche dal timer automatico
pam-auth-update --package --remove breakglass-alert
rm -f "$PROF"
logger -t krasty-pam-rollback "rollback breakglass-alert eseguito"
echo "rollback PAM breakglass eseguito"
EOF
cat > "$RB" <<EOF
#!/bin/bash
# Rollback completo break-glass (creato $TS)
set -u
bash "$RB_PAM"
usermod -G "$(echo "$ORIG_GROUPS" | sed "s/^$U,\{0,1\}//")" $U && echo "gruppi ripristinati: \$(id -nG $U)"
sed -i '/-k breakglass\$/d' "$RULES" && augenrules --load
rm -f /usr/local/sbin/breakglass-alert.sh
echo "rollback completo"
EOF
chmod 700 "$RB" "$RB_PAM"; echo "   rollback: $RB   (solo PAM: $RB_PAM)"

echo "== [A] Gruppi di $U: solo il suo e sudo"
usermod -G sudo "$U"
echo "   DOPO: $(id $U)"

echo "== [B] Avviso Telegram a ogni login di $U"
install -o root -g root -m 700 "$W/breakglass-alert.sh" /usr/local/sbin/breakglass-alert.sh
cat > "$PROF" <<'EOF'
Name: Avviso Telegram per l'account di emergenza BREAKGLASS_USER (krastserver-01)
Default: yes
Priority: 0
Session-Type: Additional
Session:
	optional	pam_exec.so quiet /usr/local/sbin/breakglass-alert.sh
EOF
chmod 644 "$PROF"
pam-auth-update --package --enable breakglass-alert
echo "   righe PAM:"; grep -H "breakglass" /etc/pam.d/common-session* | sed 's/^/     /'

echo "== [C] auditd: ogni comando di $U"
grep -q -- '-k breakglass$' "$RULES" || cat >> "$RULES" <<'EOF'
# 24/11/2026: ogni comando eseguito dall'account di emergenza BREAKGLASS_USER (auid 1000), anche dopo sudo
-a always,exit -F arch=b64 -S execve -F auid=1000 -k breakglass
-a always,exit -F arch=b32 -S execve -F auid=1000 -k breakglass
EOF
augenrules --load >/dev/null 2>&1 || true
echo "   regole breakglass caricate: $(auditctl -l | grep -c 'key=breakglass')"

echo "== [D] Interruttore (armato PRIMA dei test: se il PAM avesse problemi, il rollback e' gia' pronto)"
systemd-run --quiet --unit=krasty-pam-rollback --on-active=10min /bin/bash "$RB_PAM"
systemctl list-timers --no-pager | grep krasty-pam-rollback | sed 's/^/   /' || true
echo "== [E] Test"
echo "   1) simulato (arriva un messaggio Telegram 'servizio: test-simulato'):"
PAM_TYPE=open_session PAM_USER=$U PAM_SERVICE=test-simulato PAM_TTY=nessuna /usr/local/sbin/breakglass-alert.sh && echo "      OK"
echo "   2) reale con 'su' (passa davvero da PAM; arriva un messaggio 'servizio: su'):"
su -s /bin/sh -c 'echo "      sessione PAM di $(id -un) aperta e chiusa"' - "$U"
sleep 2
journalctl -t breakglass --since "-2min" --no-pager -o cat | sed 's/^/      syslog: /'

echo
echo "################################################################"
echo "  INTERRUTTORE ATTIVO: tra 10 minuti il modulo PAM si toglie da solo."
echo "  1) Di' a Claude di verificare un NUOVO login SSH di krasty da KrasDebi."
echo "  2) Solo se Claude conferma:  systemctl stop krasty-pam-rollback.timer"
echo "  3) Poi imposta una password lunga e unica:  passwd $U   (e salvala nel password manager)"
echo "################################################################"
echo "Stato password: $(passwd -S $U)"
echo "== FATTO. Rollback completo: bash $RB"
