#!/bin/bash
# ES: Paso 2: unidades de copia bajo demanda + regla polkit, probada con pkcheck sobre un proceso del bot (sin ejecutar nada).
# EN: Step 2: on-demand backup units + polkit rule, tested with pkcheck against a bot process (without running anything).
# IT: Passo 2: unità di backup su richiesta + regola polkit, provata con pkcheck su un processo del bot (senza eseguire nulla).
# ----------------------------------------------------------------------
# =====================================================================
# krasty-bot - PASSAGGIO 2: unit oneshot per i backup + regola polkit
# Da lanciare come root con:  sudo -i ; bash ~krasty/punto1/bot/bot-step2.sh 2>&1 | tee ~krasty/punto1/bot/step2.log
# NON avvia nessun backup e NON tocca il bot in esecuzione ne' i cron.
# =====================================================================
set -euo pipefail
set +H

TS=$(date +%Y%m%d-%H%M%S)
UDIR=/etc/systemd/system
RULE=/etc/polkit-1/rules.d/50-krasty-bot.rules
RB=/root/krasty-bot-rollback-step2-$TS.sh
UNITS="krasty-backup-critico.service krasty-backup-completo.service"

echo "== [0] Controlli preliminari"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
getent passwd krasty-bot >/dev/null || { echo "ERRORE: manca utente krasty-bot (passaggio 1)"; exit 1; }
for u in $UNITS; do [ ! -e "$UDIR/$u" ] || { echo "ERRORE: $UDIR/$u esiste gia'"; exit 1; }; done
[ ! -e "$RULE" ] || { echo "ERRORE: $RULE esiste gia'"; exit 1; }
for f in /usr/local/bin/backup-critico.sh /usr/local/bin/backup-completo.sh /usr/local/bin/tapo-on.py; do
  [ -x "$f" ] || { echo "ERRORE: $f mancante o non eseguibile"; exit 1; }
done
systemctl is-active --quiet polkit || { echo "ERRORE: polkit non attivo"; exit 1; }
echo "OK"

echo "== [1] Script di rollback"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback passaggio 2 (creato $TS)
set -u
rm -f $UDIR/krasty-backup-critico.service $UDIR/krasty-backup-completo.service $RULE
systemctl daemon-reload
echo "unit e regola polkit rimosse"
EOF
chmod 700 "$RB"
echo "Rollback: $RB"

echo "== [2] Creo le 2 unit oneshot"
for kind in critico completo; do
cat > "$UDIR/krasty-backup-$kind.service" <<EOF
# Creata il $TS - backup $kind avviabile on-demand (es. da krasty-bot via polkit).
# Il backup schedulato resta in cron: questa unit serve solo per i lanci manuali.
[Unit]
Description=Backup Borg ${kind^^} on-demand (krastserver-01)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
User=root
Environment=HOME=/root
# Accende il box USB (lo script lo spegne da solo alla fine, sia OK che errore)
ExecStartPre=/usr/bin/python3 /usr/local/bin/tapo-on.py
ExecStart=/usr/local/bin/backup-$kind.sh
# Stesso log dei run da cron
StandardOutput=append:/var/log/borg-$kind.log
StandardError=append:/var/log/borg-$kind.log
# Rete di sicurezza: un backup non dovrebbe mai durare cosi' tanto
TimeoutStartSec=8h
EOF
chmod 644 "$UDIR/krasty-backup-$kind.service"
done
systemctl daemon-reload
for u in $UNITS; do
  echo "--- $u"; systemd-analyze verify "$UDIR/$u" && echo "verify OK" || echo "verify: vedi avvisi sopra"
  systemctl show "$u" -p LoadState,ActiveState,UnitFileState
done

echo "== [3] Creo la regola polkit $RULE"
cat > "$RULE" <<'EOF'
// krasty-bot: puo' SOLO avviare (start) le 2 unit di backup on-demand.
// Nessun altro verbo (stop/restart/...) e nessun'altra unit.
polkit.addRule(function(action, subject) {
    if (action.id == "org.freedesktop.systemd1.manage-units" &&
        subject.user == "krasty-bot") {
        var unit = action.lookup("unit");
        var verb = action.lookup("verb");
        if (verb == "start" &&
            (unit == "krasty-backup-critico.service" ||
             unit == "krasty-backup-completo.service")) {
            polkit.log("krasty-bot: CONSENTITO " + verb + " " + unit);
            return polkit.Result.YES;
        }
        polkit.log("krasty-bot: NEGATO " + verb + " " + unit);
        return polkit.Result.NO;
    }
});
EOF
chown root:root "$RULE"; chmod 644 "$RULE"
ls -l "$RULE"
# polkitd rilegge da solo le regole quando cambiano; aspetto un attimo
sleep 3

echo "== [4] Test REALI via systemctl come krasty-bot (innocui anche se la regola fosse sbagliata)"
real() {
  if sudo -u krasty-bot systemctl --no-ask-password "$@" >/dev/null 2>&1; then
    echo "  !! PROBLEMA: consentito -> systemctl $*"
  else
    echo "  OK negato: systemctl $*"
  fi
}
real stop  krasty-backup-critico.service   # e' gia' ferma: anche se passasse non succede nulla
real start apache2.service                 # e' gia' attivo: anche se passasse non succede nulla

echo "== [5] Test con pkcheck: chiedo a polkit 'lo permetteresti?' SENZA eseguire nulla"
# Processo-cavia che appartiene a krasty-bot: polkit valuta i permessi di QUEL processo
sudo -u krasty-bot sleep 60 &
sleep 1
CAVIA=$(pgrep -u krasty-bot -n -x sleep)
echo "  processo cavia di krasty-bot: PID $CAVIA"
chk() {  # chk <atteso: SI|NO> <verbo> <unit>
  if pkcheck --action-id org.freedesktop.systemd1.manage-units --process "$CAVIA" \
       --detail unit "$3" --detail verb "$2" >/dev/null 2>&1; then got=SI; else got=NO; fi
  if [ "$got" = "$1" ]; then r="OK"; else r="!! PROBLEMA"; fi
  printf "  %-12s %-8s %-32s atteso=%s ottenuto=%s\n" "$r" "$2" "$3" "$1" "$got"
}
chk SI start   krasty-backup-critico.service
chk SI start   krasty-backup-completo.service
chk NO stop    krasty-backup-critico.service
chk NO restart krasty-backup-critico.service
chk NO start   krasty-backup-foo.service
chk NO stop    cloudflared.service
chk NO restart apache2.service
chk NO start   ssh.service
kill "$CAVIA" 2>/dev/null || true

echo "== [6] Cosa ha registrato polkit"
journalctl -u polkit --since "-2min" --no-pager | grep -E "krasty-bot|rules|error" | tail -15 || true

echo "== FATTO. Nessun backup avviato:"
for u in $UNITS; do printf "  %s: " "$u"; systemctl is-active "$u" || true; done
systemctl is-active krasty-bot
