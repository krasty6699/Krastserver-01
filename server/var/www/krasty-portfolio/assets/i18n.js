/* ============================================================
   i18n.js — traduzioni IT/EN/ES del portfolio
   - I testi SPAGNOLI stanno nell'HTML (lingua predefinita dal 24/11 sera: il pubblico è in Spagna).
   - Ogni elemento traducibile ha una chiave UNICA:
       data-i18n="chiave"     → textContent
       data-i18n-ph="chiave"  → placeholder
   - All'avvio lo spagnolo viene memorizzato dal DOM, quindi qui servono
     EN e IT completi (+ per ES solo le stringhe dinamiche).
   - Mai innerHTML: solo textContent (niente XSS anche se un testo
     contenesse caratteri HTML).
   ============================================================ */
(function () {
  'use strict';

  const DICT = {
    it: {
      'b.pr2.h': "Solo TLS moderno",
      'b.pr2.p': "TLS 1.2 e 1.3; le versioni 1.0 e 1.1 vengono rifiutate.",
      'b.pr3.h': "L'IP di casa non compare",
      'b.pr3.p': "Il dominio risolve solo verso indirizzi di Cloudflare: il server li raggiunge in uscita con un tunnel e non ha nessuna porta web aperta sul router.",
      'b.pr4.h': "Protetto dalla falsificazione via email",
      'b.pr4.p': "Il dominio non spedisce posta e lo dichiara: SPF con -all e DMARC con p=reject, quindi i server che applicano DMARC rifiutano i messaggi falsi a suo nome.",
      'b.pr5.h': "Contatto di sicurezza e stato dal vivo",
      'b.pr5.p': "Un security.txt standard (RFC 9116) per segnalare vulnerabilità, e il JSON che alimenta lo stato qui sopra, generato ogni minuto.",
      'b.nav.cases': 'Casi reali',
      'b.nav.method': 'Metodo',
      'b.nav.proof': 'Prove',
      'b.nav.contact': 'Contatti',
      'b.hero.h1': 'Gestisco un server reale esposto a Internet e documento ogni modifica con delle prove.',
      'b.hero.p': "Professionista del turismo in riconversione verso la sicurezza informatica, alla ricerca di un primo ruolo in un SOC o nell'amministrazione di sistemi. Imparo facendo: ogni modifica al mio server è pianificata, testata, reversibile e documentata.",
      'b.status.title': 'Stato del server, adesso',
      'b.cases.title': 'Casi reali',
      'b.cases.intro': 'Problemi trovati nel mio stesso server: come li ho scoperti e come ho verificato la correzione.',
      'b.c1.h': "Blackout: 4 h 20 min con il server a batteria",
      'b.c1.p': "È saltata la corrente in casa, router compreso. Il server, un portatile, è rimasto in piedi con la sua batteria, e ricostruendo l'accaduto dai log sono emersi due difetti: lo spegnimento automatico era al 2 % invece che al 10 %, e il servizio che sorveglia la batteria partiva solo un'ora dopo l'avvio.",
      'b.c1.v': "Prova: cronologia rifatta minuto per minuto dai log (link caduto alle 19:00, tunnel tornato da solo alle 23:24, nessun servizio riavviato); spegnimento pulito al 10 % e avvisi Telegram in coda, provati con 6 simulazioni prima di installarli.",
      'b.c2.h': "55 GB di backup non cifrati, dimenticati su un disco",
      'b.c2.p': "Controllando i dischi di backup è saltato fuori un vecchio repository, di prima della cifratura: una copia completa dei dati del cloud di famiglia, leggibile da chiunque si portasse via il disco.",
      'b.c2.v': "Prova: il repository cifrato attuale, verificato integro prima e dopo aver cancellato quello vecchio; il disco è passato da 142 a 87 GB usati.",
      'b.c3.h': "Un hardening che esisteva solo sulla carta",
      'b.c3.p': "Due protezioni del kernel erano scritte nella configurazione, ma a ogni avvio altri due servizi (il firewall e il gestore dei rapporti di crash) le disattivavano di nuovo. Nessuno strumento lo segnalava: l'ho trovato leggendo il valore effettivo, non il file.",
      'b.c3.v': "Prova: corretto alla fonte e verificato dopo un riavvio vero: log_martians=1 e suid_dumpable=0.",
      'b.c4.h': 'Un vecchio pannello esposto a Internet',
      'b.c4.p': "Una pagina di prova pubblicava dati interni, tra cui l'IP di casa. Trovato durante un audit esterno.",
      'b.c4.v': 'Prova: chiuso lo stesso giorno (403 da fuori); più tardi è stata tolta anche la sua configurazione dimenticata.',
      'b.method.title': 'Come lavoro',
      'b.m1': 'Controllo prima di toccare: il file è quello che mi aspetto (sha256) e niente è in esecuzione.',
      'b.m2': 'Backup con data e ora, e uno script per tornare indietro già pronto.',
      'b.m3': 'Prova a secco: lo script mostra cosa farebbe, senza farlo.',
      'b.m4': 'Applico e verifico con delle misure; se qualcosa fallisce, torna indietro da solo.',
      'b.m5': 'Documento e versiono in Git, con commit firmati.',
      'b.method.note': 'E quando un controllo dice che va tutto bene, verifico che sappia vedere un errore vero.',
      'b.proof.title': 'Prove che puoi verificare tu',
      'b.stack.title': 'Cosa uso',
      'b.cv': 'Scarica il CV (PDF)',
      "nav.skip": "Vai al contenuto",
      "nav.proof": "Verificabile",
      "nav.arch": "Architettura",
      "nav.stack": "Stack",
      "nav.contact": "Contatti",
      "hero.sub": "Homelab self-hosted dal 21/09/2026 · infrastruttura hardened e verificabile · focus cybersecurity",
      "hero.avail": "Disponibile per posizioni Junior SOC / Sysadmin",
      "hero.cta1": "Contattami",
      "hero.cta2": "Verifica le prove ↓",
      "hero.cv": "Scarica il CV",
      "cv.href": "/portfolio/assets/cv/cv-it.pdf",
      "cv.dl": "OWNER_NAME-CV-IT.pdf",
      "badge.backup": "Backup cifrati 3-2-1",
      "badge.2fa": "2FA obbligatoria",
      "badge.ports": "Nessuna porta web aperta",
      "status.title": "Stato del server (live)",
      "status.backup": "Ultimo backup",
      "status.bans": "IP bannati (Fail2Ban)",
      "status.note": "Dati generati ogni minuto da uno script sul server: nessun IP, porta o versione.",
      "about.title": "Chi sono",
      "about.p1": "Sysadmin autodidatta in transizione verso la cybersecurity. Imparo facendo: un server vero, esposto su Internet, che amministro, metto in sicurezza e controllo ogni giorno.",
      "about.p2": "Ogni modifica segue lo stesso metodo: controlli preliminari, backup con timestamp, dry-run, rollback pronto e verifica finale misurata. Tutto è documentato e versionato su Git.",
      "proof.title": "Verificabile",
      "proof.intro": "Niente promesse: dove possibile, puoi controllare tu stesso.",
      "proof.h1": "Header di sicurezza",
      "proof.p1": "Mozilla Observatory A+ (150/100, 12 test su 12). Su Nextcloud CSP con nonce e strict-dynamic, HSTS con preload, isolamento COOP/COEP/CORP.",
      "proof.h2": "Esposizione minima",
      "proof.p2": "Nessuna porta web aperta sul router: il sito arriva tramite un tunnel Cloudflare in uscita. Login protetto da rate limit all'edge, throttling anti brute-force e 2FA obbligatoria per tutti gli utenti.",
      "proof.h3": "Backup 3-2-1",
      "proof.p3": "Borg cifrato: backup critico ogni notte e completo due volte a settimana, su disco USB locale e off-site su BorgBase. 1,97 TB di storico occupano 99,5 GB grazie alla deduplicazione (−95%, misurato). Restore test mensile automatico.",
      "proof.h4": "Integrità e audit",
      "proof.p4": "AIDE ogni giorno, rkhunter e verifica dei pacchetti ogni settimana, auditd sui file sensibili. Ogni risultato arriva su Telegram. Lynis: 82/100, nessun warning.",
      "arch.title": "Architettura",
      "arch.intro": "Tre percorsi separati: chi visita il sito, chi amministra, dove vanno i dati di backup.",
      "arch.l1": "Traffico pubblico",
      "arch.l2": "Amministrazione",
      "arch.l3": "Backup",
      "arch.n.visitor": "Visitatore",
      "arch.n.tunnel": "Tunnel in uscita",
      "arch.n.tunnel.s": "nessuna porta aperta",
      "arch.n.web": "web server solo su localhost",
      "arch.n.router": "sul router MikroTik",
      "arch.n.ssh": "solo chiavi, solo LAN/VPN",
      "arch.n.luks": "sblocco LUKS remoto al boot",
      "arch.n.dump": "dump DB + Borg cifrato",
      "arch.n.usb": "Disco USB",
      "arch.n.usb.s": "acceso solo durante il backup",
      "arch.n.offsite": "copia off-site",
      "stack.intro": "Tecnologie realmente in uso nel lab. Nessuna versione o porta esposta.",
      "t.os": "LTS, disco cifrato LUKS + LVM",
      "t.dropbear": "sblocco LUKS remoto all'avvio",
      "t.web": "web server solo su localhost",
      "t.data": "database e cache solo locali",
      "t.nc": "cloud privato, 2FA obbligatoria",
      "t.cf": "Tunnel, Access, WAF",
      "t.wg": "VPN per l'amministrazione",
      "t.mt": "router, firewall, DDNS",
      "t.fw": "firewall, ban automatici",
      "t.audit": "integrità e audit; Lynis 82/100 senza warning",
      "t.auditd": "traccia comandi e file sensibili",
      "t.borg": "backup cifrati 3-2-1: −95 % di spazio con la deduplicazione (misurato), restore provato ogni mese",
      "t.kuma": "monitoraggio, avvisi Telegram",
      "t.bot": "stato e backup su richiesta",
      "t.tapo": "accende il disco solo per il backup",
      "t.nim": "API LLM per la chat qui sotto",
      "ev.title": "Screenshot reali",
      "ev.intro": "Catture dal server, con i dati sensibili oscurati.",
      "ev.kuma": "Monitor del sito, dei router e di SSH con avvisi Telegram. Nomi dei monitor sfocati per non rivelare la rete interna.",
      "ev.lynis": "Hardening index 82/100 su 277 test, nessun warning.",
      "ev.f2b": "Zero tentativi falliti è il risultato atteso: SSH accetta solo chiavi ed è raggiungibile solo da LAN o VPN.",
      "gh.title": "L'infrastruttura documentata come codice",
      "gh.sub": "Repository privato; una versione pubblica ripulita è in preparazione",
      "gh.l1": "Commit firmati con chiave SSH, verificati da GitHub",
      "gh.l2": "Hook pre-commit che rifiuta token e chiavi private",
      "gh.l3": "Copia dei file installati sul server e controllo di deriva via sha256, con un account di sola lettura",
      "gh.l4": "Ogni intervento ha il suo script con backup, dry-run e rollback",
      "gh.btn": "Profilo GitHub ↗",
      "term.title": "Terminale interattivo",
      "term.try": "Prova:",
      "chat.title": "Chiedi alla mia AI",
      "chat.intro": "Un assistente che conosce il mio homelab e le mie competenze. Usa un modello via API NVIDIA NIM, protetto da limiti di frequenza: le risposte possono contenere errori.",
      "chat.hello": "Ciao! Sono l'assistente AI di Krasty. Chiedimi qualcosa sulle sue competenze o sul suo homelab.",
      "chat.ph": "Scrivi un messaggio...",
      "chat.send": "Invia",
      "chat.thinking": "Sto pensando…",
      "chat.neterr": "Errore di rete. Riprova più tardi.",
      "chat.err": "Errore",
      "contact.title": "Contattami",
      "contact.name": "Nome",
      "contact.email": "Email",
      "contact.msg": "Messaggio",
      "contact.send": "Invia messaggio",
      "contact.direct": "Oppure scrivi a",
      "contact.reply": "e rispondo entro 24 ore",
      "footer.note": "Self-hosted. I dettagli dell'infrastruttura non vengono divulgati",
      "st.online": "Online",
      "st.offline": "Non raggiungibile",
      "st.updated": "aggiornato",
      "st.d": "g",
      "st.h": "h",
      "st.na": "n/d",
      "th.title": "Messaggio inviato!",
      "th.p1": "Grazie per avermi contattato.",
      "th.p2": "Ti rispondo entro 24 ore all'indirizzo che hai indicato.",
      "th.back": "← Torna al portfolio",
      "th.doctitle": "Messaggio inviato - nextkrasty.xyz"
    },
    en: {
      'b.pr2.h': "Modern TLS only",
      'b.pr2.p': "TLS 1.2 and 1.3; versions 1.0 and 1.1 are refused.",
      'b.pr3.h': "The home IP never shows up",
      'b.pr3.p': "The domain only resolves to Cloudflare addresses: the server reaches them outbound through a tunnel and has no web port open on the router.",
      'b.pr4.h': "Protected against email spoofing",
      'b.pr4.p': "The domain sends no mail and says so: SPF with -all and DMARC with p=reject, so servers that enforce DMARC reject fake messages in its name.",
      'b.pr5.h': "Security contact and live status",
      'b.pr5.p': "A standard security.txt (RFC 9116) for reporting vulnerabilities, and the JSON behind the status above, generated every minute.",
      'b.nav.cases': 'Real cases',
      'b.nav.method': 'Method',
      'b.nav.proof': 'Evidence',
      'b.nav.contact': 'Contact',
      'b.hero.h1': 'I run a real server exposed to the Internet and back every change with evidence.',
      'b.hero.p': "Tourism professional retraining for information security, looking for a first role in a SOC or in systems administration. I learn by doing: every change to my server is planned, tested, reversible and documented.",
      'b.status.title': 'Server status, right now',
      'b.cases.title': 'Real cases',
      'b.cases.intro': 'Problems I found on my own server: how I discovered them and how I verified the fix.',
      'b.c1.h': "Blackout: 4 h 20 min with the server on battery",
      'b.c1.p': "The power went out at home, router included. The server, a laptop, stayed up on its battery, and rebuilding what happened from the logs revealed two flaws: the automatic shutdown was set at 2 % instead of 10 %, and the service watching the battery only started an hour after boot.",
      'b.c1.v': "Evidence: timeline rebuilt minute by minute from the logs (link down at 19:00, tunnel back on its own at 23:24, no service restarted); clean shutdown at 10 % and queued Telegram alerts, tested with 6 simulations before installing them.",
      'b.c2.h': "55 GB of unencrypted backups, forgotten on a disk",
      'b.c2.p': "While checking the backup disks I found an old repository from before encryption was enabled: a full copy of the family cloud data, readable by anyone who walked off with the disk.",
      'b.c2.v': "Evidence: the current encrypted repository verified intact before and after deleting the old one; the disk went from 142 to 87 GB used.",
      'b.c3.h': "Hardening that only existed on paper",
      'b.c3.p': "Two kernel protections were written in the configuration, but on every boot two other services (the firewall and the crash-report handler) switched them off again. No tool flagged it: I found it by reading the effective value, not the file.",
      'b.c3.v': "Evidence: fixed at the source and checked after a real reboot: log_martians=1 and suid_dumpable=0.",
      'b.c4.h': 'An old panel exposed to the Internet',
      'b.c4.p': 'A test page published internal data, including the home IP address. Found during an external audit.',
      'b.c4.v': 'Evidence: closed the same day (403 from outside); later its forgotten configuration was removed too.',
      'b.method.title': 'How I work',
      'b.m1': 'Check before touching anything: the file is the one I expect (sha256) and nothing is running.',
      'b.m2': 'A timestamped backup, and a rollback script ready.',
      'b.m3': 'Dry run: the script shows what it would do, without doing it.',
      'b.m4': 'Apply and verify with measurements; if anything fails, it rolls back on its own.',
      'b.m5': 'Document it and version it in Git, with signed commits.',
      'b.method.note': 'And when a check says everything is fine, I make sure it can see a real failure.',
      'b.proof.title': 'Evidence you can check yourself',
      'b.stack.title': 'What I use',
      'b.cv': 'Download CV (PDF)',
      'nav.skip': 'Skip to content', 'nav.proof': 'Verifiable', 'nav.arch': 'Architecture',
      'nav.stack': 'Stack', 'nav.contact': 'Contact',
      'hero.sub': 'Self-hosted homelab since 09/21/2026 · hardened, verifiable infrastructure · cybersecurity focus',
      'hero.avail': 'Available for Junior SOC / Sysadmin roles',
      'hero.cta1': 'Contact me', 'hero.cta2': 'Check the evidence ↓', 'hero.cv': 'Download CV',
      'cv.href': '/portfolio/assets/cv/cv-en.pdf', 'cv.dl': 'OWNER_NAME-CV-EN.pdf',
      'badge.backup': 'Encrypted 3-2-1 backups', 'badge.2fa': 'Mandatory 2FA', 'badge.ports': 'No open web ports',
      'status.title': 'Server status (live)', 'status.backup': 'Last backup', 'status.bans': 'Banned IPs (Fail2Ban)',
      'status.note': 'Generated every minute by a script on the server: no IPs, ports or versions.',
      'about.title': 'About me',
      'about.p1': 'Self-taught sysadmin moving into cybersecurity. I learn by doing: a real server, exposed to the Internet, that I run, secure and check every day.',
      'about.p2': 'Every change follows the same method: pre-checks, timestamped backup, dry-run, ready rollback and a measured final check. Everything is documented and versioned in Git.',
      'proof.title': 'Verifiable', 'proof.intro': 'No promises: where possible, check it yourself.',
      'proof.h1': 'Security headers',
      'proof.p1': 'Mozilla Observatory A+ (150/100, 12 of 12 tests). On Nextcloud: CSP with nonce and strict-dynamic, HSTS with preload, COOP/COEP/CORP isolation.',
      'proof.h2': 'Minimal exposure',
      'proof.p2': 'No web ports open on the router: the site is served through an outbound Cloudflare tunnel. Login protected by edge rate limiting, brute-force throttling and mandatory 2FA for every user.',
      'proof.h3': '3-2-1 backups',
      'proof.p3': 'Encrypted Borg: critical backup every night and full backup twice a week, to a local USB disk and off-site to BorgBase. 1.97 TB of history takes 99.5 GB thanks to deduplication (−95%, measured). Automatic monthly restore test.',
      'proof.h4': 'Integrity and audit',
      'proof.p4': 'AIDE every day, rkhunter and package verification every week, auditd on sensitive files. Every result is sent to Telegram. Lynis: 82/100, no warnings.',
      'arch.title': 'Architecture',
      'arch.intro': 'Three separate paths: who visits the site, who administers it, where backup data goes.',
      'arch.l1': 'Public traffic', 'arch.l2': 'Administration', 'arch.l3': 'Backup',
      'arch.n.visitor': 'Visitor', 'arch.n.tunnel': 'Outbound tunnel', 'arch.n.tunnel.s': 'no open ports',
      'arch.n.web': 'web server on localhost only', 'arch.n.router': 'on the MikroTik router',
      'arch.n.ssh': 'keys only, LAN/VPN only', 'arch.n.luks': 'remote LUKS unlock at boot',
      'arch.n.dump': 'DB dump + encrypted Borg', 'arch.n.usb': 'USB disk', 'arch.n.usb.s': 'powered on only during backup',
      'arch.n.offsite': 'off-site copy',
      'stack.intro': 'Technologies actually in use in the lab. No versions or ports disclosed.',
      't.os': 'LTS, LUKS + LVM encrypted disk', 't.dropbear': 'remote LUKS unlock at boot',
      't.web': 'web server on localhost only', 't.data': 'local-only database and cache',
      't.nc': 'private cloud, mandatory 2FA', 't.cf': 'Tunnel, Access, WAF',
      't.wg': 'VPN for administration', 't.mt': 'router, firewall, DDNS', 't.fw': 'firewall, automatic bans',
      't.audit': "integrity and audit; Lynis 82/100, no warnings", 't.auditd': 'tracks commands and sensitive files',
      't.borg': "encrypted 3-2-1 backups: −95 % space with deduplication (measured), restore tested every month", 't.kuma': 'monitoring, Telegram alerts',
      't.bot': 'status and backups on demand', 't.tapo': 'powers the disk only for backups',
      't.nim': 'LLM API for the chat below',
      'ev.title': 'Real screenshots', 'ev.intro': 'Captured from the server, with sensitive data hidden.',
      'ev.kuma': 'Monitors for the site, routers and SSH with Telegram alerts. Monitor names blurred so the internal network is not disclosed.',
      'ev.lynis': 'Hardening index 82/100 over 277 tests, no warnings.',
      'ev.f2b': 'Zero failed attempts is the expected result: SSH accepts keys only and is reachable only from the LAN or VPN.',
      'gh.title': 'Infrastructure documented as code',
      'gh.sub': 'Private repository; a sanitized public version is in the works',
      'gh.l1': 'Commits signed with an SSH key, verified by GitHub',
      'gh.l2': 'Pre-commit hook that rejects tokens and private keys',
      'gh.l3': 'Copy of the files installed on the server and sha256 drift check, through a read-only account',
      'gh.l4': 'Every change has its own script with backup, dry-run and rollback',
      'gh.btn': 'GitHub profile ↗',
      'term.title': 'Interactive terminal', 'term.try': 'Try:',
      'chat.title': 'Ask my AI',
      'chat.intro': 'An assistant that knows my homelab and my skills. It uses a model through the NVIDIA NIM API, protected by rate limits: answers may contain mistakes.',
      'chat.hello': "Hi! I'm Krasty's AI assistant. Ask me about his skills or his homelab.",
      'chat.ph': 'Type a message...', 'chat.send': 'Send',
      'chat.thinking': 'Thinking…', 'chat.neterr': 'Network error. Please try again later.', 'chat.err': 'Error',
      'contact.title': 'Contact me', 'contact.name': 'Name', 'contact.email': 'Email', 'contact.msg': 'Message',
      'contact.send': 'Send message', 'contact.direct': 'Or write to', 'contact.reply': 'and I reply within 24 hours',
      'footer.note': 'Self-hosted. Infrastructure details are not disclosed',
      'st.online': 'Online', 'st.offline': 'Unreachable', 'st.updated': 'updated',
      'st.d': 'd', 'st.h': 'h', 'st.na': 'n/a',
      // thanks.html
      'th.title': 'Message sent!', 'th.p1': 'Thanks for getting in touch.',
      'th.p2': 'I will reply within 24 hours to the address you entered.', 'th.back': '← Back to the portfolio',
      'th.doctitle': 'Message sent - nextkrasty.xyz'
    },
    es: {
      // l'HTML è in spagnolo: qui solo le stringhe usate dagli script
      "st.online": "Online",
      "st.offline": "No disponible",
      "st.updated": "actualizado",
      "st.d": "d",
      "st.h": "h",
      "st.na": "n/d",
      "chat.thinking": "Pensando…",
      "chat.neterr": "Error de red. Inténtalo más tarde.",
      "chat.err": "Error"
    }
  };

  const LANGS = ['es', 'en', 'it'];
  const listeners = [];
  let current = 'es';

  // Memorizza lo spagnolo presente nell'HTML (fonte di verità per ES)
  document.querySelectorAll('[data-i18n]').forEach(el => {
    DICT.es[el.dataset.i18n] = el.textContent;
  });
  document.querySelectorAll('[data-i18n-ph]').forEach(el => {
    DICT.es[el.dataset.i18nPh] = el.getAttribute('placeholder') || '';
  });
  // link e nome del file scaricato (es. il CV nella lingua scelta)
  document.querySelectorAll('[data-i18n-href]').forEach(el => {
    DICT.es[el.dataset.i18nHref] = el.getAttribute('href') || '';
  });
  document.querySelectorAll('[data-i18n-dl]').forEach(el => {
    DICT.es[el.dataset.i18nDl] = el.getAttribute('download') || '';
  });

  function t(key) {
    const v = DICT[current] && DICT[current][key];
    return (v !== undefined) ? v : (DICT.es[key] !== undefined ? DICT.es[key] : key);
  }

  function apply(lang) {
    current = LANGS.includes(lang) ? lang : 'es';
    document.documentElement.lang = current;
    document.querySelectorAll('[data-i18n]').forEach(el => { el.textContent = t(el.dataset.i18n); });
    document.querySelectorAll('[data-i18n-ph]').forEach(el => { el.setAttribute('placeholder', t(el.dataset.i18nPh)); });
    // solo percorsi interni: un valore del dizionario non può diventare un link esterno o javascript:
    document.querySelectorAll('[data-i18n-href]').forEach(el => {
      const v = t(el.dataset.i18nHref);
      if (/^\/portfolio\/[\w./-]+$/.test(v)) el.setAttribute('href', v);
    });
    document.querySelectorAll('[data-i18n-dl]').forEach(el => { el.setAttribute('download', t(el.dataset.i18nDl)); });
    document.querySelectorAll('[data-setlang]').forEach(b => {
      b.setAttribute('aria-pressed', b.dataset.setlang === current ? 'true' : 'false');
    });
    try { localStorage.setItem('krast-lang', current); } catch (e) { /* storage non disponibile */ }
    listeners.forEach(fn => { try { fn(current); } catch (e) { /* ignora */ } });
  }

  document.querySelectorAll('[data-setlang]').forEach(b => {
    b.addEventListener('click', () => apply(b.dataset.setlang));
  });

  // Email di contatto costruita qui (i bot che leggono l'HTML non la vedono)
  const user = 'contact', domain = 'nextkrasty.xyz';
  document.querySelectorAll('.js-email').forEach(el => {
    const a = document.createElement('a');
    a.href = 'mailto:' + user + '@' + domain;
    a.textContent = user + '@' + domain;
    el.replaceChildren(a);
  });

  window.KI18N = {
    t: t,
    lang: () => current,
    onChange: fn => listeners.push(fn)
  };

  // Priorità: ?lang=es|en|it nell'URL (link da mandare a un reclutatore) → scelta salvata → spagnolo
  let saved = 'es';
  try { saved = localStorage.getItem('krast-lang') || 'es'; } catch (e) { /* ignora */ }
  const fromUrl = new URLSearchParams(location.search).get('lang');
  apply(LANGS.includes(fromUrl) ? fromUrl : saved);
})();
