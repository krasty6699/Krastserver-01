#!/bin/bash
# collaudo-locale.sh — prova lo strato 2a su KrasDebi (uso: bash collaudo-locale.sh CARTELLA_DI_LAVORO, viene ricreata)
#  A. test-disco.sh contro un finto Nextcloud (server HTTP in Python), con guasti provocati
#  B. applica-strato2a.sh intero in una radice finta: percorsi riscritti, comandi di sistema FINTI
# NON prova la gabbia vera (serve root): quella la prova `applica-strato2a.sh prova` sul server.
Q="$(cd "$(dirname "$0")" && pwd)"; D="$1"; ok=0; ko=0
chk() { if [ "$2" = "$3" ]; then ok=$((ok+1)); else ko=$((ko+1)); echo "FALLITO $1: avuto [$2] atteso [$3]"; [ -f "${4:-}" ] && tail -n 12 "$4"; fi; }
rm -rf "$D"; mkdir -p "$D"

# ---------- A. test-disco.sh ----------
cat > "$D/nc.py" <<'P'
import base64, http.server, os, sys
G = os.environ.get("G", ""); F = {}; TENT = [0]
class S(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def out(self, c, b=b""):
        self.send_response(c); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do(self):
        b = self.rfile.read(int(self.headers.get("Content-Length") or 0)); n = self.path.split("?")[0].split("/")[-1]
        if self.headers.get("Authorization") != "Basic " + base64.b64encode(b"NC_TEST_USER:giusta").decode():
            TENT[0] += 1; open(sys.argv[2], "w").write(str(TENT[0])); return self.out(401)
        m = self.command
        if m == "PROPFIND": return self.out(207)
        if m == "PUT":
            if G == "put500": return self.out(500)
            F[n] = b; return self.out(201)
        if m == "DELETE": return self.out(204 if F.pop(n, None) is not None else 404)
        if "preview.png" in self.path:
            if G == "ante404": return self.out(404, b"{}")
            if G == "antehtml": return self.out(200, b"<html>errore</html>")
            return self.out(200, [v for k, v in F.items() if k.endswith(".png")][0])
        return self.out(200, F[n][:-1] if G == "tronca" else F[n])
    do_GET = do_PUT = do_DELETE = do_PROPFIND = do
h = http.server.HTTPServer(("127.0.0.1", 0), S); open(sys.argv[1], "w").write(str(h.server_port)); h.serve_forever()
P
echo 'user = "NC_TEST_USER:giusta"' > "$D/cred"
disco() { rm -f "$D/porta" "$D/tent"; G="$1" python3 "$D/nc.py" "$D/porta" "$D/tent" 2>"$D/nc.err" & local p=$!; for _ in $(seq 50); do [ -s "$D/porta" ] && break; sleep 0.1; done
          TD_CRED="$D/cred" TD_BASE="http://127.0.0.1:$(cat "$D/porta")" bash "$Q/test-disco.sh" ${2:-} > "$D/disco.log" 2>&1; rc=$?; kill $p; wait $p 2>/dev/null; }
disco "";         chk "disco: caso buono" "$rc $(grep -c '\[OK\]' "$D/disco.log")" "0 6" "$D/disco.log"
disco put500;     chk "disco: upload 500" "$rc" 1
disco tronca;     chk "disco: file troncato di 1 byte" "$rc $(grep -c 'FALLITO\] download' "$D/disco.log")" "1 1" "$D/disco.log"
disco ante404;    chk "disco: anteprima 404" "$rc $(grep -c 'FALLITO\] anteprima' "$D/disco.log")" "1 1" "$D/disco.log"
disco antehtml;   chk "disco: anteprima 200 ma non è un'immagine" "$rc $(grep -c 'FALLITO\] anteprima' "$D/disco.log")" "1 1" "$D/disco.log"
disco "" --positivo; chk "disco: password sbagliata, UN solo tentativo" "$rc $(cat "$D/tent")" "1 1" "$D/disco.log"

# ---------- B. applica-strato2a.sh in una radice finta ----------
X="$D/x"
nuovo() {
  rm -rf "$X"; mkdir -p "$X"/{bin,s,root,tmp,run/php-fpm-guardiano,etc/systemd/system/php8.5-fpm.service.d,usr/lib/systemd/system,usr/local/sbin,usr/local/bin,var/log,var/www/nextcloud/data,home/krasty/punto1/php-fpm/strato2/2a}
  cp "$Q/../../strato1/10-krasty-strato1.conf" "$X/etc/systemd/system/php8.5-fpm.service.d/"; echo "[Service]" > "$X/usr/lib/systemd/system/php8.5-fpm.service"
  cp "$Q/20-krasty-strato2a.conf" "$X/home/krasty/punto1/php-fpm/strato2/2a/"
  printf '#!/bin/bash\n[ "${1:-}" = --positivo ] && [ "${G:-}" != cieco ] && exit 1\n[ "${G:-}" = test-rotto ] && [ -e "$FINTA/s/riavviato" ] && { echo "[FALLITO] x"; exit 1; }\n[ "${G:-}" = log-sporco ] && [ -e "$FINTA/s/riavviato" ] && echo "fopen(): Read-only file system" >> "$FINTA/var/www/nextcloud/data/nextcloud.log"\necho "  [OK]  upload di 3 MB"; echo "RISULTATO: TUTTO OK"\n' > "$X/home/krasty/punto1/php-fpm/strato2/2a/test-disco.sh"
  printf '#!/bin/bash\necho "RISULTATO: TUTTO OK"\n' > "$X/home/krasty/punto1/php-fpm/test-uso-vero.sh"
  printf '#!/bin/bash\n[ "${G:-}" = guardiano-male ] && echo 1 > "$GUARDIANO_STATO/fallimenti" || echo 0 > "$GUARDIANO_STATO/fallimenti"\n' > "$X/usr/local/sbin/php-fpm-guardiano.sh"
  printf '#!/bin/bash\nprintf "%%b\\n" "$*" >> "$FINTA/s/telegram"\n' > "$X/usr/local/bin/notify-telegram.sh"; chmod +x "$X"/usr/local/*/*
  echo "vecchio: Permission denied (prima del riavvio: va ignorato)" > "$X/var/www/nextcloud/data/nextcloud.log"; echo riga > "$X/var/log/php8.5-fpm.log"
  local P="$X/home/krasty/punto1/php-fpm"
  # copia dello script con i percorsi nella radice finta e gli sha dei finti (la SONDA non gira: la risposta la dà il finto systemd-run/nsenter)
  sed -E -e "s#([ =\"'(])(/etc/systemd|/home/krasty|/usr/local|/usr/lib/systemd|/run/php-fpm-guardiano|/var/www|/var/log|/root|/tmp)#\1$X\2#g" \
      -e "s#^[0-9a-fA-F]{64}  test-disco.sh#$(sha256sum "$P/strato2/2a/test-disco.sh" | cut -c1-64)  test-disco.sh#" \
      -e "s#^[0-9a-f]{64}  test-uso-vero.sh#$(sha256sum "$P/test-uso-vero.sh" | cut -c1-64)  test-uso-vero.sh#" \
      -e "s#^GUARD_SHA=.*#GUARD_SHA=$(sha256sum "$X/usr/local/sbin/php-fpm-guardiano.sh" | cut -c1-64)#" "$Q/applica-strato2a.sh" > "$X/script.sh"
  cat > "$X/bin/systemctl" <<'E'
#!/bin/bash
D=$FINTA/etc/systemd/system/php8.5-fpm.service.d
case "$1" in
 is-active) [ "${G:-}" = non-parte ] && [ -e "$D/20-krasty-strato2a.conf" ] && { echo failed; exit 3; }; [ "$2" = --quiet ] || echo active;;
 restart) touch "$FINTA/s/riavviato"; echo r >> "$FINTA/s/restart";;
 show) p="$4"; case "$p" in
   DropInPaths) ls "$D"/*.conf | paste -sd' ';;
   MainPID) echo 100;;
   *) if [ "${G:-}" = non-effettivo ] && [ "$p" = PrivateTmp ]; then echo no; else grep -hoP "^$p=\K.*" "$D"/*.conf || echo no; fi;; esac;;
esac
E
  printf '#!/bin/bash\n[[ " $* " == *ProtectSystem=full* ]] && { [ "${G:-}" = gabbia-finta ] && echo "SONDA scrive scrive vede comune" || echo "SONDA negato negato cieco privata"; } || echo "SONDA scrive scrive vede comune"\n' > "$X/bin/systemd-run"
  printf '#!/bin/bash\n[ "${G:-}" = fuori-gabbia ] && [ "$2" = 101 ] && echo "SONDA negato negato cieco comune" || echo "SONDA negato negato cieco privata"\n' > "$X/bin/nsenter"
  printf '#!/bin/bash\n[ "$1" = verify ] && { [ "${G:-}" = verify-male ] && echo "krasty-strato2a.conf:8: Unknown key name"; exit 0; }\n[[ " $* " == *offline* ]] && { echo "x: 2.8 OK"; exit; }\n[ -e "$FINTA/etc/systemd/system/php8.5-fpm.service.d/20-krasty-strato2a.conf" ] && echo "x: 2.8 OK" || echo "x: 3.3 OK"\n' > "$X/bin/systemd-analyze"
  printf '#!/bin/bash\n[ "$1" = -P ] && { echo 101; exit; }; [ "${G:-}" = backup ] && [ "$2" = borg ] && { echo 5; exit; }; exit 1\n' > "$X/bin/pgrep"
  printf '#!/bin/bash\na=(); while [ $# -gt 0 ]; do case "$1" in -o|-g) shift 2;; *) a+=("$1"); shift;; esac; done; exec /usr/bin/install "${a[@]}"\n' > "$X/bin/install"
  printf '#!/bin/bash\necho 0\n' > "$X/bin/id"; for c in php-fpm8.5 journalctl curl sleep; do printf '#!/bin/bash\nexit 0\n' > "$X/bin/$c"; done; chmod +x "$X"/bin/*
}
lancia() { env FINTA="$X" G="${2:-}" HOME="$X/root" PATH="$X/bin:$PATH" bash "$X/script.sh" "$1" > "$X/log" 2>&1; rc=$?; }
d2() { [ -e "$X/etc/systemd/system/php8.5-fpm.service.d/20-krasty-strato2a.conf" ] && echo 2a || echo no2a; }
d1() { [ -e "$X/etc/systemd/system/php8.5-fpm.service.d/10-krasty-strato1.conf" ] && echo s1 || echo NOs1; }
pulito() { echo "$([ -e "$X/run/php-fpm-guardiano/pausa" ] && echo PAUSA || echo nopausa) $(find "$X/root" -maxdepth 1 -name 'strato2a-*' | wc -l) $(find "$X/tmp" -mindepth 1 | wc -l)"; }
nuovo; lancia prova;   chk "prova" "$rc $(d1) $(d2) $(pulito) $(ls "$X/s" | wc -l)" "0 s1 no2a nopausa 0 0 0" "$X/log"
nuovo; lancia applica; chk "applica" "$rc $(d1) $(d2) $(pulito)" "0 s1 2a nopausa 0 0" "$X/log"
chk "applica: un solo restart, 3.3 → 2.8, Telegram" "$(wc -l < "$X/s/restart") $(grep -c 'FATTO — esposizione: 3.3 OK → 2.8 OK' "$X/log") $(grep -c 'capa 2a activa' "$X/s/telegram")" "1 1 1" "$X/log"
env FINTA="$X" PATH="$X/bin:$PATH" bash "$X"/root/php-fpm-strato2a-rollback-*.sh > "$X/log" 2>&1; chk "rollback a mano: via il 2a, resta lo strato 1" "$(d1) $(d2) $(pulito)" "s1 no2a nopausa 0 0" "$X/log"
# guasti DOPO l'installazione → rollback automatico
for g in non-parte non-effettivo fuori-gabbia test-rotto log-sporco guardiano-male; do nuovo; lancia applica $g
  chk "$g → rollback" "$rc $(d1) $(d2) $(pulito) $(grep -c 'ROLLBACK AUTOMATICO' "$X/log") $(wc -l < "$X/s/restart")" "1 s1 no2a nopausa 0 0 1 2" "$X/log"; done
# problemi PRIMA → stop senza toccare niente
for g in gabbia-finta verify-male cieco backup; do nuovo; lancia applica $g; chk "$g → stop prima" "$rc $(d1) $(d2) $(pulito) $([ -e "$X/s/restart" ] && echo RESTART || echo norestart)" "1 s1 no2a nopausa 0 0 norestart" "$X/log"; done
nuovo; echo "#" >> "$X/etc/systemd/system/php8.5-fpm.service.d/10-krasty-strato1.conf"; lancia applica; chk "strato 1 modificato → stop" "$rc $(d2)" "1 no2a" "$X/log"
nuovo; touch "$X/run/php-fpm-guardiano/pausa"; lancia applica; chk "guardiano già in pausa → stop, e la pausa altrui resta" "$rc $(d2) $([ -e "$X/run/php-fpm-guardiano/pausa" ] && echo resta)" "1 no2a resta" "$X/log"
echo "passati $ok, falliti $ko"; [ $ko -eq 0 ]
