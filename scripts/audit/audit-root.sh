#!/bin/bash
# ES: Auditoría de seguridad de SOLO LECTURA: firewall, Fail2Ban, SSH efectivo (sshd -T), usuarios y sudo, puertos, AppArmor,
# ES: Nextcloud, MariaDB/Redis, Apache/PHP, SUID, crontab y Lynis. Nunca imprime secretos: solo claves de configuración no sensibles.
# EN: READ-ONLY security audit: firewall, Fail2Ban, effective SSH (sshd -T), users and sudo, ports, AppArmor,
# EN: Nextcloud, MariaDB/Redis, Apache/PHP, SUID, crontabs and Lynis. It never prints secrets: only non-sensitive config keys.
# IT: Audit di sicurezza in SOLA LETTURA: firewall, Fail2Ban, SSH effettivo (sshd -T), utenti e sudo, porte, AppArmor,
# IT: Nextcloud, MariaDB/Redis, Apache/PHP, SUID, crontab e Lynis. Non stampa mai segreti: solo chiavi di configurazione non sensibili.
# ----------------------------------------------------------------------
# =====================================================================
# Audit di sicurezza krastserver-01 - SOLA LETTURA (24/11/2026)
# Da lanciare come root:  sudo -i ; bash ~krasty/punto1/audit/audit-root.sh 2>&1 | tee ~krasty/punto1/audit/audit.log
# Non modifica nulla. Non stampa segreti: da config.php e redis.conf legge SOLO chiavi non segrete.
# Lynis dura qualche minuto.
# =====================================================================
set -uo pipefail
set +H
OCC="sudo -u www-data php /var/www/nextcloud/occ --no-ansi"

[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$(hostname)" = "krastserver-01" ] || { echo "ERRORE: va lanciato sul server"; exit 1; }
sec() { echo; echo "################ $*"; }

sec "1. FIREWALL UFW"
ufw status verbose

sec "2. FAIL2BAN"
fail2ban-client status
for j in $(fail2ban-client status | sed -n 's/.*Jail list:\s*//p' | tr ',' ' '); do
  fail2ban-client status "$j" | grep -E "Currently|Total" | sed "s/^/   [$j] /"
done

sec "3. SSH: configurazione EFFETTIVA (sshd -T)"
sshd -T 2>/dev/null | grep -E "^(port|listenaddress|permitrootlogin|passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication|authenticationmethods|maxauthtries|maxsessions|logingracetime|x11forwarding|allowtcpforwarding|allowagentforwarding|permittunnel|clientaliveinterval|clientalivecountmax|allowusers|allowgroups|ciphers|macs|kexalgorithms) "
echo "-- chiavi autorizzate (solo tipo e commento):"
for f in /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys; do
  [ -f "$f" ] && awk -v f="$f" '!/^#/ && NF {print "   " f ": " $1 " " $NF}' "$f"
done

sec "4. UTENTI, SUDO, ACCESSI"
echo "-- utenti con shell:"; awk -F: '$7 !~ /(nologin|false|sync)$/ {print "   " $1 " uid=" $3 " " $7}' /etc/passwd
echo "-- gruppi sudo/admin:"; getent group sudo adm | sed 's/^/   /'
echo "-- regole sudoers.d:"; for f in /etc/sudoers.d/*; do [ -f "$f" ] && { echo "   [$f]"; grep -vE '^\s*(#|$)' "$f" | sed 's/^/     /'; }; done
echo "-- sudo -l per www-data:"; sudo -l -U www-data 2>/dev/null | sed -n '/may run/,$p' | sed 's/^/   /'
echo "-- ultimi accessi:"; last -n 8 -w | head -9 | sed 's/^/   /'
echo "-- tentativi di login falliti (lastb):"; lastb 2>/dev/null | grep -vc "^$\|btmp begins" | sed 's/^/   /'
echo "-- password vuote o bloccate:"; awk -F: '($2=="" ) {print "   VUOTA: " $1}' /etc/shadow; echo "   (fine)"

sec "5. PORTE IN ASCOLTO CON PROCESSO"
ss -tulpnH | awk '{print $1, $5, $7}' | sed 's/users:((//; s/,pid=[0-9]*,fd=[0-9]*//g; s/))//' | sort -u | sed 's/^/   /'

sec "6. APPARMOR"
aa-status 2>/dev/null | grep -E "profiles are loaded|profiles are in enforce|profiles are in complain|processes are in enforce|processes are unconfined" | sed 's/^/   /'
echo "-- processi in ascolto NON confinati:"; aa-status 2>/dev/null | sed -n '/processes are unconfined/,/^[0-9]/p' | grep -vE "^[0-9]" | head -15 | sed 's/^/   /'

sec "7. NEXTCLOUD"
$OCC status 2>&1 | sed 's/^/   /'
echo "-- setupchecks (avvisi ed errori):"
$OCC setupchecks 2>&1 | grep -E "✗|⚠|error|warning|Errore|Avvis" -i | head -40 | sed 's/^/   /'
echo "-- app con aggiornamenti:"; $OCC app:update --showonly 2>&1 | head -10 | sed 's/^/   /'
echo "-- 2FA e utenti:"; $OCC twofactorauth:enforce 2>&1 | sed 's/^/   /'; $OCC user:list 2>&1 | sed 's/^/   /'
echo "-- config.php: SOLO chiavi non segrete:"
grep -E "'(overwriteprotocol|overwrite\.cli\.url|overwritehost|trusted_domains|trusted_proxies|forwarded_for_headers|loglevel|log_rotate_size|maintenance_window_start|default_phone_region|htaccess\.RewriteBase|auth\.bruteforce\.protection\.enabled|ratelimit\.protection\.enabled)'" /var/www/nextcloud/config/config.php | sed 's/^/   /'
grep -A4 "'trusted_domains'\|'trusted_proxies'" /var/www/nextcloud/config/config.php | grep -E "=>" | grep -vE "secret|password|salt|instanceid" | sed 's/^/   /'
echo "-- permessi:"; stat -c '   %A %U:%G %n' /var/www/nextcloud/config/config.php /var/www/nextcloud/data /var/www/nextcloud

sec "8. MARIADB / REDIS"
echo "-- utenti MariaDB (nessuna password stampata):"
mariadb -N -e "SELECT CONCAT('   ',user,'@',host,'  plugin=',plugin) FROM mysql.user ORDER BY user" 2>&1
mariadb -N -e "SELECT CONCAT('   bind-address=',@@bind_address,'  skip_networking=',@@skip_networking,'  local_infile=',@@local_infile)" 2>&1
echo "-- redis (solo chiavi non segrete):"
grep -E "^(bind|port|protected-mode|unixsocket|rename-command)\b" /etc/redis/redis.conf | sed 's/^/   /'
grep -qE "^requirepass\s" /etc/redis/redis.conf && echo "   requirepass: IMPOSTATA (valore non mostrato)" || echo "   requirepass: NON impostata"

sec "9. APACHE / PHP"
apache2ctl -M 2>/dev/null | grep -E "status|info|autoindex|userdir|dav_module|cgi|remoteip|headers|security2|evasive" | sed 's/^/   /'
apache2ctl -S 2>/dev/null | head -8 | sed 's/^/   /'
grep -rhE "^\s*(ServerTokens|ServerSignature|TraceEnable)" /etc/apache2/conf-enabled/ /etc/apache2/apache2.conf 2>/dev/null | sed 's/^/   /'
php -r 'foreach(["expose_php","display_errors","allow_url_include","allow_url_fopen","disable_functions","session.cookie_secure","session.cookie_httponly","opcache.enable"] as $k) printf("   %-24s %s\n",$k,var_export(ini_get($k),true));'
php-fpm8.5 -i 2>/dev/null | grep -E "^(expose_php|display_errors|memory_limit|upload_max_filesize) " | sed 's/^/   fpm: /'

sec "10. FILE SUID/SGID e permessi anomali (solo / e /usr, /var)"
find / -xdev \( -perm -4000 -o -perm -2000 \) -type f 2>/dev/null | sort | sed 's/^/   /'
echo "-- file scrivibili da tutti in /etc, /usr/local, /var/www (atteso: nessuno):"
find /etc /usr/local /var/www -xdev -type f -perm -0002 2>/dev/null | head -10 | sed 's/^/   /'; echo "   (fine)"

sec "11. CRONTAB di tutti gli utenti (solo comandi)"
for u in $(cut -d: -f1 /etc/passwd); do c=$(crontab -l -u "$u" 2>/dev/null | grep -vE '^\s*(#|$)'); [ -n "$c" ] && { echo "   [$u]"; echo "$c" | sed 's/^/     /'; }; done
ls -l /etc/cron.d/ | sed 's/^/   /'

sec "12. LYNIS (audit completo, qualche minuto)"
lynis audit system --quiet --no-colors >/dev/null 2>&1
R=/var/log/lynis-report.dat
echo "   Hardening index: $(grep -m1 '^hardening_index=' $R | cut -d= -f2)   (test eseguiti: $(grep -m1 '^lynis_tests_done=' $R | cut -d= -f2))"
echo "-- WARNING:"; grep '^warning\[\]=' $R | cut -d= -f2- | sed 's/^/   /'
echo "-- SUGGERIMENTI:"; grep '^suggestion\[\]=' $R | cut -d= -f2- | sed 's/^/   /'

echo; echo "################ FINE AUDIT $(date '+%F %T')"
