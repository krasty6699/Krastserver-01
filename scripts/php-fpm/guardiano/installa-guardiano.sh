#!/bin/bash
# ============================================================
# installa-guardiano.sh (30/11/2026) — installa il guardiano GENERICO di php8.5-fpm
# File: /usr/local/sbin/php-fpm-guardiano.sh + php-fpm-guardiano.{service,timer} (ogni minuto).
# Prima di accenderlo, 5 prove in modalità di prova (cartella di stato temporanea):
#   negativa (sano → niente), positiva (2 guasti finti → "farei"), freno (3 restart nell'ultima ora →
#   "NON riavvio"), pausa (file pausa → niente), diagnosi (perf su un worker che lavora).
#
#   Uso (sudo -i):
#     bash ~krasty/punto1/php-fpm/guardiano/installa-guardiano.sh            # DRY-RUN
#     bash ~krasty/punto1/php-fpm/guardiano/installa-guardiano.sh applica
#   sempre con  2>&1 | tee ~krasty/punto1/php-fpm/guardiano/<dry|apply>.log
# ============================================================
set -euo pipefail
export LC_ALL=C

MODE="${1:-dry-run}"
TS="$(date +%Y%m%d-%H%M%S)"
SRC=/home/krasty/punto1/php-fpm/guardiano
WORK=/root/guardiano-$TS
GUARD=/usr/local/sbin/php-fpm-guardiano.sh
GSVC=/etc/systemd/system/php-fpm-guardiano.service
GTMR=/etc/systemd/system/php-fpm-guardiano.timer
ROLLBACK=/root/guardiano-rollback-$TS.sh
H='Host: nextkrasty.xyz'

read -r -d '' ATTESI <<'EOT' || true
20259ac1ad600192f6b6a9bff2956909bc107f0c66a9c21bf499ded82b31ff69  php-fpm-guardiano.sh
5bc667a4c8cf246835d6b519080df27ee1461b822001719dbc9ea65f0486ad2e  php-fpm-guardiano.service
f1f8a6aa2a0679d689f13302fd6634f2cf227971b791065b5f3bfa0c651d19e6  php-fpm-guardiano.timer
EOT

ok()   { echo "  [OK]  $*"; }
ko()   { echo "  [ERRORE] $*"; exit 1; }
step() { echo; echo "== $*"; }
echo "installa-guardiano.sh — modo: $MODE — $(date -u '+%F %T') UTC"
[ "$MODE" = dry-run ] || [ "$MODE" = applica ] || ko "argomento sconosciuto: $MODE"

step "1. Controlli preliminari"
[ "$(id -u)" -eq 0 ] && [ "$HOME" = /root ] || ko "serve sudo -i"
[ ! -e "$GUARD" ] && [ ! -e "$GSVC" ] && [ ! -e "$GTMR" ] || ko "guardiano già installato?"
ok "nessun guardiano installato"
systemctl is-active --quiet php8.5-fpm || ko "php8.5-fpm non attivo"
command -v perf >/dev/null || ko "manca perf"
ok "php8.5-fpm attivo, perf presente"
install -d -m 700 "$WORK"
cp -- "$SRC"/php-fpm-guardiano.sh "$SRC"/php-fpm-guardiano.service "$SRC"/php-fpm-guardiano.timer "$WORK"/
GOT="$(cd "$WORK" && sha256sum php-fpm-guardiano.sh php-fpm-guardiano.service php-fpm-guardiano.timer)"
[ "$GOT" = "$ATTESI" ] || { echo "$GOT"; ko "sha diversi da quelli attesi"; }
ok "3 file verificati (sha) e copiati in $WORK"
bash -n "$WORK/php-fpm-guardiano.sh" || ko "errore di sintassi nel guardiano"
T="$(mktemp -d)"; cp "$WORK"/php-fpm-guardiano.service "$WORK"/php-fpm-guardiano.timer "$T"/
VER="$(SYSTEMD_UNIT_PATH="$T:" systemd-analyze verify "$T/php-fpm-guardiano.service" "$T/php-fpm-guardiano.timer" 2>&1 || true)"; rm -rf "$T"
if grep -qiE 'unknown|invalid|failed to parse' <<<"$VER"; then echo "$VER"; ko "verify segnala problemi"; fi
ok "sintassi di guardiano, servizio e timer verificata"
if [ "$MODE" = dry-run ]; then rm -rf "$WORK"; echo; echo "DRY-RUN finito: nessuna modifica."; exit 0; fi

step "2. Rollback"
cat > "$ROLLBACK" <<RB
#!/bin/bash
# Rollback di installa-guardiano.sh ($TS): spegne e toglie il guardiano (log e diagnosi restano)
systemctl disable --now php-fpm-guardiano.timer
rm -f "$GTMR" "$GSVC" "$GUARD"
rm -rf /run/php-fpm-guardiano
systemctl daemon-reload
echo "guardiano tolto; restano /var/log/php-fpm-guardiano.log e /var/log/php-fpm-guardiano/"
RB
chmod 700 "$ROLLBACK"; bash -n "$ROLLBACK"
ok "rollback: $ROLLBACK"
annulla() { echo "  !!! $* → ROLLBACK"; bash "$ROLLBACK" || true; exit 1; }
trap 'annulla "errore inatteso alla riga $LINENO"' ERR

step "3. Installazione (timer ancora spento)"
install -m 700 "$WORK/php-fpm-guardiano.sh" "$GUARD"
install -m 644 "$WORK/php-fpm-guardiano.service" "$GSVC"
install -m 644 "$WORK/php-fpm-guardiano.timer" "$GTMR"
systemctl daemon-reload
ok "file installati"

step "4. Prove del guardiano (cartella di stato temporanea, niente restart, niente avvisi)"
prova() { local d; d="$(mktemp -d)"; echo "$d"; }
# 4a negativa
PT="$(prova)"; OUT="$(GUARDIANO_DRYRUN=1 GUARDIANO_STATO="$PT" "$GUARD" 2>&1)"
[ "$(cat "$PT/fallimenti")" = 0 ] && [ -z "$OUT" ] && ok "NEGATIVA: sistema sano → nessuna azione, nessun messaggio" || { echo "$OUT"; annulla "il guardiano vede un guasto su un sistema sano"; }
rm -rf "$PT"
# 4b positiva
PT="$(prova)"
O1="$(GUARDIANO_DRYRUN=1 GUARDIANO_FINTO_GUASTO=1 GUARDIANO_STATO="$PT" "$GUARD" 2>&1)"
O2="$(GUARDIANO_DRYRUN=1 GUARDIANO_FINTO_GUASTO=1 GUARDIANO_STATO="$PT" "$GUARD" 2>&1)"
if grep -q 'FALLITO (1/2)' <<<"$O1" && ! grep -q 'farei' <<<"$O1" && grep -q 'farei:' <<<"$O2"; then ok "POSITIVA: 1° guasto → aspetta, 2° di fila → farebbe diagnosi + restart"
else echo "$O1"; echo "$O2"; annulla "la prova positiva non va"; fi
rm -rf "$PT"
# 4c freno
PT="$(prova)"; ORA=$(date +%s); printf '%s\n%s\n%s\n' $((ORA-100)) $((ORA-200)) $((ORA-300)) > "$PT/restart"
GUARDIANO_DRYRUN=1 GUARDIANO_FINTO_GUASTO=1 GUARDIANO_STATO="$PT" "$GUARD" >/dev/null 2>&1
O3="$(GUARDIANO_DRYRUN=1 GUARDIANO_FINTO_GUASTO=1 GUARDIANO_STATO="$PT" "$GUARD" 2>&1)"
if grep -q 'NON riavvio' <<<"$O3" && ! grep -q 'farei' <<<"$O3"; then ok "FRENO: con 3 restart nell'ultima ora → non riavvia, chiede una persona"
else echo "$O3"; annulla "il freno non funziona"; fi
rm -rf "$PT"
# 4d pausa
PT="$(prova)"; touch "$PT/pausa"; echo 1 > "$PT/fallimenti"
O4="$(GUARDIANO_DRYRUN=1 GUARDIANO_FINTO_GUASTO=1 GUARDIANO_STATO="$PT" "$GUARD" 2>&1)"
[ -z "$O4" ] && [ "$(cat "$PT/fallimenti")" = 1 ] && ok "PAUSA: con il file pausa non fa niente (contatore intatto)" || { echo "$O4"; annulla "la pausa non funziona"; }
rm -rf "$PT"
# 4e diagnosi con perf, mentre Nextcloud lavora (richieste in parallelo per tenere occupato un worker)
PT="$(prova)"
( for i in $(seq 1 40); do curl -sS -o /dev/null -H "$H" --max-time 10 http://127.0.0.1:8080/status.php; done ) & CARICO=$!
sleep 0.5
O5="$(GUARDIANO_SOLO_DIAG=1 GUARDIANO_STATO="$PT" "$GUARD" 2>&1)"
wait "$CARICO" || true
D="$(grep -oE '/var/log/php-fpm-guardiano/diag-[0-9-]+\.txt' <<<"$O5" | tail -1)"
[ -n "$D" ] && [ -f "$D" ] || { echo "$O5"; annulla "la diagnosi di prova non ha scritto il file"; }
echo "     --- estratto di $D:"; { sed -n '1,4p;/== perf/,/== \/var\/log/p' "$D" | head -30 | sed 's/^/     /'; } || true   # pipefail+ERR: niente SIGPIPE fatale
if grep -qiE 'permission denied|not permitted|failed to open|No permission' "$D"; then annulla "perf non ha i permessi"; fi
grep -q '== perf' "$D" && ok "DIAGNOSI: file scritto, perf ha girato senza errori di permessi" || annulla "sezione perf assente"
rm -rf "$PT"
systemctl is-active --quiet php8.5-fpm || annulla "php8.5-fpm non attivo dopo le prove"
ok "php8.5-fpm ancora attivo (le prove non l'hanno toccato)"

step "5. Accensione"
trap - ERR
systemctl enable --now php-fpm-guardiano.timer
sleep 45   # OnActiveSec=30s: il primo giro parte 30 s dopo l'accensione
systemctl is-active --quiet php-fpm-guardiano.timer || annulla "timer non attivo"
R="$(systemctl show php-fpm-guardiano.service -p Result --value)"; X="$(systemctl show php-fpm-guardiano.service -p ExecMainStatus --value)"
FINE="$(systemctl show php-fpm-guardiano.service -p ExecMainExitTimestamp --value)"
[ -n "$FINE" ] && [ "$R" = success ] && [ "$X" = 0 ] || annulla "il primo giro vero del guardiano non è andato (Result=$R status=$X fine='$FINE')"
ok "timer attivo; primo giro vero del guardiano finito alle $FINE: Result=$R, uscita $X"
/usr/local/bin/notify-telegram.sh "🛡️ <b>Guardiano di php-fpm attivo</b>: ogni minuto controlla Nextcloud. Se resta bloccato 2 minuti: diagnosi con perf, riavvio di php-fpm e avviso qui (max 3 riavvii/ora)." && ok "messaggio Telegram inviato" || echo "  [!] Telegram non inviato"
rm -rf "$WORK"
echo
echo "FATTO. Rollback: bash $ROLLBACK"
echo "Pausa durante i lavori: install -d -m 700 /run/php-fpm-guardiano; touch /run/php-fpm-guardiano/pausa  (togliere dopo!)"
echo "Log: /var/log/php-fpm-guardiano.log · journalctl -t php-fpm-guardiano · diagnosi in /var/log/php-fpm-guardiano/"
