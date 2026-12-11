#!/bin/bash
# ES: Investigación de Nextcloud en SOLO LECTURA: comprobaciones, base de datos (en seco), errores del log agrupados, usuarios y 2FA,
# ES: IP real detrás del túnel (protección anti fuerza bruta, con IP enmascaradas), apps y trabajos en segundo plano.
# EN: READ-ONLY Nextcloud investigation: setup checks, database (dry runs), grouped log errors, users and 2FA,
# EN: real IP behind the tunnel (brute-force protection, with masked IPs), apps and background jobs.
# IT: Indagine su Nextcloud in SOLA LETTURA: controlli, database (prove a secco), errori del log raggruppati, utenti e 2FA,
# IT: IP reale dietro il tunnel (protezione anti brute-force, con IP mascherati), app e job in background.
# ----------------------------------------------------------------------
# =====================================================================
# Nextcloud - indagine in SOLA LETTURA (24/11/2026)
# Da lanciare come root:  sudo -i ; bash ~krasty/punto1/nextcloud/nc-indagine.sh 2>&1 | tee ~krasty/punto1/nextcloud/indagine.log
# Non modifica nulla. Non stampa segreti (config.php: solo chiavi specifiche non segrete).
# =====================================================================
set -uo pipefail
set +H
NC=/var/www/nextcloud
OCC="sudo -u www-data php $NC/occ --no-ansi"
LOG=$NC/data/nextcloud.log

[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
sec() { echo; echo "################ $*"; }

sec "1. SETUPCHECKS COMPLETI (tutti, anche quelli OK)"
$OCC setupchecks 2>&1

sec "2. DATABASE: cosa manca (prove a secco dove possibile)"
for c in db:add-missing-indices db:add-missing-columns db:add-missing-primary-keys; do
  echo "-- $c --dry-run"; $OCC $c --dry-run 2>&1 | tail -15 | sed 's/^/   /'
done
echo "-- configurazione DB (non segreta):"
for k in dbtype mysql.utf8mb4 dbtableprefix; do printf '   %-16s %s\n' "$k" "$($OCC config:system:get $k 2>/dev/null)"; done
mariadb -N -e "SELECT CONCAT('   versione MariaDB: ',VERSION()); SELECT CONCAT('   tabelle non InnoDB: ',COUNT(*)) FROM information_schema.tables WHERE table_schema=DATABASE() AND engine<>'InnoDB';" nextkrasty 2>&1
mariadb -N -e "SELECT CONCAT('   charset/collation DB: ',DEFAULT_CHARACTER_SET_NAME,' / ',DEFAULT_COLLATION_NAME) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='nextkrasty';" 2>&1
mariadb -N -e "SELECT CONCAT('   tabelle con collation diversa da utf8mb4: ',COUNT(*)) FROM information_schema.tables WHERE table_schema='nextkrasty' AND table_collation NOT LIKE 'utf8mb4%';" 2>&1

sec "3. LOG nextcloud.log: errori raggruppati (livello >= 3)"
ls -l --time-style=+%d/%m\ %H:%M "$LOG"
python3 -I - "$LOG" <<'PY'
import json, sys, collections
f = sys.argv[1]
groups = collections.OrderedDict()
lv_names = {0:'DEBUG',1:'INFO',2:'WARN',3:'ERROR',4:'FATAL'}
tot = collections.Counter()
for line in open(f, errors='replace'):
    try: e = json.loads(line)
    except Exception: continue
    lv = int(e.get('level', 0)); tot[lv] += 1
    if lv < 3: continue
    msg = str(e.get('message', ''))[:140].replace('\n', ' ')
    exc = e.get('exception') or {}
    if isinstance(exc, dict) and exc.get('Exception'):
        msg += '  [' + str(exc.get('Exception')).split('\\')[-1] + ': ' + str(exc.get('Message', ''))[:90] + ']'
    key = (lv, e.get('app', '?'), msg)
    g = groups.setdefault(key, {'n': 0, 'first': e.get('time', ''), 'last': '', 'url': e.get('url', '')[:60], 'users': set()})
    g['n'] += 1; g['last'] = e.get('time', ''); g['users'].add(str(e.get('user', '--')))
print('   totale righe per livello:', {lv_names.get(k, k): v for k, v in sorted(tot.items())})
for (lv, app, msg), g in sorted(groups.items(), key=lambda x: -x[1]['n']):
    print(f"\n   [{lv_names.get(lv)}] x{g['n']}  app={app}  utenti={','.join(sorted(g['users']))}")
    print(f"   primo {g['first'][:19]}  ultimo {g['last'][:19]}  url={g['url']}")
    print(f"   {msg}")
PY

sec "4. UTENTI E 2FA"
$OCC twofactorauth:enforce 2>&1 | sed 's/^/   /'
for u in $($OCC user:list --output=json 2>/dev/null | python3 -I -c 'import json,sys; print(" ".join(json.load(sys.stdin).keys()))'); do
  echo "-- utente $u"
  $OCC user:info "$u" --output=json 2>/dev/null | python3 -I -c 'import json,sys; d=json.load(sys.stdin); print("   gruppi:", d.get("groups")); print("   ultimo accesso:", d.get("last_seen")); print("   abilitato:", d.get("enabled"))'
  $OCC twofactorauth:state "$u" 2>&1 | sed 's/^/   /'
done
echo "-- provider 2FA installati:"; $OCC app:list --output=json 2>/dev/null | python3 -I -c 'import json,sys; d=json.load(sys.stdin); [print("  ",k,v) for k,v in sorted(d.get("enabled",{}).items()) if "two" in k or "totp" in k or "u2f" in k or "webauthn" in k or "step" in k or "backup" in k]'

sec "5. IP REALE DIETRO IL TUNNEL (per la protezione anti brute-force)"
for k in trusted_proxies forwarded_for_headers auth.bruteforce.protection.enabled ratelimit.protection.enabled; do
  printf '   %-38s %s\n' "$k" "$($OCC config:system:get $k 2>/dev/null | tr '\n' ' ')"
done
echo "-- ultimi tentativi registrati dal brute-force throttler (IP mascherati):"
mariadb -N -e "SELECT CONCAT('   ', FROM_UNIXTIME(occurred), '  ', action, '  ', CONCAT(SUBSTRING_INDEX(ip,'.',2),'.x.x')) FROM oc_bruteforce_attempts ORDER BY occurred DESC LIMIT 8;" nextkrasty 2>&1
mariadb -N -e "SELECT CONCAT('   tentativi registrati in tutto: ', COUNT(*)) FROM oc_bruteforce_attempts;" nextkrasty 2>&1

sec "6. APP, JOB IN BACKGROUND, VERSIONI"
$OCC app:update --showonly 2>&1 | sed 's/^/   /'
printf '   backgroundjobs_mode: %s\n' "$($OCC config:app:get core backgroundjobs_mode 2>/dev/null)"
printf '   ultimo cron: %s\n' "$($OCC config:app:get core lastcron 2>/dev/null | xargs -I{} date -d @{} '+%F %T' 2>/dev/null)"
$OCC app:list --shipped=false 2>&1 | sed 's/^/   /'
php -v | head -1 | sed 's/^/   /'

echo; echo "################ FINE $(date '+%F %T')"
