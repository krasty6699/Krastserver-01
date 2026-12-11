#!/bin/bash
# ES: Llamado por PAM en cada apertura de sesión: si el usuario es la cuenta de emergencia, aviso por Telegram + syslog.
# ES: Módulo opcional y en segundo plano: si falla, el acceso funciona igual.
# EN: Called by PAM on every session opening: if the user is the emergency account, Telegram alert + syslog.
# EN: Optional module, runs in the background: if it fails, the login still works.
# IT: Chiamato da PAM a ogni apertura di sessione: se l'utente è l'account di emergenza, avviso Telegram + syslog.
# IT: Modulo opzionale e in background: se fallisce, l'accesso funziona comunque.
# ----------------------------------------------------------------------
# =====================================================================
# breakglass-alert (krastserver-01, 24/11/2026)
# Chiamato da PAM (pam_exec, profilo /usr/share/pam-configs/breakglass-alert) a ogni apertura
# di sessione. Se l'utente e' l'account di emergenza 'BREAKGLASS_USER' -> avviso Telegram + syslog.
# Modulo 'optional': se questo script fallisce, il login riesce comunque.
# Test:  PAM_TYPE=open_session PAM_USER=BREAKGLASS_USER PAM_SERVICE=test /usr/local/sbin/breakglass-alert.sh
# =====================================================================
[ "${PAM_TYPE:-}" = "open_session" ] || exit 0
[ "${PAM_USER:-}" = "BREAKGLASS_USER" ]   || exit 0

MSG="🚨 <b>CUENTA DE EMERGENCIA USADA</b> en krastserver-01
👤 usuario: ${PAM_USER}
🔧 servicio: ${PAM_SERVICE:-?}   tty: ${PAM_TTY:-?}
🌐 desde: ${PAM_RHOST:-local}   (usuario de origen: ${PAM_RUSER:-?})
🕒 $(date '+%Y-%m-%d %H:%M:%S')
Si NO has sido tú: alguien tiene la contraseña de BREAKGLASS_USER."

/usr/bin/logger -t breakglass -p auth.alert "sessione aperta per ${PAM_USER} servizio=${PAM_SERVICE:-?} tty=${PAM_TTY:-?} rhost=${PAM_RHOST:-locale} ruser=${PAM_RUSER:-?}"
# In background: il login non deve aspettare Telegram
( /usr/local/bin/notify-telegram.sh "$MSG" >/dev/null 2>&1 & )
exit 0
