#!/bin/bash
# ES: Volcado coherente de la base de datos de Nextcloud (MariaDB) sin detener el servicio, antes de cada copia Borg.
# ES: Comprueba que el volcado esté completo y lo sustituye de forma atómica; sin contraseñas (autenticación por socket).
# EN: Consistent dump of the Nextcloud database (MariaDB) without stopping the service, run before every Borg backup.
# EN: Checks that the dump is complete and replaces it atomically; no passwords (socket authentication).
# IT: Dump coerente del database di Nextcloud (MariaDB) senza fermare il servizio, prima di ogni backup Borg.
# IT: Verifica che il dump sia completo e lo sostituisce in modo atomico; nessuna password (autenticazione via socket).
# ----------------------------------------------------------------------
# ============================================================
# nextcloud-db-dump.sh — dump coerente del DB Nextcloud (MariaDB)
# Creato: 23/11/2026 (audit: il DB non era incluso nei backup Borg)
# Chiamato da: backup-critico.sh, backup-completo.sh (prima di borg create)
# Output: /var/backups/nextcloud-db/nextkrasty.sql
#   - sovrascritto ogni volta: la storia la tiene Borg (dedup)
#   - NON compresso apposta: Borg deduplica e comprime meglio il testo
# Auth: root via unix_socket, nessuna password nello script
# Restore: mariadb < nextkrasty.sql   (ricrea il DB, include CREATE DATABASE)
# ============================================================
set -euo pipefail
umask 077

DB="nextkrasty"
DIR="/var/backups/nextcloud-db"
OUT="$DIR/$DB.sql"
TMP="$OUT.tmp"

trap 'rm -f "$TMP"' EXIT

mkdir -p "$DIR"
chmod 700 "$DIR"

# --single-transaction: snapshot coerente InnoDB senza bloccare Nextcloud
mariadb-dump --single-transaction --quick --routines --events --triggers \
  --default-character-set=utf8mb4 --databases "$DB" > "$TMP"

# Verifica: un dump completo termina con "-- Dump completed"
if ! tail -n 1 "$TMP" | grep -q '^-- Dump completed'; then
    echo "[$(date)] ERR: dump $DB incompleto" >&2
    exit 1
fi

mv -f "$TMP" "$OUT"
echo "[$(date)] Dump DB $DB OK: $(du -h "$OUT" | cut -f1)"
