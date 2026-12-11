#!/bin/bash
# ES: Compara por sha256 los archivos de server/ del repositorio con los instalados en el servidor, usando solo el acceso de solo lectura.
# ES: Detecta la deriva: archivo cambiado en el servidor o copia vieja en el repositorio.
# EN: Compares by sha256 the files in the repository's server/ with those installed on the server, using only the read-only access.
# EN: Detects drift: a file changed on the server or an outdated copy in the repository.
# IT: Confronta via sha256 i file in server/ del repository con quelli installati sul server, usando solo l'accesso di sola lettura.
# IT: Rileva la deriva: file cambiato sul server o copia vecchia nel repository.
# ----------------------------------------------------------------------
# verifica-allineamento.sh — confronta i file in server/ del repo con quelli INSTALLATI sul server.
# Solo lettura: usa "kro sha256" (utente krasty-ro, forced command). Da lanciare a inizio sessione.
# Uso: bash scripts/git/verifica-allineamento.sh
# Esito: "=" allineato, "≠" diverso (aggiornare la copia o capire chi ha cambiato il server),
#        "?" non verificabile con kro (file leggibile solo da root, oppure symlink).
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
command -v kro >/dev/null || { echo "kro non trovato (~/.local/bin/kro)"; exit 1; }

# server/crontab/ contiene l'output di "crontab -l", non file con un percorso reale: escluso
mapfile -t F < <(cd server && find . -type f ! -path './crontab/*' | sed 's|^\./|/|' | sort)
ok=0; dif=0; nv=0
for ((i = 0; i < ${#F[@]}; i += 10)); do          # kro accetta al massimo 10 file per chiamata
  batch=("${F[@]:i:10}")
  out=$(kro sha256 "${batch[@]}" 2>&1)
  for f in "${batch[@]}"; do
    loc=$(sha256sum "server$f" | cut -d' ' -f1)
    rem=$(printf '%s\n' "$out" | awk -v f="$f" '$2 == f {print $1}')
    # Se UN file del gruppo è in una cartella non attraversabile, kro rifiuta tutta la chiamata:
    # secondo tentativo file per file, così un solo file "chiuso" non nasconde gli altri 9
    [ -z "$rem" ] && rem=$(kro sha256 "$f" 2>/dev/null | awk -v f="$f" '$2 == f {print $1}')
    if   [ -z "$rem" ];        then echo "  ?  $f"; nv=$((nv + 1))
    elif [ "$rem" = "$loc" ];  then ok=$((ok + 1))
    else                            echo "  ≠  $f   (repo ${loc:0:12}  server ${rem:0:12})"; dif=$((dif + 1))
    fi
  done
done
echo "server/: ${#F[@]} file  |  allineati $ok  |  DIVERSI $dif  |  non verificabili $nv"
# 06/12: anche le copie in scripts/ che devono essere identiche a server/ (se il controllo c'è)
copie=0; if [ -f scripts/git/verifica-copie.sh ]; then bash scripts/git/verifica-copie.sh; copie=$?; fi
[ "$dif" -eq 0 ] && [ "$copie" -eq 0 ]
