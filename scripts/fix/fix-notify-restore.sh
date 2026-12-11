#!/bin/bash
# ES: Corrige dos debilidades encontradas al revisar el código para publicarlo: token de Telegram visible en ps, y umask en la prueba de restauración.
# ES: Control positivo: un observador cuenta el token en las líneas de comandos de todos los procesos (script viejo > 0, nuevo = 0).
# EN: Fixes two weaknesses found while reviewing the code for publication: Telegram token visible in ps, and umask in the restore test.
# EN: Positive control: an observer counts the token in every process command line (old script > 0, new = 0).
# IT: Corregge due debolezze trovate rivedendo il codice per pubblicarlo: token Telegram visibile in ps, e umask nel test di ripristino.
# IT: Controllo positivo: un osservatore conta il token nelle righe di comando di tutti i processi (vecchio script > 0, nuovo = 0).
# ----------------------------------------------------------------------
# =====================================================================
# fix-notify-restore.sh (24/11/2026) — due correzioni trovate nella revisione per il repo pubblico
#  1) notify-telegram.sh v2: l'URL con il token arriva a curl via STDIN (-K -).
#     Prima stava sulla riga di comando: leggibile da ogni utente in /proc/<pid>/cmdline.
#  2) restore-test.sh: umask 077 (la cartella /tmp/restore-test-* lasciata dopo un test fallito
#     contiene config.php estratto).
# Uso (sudo -i):
#   bash ~krasty/punto1/fix-notify/fix-notify-restore.sh            -> DRY-RUN (mostra le differenze)
#   bash ~krasty/punto1/fix-notify/fix-notify-restore.sh --apply    -> applica (3 messaggi Telegram di prova)
#   sempre con:  2>&1 | tee ~krasty/punto1/fix-notify/fix.log
# =====================================================================
set -uo pipefail
set +H
MODE=dry; [ "${1:-}" = "--apply" ] && MODE=apply
TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/fix-notify
PRIV=/root/fix-notify-$TS
BK=/root/fix-notify-pre-$TS.tar.gz
RB=/root/fix-notify-rollback-$TS.sh
N=/usr/local/bin/notify-telegram.sh
R=/usr/local/bin/restore-test.sh
SHA_N_OLD=985ac12e6873015afb48abc205ba8b35799c67961e07a8c6e7fc756717b457f9
SHA_R_OLD=04acc5544ba82f6a770b72964b6ba2e7cb20725b770767013409896705c53a71
SHA_N_NEW=0c06a2f408b18b66990a962929ec1c350dea6a9dd1e72ab05529cdb14cd76a79
SHA_R_NEW=7a39358e2ae88a5c8f6c9d57888c52ab7874ffeb2e739fd0f38ab810707d78a0
say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; exit 1; }
sha(){ sha256sum "$1" | cut -d' ' -f1; }

# Conta quante volte, in ~5 s, un token Telegram compare nella riga di comando di QUALSIASI processo.
# Stampa solo il numero: il contenuto non viene mai mostrato.
osserva() {
  local n=0 i
  for i in $(seq 1 100); do
    grep -qaE 'bot[0-9]{8,10}:' /proc/[0-9]*/cmdline 2>/dev/null && n=$((n + 1))
    sleep 0.05
  done
  echo "$n"
}

say "=== fix-notify-restore.sh  modalità: $MODE ==="
# ---------- CONTROLLI PRELIMINARI ----------
[ "$(id -u)" -eq 0 ] || die "serve root (sudo -i)"
[ "$HOME" = /root ] || die "usa 'sudo -i' (regola K)"
[ "$(hostname)" = krastserver-01 ] || die "va lanciato su krastserver-01"
[ "$(sha "$N")" = "$SHA_N_OLD" ] || die "$N installato è DIVERSO dalla copia nel repo ($(sha "$N" | cut -c1-16)): non lo sostituisco, va prima raccolto"
[ "$(sha "$R")" = "$SHA_R_OLD" ] || die "$R installato è DIVERSO dalla copia nel repo ($(sha "$R" | cut -c1-16)): non lo sostituisco, va prima raccolto"
say "versioni installate = copie nel repo: OK"
if pgrep -f 'backup-(critico|completo)\.sh|restore-test\.sh' >/dev/null || pgrep -x borg >/dev/null; then die "backup o restore-test in esecuzione: riprova dopo"; fi
# TOCTOU: copio i file nuovi in una cartella di sola root e controllo QUELLE copie
mkdir -m 700 "$PRIV" || die "non riesco a creare $PRIV"
cp "$W/notify-telegram.sh" "$W/restore-test.sh" "$PRIV/" || die "mancano i file nuovi in $W"
[ "$(sha "$PRIV/notify-telegram.sh")" = "$SHA_N_NEW" ] || die "notify-telegram.sh nuovo: sha256 inatteso"
[ "$(sha "$PRIV/restore-test.sh")" = "$SHA_R_NEW" ] || die "restore-test.sh nuovo: sha256 inatteso"
bash -n "$PRIV/notify-telegram.sh" && bash -n "$PRIV/restore-test.sh" || die "sintassi"
grep -q 'bot${BOT_TOKEN}' "$PRIV/notify-telegram.sh" && die "il nuovo notify ha ancora il token sulla riga di comando"
say "file nuovi: sha256 attesi e sintassi OK"
say "--- differenze:"
diff -u "$N" "$PRIV/notify-telegram.sh" | sed 's/^/   /'
diff -u "$R" "$PRIV/restore-test.sh"    | sed 's/^/   /'
if [ "$MODE" = dry ]; then
  say "DRY-RUN: nessuna modifica. Per applicare: --apply (arriveranno 3 messaggi Telegram di prova)"
  rm -rf -- "$PRIV"; exit 0
fi

# ---------- BACKUP + ROLLBACK ----------
tar czf "$BK" "$N" "$R" 2>/dev/null; gzip -t "$BK" || die "backup non valido"; chmod 600 "$BK"
tar tzf "$BK" | sed 's/^/   backup: /'
cat > "$RB" <<RBEOF
#!/bin/bash
# Rollback di fix-notify-restore.sh ($TS): rimette le due versioni di prima
tar xzpf $BK -C / && echo "ripristinati notify-telegram.sh e restore-test.sh"
RBEOF
chmod 700 "$RB"; say "Rollback pronto: $RB"
rollback(){ say "!!! $1 -> ROLLBACK"; bash "$RB"; exit 1; }

# ---------- CONTROLLO POSITIVO: il vecchio script DEVE farsi vedere ----------
say "=== Controllo positivo: vecchio notify-telegram.sh (messaggio 1 di 3)"
osserva > "$PRIV/oss-vecchio" & OP=$!
sleep 0.3
"$N" "🧪 <b>Prova 1/3</b> ($TS): VECCHIO notify-telegram.sh, controllo positivo" >/dev/null || say "   invio fallito (rete?)"
wait "$OP"
V=$(cat "$PRIV/oss-vecchio")
say "   token visto nelle righe di comando: $V volte (atteso > 0)"
[ "$V" -gt 0 ] || say "   ATTENZIONE: l'osservatore non ha visto il vecchio script: il test negativo sotto vale poco"

# ---------- INSTALLAZIONE ----------
say "=== Installazione"
install -o root -g root -m "$(stat -c %a "$N")" "$PRIV/notify-telegram.sh" "$N"
install -o root -g root -m "$(stat -c %a "$R")" "$PRIV/restore-test.sh" "$R"
[ "$(sha "$N")" = "$SHA_N_NEW" ] && [ "$(sha "$R")" = "$SHA_R_NEW" ] || rollback "sha256 dopo l'installazione"
stat -c '   %U:%G %a %n' "$N" "$R"

# ---------- VERIFICHE ----------
say "=== Nuovo notify-telegram.sh: testo (messaggio 2 di 3)"
osserva > "$PRIV/oss-testo" & OP=$!
sleep 0.3
"$N" "🔧 <b>Prova 2/3</b> ($TS): notify-telegram.sh v2, messaggio di testo" >/dev/null; RC=$?
wait "$OP"; T=$(cat "$PRIV/oss-testo")
say "   esito invio: rc=$RC   token visto: $T volte (atteso 0)"
[ "$RC" -eq 0 ] || rollback "invio di testo fallito"
[ "$T" -eq 0 ] || rollback "il token compare ancora nelle righe di comando"

say "=== Nuovo notify-telegram.sh: allegato (messaggio 3 di 3)"
printf 'File di prova di fix-notify-restore.sh (%s)\n' "$TS" > "$PRIV/prova.txt"
osserva > "$PRIV/oss-file" & OP=$!
sleep 0.3
"$N" "📎 <b>Prova 3/3</b> ($TS): notify-telegram.sh v2, allegato" "$PRIV/prova.txt" >/dev/null; RC=$?
wait "$OP"; F=$(cat "$PRIV/oss-file")
say "   esito invio: rc=$RC   token visto: $F volte (atteso 0)"
[ "$RC" -eq 0 ] || rollback "invio con allegato fallito"
[ "$F" -eq 0 ] || rollback "il token compare ancora nelle righe di comando"

say "=== restore-test.sh"
grep -qx 'umask 077' "$R" && say "   umask 077 presente" || rollback "umask mancante"
"$R" --help >/dev/null && say "   --help: OK (lo script parte)" || rollback "restore-test.sh --help fallito"

rm -rf -- "$PRIV"
say "=== FATTO. Backup $BK | rollback: bash $RB"
