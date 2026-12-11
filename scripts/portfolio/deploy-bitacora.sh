#!/bin/bash
# ES: Despliegue del portfolio "Bitácora": mismo método (sha256 sin TOCTOU, copia de seguridad, cambio ATÓMICO, vuelta atrás automática),
# ES: más una lista cerrada de cambios permitidos: si cambia un archivo que no estaba previsto, se detiene. Dry-run por defecto.
# EN: "Bitácora" portfolio deployment: same method (sha256 without TOCTOU, backup, ATOMIC swap, automatic rollback),
# EN: plus a closed list of allowed changes: if an unexpected file would change, it stops. Dry run by default.
# IT: Deploy del portfolio "Bitácora": stesso metodo (sha256 senza TOCTOU, backup, scambio ATOMICO, rollback automatico),
# IT: più un elenco chiuso dei cambiamenti ammessi: se cambierebbe un file non previsto, si ferma. Dry-run di default.
# ----------------------------------------------------------------------
# ============================================================
# deploy-bitacora.sh — portfolio nuovo "Bitácora" (26/11/2026)
# Basato su deploy-portfolio.sh del 24/11 (stesso metodo).
#
#   Uso (da root, con sudo -i):
#     bash ~krasty/punto1/portfolio/deploy-bitacora.sh            # DRY-RUN (default)
#     bash ~krasty/punto1/portfolio/deploy-bitacora.sh applica    # applica davvero
#   sempre con:  2>&1 | tee ~krasty/punto1/portfolio/<dry|apply>-bitacora.log
#
# Cosa fa (applica):
#   1. controlli: root, pacchetto con sha256 atteso (copiato PRIMA in una cartella
#      di root → niente TOCTOU), file live identici alla versione del 24/11 (repo),
#      SOLO i file attesi cambiano, php -l su ask.php
#   2. BACKUP della pagina vecchia: tar con timestamp in /root (600) + rollback
#   3. cartella nuova accanto (root:root, 755/644) + status.json attuale,
#      poi SCAMBIO ATOMICO con due mv
#   4. verifiche HTTP su Apache locale (anche testo nuovo e ?v=); se una fallisce
#      → rollback automatico
# Non tocca: Apache (config/CSP), cron, krasty-status-gen.sh.
# ============================================================
set -euo pipefail
export LC_ALL=C          # ordinamento dei file identico su ogni macchina

MODE="${1:-dry-run}"
TS="$(date +%Y%m%d-%H%M%S)"
LIVE="/var/www/krasty-portfolio"
NEW="/var/www/krasty-portfolio.new-$TS"
OLD="/var/www/krasty-portfolio.old-$TS"
SRC_PKG="/home/krasty/punto1/portfolio/portfolio-bitacora.tar.gz"
PKG_SHA="74cf1e72e389484f86a95ef830147e0619f375b9a01ceaa8d4e2432b614b6dfa"
WORK="/root/portfolio-deploy-$TS"
BACKUP="/root/portfolio-pre-bitacora-$TS.tar.gz"
ROLLBACK="/root/portfolio-rollback-$TS.sh"
BASE="http://127.0.0.1:8080/portfolio"
HOSTHDR="Host: nextkrasty.xyz"
VER="20261126f"

# sha256 dei file live attesi = versione v6 del 24/11 18:35 (copia in server/ del repo; status.json escluso)
read -r -d '' LIVE_ATTESI <<'EOT' || true
2c2382f19302e6b761e697001415b1e9ce2f717069562283d5a2178eccb8a95c  ./.well-known/security.txt
bb50ef8723fa1b211cc2a08d38ce7859324ee3c3ab31e8bb4502c5085bc7fe15  ./api/ask.php
94747874501999b0965c45ea510dc19b7271664e6110d52fe0d3ffdccf2e29f9  ./assets/chat.js
71dce19e82a11749aff6bf3eea076819bd05931e1165a1e94a86b3fb031786cd  ./assets/cv/cv-en.pdf
2b2bdabc9a3d13cd830a6839cb7c3bd77c4e48b17a2c1dbc48f1da1750f3f6f8  ./assets/cv/cv-es.pdf
e1977b8e6575bfca3bf0ec7f75e805278fe675f3d4bc88916805a9a89a637559  ./assets/cv/cv-it.pdf
73a21741caf44223c193937df3dccc7e4eed6ff676e8729ae553603ffe193687  ./assets/fonts/orbitron-700.woff2
85fb9efe5f3acc876988dda311a5a6b4350dcdbfc49068fb77116d19fe6a06aa  ./assets/fonts/orbitron-900.woff2
1d5ee77be52ed359c1f0dac905f8382cf96b294160df0a2fd04ef403ff4e01e8  ./assets/i18n.js
264d5ff2c19d94f01ddd553a62e077111c37971b44a5d26e4e2815563788814a  ./assets/img/fail2ban-jails.webp
ed777f8f9a39df5924245b044074cfe566541f47d784632e8f6663c50cbdee6d  ./assets/img/lynis-hardening.webp
a7ef9582f1378f93358151ff730bc8ffa1d37e29a788042eb438a7f30e43062b  ./assets/img/uptime-kuma.webp
07cf1098ecc4b33c53ccbcb1c3b31ce228aa0f16936d4f18d1bcf7b11209db84  ./assets/og.jpg
1368f2c2befca6facf2a0081ac4149a7af68ff3d998fd153ff66e646946cc63d  ./assets/site.css
7e54829fda493d6386d6e6ef535f54fddd8cd208fe17b65daeb16d510149cf6b  ./assets/status.js
7857041703b89d1216532e4dc742385d603132b70f87f9922c647de1e41b1a15  ./assets/terminal.js
2cf411b8975eb34c2e8a889166b14989c2e22963f20549aa36502aeb49141535  ./favicon.webp
3469aa6f0b72b989ca691deeeae295628f9e26e840aeea917669dd6eb530f832  ./index.html
dcd7737c7fee833c833682ea5dd1d3193af8967548b7f06819e55feef5ddac83  ./thanks.html
EOT

# gli UNICI cambiamenti ammessi (diff -rq live → nuovo)
read -r -d '' CAMBI_ATTESI <<'EOT' || true
cambia ./assets/i18n.js
cambia ./assets/site.css
cambia ./assets/status.js
cambia ./index.html
cambia ./thanks.html
nuovo ./assets/fonts/atkinson-hyperlegible-mono-latin-400-normal.woff2
nuovo ./assets/fonts/atkinson-hyperlegible-next-latin-400-normal.woff2
nuovo ./assets/fonts/atkinson-hyperlegible-next-latin-700-normal.woff2
EOT

ok()   { echo "  [OK]  $*"; }
ko()   { echo "  [ERRORE] $*"; exit 1; }
step() { echo; echo "== $*"; }

echo "deploy-bitacora.sh — modo: $MODE — $(date -u '+%F %T') UTC"
[ "$MODE" = "dry-run" ] || [ "$MODE" = "applica" ] || ko "argomento sconosciuto: $MODE (usa: dry-run | applica)"

# ---------------- 1. controlli ----------------
step "1. Controlli preliminari"
[ "$(id -u)" -eq 0 ] || ko "serve root (sudo -i)"
[ "$HOME" = /root ] || ko "usa 'sudo -i' (regola K)"
ok "utente root con sudo -i"
[ -d "$LIVE" ] && [ ! -L "$LIVE" ] || ko "$LIVE non è una cartella"
[ -f "$SRC_PKG" ] || ko "pacchetto mancante: $SRC_PKG"
ls -d /var/www/krasty-portfolio.new-* /var/www/krasty-portfolio.old-* >/dev/null 2>&1 && ko "resti di un deploy precedente in /var/www: controllare prima"
ok "nessun resto di deploy precedenti"

install -d -m 700 "$WORK"
cp -- "$SRC_PKG" "$WORK/pkg.tar.gz"           # da qui in poi si usa SOLO la copia di root
GOT="$(sha256sum "$WORK/pkg.tar.gz" | cut -c1-64)"
[ "$GOT" = "$PKG_SHA" ] || ko "sha256 del pacchetto diverso: $GOT"
ok "pacchetto verificato (sha256 ${PKG_SHA:0:16}…)"

ELENCO="$(tar tzf "$WORK/pkg.tar.gz")"          # in variabile: niente SIGPIPE con pipefail
if grep -qE '(^/|(^|/)\.\.(/|$))' <<<"$ELENCO"; then ko "percorsi sospetti nel tar"; fi
if grep -q 'api/status.json' <<<"$ELENCO"; then ko "il pacchetto non deve contenere status.json"; fi
ok "percorsi del tar relativi, niente status.json"

ATTUALI="$(cd "$LIVE" && find . -type f ! -path ./api/status.json -print0 | sort -z | xargs -0 sha256sum)"
if [ "$ATTUALI" != "$LIVE_ATTESI" ]; then
  echo "  differenze tra live e versione attesa:"
  diff <(echo "$LIVE_ATTESI") <(echo "$ATTUALI") || true
  ko "i file live sono cambiati rispetto al repo: mi fermo"
fi
ok "file live identici a quelli attesi ($(wc -l <<<"$LIVE_ATTESI") file)"

mkdir -p "$WORK/estratto"
tar xzf "$WORK/pkg.tar.gz" -C "$WORK/estratto" --no-same-owner
php -l "$WORK/estratto/api/ask.php" >/dev/null || ko "php -l fallito su ask.php"
ok "php -l ask.php: sintassi OK"
command -v curl >/dev/null || ko "curl mancante"

step "Cosa cambia (live → nuovo, status.json escluso)"
CAMBI="$( (cd "$LIVE" && find . -type f ! -path ./api/status.json | sort) > "$WORK/vecchi.txt"
          (cd "$WORK/estratto" && find . -type f | sort) > "$WORK/nuovi.txt"
          comm -13 "$WORK/vecchi.txt" "$WORK/nuovi.txt" | sed 's/^/nuovo /'
          comm -23 "$WORK/vecchi.txt" "$WORK/nuovi.txt" | sed 's/^/tolto /'
          comm -12 "$WORK/vecchi.txt" "$WORK/nuovi.txt" | while read -r f; do
            cmp -s "$LIVE/$f" "$WORK/estratto/$f" || echo "cambia $f"; done )"
CAMBI="$(sort <<<"$CAMBI")"
echo "$CAMBI" | sed 's/^/   /'
[ "$CAMBI" = "$(sort <<<"$CAMBI_ATTESI")" ] || ko "i cambiamenti non sono quelli attesi (vedi elenco sopra)"
ok "cambiano solo i $(wc -l <<<"$CAMBI") file attesi"

if [ "$MODE" = "dry-run" ]; then
  rm -rf -- "$WORK"
  echo; echo "DRY-RUN finito: nessuna modifica. Per applicare: ... deploy-bitacora.sh applica"
  exit 0
fi

# ---------------- 2. backup + rollback ----------------
step "2. Backup della pagina vecchia e rollback"
tar czf "$BACKUP" -C /var/www krasty-portfolio
gzip -t "$BACKUP"
chmod 600 "$BACKUP"
NB="$(tar tzf "$BACKUP" | grep -vc '/$' || true)"
[ "$NB" -ge 20 ] || ko "backup con troppi pochi file ($NB)"
ok "backup $BACKUP ($(du -h "$BACKUP" | cut -f1), $NB file, verificato con gzip -t)"

cat > "$ROLLBACK" <<RBEOF
#!/bin/bash
# Rollback del deploy Bitácora $TS — rimette la pagina com'era prima
set -euo pipefail
[ "\$(id -u)" -eq 0 ] || { echo "serve root"; exit 1; }
gzip -t "$BACKUP"
if [ -d "$LIVE" ]; then mv -- "$LIVE" "$LIVE.scartato-\$(date +%Y%m%d-%H%M%S)"; fi
tar xzf "$BACKUP" -C /var/www
echo "Ripristinato $LIVE da $BACKUP"
curl -sS -o /dev/null -w 'portfolio: %{http_code}\n' -H "$HOSTHDR" "$BASE/"
echo "La cartella scartata (.scartato-*) si può cancellare dopo il controllo."
RBEOF
chmod 700 "$ROLLBACK"
bash -n "$ROLLBACK"
ok "rollback pronto: $ROLLBACK"

# ---------------- 3. preparazione + scambio ----------------
step "3. Preparazione e scambio atomico"
mv -- "$WORK/estratto" "$NEW"
cp -p -- "$LIVE/api/status.json" "$NEW/api/status.json" || true
chown -R root:root "$NEW"
find "$NEW" -type d -exec chmod 755 {} +
find "$NEW" -type f -exec chmod 644 {} +
ok "nuova cartella pronta: $NEW (root:root, 755/644)"

mv -- "$LIVE" "$OLD"
mv -- "$NEW" "$LIVE"
ok "scambio fatto (vecchia in $OLD)"

annulla() {
  echo "  !!! verifica fallita → rollback automatico"
  rm -rf -- "$LIVE"
  mv -- "$OLD" "$LIVE"
  echo "  ripristinata la versione precedente"
  exit 1
}

# ---------------- 4. verifiche ----------------
step "4. Verifiche su Apache locale"
check() {   # check PERCORSO CODICI_ATTESI(regex) [METODO]
  local code
  code="$(curl -sS -o /dev/null -w '%{http_code}' -X "${3:-GET}" -H "$HOSTHDR" "$BASE/$1" || true)"
  if [[ "$code" =~ ^($2)$ ]]; then ok "/portfolio/$1 → $code"; else echo "  [FALLITO] /portfolio/$1 → $code (atteso $2)"; return 1; fi
}
FALLITI=0
for p in "" index.html thanks.html favicon.webp assets/site.css assets/i18n.js assets/status.js \
         assets/terminal.js assets/chat.js assets/fonts/orbitron-900.woff2 \
         assets/fonts/atkinson-hyperlegible-next-latin-400-normal.woff2 \
         assets/fonts/atkinson-hyperlegible-next-latin-700-normal.woff2 \
         assets/fonts/atkinson-hyperlegible-mono-latin-400-normal.woff2 \
         assets/img/uptime-kuma.webp assets/img/lynis-hardening.webp assets/img/fail2ban-jails.webp \
         api/status.json assets/cv/cv-es.pdf assets/cv/cv-en.pdf assets/cv/cv-it.pdf assets/og.jpg \
         .well-known/security.txt; do
  check "$p" 200 || FALLITI=$((FALLITI+1))
done
check api/ask.php 405 GET || FALLITI=$((FALLITI+1))          # PHP gira e rifiuta il GET
check assets/ '403|404' || FALLITI=$((FALLITI+1))            # niente elenco file

PAGINA="$(curl -sS -H "$HOSTHDR" "$BASE/" || true)"           # in variabile: niente SIGPIPE
GRAZIE="$(curl -sS -H "$HOSTHDR" "$BASE/thanks.html" || true)"
if grep -q '<html lang="es">' <<<"$PAGINA"; then ok "pagina in spagnolo come predefinita"; else echo "  [FALLITO] la pagina non è in spagnolo"; FALLITI=$((FALLITI+1)); fi
if grep -q 'Profesional del turismo en reconversión' <<<"$PAGINA"; then ok "testo nuovo presente (Bitácora)"; else echo "  [FALLITO] testo nuovo assente"; FALLITI=$((FALLITI+1)); fi
N="$(grep -o "?v=$VER" <<<"$PAGINA" | wc -l || true)"
[ "$N" -eq 5 ] && ok "index.html: 5 link con ?v=$VER" || { echo "  [FALLITO] index.html: $N link con ?v=$VER (attesi 5)"; FALLITI=$((FALLITI+1)); }
N="$(grep -o "?v=$VER" <<<"$GRAZIE" | wc -l || true)"
[ "$N" -eq 2 ] && ok "thanks.html: 2 link con ?v=$VER" || { echo "  [FALLITO] thanks.html: $N link con ?v=$VER (attesi 2)"; FALLITI=$((FALLITI+1)); }

CSP="$(curl -sS -D - -o /dev/null -H "$HOSTHDR" "$BASE/" | grep -i '^content-security-policy' || true)"
[ -n "$CSP" ] && ok "CSP ancora presente" || { echo "  [FALLITO] CSP assente"; FALLITI=$((FALLITI+1)); }

[ "$FALLITI" -eq 0 ] || annulla

rm -rf -- "$OLD" "$WORK"
ok "cartella vecchia rimossa (copia completa nel backup)"

step "Stato finale"
ls -la "$LIVE" "$LIVE/assets" "$LIVE/assets/fonts"
echo
echo "FATTO. Backup della pagina vecchia: $BACKUP — Rollback: bash $ROLLBACK"
echo "Nota: AIDE segnalerà domani i file cambiati in $LIVE (attesi) → aide-accept."
