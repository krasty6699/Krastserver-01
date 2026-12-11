#!/bin/bash
# ES: Copia los archivos legibles solo por root a una carpeta de trabajo para versionarlos; se salta cualquier archivo que parezca contener un secreto.
# EN: Copies root-only files to a work folder so they can be versioned; skips any file that looks like it contains a secret.
# IT: Copia i file leggibili solo da root in una cartella di lavoro per metterli in git; salta ogni file che sembra contenere un segreto.
# ----------------------------------------------------------------------
# =====================================================================
# raccogli-file-root (24/11/2026) - SOLA LETTURA sul sistema
# Copia in ~krasty/punto1/git/raccolta/ (proprietario krasty) i file del server leggibili
# solo da root, cosi' Claude puo' metterli in git. Non modifica nulla fuori da quella cartella.
#  - un file che sembra contenere un SEGRETO non viene copiato (si stampa solo il nome)
#  - non legge mai i file dei segreti (.backup-secrets, bot.env, credenziali)
# Da lanciare:  sudo -i ; bash ~krasty/punto1/git/raccogli-file-root.sh 2>&1 | tee ~krasty/punto1/git/raccolta.log
# =====================================================================
set -uo pipefail
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$(hostname)" = "krastserver-01" ] || { echo "ERRORE: va lanciato sul server"; exit 1; }

OUT=/home/krasty/punto1/git/raccolta
rm -rf "$OUT"; install -d -o krasty -g krasty -m 700 "$OUT"

FILES=(
  /usr/local/bin/notify-telegram.sh
  /usr/local/bin/restore-test.sh
  /usr/local/bin/smartd-notify.sh
  /usr/local/bin/backup-completo.sh
  /usr/local/sbin/aide-accept
  /usr/local/sbin/aide-summary
  /usr/local/sbin/breakglass-alert.sh
  /etc/polkit-1/rules.d/50-krasty-bot.rules
  /etc/lynis/custom.prf
  /etc/audit/rules.d/50-krasty.rules
  /etc/rkhunter.conf.local
  /etc/apache2/sites-available/nextcloud.conf
  /etc/systemd/system/aide-summary.service
  # 24/11/2026 notte: file di sistema modificati dagli script e leggibili solo da root
  /etc/audit/auditd.conf
  /etc/ufw/user.rules
  /etc/ufw/user6.rules
)
# drop-in e timer custom, se esistono
for f in /etc/systemd/system/krasty-*.timer /etc/systemd/system/dailyaidecheck.service.d/*.conf /etc/systemd/system/uptime-kuma.service.d/*.conf; do
  [ -f "$f" ] && FILES+=("$f")
done

# Stessi pattern dell'hook pre-commit del repository
PATTERNS='[0-9]{8,10}:[A-Za-z0-9_-]{35}|BEGIN [A-Z ]*PRIVATE KEY|nvapi-[A-Za-z0-9_-]{20,}|(PASSPHRASE|PASSWORD|TOKEN|SECRET|API_KEY)[A-Z_]*=["'"'"']?[^"'"'"' <$/][^"'"'"' <$]{7,}|ssh://[a-z0-9]+@[a-z0-9]+\.repo\.borgbase\.com|requirepass +[^ ]{6,}'

ok=0; skip=0
for f in "${FILES[@]}"; do
  if [ ! -f "$f" ]; then echo "   manca:    $f"; continue; fi
  if grep -qE -- "$PATTERNS" "$f"; then
    echo "   SALTATO (sembra contenere un segreto): $f"; skip=$((skip+1)); continue
  fi
  install -D -o krasty -g krasty -m 600 "$f" "$OUT$f"
  echo "   copiato:  $f  $(sha256sum "$f" | cut -c1-16)"; ok=$((ok+1))
done
# crontab di root e www-data (solo righe attive)
for u in root www-data; do
  crontab -l -u "$u" 2>/dev/null | grep -vE '^\s*(#|$)' > "$OUT/crontab-$u.txt" || true
  if grep -qE -- "$PATTERNS" "$OUT/crontab-$u.txt"; then rm -f "$OUT/crontab-$u.txt"; echo "   SALTATO crontab $u"; else chown krasty:krasty "$OUT/crontab-$u.txt"; echo "   copiato:  crontab -u $u"; fi
done
# 24/11/2026 notte: file di configurazione dei PACCHETTI modificati rispetto al pacchetto (dpkg --verify,
# righe "c"): sono le modifiche ai file di Ubuntu, che verifica-copertura.sh non può vedere. Solo i nomi.
dpkg --verify 2>/dev/null | awk '$2 == "c" {print $3}' | sort > "$OUT/conffile-modificati.txt"
chown krasty:krasty "$OUT/conffile-modificati.txt"
echo "   conffile modificati: $(wc -l < "$OUT/conffile-modificati.txt") (elenco in $OUT/conffile-modificati.txt)"
echo "== FATTO: $ok file copiati, $skip saltati. Cartella: $OUT"
