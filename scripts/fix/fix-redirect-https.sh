#!/bin/bash
# ============================================================
# fix-redirect-https.sh — redirect "su sé stesso" di Apache in https (29/11/2026)
# Problema (misurato 24/11 e 29/11): dietro Cloudflare Tunnel Apache riceve HTTP
# semplice su 127.0.0.1:8080 e costruisce i redirect con lo schema http://
#   /portfolio            → http://nextkrasty.xyz/portfolio/        (mod_dir)
#   /portfolio/assets     → http://nextkrasty.xyz/portfolio/assets/ (mod_dir)
#   /.well-known/carddav  → http://nextkrasty.xyz/remote.php/dav/   (.htaccess di Nextcloud)
#   /.well-known/caldav   → idem
# Correzione: nel vhost  ServerName krastserver-01  →  ServerName https://krastserver-01:443
# (documentazione Apache: server dietro un dispositivo che fa TLS = schema nel ServerName;
#  con UseCanonicalName Off il NOME resta quello richiesto dal client: nextkrasty.xyz).
#
#   Uso (sudo -i):
#     bash ~krasty/punto1/apache/fix-redirect-https.sh            # DRY-RUN: misura e controlla, non cambia
#     bash ~krasty/punto1/apache/fix-redirect-https.sh applica    # applica
#   sempre con  2>&1 | tee ~krasty/punto1/apache/<dry|apply>-redirect.log
# Applica: backup tar + rollback → 1 riga cambiata (+1 commento) → configtest → reload
# (graceful) → verifiche: i 4 redirect in https, TUTTO il resto identico a prima
# (codici, testo di status.php, header CSP/HSTS) → altrimenti rollback automatico.
# ============================================================
set -euo pipefail
export LC_ALL=C

MODE="${1:-dry-run}"
TS="$(date +%Y%m%d-%H%M%S)"
VHOST=/etc/apache2/sites-available/nextcloud.conf
SHA_ATTESO=91743710402b323123b5dd4452bc0ca6b3754a4dc5eaf9754d2f70251a56a50d
RIGA_VECCHIA='  ServerName krastserver-01'
RIGA_NUOVA='  ServerName https://krastserver-01:443'
COMMENTO='  # 29/11/2026: schema https = redirect generati da Apache (mod_dir, .htaccess) in https dietro il tunnel'
BACKUP=/root/redirect-https-pre-$TS.tar.gz
ROLLBACK=/root/redirect-https-rollback-$TS.sh
BASE=http://127.0.0.1:8080
H='Host: nextkrasty.xyz'

ok()   { echo "  [OK]  $*"; }
ko()   { echo "  [ERRORE] $*"; exit 1; }
step() { echo; echo "== $*"; }

echo "fix-redirect-https.sh — modo: $MODE — $(date -u '+%F %T') UTC"
[ "$MODE" = dry-run ] || [ "$MODE" = applica ] || ko "argomento sconosciuto: $MODE (dry-run | applica)"

# Fotografia delle risposte: percorso, codice, Location. Usata prima e dopo.
REDIR=( /portfolio /portfolio/assets /.well-known/carddav /.well-known/caldav )
ALTRI=( /status.php /portfolio/ /index.php/login /portfolio/api/ask.php /dash/ /.well-known/security.txt /portfolio/assets/site.css / )
foto() {   # stampa "percorso codice location" per ogni percorso
  local p
  for p in "${REDIR[@]}" "${ALTRI[@]}"; do
    curl -sS -o /dev/null -H "$H" -w "$p %{http_code} %{redirect_url}\n" --max-time 15 "$BASE$p" || echo "$p ERRORE-CURL"
  done
}

step "1. Controlli preliminari"
[ "$(id -u)" -eq 0 ] || ko "serve root (sudo -i)"
[ "$HOME" = /root ] || ko "usa 'sudo -i' (regola K)"
ok "root con sudo -i"
GOT="$(sha256sum "$VHOST" | cut -c1-64)"
[ "$GOT" = "$SHA_ATTESO" ] || ko "il vhost è cambiato rispetto al repo (sha $GOT): mi fermo"
ok "vhost identico al repo (sha ${SHA_ATTESO:0:16}…)"
N="$(grep -cxF "$RIGA_VECCHIA" "$VHOST" || true)"
[ "$N" = 1 ] || ko "la riga '$RIGA_VECCHIA' compare $N volte (attesa 1)"
ok "riga da cambiare presente esattamente 1 volta"
N="$(grep -c 'ServerName' "$VHOST" || true)"
[ "$N" = 1 ] || ko "nel vhost ci sono $N ServerName (atteso 1)"
UCN="$(grep -rhiE '^[[:space:]]*UseCanonicalName' /etc/apache2/ || true)"
[ -z "$UCN" ] || ko "UseCanonicalName impostato da qualche parte ($UCN): il nome dei redirect potrebbe cambiare, mi fermo"
ok "UseCanonicalName non impostato (predefinito Off: il nome resta quello del client)"
OUT="$(apache2ctl configtest 2>&1 || true)"
echo "$OUT" | sed 's/^/     /'
grep -q 'Syntax OK' <<<"$OUT" || ko "configtest attuale non OK: mi fermo"
ok "configtest attuale OK"

step "2. Fotografia PRIMA (Apache locale, Host: nextkrasty.xyz)"
PRIMA="$(foto)"
echo "$PRIMA" | sed 's/^/     /'
for p in "${REDIR[@]}"; do
  grep -qE "^$p 301 http://nextkrasty\.xyz/" <<<"$PRIMA" || ko "$p non è il redirect http atteso: mi fermo (già corretto?)"
done
ok "i 4 redirect oggi vanno in http:// (problema confermato)"
STATUS_PRIMA="$(curl -sS -H "$H" --max-time 15 "$BASE/status.php")"
grep -qF '"installed":true,"maintenance":false' <<<"$STATUS_PRIMA" || ko "status.php non risponde come atteso"
ok "status.php: installed true, maintenance false"
HDR_PRIMA="$(curl -sS -D - -o /dev/null -H "$H" --max-time 15 "$BASE/portfolio/" | grep -iE '^(strict-transport-security|content-security-policy|x-frame-options):' | tr -d '\r' | sort || true)"
[ "$(wc -l <<<"$HDR_PRIMA")" = 3 ] || ko "header di sicurezza del portfolio inattesi"
ok "header HSTS, CSP, X-Frame-Options presenti"

if [ "$MODE" = dry-run ]; then
  echo; echo "DRY-RUN finito: nessuna modifica. Riga che cambierebbe:"
  echo "  - $RIGA_VECCHIA"; echo "  + $COMMENTO"; echo "  + $RIGA_NUOVA"
  exit 0
fi

step "3. Backup e rollback"
tar czf "$BACKUP" "$VHOST"
gzip -t "$BACKUP"; chmod 600 "$BACKUP"
ELENCO="$(tar tzf "$BACKUP")"     # in variabile: niente SIGPIPE con pipefail
grep -qx 'etc/apache2/sites-available/nextcloud.conf' <<<"$ELENCO" || ko "backup incompleto"
ok "backup $BACKUP"
cat > "$ROLLBACK" <<RB
#!/bin/bash
# Rollback di fix-redirect-https.sh $TS: rimette il vhost com'era e ricarica Apache
set -euo pipefail
gzip -t "$BACKUP"
tar xzf "$BACKUP" -C /
apache2ctl configtest
systemctl reload apache2
echo "vhost ripristinato: sha \$(sha256sum $VHOST | cut -c1-16)… (atteso ${SHA_ATTESO:0:16}…)"
RB
chmod 700 "$ROLLBACK"; bash -n "$ROLLBACK"
ok "rollback $ROLLBACK"

annulla() { echo "  !!! $* → ROLLBACK AUTOMATICO"; bash "$ROLLBACK"; exit 1; }

step "4. Modifica"
NUOVO="$(mktemp /root/nextcloud.conf.nuovo.XXXXXX)"
awk -v vecchia="$RIGA_VECCHIA" -v nuova="$RIGA_NUOVA" -v comm="$COMMENTO" \
  '$0==vecchia {print comm; print nuova; next} {print}' "$VHOST" > "$NUOVO"
DIFF="$(diff "$VHOST" "$NUOVO" || true)"
echo "$DIFF" | sed 's/^/     /'
[ "$(grep -c '^<' <<<"$DIFF")" = 1 ] && [ "$(grep -c '^>' <<<"$DIFF")" = 2 ] || { rm -f "$NUOVO"; ko "diff inatteso: mi fermo prima di toccare il vhost"; }
ok "diff: 1 riga tolta, 2 aggiunte (commento + ServerName)"
chown root:root "$NUOVO"; chmod 644 "$NUOVO"
mv -- "$NUOVO" "$VHOST"          # rename: /root e /etc sono sullo stesso filesystem (solo /boot è separato)
ok "vhost aggiornato"
OUT="$(apache2ctl configtest 2>&1 || true)"
echo "$OUT" | sed 's/^/     /'
grep -q 'Syntax OK' <<<"$OUT" || annulla "configtest senza 'Syntax OK'"
systemctl reload apache2
sleep 2
systemctl is-active --quiet apache2 || annulla "apache2 non attivo dopo il reload"
ok "configtest OK, reload fatto, apache2 attivo"

step "5. Verifiche DOPO"
DOPO="$(foto)"
echo "$DOPO" | sed 's/^/     /'
F=0
for p in "${REDIR[@]}"; do
  ATTESO_P="$(grep "^$p " <<<"$PRIMA" | awk '{print $3}' | sed 's#^http://#https://#')"
  if grep -qxF "$p 301 $ATTESO_P" <<<"$DOPO"; then ok "$p → $ATTESO_P"; else echo "  [FALLITO] $p (atteso 301 $ATTESO_P)"; F=$((F+1)); fi
done
for p in "${ALTRI[@]}"; do
  A="$(grep "^$p " <<<"$PRIMA")"; B="$(grep "^$p " <<<"$DOPO")"
  if [ "$A" = "$B" ]; then ok "invariato: $B"; else echo "  [FALLITO] cambiato: prima '$A' dopo '$B'"; F=$((F+1)); fi
done
STATUS_DOPO="$(curl -sS -H "$H" --max-time 15 "$BASE/status.php")"
[ "$STATUS_DOPO" = "$STATUS_PRIMA" ] && ok "status.php identico" || { echo "  [FALLITO] status.php diverso"; F=$((F+1)); }
HDR_DOPO="$(curl -sS -D - -o /dev/null -H "$H" --max-time 15 "$BASE/portfolio/" | grep -iE '^(strict-transport-security|content-security-policy|x-frame-options):' | tr -d '\r' | sort || true)"
[ "$HDR_DOPO" = "$HDR_PRIMA" ] && ok "header di sicurezza identici" || { echo "  [FALLITO] header cambiati"; F=$((F+1)); }
[ "$(systemctl --failed --no-legend | wc -l)" = 0 ] && ok "0 unità fallite" || { echo "  [FALLITO] unità fallite"; F=$((F+1)); }
[ "$F" = 0 ] || annulla "$F verifiche fallite"

echo
echo "FATTO. sha nuovo del vhost: $(sha256sum "$VHOST" | cut -c1-64)"
echo "Backup $BACKUP — rollback: bash $ROLLBACK"
echo "Domani AIDE vedrà: nextcloud.conf + backup/rollback in /root + ~krasty/punto1/apache."
