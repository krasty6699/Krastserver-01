#!/bin/bash
# ES: Quita del PC de administración los repositorios AMD para Ubuntu (en Debian): los controladores siguen siendo los de Debian.
# EN: Removes the Ubuntu AMD repositories from the (Debian) admin PC: the drivers remain Debian's own.
# IT: Toglie dal PC di amministrazione (Debian) i repository AMD per Ubuntu: i driver restano quelli di Debian.
# ----------------------------------------------------------------------
# =====================================================================
# KrasDebi - rimozione repository AMD per Ubuntu (23/11/2026)
#   sudo bash ~/Krastserver-01-Docs/krasdebi/krasdebi-amd-cleanup.sh 2>&1 | tee ~/Krastserver-01-Docs/krasdebi/amd-cleanup.log
# I driver della Radeon 780M restano quelli di Debian (kernel amdgpu + firmware-amd-graphics + Mesa):
# da questi repository era installato SOLO amdgpu-install.
# =====================================================================
set -euo pipefail
set +H
export DEBIAN_FRONTEND=noninteractive

TS=$(date +%Y%m%d-%H%M%S)
DEST=/root/apt-sources-disattivati/amd-$TS
BK=/root/krasdebi-pre-amd-cleanup-$TS.tar.gz
RB=/root/krasdebi-rollback-amd-$TS.sh

echo "== [0] Controlli"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo)"; exit 1; }
[ "$(hostname)" = "KrasDebi" ] || { echo "ERRORE: va lanciato su KrasDebi"; exit 1; }
if pgrep -x apt-get >/dev/null || pgrep -x apt >/dev/null || pgrep -x dpkg >/dev/null; then echo "ERRORE: apt/dpkg in esecuzione"; exit 1; fi
echo "Origine attuale di Mesa e libdrm (deve restare Debian):"
apt-cache policy libgl1-mesa-dri libdrm-amdgpu1 | grep -E "^[a-z]|\*\*\*" -A1 | grep -vE "^--" | sed 's/^/   /'
echo "OK"

echo "== [1] Backup + rollback"
tar czf "$BK" /etc/apt/sources.list.d /etc/apt/preferences.d /etc/apt/keyrings 2>&1 | grep -v "Removing leading\|Eliminando" || true
gzip -t "$BK" && echo "   backup: $BK"; chmod 600 "$BK"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback rimozione repo AMD (creato $TS)
set -eu
tar xzpf "$BK" -C /
apt-get update </dev/null
echo "repository AMD ripristinati (amdgpu-install si reinstalla con: apt-get install amdgpu-install)"
EOF
chmod 700 "$RB"; echo "   rollback: $RB"

echo "== [2] Rimuovo amdgpu-install (unico pacchetto installato da repo.radeon.com)"
apt-get purge -y amdgpu-install </dev/null

echo "== [3] Sposto repository, pin di priorita' e chiave AMD in $DEST"
mkdir -p "$DEST"
for f in /etc/apt/sources.list.d/amdgpu.sources /etc/apt/sources.list.d/rocm.sources \
         /etc/apt/sources.list.d/amdgpu.list.bak /etc/apt/sources.list.d/amdgpu-proprietary.list.bak \
         /etc/apt/sources.list.d/rocm.list.bak /etc/apt/preferences.d/repo-radeon-pin-600 \
         /etc/apt/keyrings/rocm.gpg; do
  [ -e "$f" ] && mv -v "$f" "$DEST/" || true
done
if grep -rqs "repo.radeon.com" /etc/apt/sources.list /etc/apt/sources.list.d/ /etc/apt/preferences.d/; then
  echo "   !! resta ancora un riferimento a repo.radeon.com:"; grep -rls "repo.radeon.com" /etc/apt/ || true
else echo "   nessun riferimento a repo.radeon.com rimasto in /etc/apt"; fi

echo "== [4] apt update e verifiche"
apt-get update </dev/null 2>&1 | grep -viE "^(Obj|Hit|Des|Get|Leyendo|Reading)" || true
echo "Origine di Mesa e libdrm DOPO (Debian):"
apt-cache policy libgl1-mesa-dri libdrm-amdgpu1 | grep -E "^[a-z]|\*\*\*" -A1 | grep -vE "^--" | sed 's/^/   /'
echo "Pacchetti installati senza piu' un repository (dovrebbe essere vuoto):"
apt list --installed 2>/dev/null | grep -E "noble|,local\]" | sed 's/^/   /' || echo "   (nessuno)"
echo "Driver in uso: $(lspci -k 2>/dev/null | grep -A2 -i vga | grep 'driver in use' | sed 's/^\s*//')"
echo "== FATTO. Rollback: sudo bash $RB"
