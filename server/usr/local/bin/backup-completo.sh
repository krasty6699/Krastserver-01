#!/bin/bash
# ES: Copia de seguridad Borg COMPLETA (sistema, datos, web, configuración): disco USB local + copia externa en BorgBase.
# ES: Bloqueo compartido con la copia crítica, enciende/apaga el enchufe del disco, verifica el disco antes de montar y avisa por Telegram.
# EN: FULL Borg backup (system, data, web, configuration): local USB disk + off-site copy on BorgBase.
# EN: Shared lock with the critical backup, powers the disk's smart plug on/off, checks the disk before mounting, alerts via Telegram.
# IT: Backup Borg COMPLETO (sistema, dati, web, configurazione): disco USB locale + copia off-site su BorgBase.
# IT: Lock condiviso con il backup critico, accende/spegne la presa del disco, controlla il disco prima di montarlo e avvisa su Telegram.
# ----------------------------------------------------------------------
set -e
set -o pipefail
set +H
set -a
source /root/.backup-secrets
set +a

MNT="/mnt/backup_completo"
REPO="$MNT/borg_completo"
NOTIFY="/usr/local/bin/notify-telegram.sh"
UUID_COMPLETO="DISK_UUID_FULL"
DEV_COMPLETO="/dev/disk/by-uuid/$UUID_COMPLETO"

fail_and_stop() {
    local reason="$1"
    set +e
    echo "[$(date)] FALLITO: $reason" >&2
    "$NOTIFY" "❌ <b>Backup COMPLETO fallido</b> en krastserver-01
🕒 $(date '+%Y-%m-%d %H:%M:%S')
Motivo: $reason" || true
    if mountpoint -q "$MNT"; then
        umount "$MNT" 2>/dev/null || umount -l "$MNT" 2>/dev/null || true
    fi
    /usr/bin/python3 /usr/local/bin/tapo-off.py || true
    exit 1
}
# --- LOCK CONDIVISO CRITICO/COMPLETO (23/11/2026) ---
# Stesso box USB e stessa P110 per entrambi i dischi (e tapo-off.py smonta TUTTI e due):
# mai due backup insieme. flock: il kernel rilascia il lock anche se lo script muore.
# Va PRIMA del trap ERR: se non otteniamo il lock usciamo SENZA toccare dischi/P110.
LOCK_FILE="/run/krasty-backup.lock"
exec 9>>"$LOCK_FILE"
echo "[$(date)] COMPLETO: attendo lock $LOCK_FILE (max 60 min)..."
if ! flock -w 3600 9; then
    echo "[$(date)] COMPLETO: lock NON ottenuto dopo 60 min, esco senza toccare dischi/P110" >&2
    "$NOTIFY" "⏳ <b>Backup COMPLETO NO ejecutado</b> en krastserver-01
🕒 $(date '+%Y-%m-%d %H:%M')
Otro backup ocupa los discos desde hace más de 60 min" || true
    exit 75
fi
echo "[$(date)] COMPLETO: lock ottenuto"
# --- FINE LOCK ---

trap 'fail_and_stop "ERR inesperado (comando: $BASH_COMMAND)"' ERR

echo "[$(date)] Completo start"

# --- SANITY CHECK segreti ---
[ -n "${BORG_PASSPHRASE:-}"  ] || fail_and_stop "BORG_PASSPHRASE no definida en /root/.backup-secrets"
[ -n "${BORG_REPO_REMOTE:-}" ] || fail_and_stop "BORG_REPO_REMOTE no definida en /root/.backup-secrets"

# --- ACCENSIONE BOX USB (23/11/2026) ---
# Lo script gestisce da se' l'intero ciclo accendi->backup->spegni, dentro il lock.
# Non bloccante: se la P110 non risponde, il pre-flight verifica comunque il disco.
echo "[$(date)] Accendo P110 (box USB backup)..."
/usr/bin/python3 /usr/local/bin/tapo-on.py || echo "[$(date)] WARN: tapo-on.py fallito, proseguo col pre-flight" >&2
# --- FINE ACCENSIONE ---

# --- INIZIO PATCH PRE-FLIGHT COMPLETO (REV 27/10/2026) ---
echo "[$(date)] Pre-flight COMPLETO: cerco device $DEV_COMPLETO (max 180s)"
for i in $(seq 1 180); do
    if [ -b "$DEV_COMPLETO" ]; then
        echo "[$(date)] Device apparso dopo ${i}s"
        break
    fi
    sleep 1
done
[ -b "$DEV_COMPLETO" ] || fail_and_stop "device $DEV_COMPLETO no ha aparecido tras 180 s"

if ! mountpoint -q "$MNT"; then
    chmod 755 "$MNT"
    echo "[$(date)] Mount $MNT in corso (disco freddo: fino a ~4 min, mostro progresso)..."
    mount "$MNT" &
    MOUNT_PID=$!
    MOUNT_START=$(date +%s)
    while kill -0 "$MOUNT_PID" 2>/dev/null; do
        ELAPSED=$(($(date +%s) - MOUNT_START))
        if [ "$ELAPSED" -ge 300 ]; then
            echo "[$(date)] ERR: mount >300s, kill" >&2
            kill -9 "$MOUNT_PID" 2>/dev/null || true
            fail_and_stop "mount >300s (watchdog)"
        fi
        echo "[$(date)] ... mount in corso (${ELAPSED}s)"
        sleep 5
    done
    wait "$MOUNT_PID"
    MOUNT_RC=$?
    if [ "$MOUNT_RC" -ne 0 ]; then
        fail_and_stop "mount fallido (rc=$MOUNT_RC, tras $(($(date +%s) - MOUNT_START)) s)"
    fi
    echo "[$(date)] Mount OK in $(($(date +%s) - MOUNT_START))s"
fi

mountpoint -q "$MNT" || fail_and_stop "$MNT no montado tras el mount"
FS=$(df -P "$MNT" | tail -1 | awk '{print $1}')
if [[ "$FS" == /dev/mapper/ubuntu--vg-* ]]; then
    fail_and_stop "¡$MNT está en el LVM raíz! (FS=$FS)"
fi
# --- FINE PATCH PRE-FLIGHT COMPLETO ---

# --- DUMP DATABASE NEXTCLOUD (23/11/2026) ---
# Non bloccante: se fallisce si salvano comunque i file e si notifica.
DB_DUMP_DIR="/var/backups/nextcloud-db"
DB_STATE="🗄️ Dump de la BD OK"
if ! /usr/local/bin/nextcloud-db-dump.sh; then
    DB_STATE="⚠️ Dump de la BD FALLIDO (se conserva el último dump válido)"
    "$NOTIFY" "⚠️ <b>Dump de la BD de Nextcloud FALLIDO</b> en krastserver-01
🕒 $(date '+%Y-%m-%d %H:%M')
✅ El backup de los archivos continúa
❌ Base de datos NO actualizada en esta copia" || true
fi
# --- FINE DUMP DATABASE ---

# --- PERCORSI BACKUP (23/11/2026: aggiunti DB dump, script, web, /root, crontab) ---
BACKUP_PATHS=(
  /var/www/nextcloud
  /home
  /etc
  /opt/uptime-kuma/data
  "$DB_DUMP_DIR"
  /usr/local/bin
  /var/www/krasty-portfolio
  /var/www/krast-dash
  /root
  /var/spool/cron/crontabs
)

[ -d "$REPO" ] || borg init --encryption=repokey "$REPO"

# AGGIUNTO /opt/uptime-kuma/data AL BACKUP LOCALE
borg create --stats --compression zstd,6 \
  --exclude '*/cache/*' \
  --exclude '*/tmp/*' \
  --exclude '*/thumbnails/*' \
  --exclude '*/trashbin/*' \
  --exclude '*/appdata_*/preview/*' \
  --exclude '/home/*/.cache/*' \
  --exclude '/root/.cache/*' \
  --exclude '*/.thumbnails/*' \
  --exclude '*/__pycache__/*' \
  "$REPO"::full-{now:%Y-%m-%d_%H%M} "${BACKUP_PATHS[@]}"

borg prune -v --list "$REPO" --keep-daily=7 --keep-weekly=4 --keep-monthly=6
borg compact "$REPO"

# --- INIZIO COPIA OFF-SITE (BORGBASE) ---
echo "[$(date)] Avvio backup OFF-SITE (BorgBase)..."
OFFSITE_OK=0

# AGGIUNTO /opt/uptime-kuma/data AL BACKUP OFF-SITE
if borg create --stats --compression zstd,6 \
  --exclude '*/cache/*' \
  --exclude '*/tmp/*' \
  --exclude '*/thumbnails/*' \
  --exclude '*/trashbin/*' \
  --exclude '*/appdata_*/preview/*' \
  --exclude '/home/*/.cache/*' \
  --exclude '/root/.cache/*' \
  --exclude '*/.thumbnails/*' \
  --exclude '*/__pycache__/*' \
  "$BORG_REPO_REMOTE"::full-{now:%Y-%m-%d_%H%M} "${BACKUP_PATHS[@]}"
then
    if borg prune -v --list "$BORG_REPO_REMOTE" --glob-archives 'full-*' \
         --keep-daily=7 --keep-weekly=4 --keep-monthly=6
    then
        OFFSITE_OK=1
    else
        echo "[$(date)] OFF-SITE prune FALLITO" >&2
    fi
else
    echo "[$(date)] OFF-SITE create FALLITO" >&2
fi

if [ "$OFFSITE_OK" -eq 0 ]; then
    "$NOTIFY" "⚠️ <b>OFF-SITE (BorgBase) FALLIDO</b> en krastserver-01
🕒 $(date '+%Y-%m-%d %H:%M')
✅ Backup LOCAL íntegro
❌ Off-site NO actualizado — revisar conexión/cuota" || true
fi
# --- FINE COPIA OFF-SITE ---

SIZE=$(du -sh "$REPO" 2>/dev/null | awk '{print $1}') || SIZE="n/a"
LIST=$(borg list "$REPO" --last 3 --short 2>/dev/null | tail -n 3) || LIST="(error al leer la lista)"

# --- UMOUNT con retry + lazy ---
UMOUNT_OK=1
if mountpoint -q "$MNT"; then
    echo "[$(date)] Smontaggio $MNT..."
    for attempt in 1 2 3; do
        umount "$MNT" 2>/dev/null && break
        sleep 2
    done
    if mountpoint -q "$MNT"; then
        echo "[$(date)] WARN: umount fallito, provo lazy" >&2
        umount -l "$MNT" 2>/dev/null || true
        sleep 1
        if mountpoint -q "$MNT"; then
            echo "[$(date)] ERR: $MNT ancora montato dopo lazy umount" >&2
            UMOUNT_OK=0
        fi
    fi
    [ "$UMOUNT_OK" -eq 1 ] && echo "[$(date)] $MNT smontato"
fi
if [ "$UMOUNT_OK" -eq 1 ]; then
    chmod 000 "$MNT"
else
    echo "[$(date)] WARN: $MNT ancora montato, salto chmod 000" >&2
fi

/usr/bin/python3 /usr/local/bin/tapo-off.py || true

if [ "$OFFSITE_OK" -eq 1 ]; then
    OFFSITE_STATE="☁️ off-site OK"
else
    OFFSITE_STATE="⚠️ off-site KO (ver aviso)"
fi
if [ "$UMOUNT_OK" -eq 0 ]; then
    OFFSITE_STATE="$OFFSITE_STATE
⚠️ umount fallido (disco todavía montado)"
fi

# Marker ultimo backup (per portfolio live status — Step 2)
date -u +%Y-%m-%dT%H:%M:%SZ > /var/log/krasty-backup-last.txt

MSG="✅ <b>Backup COMPLETO OK</b> en krastserver-01
🕒 $(date '+%Y-%m-%d %H:%M')
💾 Repo: $SIZE
$DB_STATE
$OFFSITE_STATE
📦 Últimas copias:
$LIST"

echo "[$(date)] Completo OK - $SIZE"
"$NOTIFY" "$MSG" || true
