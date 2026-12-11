#!/bin/bash
# ============================================================
# applica-strato1.sh v2 (03/12/2026) — sandbox di php8.5-fpm, strato 1, IN PRODUZIONE
# Novità rispetto alla v1 (30/11, superata): niente guardiano 48 h (c'è quello generico, messo
# in PAUSA durante il lavoro e tolto dalla pausa alla fine, sempre), + MemoryDenyWriteExecute,
# + pcre.jit=0 solo per FPM (MDWE vieta la memoria W+X che serve a qualsiasi JIT).
#
#   Uso (sudo -i), da un altro terminale:
#     bash /home/krasty/punto1/php-fpm/strato1/applica-strato1.sh prova 2>&1 | tee /home/krasty/punto1/php-fpm/strato1/prova.log
#     bash /home/krasty/punto1/php-fpm/strato1/applica-strato1.sh applica 2>&1 | tee /home/krasty/punto1/php-fpm/strato1/applica.log
#   prova   = controlli + prove della gabbia su processi di prova (systemd-run), NESSUNA modifica
#   applica = backup, rollback, pausa guardiano, drop-in + ini, restart, verifiche; se qualcosa
#             fallisce → ROLLBACK AUTOMATICO. La pausa del guardiano viene tolta in ogni caso.
# ============================================================
set -euo pipefail
export LC_ALL=C

MODE="${1:-}"
TS="$(date +%Y%m%d-%H%M%S)"
UNIT=php8.5-fpm.service
DIR=/etc/systemd/system/php8.5-fpm.service.d
DROPIN=$DIR/10-krasty-strato1.conf
INI=/etc/php/8.5/fpm/conf.d/99-krasty-pcre-jit.ini
PKG=/home/krasty/punto1/php-fpm/strato1
TEST=/home/krasty/punto1/php-fpm/test-uso-vero.sh
GUARD=/usr/local/sbin/php-fpm-guardiano.sh
PAUSA=/run/php-fpm-guardiano/pausa
WORK=/root/strato1-$TS
BACKUP=/root/php-fpm-strato1-pre-$TS.tar.gz
ROLLBACK=/root/php-fpm-strato1-rollback-$TS.sh
H='Host: nextkrasty.xyz'

read -r -d '' ATTESI <<'EOT' || true
5bd7430327e9d0e9b2e57b27fb347b066d03b5b01ceb4aa1c130ba96fe4854be  10-krasty-strato1.conf
628b3b2c1a42777b3862a582c3940c5311c4fe1e0c6636e3ae86038dff4ac474  99-krasty-pcre-jit.ini
165c92fe7379e4e7ade359a696763ff2d6b80d492835a33abfd736fdb0b81e3b  test-uso-vero.sh
EOT
GUARD_SHA=20259ac1ad600192f6b6a9bff2956909bc107f0c66a9c21bf499ded82b31ff69

ok()   { echo "  [OK]  $*"; }
ko()   { echo "  [ERRORE] $*"; exit 1; }
step() { echo; echo "== $*"; }
esposizione() { systemd-analyze security "$UNIT" --no-pager 2>&1 | tail -1 | sed 's/.*: //'; }
# valore EFFETTIVO di una direttiva per php-fpm (letto in variabile: niente SIGPIPE con pipefail)
fpm_ini() { local all; all="$(php-fpm8.5 -i 2>&1)"; awk -v k="$1" '$1==k {print $3; exit}' <<<"$all"; }
# test di uso vero cronometrato: stampa i secondi, esce col codice del test
cronometra() { local t0 t1 rc=0; t0=$(date +%s.%N); bash "$WORK/test-uso-vero.sh" > "$1" 2>&1 || rc=$?
               t1=$(date +%s.%N); awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.1f", b-a}'; return $rc; }
# processo di prova nella stessa gabbia MDWE (utente dinamico, niente rete) — NON tocca php-fpm
in_gabbia() { systemd-run --quiet --wait --pipe --collect -p DynamicUser=yes -p PrivateNetwork=yes "$@" 2>&1; }

echo "applica-strato1.sh v2 — modo: ${MODE:-?} — $(date -u '+%F %T') UTC"
[ "$MODE" = prova ] || [ "$MODE" = applica ] || ko "uso: $0 prova|applica"

step "1. Controlli preliminari"
[ "$(id -u)" -eq 0 ] && [ "$HOME" = /root ] || ko "serve sudo -i (HOME=$HOME)"
ok "root con sudo -i"
systemctl is-active --quiet "$UNIT" || ko "$UNIT non attivo"
[ ! -e "$DIR" ] || ko "$DIR esiste già (drop-in rimasto da una prova?)"
[ -z "$(systemctl show "$UNIT" -p DropInPaths --value)" ] || ko "$UNIT ha già drop-in"
[ ! -e "$INI" ] || ko "$INI esiste già"
[ ! -e /var/lib/php-fpm-guardiano ] || ko "/var/lib/php-fpm-guardiano esiste: resti del vecchio guardiano 48 h?"
ok "base pulita: nessun drop-in, nessun ini di pcre, niente guardiano 48 h"
systemctl is-active --quiet php-fpm-guardiano.timer || ko "guardiano generico NON attivo"
[ "$(sha256sum "$GUARD" | cut -d' ' -f1)" = "$GUARD_SHA" ] || ko "guardiano: sha diverso da quello atteso"
[ ! -e "$PAUSA" ] || ko "il guardiano è GIÀ in pausa: un altro lavoro in corso? (rm $PAUSA se è un residuo)"
ok "guardiano generico attivo, sha atteso, non in pausa"
P="$(pgrep -x borg || true)$(pgrep -x aide || true)"
[ -z "$P" ] || ko "borg o aide in esecuzione (backup/controllo notturno): riprovare più tardi"
ok "nessun backup o AIDE in corso"
command -v php8.5 >/dev/null && command -v php-fpm8.5 >/dev/null && command -v python3 >/dev/null || ko "manca php8.5, php-fpm8.5 o python3"
install -d -m 700 "$WORK"
cp -- "$PKG/10-krasty-strato1.conf" "$PKG/99-krasty-pcre-jit.ini" "$WORK"/
cp -- "$TEST" "$WORK/test-uso-vero.sh"
GOT="$(cd "$WORK" && sha256sum 10-krasty-strato1.conf 99-krasty-pcre-jit.ini test-uso-vero.sh)"
[ "$GOT" = "$ATTESI" ] || { echo "$GOT"; ko "sha del pacchetto diversi da quelli attesi"; }
ok "pacchetto verificato (3 file, sha) e copiato in $WORK"

step "2. JIT: valori EFFETTIVI di php-fpm (MDWE è incompatibile con qualsiasi JIT)"
J="$(fpm_ini opcache.jit)"; JB="$(fpm_ini opcache.jit_buffer_size)"; PJ="$(fpm_ini pcre.jit)"
echo "     opcache.jit=$J  opcache.jit_buffer_size=$JB  pcre.jit=$PJ"
[ "$J" = disable ] && [ "$JB" = 0 ] || ko "il JIT di OPcache NON è spento: con MDWE non partirebbe"
ok "JIT di OPcache spento (dal 30/11)"
[ "$PJ" = On ] || [ "$PJ" = 1 ] || echo "  [!] pcre.jit è già '$PJ' (atteso On): lo script lo mette comunque a 0"

step "3. La gabbia MDWE su processi di PROVA (php-fpm non viene toccato)"
# il marcatore è costruito a pezzi: il traceback di Python ristampa la riga di codice (collaudo 03/12)
WX='import mmap; mmap.mmap(-1,4096,prot=mmap.PROT_READ|mmap.PROT_WRITE|mmap.PROT_EXEC); print("WX-" + "CONSENTITO")'
O0="$(in_gabbia python3 -c "$WX" || true)"
O1="$(in_gabbia -p MemoryDenyWriteExecute=yes python3 -c "$WX" || true)"
grep -q WX-CONSENTITO <<<"$O0" || { echo "$O0"; ko "controllo NEGATIVO fallito: memoria W+X negata anche SENZA MDWE?"; }
grep -q '^PermissionError' <<<"$O1" && ! grep -q WX-CONSENTITO <<<"$O1" || { echo "$O1"; ko "controllo POSITIVO fallito: MDWE non blocca la memoria W+X"; }
ok "senza MDWE la memoria W+X è consentita, con MDWE è NEGATA (la gabbia funziona)"
RE='var_dump(preg_match("/a+b/", "xaab"));'
O2="$(in_gabbia -p MemoryDenyWriteExecute=yes php8.5 -d pcre.jit=1 -d display_errors=stderr -r "$RE" || true)"
O3="$(in_gabbia -p MemoryDenyWriteExecute=yes php8.5 -d pcre.jit=0 -d display_errors=stderr -r "$RE" || true)"
echo "$O2" | sed 's/^/     jit=1 in gabbia: /'
echo "$O3" | sed 's/^/     jit=0 in gabbia: /'
grep -qi 'JIT' <<<"$O2" || ko "PREVISIONE SMENTITA: PHP con pcre.jit=1 in gabbia NON avvisa → forse pcre.jit=0 non serve; fermarsi e ridecidere"
grep -q 'int(1)' <<<"$O3" && ! grep -qi 'JIT\|warning' <<<"$O3" || ko "PHP con pcre.jit=0 in gabbia non funziona come previsto"
ok "previsione confermata: pcre.jit=1 + MDWE = warning; pcre.jit=0 + MDWE = regex OK senza warning"

step "4. Sintassi"
T="$(mktemp -d)"; cp /usr/lib/systemd/system/$UNIT "$T/"; mkdir "$T/$UNIT.d"; cp "$WORK/10-krasty-strato1.conf" "$T/$UNIT.d/"
VER="$(SYSTEMD_UNIT_PATH="$T:" systemd-analyze verify "$T/$UNIT" 2>&1 || true)"; rm -rf "$T"
if grep -qiE 'unknown|invalid|failed to parse|ignoring' <<<"$VER"; then echo "$VER"; ko "systemd-analyze verify segnala problemi nel drop-in"; fi
ok "drop-in: systemd-analyze verify pulito"
php-fpm8.5 -t >/dev/null 2>&1 || ko "php-fpm8.5 -t fallisce GIÀ sulla base"
ok "php-fpm8.5 -t sulla base: OK"

step "5. Misure PRIMA + test di uso vero sulla base"
E0="$(esposizione)"; echo "     esposizione PRIMA: $E0"
S0="$(cronometra "$WORK/test-base.log")" || { cat "$WORK/test-base.log"; ko "il test fallisce già sulla base: mi fermo"; }
ok "test di uso vero sulla base: TUTTO OK in ${S0} s"

if [ "$MODE" = prova ]; then rm -rf "$WORK"; echo; echo "PROVA finita: nessuna modifica (guardiano mai messo in pausa)."; exit 0; fi

step "6. Backup e rollback"
tar czf "$BACKUP" -C / etc/php/8.5/fpm/conf.d etc/php/8.5/mods-available/opcache.ini
gzip -t "$BACKUP" || ko "backup corrotto"
ok "backup: $BACKUP ($(du -h "$BACKUP" | cut -f1), gzip -t OK)"
cat > "$ROLLBACK" <<RB
#!/bin/bash
# Rollback di applica-strato1.sh v2 ($TS): toglie drop-in e ini di pcre, riavvia php-fpm
set -uo pipefail
mkdir -p /run/php-fpm-guardiano; touch $PAUSA; trap 'rm -f $PAUSA' EXIT
rm -f "$DROPIN" "$INI"
rmdir "$DIR" 2>/dev/null
systemctl daemon-reload
systemctl restart $UNIT; sleep 4
echo "php-fpm: \$(systemctl is-active $UNIT), drop-in: '\$(systemctl show $UNIT -p DropInPaths --value)'"
curl -sS -o /dev/null -w 'status.php: %{http_code}\n' -H '$H' --max-time 15 http://127.0.0.1:8080/status.php
RB
chmod 700 "$ROLLBACK"; bash -n "$ROLLBACK"
ok "rollback: $ROLLBACK"
CREATA_PAUSA=0
fine() { if [ "$CREATA_PAUSA" = 1 ]; then rm -f "$PAUSA" && echo "  [OK]  pausa del guardiano TOLTA"; fi; return 0; }
trap fine EXIT
annulla() { trap - ERR; echo "  !!! $* → ROLLBACK AUTOMATICO"
            journalctl -u "$UNIT" --since "-5min" --no-pager 2>&1 | grep -iE 'error|warning|denied|jit' | tail -20 | sed 's/^/     /' || true
            bash "$ROLLBACK" || true; exit 1; }
trap 'annulla "errore inatteso alla riga $LINENO"' ERR

step "7. Pausa del guardiano"
install -d -m 700 /run/php-fpm-guardiano
touch "$PAUSA"; CREATA_PAUSA=1
ok "guardiano in pausa (verrà tolta alla fine, anche in caso di errore)"

step "8. Installazione e riavvio di php-fpm"
install -m 644 "$WORK/99-krasty-pcre-jit.ini" "$INI"
php-fpm8.5 -t >/dev/null 2>&1 || annulla "php-fpm8.5 -t fallisce con l'ini di pcre"
[ "$(fpm_ini pcre.jit)" = Off ] || [ "$(fpm_ini pcre.jit)" = 0 ] || annulla "pcre.jit EFFETTIVO non è 0"
ok "pcre.jit effettivo per FPM: $(fpm_ini pcre.jit)"
install -d -m 755 "$DIR"
install -m 644 "$WORK/10-krasty-strato1.conf" "$DROPIN"
systemctl daemon-reload
T_RESTART="$(date '+%F %T')"
FPMLOG=/var/log/php8.5-fpm.log; NL0="$(wc -l < "$FPMLOG")"
systemctl restart "$UNIT" || annulla "restart fallito"
sleep 4
systemctl is-active --quiet "$UNIT" || annulla "$UNIT non attivo"
[ "$(systemctl show "$UNIT" -p DropInPaths --value)" = "$DROPIN" ] || annulla "drop-in non caricato"
[ "$(systemctl show "$UNIT" -p MemoryDenyWriteExecute --value)" = yes ] || annulla "MDWE non effettivo"
[ "$(systemctl show "$UNIT" -p NoNewPrivileges --value)" = yes ] || annulla "NoNewPrivileges non effettivo"
MP="$(systemctl show "$UNIT" -p MainPID --value)"
ST="$(cat /proc/"$MP"/status)"
grep -qE '^NoNewPrivs:\s+1' <<<"$ST" && grep -qE '^Seccomp:\s+2' <<<"$ST" || annulla "il processo $MP non ha NoNewPrivs=1 / Seccomp=2"
ok "php-fpm attivo con lo strato 1 (PID $MP: NoNewPrivs 1, Seccomp 2, MDWE yes)"

step "9. Verifica di uso vero (2 giri a 20 s) + log"
S1="$(cronometra "$WORK/test-1.log")" || { grep -E 'FALLITO|RISULTATO' "$WORK/test-1.log"; annulla "test di uso vero fallito al giro 1"; }
ok "giro 1: TUTTO OK in ${S1} s"; sleep 20
S2="$(cronometra "$WORK/test-2.log")" || { grep -E 'FALLITO|RISULTATO' "$WORK/test-2.log"; annulla "test di uso vero fallito al giro 2"; }
ok "giro 2: TUTTO OK in ${S2} s"
JL="$(journalctl -u "$UNIT" --since "$T_RESTART" --no-pager 2>&1)"
FL="$(tail -n +"$((NL0+1))" "$FPMLOG")"
if grep -qiE 'jit|denied|seccomp' <<<"$JL$FL"; then grep -iE 'jit|denied|seccomp' <<<"$JL$FL" | tail -10 | sed 's/^/     /'; annulla "avvisi JIT/denied/seccomp nei log dopo il restart"; fi
ok "nessun avviso JIT/denied/seccomp nel journal e in php8.5-fpm.log dopo il restart"

step "10. Il guardiano vede un sistema sano? (prova in DRY-RUN, stato temporaneo)"
PT="$(mktemp -d)"
GOUT="$(GUARDIANO_DRYRUN=1 GUARDIANO_STATO="$PT" "$GUARD" 2>&1)" || true
[ "$(cat "$PT/fallimenti" 2>/dev/null)" = 0 ] || { echo "$GOUT"; rm -rf "$PT"; annulla "il guardiano vede un problema"; }
rm -rf "$PT"
ok "guardiano: controllo sano (fallimenti=0)"
trap - ERR

step "11. Misure DOPO"
E1="$(esposizione)"
echo "     esposizione: $E0 → $E1"
echo "     test di uso vero: base ${S0} s → giri ${S1} s / ${S2} s (misura grezza: include attese fisse)"
rm -rf "$WORK"
/usr/local/bin/notify-telegram.sh "🛡️ <b>php-fpm strato 1 attivo</b>: esposizione $E0 → $E1, MDWE acceso, pcre.jit=0. Il guardiano sorveglia come sempre." \
  && ok "Telegram inviato" || echo "  [!] Telegram non inviato"
echo
echo "FATTO. Rollback a mano: bash $ROLLBACK   ·   backup: $BACKUP"
