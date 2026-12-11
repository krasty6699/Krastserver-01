#!/bin/bash
# ES: Monta un archivo Borg local para recuperar archivos sueltos a mano (restauración rápida sin extraer todo).
# EN: Mounts a local Borg archive to recover single files by hand (quick restore without extracting everything).
# IT: Monta un archivio Borg locale per recuperare singoli file a mano (ripristino rapido senza estrarre tutto).
# ----------------------------------------------------------------------
set -e
source /root/.backup-secrets
export BORG_PASSPHRASE

if [ -z "$1" ]; then
  echo "Uso: sudo borg-mount.sh critico|completo [nome-archivio]"
  echo ""
  echo "Archivi disponibili:"
  echo "--- CRITICO ---"
  borg list /mnt/backup_critico/borg_critico 2>/dev/null || echo "Monta il disco critico!"
  echo ""
  echo "--- COMPLETO ---"
  borg list /mnt/backup_completo/borg_completo 2>/dev/null || echo "Monta il disco completo!"
  exit 1
fi

TYPE=$1
ARCH=$2
MNT=/mnt/restore

sudo mkdir -p $MNT

if [ "$TYPE" == "critico" ]; then
  REPO=/mnt/backup_critico/borg_critico
  mount /mnt/backup_critico || { echo "Accendi disco da App Tapo!"; exit 1; }
else
  REPO=/mnt/backup_completo/borg_completo
  mount /mnt/backup_completo || { echo "Accendi disco da App Tapo!"; exit 1; }
fi

if [ -z "$ARCH" ]; then
  ARCH=$(borg list --short $REPO | tail -n 1)
  echo "Uso ultimo archivio: $ARCH"
fi

echo "Monto $REPO::$ARCH in $MNT ..."
borg mount $REPO::$ARCH $MNT
echo "Fatto! Vai in $MNT e copia quello che ti serve"
echo "Quando hai finito: sudo borg umount $MNT"
