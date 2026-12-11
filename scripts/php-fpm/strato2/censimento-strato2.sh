#!/bin/bash
# ============================================================
# censimento-strato2.sh v1 (06/12/2026) — DOVE SCRIVE php-fpm? (preparazione dello strato 2)
# SOLA LETTURA: non modifica niente, non riavvia niente, non legge config.php (solo chiavi
# NON segrete tramite occ). Serve a costruire la lista MISURATA dei ReadWritePaths per
# ProtectSystem=strict (strato 2b) e a controllare che ProtectSystem=full + ProtectHome +
# PrivateTmp (strato 2a) non tolgano niente che serve.
#
#   Uso (sudo -i), da un altro terminale:
#     bash /home/krasty/punto1/php-fpm/strato2/censimento-strato2.sh 2>&1 | tee /home/krasty/punto1/php-fpm/strato2/censimento.log
#
#   Variabili facoltative: CENSIMENTO_GIORNI=7 (finestra delle scritture osservate)
#
# Privacy: i percorsi dentro la cartella dati di Nextcloud (nomi utenti, nomi dei file) NON
# vengono stampati, solo contati; i nomi dei file di sessione (= ID di sessione) sono mascherati.
# ============================================================
set -uo pipefail          # niente -e: è un censimento, un pezzo che fallisce non deve fermare gli altri
export LC_ALL=C

GIORNI="${CENSIMENTO_GIORNI:-7}"
UNIT=php8.5-fpm.service
NC=/var/www/nextcloud
SESS=/var/lib/php/sessions
DATADIR=""                # impostata da leggi_occ (fallback $NC/data)

step() { echo; echo "== $*"; }
info() { echo "     $*"; }
ok()   { echo "  [OK]  $*"; }
warn() { echo "  [ATTENZIONE] $*"; }
ko()   { echo "  [ERRORE] $*"; exit 1; }

# ---------- funzioni pure (collaudate in locale con CENSIMENTO_SOLO_FUNZIONI=1) ----------

# Riduce un percorso a una "zona" stampabile:
#  - dentro la cartella dati  → "<datadir>/… (dati utenti)"   (niente nomi di utenti o file)
#  - file di sessione         → "<sessions>/sess_<ID>"
#  - altrimenti la cartella che lo contiene, tagliata a 4 livelli (/var/www/nextcloud/apps)
zona() {
    local p="$1" d
    if [ -n "$DATADIR" ] && { [ "$p" = "$DATADIR" ] || [[ "$p" == "$DATADIR"/* ]]; }; then
        echo "$DATADIR/… (dati utenti)"; return
    fi
    if [[ "$p" == "$SESS"/* ]]; then echo "$SESS/sess_<ID>"; return; fi
    d="$(dirname -- "$p")"
    awk -F/ '{ n = (NF > 5 ? 5 : NF); out = ""; for (i = 2; i <= n; i++) out = out "/" $i; print (out == "" ? "/" : out) }' <<<"$d"
}
# legge percorsi da stdin, stampa "conteggio zona" ordinati
aggrega() { local p; while IFS= read -r p; do [ -n "$p" ] && zona "$p"; done | sort | uniq -c | sort -rn; }
# flag ottali di /proc/PID/fdinfo → 0 se il descrittore è aperto in scrittura (O_WRONLY o O_RDWR)
in_scrittura() { local acc=$(( 8#$1 & 3 )); [ "$acc" -eq 1 ] || [ "$acc" -eq 2 ]; }

[ "${CENSIMENTO_SOLO_FUNZIONI:-0}" = 1 ] && return 0 2>/dev/null

# ---------- censimento ----------

T0=$(date +%s)
echo "censimento-strato2.sh v1 — $(date -u '+%F %T') UTC — finestra: ultimi $GIORNI giorni"
echo "SOLA LETTURA: nessun file viene modificato, nessun servizio riavviato."

step "1. Controlli preliminari"
[ "$(id -u)" -eq 0 ] && [ "$HOME" = /root ] || ko "serve sudo -i (HOME=$HOME)"
ok "root con sudo -i"
systemctl is-active --quiet "$UNIT" || ko "$UNIT non attivo"
ok "$UNIT attivo dal $(systemctl show "$UNIT" -p ActiveEnterTimestamp --value)"
[ -f "$NC/occ" ] || ko "$NC/occ non trovato"
ok "occ presente"

step "2. Protezioni attuali dell'unità (valori EFFETTIVI)"
systemctl show "$UNIT" -p DropInPaths -p ProtectSystem -p ProtectHome -p PrivateTmp \
    -p ReadWritePaths -p ReadOnlyPaths -p InaccessiblePaths -p RuntimeDirectory \
    -p LogsDirectory -p StateDirectory -p PIDFile | sed 's/^/     /'
info "esposizione: $(systemd-analyze security "$UNIT" --no-pager 2>&1 | tail -1 | sed 's/.*: //')"

step "3. Percorsi dichiarati da Nextcloud (solo chiavi NON segrete, via occ)"
# Elenco CHIUSO di chiavi: nessuna password, token o secret viene mai chiesta.
for k in datadirectory logfile tempdirectory updatedirectory cache_path skeletondirectory log_type apps_paths; do
    v="$(runuser -u www-data -- php "$NC/occ" --no-ansi config:system:get "$k" 2>&1)"; rc=$?
    if [ $rc -eq 0 ]; then info "$k = $(tr '\n' ' ' <<<"$v")"
    else info "$k = (non impostato)"; fi
    [ "$k" = datadirectory ] && [ $rc -eq 0 ] && DATADIR="${v%/}"
done
if [ -z "$DATADIR" ]; then DATADIR="$NC/data"; warn "datadirectory non letto: uso il default $DATADIR"; fi
info "filesystem della cartella dati: $(findmnt -no TARGET,SOURCE --target "$DATADIR" 2>&1)"
info "PHP (FPM): $(php-fpm8.5 -i 2>&1 | grep -E '^(upload_tmp_dir|sys_temp_dir|session.save_path|error_log) ' | awk '{printf "%s=%s  ", $1, $3}')"

step "4. Scritture OSSERVATE: file e cartelle di www-data modificati negli ultimi $GIORNI giorni"
info "(include anche cron di Nextcloud e occ, che girano come www-data FUORI da php-fpm: elenco per eccesso)"
MOUNTS="$( { echo /; for m in /tmp /var/tmp /run /dev/shm; do findmnt -no TARGET "$m"; done; findmnt -no TARGET --target "$DATADIR"; } 2>&1 | sort -u)"
OSS="$(for m in $MOUNTS; do
          find "$m" -xdev \( -path /proc -o -path /sys \) -prune -o -user www-data -newermt "$GIORNI days ago" -print
       done)"
info "voci trovate: $(grep -c . <<<"$OSS" || true)   (filesystem: $(tr '\n' ' ' <<<"$MOUNTS"))"
aggrega <<<"$OSS" | sed 's/^/     /'

step "5. Scritture POSSIBILI: dove www-data ha il permesso di scrivere (cima di ogni albero)"
info "cartelle di www-data, del gruppo www-data scrivibili, o scrivibili da tutti:"
for m in $MOUNTS; do
    find "$m" -xdev \( -path /proc -o -path /sys \) -prune -o -type d \
        \( -user www-data -perm -u+w -o -group www-data -perm -g+w -o -perm -o+w \) -print -prune
done | while IFS= read -r d; do
    if [ "$d" = "$DATADIR" ] || [[ "$d" == "$DATADIR"/* ]]; then echo "$DATADIR (dati utenti)"
    else stat -c '%A %U:%G %n' -- "$d"; fi
done | sort -u -k3 | sed 's/^/     /'
info "file di www-data dentro cartelle NON sue (scrivibili solo come file):"
for m in $MOUNTS; do
    find "$m" -xdev \( -path /proc -o -path /sys \) -prune -o -type f -user www-data -printf '%h\n'
done | sort | uniq -c | while read -r n d; do       # conteggio per cartella PRIMA, poi un solo stat per cartella
    [ "$(stat -c %U -- "$d")" = www-data ] && continue
    [[ "$d" == "$SESS" ]] && d="$SESS (sess_<ID>)"
    { [ "$d" = "$DATADIR" ] || [[ "$d" == "$DATADIR"/* ]]; } && d="$DATADIR/… (dati utenti)"
    printf '%7s %s\n' "$n" "$d"
done | sed 's/^/     /'

step "6. Descrittori aperti IN SCRITTURA adesso da php-fpm (master + worker)"
PIDS="$(pgrep -x php-fpm8.5 | tr '\n' ' ')"
info "processi: $(wc -w <<<"$PIDS")"
FDS="$(for pid in $PIDS; do
          for fi in /proc/"$pid"/fdinfo/*; do
              fl="$(awk '/^flags:/ {print $2}' "$fi" 2>/dev/null)" || continue   # fd chiuso nel frattempo: normale
              [ -n "$fl" ] && in_scrittura "$fl" || continue
              t="$(readlink "/proc/$pid/fd/${fi##*/}" 2>/dev/null)" || continue
              [[ "$t" == /* ]] && echo "$t"
          done
       done)"
info "descrittori in scrittura su file: $(grep -c . <<<"$FDS" || true)"
while IFS= read -r t; do [ -n "$t" ] || continue
    if [ "$t" = "$DATADIR" ] || [[ "$t" == "$DATADIR"/* ]]; then echo "$DATADIR/… (dati utenti)"
    elif [[ "$t" == "$SESS"/* ]]; then echo "$SESS/sess_<ID>"
    else echo "$t"; fi
done <<<"$FDS" | sort | uniq -c | sort -rn | sed 's/^/     /'

step "7. Socket UNIX che php-fpm potrebbe usare (in /run)"
find /run -xdev -type s -printf '%M %u:%g %p\n' 2>&1 | grep -vE '^s.* /run/(user|systemd)/' | sed 's/^/     /'

step "8. La cartella di Nextcloud (primo livello, solo proprietari e permessi)"
stat -c '%A %U:%G %n' -- "$NC" "$NC"/* "$NC"/.htaccess "$NC"/.user.ini 2>&1 | sed 's/^/     /'

step "9. /home e /root: php-fpm ci legge qualcosa? (per ProtectHome)"
HOMEFD="$(for pid in $PIDS; do ls -l /proc/"$pid"/fd 2>/dev/null; done | grep -cE ' -> /(home|root)/' || true)"
info "descrittori aperti in /home o /root adesso: $HOMEFD"
info "riferimenti a /home o /root nella configurazione di PHP-FPM e Apache:"
grep -rnE '/(home|root)/' /etc/php/8.5/fpm /etc/apache2/sites-enabled 2>&1 | sed 's/^/     /' || true

step "FINE"
info "durata: $(( $(date +%s) - T0 )) s — nessuna modifica fatta."
