# krastserver-01 — homelab endurecido y verificable

**Español** · [English](README.en.md) · [Italiano](README.it.md)

Código y configuración reales de mi homelab: un servidor Linux expuesto a Internet **sin ningún puerto web abierto**, administrado como un entorno de producción. `server/` contiene archivos instalados y `scripts/` los procedimientos usados para llegar hasta ahí. No es todo: lo que ayudaría más a un atacante que a un lector se queda fuera. Los valores sensibles se han sustituido por marcadores (ver abajo).

Portfolio con el estado en vivo: **[nextkrasty.xyz/portfolio](https://nextkrasty.xyz/portfolio/)**

## Qué hace el servidor

| Área | Cómo |
|---|---|
| Servicios | Nextcloud (2FA obligatoria) sobre Apache + PHP-FPM, MariaDB y Redis, todo escuchando solo en localhost |
| Exposición | Solo a través de Cloudflare Tunnel (conexión saliente): ningún puerto web abierto en el router; WAF y límite de intentos en el login |
| Administración | VPN WireGuard en el router, SSH solo con claves y criptografía moderna, acceso de solo lectura con *forced command* |
| Cifrado | Disco con LUKS y desbloqueo remoto por SSH en el initramfs (Dropbear) |
| Detección | AIDE diario, rkhunter y verificación de paquetes semanales, auditd, Fail2Ban, alertas por Telegram |
| Copias | BorgBackup cifrado 3-2-1 (disco USB local + BorgBase). La copia externa es *append-only*: el servidor puede añadir, no borrar. Deduplicación medida del 95 %, prueba de restauración mensual automática |
| Aislamiento | Servicios con sandbox de systemd, exposición medida con `systemd-analyze security`: cloudflared y el bot de Telegram 9.6 → 1.4, PHP-FPM 9.6 → 2.8, Uptime Kuma 3.1 |

Resultados medidos: Lynis **82/100** (07/12/2026) · Mozilla Observatory **A+ (145/100)** (07/12/2026).

## Método

Ningún cambio se hace a mano en el servidor. Cada intervención es un script con:

1. **comprobaciones previas** (y sha256 de los archivos esperados, contra cambios entre comprobación y uso);
2. **copia de seguridad** con fecha y **script de vuelta atrás**;
3. **dry-run** por defecto;
4. **verificaciones** después del cambio, con **vuelta atrás automática** si algo falla;
5. para lo que puede dejarte fuera (SSH, PAM, túnel): un **interruptor** que deshace el cambio a los 10 minutos si no se confirma.

Todo se versiona en git con commits firmados, y un script compara los archivos del repositorio con los instalados (sha256) para detectar la deriva.

## Estructura

```
server/                 archivos INSTALADOS, en las mismas rutas que en el servidor
  etc/                  systemd, Apache, sshd, auditd, AIDE, MariaDB, cron...
  usr/local/bin|sbin/   scripts de copia, alertas, vigilante, bot...
  var/www/              portfolio (idéntico al que se sirve, salvo mi nombre en el archivo del CV)
scripts/<área>/         procedimientos de instalación y diagnóstico
  passi/                los procedimientos largos, paso a paso, en orden
krasdebi/               el PC de administración (también es superficie de ataque)
.githooks/pre-commit    rechaza commits que contengan algo parecido a un secreto
```

La mayoría de los archivos empieza con una cabecera en español, inglés e italiano; los comentarios del código están en italiano.

### Para empezar a leer

- [`scripts/borg-recupero/`](scripts/borg-recupero/) — simulé un ransomware contra mis copias: borrado, recuperación y hashes idénticos (en italiano)
- [`scripts/php-fpm/`](scripts/php-fpm/) — aislar PHP-FPM sin romper Nextcloud: un bloqueo real, una bisección y un segundo intento
- [`server/usr/local/bin/backup-completo.sh`](server/usr/local/bin/backup-completo.sh) — copia Borg con bloqueo compartido, enchufe inteligente y avisos
- [`server/etc/systemd/system/krasty-bot.service`](server/etc/systemd/system/krasty-bot.service) + [`50-krasty-bot.rules`](server/etc/polkit-1/rules.d/50-krasty-bot.rules) — bot sin privilegios: polkit le deja arrancar solo dos unidades
- [`server/usr/local/sbin/krasty-ro-shell`](server/usr/local/sbin/krasty-ro-shell) — acceso SSH de solo lectura con verbos fijos
- [`server/usr/local/sbin/aide-accept`](server/usr/local/sbin/aide-accept) — por qué la línea base de AIDE se aprueba a mano
- [`scripts/cloudflared/passi/`](scripts/cloudflared/passi/) — cómo endurecer el proceso más expuesto sin cortar el túnel
- [`scripts/bot/bot-token-rotate.sh`](scripts/bot/bot-token-rotate.sh) — rotación de un token sin que aparezca nunca en pantalla ni en `ps`

## Cómo está hecho

Este servidor es mi laboratorio: lo monté para aprender administración de sistemas y seguridad con algo real, que mi familia usa cada día. Yo elijo qué construir, en qué orden y qué riesgos aceptar, y respondo de lo que se ejecuta.

Trabajo con un asistente de IA (Claude Code) como con un compañero con más experiencia: escribe gran parte de los scripts y me explica el porqué. Las reglas las pongo yo:

- ningún cambio sin mi aprobación: leo la prueba en seco, lo lanzo yo como root y compruebo el resultado;
- el asistente no puede usar `sudo`, y lee el servidor sobre todo con una clave de solo lectura ([`krasty-ro-shell`](server/usr/local/sbin/krasty-ro-shell));
- los números se miden, y los errores se dejan escritos, también en los comentarios del código.

## Marcadores

Los valores que no deben ser públicos se sustituyen automáticamente al exportar este repositorio:

| Marcador | Qué era |
|---|---|
| `ADMIN_WORKSTATION_IP` | IP en la LAN del PC de administración |
| `DROPBEAR_LAN_IP` | IP en la LAN del initramfs |
| `BREAKGLASS_USER` | nombre de la cuenta de emergencia |
| `NC_USER`, `NC_GROUP`, `NC_TEST_USER` | usuarios y grupo de Nextcloud |
| `SSH_PORT`, `LAN_SUBNET`, `VPN_SUBNET`, `ROUTER_LAN_IP`, `SERVER_MAC` | puerto SSH y datos de la red |
| `OWNER_NAME` | mi nombre completo |
| `DISK_SERIAL` | número de serie del disco |
| `DISK_UUID_CRITICAL`, `DISK_UUID_FULL` | UUID de los discos de copia |
| `TUNNEL_ID` | identificador del túnel de Cloudflare |
| `RO_KEY_FINGERPRINT` | huella de la clave SSH de solo lectura |

Ningún secreto está en el código: tokens, contraseñas y claves se leen en tiempo de ejecución desde archivos de root, o llegan con `LoadCredential` de systemd. La exportación se bloquea si encuentra algo parecido a un secreto.

> Es mi servidor, no una plantilla: los scripts contienen rutas y supuestos de esta máquina. Úsalos para leer y comparar, no para ejecutarlos tal cual.
