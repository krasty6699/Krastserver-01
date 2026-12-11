#!/bin/bash
# =====================================================================
# hardening-27.sh (27/11/2026) — pacchetto 1 dopo Lynis 81 (0 warning)
#  1) compilatori solo per root (HRDN-7222): gcc-15 e as a 0750 root:root con dpkg-statoverride
#     (resta valido anche dopo gli aggiornamenti dei pacchetti). Chi entrasse come www-data
#     via Nextcloud non potrebbe compilare un exploit locale.
#  2) purge del residuo usb-modeswitch (rc: resta solo /etc/usb_modeswitch.conf)
# NON toccati di proposito: grub-pc e dracut "rc" (file di boot condivisi, deciso il 24/11).
# Uso (sudo -i):
#   bash ~krasty/punto1/lynis/hardening-27.sh            -> DRY-RUN
#   bash ~krasty/punto1/lynis/hardening-27.sh --apply
#   con: 2>&1 | tee ~krasty/punto1/lynis/<dry|apply>-hardening.log
# =====================================================================
set -uo pipefail
MODE=dry; [ "${1:-}" = "--apply" ] && MODE=apply
TS=$(date +%Y%m%d-%H%M%S)
BK=/root/hardening27-pre-$TS.tar.gz
RB=/root/hardening27-rollback-$TS.sh
COMP=(/usr/bin/x86_64-linux-gnu-gcc-15 /usr/bin/x86_64-linux-gnu-as)
say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; exit 1; }

say "=== hardening-27.sh  modalità: $MODE ==="
[ "$(id -u)" -eq 0 ] || die "serve root (sudo -i)"
[ "$HOME" = /root ] || die "usa sudo -i (regola K)"
[ "$(hostname)" = krastserver-01 ] || die "va lanciato su krastserver-01"
for f in "${COMP[@]}"; do
  [ -f "$f" ] && [ ! -L "$f" ] || die "$f non è un file normale"
  [ "$(stat -c '%a %U %G' "$f")" = "755 root root" ] || die "$f: permessi inattesi $(stat -c '%a %U %G' "$f")"
  [ -z "$(dpkg-statoverride --list "$f")" ] || die "$f ha già uno statoverride"
done
ST=$(dpkg -l usb-modeswitch 2>&1 | awk '/usb-modeswitch/{print $1}'); [ "$ST" = rc ] || die "usb-modeswitch non è in stato rc ($ST)"
dpkg -l dkms 2>/dev/null | grep -q '^ii' && say "nota: dkms installato (compila come root: non cambia niente)"
say "controlli: OK"
say "PRIMA: $(for f in "${COMP[@]}"; do printf '%s=%s ' "${f##*/}" "$(stat -c %a "$f")"; done)"
say "PRIMA: un utente qualsiasi esegue gcc? $(runuser -u nobody -- /usr/bin/x86_64-linux-gnu-gcc-15 --version >/dev/null 2>&1 && echo SI || echo no)"
say "simulazione purge: $(dpkg --no-act --purge usb-modeswitch 2>&1 | tr '\n' ' ')"
if [ "$MODE" = dry ]; then say "=== DRY-RUN finito: nessuna modifica ==="; exit 0; fi

tar czf "$BK" -C / etc/usb_modeswitch.conf var/lib/dpkg/statoverride || die "backup fallito"
gzip -t "$BK" && tar tzf "$BK" >/dev/null || die "backup illeggibile"; chmod 600 "$BK"
cat > "$RB" <<EOF
#!/bin/bash
# rollback di hardening-27.sh ($TS) — sudo -i; bash $RB
set -u
for f in ${COMP[*]}; do dpkg-statoverride --remove "\$f"; chmod 755 "\$f"; done
tar xzf $BK -C / etc/usb_modeswitch.conf
echo "rollback fatto: \$(stat -c '%n %a' ${COMP[*]} | tr '\n' ' ')"
EOF
chmod 700 "$RB"; bash -n "$RB" || die "rollback con errori"
say "backup $BK, rollback $RB"

for f in "${COMP[@]}"; do dpkg-statoverride --update --add root root 0750 "$f" || { bash "$RB"; die "statoverride fallito su $f"; }; done
dpkg --purge usb-modeswitch >/dev/null || say "ATTENZIONE: purge usb-modeswitch non riuscito"

ERR=0
for f in "${COMP[@]}"; do [ "$(stat -c '%a' "$f")" = 750 ] && say "OK  ${f##*/} = 750 ($(dpkg-statoverride --list "$f"))" || { say "NO  $f"; ERR=1; }; done
# controllo positivo: un utente normale NON deve più poterlo eseguire, root sì
if runuser -u nobody -- /usr/bin/x86_64-linux-gnu-gcc-15 --version >/dev/null 2>&1; then say "NO  nobody esegue ancora gcc"; ERR=1; else say "OK  nobody: gcc rifiutato"; fi
if runuser -u www-data -- /usr/bin/x86_64-linux-gnu-as --version >/dev/null 2>&1; then say "NO  www-data esegue ancora as"; ERR=1; else say "OK  www-data: as rifiutato"; fi
/usr/bin/x86_64-linux-gnu-gcc-15 --version >/dev/null 2>&1 && say "OK  root: gcc funziona" || { say "NO  root non esegue gcc"; ERR=1; }
say "usb-modeswitch: $(dpkg -l usb-modeswitch 2>&1 | awk '/usb-modeswitch/{print $1}' || true) (vuoto/un = purgato) | rc rimasti: $(dpkg -l | awk '/^rc/{printf "%s ", $2}')"
say "servizi: $(systemctl is-active apache2 php8.5-fpm mariadb cloudflared | tr '\n' ' ')| unità fallite: $(systemctl --failed --no-legend | wc -l)"
[ "$ERR" -eq 0 ] && say "=== FATTO. Backup $BK  rollback $RB ===" || { say "=== PROBLEMI: rollback automatico ==="; bash "$RB"; }
