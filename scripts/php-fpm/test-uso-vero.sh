#!/bin/bash
# ============================================================
# test-uso-vero.sh — prova Nextcloud come un utente vero (29/11/2026)
# Nato dal blocco del 29/11 18:26: le verifiche "status.php + login 200" erano verdi,
# ma appena usato davvero Nextcloud i 20 worker di php-fpm sono entrati in un ciclo
# infinito. Questo test ESERCITA il codice: WebDAV (elenco, upload, download, delete)
# e API OCS, con l'utente di prova `NC_TEST_USER` (nessun gruppo, quota 10 MB).
# In più: controllo SECCOMP fatto bene (conteggio dall'avvio, con controllo positivo).
#
# Uso (sudo -i):   bash ~krasty/punto1/php-fpm/test-uso-vero.sh [--positivo]
#   --positivo = controllo positivo del test: usa una password SBAGLIATA → deve FALLIRE
# Credenziali: /root/.nc-NC_TEST_USER (600, formato config di curl: user = "NC_TEST_USER:APP-PASSWORD")
#   → passate a curl con -K, mai sulla riga di comando (niente /proc/<pid>/cmdline).
# Esce con 0 = tutto OK, 1 = almeno un test fallito.
# ============================================================
set -uo pipefail          # niente -e: ogni test deve girare e venire contato
export LC_ALL=C

CRED=/root/.nc-NC_TEST_USER
BASE=http://127.0.0.1:8080
H='Host: nextkrasty.xyz'
DAV="$BASE/remote.php/dav/files/NC_TEST_USER"
TMAX=20                   # secondi: un worker bloccato = timeout = test fallito
MODO="${1:-normale}"
F=0
ok()   { echo "  [OK]  $*"; }
no()   { echo "  [FALLITO] $*"; F=$((F+1)); }

echo "test-uso-vero.sh — $MODO — $(date -u '+%F %T') UTC"
[ "$(id -u)" -eq 0 ] || { echo "serve root (sudo -i)"; exit 1; }
[ -f "$CRED" ] || { echo "manca $CRED (vedi istruzioni)"; exit 1; }
[ "$(stat -c '%a %U' "$CRED")" = "600 root" ] || { echo "$CRED deve essere 600 root"; exit 1; }

# credenziali: normali dal file, oppure SBAGLIATE per il controllo positivo
cred() {
  if [ "$MODO" = --positivo ]; then printf 'user = "NC_TEST_USER:password-sbagliata-di-proposito"\n'; else cat "$CRED"; fi
}
# richiesta autenticata: stampa il codice HTTP; il corpo va nel file $1
req() {   # req FILE_CORPO METODO URL [altre opzioni curl...]
  local out="$1" m="$2" u="$3"; shift 3
  cred | curl -sS -K - -o "$out" -w '%{http_code}' -X "$m" -H "$H" --max-time "$TMAX" "$@" "$u" || echo "TIMEOUT/ERRORE"
}
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

echo; echo "== 1. Uso vero di Nextcloud (utente NC_TEST_USER, Apache locale, max ${TMAX}s a richiesta)"
NOME="prova-fpm-$(date +%s).txt"
head -c 4096 /dev/urandom | base64 > "$T/su.txt"
SHA_SU="$(sha256sum < "$T/su.txt" | cut -c1-64)"

c="$(req "$T/ls.xml" PROPFIND "$DAV/" -H 'Depth: 1')"
[ "$c" = 207 ] && ok "PROPFIND (elenco file) → 207" || no "PROPFIND → $c"

c="$(req "$T/put.out" PUT "$DAV/$NOME" --data-binary @"$T/su.txt")"
[ "$c" = 201 ] && ok "PUT (upload di $NOME) → 201" || no "PUT → $c"

c="$(req "$T/giu.txt" GET "$DAV/$NOME")"
SHA_GIU="$(sha256sum < "$T/giu.txt" | cut -c1-64)"
if [ "$c" = 200 ] && [ "$SHA_GIU" = "$SHA_SU" ]; then ok "GET (download) → 200, sha identico"; else no "GET → $c, sha uguale: $([ "$SHA_GIU" = "$SHA_SU" ] && echo sì || echo NO)"; fi

c="$(req "$T/del.out" DELETE "$DAV/$NOME")"
[ "$c" = 204 ] && ok "DELETE → 204" || no "DELETE → $c"

c="$(req "$T/ocs.json" GET "$BASE/ocs/v2.php/cloud/user?format=json" -H 'OCS-APIRequest: true')"
if [ "$c" = 200 ] && grep -q '"id":"NC_TEST_USER"' "$T/ocs.json"; then ok "OCS cloud/user → 200, id NC_TEST_USER"; else no "OCS → $c"; fi

c="$(curl -sS -o /dev/null -w '%{http_code}' -H "$H" --max-time "$TMAX" "$BASE/index.php/login" || echo TIMEOUT)"
[ "$c" = 200 ] && ok "pagina di login → 200" || no "login → $c"

echo; echo "== 2. Worker di php-fpm dopo i test (CPU misurata da /proc, non lo stato dichiarato)"
# v2 (29/11 23:15): prima leggeva StatusText di systemd, che php-fpm aggiorna ogni ~10 s:
# subito dopo un restart era vuoto → '?' → rosso FALSO in tutti e 5 i gruppi della bisezione.
# Ora si misura il SINTOMO del blocco del 29/11 18:26: un worker in ciclo infinito consuma
# ~100% di CPU anche a riposo; uno sano ~0. Campione di 2 s, soglia 50% (100 tick su 200).
tick() { awk '{print $14+$15}' "/proc/$1/stat" 2>/dev/null || echo 0; }   # utime+stime in tick
nio()  { awk '/^sys(cr|cw):/{n+=$2} END{print n+0}' "/proc/$1/io" 2>/dev/null || echo 0; }   # letture+scritture (syscall)
cpu_spin() {   # cpu_spin PID... → PID BLOCCATI = in 2 s > 1 s di CPU E nessuna lettura/scrittura
  # v3 (29/11 23:30): solo-CPU dava falsi allarmi sotto carico vero (709 PROPFIND dell'app Android
  # in 7 min): un worker OCCUPATO fa I/O (rete, DB), uno in CICLO INFINITO no (strace 18:26: 0 syscall).
  local p; declare -A a b
  for p in "$@"; do a[$p]=$(tick "$p"); b[$p]=$(nio "$p"); done
  sleep 2
  for p in "$@"; do
    [ $(( $(tick "$p") - ${a[$p]} )) -gt 100 ] && [ "$(nio "$p")" = "${b[$p]}" ] && echo "$p"
  done
  return 0
}
bloccati() {   # v4 (29/11 23:50): BLOCCATO = gira a vuoto in DUE misure a 10 s di distanza.
  # Con una misura sola G4/G5 davano falsi allarmi non riproducibili (richieste lunghe senza I/O,
  # es. PROPFIND su cartelle con migliaia di file); il blocco VERO del 18:26 durava MINUTI.
  local s1; s1="$(cpu_spin "$@")"
  [ -z "$s1" ] && return 0
  sleep 8
  cpu_spin $s1
}
diagnosi() {   # cosa sta facendo un worker bloccato (per capire la causa la prossima volta)
  local p; for p in "$@"; do
    echo "     PID $p: $(awk '/^State/{print $2,$3}' /proc/$p/status 2>/dev/null) wchan=$(cat /proc/$p/wchan 2>/dev/null) syscall=$(cut -d' ' -f1 /proc/$p/syscall 2>/dev/null) fd=$(ls /proc/$p/fd 2>/dev/null | wc -l) thread=$(ls /proc/$p/task 2>/dev/null | wc -l) cpu-per-thread:$(for t in /proc/$p/task/*; do awk '{printf " %d", $14+$15}' $t/stat 2>/dev/null; done)"
  done
}
# controlli del rilevatore (NB: niente 'timeout': \$! sarebbe il PID di timeout, che dorme — provato 29/11)
#  positivo: ciclo vuoto di 16 s → DEVE risultare bloccato
#  negativo: ciclo vuoto di 5 s (= richiesta lunga che poi finisce) → NON deve risultare bloccato
bash -c 'f=$((SECONDS+16)); while [ $SECONDS -lt $f ]; do :; done' & LUNGO=$!
bash -c 'f=$((SECONDS+5)); while [ $SECONDS -lt $f ]; do :; done' & CORTO=$!
sleep 0.5
SP="$(bloccati "$LUNGO" "$CORTO" | tr '\n' ' ' | sed 's/ $//')"
kill "$LUNGO" "$CORTO" 2>/dev/null; wait "$LUNGO" "$CORTO" 2>/dev/null
if [ "$SP" = "$LUNGO" ]; then ok "rilevatore: ciclo di 16 s visto come BLOCCATO, ciclo di 5 s NO (né cieco né allarmista)"
else no "rilevatore sbagliato: bloccati='$SP' (atteso solo $LUNGO, non $CORTO)"; fi
sleep 2   # le richieste del test sono finite
mapfile -t W < <(pgrep -u www-data -f '^php-fpm: pool ' || true)
if [ "${#W[@]}" -eq 0 ]; then no "nessun worker php-fpm trovato"
else
  SP="$(bloccati "${W[@]}")"
  if [ -z "$SP" ]; then ok "${#W[@]} worker, nessuno bloccato (nessuno gira a vuoto per 10+ s)"
  else no "worker BLOCCATI (a vuoto per 10+ s, possibile ciclo infinito): $(tr '\n' ' ' <<<"$SP")"; diagnosi $SP; fi
fi

echo; echo "== 3. SECCOMP (conteggio dall'avvio, con controllo positivo)"
conta_seccomp() {   # stampa il numero di eventi SECCOMP dall'avvio, oppure ERRORE
  local out rc
  # senza --raw: con 0 eventi ausearch scrive "<no matches>" (con --raw non scrive NIENTE:
  # il 29/11 22:52 lo script l'aveva letto come "ERRORE" — sbaglio sicuro, ma da correggere)
  out="$(ausearch -m SECCOMP -ts boot 2>&1)"; rc=$?
  if [ $rc -eq 0 ]; then grep -c 'type=SECCOMP' <<<"$out"
  elif grep -qx '<no matches>' <<<"$out"; then echo 0
  else echo "ERRORE: $out"; fi
}
PRIMA="$(conta_seccomp)"
# controllo positivo: un processo con uname() vietato DEVE generare un evento SECCOMP
systemd-run --quiet --wait --collect -p SystemCallFilter='~uname' /usr/bin/uname >/dev/null 2>&1
sleep 1
DOPO="$(conta_seccomp)"
case "$PRIMA$DOPO" in *ERRORE*) no "ausearch non funziona: prima='$PRIMA' dopo='$DOPO'";; esac
if [[ "$PRIMA" =~ ^[0-9]+$ && "$DOPO" =~ ^[0-9]+$ ]]; then
  if [ "$DOPO" -gt "$PRIMA" ]; then ok "controllo positivo: la syscall vietata è stata vista da auditd ($PRIMA → $DOPO): il contatore NON è cieco"
  else no "controllo positivo: nessun evento SECCOMP nuovo ($PRIMA → $DOPO): il controllo è CIECO"; fi
  echo "     eventi SECCOMP dall'avvio (compreso quello di prova): $DOPO"
  ausearch -m SECCOMP -ts boot -i 2>&1 | grep -oE 'comm=[^ ]+ .*syscall=[a-z_0-9]+' | sed -E 's/ exe=[^ ]+//' | sort | uniq -c | sed 's/^/     /'
fi

echo
if [ "$F" -eq 0 ]; then echo "RISULTATO: TUTTO OK"; exit 0; else echo "RISULTATO: $F test FALLITI"; exit 1; fi
