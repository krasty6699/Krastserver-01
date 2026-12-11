#!/bin/bash
# =====================================================================
# avviso-batteria.sh (27/11/2026) — testi degli avvisi di corrente/batteria
# Aggiunge "NON si riaccende da solo" (BIOS senza Power On AC; spento a batteria la scheda
# di rete resta senza corrente -> niente Wake-on-LAN: prova del 27/11, link di ether2).
# Cambiano SOLO i testi di krasty-power-alert.sh (10 righe di diff), non la logica.
# Uso (sudo -i):
#   bash ~krasty/punto1/energia/avviso-batteria.sh           -> DRY-RUN (prova il file nuovo in /run)
#   bash ~krasty/punto1/energia/avviso-batteria.sh --apply   -> installa + riprova il file installato
#   sempre con:  2>&1 | tee ~krasty/punto1/energia/<dry|apply>-avviso.log
# =====================================================================
set -uo pipefail
set +H
MODE=dry; [ "${1:-}" = "--apply" ] && MODE=apply
TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/energia
DST=/usr/local/sbin/krasty-power-alert.sh
NEW=$W/krasty-power-alert.sh.nuovo
SHA_OLD=baa7bede982f6f41bb87b0cf2e6c7cdbb87a14b40b7f40a6404323eeb5d0fded
SHA_NEW=33ef074689da384960dc2637a7551b3fd687805ae1975a40d5e29bdfa69b44d0
BK=/root/avviso-batteria-pre-$TS.tar.gz
RB=/root/avviso-batteria-rollback-$TS.sh
say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; exit 1; }
sha(){ sha256sum "$1" | cut -d' ' -f1; }

# prova della logica con valori finti, stato in /run, invio che FALLISCE apposta
# (così i messaggi restano in coda e si possono leggere). Esce con il numero di messaggi.
prova(){  # $1 = script da provare
  local T; T=$(mktemp -d /run/kpa-test.XXXXXX) || die "mktemp"
  local a
  for a in "1 60" "0 14" "0 9" "1 9"; do
    set -- "$1" $a
    POWER_STATE_DIR=$T POWER_FAKE_ONLINE=$2 POWER_FAKE_CAP=$3 POWER_NOTIFY=/bin/false \
      POWER_LOG_TAG=krasty-power-test bash "$1" || { rm -rf -- "$T"; die "lo script è uscito con errore"; }
  done
  local n; n=$(find "$T/coda" -name '*.txt' | wc -l)
  local f; for f in "$T"/coda/*.txt; do echo "   ---"; sed 's/^/   /' "$f"; done
  local tutto; tutto=$(cat "$T"/coda/*.txt)
  rm -rf -- "$T"
  [ "$n" -eq 4 ] || die "attesi 4 messaggi, trovati $n"
  grep -q 'Servirà premere il tasto e sbloccare LUKS (ssh krasty-unlock).' <<<"$tutto" || die "testo della batteria troncato"
  grep -q 'NON si riaccende da solo: servirà il tasto' <<<"$tutto" || die "testo di ASSENTE mancante"
  grep -q 'Corrente TORNATA' <<<"$tutto" || die "TORNATA mancante"
  say "prova della logica: 4 messaggi, testi completi"
}

say "=== avviso-batteria.sh  modalità: $MODE ==="
[ "$(id -u)" -eq 0 ] || die "serve root (sudo -i)"
[ "$HOME" = /root ] || die "usa 'sudo -i' (regola K)"
[ "$(hostname)" = krastserver-01 ] || die "va lanciato su krastserver-01"
[ "$(sha "$DST")" = "$SHA_OLD" ] || die "$DST diverso da quello atteso: non lo sostituisco"
[ -r "$NEW" ] || die "manca $NEW"
[ "$(sha "$NEW")" = "$SHA_NEW" ] || die "file nuovo: sha256 inatteso"
bash -n "$NEW" || die "sintassi del file nuovo"
systemctl is-active -q krasty-power-alert.timer || die "il timer non è attivo: situazione inattesa"
say "controlli e sha256: OK"
say "--- differenze:"; diff -u "$DST" "$NEW" | sed 's/^/   /'
ND=$(diff "$DST" "$NEW" | grep -c '^[<>]' || true)
[ "$ND" -eq 10 ] || die "attese 10 righe di differenza, trovate $ND"

if [ "$MODE" = dry ]; then
  say "--- prova del file NUOVO (non installato):"; prova "$NEW"
  say "=== DRY-RUN finito: nessuna modifica ==="; exit 0
fi

tar czf "$BK" -C / "${DST#/}" || die "backup fallito"
gzip -t "$BK" && tar tzf "$BK" >/dev/null || die "backup illeggibile"
chmod 600 "$BK"
cat > "$RB" <<EOF
#!/bin/bash
# rollback di avviso-batteria.sh ($TS) — sudo -i; bash $RB
set -u
tar xzf $BK -C / && echo "ripristinato: \$(sha256sum $DST | cut -d' ' -f1) (atteso $SHA_OLD)"
EOF
chmod 700 "$RB"; bash -n "$RB" || die "rollback con errori"
say "backup $BK, rollback $RB"

# scambio atomico: copia temporanea nella stessa cartella, poi mv (il timer non vede mai un file a metà)
install -m 755 -o root -g root "$NEW" "$DST.tmp-$TS" && mv -f "$DST.tmp-$TS" "$DST" || { bash "$RB"; die "installazione fallita"; }
[ "$(sha "$DST")" = "$SHA_NEW" ] || { bash "$RB"; die "sha dopo l'installazione inatteso: rollback fatto"; }
say "--- prova del file INSTALLATO:"; prova "$DST"
say "stato vero (non toccato): $(cat /var/lib/krasty-power/stato 2>&1), coda: $(find /var/lib/krasty-power/coda -name '*.txt' | wc -l) messaggi"
sleep 65
R=$(journalctl -u krasty-power-alert.service --since "-70s" --no-pager -o cat)
grep -q 'Finished' <<<"$R" || say "ATTENZIONE: nessuna esecuzione del timer nell'ultimo minuto"
grep -qi 'fail' <<<"$R" && say "ATTENZIONE: errore nel servizio: $R"
say "giro vero del timer dopo l'installazione: $(grep -c Finished <<<"$R") esecuzione/i OK"
say "=== FATTO. Backup $BK  rollback $RB ==="
