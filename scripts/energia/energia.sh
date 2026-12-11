#!/bin/bash
# ES: Tras un apagón de 4 h 20 min (servidor a batería): apagado limpio al 10% en lugar del 2%, UPower activo desde el arranque
# ES: y avisos de Telegram con cola (sin luz el router también cae). Prueba la lógica incluso en dry-run; rollback automático.
# EN: After a 4 h 20 min blackout (server on battery): clean shutdown at 10% instead of 2%, UPower running from boot
# EN: and queued Telegram alerts (without power the router dies too). Tests the logic even in dry-run; automatic rollback.
# IT: Dopo un blackout di 4 h 20 min (server a batteria): spegnimento pulito al 10% invece del 2%, UPower attivo dall'avvio
# IT: e avvisi Telegram con coda (senza corrente muore anche il router). Prova la logica anche in dry-run; rollback automatico.
# ----------------------------------------------------------------------
# =====================================================================
# energia.sh (26/11/2026) — dopo il blackout del 25/11 (server 4 h 20 min a batteria)
#  1) UPower: spegnimento pulito al 10% (prima al 2%: CriticalPowerAction scatta a
#     PercentageAction, non a PercentageCritical) -> drop-in 99-krastserver-critical.conf
#  2) UPower avviato al boot (era 'disabled': partiva solo se chiamato via D-Bus, es. da fwupd,
#     anche un'ora dopo il boot -> in quella finestra nessuno sorvegliava la batteria)
#  3) Avvisi Telegram: corrente assente / tornata / batteria bassa, con CODA
#     (krasty-power-alert.sh + .service + .timer ogni minuto)
# Uso (sudo -i):
#   bash ~krasty/punto1/energia/energia.sh            -> DRY-RUN (fa già i test della logica in /run)
#   bash ~krasty/punto1/energia/energia.sh --apply    -> applica
#   sempre con:  2>&1 | tee ~krasty/punto1/energia/<dry|apply>.log
# =====================================================================
set -uo pipefail
set +H
MODE=dry; [ "${1:-}" = "--apply" ] && MODE=apply
TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/energia
PRIV=/root/energia-$TS
BK=/root/energia-pre-$TS.tar.gz
RB=/root/energia-rollback-$TS.sh
DROP=/etc/UPower/UPower.conf.d/99-krastserver-critical.conf
SCR=/usr/local/sbin/krasty-power-alert.sh
SVC=/etc/systemd/system/krasty-power-alert.service
TMR=/etc/systemd/system/krasty-power-alert.timer
SHA_DROP_OLD=7db5b82d4664b869fa768dfa889d15aff0e1136a8345c2f5b9061c5a3635ad78
SHA_DROP_NEW=d520f148af875c82a4f76a11befce63ad492ca064e584fd1aced5a5ea2fddaaa
SHA_SCR=baa7bede982f6f41bb87b0cf2e6c7cdbb87a14b40b7f40a6404323eeb5d0fded
SHA_SVC=417235656e50a41a3b5c4a8eb3e03199118a699f9a3e4e3ae186c072cd745298
SHA_TMR=dd20100310430ea65e223a29fdf0e3f38677839f4fc6a3f3129580cc53e6f577
say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; [ -n "${PRIV:-}" ] && [ -d "$PRIV" ] && rm -rf -- "$PRIV"; exit 1; }
sha(){ sha256sum "$1" | cut -d' ' -f1; }

say "=== energia.sh  modalità: $MODE ==="
[ "$(id -u)" -eq 0 ] || die "serve root (sudo -i)"
[ "$HOME" = /root ] || die "usa 'sudo -i' (regola K)"
[ "$(hostname)" = krastserver-01 ] || die "va lanciato su krastserver-01"
[ "$(sha "$DROP")" = "$SHA_DROP_OLD" ] || die "$DROP diverso da quello atteso: non lo sostituisco"
for f in "$SCR" "$SVC" "$TMR"; do [ ! -e "$f" ] || die "$f esiste già: situazione inattesa"; done
[ -x /usr/local/bin/notify-telegram.sh ] || die "manca notify-telegram.sh"
systemctl is-active -q upower || die "upower non è attivo: situazione inattesa"
mkdir -m 700 "$PRIV" || die "non riesco a creare $PRIV"
for f in 99-krastserver-critical.conf krasty-power-alert.sh krasty-power-alert.service krasty-power-alert.timer; do
  cp "$W/$f" "$PRIV/" || die "manca $W/$f"
done
[ "$(sha "$PRIV/99-krastserver-critical.conf")" = "$SHA_DROP_NEW" ] || die "drop-in nuovo: sha256 inatteso"
[ "$(sha "$PRIV/krasty-power-alert.sh")" = "$SHA_SCR" ] || die "script: sha256 inatteso"
[ "$(sha "$PRIV/krasty-power-alert.service")" = "$SHA_SVC" ] || die "service: sha256 inatteso"
[ "$(sha "$PRIV/krasty-power-alert.timer")" = "$SHA_TMR" ] || die "timer: sha256 inatteso"
bash -n "$PRIV/krasty-power-alert.sh" || die "sintassi dello script"
say "controlli e sha256: OK"

ENABLED_PRIMA=$(systemctl is-enabled upower 2>/dev/null || true)
say "PRIMA: upower is-enabled=$ENABLED_PRIMA, $(upower -d | grep -m1 critical-action | xargs)"
say "PRIMA: alimentatore online=$(cat /sys/class/power_supply/ACAD/online), batteria $(cat /sys/class/power_supply/BAT1/capacity)%"
say "--- differenze del drop-in di UPower:"; diff -u "$DROP" "$PRIV/99-krastserver-critical.conf" | sed 's/^/   /'

# ---------- TEST DELLA LOGICA (anche in dry-run: stato in /run, un finto invio al posto di Telegram) ----------
say "=== Test della logica (nessun effetto sullo stato vero né su Telegram)"
T=/run/kpa-test-$TS; OUT=$PRIV/test.out; : > "$OUT"
# finto notify-telegram: scrive il messaggio in $OUT (lo script degli avvisi manda l'output del suo notify su /dev/null)
STUB=$PRIV/finto-notify.sh; printf '#!/bin/sh\nprintf "%%s\\n" "$1" >> "%s"\n' "$OUT" > "$STUB"; chmod 700 "$STUB"
FALLISCE=/bin/false
prova(){  # $1 online  $2 batteria  $3 comando di invio  $4 coda attesa dopo
  POWER_STATE_DIR=$T POWER_FAKE_ONLINE=$1 POWER_FAKE_CAP=$2 POWER_NOTIFY=$3 POWER_LOG_TAG=krasty-power-test \
    bash "$PRIV/krasty-power-alert.sh" >> "$OUT"
  local n; n=$(ls "$T/coda" | wc -l)
  [ "$n" = "$4" ] && say "   online=$1 batteria=$2% invio=$( [ "$3" = /bin/false ] && echo fallito || echo riuscito) -> coda $n: OK" \
                  || { rm -rf "$T"; die "test: online=$1 batteria=$2 -> coda $n, attesa $4"; }
}
prova 1 100 "$STUB" 0     # primo avvio: nessun messaggio
prova 0 60  $FALLISCE 1    # salta la corrente, rete assente: il messaggio RESTA in coda
prova 0 24  $FALLISCE 2    # avviso 25%
prova 0 23  $FALLISCE 2    # nessun doppione
prova 0 14  "$STUB" 0     # avviso 15% + torna la rete: escono tutti e 3
prova 1 30  "$STUB" 0     # corrente tornata
[ "$(grep -c 'Corrente ASSENTE' "$OUT")" = 1 ] && [ "$(grep -c 'Batteria al' "$OUT")" = 2 ] \
  && [ "$(grep -c 'Corrente TORNATA' "$OUT")" = 1 ] || { cat "$OUT"; rm -rf "$T"; die "test: messaggi inattesi"; }
say "   messaggi prodotti, in ordine:"; grep -oE 'Corrente [A-Z]+|Batteria al [0-9]+%' "$OUT" | sed 's/^/     /'
rm -rf "$T"

if [ "$MODE" = dry ]; then
  say "DRY-RUN: nessuna modifica. Per applicare: --apply"
  rm -rf -- "$PRIV"; exit 0
fi

# ---------- BACKUP + ROLLBACK ----------
tar czf "$BK" "$DROP" 2>/dev/null; gzip -t "$BK" || die "backup non valido"; chmod 600 "$BK"
say "Backup: $BK ($(tar tzf "$BK" | wc -l) voci)"
cat > "$RB" <<RBEOF
#!/bin/bash
# Rollback di energia.sh ($TS)
systemctl disable --now krasty-power-alert.timer 2>/dev/null
rm -f $SCR $SVC $TMR; systemctl daemon-reload
rm -rf /var/lib/krasty-power
[ "$ENABLED_PRIMA" = disabled ] && systemctl disable upower
tar xzpf $BK -C / etc/UPower/UPower.conf.d/99-krastserver-critical.conf && systemctl restart upower
echo "rollback fatto: upower \$(systemctl is-enabled upower), \$(upower -d | grep -m1 critical-action | xargs)"
RBEOF
chmod 700 "$RB"; say "Rollback pronto: $RB"
rollback(){ say "!!! $1 -> ROLLBACK"; bash "$RB"; exit 1; }

# ---------- 1) UPOWER: soglie ----------
say "=== 1) UPower: spegnimento pulito al 10%"
T0=$(date '+%Y-%m-%d %H:%M:%S')
install -o root -g root -m 644 "$PRIV/99-krastserver-critical.conf" "$DROP"
[ "$(sha "$DROP")" = "$SHA_DROP_NEW" ] || rollback "sha256 del drop-in dopo l'installazione"
systemctl restart upower || rollback "restart di upower fallito"
sleep 3
systemctl is-active -q upower || rollback "upower non attivo dopo il restart"
CA=$(upower -d | grep -m1 critical-action | awk '{print $2}')
[ "$CA" = PowerOff ] || rollback "critical-action effettiva = '$CA', attesa PowerOff"
say "   critical-action effettiva: $CA"
WARN=$(journalctl -u upower --since "$T0" --no-pager -o cat | grep -iE 'warn|invalid|error|ignor|fall' || true)
[ -z "$WARN" ] || { echo "$WARN"; rollback "upower segnala problemi con la configurazione"; }
say "   nessun avviso di upower sulla configurazione (le soglie non sono leggibili da fuori: vale il file)"

# ---------- 2) UPOWER al boot ----------
say "=== 2) UPower avviato al boot"
systemctl enable upower 2>&1 | sed 's/^/   /'
[ "$(systemctl is-enabled upower)" = enabled ] || rollback "upower non risulta enabled"
# NIENTE "| grep -q" con pipefail: grep esce alla prima riga trovata, systemctl prende SIGPIPE (141)
# e la pipeline risulta fallita anche quando la riga c'è (successo al primo --apply del 26/11 00:25)
DEPS=$(systemctl list-dependencies "$(systemctl get-default)" --plain)
grep -q 'upower.service' <<<"$DEPS" \
  || rollback "upower non è tra le dipendenze di $(systemctl get-default)"
say "   upower enabled e richiesto da $(systemctl get-default)"

# ---------- 3) AVVISI ----------
say "=== 3) Avvisi Telegram su corrente e batteria"
install -o root -g root -m 755 "$PRIV/krasty-power-alert.sh" "$SCR"
install -o root -g root -m 644 "$PRIV/krasty-power-alert.service" "$SVC"
install -o root -g root -m 644 "$PRIV/krasty-power-alert.timer" "$TMR"
systemctl daemon-reload
systemd-analyze verify "$SVC" "$TMR" 2>&1 | grep -v '^$' | sed 's/^/   verify: /' || true
systemctl enable --now krasty-power-alert.timer 2>&1 | sed 's/^/   /'
systemctl start krasty-power-alert.service || rollback "primo avvio del servizio fallito"
R=$(systemctl show -p Result --value krasty-power-alert.service)
[ "$R" = success ] || rollback "Result del servizio = $R"
[ "$(cat /var/lib/krasty-power/stato)" = "$(cat /sys/class/power_supply/ACAD/online)" ] || rollback "stato registrato diverso da quello reale"
[ -z "$(ls /var/lib/krasty-power/coda)" ] || rollback "coda non vuota dopo il primo avvio"
say "   primo avvio: stato registrato = $(cat /var/lib/krasty-power/stato) (1 = corrente presente), nessun messaggio"
say "   permessi: $(stat -c '%a %U' /var/lib/krasty-power)"
systemctl list-timers krasty-power-alert.timer --no-pager | sed -n '1,2p' | sed 's/^/   /'

rm -rf -- "$PRIV"
say "=== FATTO. Backup $BK | rollback: bash $RB"
say "PROVA VERA (consigliata, quando vuoi): stacca il caricatore del server per 2-3 minuti, poi riattaccalo."
say "Attesi 2 messaggi Telegram: 'Corrente ASSENTE' e 'Corrente TORNATA'. Il server resta acceso a batteria."
