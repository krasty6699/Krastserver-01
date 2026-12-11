#!/bin/bash
# ES: Instala el acceso de solo lectura: usuario sin sudo ni contraseña, authorized_keys propiedad de root con restrict, from= y command=,
# ES: ACL solo sobre la carpeta de trabajo. Dry-run por defecto; pruebas positivas y negativas con vuelta atrás automática.
# EN: Installs the read-only access: user without sudo or password, root-owned authorized_keys with restrict, from= and command=,
# EN: ACLs only on the work folder. Dry run by default; positive and negative tests with automatic rollback.
# IT: Installa l'accesso di sola lettura: utente senza sudo né password, authorized_keys di proprietà di root con restrict, from= e command=,
# IT: ACL solo sulla cartella di lavoro. Dry-run di default; test positivi e negativi con rollback automatico.
# ----------------------------------------------------------------------
# install-krasty-ro.sh — chiave SSH di SOLA LETTURA con forced command (24/11/2026)
#  - pacchetto acl (per dare a krasty-ro SOLO ~krasty/punto1, non tutta la home)
#  - utente di sistema krasty-ro: niente sudo, password '*' (mai valida), gruppi adm + systemd-journal
#  - /usr/local/sbin/krasty-ro-shell (forced command, root:root 755)
#  - /var/lib/krasty-ro/.ssh/authorized_keys di proprietà ROOT (krasty-ro non può cambiarsi le regole):
#      restrict,from="ADMIN_WORKSTATION_IP",command="/usr/local/sbin/krasty-ro-shell" <chiave>
# Uso (sudo -i):  bash install-krasty-ro.sh  (dry-run)  |  bash install-krasty-ro.sh --apply
set -euo pipefail

MODE=dry; [ "${1:-}" = "--apply" ] && MODE=apply
DIR=/home/krasty/punto1/ssh-ro
WRAP_SRC=$DIR/krasty-ro-shell
PUB_SRC=$DIR/krasty-ro.pub
WRAP=/usr/local/sbin/krasty-ro-shell
U=krasty-ro
H=/var/lib/krasty-ro
FROM=ADMIN_WORKSTATION_IP
WRAP_SHA=12c07db47b05f69e32f090dd27e2d25ae17cea4d2948756861f82e3d7475955c
PUB_FP=RO_KEY_FINGERPRINT
TS=$(date +%Y%m%d-%H%M%S)
TAR=/root/krasty-ro-pre-$TS.tar.gz
RB=/root/krasty-ro-rollback-$TS.sh

say(){ echo "[$(date +%H:%M:%S)] $*"; }
die(){ echo "ERRORE: $*" >&2; exit 1; }
say "=== install-krasty-ro.sh  modalità: $MODE ==="

# ---------- CONTROLLI PRELIMINARI ----------
[ "$(id -u)" -eq 0 ] || die "serve root (sudo -i)"
[ "$(hostname)" = "krastserver-01" ] || die "non sono su krastserver-01"
[ -f "$WRAP_SRC" ] && [ -f "$PUB_SRC" ] || die "mancano $WRAP_SRC o $PUB_SRC"
GOT=$(sha256sum "$WRAP_SRC" | cut -d' ' -f1)
[ "$GOT" = "$WRAP_SHA" ] || die "sha256 dello script filtro diverso dall'atteso ($GOT)"
say "sha256 script filtro: OK"
bash -n "$WRAP_SRC" || die "sintassi dello script filtro"
[ "$(wc -l < "$PUB_SRC")" -eq 1 ] || die "il .pub deve avere una sola riga"
read -r KT KB KC < "$PUB_SRC"
[ "$KT" = "ssh-ed25519" ] || die "la chiave non è ed25519"
GOTFP=$(ssh-keygen -lf "$PUB_SRC" | awk '{print $2}')
[ "$GOTFP" = "$PUB_FP" ] || die "impronta della chiave diversa dall'attesa ($GOTFP)"
say "impronta chiave: OK ($GOTFP)"
getent passwd "$U" >/dev/null && die "l'utente $U esiste già"
[ -e "$H" ] && die "$H esiste già"
[ -e "$WRAP" ] && die "$WRAP esiste già"
[ "$(sshd -T 2>/dev/null | awk '$1=="usepam"{print $2}')" = "yes" ] || die "UsePAM non è yes"
[ "$(sshd -T 2>/dev/null | awk '$1=="pubkeyauthentication"{print $2}')" = "yes" ] || die "PubkeyAuthentication non è yes"
fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 && die "apt/dpkg occupato"
say "Controlli preliminari: OK"

AK="restrict,from=\"$FROM\",command=\"$WRAP\" $KT $KB $U"

if [ "$MODE" = dry ]; then
  say "DRY-RUN: farei"
  echo "   - backup /etc/passwd /etc/group in $TAR, rollback $RB"
  echo "   - apt-get install acl"
  echo "   - install $WRAP (root:root 755)"
  echo "   - useradd --system $U (home $H, shell /bin/sh, gruppi adm,systemd-journal), password '*'"
  echo "   - $H e $H/.ssh root:root 755, authorized_keys root:root 644:"
  echo "       $AK"
  echo "   - ACL: u:$U:x su /home/krasty; u:$U:rX (anche default) su /home/krasty/punto1"
  echo "   - test positivi/negativi come $U; rollback automatico se un test fallisce"
  say "Nessuna modifica. Per applicare: --apply"; exit 0
fi

# ---------- BACKUP + ROLLBACK ----------
tar czf "$TAR" /etc/passwd /etc/group 2>/dev/null; gzip -t "$TAR"; chmod 600 "$TAR"
cat > "$RB" <<EOF
#!/bin/bash
# Rollback di install-krasty-ro.sh ($TS)
set -u
pkill -u $U 2>/dev/null; sleep 1
userdel $U 2>/dev/null && echo "utente $U rimosso"
getent group $U >/dev/null && groupdel $U
rm -rf $H && echo "$H rimossa"
rm -f $WRAP && echo "$WRAP rimosso"
if command -v setfacl >/dev/null; then
  setfacl -x u:$U /home/krasty 2>/dev/null
  setfacl -R -x u:$U /home/krasty/punto1 2>/dev/null
  find /home/krasty/punto1 -type d -exec setfacl -d -x u:$U {} + 2>/dev/null
  echo "ACL di $U rimosse"
fi
[ "\${1:-}" = "--purge-acl" ] && apt-get purge -y acl </dev/null
echo "Fatto. (Il pacchetto acl resta installato; per toglierlo: bash $RB --purge-acl)"
EOF
chmod 700 "$RB"
say "Backup $TAR, rollback pronto: $RB"
rollback(){ say "!!! $1 → ROLLBACK"; bash "$RB"; exit 1; }

# ---------- MODIFICHE ----------
DEBIAN_FRONTEND=noninteractive apt-get install -y acl </dev/null >/dev/null
command -v setfacl >/dev/null || rollback "acl non installato"
say "Pacchetto acl: $(dpkg-query -W -f='${Version}' acl)"

install -o root -g root -m 755 "$WRAP_SRC" "$WRAP"
useradd --system --home-dir "$H" --no-create-home --shell /bin/sh \
        --comment "SSH sola lettura (Claude)" --groups adm,systemd-journal "$U"
usermod -p '*' "$U"
install -d -o root -g root -m 755 "$H" "$H/.ssh"
printf '%s\n' "$AK" > "$H/.ssh/authorized_keys"
chown root:root "$H/.ssh/authorized_keys"; chmod 644 "$H/.ssh/authorized_keys"
say "Utente $U creato: $(id $U)"

setfacl -m u:$U:x /home/krasty
setfacl -R -m u:$U:rX /home/krasty/punto1
find /home/krasty/punto1 -type d -exec setfacl -d -m u:$U:rX {} +
say "ACL applicate"

# ---------- VERIFICHE ----------
say "=== Verifiche ==="
T(){ local rc=0; sudo -u "$U" env SSH_ORIGINAL_COMMAND="$1" SSH_CLIENT="test 0 0" "$WRAP" >/tmp/.kro.$$ 2>&1 || rc=$?; echo "$rc"; }
for c in "help" "stato" "journal ssh 3" "log /home/krasty/punto1/pulizia/apply.log 3" "cat /etc/ssh/sshd_config.d/40-krasty-crypto.conf" "ls /home/krasty/punto1"; do
  rc=$(T "$c"); say "atteso 0, ottenuto $rc: $c"; [ "$rc" = 0 ] || { cat /tmp/.kro.$$; rm -f /tmp/.kro.$$; rollback "test positivo fallito"; }
done
for c in "cat /home/krasty/.bashrc" "status ssh; id" "cat /etc/shadow" "journal --vacuum-size=1" "bash"; do
  rc=$(T "$c"); say "atteso 126, ottenuto $rc: $c"; [ "$rc" = 126 ] || { rm -f /tmp/.kro.$$; rollback "test negativo NON bloccato"; }
done
rm -f /tmp/.kro.$$
# Anche senza il filtro, krasty-ro da solo non deve poter leggere la home di krasty né usare sudo
sudo -u "$U" ls /home/krasty >/dev/null 2>&1 && rollback "krasty-ro può elencare /home/krasty"
say "krasty-ro NON può elencare /home/krasty: OK"
sudo -l -U "$U" 2>&1 | grep -q "not allowed" || rollback "krasty-ro ha regole sudo"
say "sudo per krasty-ro: nessuna regola (OK)"
sshd -T -C user=$U,host=krasdebi,addr=$FROM | grep -E '^(authorizedkeysfile|pubkeyauthentication|maxsessions) '
ls -la "$H" "$H/.ssh"; getfacl -p /home/krasty 2>/dev/null | grep -E "user:|mask"
say "Log del filtro: journalctl -t krasty-ro"
say "=== FATTO. Rollback: bash $RB ==="
