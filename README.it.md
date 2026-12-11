# krastserver-01 — un homelab blindato e verificabile

[Español](README.md) · [English](README.en.md) · **Italiano**

Il codice e la configurazione veri del mio homelab: un server Linux esposto a Internet **senza nessuna porta web aperta**, gestito come un ambiente di produzione. `server/` contiene i file installati e `scripts/` le procedure usate per arrivarci. Non è tutto: ciò che aiuterebbe un attaccante più di un lettore resta fuori. I valori sensibili sono stati sostituiti da segnaposto (vedi sotto).

Portfolio con lo stato in tempo reale: **[nextkrasty.xyz/portfolio](https://nextkrasty.xyz/portfolio/)**

## Cosa fa il server

| Area | Come |
|---|---|
| Servizi | Nextcloud (2FA obbligatoria) su Apache + PHP-FPM, MariaDB e Redis, tutti in ascolto solo in locale |
| Esposizione | Solo tramite Cloudflare Tunnel (connessione in uscita): nessuna porta web aperta sul router; WAF e limite ai tentativi di login |
| Amministrazione | VPN WireGuard sul router, SSH solo con chiavi e crittografia moderna, accesso di sola lettura con *forced command* |
| Cifratura | Disco cifrato con LUKS e sblocco remoto via SSH nell'initramfs (Dropbear) |
| Rilevamento | AIDE giornaliero, rkhunter e verifica dei pacchetti settimanali, auditd, Fail2Ban, avvisi su Telegram |
| Backup | BorgBackup cifrato 3-2-1 (disco USB locale + BorgBase). La copia esterna è *append-only*: il server può aggiungere, non cancellare. Deduplicazione misurata del 95 %, test di ripristino mensile automatico |
| Isolamento | Servizi in sandbox systemd, esposizione misurata con `systemd-analyze security`: cloudflared e bot Telegram 9.6 → 1.4, PHP-FPM 9.6 → 2.8, Uptime Kuma 3.1 |

Risultati misurati: Lynis **82/100** (07/12/2026) · Mozilla Observatory **A+ (145/100)** (07/12/2026).

## Metodo

Sul server non si cambia niente a mano. Ogni intervento è uno script con:

1. **controlli preliminari** (anche lo sha256 dei file attesi, contro le modifiche tra controllo e uso);
2. **backup** con data e ora e **script di rollback**;
3. **dry-run** di default;
4. **verifiche** dopo la modifica, con **rollback automatico** se qualcosa fallisce;
5. per ciò che può chiudermi fuori (SSH, PAM, tunnel): un **interruttore** che annulla la modifica dopo 10 minuti se non viene confermata.

Tutto è versionato in git con commit firmati, e uno script confronta i file del repository con quelli installati (sha256) per scoprire la deriva.

## Struttura

```
server/                 file INSTALLATI, negli stessi percorsi del server
  etc/                  systemd, Apache, sshd, auditd, AIDE, MariaDB, cron...
  usr/local/bin|sbin/   script di backup, avvisi, watchdog, bot...
  var/www/              portfolio (identico a quello servito, tranne il mio nome nel file del CV)
scripts/<area>/         procedure di installazione e diagnosi
  passi/                le procedure lunghe, passo per passo, in ordine
krasdebi/               il PC di amministrazione (anche lui è superficie d'attacco)
.githooks/pre-commit    rifiuta i commit che contengono qualcosa che somiglia a un segreto
```

La maggior parte dei file inizia con un'intestazione in spagnolo, inglese e italiano; i commenti nel codice sono in italiano.

### Da dove cominciare a leggere

- [`scripts/borg-recupero/`](scripts/borg-recupero/) — ho simulato un ransomware contro i miei backup: cancellazione, recupero e hash identici
- [`scripts/php-fpm/`](scripts/php-fpm/) — isolare PHP-FPM senza rompere Nextcloud: un blocco vero, una bisezione e un secondo tentativo
- [`server/usr/local/bin/backup-completo.sh`](server/usr/local/bin/backup-completo.sh) — backup Borg con lock condiviso, presa smart e avvisi
- [`server/etc/systemd/system/krasty-bot.service`](server/etc/systemd/system/krasty-bot.service) + [`50-krasty-bot.rules`](server/etc/polkit-1/rules.d/50-krasty-bot.rules) — bot senza privilegi: polkit gli fa avviare solo due unità
- [`server/usr/local/sbin/krasty-ro-shell`](server/usr/local/sbin/krasty-ro-shell) — accesso SSH di sola lettura con verbi fissi
- [`server/usr/local/sbin/aide-accept`](server/usr/local/sbin/aide-accept) — perché la baseline di AIDE si approva a mano
- [`scripts/cloudflared/passi/`](scripts/cloudflared/passi/) — come blindare il processo più esposto senza far cadere il tunnel
- [`scripts/bot/bot-token-rotate.sh`](scripts/bot/bot-token-rotate.sh) — rotazione di un token senza che compaia mai a schermo né in `ps`

## Come è fatto

Questo server è il mio laboratorio: l'ho messo in piedi per imparare amministrazione di sistemi e sicurezza su qualcosa di vero, che la mia famiglia usa ogni giorno. Scelgo io cosa costruire, in che ordine e quali rischi accettare, e rispondo io di quello che ci gira.

Lavoro con un assistente IA (Claude Code) come con un collega più esperto: scrive gran parte degli script e mi spiega il perché. Le regole le metto io:

- nessuna modifica senza la mia approvazione: leggo la prova a vuoto, la lancio io da root e controllo il risultato;
- l'assistente non può usare `sudo`, e legge il server soprattutto con una chiave di sola lettura ([`krasty-ro-shell`](server/usr/local/sbin/krasty-ro-shell));
- i numeri si misurano, e gli errori restano scritti, anche nei commenti del codice.

## Segnaposto

I valori che non devono essere pubblici vengono sostituiti automaticamente quando si esporta questo repository:

| Segnaposto | Cosa era |
|---|---|
| `ADMIN_WORKSTATION_IP` | IP in LAN del PC di amministrazione |
| `DROPBEAR_LAN_IP` | IP in LAN dell'initramfs |
| `BREAKGLASS_USER` | nome dell'account di emergenza |
| `NC_USER`, `NC_GROUP`, `NC_TEST_USER` | utenti e gruppo di Nextcloud |
| `SSH_PORT`, `LAN_SUBNET`, `VPN_SUBNET`, `ROUTER_LAN_IP`, `SERVER_MAC` | porta SSH e dati della rete |
| `OWNER_NAME` | il mio nome completo |
| `DISK_SERIAL` | numero di serie del disco |
| `DISK_UUID_CRITICAL`, `DISK_UUID_FULL` | UUID dei dischi di backup |
| `TUNNEL_ID` | identificativo del tunnel Cloudflare |
| `RO_KEY_FINGERPRINT` | impronta della chiave SSH di sola lettura |

Nel codice non c'è nessun segreto: token, password e chiavi si leggono a runtime da file di root, oppure arrivano con `LoadCredential` di systemd. L'esportazione si blocca se trova qualcosa che somiglia a un segreto.

> È il mio server, non un modello: gli script contengono percorsi e presupposti di questa macchina. Usali per leggere e confrontare, non per eseguirli così come sono.
