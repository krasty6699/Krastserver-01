#!/usr/bin/env python3
# ES: Bot de Telegram del servidor: /stato (sistema, servicios, últimas copias), /backup y /backup completo.
# ES: Usuario sin privilegios; las acciones privilegiadas son unidades systemd fijas autorizadas por polkit; el token nunca llega a los logs.
# EN: The server's Telegram bot: /stato (system, services, last backups), /backup and /backup completo.
# EN: Unprivileged user; privileged actions are fixed systemd units authorized by polkit; the token never reaches the logs.
# IT: Bot Telegram del server: /stato (sistema, servizi, ultimi backup), /backup e /backup completo.
# IT: Utente non privilegiato; le azioni privilegiate sono unità systemd fisse autorizzate da polkit; il token non finisce mai nei log.
# ----------------------------------------------------------------------
# =====================================================================
# krasty-bot v2 - Bot Telegram di krastserver-01 (23/11/2026)
#
# Principi:
#  - gira come utente NON privilegiato `krasty-bot` (niente root, niente sudo)
#  - conosce SOLO token Telegram e chat_id (da systemd LoadCredential=)
#  - le azioni privilegiate sono unit systemd predefinite, autorizzate da polkit
#  - tutto cio' che arriva da fuori (testo, log) viene trattato come non fidato
#
# Comandi: /stato  /backup  /backup completo  /help
# Test senza Telegram:  python3 krasty-bot.py --selftest
# =====================================================================
import html
import os
import subprocess
import sys
import time
from datetime import datetime, timezone

import requests

# ---------------------------------------------------------------------
# Configurazione (niente segreti qui dentro)
# ---------------------------------------------------------------------
SYSTEMCTL = "/usr/bin/systemctl"
BACKUP_UNITS = {
    "critico": "krasty-backup-critico.service",
    "completo": "krasty-backup-completo.service",
}
BACKUP_LOGS = {
    "critico": "/var/log/borg-critico.log",
    "completo": "/var/log/borg-completo.log",
}
NOMBRE = {"critico": "crítico", "completo": "completo"}   # solo per i messaggi; le chiavi restano interne
SERVICES = ["apache2", "php8.5-fpm", "mariadb", "redis-server", "cloudflared",
            "uptime-kuma", "fail2ban", "smartmontools", "ssh", "cron"]
MAX_MSG_AGE = 300        # s: comandi piu' vecchi vengono ignorati (es. dopo un riavvio)
BACKUP_COOLDOWN = 300    # s: tra due /backup accettati
TG_MAX = 4000            # Telegram accetta max 4096 caratteri per messaggio


def log(msg):
    """stdout -> journal (journalctl -u krasty-bot). flush: niente buffering."""
    print(msg, flush=True)


# ---------------------------------------------------------------------
# Segreti: SOLO dalla directory credenziali creata da systemd
# ---------------------------------------------------------------------
def load_credentials():
    cred_dir = os.environ.get("CREDENTIALS_DIRECTORY")
    if not cred_dir:
        sys.exit("ERRORE: CREDENTIALS_DIRECTORY assente (avviare tramite systemd con LoadCredential=)")
    conf = {}
    with open(os.path.join(cred_dir, "bot.env"), encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            conf[k.strip()] = v.strip().strip('"').strip("'")
    token, chat = conf.get("TELEGRAM_BOT_TOKEN"), conf.get("TELEGRAM_CHAT_ID")
    if not token or not chat:
        sys.exit("ERRORE: TELEGRAM_BOT_TOKEN o TELEGRAM_CHAT_ID mancanti in bot.env")
    return token, chat


# Valorizzati in main(); globali per semplicita'
BOT_TOKEN = ""
OWNER_CHAT = ""
API = ""


def redact(text):
    """Il token sta nell'URL delle API: qualsiasi errore di `requests` lo
    includerebbe nel messaggio, e quindi nel journal (leggibile dal gruppo adm).
    Lo togliamo SEMPRE prima di loggare."""
    text = str(text)
    return text.replace(BOT_TOKEN, "<TOKEN>") if BOT_TOKEN else text


# ---------------------------------------------------------------------
# Telegram
# ---------------------------------------------------------------------
def send(text, chat=None):
    """Invia un messaggio HTML. Chi chiama deve aver gia' fatto escape dei dati."""
    if len(text) > TG_MAX:
        text = text[:TG_MAX] + "\n…(truncado)"
    try:
        r = requests.post(f"{API}/sendMessage", timeout=15, data={
            "chat_id": chat or OWNER_CHAT, "text": text,
            "parse_mode": "HTML", "disable_web_page_preview": "true"})
        if not r.ok:
            log(f"send: HTTP {r.status_code} {redact(r.text[:200])}")
    except requests.RequestException as e:
        log(f"send: errore rete {redact(e)}")


# ---------------------------------------------------------------------
# /stato : tutto leggibile senza privilegi e senza dischi accesi
# ---------------------------------------------------------------------
def last_backup_event(kind):
    """Legge la coda del log e trova l'ultimo evento: start / OK / FALLITO."""
    path = BACKUP_LOGS[kind]
    try:
        with open(path, "rb") as f:
            f.seek(0, os.SEEK_END)
            f.seek(max(0, f.tell() - 256 * 1024))   # ultimi 256 KB bastano
            lines = f.read().decode("utf-8", "replace").splitlines()
    except OSError as e:
        return f"❓ log no legible ({e.strerror})"

    label = kind.capitalize()
    for line in reversed(lines):
        if not line.startswith("["):
            continue
        ts_txt, _, rest = line[1:].partition("] ")
        try:
            ts = datetime.strptime(ts_txt, "%a %d %b %H:%M:%S %Z %Y").replace(tzinfo=timezone.utc)
        except ValueError:
            continue
        when = ts.strftime("%d/%m %H:%M")
        age_h = (datetime.now(timezone.utc) - ts).total_seconds() / 3600
        if rest.startswith(f"{label} OK"):
            size = rest.split("-", 1)[-1].strip()
            return f"✅ {when} OK ({html.escape(size)})"
        if rest.startswith("FALLITO:"):
            return f"❌ {when} FALLIDO: {html.escape(rest[8:].strip()[:150])}"
        if rest.startswith(f"{label} start"):
            if age_h < 2:
                return f"⏳ {when} iniciado, en curso"
            return f"⚠️ {when} iniciado pero INTERRUMPIDO sin resultado"
        # altre righe con timestamp (mount, lock...) -> continuo a risalire
    return "❓ ningún evento encontrado en el log"


def unit_state(unit):
    r = subprocess.run([SYSTEMCTL, "show", unit, "-p", "ActiveState", "--value"],
                       capture_output=True, text=True, timeout=10)
    return r.stdout.strip() or "desconocido"


def services_state():
    r = subprocess.run([SYSTEMCTL, "is-active", *SERVICES],
                       capture_output=True, text=True, timeout=10)
    states = r.stdout.split()
    down = [f"{s} ({st})" for s, st in zip(SERVICES, states) if st != "active"]
    if len(states) != len(SERVICES):
        return "❓ respuesta inesperada de systemctl"
    return "✅ todos activos" if not down else "❌ " + html.escape(", ".join(down))


def system_info():
    st = os.statvfs("/")
    tot, free = st.f_blocks * st.f_frsize, st.f_bavail * st.f_frsize
    used_pct = 100 * (tot - free) / tot
    with open("/proc/uptime") as f:
        up = float(f.read().split()[0])
    load1 = os.getloadavg()[0]
    mem = {}
    with open("/proc/meminfo") as f:
        for line in f:
            k, v = line.split(":", 1)
            mem[k] = int(v.split()[0])
    mem_pct = 100 * (1 - mem["MemAvailable"] / mem["MemTotal"])
    temp = "n/d"
    try:
        for z in sorted(os.listdir("/sys/class/thermal")):
            p = f"/sys/class/thermal/{z}"
            if z.startswith("thermal_zone") and open(f"{p}/type").read().strip() == "x86_pkg_temp":
                temp = f"{int(open(f'{p}/temp').read()) / 1000:.0f}°C"
    except OSError:
        pass
    return (f"💽 Disco /: {used_pct:.0f}% usado ({free / 2**30:.0f} GiB libres)\n"
            f"🧠 RAM: {mem_pct:.0f}%   ⚙️ load: {load1:.2f}   🌡️ CPU: {temp}\n"
            f"⏱️ uptime: {int(up // 86400)}d {int(up % 86400 // 3600)}h")


def build_status():
    parts = ["🖥️ <b>krastserver-01</b>", system_info(), "",
             f"🔧 Servicios: {services_state()}", "", "📦 <b>Últimos backups</b>"]
    for kind, unit in BACKUP_UNITS.items():
        running = " — 🔄 en ejecución ahora" if unit_state(unit) == "activating" else ""
        parts.append(f"• {NOMBRE[kind]}: {last_backup_event(kind)}{running}")
    return "\n".join(parts)


# ---------------------------------------------------------------------
# /backup : chiede a systemd di avviare una unit predefinita
# ---------------------------------------------------------------------
_last_backup_request = 0.0


def start_backup(kind):
    global _last_backup_request
    unit = BACKUP_UNITS[kind]
    if unit_state(unit) == "activating":
        return f"⏳ El backup {NOMBRE[kind]} ya está en ejecución."
    wait = BACKUP_COOLDOWN - (time.monotonic() - _last_backup_request)
    if _last_backup_request and wait > 0:
        return f"🕒 Espera {int(wait)} s más antes de otro /backup."
    # --no-ask-password: se polkit dicesse no, fallisce subito invece di chiedere password
    # --no-block: accoda il job e torna subito (il backup dura minuti)
    r = subprocess.run([SYSTEMCTL, "--no-ask-password", "start", "--no-block", unit],
                       capture_output=True, text=True, timeout=20)
    if r.returncode != 0:
        log(f"start {unit} fallito rc={r.returncode}: {r.stderr.strip()[:300]}")
        return f"❌ No se ha podido iniciar: {html.escape(r.stderr.strip()[:200])}"
    _last_backup_request = time.monotonic()
    log(f"backup {kind} avviato su richiesta")
    return (f"🚀 Backup <b>{NOMBRE[kind]}</b> iniciado.\n"
            "Si hay otro backup en curso, espera su turno (lock).\n"
            "El resultado llegará con el aviso habitual.")


HELP = ("🤖 <b>Krasty Bot</b> — krastserver-01\n\n"
        "/stato — sistema, servicios, resultado de los últimos backups\n"
        "/backup — inicia el backup crítico\n"
        "/backup completo — inicia el backup completo")


# ---------------------------------------------------------------------
# Gestione messaggi
# ---------------------------------------------------------------------
_strangers_notified = set()


def handle(msg):
    chat_id = str(msg.get("chat", {}).get("id", ""))
    text = (msg.get("text") or "").strip()

    # 1) Sconosciuti: NESSUNA risposta (non confermiamo nemmeno che il bot esiste).
    #    Avviso il proprietario una sola volta per chat_id.
    if chat_id != OWNER_CHAT:
        log(f"messaggio ignorato da chat sconosciuta {chat_id}")
        if chat_id not in _strangers_notified and len(_strangers_notified) < 50:
            _strangers_notified.add(chat_id)
            who = msg.get("from", {})
            send("👀 El bot ha recibido un mensaje de un chat desconocido "
                 f"(id <code>{html.escape(chat_id)}</code>, "
                 f"usuario @{html.escape(str(who.get('username', '?')))}). Ignorado.")
        return

    # 2) Comandi vecchi (es. accodati mentre il bot era spento): ignorati
    age = time.time() - msg.get("date", 0)
    if age > MAX_MSG_AGE:
        log(f"comando vecchio di {int(age)} s ignorato: {text[:40]!r}")
        send(f"⌛ Ignorado un comando de hace {int(age // 60)} min: "
             f"<code>{html.escape(text[:40])}</code>. Vuelve a enviarlo si todavía hace falta.")
        return

    # 3) Comandi: confronto ESATTO, niente argomenti liberi
    cmd = text.split("@", 1)[0].lower() if text.startswith("/") else text.lower()
    cmd = " ".join(cmd.split())       # normalizza spazi multipli
    if cmd in ("/start", "/help"):
        send(HELP)
    elif cmd == "/stato":
        send(build_status())
    elif cmd == "/backup":
        send(start_backup("critico"))
    elif cmd == "/backup completo":
        send(start_backup("completo"))
    else:
        send("❓ Comando no reconocido. /help para ver la lista.")


def poll():
    offset = 0
    backoff = 5
    log("krasty-bot v2 avviato")
    while True:
        try:
            r = requests.get(f"{API}/getUpdates", timeout=60, params={
                "offset": offset, "timeout": 50, "allowed_updates": '["message"]'})
            data = r.json()
            if not data.get("ok"):
                # 409 = un altro processo sta facendo polling con lo stesso token
                log(f"getUpdates non ok: {redact(data.get('description', ''))[:200]}")
                time.sleep(backoff)
                backoff = min(backoff * 2, 300)
                continue
            backoff = 5
            for upd in data.get("result", []):
                offset = upd["update_id"] + 1     # conferma: non lo riceveremo piu'
                if "message" in upd:
                    try:
                        handle(upd["message"])
                    except Exception as e:      # un comando rotto non deve fermare il bot
                        log(f"errore gestendo un messaggio: {redact(e)}")
                        send("⚠️ Error interno, ver el journal.")
        except (requests.RequestException, ValueError) as e:
            log(f"polling: {redact(e)}")
            time.sleep(backoff)
            backoff = min(backoff * 2, 300)


def main():
    global BOT_TOKEN, OWNER_CHAT, API
    if "--selftest" in sys.argv:
        # Nessun segreto e nessuna rete: stampa solo cosa risponderebbe /stato
        print(build_status())
        return
    BOT_TOKEN, OWNER_CHAT = load_credentials()
    API = f"https://api.telegram.org/bot{BOT_TOKEN}"
    poll()


if __name__ == "__main__":
    main()
