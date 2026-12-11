#!/bin/bash
# ES: Paso 1: ajusta AIDE (reglas locales) y lanza la actualización de la base de datos en segundo plano, con la misma identidad del control diario.
# EN: Step 1: tunes AIDE (local rules) and starts the database update in the background, with the same identity as the daily check.
# IT: Passo 1: taratura di AIDE (regole locali) e aggiornamento del database in background, con la stessa identità del controllo giornaliero.
# ----------------------------------------------------------------------
# =====================================================================
# AIDE - PASSAGGIO 1: taratura + avvio di "aide --update" in background
# Da lanciare come root:  sudo -i ; bash ~krasty/punto1/aide/aide-step1.sh 2>&1 | tee ~krasty/punto1/aide/step1.log
# NON promuove il nuovo database: quello si fa nel passaggio 2, dopo la revisione.
# =====================================================================
set -euo pipefail
set +H

TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/aide
RULES=/etc/aide/aide.conf.d/99_aide_krasty
DEF=/etc/default/aide
DB=/var/lib/aide/aide.db
BK=/root/aide-pre-tuning-$TS.tar.gz
RB=/root/aide-rollback-tuning-$TS.sh
REPORT=/var/log/aide/krasty-update-$TS.log

echo "== [0] Controlli preliminari"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
[ -s "$W/99_aide_krasty" ] || { echo "ERRORE: manca $W/99_aide_krasty"; exit 1; }
[ ! -e "$RULES" ] || { echo "ERRORE: $RULES esiste gia'"; exit 1; }
[ -s "$DB" ] || { echo "ERRORE: manca il database $DB"; exit 1; }
if pgrep -x aide >/dev/null; then echo "ERRORE: c'e' gia' un aide in esecuzione"; exit 1; fi
systemctl is-active --quiet aide-update-krasty 2>/dev/null && { echo "ERRORE: update gia' in corso"; exit 1; }
ls -l "$DB" /var/lib/aide/
echo "OK"

echo "== [1] Backup: configurazione + database attuale (baseline del 17/11)"
tar czf "$BK" /etc/aide "$DEF" 2>&1 | grep -v "Removing leading" || true
gzip -t "$BK" && tar tzf "$BK" | wc -l | sed 's/^/   file nel backup config: /'
chmod 600 "$BK"
cp -p "$DB" "$DB.pre-tuning-$TS"
echo "Backup config: $BK"
echo "Backup database: $DB.pre-tuning-$TS"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback taratura AIDE (creato $TS)
set -eu
systemctl stop aide-update-krasty 2>/dev/null || true
rm -f "$RULES"
tar xzpf "$BK" -C /
cp -p "$DB.pre-tuning-$TS" "$DB"
echo "configurazione e database AIDE ripristinati"
EOF
chmod 700 "$RB"
echo "Rollback: $RB"

echo "== [2] Regole locali + filtri aggiornamenti apt"
install -o root -g root -m 644 "$W/99_aide_krasty" "$RULES"
sed -i 's/^FILTERUPDATES=.*/FILTERUPDATES=yes/; s/^FILTERINSTALLATIONS=.*/FILTERINSTALLATIONS=yes/' "$DEF"
grep -E "^(COMMAND|COPYNEWDB|FILTERUPDATES|FILTERINSTALLATIONS)=" "$DEF"

echo "== [3] Verifica sintassi configurazione"
aide --config-check --config /etc/aide/aide.conf && echo "config OK"

echo "== [4] Avvio 'aide --update' in background (priorita' bassa CPU e disco)"
# systemd-run: un servizio "usa e getta". Continua anche se chiudi il terminale.
# Stessa identita' del controllo giornaliero (dailyaidecheck.service): utente _aide con la
# sola capability di LETTURA universale -> il nuovo database avra' il proprietario giusto.
systemd-run --unit=aide-update-krasty --description="AIDE update post-taratura $TS" \
  -p User=_aide -p Group=_aide -p AmbientCapabilities="CAP_DAC_READ_SEARCH CAP_AUDIT_WRITE" \
  -p Nice=19 -p IOSchedulingClass=idle \
  -p StandardOutput=file:"$REPORT" -p StandardError=inherit \
  /usr/bin/aide --update --config /etc/aide/aide.conf
sleep 3
systemctl --no-pager status aide-update-krasty | head -6 || true
echo
echo "== FATTO. L'update gira in background."
echo "   Avanzamento:  systemctl status aide-update-krasty"
echo "   Report:       $REPORT"
echo "   Il nuovo database (/var/lib/aide/aide.db.new) NON e' ancora in uso: si promuove al passaggio 2."
