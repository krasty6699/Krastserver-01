#!/bin/bash
# ES: Lo contrario de verifica-allineamento.sh: comprueba que cada archivo NUESTRO instalado en el servidor esté en server/.
# ES: Lista las carpetas de configuración con el acceso de solo lectura; los archivos de paquetes se excluyen con su motivo.
# EN: The reverse of verifica-allineamento.sh: checks that every file of OURS installed on the server is in server/.
# EN: It lists the configuration folders through the read-only access; package files are excluded, each with its reason.
# IT: Il rovescio di verifica-allineamento.sh: controlla che ogni file NOSTRO installato sul server sia in server/.
# IT: Elenca le cartelle di configurazione con l'accesso di sola lettura; i file dei pacchetti sono esclusi, ognuno col suo motivo.
# ----------------------------------------------------------------------
# verifica-copertura.sh — il rovescio di verifica-allineamento.sh (24/11/2026)
# verifica-allineamento.sh controlla che i file di server/ siano uguali a quelli installati.
# Questo controlla il contrario: che ogni file NOSTRO installato sul server sia in server/.
# Come: elenca (con "kro ls", sola lettura) le cartelle dove mettiamo configurazioni e script,
# e segnala ogni file regolare assente in server/ e non escluso in copertura-ignora.txt.
# Nato dalla revisione per il repo pubblico: 14 file installati mancavano in server/.
# Uso: bash scripts/git/verifica-copertura.sh      (esce con 1 se manca qualcosa)
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
command -v kro >/dev/null || { echo "kro non trovato (~/.local/bin/kro)"; exit 1; }
IGNORA=scripts/git/copertura-ignora.txt
[ -r "$IGNORA" ] || { echo "manca $IGNORA"; exit 1; }

DIRS=(
  /usr/local/bin /usr/local/sbin
  /etc/systemd/system /etc/systemd/journald.conf.d
  /etc/cron.d /etc/logrotate.d /etc/sudoers.d /etc/sysctl.d /etc/default
  /etc/ssh/sshd_config.d /etc/audit/rules.d /etc/aide/aide.conf.d /etc/polkit-1/rules.d
  /etc/apache2/sites-available /etc/apache2/conf-available
  /etc/mysql/mariadb.conf.d /etc/initramfs-tools/conf.d /usr/share/pam-configs
  /etc/fail2ban                          # le sottocartelle *.d le trova da solo
  /etc/dropbear/initramfs /etc/cloudflared /etc/ufw
  /etc/UPower/UPower.conf.d /etc/systemd/logind.conf.d   # 26/11: i drop-in del 26/10 mancavano in server/
  /etc/modprobe.d                        # 27/11: krasty-no-radio.conf (Wi-Fi/Bluetooth spenti)
)

# Regole di esclusione: prima colonna di ogni riga non vuota e non di commento
mapfile -t REGOLE < <(sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$IGNORA" | awk 'NF {print $1}')
escluso() { local r; for r in "${REGOLE[@]}"; do [[ "$1" == $r ]] && return 0; done; return 1; }

# Elenca i file regolari di una cartella (i link sono abilitazioni, non file nostri)
elenca() { kro ls "$1" 2>/dev/null | awk -v d="$1" '/^-/ {print d "/" $NF} /^d/ && $NF ~ /\.d$/ {print "DIR " d "/" $NF}'; }

tot=0; mancano=0; esclusi=0
coda=("${DIRS[@]}")
while [ "${#coda[@]}" -gt 0 ]; do
  d="${coda[0]}"; coda=("${coda[@]:1}")
  while IFS= read -r riga; do
    if [[ "$riga" == DIR\ * ]]; then coda+=("${riga#DIR }"); continue; fi
    tot=$((tot + 1))
    [ -e "server$riga" ] && continue
    if escluso "$riga"; then esclusi=$((esclusi + 1)); continue; fi
    echo "  MANCA in server/: $riga"; mancano=$((mancano + 1))
  done < <(elenca "$d")
done
# File dei PACCHETTI modificati (dpkg --verify, righe "c"): l'elenco lo produce raccogli-file-root.sh
# (root) e si copia in scripts/git/conffile-modificati.txt. Ognuno deve stare in server/ o essere escluso con motivo.
CF=scripts/git/conffile-modificati.txt; ncf=0
if [ -r "$CF" ]; then
  while IFS= read -r f; do
    [ -n "$f" ] || continue; ncf=$((ncf + 1))
    [ -e "server$f" ] && continue
    escluso "$f" && continue
    echo "  MANCA in server/ (conffile modificato): $f"; mancano=$((mancano + 1))
  done < "$CF"
fi
echo "conffile modificati controllati: $ncf (elenco del $(date -r "$CF" +%d/%m 2>/dev/null || echo ?), si aggiorna con raccogli-file-root.sh)"
echo "copertura: $tot file nelle cartelle controllate | mancanti in server/ $mancano | esclusi (pacchetti) $esclusi"
[ "$mancano" -eq 0 ]
