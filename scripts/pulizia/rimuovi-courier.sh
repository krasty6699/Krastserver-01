#!/bin/bash
# rimuovi-courier.sh — toglie l'account di sistema ORFANO "courier" (uid 106, gid 112)
# rimasto dopo il purge di courier-mta (installato per errore il 24/11/2026).
# Trovato da rkhunter il 29/11/2026 ("User 'courier' has been added to the passwd file").
#
# Uso (sudo -i):
#   bash rimuovi-courier.sh            -> DRY-RUN: solo controlli, non cambia niente
#   bash rimuovi-courier.sh --applica  -> backup + rollback + rimozione + verifiche
# Log: ... 2>&1 | tee ~krasty/punto1/pulizia/{dry,apply}-courier.log
set -euo pipefail
umask 077

TS=$(date +%Y%m%d-%H%M%S)
UTENTE=courier
UID_ATTESO=106
GID_ATTESO=112
HOME_ATTESA=/var/lib/courier
BACKUP=/root/courier-pre-$TS.tar.gz
ROLLBACK=/root/courier-rollback-$TS.sh
APPLICA=0
[[ "${1:-}" == "--applica" ]] && APPLICA=1

ok()   { echo "  [OK]   $*"; }
stop() { echo "  [STOP] $*"; exit 1; }
echo "=== rimuovi-courier.sh $TS — modalità: $([[ $APPLICA = 1 ]] && echo APPLICA || echo DRY-RUN) ==="

# ---------- 1. controlli preliminari (sola lettura) ----------
echo "--- 1. controlli preliminari"
[[ $EUID -eq 0 ]] || stop "serve root (sudo -i)"
ok "root"

RIGA_P=$(getent passwd "$UTENTE" || true)
[[ -n "$RIGA_P" ]] || stop "l'utente $UTENTE non esiste (già rimosso?)"
IFS=: read -r _ _ U G _ H SH <<<"$RIGA_P"
[[ "$U" == "$UID_ATTESO" && "$G" == "$GID_ATTESO" ]] || stop "uid/gid inattesi: $U/$G (attesi $UID_ATTESO/$GID_ATTESO)"
[[ "$H" == "$HOME_ATTESA" ]] || stop "home inattesa: $H"
[[ "$SH" == "/usr/sbin/nologin" ]] || stop "shell inattesa: $SH"
ok "passwd: $RIGA_P"

RIGA_G=$(getent group "$UTENTE" || true)
[[ "$RIGA_G" == "courier:x:$GID_ATTESO:" ]] || stop "gruppo inatteso o con membri: '$RIGA_G'"
ok "group: $RIGA_G (nessun membro)"

ALTRI=$(awk -F: -v g="$GID_ATTESO" -v u="$UTENTE" '$4==g && $1!=u {print $1}' /etc/passwd)
[[ -z "$ALTRI" ]] || stop "altri utenti hanno gid $GID_ATTESO come primario: $ALTRI"
ok "nessun altro utente usa il gruppo $GID_ATTESO"

PROC=$(ps -u "$UTENTE" -o pid= 2>/dev/null || true)
[[ -z "$PROC" ]] || stop "processi attivi dell'utente $UTENTE: $PROC"
ok "nessun processo"

PKG=$(dpkg -l 2>/dev/null | awk '$2 ~ /courier/ {print $1, $2}')
[[ -z "$PKG" ]] || stop "ci sono ancora pacchetti courier: $PKG"
ok "nessun pacchetto courier (dpkg -l)"

DPKGS=$(dpkg -S "$HOME_ATTESA" 2>&1 || true)
if [[ "$DPKGS" != *"no path found"* ]]; then stop "$HOME_ATTESA appartiene a un pacchetto: $DPKGS"; fi
ok "$HOME_ATTESA non appartiene a nessun pacchetto"

[[ -d "$HOME_ATTESA" && ! -L "$HOME_ATTESA" ]] || stop "$HOME_ATTESA non è una cartella vera"
ELENCO_HOME=$(find "$HOME_ATTESA" -printf '%M %s byte %TY-%Tm-%Td %TH:%TM %u:%g %p\n')
echo "$ELENCO_HOME" | sed 's/^/         /'
# v2 (29/11): il dry-run v1 ha trovato 3 file (resti di courierd del 24/11, non leggibili senza root).
# Ammessi SOLO questi nomi esatti, solo file regolari vuoti/piccoli o FIFO, fermi a prima del 25/11.
AMMESSI=( "$HOME_ATTESA/tmp/courierd.lock" "$HOME_ATTESA/tmp/trigger" "$HOME_ATTESA/filters/.lock" )
LIMITE=$(date -d '2026-11-25 00:00:00 UTC' +%s)
while IFS= read -r f; do
  [[ -z "$f" ]] && continue
  amm=0; for a in "${AMMESSI[@]}"; do [[ "$f" == "$a" ]] && amm=1; done
  [[ $amm = 1 ]] || stop "file NON previsto in $HOME_ATTESA: $f"
  TIPO=$(stat -c %F "$f"); DIM=$(stat -c %s "$f"); MT=$(stat -c %Y "$f")
  [[ "$TIPO" == "regular empty file" || "$TIPO" == "regular file" || "$TIPO" == "fifo" ]] || stop "$f: tipo inatteso '$TIPO'"
  [[ $DIM -le 64 ]] || stop "$f: troppo grande ($DIM byte) per un lock/trigger"
  [[ $MT -lt $LIMITE ]] || stop "$f: modificato dopo il 24/11 ($(stat -c %y "$f")): qualcosa lo usa?"
  ok "$f = $TIPO, $DIM byte, $(stat -c %y "$f" | cut -c1-19) (resto di courierd)"
done < <(find "$HOME_ATTESA" -mindepth 1 ! -type d)
ok "$HOME_ATTESA contiene solo cartelle e i 3 resti previsti"

# file di courier FUORI dalla sua home: devono essere 0
FUORI=$(find / -xdev \( -user "$UTENTE" -o -group "$UTENTE" \) ! -path "$HOME_ATTESA" ! -path "$HOME_ATTESA/*" 2>/dev/null || true)
[[ -z "$FUORI" ]] || stop "file di $UTENTE fuori da $HOME_ATTESA: $FUORI"
ok "nessun file di $UTENTE fuori dalla home (find / -xdev)"

CRON=$(ls /var/spool/cron/crontabs/"$UTENTE" 2>/dev/null || true)
[[ -z "$CRON" ]] || stop "esiste un crontab per $UTENTE"
SUDOERS=$(grep -rlw "$UTENTE" /etc/sudoers /etc/sudoers.d 2>/dev/null || true)
[[ -z "$SUDOERS" ]] || stop "$UTENTE citato in sudoers: $SUDOERS"
ok "nessun crontab, nessuna regola sudoers"

# stato di partenza da confrontare dopo
PWCK_PRIMA=$(pwck -r 2>&1 || true)
GRPCK_PRIMA=$(grpck -r 2>&1 || true)
FALLITE_PRIMA=$(systemctl --failed --no-legend | wc -l)
N_PASSWD_PRIMA=$(wc -l < /etc/passwd); N_GROUP_PRIMA=$(wc -l < /etc/group)
ok "prima: passwd $N_PASSWD_PRIMA righe, group $N_GROUP_PRIMA righe, unità fallite $FALLITE_PRIMA"

if [[ $APPLICA = 0 ]]; then
  echo "=== DRY-RUN completato: tutti i controlli OK, nulla modificato. Per applicare: --applica ==="
  exit 0
fi

# ---------- 2. backup ----------
echo "--- 2. backup"
tar czf "$BACKUP" /etc/passwd /etc/shadow /etc/group /etc/gshadow "$HOME_ATTESA"
gzip -t "$BACKUP" || stop "backup corrotto"
CONTENUTO=$(tar tzf "$BACKUP")
for f in etc/passwd etc/shadow etc/group etc/gshadow var/lib/courier/; do
  grep -qxF "$f" <<<"$CONTENUTO" || stop "nel backup manca $f"
done
chmod 600 "$BACKUP"
ok "backup $BACKUP ($(stat -c %s "$BACKUP") byte, 5 voci verificate)"

# ---------- 3. rollback (mirato: ricrea gruppo, utente e cartelle; NON sovrascrive passwd/shadow interi) ----------
cat > "$ROLLBACK" <<EOF
#!/bin/bash
# Rollback di rimuovi-courier.sh $TS: ricrea gruppo e utente courier come prima.
set -euo pipefail
getent group $UTENTE >/dev/null || groupadd -r -g $GID_ATTESO $UTENTE
getent passwd $UTENTE >/dev/null || useradd -r -u $UID_ATTESO -g $GID_ATTESO -d $HOME_ATTESA -M -s /usr/sbin/nologin $UTENTE
tar xzpf $BACKUP -C / var/lib/courier
getent passwd $UTENTE; getent group $UTENTE; find $HOME_ATTESA -printf '%M %u:%g %p\n'
echo "Rollback completato. (Le copie COMPLETE di passwd/shadow/group/gshadow sono in $BACKUP, da usare solo a mano.)"
EOF
chmod 700 "$ROLLBACK"
bash -n "$ROLLBACK" || stop "rollback con errori di sintassi"
ok "rollback $ROLLBACK (sintassi OK)"

# ---------- 4. rimozione ----------
echo "--- 4. rimozione"
userdel "$UTENTE"
ok "userdel $UTENTE"
if getent group "$UTENTE" >/dev/null; then groupdel "$UTENTE"; ok "groupdel $UTENTE"; else ok "gruppo già tolto da userdel"; fi
rm -r --one-file-system -- "$HOME_ATTESA"
ok "rimossa $HOME_ATTESA"

# ---------- 5. verifiche ----------
echo "--- 5. verifiche"
ERR=0
[[ -z "$(getent passwd "$UTENTE" || true)" ]] && ok "utente assente" || { echo "  [ERR] utente ancora presente"; ERR=1; }
[[ -z "$(getent group "$UTENTE" || true)" ]] && ok "gruppo assente" || { echo "  [ERR] gruppo ancora presente"; ERR=1; }
[[ ! -e "$HOME_ATTESA" ]] && ok "$HOME_ATTESA assente" || { echo "  [ERR] $HOME_ATTESA ancora presente"; ERR=1; }
N_PASSWD_DOPO=$(wc -l < /etc/passwd); N_GROUP_DOPO=$(wc -l < /etc/group)
[[ $N_PASSWD_DOPO -eq $((N_PASSWD_PRIMA-1)) && $N_GROUP_DOPO -eq $((N_GROUP_PRIMA-1)) ]] \
  && ok "passwd $N_PASSWD_PRIMA→$N_PASSWD_DOPO, group $N_GROUP_PRIMA→$N_GROUP_DOPO (esattamente 1 riga in meno)" \
  || { echo "  [ERR] righe inattese: passwd $N_PASSWD_PRIMA→$N_PASSWD_DOPO, group $N_GROUP_PRIMA→$N_GROUP_DOPO"; ERR=1; }
PWCK_DOPO=$(pwck -r 2>&1 || true); GRPCK_DOPO=$(grpck -r 2>&1 || true)
# pwck/grpck: dopo non devono comparire problemi NUOVI (righe presenti dopo ma non prima)
NUOVI=$(comm -13 <(printf '%s\n%s\n' "$PWCK_PRIMA" "$GRPCK_PRIMA" | sort) <(printf '%s\n%s\n' "$PWCK_DOPO" "$GRPCK_DOPO" | sort) | grep -v '^$' || true)
[[ -z "$NUOVI" ]] && ok "pwck/grpck: nessun problema nuovo" || { echo "  [ERR] pwck/grpck nuovi: $NUOVI"; ERR=1; }
FALLITE_DOPO=$(systemctl --failed --no-legend | wc -l)
[[ $FALLITE_DOPO -le $FALLITE_PRIMA ]] && ok "unità fallite: $FALLITE_PRIMA→$FALLITE_DOPO" || { echo "  [ERR] unità fallite $FALLITE_PRIMA→$FALLITE_DOPO"; ERR=1; }
id krasty >/dev/null && id BREAKGLASS_USER >/dev/null && id krasty-ro >/dev/null && ok "utenti nostri intatti (krasty, BREAKGLASS_USER, krasty-ro)" || { echo "  [ERR] utenti nostri"; ERR=1; }

if [[ $ERR -ne 0 ]]; then
  echo "=== ERRORI nelle verifiche: ROLLBACK AUTOMATICO ==="
  bash "$ROLLBACK"
  exit 1
fi
echo "=== FATTO. Backup $BACKUP — rollback $ROLLBACK ==="
echo "Poi: rkhunter --propupd (baseline delle proprietà dei file); AIDE di domani vedrà passwd/shadow/group/gshadow, /var/lib/courier e i file in /root."
