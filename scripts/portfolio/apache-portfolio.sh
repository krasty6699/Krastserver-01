#!/bin/bash
# ES: Cambios en el vhost de Apache para el portfolio (CSP con Trusted Types, noindex, security.txt propio), con configtest,
# ES: recarga sin cortar conexiones y vuelta atrás automática si las verificaciones fallan.
# EN: Apache vhost changes for the portfolio (CSP with Trusted Types, noindex, own security.txt), with configtest,
# EN: graceful reload and automatic rollback if the checks fail.
# IT: Modifiche al vhost di Apache per il portfolio (CSP con Trusted Types, noindex, security.txt nostro), con configtest,
# IT: reload senza interrompere le connessioni e rollback automatico se le verifiche falliscono.
# ----------------------------------------------------------------------
# ============================================================
# apache-portfolio.sh — 24/11/2026 sera
#   Sostituisce /etc/apache2/sites-available/nextcloud.conf con la versione
#   revisionata (nextcloud.conf.nuovo, sha256 fisso). Differenze:
#     - Alias /.well-known/security.txt → file del portfolio (prima rispondeva
#       quello incluso in Nextcloud, con contatto HackerOne di Nextcloud GmbH)
#     - CSP portfolio: via cloudflareinsights, + Trusted Types imposti
#     - X-Robots-Tag noindex sul portfolio (vale anche per i PDF del CV)
#   PRIMA va fatto deploy-portfolio.sh v4 (crea .well-known/security.txt e i CV).
#
#   Uso (sudo -i):  bash ~krasty/punto1/portfolio/apache-portfolio.sh [applica]
#   con:            2>&1 | tee ~krasty/punto1/portfolio/apache-portfolio.log
# ============================================================
set -euo pipefail

MODE="${1:-dry-run}"
TS="$(date +%Y%m%d-%H%M%S)"
CONF="/etc/apache2/sites-available/nextcloud.conf"
OLD_SHA="44a10af25494ebeef0f5bd16bf2f8e1bcda75899cde72b244eb1aaca44d46752"
NEW_SRC="/home/krasty/punto1/portfolio/nextcloud.conf.nuovo"
NEW_SHA="91743710402b323123b5dd4452bc0ca6b3754a4dc5eaf9754d2f70251a56a50d"
WORK="/root/apache-portfolio-$TS"
ROLLBACK="/root/apache-portfolio-rollback-$TS.sh"
HOSTHDR="Host: nextkrasty.xyz"
L="http://127.0.0.1:8080"

ok()   { echo "  [OK]  $*"; }
ko()   { echo "  [ERRORE] $*"; exit 1; }
step() { echo; echo "== $*"; }

echo "apache-portfolio.sh — modo: $MODE — $(date -u '+%F %T') UTC"
[ "$MODE" = "dry-run" ] || [ "$MODE" = "applica" ] || ko "argomento sconosciuto: $MODE"

step "1. Controlli preliminari"
[ "$(id -u)" -eq 0 ] || ko "serve root (sudo -i)"
ok "root"
[ "$(readlink -f /etc/apache2/sites-enabled/nextcloud.conf)" = "$CONF" ] || ko "sites-enabled non punta a $CONF"
[ "$(sha256sum "$CONF" | cut -c1-64)" = "$OLD_SHA" ] || ko "$CONF diverso da quello revisionato"
ok "nextcloud.conf attuale = quello revisionato"
install -d -m 700 "$WORK"
cp -- "$NEW_SRC" "$WORK/nuovo.conf"                       # da qui solo la copia di root (TOCTOU)
[ "$(sha256sum "$WORK/nuovo.conf" | cut -c1-64)" = "$NEW_SHA" ] || ko "sha256 del file nuovo diverso"
ok "file nuovo verificato (sha256 ${NEW_SHA:0:16}…)"
[ -f /var/www/krasty-portfolio/.well-known/security.txt ] || ko "manca .well-known/security.txt: lanciare prima deploy-portfolio.sh v4"
ok "security.txt del portfolio presente"
apache2ctl configtest 2>&1 | grep -q 'Syntax OK' || ko "configtest fallito già PRIMA"
ok "configtest OK (prima)"

step "Differenze"
diff -u "$CONF" "$WORK/nuovo.conf" || true

if [ "$MODE" = "dry-run" ]; then rm -rf -- "$WORK"; echo; echo "DRY-RUN finito: nessuna modifica."; exit 0; fi

step "2. Backup e rollback"
cp -p -- "$CONF" "$WORK/nextcloud.conf.prima"
tar czf "$WORK.tar.gz" -C / "${CONF#/}"; gzip -t "$WORK.tar.gz"
ok "backup: $WORK/nextcloud.conf.prima e $WORK.tar.gz"
cat > "$ROLLBACK" <<EOF
#!/bin/bash
set -euo pipefail
[ "\$(id -u)" -eq 0 ] || { echo "serve root"; exit 1; }
cat -- "$WORK/nextcloud.conf.prima" > "$CONF"
apache2ctl configtest && systemctl reload apache2
echo "nextcloud.conf ripristinato"
curl -sS -o /dev/null -w 'portfolio: %{http_code}\n' -H "$HOSTHDR" "$L/portfolio/"
EOF
chmod 700 "$ROLLBACK"; bash -n "$ROLLBACK"
ok "rollback pronto: $ROLLBACK"
annulla() { echo "  !!! $* → rollback automatico"; bash "$ROLLBACK"; exit 1; }

step "3. Modifica"
cat -- "$WORK/nuovo.conf" > "$CONF"                      # stesso inode, proprietario e permessi
[ "$(sha256sum "$CONF" | cut -c1-64)" = "$NEW_SHA" ] || annulla "scrittura non riuscita"
apache2ctl configtest 2>&1 | grep -q 'Syntax OK' || annulla "configtest fallito"
ok "configtest OK"
systemctl reload apache2; sleep 2
ok "apache2 ricaricato (graceful)"

step "4. Verifiche"
F=0
chk() { local d="$1"; shift; if "$@"; then ok "$d"; else echo "  [FALLITO] $d"; F=$((F+1)); fi; }
code() { curl -sS -o /dev/null -w '%{http_code}' -H "$HOSTHDR" "$L$1" || true; }
hdr()  { curl -sS -D - -o /dev/null -H "$HOSTHDR" "$L$1" | tr -d '\r' || true; }

H_PF="$(hdr /portfolio/)"
chk "portfolio → 200"                                [ "$(code /portfolio/)" = "200" ]
chk "CSP con Trusted Types"                          grep -qiF "require-trusted-types-for 'script'" <<<"$H_PF"
chk "CSP senza cloudflareinsights"                   bash -c '! grep -qi cloudflareinsights <<<"$1"' _ "$H_PF"
chk "X-Robots-Tag sul portfolio"                     grep -qi '^x-robots-tag: noindex, nofollow' <<<"$H_PF"
chk "X-Robots-Tag sul PDF del CV"                    grep -qi '^x-robots-tag: noindex' <<<"$(hdr /portfolio/assets/cv/cv-es.pdf)"
chk "CV ES → 200"                                    [ "$(code /portfolio/assets/cv/cv-es.pdf)" = "200" ]
SEC_H="$(hdr /.well-known/security.txt)"
chk "/.well-known/security.txt → 200"               [ "$(code /.well-known/security.txt)" = "200" ]
chk "security.txt è text/plain; charset=utf-8"       grep -qi '^content-type: text/plain; charset=utf-8' <<<"$SEC_H"
chk "security.txt è il NOSTRO (contact@nextkrasty.xyz)" bash -c 'curl -sS -H "$1" "$2/.well-known/security.txt" | grep -q "^Contact: mailto:contact@nextkrasty.xyz"' _ "$HOSTHDR" "$L"
chk ".well-known/carddav → 301 (Nextcloud intatto)" [ "$(code /.well-known/carddav)" = "301" ]
chk ".well-known/caldav → 301"                       [ "$(code /.well-known/caldav)" = "301" ]
chk "Nextcloud status.php installed, no manutenzione" bash -c 'curl -sS -H "$1" "$2/status.php" | grep -q "\"installed\":true,\"maintenance\":false"' _ "$HOSTHDR" "$L"
chk "Nextcloud login → 200"                          [ "$(code /index.php/login)" = "200" ]
chk "/dash → 403"                                    [ "$(code /dash/)" = "403" ]

[ "$F" -eq 0 ] || annulla "$F verifiche fallite"
echo
echo "FATTO. Backup: $WORK — Rollback: $ROLLBACK"
echo "AIDE domani: nextcloud.conf (atteso) → aide-accept."
