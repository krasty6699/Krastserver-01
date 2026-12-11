#!/bin/bash
# ES: Desactiva un alias olvidado de una app retirada (antes solo lo bloqueaba una regla del vhost) y repara los avisos de Fail2Ban,
# ES: que llamaban a un script inexistente. Prueba real: baneo y desbaneo de una IP de documentación (203.0.113.7).
# EN: Disables a forgotten alias of a retired app (only one vhost rule was blocking it) and fixes the Fail2Ban alerts,
# EN: which called a non-existent script. Real test: ban and unban of a documentation IP (203.0.113.7).
# IT: Disattiva un alias dimenticato di un'app dismessa (lo bloccava solo una regola del vhost) e ripara gli avvisi di Fail2Ban,
# IT: che chiamavano uno script inesistente. Prova vera: ban e unban di un IP di documentazione (203.0.113.7).
# ----------------------------------------------------------------------
# =====================================================================
# fix-dash-fail2ban.sh (24/11/2026) — due problemi trovati da verifica-copertura.sh
#  1) Apache: krast-dash.conf e nocache-dash.conf ancora ATTIVE (Alias /dash con "Require all granted").
#     /dash era 403 solo grazie a <Location /dash> nel vhost: ora quello diventa il secondo strato.
#  2) Fail2Ban: l'azione telegram chiamava /usr/local/bin/telegram-notify.sh, che NON esiste.
#     Ora chiama notify-telegram.sh. Prova: ban e unban manuale di 203.0.113.7 (IP di documentazione).
# Uso (sudo -i):
#   bash ~krasty/punto1/fix-df/fix-dash-fail2ban.sh            -> DRY-RUN
#   bash ~krasty/punto1/fix-df/fix-dash-fail2ban.sh --apply    -> applica (1 messaggio Telegram di prova)
#   sempre con:  2>&1 | tee ~krasty/punto1/fix-df/<dry|apply>.log
# =====================================================================
set -uo pipefail
set +H
MODE=dry; [ "${1:-}" = "--apply" ] && MODE=apply
TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/fix-df
PRIV=/root/fix-df-$TS
BK=/root/fix-df-pre-$TS.tar.gz
RB=/root/fix-df-rollback-$TS.sh
ACT=/etc/fail2ban/action.d/telegram.conf
SHA_ACT_OLD=932710c2636de26cff4198e6cc0e89f03ce4b1f1f7196a45fa38e9b62dc9360d
SHA_ACT_NEW=14745b3db8f3668454472b25bef72ea1a847271d1b43f086260819a31059cd88
TESTIP=203.0.113.7
say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; exit 1; }
sha(){ sha256sum "$1" | cut -d' ' -f1; }
code(){ curl -s -o /dev/null -w '%{http_code}' -H 'Host: nextkrasty.xyz' "http://127.0.0.1:8080$1"; }
stato(){ echo "status=$(code /status.php) login=$(code /index.php/login) portfolio=$(code /portfolio/) dash=$(code /dash/) dash-api=$(code /dash/api/logs.php)"; }

say "=== fix-dash-fail2ban.sh  modalità: $MODE ==="
[ "$(id -u)" -eq 0 ] || die "serve root (sudo -i)"
[ "$HOME" = /root ] || die "usa 'sudo -i' (regola K)"
[ "$(hostname)" = krastserver-01 ] || die "va lanciato su krastserver-01"
[ "$(sha "$ACT")" = "$SHA_ACT_OLD" ] || die "$ACT diverso dalla copia nel repo: non lo sostituisco"
[ -L /etc/apache2/conf-enabled/krast-dash.conf ] && [ -L /etc/apache2/conf-enabled/nocache-dash.conf ] || die "le conf della dash non risultano attive: situazione cambiata"
grep -q '<Location /dash>' /etc/apache2/sites-available/nextcloud.conf || die "nel vhost manca <Location /dash>: senza quello NON tolgo niente"
[ -x /usr/local/bin/notify-telegram.sh ] || die "manca notify-telegram.sh"
fail2ban-client ping >/dev/null 2>&1 || die "fail2ban non risponde"
fail2ban-client status sshd 2>/dev/null | grep -q "$TESTIP" && die "$TESTIP è già bannato: situazione inattesa"
mkdir -m 700 "$PRIV" || die "non riesco a creare $PRIV"
cp "$W/telegram.conf" "$PRIV/" || die "manca il nuovo telegram.conf in $W"
[ "$(sha "$PRIV/telegram.conf")" = "$SHA_ACT_NEW" ] || die "telegram.conf nuovo: sha256 inatteso"
apache2ctl configtest 2>&1 | grep -q 'Syntax OK' || die "configtest di Apache già fallito PRIMA delle modifiche"
PRIMA=$(stato); say "PRIMA: $PRIMA"
say "--- differenze dell'azione Fail2Ban:"; diff -u "$ACT" "$PRIV/telegram.conf" | sed 's/^/   /'
say "--- conf di Apache da disattivare: krast-dash.conf, nocache-dash.conf (i file restano in conf-available)"
if [ "$MODE" = dry ]; then
  say "DRY-RUN: nessuna modifica. Per applicare: --apply (arriverà 1 messaggio Telegram di prova da Fail2Ban)"
  rm -rf -- "$PRIV"; exit 0
fi

# ---------- BACKUP + ROLLBACK ----------
tar czf "$BK" "$ACT" /etc/apache2/conf-enabled 2>/dev/null; gzip -t "$BK" || die "backup non valido"; chmod 600 "$BK"
say "Backup: $BK ($(tar tzf "$BK" | wc -l) voci)"
cat > "$RB" <<RBEOF
#!/bin/bash
# Rollback di fix-dash-fail2ban.sh ($TS)
fail2ban-client set sshd unbanip $TESTIP >/dev/null 2>&1
tar xzpf $BK -C / etc/fail2ban/action.d/telegram.conf && fail2ban-client reload && echo "azione Fail2Ban ripristinata"
a2enconf -q krast-dash nocache-dash && apache2ctl configtest && systemctl reload apache2 && echo "conf della dash riattivate"
RBEOF
chmod 700 "$RB"; say "Rollback pronto: $RB"
rollback(){ say "!!! $1 -> ROLLBACK"; bash "$RB"; exit 1; }

# ---------- 1) APACHE ----------
say "=== 1) Apache: disattivo le conf della dash"
a2disconf -q krast-dash nocache-dash
apache2ctl configtest 2>&1 | grep -q 'Syntax OK' || rollback "configtest fallito"
systemctl reload apache2 || rollback "reload fallito"
sleep 2
DOPO=$(stato); say "DOPO:  $DOPO"
# Verifica: le risposte devono essere IDENTICHE a prima, e /dash deve restare 403
[ "$DOPO" = "$PRIMA" ] || rollback "risposte cambiate rispetto a prima"
case "$DOPO" in *"dash=403 dash-api=403"*) say "   risposte identiche a prima, /dash 403: OK";; *) rollback "/dash non è 403";; esac
apache2ctl -S 2>/dev/null | grep -qi 'krast-dash' && rollback "Apache vede ancora la conf della dash"
ls /etc/apache2/conf-enabled/ | grep -q dash && rollback "link della dash ancora in conf-enabled"
say "   nessuna conf della dash attiva; /dash resta 403 grazie al vhost"

# ---------- 2) FAIL2BAN ----------
say "=== 2) Fail2Ban: azione Telegram"
install -o root -g root -m 644 "$PRIV/telegram.conf" "$ACT"
[ "$(sha "$ACT")" = "$SHA_ACT_NEW" ] || rollback "sha256 dopo l'installazione"
T0=$(date '+%Y-%m-%d %H:%M:%S')
fail2ban-client reload >/dev/null || rollback "fail2ban-client reload fallito"
sleep 3
fail2ban-client ping >/dev/null 2>&1 || rollback "fail2ban non risponde dopo il reload"
say "   jail attive: $(fail2ban-client status | sed -n 's/.*Jail list:\s*//p')"
say "   prova: ban di $TESTIP nella jail sshd (arriva 1 messaggio Telegram)"
fail2ban-client set sshd banip "$TESTIP" >/dev/null || rollback "banip fallito"
sleep 8
fail2ban-client status sshd | grep -q "$TESTIP" && say "   $TESTIP risulta bannato: OK" || rollback "$TESTIP non risulta bannato"
fail2ban-client set sshd unbanip "$TESTIP" >/dev/null
sleep 2
fail2ban-client status sshd | grep -q "$TESTIP" && rollback "unban non riuscito" || say "   $TESTIP sbannato: OK"
ERR=$(journalctl -u fail2ban --since "$T0" --no-pager -o cat 2>/dev/null | grep -iE 'error|failed|telegram-notify' | grep -v 'Ban $TESTIP' || true)
ERR2=$(awk -v t="$T0" '$0 >= t' /var/log/fail2ban.log 2>/dev/null | grep -iE ' ERROR |failed to execute|telegram-notify|returned [1-9]' || true)
if [ -n "$ERR$ERR2" ]; then echo "$ERR"; echo "$ERR2"; rollback "errori nel log di Fail2Ban durante la prova"; fi
say "   nessun errore di Fail2Ban durante la prova (prima: comando inesistente)"
awk -v t="$T0" '$0 >= t' /var/log/fail2ban.log 2>/dev/null | grep -E "Ban|Unban" | sed 's/^/   log: /'

rm -rf -- "$PRIV"
say "=== FATTO. Controlla su Telegram il messaggio di Fail2Ban. Backup $BK | rollback: bash $RB"
