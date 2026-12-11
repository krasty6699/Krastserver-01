#!/bin/bash
# ES: Paso 1: crea el usuario de sistema del bot y un archivo de secretos propio, con solo las 2 claves necesarias (root 600).
# EN: Step 1: creates the bot's system user and its own secrets file, with only the 2 keys it needs (root 600).
# IT: Passo 1: crea l'utente di sistema del bot e un file di segreti suo, con solo le 2 chiavi necessarie (root 600).
# ----------------------------------------------------------------------
# =====================================================================
# krasty-bot - PASSAGGIO 1: utente di sistema + file segreti dedicato
# Da lanciare come root con:  sudo -i ; bash ~krasty/punto1/bot/bot-step1.sh 2>&1 | tee ~krasty/punto1/bot/step1.log
# NON tocca il bot in esecuzione.
# =====================================================================
set -euo pipefail
set +H

TS=$(date +%Y%m%d-%H%M%S)
SRC=/root/.backup-secrets
DIR=/etc/krasty-bot
ENVF=$DIR/bot.env
BK=/root/krasty-bot-pre-hardening-$TS.tar.gz
RB=/root/krasty-bot-rollback-step1-$TS.sh
KEYS='TELEGRAM_BOT_TOKEN|TELEGRAM_CHAT_ID'

echo "== [0] Controlli preliminari"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: HOME=$HOME, usa 'sudo -i' (regola K)"; exit 1; }
[ -r "$SRC" ]        || { echo "ERRORE: $SRC non leggibile"; exit 1; }
if getent passwd krasty-bot >/dev/null; then echo "ERRORE: utente krasty-bot esiste gia'"; exit 1; fi
if [ -e "$DIR" ]; then echo "ERRORE: $DIR esiste gia'"; exit 1; fi
echo "OK"

echo "== [1] Backup dello stato attuale del bot (punto di partenza di tutto il lavoro)"
tar czf "$BK" /etc/systemd/system/krasty-bot.service /usr/local/bin/krasty-bot.py
gzip -t "$BK" && tar tzf "$BK"
chmod 600 "$BK"
echo "Backup: $BK"

echo "== [2] Script di rollback"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback passaggio 1 (creato $TS)
set -u
userdel krasty-bot 2>/dev/null && echo "utente krasty-bot rimosso"
rm -rf "$DIR" && echo "$DIR rimossa"
EOF
chmod 700 "$RB"
echo "Rollback: $RB"

echo "== [3] Creo l'utente di sistema krasty-bot"
useradd --system --user-group --no-create-home \
        --home-dir /nonexistent --shell /usr/sbin/nologin \
        --comment "Krasty Telegram Bot (non privilegiato)" krasty-bot
getent passwd krasty-bot
id krasty-bot
passwd -S krasty-bot   # atteso: L (locked) = nessuna password valida

echo "== [4] Creo $ENVF con SOLO le 2 chiavi necessarie (niente NVIDIA: /riassumi eliminato)"
umask 077                       # tutto quello che creo da qui nasce privato
install -d -o root -g root -m 700 "$DIR"
grep -E "^[[:space:]]*(export[[:space:]]+)?($KEYS)=" "$SRC" \
  | sed -E 's/^[[:space:]]*export[[:space:]]+//; s/^[[:space:]]+//' > "$ENVF"
chown root:root "$ENVF"; chmod 600 "$ENVF"

echo "== [5] Verifica (stampo solo NOMI e LUNGHEZZE, mai i valori)"
for k in TELEGRAM_BOT_TOKEN TELEGRAM_CHAT_ID; do
  n=$(grep -c "^$k=" "$ENVF" || true)
  v=$(grep "^$k=" "$ENVF" | head -1 | cut -d= -f2- | tr -d "\"'")
  echo "  $k: righe=$n lunghezza=${#v}"
  [ "$n" -eq 1 ] || echo "  !! ATTENZIONE: attesa esattamente 1 riga per $k"
done
cid=$(grep '^TELEGRAM_CHAT_ID=' "$ENVF" | cut -d= -f2- | tr -d "\"' ")
case "$cid" in
  -*) echo "  TELEGRAM_CHAT_ID: e' un GRUPPO (inizia con -)";;
  *)  echo "  TELEGRAM_CHAT_ID: chat PRIVATA";;
esac
echo "  Chiavi presenti nel file:"; cut -d= -f1 "$ENVF" | sed 's/^/    /'
ls -ld "$DIR"; ls -l "$ENVF"

echo "== [6] Prova: krasty-bot NON deve poter leggere il file"
if sudo -u krasty-bot cat "$ENVF" >/dev/null 2>&1; then
  echo "  !! PROBLEMA: krasty-bot riesce a leggere $ENVF"
else
  echo "  OK: accesso negato a krasty-bot (come previsto)"
fi

echo "== FATTO. Il bot attuale non e' stato toccato:"
systemctl is-active krasty-bot
