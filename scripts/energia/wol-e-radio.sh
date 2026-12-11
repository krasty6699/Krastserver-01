#!/bin/bash
# =====================================================================
# wol-e-radio.sh (27/11/2026)
#  1) Wake-on-LAN: il BIOS ha "Wake on LAN" Enabled (27/11 mattina). Manca la parte Linux:
#     servizio krasty-wol.service = "ethtool -s enp2s0 wol g" a ogni avvio.
#     NON netplan: /etc/netplan è vuota, la rete arriva dall'initramfs (IP=dhcp, Dropbear)
#     tramite /run/netplan/enp2s0.yaml -> non aggiungiamo un secondo strato di configurazione.
#  2) Radio spente: Wi-Fi QCA9377 (wlp3s0, ath10k_pci) e Bluetooth (hci0, btusb) accesi ma
#     inutilizzati -> /etc/modprobe.d/krasty-no-radio.conf + scaricati subito (niente riavvio);
#     wpa_supplicant (girava senza configurazione) disabled + masked. Il pacchetto resta:
#     netplan-generator ne dipende.
# Uso (sudo -i):
#   bash ~krasty/punto1/energia/wol-e-radio.sh            -> DRY-RUN (non cambia nulla)
#   bash ~krasty/punto1/energia/wol-e-radio.sh --apply    -> applica
#   sempre con:  2>&1 | tee ~krasty/punto1/energia/<dry|apply>-wol.log
# Rollback automatico se dopo il WoL la rete via cavo non risponde.
# =====================================================================
set -uo pipefail
set +H
MODE=dry; [ "${1:-}" = "--apply" ] && MODE=apply
TS=$(date +%Y%m%d-%H%M%S)
W=/home/krasty/punto1/energia
BK=/root/wol-radio-pre-$TS.tar.gz
RB=/root/wol-radio-rollback-$TS.sh
IF=enp2s0
MAC=SERVER_MAC
GW=ROUTER_LAN_IP
SVC=/etc/systemd/system/krasty-wol.service
MPD=/etc/modprobe.d/krasty-no-radio.conf
SHA_SVC=5fdd698ed3986988119833e28e950f10c1da01c178c65aa9f582de7453399aa8
SHA_MPD=1c078ddd08fb23365297cdcf73d9f3db7559ae6f5c0532c6a896e5dd1cd055a5
WPA_LINKS=(/etc/systemd/system/multi-user.target.wants/wpa_supplicant.service
           /etc/systemd/system/dbus-fi.w1.wpa_supplicant1.service)
say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; exit 1; }
sha(){ sha256sum "$1" | cut -d' ' -f1; }
wakeon(){ local o; o=$(ethtool "$IF" 2>&1); grep -E '^[[:space:]]*Wake-on:' <<<"$o" | awk '{print $2}'; }
supports(){ local o; o=$(ethtool "$IF" 2>&1); grep -E '^[[:space:]]*Supports Wake-on:' <<<"$o" | awk '{print $3}'; }
rete_ok(){
  local l; l=$(ip -br link show "$IF" 2>&1)
  grep -q 'LOWER_UP' <<<"$l" || { echo "link $IF giù: $l"; return 1; }
  ping -c 2 -W 2 -I "$IF" "$GW" >/dev/null 2>&1 || { echo "ping $GW fallito"; return 1; }
  local c; c=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -H 'Host: nextkrasty.xyz' http://127.0.0.1:8080/status.php)
  [ "$c" = 200 ] || { echo "Apache status.php = $c"; return 1; }
  systemctl is-active -q cloudflared || { echo "cloudflared non attivo"; return 1; }
  return 0
}

say "=== wol-e-radio.sh  modalità: $MODE ==="
# ---------- controlli preliminari ----------
[ "$(id -u)" -eq 0 ] || die "serve root (sudo -i)"
[ "$HOME" = /root ] || die "usa 'sudo -i' (regola K)"
[ "$(hostname)" = krastserver-01 ] || die "va lanciato su krastserver-01"
command -v ethtool >/dev/null || die "manca ethtool"
[ "$(cat /sys/class/net/$IF/address)" = "$MAC" ] || die "$IF non ha il MAC atteso"
[ "$(basename "$(readlink /sys/class/net/$IF/device/driver)")" = r8169 ] || die "driver di $IF inatteso"
for f in "$SVC" "$MPD"; do [ ! -e "$f" ] || die "$f esiste già: situazione inattesa"; done
for f in krasty-wol.service krasty-no-radio.conf; do [ -r "$W/$f" ] || die "manca $W/$f"; done
[ "$(sha "$W/krasty-wol.service")" = "$SHA_SVC" ] || die "krasty-wol.service: sha256 inatteso"
[ "$(sha "$W/krasty-no-radio.conf")" = "$SHA_MPD" ] || die "krasty-no-radio.conf: sha256 inatteso"
SUP=$(supports); [[ "$SUP" == *g* ]] || die "$IF non supporta il magic packet (Supports Wake-on: '$SUP')"
SVCV=$(systemd-analyze verify "$W/krasty-wol.service" 2>&1); [ -z "$SVCV" ] || say "systemd-analyze verify: $SVCV"
rete_ok || die "la rete NON è a posto già PRIMA di cominciare: mi fermo"
say "controlli e sha256: OK"

FAILED_PRIMA=$(systemctl --failed --no-legend | wc -l)
say "PRIMA: $IF Supports Wake-on=$SUP Wake-on=$(wakeon) power/wakeup=$(cat /sys/class/net/$IF/device/power/wakeup)"
say "PRIMA: wpa_supplicant enabled=$(systemctl is-enabled wpa_supplicant 2>&1) active=$(systemctl is-active wpa_supplicant 2>&1)"
say "PRIMA: moduli radio: $(lsmod | awk '$1 ~ /^(ath10k_pci|ath10k_core|ath|mac80211|cfg80211|btusb|btrtl|btmtk|btintel|btbcm|bluetooth)$/ {printf "%s ", $1}')"
say "PRIMA: interfacce: $(ls /sys/class/net | tr '\n' ' ')| bluetooth: $(ls /sys/class/bluetooth 2>/dev/null | tr '\n' ' ')"
say "PRIMA: rfkill: $(for r in /sys/class/rfkill/rfkill*; do printf '%s/%s soft=%s ' "$(cat $r/type)" "$(cat $r/name)" "$(cat $r/soft)"; done)"
say "PRIMA: unità fallite = $FAILED_PRIMA"
for l in "${WPA_LINKS[@]}"; do [ -L "$l" ] || say "nota: $l non c'è (lo tratto come già disabilitato)"; done

if [ "$MODE" = dry ]; then
  say "--- DRY-RUN: installerei $SVC:"; sed 's/^/   /' "$W/krasty-wol.service"
  say "--- DRY-RUN: installerei $MPD:"; sed 's/^/   /' "$W/krasty-no-radio.conf"
  say "--- DRY-RUN: poi: enable --now krasty-wol, verifica 'Wake-on: g' + rete; wpa_supplicant disable --now + mask;"
  say "    modprobe -r ath10k_pci e btusb; controllo positivo: 'modprobe ath10k_pci' DEVE fallire."
  say "=== DRY-RUN finito: nessuna modifica ==="
  exit 0
fi

# ---------- backup ----------
ESIST=(/etc/modprobe.d); for l in "${WPA_LINKS[@]}"; do [ -L "$l" ] && ESIST+=("$l"); done
tar czf "$BK" -C / "${ESIST[@]#/}" || die "backup fallito"
gzip -t "$BK" && tar tzf "$BK" >/dev/null || die "backup illeggibile"
chmod 600 "$BK"
say "backup: $BK ($(tar tzf "$BK" | wc -l) voci)"

cat > "$RB" <<EOF
#!/bin/bash
# rollback di wol-e-radio.sh ($TS) — sudo -i; bash $RB
set -u
rm -f $MPD
systemctl disable --now krasty-wol.service 2>/dev/null; rm -f $SVC
/usr/sbin/ethtool -s $IF wol d
systemctl unmask wpa_supplicant.service
tar xzf $BK -C /
systemctl daemon-reload
modprobe ath10k_pci; modprobe btusb
systemctl start wpa_supplicant.service
echo "rollback fatto: Wake-on=\$(ethtool $IF | awk '/^[[:space:]]*Wake-on:/ {print \$2}') wpa=\$(systemctl is-enabled wpa_supplicant) iface=\$(ls /sys/class/net | tr '\n' ' ')"
EOF
chmod 700 "$RB"; bash -n "$RB" || die "rollback con errori di sintassi"
say "rollback pronto: $RB"
rollback(){ say "!!! ROLLBACK AUTOMATICO: $*"; bash "$RB"; exit 2; }

# ---------- 1) Wake-on-LAN ----------
install -m 644 -o root -g root "$W/krasty-wol.service" "$SVC"
systemctl daemon-reload
systemctl enable --now krasty-wol.service || rollback "krasty-wol non parte"
sleep 3
WO=$(wakeon); [ "$WO" = g ] || rollback "Wake-on = '$WO' invece di g"
MSG=$(rete_ok) || rollback "rete dopo il WoL: $MSG"
say "1) WoL: Wake-on=$WO, power/wakeup=$(cat /sys/class/net/$IF/device/power/wakeup), rete OK"

# ---------- 2) radio ----------
install -m 644 -o root -g root "$W/krasty-no-radio.conf" "$MPD"
systemctl disable --now wpa_supplicant.service
systemctl mask wpa_supplicant.service
modprobe -r ath10k_pci || say "ATTENZIONE: modprobe -r ath10k_pci non riuscito"
modprobe -r btusb || say "ATTENZIONE: modprobe -r btusb non riuscito"
sleep 2
# controllo positivo: il blocco deve funzionare anche su richiesta esplicita
if OUT=$(modprobe ath10k_pci 2>&1); then rollback "modprobe ath10k_pci è RIUSCITO: il blocco non funziona"; fi
say "controllo positivo: modprobe ath10k_pci rifiutato (${OUT:-nessun messaggio})"
LSM=$(lsmod)
grep -qE '^(ath10k_pci|btusb) ' <<<"$LSM" && rollback "moduli radio ancora caricati"
[ -e /sys/class/net/wlp3s0 ] && rollback "wlp3s0 esiste ancora"
[ -e /sys/class/bluetooth/hci0 ] && rollback "hci0 esiste ancora"
MSG=$(rete_ok) || rollback "rete dopo le radio: $MSG"
say "2) radio: wlp3s0 e hci0 spariti, 'modprobe ath10k_pci' rifiutato (controllo positivo OK)"

# ---------- verifiche finali ----------
FAILED_DOPO=$(systemctl --failed --no-legend | wc -l)
say "DOPO: Wake-on=$(wakeon) | krasty-wol enabled=$(systemctl is-enabled krasty-wol) active=$(systemctl is-active krasty-wol)"
say "DOPO: wpa_supplicant enabled=$(systemctl is-enabled wpa_supplicant 2>&1) active=$(systemctl is-active wpa_supplicant 2>&1)"
say "DOPO: moduli radio rimasti: $(lsmod | awk '$1 ~ /^(ath10k_pci|ath10k_core|ath|mac80211|cfg80211|btusb|btrtl|btmtk|btintel|btbcm|bluetooth)$/ {printf "%s ", $1}')"
say "DOPO: interfacce: $(ls /sys/class/net | tr '\n' ' ')| unità fallite: $FAILED_DOPO (prima $FAILED_PRIMA)"
say "sha256 installati: $(sha $SVC) $(sha $MPD)"
[ "$FAILED_DOPO" -le "$FAILED_PRIMA" ] || say "ATTENZIONE: più unità fallite di prima: systemctl --failed"
say "=== FATTO. Backup $BK  rollback $RB ==="
say "Prossimo passo (con l'utente davanti): prova vera poweroff + magic packet."
