#!/bin/bash
# ============================================================
# disabilita-jit.sh (30/11/2026) — spegne il JIT di OPcache per php8.5-fpm (OPcache resta acceso)
# Perché: blocchi di Nextcloud il 29/11 18:26 e il 30/11 ~00:11, entrambi MINUTI dopo un restart di
# php-fpm, il secondo SENZA nessuna sandbox (che quindi è innocente): tutti i 20 worker in stato R,
# 1 thread ciascuno, nessuna syscall (strace muto), "pm.max_children reached" nel log di php-fpm.
# Sospettato principale: il JIT a tracciamento (opcache.jit=1255) di PHP 8.5.4 (build 19/11/2026):
# compila i percorsi "caldi" dopo 127 chiamate (jit_hot_func) = minuti dopo il restart; un bug di
# compilazione produce un ciclo infinito senza syscall. Per Nextcloud (I/O e database) il JIT
# serve poco; senza JIT si potrà anche attivare MemoryDenyWriteExecute nella sandbox.
#
#   Uso (sudo -i):
#     bash ~krasty/punto1/php-fpm/disabilita-jit.sh            # DRY-RUN
#     bash ~krasty/punto1/php-fpm/disabilita-jit.sh applica
#   sempre con  2>&1 | tee ~krasty/punto1/php-fpm/<dry|apply>-jit.log
# ============================================================
set -euo pipefail
export LC_ALL=C

MODE="${1:-dry-run}"
TS="$(date +%Y%m%d-%H%M%S)"
INI=/etc/php/8.5/mods-available/opcache.ini
SHA_ATTESO=18216aadf7a1479aec44ad4e0785c7137153c1e1ad72903244df6f0b7474835c
UNIT=php8.5-fpm.service
TEST=/home/krasty/punto1/php-fpm/test-uso-vero.sh
TEST_SHA=165c92fe7379e4e7ade359a696763ff2d6b80d492835a33abfd736fdb0b81e3b
BACKUP=/root/opcache-jit-pre-$TS.tar.gz
ROLLBACK=/root/opcache-jit-rollback-$TS.sh

ok()   { echo "  [OK]  $*"; }
ko()   { echo "  [ERRORE] $*"; exit 1; }
step() { echo; echo "== $*"; }
effettivi() { php-fpm8.5 -i 2>&1 | grep -E '^opcache\.(enable|jit|jit_buffer_size) ' ; }

echo "disabilita-jit.sh — modo: $MODE — $(date -u '+%F %T') UTC"
[ "$MODE" = dry-run ] || [ "$MODE" = applica ] || ko "argomento sconosciuto: $MODE"

step "1. Controlli preliminari"
[ "$(id -u)" -eq 0 ] && [ "$HOME" = /root ] || ko "serve sudo -i"
[ "$(sha256sum "$INI" | cut -c1-64)" = "$SHA_ATTESO" ] || ko "$INI è cambiato rispetto a quello letto il 30/11: mi fermo"
ok "opcache.ini identico a quello atteso (sha ${SHA_ATTESO:0:16}…)"
[ "$(grep -cx 'opcache.jit=1255' "$INI" || true)" = 1 ] && [ "$(grep -cx 'opcache.jit_buffer_size=128M' "$INI" || true)" = 1 ] || ko "righe del JIT non trovate esattamente una volta"
ok "righe opcache.jit=1255 e opcache.jit_buffer_size=128M presenti una volta"
[ "$(sha256sum "$TEST" | cut -c1-64)" = "$TEST_SHA" ] || ko "test-uso-vero.sh non è quello atteso"
systemctl is-active --quiet "$UNIT" || ko "$UNIT non attivo"
echo "     valori EFFETTIVI ora (php-fpm8.5 -i):"; effettivi | sed 's/^/       /'
EFF="$(effettivi)"
grep -q '^opcache.jit => 1255' <<<"$EFF" || ko "il JIT effettivo non è 1255: il file non è quello che conta?"
ok "il JIT effettivo è 1255 (confermato che conta questo file)"

NUOVO="$(mktemp /root/opcache.ini.nuovo.XXXXXX)"
awk '
  $0=="opcache.jit=1255" {
    print "; 30/11/2026: JIT SPENTO (sospettato dei blocchi di php-fpm del 29/11 e 30/11: worker in ciclo infinito"
    print "; senza syscall minuti dopo un restart). Prima: opcache.jit=1255 / opcache.jit_buffer_size=128M"
    print "opcache.jit=disable"; next }
  $0=="opcache.jit_buffer_size=128M" { print "opcache.jit_buffer_size=0"; next }
  { print }' "$INI" > "$NUOVO"
DIFF="$(diff "$INI" "$NUOVO" || true)"
echo "     modifica:"; echo "$DIFF" | sed 's/^/       /'
[ "$(grep -c '^<' <<<"$DIFF")" = 2 ] && [ "$(grep -c '^>' <<<"$DIFF")" = 4 ] || { rm -f "$NUOVO"; ko "diff inatteso"; }
ok "diff: 2 righe tolte, 4 aggiunte (2 commenti + 2 valori)"
OUT="$(php-fpm8.5 -t -c /etc/php/8.5/fpm/php.ini 2>&1 || true)"
grep -qi 'test is successful' <<<"$OUT" || { echo "$OUT"; rm -f "$NUOVO"; ko "php-fpm8.5 -t (configurazione attuale) non OK"; }
ok "php-fpm8.5 -t: configurazione attuale valida"

if [ "$MODE" = dry-run ]; then rm -f "$NUOVO"; echo; echo "DRY-RUN finito: nessuna modifica."; exit 0; fi

step "2. Backup e rollback"
tar czf "$BACKUP" "$INI"; gzip -t "$BACKUP"; chmod 600 "$BACKUP"
ELENCO="$(tar tzf "$BACKUP")"; grep -qx 'etc/php/8.5/mods-available/opcache.ini' <<<"$ELENCO" || ko "backup incompleto"
cat > "$ROLLBACK" <<RB
#!/bin/bash
# Rollback di disabilita-jit.sh ($TS): rimette il JIT com'era e riavvia php-fpm
set -euo pipefail
tar xzf "$BACKUP" -C /
systemctl restart $UNIT; sleep 3
php-fpm8.5 -i 2>&1 | grep -E '^opcache\.(jit|jit_buffer_size) '
curl -sS -o /dev/null -w 'status.php: %{http_code}\n' -H 'Host: nextkrasty.xyz' --max-time 15 http://127.0.0.1:8080/status.php
RB
chmod 700 "$ROLLBACK"; bash -n "$ROLLBACK"
ok "backup $BACKUP — rollback $ROLLBACK"
annulla() { echo "  !!! $* → ROLLBACK AUTOMATICO"; bash "$ROLLBACK" || true; exit 1; }

step "3. Modifica e riavvio di php-fpm"
chown root:root "$NUOVO"; chmod 644 "$NUOVO"; mv -- "$NUOVO" "$INI"
OUT="$(php-fpm8.5 -t 2>&1 || true)"; grep -qi 'test is successful' <<<"$OUT" || annulla "php-fpm8.5 -t fallito dopo la modifica"
systemctl restart "$UNIT" || annulla "restart fallito"
sleep 3
systemctl is-active --quiet "$UNIT" || annulla "$UNIT non attivo"
ok "php-fpm riavviato"

step "4. Verifiche"
EFF="$(effettivi)"; echo "$EFF" | sed 's/^/       /'
grep -q '^opcache.jit => disable' <<<"$EFF" && grep -q '^opcache.jit_buffer_size => 0' <<<"$EFF" || annulla "il JIT effettivo non risulta spento"
grep -q '^opcache.enable => On' <<<"$EFF" || annulla "OPcache risulta spento (doveva restare acceso)"
ok "valori EFFETTIVI: JIT disable, buffer 0, OPcache acceso"
bash "$TEST" > /root/jit-test-$TS.log 2>&1 || { grep -E 'FALLITO|RISULTATO' /root/jit-test-$TS.log; annulla "test di uso vero fallito"; }
ok "test di uso vero: TUTTO OK"
rm -f /root/jit-test-$TS.log
echo
echo "FATTO. JIT spento. Backup $BACKUP — rollback: bash $ROLLBACK"
echo "Il vero esame: nessun blocco dopo i prossimi riavvii di php-fpm (prima: 2 su ~30 riavvii in 6 ore)."
