#!/bin/bash
# ============================================================
# spegni-servizi.sh v1 (07/12/2026) — spegne due cose che sul server non servono:
#   1. iSCSI (dischi di rete): disable --now di iscsid.socket e open-iscsi.service.
#      MAI rimuovere il pacchetto open-iscsi: lo richiede ubuntu-server-minimal.
#   2. udisks2 (gestione dischi da desktop): MASK, perché con il solo disable D-Bus può riavviarlo.
#      Serve solo a fwupd per gli aggiornamenti del firmware: in quel caso
#        systemctl unmask udisks2 && systemctl start udisks2     (poi di nuovo: systemctl mask --now udisks2)
# NON cambia il target di avvio: graphical.target è l'unico che avvia UPower (spegnimento pulito al 10%
# di batteria). Con multi-user.target al primo riavvio UPower non partirebbe più (scoperto il 07/12).
#
#   Uso (sudo -i):
#     bash /home/krasty/punto1/pulizia/servizi/spegni-servizi.sh prova 2>&1 | tee /home/krasty/punto1/pulizia/servizi/prova.log
#     bash /home/krasty/punto1/pulizia/servizi/spegni-servizi.sh applica 2>&1 | tee /home/krasty/punto1/pulizia/servizi/applica.log
#   prova = solo controlli. applica = backup, rollback (automatico se una verifica fallisce), verifiche.
# ============================================================
set -euo pipefail
export LC_ALL=C
MODE="${1:-}"; TS="$(date +%Y%m%d-%H%M%S)"
OUT="${PS_OUT:-/root}"; ETC="${PS_ETC:-/etc/systemd/system}"; LOCK="${PS_LOCK:-/run/krasty-backup.lock}"; ISCSI="${PS_ISCSI:-/sys/class/iscsi_session}"
BACKUP="$OUT/spegni-servizi-pre-$TS.tar.gz"; ROLLBACK="$OUT/spegni-servizi-rollback-$TS.sh"
ok()   { echo "  [OK]  $*"; }
ko()   { echo "  [ERRORE] $*"; exit 1; }
step() { echo; echo "== $*"; }
info() { echo "     $*"; }
abilitato() { systemctl is-enabled "$1" 2>&1 || true; }
attivo()    { systemctl is-active "$1" 2>&1 || true; }
socket_iscsi()  { local s; s="$(ss -xl 2>&1)"; grep -c ISCSIADM_ABSTRACT <<<"$s" || true; }
udisks_risponde() { busctl call org.freedesktop.UDisks2 /org/freedesktop/UDisks2 org.freedesktop.DBus.Peer Ping >/dev/null 2>&1; }
# UPower deve restare: attivo, PowerOff, e avviato dal target predefinito
upower_ok() {
    local d a; [ "$(attivo upower.service)" = active ] || { info "upower non attivo"; return 1; }
    a="$(upower -d 2>&1)"; grep -q 'critical-action: *PowerOff' <<<"$a" || { info "critical-action non è PowerOff"; return 1; }
    d="$(systemctl list-dependencies --plain "$(systemctl get-default)" 2>&1)"
    grep -q 'upower.service' <<<"$d" || { info "upower NON è avviato da $(systemctl get-default)"; return 1; }
}

echo "spegni-servizi.sh v1 — modo: ${MODE:-?} — $(date -u '+%F %T') UTC"
[ "$MODE" = prova ] || [ "$MODE" = applica ] || ko "uso: $0 prova|applica"

step "1. Controlli preliminari"
[ "${PS_TEST:-0}" = 1 ] || { [ "$(id -u)" -eq 0 ] && [ "$HOME" = /root ]; } || ko "serve sudo -i (HOME=$HOME)"
flock -n "$LOCK" true || ko "un backup è in corso (lock $LOCK)"
ok "root, nessun backup in corso"
for u in iscsid.socket open-iscsi.service udisks2.service; do
    e="$(abilitato $u)"; [ "$e" = enabled ] || ko "$u: is-enabled=$e, atteso enabled (già cambiato?)"
    info "$u: enabled, $(attivo $u)"
done
[ -z "$(ls -A "$ISCSI" 2>/dev/null || true)" ] || ko "ci sono sessioni iSCSI attive: NON spegnere"
[ "$(attivo iscsid.service)" != active ] || ko "iscsid è in esecuzione: qualcuno lo usa"
ok "nessuna sessione iSCSI, iscsid fermo"
upower_ok || ko "UPower non è a posto GIÀ PRIMA"
ok "UPower: attivo, PowerOff, avviato da $(systemctl get-default)"

step "2. Misure PRIMA"
F0="$(systemctl list-units --failed --no-legend --plain 2>&1 | grep -c . || true)"
info "socket iSCSI in ascolto: $(socket_iscsi)"
info "udisks2 risponde su D-Bus: $(udisks_risponde && echo sì || echo no)"
info "unità fallite: $F0"

if [ "$MODE" = prova ]; then
    step "3. Cosa farebbe applica"
    info "systemctl disable --now iscsid.socket open-iscsi.service"
    info "systemctl mask --now udisks2.service"
    step "FINE PROVA — nessuna modifica fatta."; exit 0
fi

step "3. Backup e rollback"
mapfile -t LINK < <(cd "$ETC" && find . \( -name udisks2.service -o -name iscsid.socket -o -name open-iscsi.service -o -name iscsi.service \) | sort)
[ "${#LINK[@]}" -gt 0 ] || ko "nessun link da salvare in $ETC: situazione inattesa"
tar czf "$BACKUP" -C "$ETC" "${LINK[@]}"; gzip -t "$BACKUP" || ko "backup non valido"
ok "backup: $BACKUP (${#LINK[@]} link)"
cat > "$ROLLBACK" <<EOR
#!/bin/bash
# rollback di spegni-servizi.sh ($TS): riaccende iSCSI e udisks2
set -u
systemctl unmask udisks2.service
systemctl enable iscsid.socket open-iscsi.service udisks2.service
systemctl start iscsid.socket udisks2.service
for u in iscsid.socket open-iscsi.service udisks2.service; do echo "\$u: \$(systemctl is-enabled \$u), \$(systemctl is-active \$u)"; done
EOR
chmod 700 "$ROLLBACK"; bash -n "$ROLLBACK" || ko "rollback con errori di sintassi"
ok "rollback: $ROLLBACK"
FATTO=0
trap 'if [ "$FATTO" = 0 ]; then echo; echo "  [ERRORE] qualcosa è fallito: ROLLBACK AUTOMATICO"; bash "$ROLLBACK"; fi' EXIT

step "4. iSCSI: disable"
systemctl disable --now iscsid.socket open-iscsi.service 2>&1 | sed 's/^/     /'
for u in iscsid.socket open-iscsi.service; do
    [ "$(abilitato $u)" = disabled ] || ko "$u non risulta disabled"
    [ "$(attivo $u)" != active ] || ko "$u ancora attivo"
done
[ "$(socket_iscsi)" = 0 ] || ko "il socket iSCSI è ancora in ascolto"
ok "iSCSI spento, socket chiuso"

step "5. udisks2: mask"
systemctl mask --now udisks2.service 2>&1 | sed 's/^/     /'
[ "$(abilitato udisks2.service)" = masked ] || ko "udisks2 non risulta masked"
[ "$(attivo udisks2.service)" != active ] || ko "udisks2 ancora attivo"
if udisks_risponde; then ko "udisks2 è stato riavviato da D-Bus nonostante il mask"; fi
[ "$(attivo udisks2.service)" != active ] || ko "udisks2 di nuovo attivo dopo la chiamata D-Bus"
ok "udisks2 masked: una chiamata D-Bus non lo riaccende più"

step "6. Verifiche finali"
upower_ok || ko "UPower compromesso"
ok "UPower: attivo, PowerOff, avviato da $(systemctl get-default)"
F1="$(systemctl list-units --failed --no-legend --plain 2>&1 | grep -c . || true)"
[ "$F1" -le "$F0" ] || ko "unità fallite: $F0 → $F1"
ok "unità fallite: $F0 → $F1"
FATTO=1
step "FATTO"
info "Prossima verifica vera: il backup delle 03:00 (monta il disco USB senza udisks2)"
info "Rollback a mano: bash $ROLLBACK"
