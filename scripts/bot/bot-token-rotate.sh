#!/bin/bash
# ES: Rotación del token de Telegram: inventario de dónde está, nuevo token pegado sin mostrarlo, verificado con Telegram y sustituido de forma atómica.
# ES: El token nunca aparece en la línea de comandos (invisible para ps) ni en la salida.
# EN: Telegram token rotation: inventory of where it is stored, new token pasted without echo, verified with Telegram and replaced atomically.
# EN: The token never appears on the command line (invisible to ps) or in the output.
# IT: Rotazione del token Telegram: inventario di dove si trova, nuovo token incollato senza mostrarlo, verificato con Telegram e sostituito in modo atomico.
# IT: Il token non compare mai sulla riga di comando (invisibile a ps) né nell'output.
# ----------------------------------------------------------------------
# =====================================================================
# Rotazione token Telegram (23/11/2026)
#   Fase A (sola lettura):   bash bot-token-rotate.sh inventario 2>&1 | tee ~krasty/punto1/bot/token-A.log
#   Fase B (dopo Revoke):    bash bot-token-rotate.sh applica            (NIENTE tee: c'e' un prompt)
# Il token NON viene mai stampato, ne' passato come argomento di un comando.
# =====================================================================
set -euo pipefail
set +H
umask 077

MODE="${1:-}"
BOTENV=/etc/krasty-bot/bot.env
SECRETS=/root/.backup-secrets
KEY=TELEGRAM_BOT_TOKEN
SEARCH="/etc /root /usr/local /opt /home /srv /var/spool/cron /var/lib/fail2ban /var/www/krast-dash /var/www/krasty-portfolio /var/www/nextcloud/config"
RE='^[0-9]{8,10}:[A-Za-z0-9_-]{35}$'

[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }

get_token() {  # valore di $KEY nel file $1 (senza export/virgolette)
  grep -E "^[[:space:]]*(export[[:space:]]+)?$KEY=" "$1" | head -1 | cut -d= -f2- | tr -d "\"' \r"
}

# Chiede a Telegram chi e' il bot. L'URL (con il token) passa via stdin a curl (-K -):
# cosi' NON compare nella riga di comando, visibile a tutti con `ps`.
tg_getme() {
  printf 'url = "https://api.telegram.org/bot%s/getMe"\n' "$1" \
    | curl -sS --fail --max-time 10 -K - \
    | python3 -I -c 'import sys,json; r=json.load(sys.stdin)["result"]; print("@"+r["username"], "(id", str(r["id"])+")")'
}

inventario() {
  local old="$1"
  echo "   File che contengono il token ATTUALE (solo nomi):"
  # -F stringa fissa, -a anche file binari (es. DB sqlite di Uptime Kuma), -l solo nomi
  # Il token arriva a grep da stdin (-f -), non dalla riga di comando.
  local res
  res=$(printf '%s\n' "$old" | grep -rlaF -f - $SEARCH 2>/dev/null \
        | grep -vE '^/root/(krasty-bot-pre-|backup-script-pre-|.*\.tar\.gz$)' || true)
  if [ -n "$res" ]; then echo "$res" | sed 's/^/     /'; else echo "     (nessuno)"; fi
}

case "$MODE" in
# ---------------------------------------------------------------------
inventario)
  echo "== FASE A: inventario (nessuna modifica)"
  OLD=$(get_token "$BOTENV")
  [[ "$OLD" =~ $RE ]] || { echo "ERRORE: token attuale in $BOTENV con formato inatteso"; exit 1; }
  [ "$OLD" = "$(get_token "$SECRETS")" ] && echo "   bot.env e .backup-secrets hanno lo STESSO token (atteso)" \
                                          || echo "   !! bot.env e .backup-secrets hanno token DIVERSI"
  echo "   Bot attuale: $(tg_getme "$OLD")"
  inventario "$OLD"
  echo "   (i .tar.gz di backup in /root sono esclusi: sono copie di sicurezza)"
  ;;
# ---------------------------------------------------------------------
applica)
  echo "== FASE B: applico il nuovo token"
  TS=$(date +%Y%m%d-%H%M%S)
  OLD=$(get_token "$BOTENV")
  BK=/root/telegram-token-pre-rotate-$TS.tar.gz
  tar czf "$BK" "$BOTENV" "$SECRETS" 2>/dev/null; gzip -t "$BK"; chmod 600 "$BK"
  echo "   Backup file (contengono il VECCHIO token, ormai revocato): $BK"

  # read -s: non mostra cio' che incolli; -r: non interpreta i backslash
  read -rsp "   Incolla il NUOVO token e premi Invio (non verra' mostrato): " NEW; echo
  NEW=$(printf '%s' "$NEW" | tr -d " \r\n\t")
  [[ "$NEW" =~ $RE ]] || { echo "ERRORE: formato non valido (atteso <numeri>:<35 caratteri>). Nessuna modifica."; exit 1; }
  [ "$NEW" != "$OLD" ] || { echo "ERRORE: e' uguale al vecchio. Hai fatto Revoke su @BotFather?"; exit 1; }
  echo -n "   Verifica con Telegram... "
  WHO=$(tg_getme "$NEW") || { echo "FALLITA: Telegram rifiuta il token. Nessuna modifica."; exit 1; }
  echo "OK, il token appartiene a $WHO"

  # Sostituzione atomica: scrivo un file temporaneo accanto, copio owner/permessi, poi mv.
  # Il token passa ad awk via ambiente (ENVIRON), non come argomento.
  for f in "$BOTENV" "$SECRETS"; do
    tmp=$(mktemp "$f.XXXXXX")
    NEWTOK="$NEW" awk -v k="$KEY" '
      match($0, "^[[:space:]]*(export[[:space:]]+)?" k "=") {
        pre = substr($0, 1, RLENGTH); val = substr($0, RLENGTH + 1)
        q = substr(val, 1, 1); if (q != "\"" && q != "'"'"'") q = ""
        print pre q ENVIRON["NEWTOK"] q; n++; next }
      { print }
      END { if (n != 1) exit 3 }' "$f" > "$tmp" || { rm -f "$tmp"; echo "ERRORE in $f: attesa 1 riga $KEY. Nessuna modifica a questo file."; exit 1; }
    chown --reference="$f" "$tmp"; chmod --reference="$f" "$tmp"
    mv -f "$tmp" "$f"
    [ "$(get_token "$f")" = "$NEW" ] && echo "   aggiornato: $f ($(stat -c '%U:%G %a' "$f"))" \
                                     || { echo "   !! verifica fallita su $f"; exit 1; }
  done

  echo "   Riavvio krasty-bot (rilegge la credenziale)"
  systemctl restart krasty-bot; sleep 5
  systemctl is-active krasty-bot
  journalctl -u krasty-bot --since "-20s" --no-pager -o cat | tail -3

  echo -n "   Test notify-telegram.sh... "
  /usr/local/bin/notify-telegram.sh "🔑 <b>Token Telegram rigenerato</b> su krastserver-01
🕒 $(date '+%Y-%m-%d %H:%M')
Se leggi questo messaggio, le notifiche funzionano col nuovo token." >/dev/null && echo "inviato (controlla Telegram)" || echo "!! FALLITO"

  echo "   Dove si trova ancora il VECCHIO token (da aggiornare a mano, es. Uptime Kuma):"
  inventario "$OLD"
  unset NEW OLD NEWTOK
  ;;
*)
  echo "Uso: $0 inventario | applica"; exit 1;;
esac
