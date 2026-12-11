#!/bin/bash
# ============================================================
# applica-strato2a.sh v1 (07/12/2026) — sandbox di php8.5-fpm, strato 2a (disco)
#   ProtectSystem=full + ProtectHome=yes + PrivateTmp=yes, in un secondo drop-in accanto allo strato 1.
#
#   Uso (sudo -i):
#     bash /home/krasty/punto1/php-fpm/strato2/2a/applica-strato2a.sh prova 2>&1 | tee /home/krasty/punto1/php-fpm/strato2/2a/prova.log
#     bash /home/krasty/punto1/php-fpm/strato2/2a/applica-strato2a.sh applica 2>&1 | tee /home/krasty/punto1/php-fpm/strato2/2a/applica.log
#   prova   = controlli, gabbia provata su processi usa e getta, test veri sulla base. php-fpm non viene toccato
#             (la sonda SENZA gabbia crea e toglie subito un file vuoto in /etc e in /usr: serve da controllo negativo).
#   applica = rollback pronto (automatico se qualcosa fallisce), pausa del guardiano, restart, la gabbia
#             verificata DENTRO il processo vero (nel suo spazio di mount), poi i test veri.
# ============================================================
set -euo pipefail
export LC_ALL=C
MODE="${1:-}"; TS="$(date +%Y%m%d-%H%M%S)"
UNIT=php8.5-fpm.service; DIR=/etc/systemd/system/php8.5-fpm.service.d
D1=$DIR/10-krasty-strato1.conf; D2=$DIR/20-krasty-strato2a.conf
PKG=/home/krasty/punto1/php-fpm/strato2/2a; TEST=/home/krasty/punto1/php-fpm/test-uso-vero.sh
GUARD=/usr/local/sbin/php-fpm-guardiano.sh; PAUSA=/run/php-fpm-guardiano/pausa
NCLOG=/var/www/nextcloud/data/nextcloud.log; FPMLOG=/var/log/php8.5-fpm.log
NOTIFY=/usr/local/bin/notify-telegram.sh
WORK=/root/strato2a-$TS; ROLLBACK=/root/php-fpm-strato2a-rollback-$TS.sh; SEGNO=krasty-prova-2a-$TS
read -r -d '' ATTESI <<'EOT' || true
50c7be9c4cc382d61b6d9b95eddd02454416ae315e4edd0172a2f393fcb4da9d  20-krasty-strato2a.conf
2d62639beae56f96fe818bc3e18b44ddf53e360688a202f0785f44d3b0f0d2d6  test-disco.sh
165c92fe7379e4e7ade359a696763ff2d6b80d492835a33abfd736fdb0b81e3b  test-uso-vero.sh
EOT
S1_SHA=5bd7430327e9d0e9b2e57b27fb347b066d03b5b01ceb4aa1c130ba96fe4854be
GUARD_SHA=e4bc95442db65c8132fa20976104773a50ed81419a100887b66bb4a8f74440f7

ok()   { echo "  [OK]  $*"; }
ko()   { echo "  [ERRORE] $*"; exit 1; }
step() { echo; echo "== $*"; }
info() { echo "     $*"; }
esposizione() { local o; o="$(systemd-analyze security "$UNIT" --no-pager 2>&1)"; tail -n 1 <<<"$o" | sed 's/.*: //'; }
righe() { if [ -f "$1" ]; then wc -l < "$1"; else echo 0; fi; }
in_gabbia() { systemd-run --quiet --wait --pipe --collect "$@" 2>&1; }
# SONDA: cosa può fare un processo su /etc, /usr, /home, /tmp. Stampa 4 parole; i file creati vengono tolti subito.
SONDA='r=""
for d in /etc /usr; do if (: > $d/'$SEGNO') 2>/dev/null; then rm -f $d/'$SEGNO'; r="$r scrive"; else r="$r negato"; fi; done
if [ -n "$(ls -A /home 2>/dev/null)" ]; then r="$r vede"; else r="$r cieco"; fi
if [ -e /tmp/'$SEGNO' ]; then r="$r comune"; else r="$r privata"; fi
echo "SONDA$r"'
LIBERO="SONDA scrive scrive vede comune"; CHIUSO="SONDA negato negato cieco privata"
test_veri() {   # $1 = etichetta dei log
    bash "$WORK/test-uso-vero.sh" > "$WORK/$1-uso.log" 2>&1 || { grep -E 'FALLITO|RISULTATO' "$WORK/$1-uso.log" | sed 's/^/     /'; return 1; }
    bash "$WORK/test-disco.sh" > "$WORK/$1-disco.log" 2>&1 || { grep -E 'FALLITO|RISULTATO|manca' "$WORK/$1-disco.log" | sed 's/^/     /'; return 1; }
}

echo "applica-strato2a.sh v1 — modo: ${MODE:-?} — $(date -u '+%F %T') UTC"
[ "$MODE" = prova ] || [ "$MODE" = applica ] || ko "uso: $0 prova|applica"
PULISCI=()
fine() { local p; rm -f "/tmp/$SEGNO"; for p in "${PULISCI[@]}"; do rm -rf "$p"; done; return 0; }
trap fine EXIT

step "1. Controlli preliminari"
[ "$(id -u)" -eq 0 ] && [ "$HOME" = /root ] || ko "serve sudo -i (HOME=$HOME)"
systemctl is-active --quiet "$UNIT" || ko "$UNIT non attivo"
[ "$(sha256sum "$D1" | cut -d' ' -f1)" = "$S1_SHA" ] || ko "lo strato 1 non è quello atteso: $D1"
[ ! -e "$D2" ] || ko "$D2 esiste già"
[ "$(systemctl show "$UNIT" -p DropInPaths --value)" = "$D1" ] || ko "drop-in inattesi: $(systemctl show "$UNIT" -p DropInPaths --value)"
ok "strato 1 presente e intatto, strato 2a assente"
systemctl is-active --quiet php-fpm-guardiano.timer || ko "guardiano NON attivo"
[ "$(sha256sum "$GUARD" | cut -d' ' -f1)" = "$GUARD_SHA" ] || ko "guardiano: sha diverso da quello atteso"
[ ! -e "$PAUSA" ] || ko "il guardiano è già in pausa: un altro lavoro in corso?"
ok "guardiano attivo, sha atteso, non in pausa"
P="$(pgrep -x borg || true)$(pgrep -x aide || true)"; [ -z "$P" ] || ko "backup o AIDE in corso: riprovare dopo"
install -d -m 700 "$WORK"; PULISCI+=("$WORK")
cp -- "$PKG/20-krasty-strato2a.conf" "$PKG/test-disco.sh" "$WORK/"; cp -- "$TEST" "$WORK/test-uso-vero.sh"
(cd "$WORK" && sha256sum -c --quiet <<<"$ATTESI") || ko "sha del pacchetto diversi da quelli collaudati"
ok "nessun backup o AIDE in corso, pacchetto verificato (3 file)"

step "2. La gabbia su processi di PROVA (php-fpm non viene toccato)"
: > "/tmp/$SEGNO"                        # un file nella /tmp comune: dentro la gabbia NON si deve vedere
O0="$(in_gabbia /bin/sh -c "$SONDA" || true)"
O1="$(in_gabbia -p ProtectSystem=full -p ProtectHome=yes -p PrivateTmp=yes /bin/sh -c "$SONDA" || true)"
rm -f "/tmp/$SEGNO"
info "(ordine: /etc /usr /home /tmp)"; info "senza gabbia: $O0"; info "con gabbia:   $O1"
[ "$O0" = "$LIBERO" ] || ko "controllo NEGATIVO: senza gabbia mi aspettavo '$LIBERO'"
[ "$O1" = "$CHIUSO" ] || ko "controllo POSITIVO: con la gabbia mi aspettavo '$CHIUSO'"
ok "la sonda distingue i due casi e la gabbia chiude tutti e quattro"

step "3. Sintassi e previsione dell'esposizione"
T="$(mktemp -d -p /tmp)"; PULISCI+=("$T"); cp "/usr/lib/systemd/system/$UNIT" "$T/"; mkdir "$T/$UNIT.d"; cp "$D1" "$WORK/20-krasty-strato2a.conf" "$T/$UNIT.d/"
VER="$(SYSTEMD_UNIT_PATH="$T:" systemd-analyze verify "$T/$UNIT" 2>&1 || true)"
VER="$(grep -iE 'php8.5-fpm|krasty' <<<"$VER" || true)"      # in variabile: con grep|grep -q il SIGPIPE farebbe passare tutto
if grep -qiE 'unknown|invalid|failed to parse|ignoring' <<<"$VER"; then echo "$VER"; ko "systemd-analyze verify segnala problemi"; fi
PO="$(systemd-analyze security --offline=true "$T/$UNIT" --no-pager 2>&1 || true)"
php-fpm8.5 -t >/dev/null 2>&1 || ko "php-fpm8.5 -t fallisce già adesso"
E0="$(esposizione)"
ok "drop-in valido; esposizione ora: $E0 — prevista: $(tail -n 1 <<<"$PO" | sed 's/.*: //')"

step "4. Test veri sulla BASE (WebDAV, OCS, login, file da 3 MB, anteprima)"
if bash "$WORK/test-disco.sh" --positivo >/dev/null 2>&1; then ko "test-disco è CIECO: passa anche con la password sbagliata"; fi
test_veri base || ko "i test falliscono già sulla base: mi fermo"
ok "password sbagliata → fallisce (il test non è cieco); password giusta → TUTTO OK"
grep -hE '3 MB|anteprima' "$WORK/base-disco.log" | sed 's/^/   /'

if [ "$MODE" = prova ]; then step "FINE PROVA — php-fpm non toccato, guardiano mai messo in pausa."; exit 0; fi

step "5. Rollback"
cat > "$ROLLBACK" <<RB
#!/bin/bash
# rollback dello strato 2a ($TS): toglie SOLO il suo drop-in, lo strato 1 resta
set -uo pipefail
mkdir -p "$(dirname "$PAUSA")"; touch "$PAUSA"; trap 'rm -f "$PAUSA"' EXIT
rm -f "$D2"
systemctl daemon-reload; systemctl restart $UNIT; sleep 4
echo "php-fpm: \$(systemctl is-active $UNIT), drop-in: \$(systemctl show $UNIT -p DropInPaths --value)"
curl -sS -o /dev/null -w 'status.php: %{http_code}\n' -H 'Host: nextkrasty.xyz' --max-time 15 http://127.0.0.1:8080/status.php
RB
chmod 700 "$ROLLBACK"; bash -n "$ROLLBACK" || ko "rollback con errori di sintassi"
ok "rollback: $ROLLBACK (niente da salvare: lo strato 2a aggiunge un solo file)"
FATTO=0
fine2() {
    local rc=$?
    if [ "$FATTO" = 0 ]; then
        echo; echo "  [ERRORE] qualcosa è fallito (rc $rc): ROLLBACK AUTOMATICO"
        journalctl -u "$UNIT" --since "-5min" --no-pager -o cat 2>&1 | grep -iE 'error|denied|read-only|failed' | tail -n 10 | sed 's/^/     /' || true
        bash "$ROLLBACK" || true
    fi
    rm -f "$PAUSA"; echo "  [OK]  pausa del guardiano tolta"; fine
}
trap fine2 EXIT

step "6. Pausa del guardiano, installazione, riavvio di php-fpm"
install -d -m 700 "$(dirname "$PAUSA")"; touch "$PAUSA"
N1="$(righe "$NCLOG")"; N2="$(righe "$FPMLOG")"; T0="$(date '+%F %T')"
install -o root -g root -m 644 "$WORK/20-krasty-strato2a.conf" "$D2"
systemctl daemon-reload; systemctl restart "$UNIT"; sleep 4
systemctl is-active --quiet "$UNIT" || ko "$UNIT non attivo dopo il restart"
for a in ProtectSystem=full ProtectHome=yes PrivateTmp=yes MemoryDenyWriteExecute=yes NoNewPrivileges=yes; do
    v="$(systemctl show "$UNIT" -p "${a%%=*}" --value)"; [ "$v" = "${a#*=}" ] || ko "valore effettivo di ${a%%=*}: '$v', atteso '${a#*=}'"
done
ok "attivo; valori effettivi giusti (strato 2a, e lo strato 1 è ancora lì)"

step "7. La gabbia vista DAL PROCESSO VERO (dentro il suo spazio di mount)"
MP="$(systemctl show "$UNIT" -p MainPID --value)"; W="$(pgrep -P "$MP" | sed -n 1p)"; [ -n "$W" ] || ko "nessun worker"
: > "/tmp/$SEGNO"
for p in "$MP" "$W"; do
    O="$(nsenter -t "$p" -m -- /bin/sh -c "$SONDA" 2>&1 || true)"; info "PID $p: $O"
    [ "$O" = "$CHIUSO" ] || ko "il processo $p non è nella gabbia prevista"
done
rm -f "/tmp/$SEGNO"
ok "master e worker: /etc e /usr in sola lettura, /home invisibile, /tmp privata"

step "8. Test veri con la gabbia (2 giri) e log"
test_veri giro1 || ko "test falliti al giro 1"; ok "giro 1: TUTTO OK"; sleep 20
test_veri giro2 || ko "test falliti al giro 2"; ok "giro 2: TUTTO OK"
NUOVI="$( { tail -n +"$((N1+1))" "$NCLOG"; tail -n +"$((N2+1))" "$FPMLOG"; journalctl -u "$UNIT" --since "$T0" --no-pager -o cat; } 2>&1 || true )"
CATTIVI="$(grep -iE 'read-only file system|permission denied|failed to open stream|unable to create temporary|seccomp' <<<"$NUOVI" || true)"
[ -z "$CATTIVI" ] || { cut -c1-220 <<<"$CATTIVI" | tail -n 5 | sed 's/^/     /'; ko "errori di disco nei log dopo il riavvio"; }
ok "nessun errore di disco in nextcloud.log, php8.5-fpm.log e journal"
PT="$(mktemp -d -p /tmp)"; PULISCI+=("$PT")
GUARDIANO_DRYRUN=1 GUARDIANO_STATO="$PT" "$GUARD" >/dev/null 2>&1 || true
[ "$(cat "$PT/fallimenti" 2>/dev/null)" = 0 ] || ko "il guardiano vede un problema"
ok "guardiano: controllo sano"
E1="$(esposizione)"; FATTO=1

step "FATTO — esposizione: $E0 → $E1"
"$NOTIFY" "🛡️ <b>php-fpm: capa 2a activa</b> en krastserver-01\nExposición: $E0 → $E1\n/etc y /usr de solo lectura, /home invisible, /tmp privada" >/dev/null \
    && ok "Telegram inviato" || echo "  [!] Telegram non inviato"
info "Rollback a mano: bash $ROLLBACK"
