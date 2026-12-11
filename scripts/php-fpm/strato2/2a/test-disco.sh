#!/bin/bash
# ============================================================
# test-disco.sh (07/12/2026) — completa test-uso-vero.sh per lo strato 2a: un file da 3 MB e l'anteprima di
# un'immagine, cioè le operazioni di Nextcloud che possono usare i file TEMPORANEI di PHP. Utente NC_TEST_USER.
# Uso (sudo -i): bash test-disco.sh [--positivo]
#   --positivo = UNA sola richiesta con la password sbagliata → deve FALLIRE. Una sola apposta: ogni login
#   fallito rallenta i successivi (throttler di Nextcloud) e i test veri andrebbero in timeout.
# Credenziali come in test-uso-vero.sh: /root/.nc-NC_TEST_USER, passate a curl via stdin (-K -).
# ============================================================
set -uo pipefail
export LC_ALL=C
CRED="${TD_CRED:-/root/.nc-NC_TEST_USER}"; BASE="${TD_BASE:-http://127.0.0.1:8080}"; H='Host: nextkrasty.xyz'
DAV="$BASE/remote.php/dav/files/NC_TEST_USER"; MODO="${1:-normale}"; F=0
ok() { echo "  [OK]  $*"; }
no() { echo "  [FALLITO] $*"; F=$((F+1)); }
[ -r "$CRED" ] || { echo "manca $CRED"; exit 1; }
cred() { if [ "$MODO" = --positivo ]; then printf 'user = "NC_TEST_USER:password-sbagliata-di-proposito"\n'; else cat "$CRED"; fi; }
# req FILE_CORPO METODO URL [opzioni curl] → stampa il codice HTTP
req() { local out="$1" m="$2" u="$3"; shift 3
        cred | curl -sS -K - -o "$out" -w '%{http_code}' -X "$m" -H "$H" -H 'OCS-APIRequest: true' --max-time 60 "$@" "$u" || echo ERRORE; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
N="prova-disco-$(date +%s)"

if [ "$MODO" = --positivo ]; then
    c="$(req "$T/o" PROPFIND "$DAV/" -H 'Depth: 0')"
    [ "$c" = 207 ] && { echo "RISULTATO: TUTTO OK"; exit 0; }
    echo "RISULTATO: 1 test FALLITI (PROPFIND → $c)"; exit 1
fi

head -c 3145728 /dev/urandom > "$T/su.bin"
c="$(req "$T/o" PUT "$DAV/$N.bin" --data-binary @"$T/su.bin")"
[ "$c" = 201 ] && ok "upload di 3 MB → 201" || no "upload di 3 MB → $c"
c="$(req "$T/giu.bin" GET "$DAV/$N.bin")"
if [ "$c" = 200 ] && cmp -s "$T/su.bin" "$T/giu.bin"; then ok "download di 3 MB → 200, identico"; else no "download di 3 MB → $c, o contenuto diverso"; fi

# PNG 400x300 con una sfumatura, creato qui (nessun file esterno)
python3 - "$T/su.png" <<'P'
import struct, sys, zlib
w, h = 400, 300
raw = b"".join(b"\0" + bytes(v for x in range(w) for v in (x*255//w, y*255//h, 128)) for y in range(h))
k = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + k(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + k(b"IDAT", zlib.compress(raw)) + k(b"IEND", b""))
P
c="$(req "$T/o" PUT "$DAV/$N.png" --data-binary @"$T/su.png")"
[ "$c" = 201 ] && ok "upload di un'immagine → 201" || no "upload di un'immagine → $c"
c="$(req "$T/ante" GET "$BASE/index.php/core/preview.png?file=%2F$N.png&x=64&y=64&forceIcon=0")"
M="$(head -c 4 "$T/ante" | od -An -tx1 | tr -d ' \n')"
case "$c-$M" in
    200-89504e47|200-ffd8ff*|200-52494646) ok "anteprima generata → 200, è un'immagine ($(stat -c %s "$T/ante") byte)" ;;
    *) no "anteprima → $c (primi byte: $M)" ;;
esac
for e in bin png; do
    c="$(req "$T/o" DELETE "$DAV/$N.$e" -H 'X-NC-Skip-Trashbin: true')"
    [ "$c" = 204 ] && ok "cancellazione .$e → 204" || no "cancellazione .$e → $c"
done
if [ "$F" -eq 0 ]; then echo "RISULTATO: TUTTO OK"; exit 0; else echo "RISULTATO: $F test FALLITI"; exit 1; fi
