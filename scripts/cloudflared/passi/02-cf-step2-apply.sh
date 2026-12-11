#!/bin/bash
# ES: Paso 2: aplica el aislamiento con UN solo reinicio y vuelta atrás automática si el túnel no se registra en 45 s.
# ES: Límite conocido: la comprobación "¿estás conectado a través del túnel?" usa `who -m`, que en Ubuntu 26.04 siempre está vacío.
# ES: Los scripts posteriores la hacen con `loginctl`.
# EN: Step 2: applies the sandbox with ONE restart and automatic rollback if the tunnel does not register within 45 s.
# EN: Known limitation: the "are you connected through the tunnel?" check uses `who -m`, which is always empty on Ubuntu 26.04.
# EN: Later scripts do it with `loginctl`.
# IT: Passo 2: applica la sandbox con UN solo riavvio e rollback automatico se il tunnel non si registra entro 45 s.
# IT: Limite noto: il controllo "sei collegato attraverso il tunnel?" usa `who -m`, che su Ubuntu 26.04 è sempre vuoto.
# IT: Gli script successivi lo fanno con `loginctl`.
# ----------------------------------------------------------------------
# =====================================================================
# cloudflared - PASSAGGIO 2: applica il drop-in di hardening (UN SOLO restart)
# Da lanciare DALLA LAN come root:  sudo -i ; bash ~krasty/punto1/cf/cf-step2-apply.sh 2>&1 | tee ~krasty/punto1/cf/step2.log
# Rollback AUTOMATICO se dopo il restart il tunnel non si registra entro 45 s.
# =====================================================================
set -euo pipefail
set +H

TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/cf
DDIR=/etc/systemd/system/cloudflared.service.d
DROPIN=$DDIR/hardening.conf
BK=/root/cloudflared-pre-hardening-$TS.tar.gz
RB=/root/cloudflared-rollback-$TS.sh

echo "== [0] Controlli preliminari"
[ "$(id -u)" -eq 0 ] || { echo "ERRORE: serve root (sudo -i)"; exit 1; }
[ "$HOME" = /root ]  || { echo "ERRORE: usa 'sudo -i' (regola K)"; exit 1; }
# Da dove arriva la mia sessione? (sudo -i azzera $SSH_CLIENT, who -m legge utmp)
FROM=$(who -m 2>/dev/null | sed -n 's/.*(\(.*\)).*/\1/p')
echo "sessione da: ${FROM:-console locale}"
case "$FROM" in
  127.*|::1|localhost*)
    echo "ERRORE: sei collegato ATTRAVERSO il tunnel (krasty-remote). Il restart ti chiuderebbe fuori."
    echo "        Collegati da LAN o WireGuard (ssh krasty)."; exit 1;;
esac
[ -s "$W/hardening.conf" ] || { echo "ERRORE: manca $W/hardening.conf"; exit 1; }
[ ! -e "$DROPIN" ] || { echo "ERRORE: $DROPIN esiste gia'"; exit 1; }
systemctl is-active --quiet cloudflared || { echo "ERRORE: cloudflared non attivo ora"; exit 1; }
OLDPID=$(systemctl show cloudflared -p MainPID --value)
echo "cloudflared attuale: PID $OLDPID, utente $(ps -o user= -p "$OLDPID")"
echo "OK"

echo "== [1] Backup"
tar czf "$BK" /etc/systemd/system/cloudflared.service "$DDIR" 2>&1 | grep -v "Removing leading" || true
gzip -t "$BK" && tar tzf "$BK"
chmod 600 "$BK"
echo "Backup: $BK"

echo "== [2] Script di rollback manuale"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback hardening cloudflared (creato $TS). UN solo restart.
set -u
rm -f "$DROPIN"
systemctl daemon-reload
systemctl restart cloudflared
sleep 8
systemctl --no-pager status cloudflared | head -6
EOF
chmod 700 "$RB"
echo "Rollback: $RB"

echo "== [3] Installo il drop-in"
install -o root -g root -m 644 "$W/hardening.conf" "$DROPIN"
systemctl daemon-reload
echo "-- ExecStart effettivo:"; systemctl show cloudflared -p ExecStart --value | grep -o 'argv\[\]=[^;]*'
echo "-- DynamicUser: $(systemctl show cloudflared -p DynamicUser --value)"

echo "== [4] RESTART (unico) - $(date '+%H:%M:%S')"
T0=$(date '+%Y-%m-%d %H:%M:%S')
systemctl restart cloudflared || true

echo "== [5] Attendo la registrazione del tunnel (max 45 s)"
N=0
for i in $(seq 1 45); do
  N=$(journalctl -u cloudflared --since "$T0" --no-pager -o cat | grep -c "Registered tunnel connection" || true)
  [ "$N" -ge 4 ] && break
  sleep 1
done
echo "   connessioni registrate: $N (dopo ${i}s)"

if ! systemctl is-active --quiet cloudflared || [ "$N" -lt 1 ]; then
  echo "!! TUNNEL NON REGISTRATO -> ROLLBACK AUTOMATICO"
  journalctl -u cloudflared --since "$T0" --no-pager -o cat | tail -20
  rm -f "$DROPIN"; systemctl daemon-reload; systemctl restart cloudflared
  sleep 10
  systemctl is-active cloudflared
  journalctl -u cloudflared --since "-12s" --no-pager -o cat | grep -c "Registered tunnel connection" || true
  echo "!! Rollback eseguito: configurazione originale ripristinata."
  exit 1
fi

echo "== [6] Verifiche"
PID=$(systemctl show cloudflared -p MainPID --value)
echo "-- processo:"; ps -o user,uid,pid,cmd -p "$PID" | cut -c1-120
grep -E "^(CapEff|NoNewPrivs|Seccomp):" /proc/$PID/status
echo "-- avvisi/errori dall'avvio:"
journalctl -u cloudflared --since "$T0" --no-pager -o cat | grep -E " (WRN|ERR) " | head -10 || true
echo "-- prova dall'esterno (server -> Internet -> Cloudflare -> tunnel -> Apache):"
curl -sS -o /dev/null --max-time 15 -w "   nextkrasty.xyz/status.php  HTTP %{http_code}  %{time_total}s\n" https://nextkrasty.xyz/status.php || echo "   !! curl fallito"
curl -sS -o /dev/null --max-time 15 -w "   uptime.nextkrasty.xyz      HTTP %{http_code} (302/403 = Cloudflare Access, atteso)\n" https://uptime.nextkrasty.xyz/ || echo "   !! curl fallito"
echo "-- punteggio sandbox (prima: 9.6 UNSAFE):"
systemd-analyze security cloudflared --no-pager | tail -1

echo "== FATTO. Rollback manuale se serve:  bash $RB"
