#!/bin/bash
# ES: Copia de seguridad Borg CRÍTICA diaria: archivos de Nextcloud + volcado de la base de datos, en disco USB local y en BorgBase.
# ES: Mismo ciclo que la copia completa (bloqueo, enchufe, comprobaciones, Telegram), con su propio disco y sus propios archivos.
# EN: Daily CRITICAL Borg backup: Nextcloud files + database dump, to a local USB disk and to BorgBase.
# EN: Same cycle as the full backup (lock, smart plug, checks, Telegram), with its own disk and archives.
# IT: Backup Borg CRITICO giornaliero: file di Nextcloud + dump del database, su disco USB locale e su BorgBase.
# IT: Stesso ciclo del backup completo (lock, presa, controlli, Telegram), con disco e archivi propri.
# ----------------------------------------------------------------------
set -e
set -o pipefail
set +H
set -a
source /root/.backup-secrets
set +a

MNT="/mnt/backup_critico"
REPO="$MNT/borg_critico"
NOTIFY="/usr/local/bin/notify-telegram.sh"
UUID_CRITICO="DISK_UUID_CRITICAL"
DEV_CRITICO="/dev/disk/by-uuid/$UUID_CRITICO"

fail_and_stop() {
    local reason="$1"
    set +e
    echo "[$(date)] FALLITO: $reason" >&2
    "$NOTIFY" "❌ <b>Backup CRÍTICO fallido</b> en krastserver-01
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
echo "[$(date)] CRITICO: attendo lock $LOCK_FILE (max 60 min)..."
if ! flock -w 3600 9; then
    echo "[$(date)] CRITICO: lock NON ottenuto dopo 60 min, esco senza toccare dischi/P110" >&2
    "$NOTIFY" "⏳ <b>Backup CRÍTICO NO ejecutado</b> en krastserver-01
🕒 $(date '+%Y-%m-%d %H:%M')
Otro backup ocupa los discos desde hace más de 60 min" || true
    exit 75
fi
echo "[$(date)] CRITICO: lock ottenuto"
# --- FINE LOCK ---

trap 'fail_and_stop "ERR inesperado (comando: $BASH_COMMAND)"' ERR

echo "[$(date)] Critico start"

# --- SANITY CHECK segreti ---
[ -n "${BORG_PASSPHRASE:-}"  ] || fail_and_stop "BORG_PASSPHRASE no definida en /root/.backup-secrets"
[ -n "${BORG_REPO_REMOTE:-}" ] || fail_and_stop "BORG_REPO_REMOTE no definida en /root/.backup-secrets"

# --- ACCENSIONE BOX USB (23/11/2026) ---
# Lo script gestisce da se' l'intero ciclo accendi->backup->spegni, dentro il lock.
# Non bloccante: se la P110 non risponde, il pre-flight verifica comunque il disco.
echo "[$(date)] Accendo P110 (box USB backup)..."
/usr/bin/python3 /usr/local/bin/tapo-on.py || echo "[$(date)] WARN: tapo-on.py fallito, proseguo col pre-flight" >&2
# --- FINE ACCENSIONE ---

# --- INIZIO PATCH PRE-FLIGHT CRITICO (REV 27/10/2026) ---
echo "[$(date)] Pre-flight CRITICO: cerco device $DEV_CRITICO (max 180s)"
for i in $(seq 1 180); do
    if [ -b "$DEV_CRITICO" ]; then
        echo "[$(date)] Device apparso dopo ${i}s"
        break
    fi
    sleep 1
done
[ -b "$DEV_CRITICO" ] || fail_and_stop "device $DEV_CRITICO no ha aparecido tras 180 s"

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
# --- FINE PATCH PRE-FLIGHT CRITICO ---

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

[ -d "$REPO" ] || borg init --encryption=repokey "$REPO"

borg create --stats --compression zstd,6 \
  --exclude '*/cache/*' \
  --exclude '*/tmp/*' \
  --exclude '*/thumbnails/*' \
  --exclude '*/trashbin/*' \
  --exclude '*/appdata_*/preview/*' \
  "$REPO"::nextcloud-{now:%Y-%m-%d_%H%M} /var/www/nextcloud "$DB_DUMP_DIR"

borg prune -v --list "$REPO" --keep-daily=7 --keep-weekly=4 --keep-monthly=6
borg compact "$REPO"

# --- INIZIO COPIA OFF-SITE (BORGBASE) ---
# NOTA: --glob-archives 'nextcloud-*' per NON toccare gli archivi full-* del completo
echo "[$(date)] Avvio backup OFF-SITE (BorgBase)..."
OFFSITE_OK=0

if borg create --stats --compression zstd,6 \
  --exclude '*/cache/*' \
  --exclude '*/tmp/*' \
  --exclude '*/thumbnails/*' \
  --exclude '*/trashbin/*' \
  --exclude '*/appdata_*/preview/*' \
  "$BORG_REPO_REMOTE"::nextcloud-{now:%Y-%m-%d_%H%M} /var/www/nextcloud "$DB_DUMP_DIR"
then
    if borg prune -v --list "$BORG_REPO_REMOTE" --glob-archives 'nextcloud-*' \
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
    "$NOTIFY" "⚠️ <b>OFF-SITE (BorgBase) CRÍTICO FALLIDO</b> en krastserver-01
🕒 $(date '+%Y-%m-%d %H:%M')
✅ Backup LOCAL íntegro
❌ Off-site CRÍTICO NO actualizado — revisar conexión/cuota" || true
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

MSG="✅ <b>Backup CRÍTICO OK</b> en krastserver-01
🕒 $(date '+%Y-%m-%d %H:%M')
💾 Repo: $SIZE
$DB_STATE
$OFFSITE_STATE
📦 Últimas copias:
$LIST"

echo "[$(date)] Critico OK - $SIZE"
"$NOTIFY" "$MSG" || true
