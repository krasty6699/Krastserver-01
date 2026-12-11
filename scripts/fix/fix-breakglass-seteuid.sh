#!/bin/bash
# ES: El aviso de la cuenta de emergencia no se enviaba con su/sudo desde un usuario normal: pam_exec dejaba el UID real del usuario,
# ES: bash renunciaba a los privilegios y no podía leer su script (126). Reproduce la causa antes de cambiar nada; añade 'seteuid'.
# EN: The emergency-account alert was not sent on su/sudo from a normal user: pam_exec kept the user's real UID,
# EN: bash dropped privileges and could not read its own script (126). Reproduces the cause before changing anything; adds 'seteuid'.
# IT: L'avviso dell'account di emergenza non partiva con su/sudo da un utente normale: pam_exec lasciava l'UID reale dell'utente,
# IT: bash rinunciava ai privilegi e non leggeva il proprio script (126). Riproduce la causa prima di cambiare; aggiunge 'seteuid'.
# ----------------------------------------------------------------------
# =====================================================================
# fix-breakglass-seteuid.sh (26/11/2026)
# Problema: "pam_exec(sudo:session): breakglass-alert.sh failed: exit code 126" a ogni sudo dal 24/11.
# Causa: pam_exec, senza l'opzione 'seteuid', lascia al comando l'UID REALE del chiamante.
#   Con sudo/su lanciati da krasty: reale = krasty, effettivo = root. Bash, se reale != effettivo,
#   rinuncia ai privilegi (comportamento di sicurezza, senza -p) e poi non riesce a leggere il proprio
#   script (700 root) -> 126 "Permission denied".
#   Con sudo il danno è nullo (l'utente di destinazione è root: lo script uscirebbe comunque).
#   MA 'su - BREAKGLASS_USER' o 'sudo -u BREAKGLASS_USER' da un utente normale NON mandano l'avviso.
#   Il test del 24/11 (breakglass.sh) usava 'su' lanciato da ROOT: l'unico caso che funziona.
# Correzione: 'seteuid' nella riga di pam_exec (profilo pam-auth-update).
# Interruttore di 10 minuti come per ogni modifica PAM.
# Uso (sudo -i):
#   bash ~krasty/punto1/fix-bg/fix-breakglass-seteuid.sh            -> DRY-RUN (riproduce già la causa)
#   bash ~krasty/punto1/fix-bg/fix-breakglass-seteuid.sh --apply    -> applica
#   sempre con:  2>&1 | tee ~krasty/punto1/fix-bg/<dry|apply>.log
# =====================================================================
set -uo pipefail
set +H
MODE=dry; [ "${1:-}" = "--apply" ] && MODE=apply
TS=$(date +%Y%m%d-%H%M%S)
PROF=/usr/share/pam-configs/breakglass-alert
SCRIPT=/usr/local/sbin/breakglass-alert.sh
SHA_PROF_OLD=b9f7bcd83fd19a55392336b2b43b0e8583a619c9f4447cf400b1618353e2d740
SHA_SCRIPT=4d5806922c2ec4ec79c775d6440d37425c8350c05334d92709d09f32cec7654f
BK=/root/fix-bg-pre-$TS.tar.gz
RB=/root/fix-bg-rollback-$TS.sh
VECCHIA='pam_exec.so quiet /usr/local/sbin/breakglass-alert.sh'
NUOVA='pam_exec.so quiet seteuid /usr/local/sbin/breakglass-alert.sh'
say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; exit 1; }
sha(){ sha256sum "$1" | cut -d' ' -f1; }

say "=== fix-breakglass-seteuid.sh  modalità: $MODE ==="
[ "$(id -u)" -eq 0 ] || die "serve root (sudo -i)"
[ "$HOME" = /root ] || die "usa 'sudo -i' (regola K)"
[ "$(hostname)" = krastserver-01 ] || die "va lanciato su krastserver-01"
[ "$(sha "$PROF")" = "$SHA_PROF_OLD" ] || die "$PROF diverso da quello atteso"
[ "$(sha "$SCRIPT")" = "$SHA_SCRIPT" ] || die "$SCRIPT diverso dalla copia nel repo"
[ "$(stat -c '%a %U' "$SCRIPT")" = "700 root" ] || die "permessi di $SCRIPT inattesi"
# due file: common-session (login, su) e common-session-noninteractive (sudo, cron)
CS=(/etc/pam.d/common-session /etc/pam.d/common-session-noninteractive)
N=$(cat "${CS[@]}" | grep -c -F "$VECCHIA" || true)
[ "$N" = 2 ] || die "attese 2 righe breakglass senza seteuid (common-session e -noninteractive), trovate $N"
command -v setpriv >/dev/null || die "manca setpriv (util-linux)"
say "controlli: OK"
say "PRIMA: $(grep -H breakglass /etc/pam.d/common-session*)"

# ---------- RIPRODUZIONE DELLA CAUSA (sola lettura: PAM_USER fittizio -> lo script non manda niente) ----------
say "=== Riproduzione: lo script con UID reale = krasty ed effettivo = root (come lo lancia pam_exec da sudo)"
setpriv --ruid=1000 -- env PAM_TYPE=open_session PAM_USER=nessuno "$SCRIPT" 2>&1 | sed 's/^/   /'
RC_DIV=${PIPESTATUS[0]}
env PAM_TYPE=open_session PAM_USER=nessuno "$SCRIPT"; RC_ROOT=$?
say "   UID reale=krasty, effettivo=root -> rc=$RC_DIV ('Permission denied' qui sopra: ATTESO, è il 126 dei log)"
say "   UID reale=effettivo=root          -> rc=$RC_ROOT (la condizione che 'seteuid' crea; NON è ancora un test di PAM)"
say "   (PAM_USER=nessuno: lo script esce subito, nessun messaggio Telegram)"
[ "$RC_DIV" = 126 ] && [ "$RC_ROOT" = 0 ] && say "   causa CONFERMATA: 126 solo quando gli UID differiscono" \
  || die "la riproduzione non dà 126/0: la diagnosi non torna, non tocco niente"

if [ "$MODE" = dry ]; then
  say "--- riga che cambierebbe nel profilo $PROF (1 riga):"; say "   - $VECCHIA"; say "   + $NUOVA"
  say "   pam-auth-update la ricopierebbe nei 2 file common-session*: nell'apply attese esattamente 4 righe di differenza"
  say "   La prova vera di seteuid è DOPO l'apply: 'sudo -u BREAKGLASS_USER true' da krasty -> messaggio Telegram"
  say "DRY-RUN: nessuna modifica. Per applicare: --apply"; exit 0
fi

# ---------- BACKUP + ROLLBACK ----------
tar czf "$BK" /etc/pam.d "$PROF" 2>/dev/null; gzip -t "$BK" || die "backup non valido"; chmod 600 "$BK"
say "Backup: $BK ($(tar tzf "$BK" | wc -l) voci)"
cat > "$RB" <<RBEOF
#!/bin/bash
# Rollback di fix-breakglass-seteuid.sh ($TS) - usato anche dall'interruttore automatico
tar xzpf $BK -C / usr/share/pam-configs/breakglass-alert etc/pam.d
logger -t krasty-pam-rollback "rollback fix-breakglass-seteuid eseguito"
echo "rollback fatto: \$(grep -H breakglass /etc/pam.d/common-session*)"
RBEOF
chmod 700 "$RB"; say "Rollback pronto: $RB"
rollback(){ say "!!! $1 -> ROLLBACK"; bash "$RB"; exit 1; }

say "=== Interruttore: tra 10 minuti rollback automatico, se non lo fermi"
systemd-run --quiet --unit=krasty-pam-rollback-bg --on-active=10min /bin/bash "$RB" || die "interruttore non armato: non procedo"
systemctl list-timers --no-pager | grep krasty-pam-rollback-bg | sed 's/^/   /' || true

say "=== Modifica"
sed -i "s|$VECCHIA|$NUOVA|" "$PROF"
grep -q -F "$NUOVA" "$PROF" || rollback "profilo non aggiornato"
pam-auth-update --package 2>&1 | sed 's/^/   /'
N=$(cat "${CS[@]}" | grep -c -F "$NUOVA" || true)
[ "$N" = 2 ] || rollback "attese 2 righe con seteuid, trovate $N"
# grep direttamente sui file: con "cat | grep -q" e pipefail un SIGPIPE farebbe SALTARE il rollback
grep -q -F "$VECCHIA" "${CS[@]}" && rollback "riga vecchia ancora presente"
say "DOPO:  $(grep -H breakglass /etc/pam.d/common-session*)"
say "   differenze rispetto a prima (attesa SOLO la riga breakglass, in entrambi i file):"
for f in "${CS[@]}"; do tar xzf "$BK" -O "${f#/}" | diff - "$f" | sed "s|^|     $(basename "$f"): |"; done
D=$(for f in "${CS[@]}"; do tar xzf "$BK" -O "${f#/}" | diff - "$f"; done | grep -c '^[<>]' || true)
[ "$D" = 4 ] || rollback "attese 4 righe di differenza (2 tolte + 2 aggiunte), trovate $D"

echo
echo "################################################################"
echo "  INTERRUTTORE ATTIVO (10 min). Adesso, in un ALTRO terminale come krasty (NON root):"
echo "    1) sudo -u BREAKGLASS_USER true      -> chiede la TUA password"
echo "       atteso: messaggio Telegram 'ACCOUNT DI EMERGENZA USATO ... servizio: sudo'"
echo "    2) Di' a Claude di verificare: nessun 126 nel log e un nuovo login SSH che funziona."
echo "    3) Solo se Claude conferma:  systemctl stop krasty-pam-rollback-bg.timer"
echo "################################################################"
say "=== FATTO. Backup $BK | rollback: bash $RB"
