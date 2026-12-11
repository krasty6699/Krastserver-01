#!/bin/bash
# collaudo-locale.sh — prova spegni-servizi.sh con systemctl/ss/busctl/upower FINTI (valori veri del 07/12).
# Uso: bash collaudo-locale.sh CARTELLA_DI_LAVORO   (viene ricreata)
D="$1"; SC="$(cd "$(dirname "$0")" && pwd)/spegni-servizi.sh"; ok=0; ko=0
nuovo() { rm -rf "$D"; mkdir -p "$D/bin" "$D/s" "$D/out" "$D/etc/graphical.target.wants" "$D/etc/sockets.target.wants" "$D/etc/sysinit.target.wants"
  ln -s /x "$D/etc/graphical.target.wants/udisks2.service"; ln -s /x "$D/etc/sockets.target.wants/iscsid.socket"; ln -s /x "$D/etc/sysinit.target.wants/open-iscsi.service"; ln -s /x "$D/etc/iscsi.service"
  for u in iscsid.socket:enabled:active open-iscsi.service:enabled:inactive udisks2.service:enabled:active iscsid.service:disabled:inactive upower.service:enabled:active; do IFS=: read -r n e a <<<"$u"; echo $e > "$D/s/$n.e"; echo $a > "$D/s/$n.a"; done
  echo graphical.target > "$D/s/default"; : > "$D/s/falliti"; : > "$D/lock"
  cat > "$D/bin/systemctl" <<'E'
#!/bin/bash
S="$T/s"; c="$1"; shift; now=0; U=(); for x in "$@"; do case "$x" in --now) now=1;; -*) ;; *) U+=("$x");; esac; done
case "$c" in
 is-enabled) e=$(cat "$S/$U.e"); echo "$e"; [ "$e" = enabled ];;
 is-active) a=$(cat "$S/$U.a"); echo "$a"; [ "$a" = active ];;
 get-default) cat "$S/default";;
 list-dependencies) echo "$U"; [ "$U" = graphical.target ] && echo "  upower.service"; echo "  cron.service";;
 list-units) cat "$S/falliti";;
 disable) for u in "${U[@]}"; do echo disabled > "$S/$u.e"; [ $now = 1 ] && echo inactive > "$S/$u.a"; echo "Removed $u"; done;;
 mask) [ "${G:-}" = mask-fallisce ] && exit 1; for u in "${U[@]}"; do echo masked > "$S/$u.e"; echo inactive > "$S/$u.a"; done; [ "${G:-}" = upower-cade ] && echo inactive > "$S/upower.service.a"; [ "${G:-}" = unita-fallita ] && echo "x.service loaded failed failed" > "$S/falliti"; true;;
 unmask|enable) for u in "${U[@]}"; do echo enabled > "$S/$u.e"; done;;
 start) for u in "${U[@]}"; do echo active > "$S/$u.a"; done;;
esac
E
  cat > "$D/bin/ss" <<'E'
#!/bin/bash
{ [ "$(cat "$T/s/iscsid.socket.a")" = active ] || [ "${G:-}" = socket-resta ]; } && echo "u_str LISTEN 0 4096 @ISCSIADM_ABSTRACT_NAMESPACE 16523 * 0"; echo "u_str LISTEN 0 1 /run/x 1 * 0"
E
  # D-Bus vero: se il servizio è fermo ma non masked, la chiamata lo RIAVVIA
  cat > "$D/bin/busctl" <<'E'
#!/bin/bash
e=$(cat "$T/s/udisks2.service.e"); [ "${G:-}" = dbus-riaccende ] && e=enabled
[ "$e" = masked ] && exit 1; echo active > "$T/s/udisks2.service.a"
E
  printf '#!/bin/bash\necho "  critical-action: ${CA:-PowerOff}"\n' > "$D/bin/upower"; chmod +x "$D"/bin/*; }
lancia() { env T="$D" PATH="$D/bin:$PATH" PS_TEST=1 PS_OUT="$D/out" PS_ETC="$D/etc" PS_LOCK="$D/lock" PS_ISCSI="$D/iscsi" "${@:2}" bash "$SC" "$1" > "$D/log" 2>&1; rc=$?; }
stato() { cat "$D"/s/{iscsid.socket,open-iscsi.service,udisks2.service}.e "$D"/s/{iscsid.socket,udisks2.service}.a | paste -sd' '; }
chk() { if [ "$2" = "$3" ]; then ok=$((ok+1)); else ko=$((ko+1)); echo "FALLITO $1: avuto [$2] atteso [$3]"; tail -8 "$D/log"; fi; }
PRIMA="enabled enabled enabled active active"; DOPO="disabled disabled masked inactive inactive"
nuovo; lancia prova;   chk "prova rc" $rc 0; chk "prova non cambia niente" "$(stato)" "$PRIMA"; chk "prova senza file" "$(ls "$D/out" | wc -l)" 0
nuovo; lancia applica; chk "applica rc" $rc 0; chk "applica: stato finale" "$(stato)" "$DOPO"; chk "target invariato" "$(cat "$D/s/default")" graphical.target
chk "backup con 4 link" "$(tar tzf "$D"/out/*.tar.gz | wc -l)" 4
env T="$D" PATH="$D/bin:$PATH" bash "$D"/out/*rollback*.sh > "$D/log" 2>&1; chk "rollback a mano" "$(stato)" "$PRIMA"
for g in mask-fallisce socket-resta dbus-riaccende upower-cade unita-fallita; do nuovo; lancia applica G=$g; chk "$g: rc" $rc 1; chk "$g: rollback automatico" "$(stato)" "$PRIMA"; chk "$g: lo dice" "$(grep -c 'ROLLBACK AUTOMATICO' "$D/log")" 1; done
# fermate PRIMA di toccare qualcosa
nuovo; echo multi-user.target > "$D/s/default"; lancia applica; chk "UPower non avviato dal target: stop" "$rc $(stato)" "1 $PRIMA"
nuovo; lancia applica CA=HybridSleep; chk "critical-action sbagliata: stop" "$rc $(stato)" "1 $PRIMA"
nuovo; mkdir -p "$D/iscsi/session1"; lancia applica; chk "sessione iSCSI attiva: stop" "$rc $(stato)" "1 $PRIMA"
nuovo; exec 8>"$D/lock"; flock 8; lancia applica; chk "backup in corso: stop" "$rc $(stato)" "1 $PRIMA"; exec 8>&-
nuovo; lancia applica; lancia applica; chk "seconda volta: si ferma" "$rc $(stato)" "1 $DOPO"
echo "passati $ok, falliti $ko"; [ $ko -eq 0 ]
