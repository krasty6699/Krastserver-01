#!/bin/bash
# ES: Reducción de la superficie de ataque: servicios inútiles eliminados o enmascarados, autoindex de Apache, local_infile de MariaDB,
# ES: restos de kernels viejos, cron de Nextcloud reordenado y cabeceras de IP real solo de Cloudflare. Cada paso con vuelta atrás.
# EN: Attack surface reduction: useless services purged or masked, Apache autoindex, MariaDB local_infile,
# EN: old kernel leftovers, Nextcloud cron reordered and real-IP headers limited to Cloudflare's. Every step can be rolled back.
# IT: Riduzione della superficie d'attacco: servizi inutili rimossi o mascherati, autoindex di Apache, local_infile di MariaDB,
# IT: residui dei vecchi kernel, cron di Nextcloud riordinato e header dell'IP reale solo di Cloudflare. Ogni passo ha il rollback.
# ----------------------------------------------------------------------
# =====================================================================
# Riduzione superficie d'attacco + pulizia Nextcloud (24/11/2026)
# Da lanciare come root:  sudo -i ; bash ~krasty/punto1/audit/superficie-e-nextcloud.sh 2>&1 | tee ~krasty/punto1/audit/superficie.log
#  A) servizi inutili: purge modemmanager, open-vm-tools, at | multipathd disattivato+mascherato (fa parte di ubuntu-server) | snap hwctl
#  B) Apache: modulo autoindex disattivato (reload graceful, rollback automatico se configtest fallisce)
#  C) MariaDB: local_infile=0 (subito + persistente), via il file contraddittorio 60-krasty-tuning.cnf (NESSUN restart)
#  D) residui dei vecchi kernel (pacchetti rc linux-*); grub-pc e dracut NON toccati
#  E) cron di www-data: tolto preview:pre-generate duplicato, spostato dopo backup/AIDE
#  F) Nextcloud: forwarded_for_headers = solo HTTP_CF_CONNECTING_IP, rimossa app stepupauth
# 2FA per NC_GROUP: NON in questo script (prima NC_USER deve configurare TOTP).
# =====================================================================
set -euo pipefail
set +H
export DEBIAN_FRONTEND=noninteractive

TS=$(date +%Y%m%d-%H%M%S)
NC=/var/www/nextcloud
OCC="sudo -u www-data php $NC/occ --no-ansi"
MYD=/etc/mysql/mariadb.conf.d
ARCH=/root/superficie-$TS
BK=/root/superficie-pre-$TS.tar.gz
RB=/root/superficie-rollback-$TS.sh
code(){ curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:8080$1"; }

echo "== [0] Controlli"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
[ "$(hostname)" = "krastserver-01" ] || { echo "ERRORE: va lanciato sul server"; exit 1; }
if pgrep -x apt-get >/dev/null || pgrep -x dpkg >/dev/null || pgrep -f "backup-(critico|completo)\.sh" >/dev/null; then
  echo "ERRORE: apt/dpkg o un backup in esecuzione, riprova dopo"; exit 1; fi
[ "$(lsblk -o TYPE -n | grep -c mpath || true)" -eq 0 ] || { echo "ERRORE: ci sono dispositivi multipath, non disattivo multipathd"; exit 1; }
[ "$(atq | wc -l)" -eq 0 ] || { echo "ERRORE: ci sono job 'at' in coda"; atq; exit 1; }
apache2ctl configtest 2>&1 | tail -1
$OCC status --output=json >/dev/null && echo "Nextcloud risponde"
echo "PRIMA: forwarded_for_headers = $($OCC config:system:get forwarded_for_headers | tr '\n' ' ')"
echo "PRIMA: local_infile = $(mariadb -N -e 'SELECT @@local_infile')  tmp_table_size = $(mariadb -N -e 'SELECT @@tmp_table_size')"
echo "PRIMA: crontab www-data:"; crontab -u www-data -l | grep -vE '^\s*(#|$)' | sed 's/^/   /'
echo "OK"

echo "== [1] Backup + rollback"
mkdir -p "$ARCH"
crontab -u www-data -l > "$ARCH/crontab-www-data.orig"
$OCC config:system:get forwarded_for_headers > "$ARCH/forwarded_for_headers.orig"
tar czf "$BK" "$NC/config/config.php" "$MYD" /etc/apache2/mods-enabled "$ARCH" \
    $( [ -d "$NC/apps/stepupauth" ] && echo "$NC/apps/stepupauth" ) 2>&1 | grep -v "Removing leading" || true
gzip -t "$BK" && echo "   backup: $BK ($(tar tzf "$BK" | wc -l) file)"; chmod 600 "$BK"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback superficie + nextcloud (creato $TS). Ogni passo prosegue anche se uno fallisce.
set -u
OCC="$OCC"
a2enmod autoindex && apache2ctl configtest && systemctl reload apache2
mv -f "$ARCH/60-krasty-tuning.cnf" "$MYD/" 2>/dev/null; rm -f "$MYD/70-krasty-security.cnf"
mariadb -e "SET GLOBAL local_infile=1"
crontab -u www-data "$ARCH/crontab-www-data.orig"
\$OCC config:system:delete forwarded_for_headers
i=0; while read -r h; do [ -n "\$h" ] && \$OCC config:system:set forwarded_for_headers \$i --value="\$h"; i=\$((i+1)); done < "$ARCH/forwarded_for_headers.orig"
systemctl unmask multipathd.service multipathd.socket; systemctl enable --now multipathd.service multipathd.socket
apt-get install -y modemmanager open-vm-tools at </dev/null
snap install hwctl
echo "app stepupauth: reinstallabile con: \$OCC app:install stepupauth (era disattivata)"
echo "rollback completato"
EOF
chmod 700 "$RB"; echo "   rollback: $RB"

echo "== [A] Servizi inutili"
systemctl disable --now ModemManager 2>&1 | sed 's/^/   /' || true
for p in modemmanager open-vm-tools at; do
  rm_list=$(apt-get -s purge "$p" 2>/dev/null | awk '/^Purg|^Remv/{print $2}' | sort -u | tr '\n' ' ')
  if [ "$rm_list" = "$p " ]; then apt-get purge -y "$p" </dev/null >/dev/null && echo "   purgato: $p"
  else echo "   !! $p NON rimosso: toglierebbe anche [$rm_list]"; fi
done
systemctl disable --now multipathd.service multipathd.socket 2>&1 | sed 's/^/   /' || true
systemctl mask multipathd.service multipathd.socket 2>&1 | sed 's/^/   /'
printf '   multipathd: %s / %s\n' "$(systemctl is-active multipathd || true)" "$(systemctl is-enabled multipathd || true)"
snap list hwctl >/dev/null 2>&1 && snap remove --purge hwctl && echo "   snap hwctl rimosso" || echo "   snap hwctl gia' assente"

echo "== [B] Apache: autoindex"
a2dismod -f autoindex 2>&1 | sed 's/^/   /'
if apache2ctl configtest 2>&1 | grep -q "Syntax OK"; then systemctl reload apache2 && echo "   reload OK"
else echo "!! configtest FALLITO -> riattivo autoindex"; a2enmod autoindex; apache2ctl configtest; exit 1; fi
sleep 2
echo "   DOPO: /portfolio/=$(code /portfolio/)  /portfolio/api/=$(code /portfolio/api/)  /status.php=$(code /status.php)  /dash/=$(code /dash/)"

echo "== [C] MariaDB"
cat > "$MYD/70-krasty-security.cnf" <<'EOF'
# 24/11/2026: Nextcloud non usa LOAD DATA LOCAL INFILE -> disattivato (lettura di file via SQL)
[mysqld]
local_infile = 0
EOF
chmod 644 "$MYD/70-krasty-security.cnf"
mv -v "$MYD/60-krasty-tuning.cnf" "$ARCH/" | sed 's/^/   /'
mariadb -e "SET GLOBAL local_infile=0"
echo "   adesso:  local_infile=$(mariadb -N -e 'SELECT @@local_infile')  tmp_table_size=$(mariadb -N -e 'SELECT @@tmp_table_size')"
echo "   al prossimo avvio (my_print_defaults):"; my_print_defaults --mysqld | grep -E "local_infile|tmp_table_size|max_heap" | sed 's/^/     /'

echo "== [D] Residui dei vecchi kernel (pacchetti rc linux-*)"
RC=$(dpkg -l | awk '/^rc/ && $2 ~ /^linux-/ {print $2}')
if [ -n "$RC" ]; then dpkg --purge $RC >/dev/null && echo "   purgati: $(echo $RC | wc -w) pacchetti"; fi
echo "   rc rimasti (grub-pc/dracut lasciati di proposito):"; dpkg -l | awk '/^rc/{print "     "$2}'

echo "== [E] Cron di www-data"
crontab -u www-data -l > "$ARCH/crontab.new"
python3 -I - "$ARCH/crontab.new" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
rep = [
 ("30 3 * * * php /var/www/nextcloud/occ preview:pre-generate >> /var/log/preview.log 2>&1\n",
  "# 24/11/2026: dopo backup (03:00/04:00) e AIDE (~02:30); un solo pre-generate\n30 5 * * * php /var/www/nextcloud/occ preview:pre-generate >> /var/log/preview.log 2>&1\n"),
 ("15 4 * * * php /var/www/nextcloud/occ preview:pre-generate\n", ""),
 ("30 4 * * * php /var/www/nextcloud/occ preview:cleanup\n", "0 6 * * * php /var/www/nextcloud/occ preview:cleanup >> /var/log/preview.log 2>&1\n"),
]
for o, n in rep:
    assert s.count(o) == 1, "riga non trovata esattamente una volta: " + o.strip()
    s = s.replace(o, n)
open(p, "w").write(s)
PY
crontab -u www-data "$ARCH/crontab.new"
echo "   DOPO:"; crontab -u www-data -l | grep -vE '^\s*$' | sed 's/^/     /'

echo "== [F] Nextcloud"
$OCC config:system:delete forwarded_for_headers
$OCC config:system:set forwarded_for_headers 0 --value=HTTP_CF_CONNECTING_IP
echo "   forwarded_for_headers = $($OCC config:system:get forwarded_for_headers | tr '\n' ' ')"
if $OCC app:list --output=json | grep -q '"stepupauth"'; then $OCC app:remove stepupauth 2>&1 | sed 's/^/   /'; else echo "   stepupauth gia' assente"; fi
echo "   login: $(code /index.php/login)   status: $(curl -s http://127.0.0.1:8080/status.php | head -c 60)"

echo "== [Z] Verifica finale"
for s in apache2 php8.5-fpm mariadb redis-server cloudflared uptime-kuma krasty-bot; do printf '   %-14s %s\n' $s "$(systemctl is-active $s)"; done
echo "   porte in ascolto:"; ss -tulnH | awk '{print "     " $1, $5}' | sort -u
echo "== FATTO. Rollback: bash $RB"
echo "Nota: il riassunto AIDE di domani elenchera' queste modifiche (pacchetti, mods-enabled, cnf, crontab): sono attese."
