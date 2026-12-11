#!/bin/bash
# ES: Escaneo de SOLO LECTURA de residuos de sesiones de trabajo anteriores (también de otras IA): copias sueltas, scripts huérfanos,
# ES: unidades y cron rotos, archivos peligrosos en la web, claves SSH olvidadas, paquetes instalados "de prueba". Nunca muestra contenidos.
# EN: READ-ONLY scan for leftovers from previous work sessions (including other AIs): stray backups, orphan scripts,
# EN: broken units and cron jobs, dangerous files in the web root, forgotten SSH keys, packages installed "to try". Never shows contents.
# IT: Scansione in SOLA LETTURA dei residui di sessioni di lavoro precedenti (anche di altre IA): copie sparse, script orfani,
# IT: unità e cron rotti, file pericolosi nel web, chiavi SSH dimenticate, pacchetti installati "per prova". Non mostra mai i contenuti.
# ----------------------------------------------------------------------
# scansione-residui.sh — SOLA LETTURA (24/11/2026)
# Cerca residui lasciati da sessioni di lavoro precedenti (anche di altre IA):
# file di backup sparsi, script non più richiamati, unità/cron orfani, file pericolosi
# nel web, chiavi SSH dimenticate, pacchetti installati "per prova".
# Stampa SOLO nomi, dimensioni e date: MAI il contenuto dei file.
# Uso: sudo -i ; bash scansione-residui.sh 2>&1 | tee ~krasty/punto1/audit/residui.log
set -uo pipefail
[ "$(id -u)" -eq 0 ] || { echo "serve root (sudo -i)"; exit 1; }
export LC_ALL=C
renice -n 10 $$ >/dev/null 2>&1; ionice -c3 -p $$ >/dev/null 2>&1   # gentile con il disco
MAXL=80                                                             # righe massime per sezione
cap() { head -n "$MAXL"; }
sec() { echo; echo "=================================================================="; echo "== $*"; echo "=================================================================="; }
# Zone escluse dalle ricerche su tutto il disco: dati Nextcloud (93 GB), DB, mount USB, pseudo-fs
PRUNE=( -path /proc -o -path /sys -o -path /run -o -path /dev -o -path /snap -o -path /mnt -o -path /media
        -o -path /var/www/nextcloud/data -o -path /var/lib/mariadb -o -path /var/lib/mysql
        -o -path /var/lib/aide -o -path /var/cache -o -path /var/lib/apt -o -path /var/lib/dpkg
        -o -path /usr/share -o -path /usr/lib -o -path /usr/src -o -path /var/lib/snapd -o -path /var/log/journal )
fls() { find "$@" -printf '%TY-%Tm-%Td %TH:%TM  %10s  %u:%g  %p\n' 2>/dev/null; }

sec "A. File con nomi da residuo (bak/old/orig/save/~/swp/pre-…) — /etc /usr/local /opt /srv /var/www /root /home /var/backups /var/lib"
find /etc /usr/local /opt /srv /var/www /root /home /var/backups /var/lib \
  \( -path /var/www/nextcloud/data -o -path /var/lib/mariadb -o -path /var/lib/dpkg -o -path /var/lib/apt -o -path /var/lib/aide -o -path /var/lib/snapd \) -prune -o \
  -type f \( -iregex '.*\.\(bak\|old\|orig\|save\|sav\|swp\|swo\|tmp\|rej\|copy\)\([.-_].*\)?' -o -name '*~' \
             -o -iname '*.bak[0-9]*' -o -iname '*pre-flight*' -o -iname '*.pre-*' -o -iname '*backup*.sh*' -o -iname '*.new' \) \
  -printf '%TY-%Tm-%Td  %10s  %p\n' 2>/dev/null | sort | cap
echo "   (totale: $(find /etc /usr/local /opt /srv /var/www /root /home /var/backups \( -path /var/www/nextcloud/data \) -prune -o -type f \( -iregex '.*\.\(bak\|old\|orig\|save\|swp\)\([.-_].*\)?' -o -name '*~' \) -print 2>/dev/null | wc -l) file con estensioni bak/old/orig/save/swp/~)"

sec "B. Residui di aggiornamento pacchetti in /etc (.dpkg-old/-dist/-new, .ucf-*): versioni nuove o vecchie di conffile mai unite"
find /etc -type f \( -name '*.dpkg-old' -o -name '*.dpkg-dist' -o -name '*.dpkg-new' -o -name '*.ucf-old' -o -name '*.ucf-dist' -o -name '*.ucf-new' \) -printf '%TY-%Tm-%Td  %p\n' 2>/dev/null | sort | cap

sec "C. /root: contenuto (primo livello) con dimensione, ordinato per data"
du -sh --time /root/* /root/.[!.]* 2>/dev/null | sort -k2 | cap

sec "D. /usr/local/{bin,sbin}: script NON richiamati da cron/systemd/PAM/polkit/altri script/sudoers (candidati a residuo)"
REFDIRS="/etc/cron.d /etc/cron.daily /etc/cron.weekly /etc/cron.monthly /etc/cron.hourly /var/spool/cron/crontabs /etc/systemd/system /etc/pam.d /usr/share/pam-configs /etc/polkit-1 /etc/sudoers.d /etc/aide /etc/logrotate.d /etc/smartd.conf /etc/fail2ban /etc/apache2 /etc/default /usr/local/bin /usr/local/sbin /opt /etc/update-motd.d /etc/profile.d"
for f in /usr/local/bin/* /usr/local/sbin/*; do
  [ -f "$f" ] || continue
  b=$(basename "$f")
  if ! grep -rqsF -- "$b" $REFDIRS --exclude="$b" 2>/dev/null; then
    printf '   %s  %8s  %s\n' "$(date -r "$f" +%F)" "$(stat -c %s "$f")" "$f"
  fi
done | cap
echo "   (nota: alcuni si usano A MANO, es. aide-accept, kro-ro: non sono residui. Decidere caso per caso.)"

sec "E. Unità systemd custom in /etc/systemd/system (file veri, non link): stato e programma eseguito"
find /etc/systemd/system -maxdepth 1 -type f \( -name '*.service' -o -name '*.timer' -o -name '*.path' -o -name '*.socket' \) 2>/dev/null | sort | while read -r u; do
  n=$(basename "$u"); en=$(systemctl is-enabled "$n" 2>/dev/null); ac=$(systemctl is-active "$n" 2>/dev/null)
  ex=$(grep -m1 -E '^ExecStart=' "$u" | sed -E 's/^ExecStart=[-@!+:]*//' | awk '{print $1}')
  miss=""; [ -n "$ex" ] && [ "${ex#/}" != "$ex" ] && [ ! -e "$ex" ] && miss="  !! PROGRAMMA MANCANTE"
  pkg=$(dpkg -S "$u" 2>/dev/null | cut -d: -f1); [ -n "$pkg" ] && pkg=" [pacchetto $pkg]"
  printf '   %-42s %-9s %-9s %s%s%s\n' "$n" "$en" "$ac" "${ex:-—}" "$miss" "$pkg"
done | cap
echo "   -- drop-in (.d):"; find /etc/systemd/system -mindepth 2 -path '*.d/*' -type f -printf '   %p\n' 2>/dev/null | sort | cap
echo "   -- link a unità inesistenti (rotti):"; find /etc/systemd/system -xtype l -printf '   %p -> %l\n' 2>/dev/null | cap
echo "   -- unità transitorie fallite:"; systemctl --failed --no-legend --plain 2>/dev/null | sed 's/^/   /'

sec "F. Cron: file non di pacchetto e script richiamati che NON esistono"
for f in /etc/cron.d/* /etc/cron.daily/* /etc/cron.weekly/* /etc/cron.monthly/* /etc/cron.hourly/* /var/spool/cron/crontabs/*; do
  [ -f "$f" ] || continue
  pkg=$(dpkg -S "$f" 2>/dev/null | cut -d: -f1)
  [ -z "$pkg" ] && echo "   custom: $f ($(date -r "$f" +%F))"
  grep -vE '^\s*(#|$)' "$f" | grep -oE '/(usr|opt|root|home|srv|var|etc)/[A-Za-z0-9._/-]+' | sort -u | while read -r p; do
    [ -e "$p" ] || echo "   !! $f richiama $p che NON ESISTE"
  done
done | cap

sec "G. Web: Apache e /var/www"
echo "   -- siti/conf disponibili ma NON attivi:"
for d in sites conf; do
  for f in /etc/apache2/$d-available/*.conf; do [ -e "/etc/apache2/$d-enabled/$(basename "$f")" ] || echo "   $f"; done
done
echo "   -- file/cartelle in /etc/apache2/*-enabled che NON sono link (anomali):"
find /etc/apache2/sites-enabled /etc/apache2/conf-enabled /etc/apache2/mods-enabled -maxdepth 1 ! -type l ! -type d -printf '   %p\n' 2>/dev/null
echo "   -- /var/www primo livello:"; du -sh --time /var/www/* 2>/dev/null | sed 's/^/   /'
echo "   -- file potenzialmente PERICOLOSI nel web (fuori da nextcloud/data):"
find /var/www \( -path /var/www/nextcloud/data -o -path /var/www/nextcloud/3rdparty -o -path /var/www/nextcloud/apps -o -path /var/www/nextcloud/lib -o -path /var/www/nextcloud/core \) -prune -o \
  \( -iname 'phpinfo*.php' -o -iname 'info.php' -o -iname 'test*.php' -o -iname 'adminer*.php' -o -iname '*.sql' -o -iname '*.sql.gz' \
     -o -name '.env' -o -name '.env.*' -o -iname '*.bak*' -o -iname '*.old' -o -iname '*.orig' -o -iname '*.zip' -o -iname '*.tar*' -o -iname '*.log' -o -name '.git' -o -iname '*.swp' -o -iname '*.key' -o -iname '*.pem' \) \
  -printf '   %TY-%Tm-%Td  %10s  %u  %p\n' 2>/dev/null | sort | cap

sec "H. /opt e /srv (primo e secondo livello) con dimensioni"
du -sh --time /opt/* /opt/*/* /srv/* 2>/dev/null | sort -k3 | cap

sec "I. /tmp e /var/tmp: file più vecchi di 7 giorni"
fls /tmp /var/tmp -xdev -type f -mtime +7 | sort | cap
echo "   (totale /tmp: $(du -sh /tmp 2>/dev/null | cut -f1), /var/tmp: $(du -sh /var/tmp 2>/dev/null | cut -f1))"

sec "J. File SENZA proprietario valido (utente/gruppo cancellato) — tutto il disco tranne le zone escluse"
find / -xdev \( "${PRUNE[@]}" \) -prune -o \( -nouser -o -nogroup \) -printf '   %TY-%Tm-%Td  %u:%g  %p\n' 2>/dev/null | sort | cap

sec "K. File > 100 MB fuori dalle zone attese (dati Nextcloud, DB, journal, AIDE, snap)"
find / -xdev \( "${PRUNE[@]}" \) -prune -o -type f -size +100M -printf '%s\t%TY-%Tm-%Td\t%p\n' 2>/dev/null \
  | sort -rn | awk -F'\t' '{printf "   %8.0f MB  %s  %s\n", $1/1048576, $2, $3}' | cap

sec "L. Ambienti di sviluppo sparsi: venv Python, node_modules, .git (fuori da /usr)"
find / -xdev \( "${PRUNE[@]}" -o -path /var/www/nextcloud \) -prune -o \( -name pyvenv.cfg -o -type d -name node_modules -prune -o -type d -name .git \) -printf '   %TY-%Tm-%Td  %p\n' 2>/dev/null | grep -v '/node_modules/' | sort | cap
echo "   -- /opt/uptime-kuma è atteso (node_modules suo)."

sec "M. Utenti, home e CHIAVI SSH autorizzate (fingerprint e commento, non la chiave)"
echo "   -- utenti con shell di login:"
awk -F: '$7 !~ /(nologin|false|sync|halt|shutdown)$/ {printf "   %-14s uid=%-6s home=%-24s shell=%s\n", $1, $3, $6, $7}' /etc/passwd
echo "   -- utenti con uid >= 1000 (umani) e ultima password cambiata:"
awk -F: '$3 >= 1000 && $3 < 65534 {print $1}' /etc/passwd | while read -r u; do echo "   $u: $(chage -l "$u" 2>/dev/null | grep -i 'last password change' | cut -d: -f2-)"; done
echo "   -- chiavi in authorized_keys (tutti gli utenti):"
getent passwd | cut -d: -f1,6 | while IFS=: read -r u h; do
  for k in "$h/.ssh/authorized_keys" "$h/.ssh/authorized_keys2"; do
    [ -f "$k" ] || continue
    echo "   [$u] $k ($(stat -c '%U:%G %a' "$k"))"
    ssh-keygen -lf "$k" 2>/dev/null | sed 's/^/      /'
    grep -cE '^(command|restrict|from)=' "$k" 2>/dev/null | sed 's/^/      righe con opzioni di restrizione: /'
  done
done
echo "   -- dimensioni delle home e delle cartelle nascoste più pesanti:"
du -sh /home/* 2>/dev/null | sed 's/^/   /'
du -sh /home/*/.[!.]* /root/.[!.]* 2>/dev/null | sort -rh | head -15 | sed 's/^/   /'

sec "N. Software installato 'a mano': pacchetti (ultimi 120 giorni), pip/npm globali, snap"
echo "   -- pacchetti installati esplicitamente (comando apt) negli ultimi 120 giorni:"
zgrep -h -E '^(Start-Date|Commandline):' /var/log/apt/history.log* 2>/dev/null \
  | awk '/^Start-Date/{d=$2} /^Commandline/ && /install|purge|remove/ {sub(/^Commandline: /,""); print "   " d "  " $0}' \
  | awk -v lim="$(date -d '-120 days' +%F)" '$1 >= lim' | sort | cap
echo "   -- pip installati a livello di sistema (/usr/local/lib/python3*):"
ls -d /usr/local/lib/python3*/dist-packages/*.dist-info 2>/dev/null | sed 's|.*/||; s/\.dist-info$//; s/^/   /' | cap
echo "   -- npm globali:"; ls /usr/local/lib/node_modules 2>/dev/null | sed 's/^/   /' || echo "   (nessuno)"
echo "   -- snap:"; snap list 2>/dev/null | sed 's/^/   /'
echo "   -- docker/podman:"; command -v docker podman 2>/dev/null | sed 's/^/   /' || true

echo; echo "== FINE: scansione di sola lettura, nessuna modifica. Durata: ${SECONDS}s"
