#!/bin/bash
# ES: Paso 3: excluye de AIDE solo el archivo de estado del portfolio (reescrito cada minuto), comprobado con aide --path-check.
# EN: Step 3: excludes from AIDE only the portfolio status file (rewritten every minute), verified with aide --path-check.
# IT: Passo 3: esclude da AIDE solo il file di stato del portfolio (riscritto ogni minuto), verificato con aide --path-check.
# ----------------------------------------------------------------------
# =====================================================================
# AIDE - PASSAGGIO 3: escludere status.json del portfolio (24/11/2026)
# Il file viene riscritto ogni minuto da krasty-status-gen.sh: nei riassunti
# AIDE comparirebbe OGNI giorno tra le zone sensibili (rumore).
# Da lanciare come root:  sudo -i ; bash ~krasty/punto1/aide/aide-step3-statusjson.sh 2>&1 | tee ~krasty/punto1/aide/step3.log
# Nessun servizio toccato, nessun update del database.
# =====================================================================
set -euo pipefail
set +H

TS=$(date +%Y%m%d-%H%M%S)
RULES=/etc/aide/aide.conf.d/99_aide_krasty
SHA_ORIG=3e71f616961f1d7639d488dfe3e6d11fbf9a219788a1addfd5f50ba3c1dce327
BK=/root/aide-pre-statusjson-$TS.tar.gz
RB=/root/aide-rollback-statusjson-$TS.sh
RULE='!/var/www/krasty-portfolio/api/status\.json$'

echo "== [0] Controlli"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
echo "$SHA_ORIG  $RULES" | sha256sum -c -
grep -qF 'status\.json' "$RULES" && { echo "ERRORE: regola gia' presente"; exit 1; }
if pgrep -x aide >/dev/null; then echo "ERRORE: aide in esecuzione"; exit 1; fi
echo "OK"

echo "== [1] Backup + rollback"
tar czf "$BK" "$RULES" 2>&1 | grep -v "Removing leading" || true
gzip -t "$BK" && tar tzf "$BK"; chmod 600 "$BK"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback esclusione status.json (creato $TS)
set -eu
tar xzpf "$BK" -C /
echo "regole AIDE ripristinate"
EOF
chmod 700 "$RB"; echo "Rollback: $RB"

echo "== [2] Aggiungo la regola"
cat >> "$RULES" <<EOF

# 24/11/2026: stato live del portfolio, riscritto ogni minuto da krasty-status-gen.sh.
# '\$' finale: esclude SOLO questo file (status.json.bak o simili restano sorvegliati).
$RULE
EOF
tail -4 "$RULES"

echo "== [3] Verifiche"
aide --config-check --config /etc/aide/aide.conf && echo "config OK"
for p in f:/var/www/krasty-portfolio/api/status.json f:/var/www/krasty-portfolio/api/ask.php \
         f:/var/www/krasty-portfolio/api/status.json.bak f:/var/www/krasty-portfolio/index.html; do
  # '|| true': head chiude la pipe dopo una riga -> aide riceve SIGPIPE (141) e con
  # pipefail + set -e lo script si fermava qui (bug della prima esecuzione, 24/11)
  aide --path-check "$p" --config /etc/aide/aide.conf 2>&1 | grep -v "^WARNING" | head -1 | cut -c1-80 || true
done
echo "(atteso: status.json [ ], gli altri tre [x])"
echo "== FATTO. Rollback: bash $RB"
echo "Nota: nel riassunto di domani status.json comparira' UNA volta come 'rimosso' (era nella baseline); poi mai piu'."
