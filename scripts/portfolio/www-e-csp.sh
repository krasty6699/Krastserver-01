#!/bin/bash
# ES: /var/www pasa a root:root: el usuario web ya no puede renombrar ni sustituir la carpeta del portfolio (permisos de la carpeta PADRE).
# ES: Además, CSP estricta sin 'unsafe-inline'. Cada cambio comprobado, con vuelta atrás.
# EN: /var/www becomes root:root: the web user can no longer rename or replace the portfolio folder (PARENT folder permissions).
# EN: Plus a strict CSP without 'unsafe-inline'. Every change verified, with rollback.
# IT: /var/www passa a root:root: l'utente web non può più rinominare o sostituire la cartella del portfolio (permessi della cartella PADRE).
# IT: In più CSP stretta senza 'unsafe-inline'. Ogni modifica verificata, con rollback.
# ----------------------------------------------------------------------
# ============================================================
# www-e-csp.sh — 24/11/2026
#   A) /var/www (e la vecchia /var/www/krast-dash, disattivata) → root:root
#      Motivo: www-data proprietario della cartella PADRE può rinominare
#      krasty-portfolio e sostituirla (defacement) nonostante i file root:root.
#      /var/www/nextcloud resta di www-data (serve a Nextcloud e all'updater).
#   B) CSP del portfolio più stretta: via 'unsafe-inline' da style-src,
#      img-src solo 'self' (prima anche data: e qualsiasi https:), font-src 'self'.
#      Provata in locale con Chrome: 0 violazioni (con controllo positivo).
#
#   Uso (sudo -i):
#     bash ~krasty/punto1/portfolio/www-e-csp.sh            # DRY-RUN
#     bash ~krasty/punto1/portfolio/www-e-csp.sh applica
#   con: 2>&1 | tee ~krasty/punto1/portfolio/www-e-csp.log
# ============================================================
set -euo pipefail

MODE="${1:-dry-run}"
TS="$(date +%Y%m%d-%H%M%S)"
CONF="/etc/apache2/sites-available/nextcloud.conf"
CONF_SHA="9a2e86fc9d92250f7488d7480010d9951934da24d0f130392a4d4a5958794c93"
DASH="/var/www/krast-dash"
NC="/var/www/nextcloud"
BK_DIR="/root/www-csp-$TS"
ROLLBACK="/root/www-csp-rollback-$TS.sh"
HOSTHDR="Host: nextkrasty.xyz"
L="http://127.0.0.1:8080"

OLD_CSP=$(cat <<'EOF'
Header always set Content-Security-Policy "default-src 'self'; script-src 'self' https://static.cloudflareinsights.com; style-src 'self' 'unsafe-inline'; img-src 'self' data: https:; font-src 'self' data:; connect-src 'self' https://cloudflareinsights.com; frame-ancestors 'self'; base-uri 'self'; form-action 'self' https://formsubmit.co; object-src 'none'"
EOF
)
NEW_CSP=$(cat <<'EOF'
Header always set Content-Security-Policy "default-src 'self'; script-src 'self' https://static.cloudflareinsights.com; style-src 'self'; img-src 'self'; font-src 'self'; connect-src 'self' https://cloudflareinsights.com; frame-ancestors 'self'; base-uri 'self'; form-action 'self' https://formsubmit.co; object-src 'none'"
EOF
)

ok()   { echo "  [OK]  $*"; }
ko()   { echo "  [ERRORE] $*"; exit 1; }
step() { echo; echo "== $*"; }

echo "www-e-csp.sh — modo: $MODE — $(date -u '+%F %T') UTC"
[ "$MODE" = "dry-run" ] || [ "$MODE" = "applica" ] || ko "argomento sconosciuto: $MODE"

# ---------------- 1. controlli ----------------
step "1. Controlli preliminari"
[ "$(id -u)" -eq 0 ] || ko "serve root (sudo -i)"
ok "root"
[ "$(sha256sum "$CONF" | cut -c1-64)" = "$CONF_SHA" ] || ko "$CONF cambiato dopo la revisione"
ok "nextcloud.conf identico a quello revisionato"
[ "$(readlink -f /etc/apache2/sites-enabled/nextcloud.conf)" = "$CONF" ] || ko "sites-enabled/nextcloud.conf non è un link a $CONF"
ok "sites-enabled è un link al file che modifico"
N=$(grep -cF -- "$OLD_CSP" "$CONF" || true)
[ "$N" = "1" ] || ko "riga CSP attesa trovata $N volte (atteso 1)"
ok "riga CSP del portfolio trovata 1 volta"
apache2ctl configtest 2>&1 | grep -q 'Syntax OK' || ko "configtest già fallito PRIMA delle modifiche"
ok "apache2ctl configtest OK (prima)"

echo "  proprietari attuali:"
stat -c '    %U:%G %a %n' /var/www "$DASH" "$NC" /var/www/krasty-portfolio
ALTRI=$(find "$DASH" \( ! -user www-data -o ! -group www-data \) -print | head -5)
[ -z "$ALTRI" ] || ko "in $DASH ci sono file non www-data (il rollback non saprebbe ripristinarli): $ALTRI"
ok "$DASH: tutto www-data:www-data ($(find "$DASH" | wc -l) voci) → il rollback è un chown -R"
DATADIR=$(sudo -u www-data php "$NC/occ" config:system:get datadirectory 2>/dev/null || echo "?")
echo "    datadirectory di Nextcloud: $DATADIR"
case "$DATADIR" in "$NC"/*) ok "dati dentro $NC: la cartella padre non serve a Nextcloud" ;;
  *) echo "  [ATTENZIONE] datadirectory fuori da $NC: controllo che resti scrivibile dopo" ;; esac

step "Cosa cambierebbe"
echo "  /var/www            : $(stat -c '%U:%G' /var/www) → root:root (755)"
echo "  $DASH  : www-data → root:root (ricorsivo, permessi invariati; è disattivata: Require all denied)"
echo "  $NC     : NESSUNA modifica"
echo "  CSP portfolio (diff):"
diff <(echo "$OLD_CSP" | tr ';' '\n') <(echo "$NEW_CSP" | tr ';' '\n') | sed 's/^/    /' || true

if [ "$MODE" = "dry-run" ]; then echo; echo "DRY-RUN finito: nessuna modifica."; exit 0; fi

# ---------------- 2. backup + rollback ----------------
step "2. Backup e rollback"
install -d -m 700 "$BK_DIR"
cp -p -- "$CONF" "$BK_DIR/nextcloud.conf"
stat -c '%U:%G %a %n' /var/www > "$BK_DIR/proprietari.txt"
find "$DASH" -printf '%u:%g %m %p\n' >> "$BK_DIR/proprietari.txt"
tar czf "$BK_DIR.tar.gz" -C / "${CONF#/}" "${DASH#/}" 2>/dev/null
gzip -t "$BK_DIR.tar.gz"; tar tzf "$BK_DIR.tar.gz" | head -3 || true
ok "backup: $BK_DIR (conf + elenco proprietari) e $BK_DIR.tar.gz"

cat > "$ROLLBACK" <<EOF
#!/bin/bash
# Rollback di www-e-csp.sh ($TS)
set -euo pipefail
[ "\$(id -u)" -eq 0 ] || { echo "serve root"; exit 1; }
cp -p -- "$BK_DIR/nextcloud.conf" "$CONF"
chown www-data:www-data /var/www
chown -R www-data:www-data "$DASH"
apache2ctl configtest && systemctl reload apache2
echo "Ripristinati: nextcloud.conf, proprietario di /var/www e $DASH"
curl -sS -o /dev/null -w 'portfolio: %{http_code}\n' -H "$HOSTHDR" "$L/portfolio/"
EOF
chmod 700 "$ROLLBACK"; bash -n "$ROLLBACK"
ok "rollback pronto: $ROLLBACK"

annulla() { echo "  !!! $* → rollback automatico"; bash "$ROLLBACK"; exit 1; }

# ---------------- 3. modifiche ----------------
step "3. Modifiche"
chown root:root /var/www && chmod 755 /var/www
chown -R root:root "$DASH"
ok "/var/www e $DASH ora root:root"

TMP="$BK_DIR/nextcloud.conf.nuovo"
OLD="$OLD_CSP" NEW="$NEW_CSP" awk '
  { line=$0; trimmed=line; sub(/^[ \t]+/, "", trimmed)
    if (trimmed == ENVIRON["OLD"]) { indent=substr(line, 1, length(line)-length(trimmed)); print indent ENVIRON["NEW"]; next }
    print }' "$CONF" > "$TMP"
[ "$(grep -cF -- "$NEW_CSP" "$TMP" || true)" = "1" ] || annulla "la sostituzione della CSP non è riuscita"
[ "$(diff "$CONF" "$TMP" | grep -c '^[<>]' || true)" = "2" ] || annulla "il diff tocca più di una riga"
cat -- "$TMP" > "$CONF"            # stesso inode, proprietario e permessi
ok "CSP sostituita (1 riga)"
apache2ctl configtest 2>&1 | grep -q 'Syntax OK' || annulla "configtest fallito"
ok "configtest OK"
systemctl reload apache2
sleep 2
ok "apache2 ricaricato (graceful)"

# ---------------- 4. verifiche ----------------
step "4. Verifiche"
F=0
chk() { # descrizione, comando...
  local d="$1"; shift
  if "$@"; then ok "$d"; else echo "  [FALLITO] $d"; F=$((F+1)); fi
}
code() { curl -sS -o /dev/null -w '%{http_code}' -H "$HOSTHDR" "$L$1" || true; }
CSP_NOW=$(curl -sS -D - -o /dev/null -H "$HOSTHDR" "$L/portfolio/" | grep -i '^content-security-policy' || true)
chk "portfolio: CSP nuova servita"            grep -qF "style-src 'self'; img-src 'self'; font-src 'self'" <<<"$CSP_NOW"
chk "portfolio: niente più unsafe-inline"     bash -c '! grep -q unsafe-inline <<<"$1"' _ "$CSP_NOW"
for p in /portfolio/ /portfolio/thanks.html /portfolio/assets/site.css /portfolio/assets/fonts/orbitron-900.woff2 /portfolio/api/status.json; do
  chk "$p → 200"  [ "$(code "$p")" = "200" ]
done
chk "/dash → 403 (ancora disattivata)"       [ "$(code /dash/)" = "403" ]
chk "Nextcloud status.php → 200"             [ "$(code /status.php)" = "200" ]
chk "Nextcloud: installed e non in manutenzione" bash -c 'curl -sS -H "$1" "$2/status.php" | grep -q "\"installed\":true,\"maintenance\":false"' _ "$HOSTHDR" "$L"
chk "Nextcloud pagina di login → 200"        [ "$(code /index.php/login)" = "200" ]
# redirect DENTRO bash -c: fuori da chk manderebbe in /dev/null anche il messaggio [OK]
# (successo nel run del 24/11 17:33: verifica eseguita e superata, ma riga assente dal log)
chk "occ status (www-data) funziona"         bash -c 'sudo -u www-data php "$1/occ" status --no-ansi >/dev/null' _ "$NC"
chk "www-data scrive ancora in $NC"          sudo -u www-data test -w "$NC"
chk "www-data NON può più scrivere in /var/www" bash -c '! sudo -u www-data test -w /var/www'
chk "www-data NON può più scrivere in $DASH"    bash -c '! sudo -u www-data test -w "$1"' _ "$DASH"

[ "$F" -eq 0 ] || annulla "$F verifiche fallite"

step "Stato finale"
stat -c '  %U:%G %a %n' /var/www "$DASH" "$NC" /var/www/krasty-portfolio
echo
echo "FATTO. Backup: $BK_DIR — Rollback: $ROLLBACK"
echo "AIDE domani: nextcloud.conf e i proprietari di /var/www, $DASH (attesi) → aide-accept."
