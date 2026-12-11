#!/bin/bash
# ES: SOLO LECTURA: valores EFECTIVOS de MariaDB para las tablas temporales (no los de los archivos), contadores, controles de Nextcloud
# ES: y resumen agrupado del log de Nextcloud de las últimas 24 h.
# EN: READ-ONLY: EFFECTIVE MariaDB values for temporary tables (not the ones in the files), counters, Nextcloud checks
# EN: and a grouped summary of the last 24 h of the Nextcloud log.
# IT: SOLA LETTURA: valori EFFETTIVI di MariaDB per le tabelle temporanee (non quelli dei file), contatori, controlli di Nextcloud
# IT: e riassunto raggruppato del log di Nextcloud delle ultime 24 h.
# ----------------------------------------------------------------------
# nc-db-check.sh — SOLA LETTURA (24/11/2026 pomeriggio)
# Valori EFFETTIVI di MariaDB per le tabelle temporanee, contatori dall'avvio,
# controlli di Nextcloud e riassunto di nextcloud.log (ultime 24 h).
# Uso: sudo -i ; bash nc-db-check.sh 2>&1 | tee ~krasty/punto1/nextcloud/db-check.log
set -uo pipefail
OCC="sudo -u www-data php /var/www/nextcloud/occ"
[ "$(id -u)" -eq 0 ] || { echo "serve root (sudo -i)"; exit 1; }

echo "== [1] MariaDB: valori effettivi ADESSO (runtime, non i file)"
mariadb -N -e "SELECT 'tmp_table_size (MB)', @@global.tmp_table_size/1048576
               UNION ALL SELECT 'max_heap_table_size (MB)', @@global.max_heap_table_size/1048576
               UNION ALL SELECT 'limite reale = il minore (MB)', LEAST(@@global.tmp_table_size,@@global.max_heap_table_size)/1048576"

echo; echo "== [2] Contatori dall'avvio (il check di Nextcloud usa questi)"
mariadb -N -e "SHOW GLOBAL STATUS WHERE Variable_name IN ('Uptime','Created_tmp_tables','Created_tmp_disk_tables')"
mariadb -N -e "SELECT 'percentuale su disco', ROUND(100*d.VARIABLE_VALUE/t.VARIABLE_VALUE,1)
               FROM information_schema.GLOBAL_STATUS d, information_schema.GLOBAL_STATUS t
               WHERE d.VARIABLE_NAME='CREATED_TMP_DISK_TABLES' AND t.VARIABLE_NAME='CREATED_TMP_TABLES'"

echo; echo "== [3] Da quale file viene ogni valore (ordine di lettura: vince l'ULTIMO)"
grep -rnE '^\s*(tmp_table_size|max_heap_table_size)' /etc/mysql/ 2>/dev/null
my_print_defaults --mysqld | grep -E 'tmp_table_size|max_heap_table_size'

echo; echo "== [4] Controlli di Nextcloud (setupchecks), righe su database / tmp"
$OCC setupchecks 2>&1 | grep -iE -B1 -A3 'database|tmp|mysql|maria|64|128' | head -40
echo; echo "== [4b] serverinfo: sezione database"
$OCC serverinfo:get 2>/dev/null | grep -iE -A12 'database' | head -30 || echo "   (comando serverinfo:get non disponibile)"

echo; echo "== [5] nextcloud.log: ultime 24 h, livello warning o peggio, raggruppati"
DD=$($OCC config:system:get datadirectory)
LOG=$($OCC config:system:get logfile 2>/dev/null || true); [ -n "$LOG" ] || LOG="$DD/nextcloud.log"
ls -l "$LOG"
python3 -I - "$LOG" <<'PY'
import json, sys, collections, datetime
lv = {0:'DEBUG',1:'INFO',2:'WARN',3:'ERROR',4:'FATAL'}
now = datetime.datetime.now(datetime.timezone.utc)
c = collections.Counter(); last = {}
with open(sys.argv[1], errors='replace') as f:
    for line in f:
        try: e = json.loads(line)
        except Exception: continue
        try: t = datetime.datetime.fromisoformat(e.get('time','').replace('Z','+00:00'))
        except Exception: continue
        if t.tzinfo is None: t = t.replace(tzinfo=datetime.timezone.utc)
        if (now - t).total_seconds() > 86400 or e.get('level',0) < 2: continue
        msg = str(e.get('message',''))
        if isinstance(e.get('message'), dict): msg = json.dumps(e['message'])[:150]
        k = (lv.get(e.get('level'),'?'), e.get('app','?'), msg[:150])
        c[k] += 1; last[k] = t.strftime('%d/%m %H:%M')
tot = sum(c.values())
print(f"   totale ultime 24h (warning+): {tot}")
for (l,a,m),n in c.most_common(15):
    print(f"   {n:4d}x {l:5s} [{a}] ultimo {last[(l,a,m)]}: {m}")
PY
echo; echo "== FINE (nessuna modifica fatta)"
