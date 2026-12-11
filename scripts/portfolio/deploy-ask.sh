#!/bin/bash
# ES: Cambia solo el prompt del chat del portfolio: sha256 del archivo viejo y del nuevo, php -l, número exacto de líneas cambiadas,
# ES: copia de seguridad, cambio atómico y vuelta atrás automática si el endpoint no responde como se espera. Dry-run por defecto.
# EN: Changes only the portfolio chat prompt: sha256 of the old and new file, php -l, exact number of changed lines,
# EN: backup, atomic swap and automatic rollback if the endpoint does not answer as expected. Dry run by default.
# IT: Cambia solo il prompt della chat del portfolio: sha256 del file vecchio e nuovo, php -l, numero esatto di righe cambiate,
# IT: backup, scambio atomico e rollback automatico se l'endpoint non risponde come previsto. Dry-run di default.
# ----------------------------------------------------------------------
# =====================================================================
# deploy-ask.sh (26/11/2026) — prompt della chat del portfolio allineato al sito
# Cambia SOLO /var/www/krasty-portfolio/api/ask.php: presentazione "professionista del turismo
# in riconversione" (prima: "sysadmin autodidatta") + i 4 casi reali + il metodo.
# Uso (sudo -i):
#   bash ~krasty/punto1/portfolio/deploy-ask.sh            -> DRY-RUN
#   bash ~krasty/punto1/portfolio/deploy-ask.sh applica    -> applica
#   sempre con:  2>&1 | tee ~krasty/punto1/portfolio/<dry|apply>-ask.log
# =====================================================================
set -uo pipefail
MODE="${1:-dry-run}"
TS=$(date +%Y%m%d-%H%M%S)
LIVE=/var/www/krasty-portfolio/api/ask.php
SRC=/home/krasty/punto1/portfolio/ask-nuovo.php
SHA_VECCHIO=bb50ef8723fa1b211cc2a08d38ce7859324ee3c3ab31e8bb4502c5085bc7fe15
SHA_NUOVO=457407ca187239ec6af08b24c1efe24b7902e905b708c306adafd14e2eb0408e
WORK=/root/ask-deploy-$TS
BK=/root/ask-pre-$TS.tar.gz
RB=/root/ask-rollback-$TS.sh
BASE="http://127.0.0.1:8080/portfolio"
HOSTHDR="Host: nextkrasty.xyz"
ok(){ echo "  [OK]  $*"; }
die(){ echo "  [ERRORE] $*" >&2; rm -rf -- "$WORK"; exit 1; }

echo "deploy-ask.sh — modo: $MODE — $(date -u '+%F %T') UTC"
[ "$MODE" = dry-run ] || [ "$MODE" = applica ] || die "argomento sconosciuto: $MODE"
[ "$(id -u)" -eq 0 ] || die "serve root (sudo -i)"
[ "$HOME" = /root ] || die "usa 'sudo -i' (regola K)"
[ -f "$LIVE" ] && [ ! -L "$LIVE" ] || die "$LIVE mancante"
[ "$(sha256sum "$LIVE" | cut -c1-64)" = "$SHA_VECCHIO" ] || die "ask.php live diverso da quello atteso (repo)"
ok "ask.php live = versione attesa"
install -d -m 700 "$WORK"
cp -- "$SRC" "$WORK/ask.php" || die "manca $SRC"
[ "$(sha256sum "$WORK/ask.php" | cut -c1-64)" = "$SHA_NUOVO" ] || die "sha256 del nuovo ask.php diverso"
ok "nuovo ask.php verificato (sha256 ${SHA_NUOVO:0:16}…), copiato in una cartella di root"
php -l "$WORK/ask.php" >/dev/null || die "php -l fallito"
ok "php -l: sintassi OK"
echo "== Differenze (attese: 1 riga cambiata + 3 aggiunte nel prompt)"
diff "$LIVE" "$WORK/ask.php" | cut -c1-160 | sed 's/^/   /'
N=$(diff "$LIVE" "$WORK/ask.php" | grep -c '^[<>]' || true)
[ "$N" = 5 ] || die "attese 5 righe di differenza, trovate $N"
ok "differenze: esattamente quelle attese"

if [ "$MODE" = dry-run ]; then rm -rf -- "$WORK"; echo; echo "DRY-RUN: nessuna modifica. Per applicare: ... deploy-ask.sh applica"; exit 0; fi

tar czpf "$BK" "$LIVE" 2>/dev/null; gzip -t "$BK" || die "backup non valido"; chmod 600 "$BK"
ok "backup $BK"
cat > "$RB" <<RBEOF
#!/bin/bash
# Rollback di deploy-ask.sh ($TS)
tar xzpf $BK -C / && sha256sum $LIVE
RBEOF
chmod 700 "$RB"; ok "rollback pronto: $RB"

# scambio atomico nella stessa cartella (mv sullo stesso filesystem)
install -o root -g root -m 644 "$WORK/ask.php" "$LIVE.new-$TS" || die "copia fallita"
mv -f -- "$LIVE.new-$TS" "$LIVE" || die "mv fallito"
rm -rf -- "$WORK"
[ "$(sha256sum "$LIVE" | cut -c1-64)" = "$SHA_NUOVO" ] || { bash "$RB"; die "sha dopo l'installazione sbagliato: rollback fatto"; }
ok "installato (root:root 644)"

C=$(curl -sS -o /dev/null -w '%{http_code}' -H "$HOSTHDR" "$BASE/api/ask.php" || true)
[ "$C" = 405 ] || { bash "$RB"; die "GET ask.php = $C (atteso 405): rollback fatto"; }
ok "GET ask.php → 405 (PHP gira e rifiuta il GET)"
C=$(curl -sS -o /dev/null -w '%{http_code}' -H "$HOSTHDR" "$BASE/" || true)
[ "$C" = 200 ] || { bash "$RB"; die "pagina = $C: rollback fatto"; }
ok "pagina → 200"
echo; echo "FATTO. Backup $BK | rollback: bash $RB"
echo "Prova finale (Claude, da fuori): una domanda alla chat."
