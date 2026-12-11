#!/bin/bash
# =====================================================================
# fix-breakglass-type.sh (04/12/2026)
# Problema: "(sd-pam) pam_exec(systemd-user:session): execve(/usr/local/sbin/breakglass-alert.sh,...)
#   failed: Permission denied" (33 volte dal 24/11). Succede alla CHIUSURA del gestore utente
#   (user@UID.service): in quella fase sd-pam gira gia' con l'UID dell'utente, lo script e' 700 root.
#   Innocuo (lo script esce subito se PAM_TYPE != open_session) ma sporca il journal.
# Correzione: opzione 'type=open_session' di pam_exec -> lo script viene eseguito SOLO
#   all'apertura della sessione (l'unico momento in cui serve). Nel profilo pam-auth-update.
# Interruttore di 10 minuti come per ogni modifica PAM.
# Uso (sudo -i):
#   bash /home/krasty/punto1/fix-bg/fix-breakglass-type.sh prova    -> nessuna modifica
#   bash /home/krasty/punto1/fix-bg/fix-breakglass-type.sh applica  -> applica
#   sempre con:  2>&1 | tee /home/krasty/punto1/fix-bg/type-<prova|applica>.log
# =====================================================================
set -uo pipefail
set +H
case "${1:-}" in prova|applica) MODE=$1 ;; *) echo "uso: $0 prova|applica" >&2; exit 2 ;; esac
TS=$(date +%Y%m%d-%H%M%S)
PROF=/usr/share/pam-configs/breakglass-alert
SCRIPT=/usr/local/sbin/breakglass-alert.sh
SHA_PROF_OLD=b04656f251e4e5728f7c9085f6b1b18f186f333e4e74d6770f6bc5b36ea12398
SHA_SCRIPT=4d5806922c2ec4ec79c775d6440d37425c8350c05334d92709d09f32cec7654f
BK=/root/fix-bg-type-pre-$TS.tar.gz
RB=/root/fix-bg-type-rollback-$TS.sh
TIMER=krasty-pam-rollback-type
VECCHIA='pam_exec.so quiet seteuid /usr/local/sbin/breakglass-alert.sh'
NUOVA='pam_exec.so quiet seteuid type=open_session /usr/local/sbin/breakglass-alert.sh'
say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; exit 1; }
sha(){ sha256sum "$1" | cut -d' ' -f1; }

say "=== fix-breakglass-type.sh  modalità: $MODE ==="
[ "$(id -u)" -eq 0 ] || die "serve root (sudo -i)"
[ "$HOME" = /root ] || die "usa 'sudo -i' (regola K)"
[ "$(hostname)" = krastserver-01 ] || die "va lanciato su krastserver-01"
[ "$(sha "$PROF")" = "$SHA_PROF_OLD" ] || die "$PROF diverso da quello atteso"
[ "$(sha "$SCRIPT")" = "$SHA_SCRIPT" ] || die "$SCRIPT diverso dalla copia nel repo"
[ "$(stat -c '%a %U' "$SCRIPT")" = "700 root" ] || die "permessi di $SCRIPT inattesi"
CS=(/etc/pam.d/common-session /etc/pam.d/common-session-noninteractive)
N=$(cat "${CS[@]}" | grep -c -F "$VECCHIA" || true)
[ "$N" = 2 ] || die "attese 2 righe breakglass attuali (common-session e -noninteractive), trovate $N"
M=$(zcat /usr/share/man/man8/pam_exec.8.gz 2>/dev/null | grep -c '^type=type' || true)
[ "$M" -ge 1 ] || die "il manuale di pam_exec non documenta type=: non procedo"
command -v setpriv >/dev/null || die "manca setpriv (util-linux)"
systemctl list-timers --all --no-pager | grep -q "$TIMER" && die "c'è già un timer $TIMER attivo"
say "controlli: OK"
say "PRIMA: $(grep -H breakglass /etc/pam.d/common-session*)"
say "errori execve nel journal finora: $(journalctl -q --no-pager -g 'breakglass-alert.sh,.*failed' | wc -l)"

# ---------- RIPRODUZIONE DELLA CAUSA (nessun effetto: PAM_TYPE=close_session -> lo script esce) ----------
say "=== Riproduzione: lo script lanciato con l'UID dell'utente (come sd-pam alla chiusura)"
OUT=$(setpriv --reuid=1001 --regid=1001 --clear-groups -- env PAM_TYPE=close_session PAM_USER=krasty "$SCRIPT" 2>&1); RC_U=$?
echo "$OUT" | sed 's/^/   /'
env PAM_TYPE=close_session PAM_USER=krasty "$SCRIPT"; RC_ROOT=$?
say "   UID=krasty -> rc=$RC_U (atteso: Permission denied = l'errore dei log)"
say "   UID=root   -> rc=$RC_ROOT (atteso 0: alla chiusura lo script non fa niente)"
{ [ "$RC_U" -ne 0 ] && grep -q -i 'permission denied' <<<"$OUT" && [ "$RC_ROOT" = 0 ]; } \
  && say "   causa CONFERMATA" || die "la riproduzione non torna: non tocco niente"

if [ "$MODE" = prova ]; then
  say "--- riga che cambierebbe nel profilo $PROF (1 riga):"; say "   - $VECCHIA"; say "   + $NUOVA"
  say "   pam-auth-update la ricopierebbe nei 2 file common-session*: nell'applica attese esattamente 4 righe di differenza"
  say "PROVA: nessuna modifica. Per applicare: applica"; exit 0
fi

# ---------- BACKUP + ROLLBACK ----------
tar czf "$BK" /etc/pam.d "$PROF" 2>&1 | grep -v 'Removing leading' ; gzip -t "$BK" || die "backup non valido"; chmod 600 "$BK"
say "Backup: $BK ($(tar tzf "$BK" | wc -l) voci)"
cat > "$RB" <<RBEOF
#!/bin/bash
# Rollback di fix-breakglass-type.sh ($TS) - usato anche dall'interruttore automatico
tar xzpf $BK -C / ${PROF#/} etc/pam.d
logger -t krasty-pam-rollback "rollback fix-breakglass-type eseguito"
echo "rollback fatto: \$(grep -H breakglass /etc/pam.d/common-session*)"
RBEOF
chmod 700 "$RB"; say "Rollback pronto: $RB"
rollback(){ say "!!! $1 -> ROLLBACK"; bash "$RB"; systemctl stop "$TIMER.timer" 2>/dev/null; exit 1; }

say "=== Interruttore: tra 10 minuti rollback automatico, se non lo fermi"
systemd-run --quiet --unit="$TIMER" --on-active=10min /bin/bash "$RB" || die "interruttore non armato: non procedo"
T=$(systemctl list-timers --no-pager); grep "$TIMER" <<<"$T" | sed 's/^/   /'
grep -q "$TIMER" <<<"$T" || die "timer non visibile: non procedo"

say "=== Modifica"
sed -i "s|$VECCHIA|$NUOVA|" "$PROF"
grep -q -F "$NUOVA" "$PROF" || rollback "profilo non aggiornato"
pam-auth-update --package 2>&1 | sed 's/^/   /'
N=$(cat "${CS[@]}" | grep -c -F "$NUOVA" || true)
[ "$N" = 2 ] || rollback "attese 2 righe con type=open_session, trovate $N"
grep -q -F "$VECCHIA" "${CS[@]}" && rollback "riga vecchia ancora presente"
say "DOPO:  $(grep -H breakglass /etc/pam.d/common-session*)"
say "   differenze rispetto a prima (attesa SOLO la riga breakglass, in entrambi i file):"
for f in "${CS[@]}"; do tar xzf "$BK" -O "${f#/}" | diff - "$f" | sed "s|^|     $(basename "$f"): |"; done
D=$(for f in "${CS[@]}"; do tar xzf "$BK" -O "${f#/}" | diff - "$f"; done | grep -c '^[<>]' || true)
[ "$D" = 4 ] || rollback "attese 4 righe di differenza (2 tolte + 2 aggiunte), trovate $D"
say "sha nuovi: profilo $(sha "$PROF")"

echo
echo "################################################################"
echo "  INTERRUTTORE ATTIVO (10 min). Adesso, in un ALTRO terminale come krasty (NON root):"
echo "    1) sudo -u BREAKGLASS_USER true      -> chiede la TUA password"
echo "       atteso: messaggio Telegram 'ACCOUNT DI EMERGENZA USATO ... servizio: sudo'"
echo "    2) Di' a Claude di verificare (login SSH nuovo, nessun execve alla chiusura)."
echo "    3) Solo se Claude conferma:  systemctl stop $TIMER.timer"
echo "################################################################"
say "=== FATTO. Backup $BK | rollback: bash $RB"
