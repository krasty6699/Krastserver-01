/* ============================================================
   terminal.js — terminale finto, tutto nel browser.
   Unico dato reale: il comando "status" legge lo stesso status.json
   del widget (nessun IP, porta o versione). Output solo via textContent.
   ============================================================ */
(function () {
  'use strict';

  const windowEl = document.getElementById('terminal-window');
  const bodyEl   = document.getElementById('terminal-body');
  const outputEl = document.getElementById('terminal-output');
  const inputEl  = document.getElementById('terminal-input');
  if (!windowEl || !bodyEl || !outputEl || !inputEl) return;

  const PROMPT = 'user@portfolio:~$';
  const TYPE_DELAY = 6;
  const reduceMotion = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  let busy = false;
  const history = [];
  let historyIndex = 0;

  const scrollToBottom = () => { bodyEl.scrollTop = bodyEl.scrollHeight; };

  function echo(cmd) {
    const line = document.createElement('div');
    const p = document.createElement('span');
    p.className = 'prompt';
    p.textContent = PROMPT + ' ';
    const c = document.createElement('span');
    c.className = 'cmd';
    c.textContent = cmd;
    line.append(p, c);
    outputEl.appendChild(line);
    scrollToBottom();
  }

  function typeText(text, cls) {
    return new Promise(resolve => {
      if (!text) return resolve();
      const div = document.createElement('div');
      if (cls) div.className = cls;
      outputEl.appendChild(div);
      if (reduceMotion) { div.textContent = text; scrollToBottom(); return resolve(); }
      let i = 0;
      (function tick() {
        if (i >= text.length) return resolve();
        // a blocchi di 3 caratteri: veloce ma ancora "digitato"
        div.textContent += text.slice(i, i + 3);
        i += 3;
        scrollToBottom();
        setTimeout(tick, TYPE_DELAY);
      })();
    });
  }

  const commands = {
    help: () => [
      'Available commands:',
      '',
      '  whoami        who you are talking to',
      '  stack         technology stack in use',
      '  infra         architecture (3 paths)',
      '  status        live server status (real data)',
      '  security      security practices',
      '  backup        backup strategy',
      '  github        how the lab is versioned',
      '  contact       how to reach me',
      '  ls · cat · pwd · date · uname · history · echo · clear',
      '',
      'A few hidden ones too. Go ahead, try.',
    ].join('\n'),

    whoami: () => 'Krasty — self-taught sysadmin moving into cybersecurity.\nLearning by doing on a real, Internet-facing server.',

    stack: () => [
      'Technology stack (no versions, no ports):',
      '',
      '  OS / disk     : Ubuntu Server LTS · LUKS + LVM full-disk encryption',
      '  Remote unlock : Dropbear in initramfs (LUKS unlock at boot)',
      '  Web           : Apache + PHP-FPM (bound to localhost)',
      '  Data          : MariaDB · Redis (local only, password)',
      '  Application   : Nextcloud (mandatory 2FA)',
      '  Edge          : Cloudflare Tunnel · Access · WAF · rate limiting',
      '  Admin access  : WireGuard on MikroTik · SSH keys only',
      '  Firewall      : UFW (default deny) · Fail2Ban (sshd + recidive)',
      '  Integrity     : AIDE · rkhunter · dpkg --verify · auditd · Lynis 82/100',
      '  Backup        : Borg (encrypted) → USB disk + BorgBase off-site',
      '  Monitoring    : Uptime Kuma · watchdog · Telegram alerts and bot',
      '  Power         : Tapo P110 smart plug (backup disk on only when needed)',
      '  AI chat       : NVIDIA NIM API (cloud), rate limited',
    ].join('\n'),

    infra: () => [
      'Public traffic',
      '  visitor ─▶ Cloudflare edge (TLS · WAF · rate limit)',
      '          ─▶ outbound tunnel (no inbound ports on the router)',
      '          ─▶ server: web server listening on localhost only',
      '',
      'Administration',
      '  admin ─▶ WireGuard VPN (MikroTik) ─▶ SSH (keys only, LAN/VPN only)',
      '  boot  ─▶ Dropbear in initramfs ─▶ remote LUKS unlock',
      '',
      'Backup',
      '  server ─▶ DB dump + Borg (encrypted) ─▶ USB disk (powered on demand)',
      '                                       ─▶ BorgBase (off-site)',
    ].join('\n'),

    status: async () => {
      let d = window.KStatus && window.KStatus.get();
      if (!d && window.KStatus) { await window.KStatus.refresh(); d = window.KStatus.get(); }
      if (!d) return 'status: server unreachable right now. Try again in a minute.';
      const up = d.uptime || {};
      return [
        '── live status (api/status.json) ──────────',
        `  core      : online`,
        `  uptime    : ${up.days | 0}d ${up.hours | 0}h`,
        `  load      : ${d.load ?? 'n/a'}`,
        `  disk      : ${d.disk_used_pct ?? 'n/a'}%`,
        `  cpu temp  : ${d.cpu_temp ?? 'n/a'}`,
        `  backup    : ${typeof d.last_backup === 'string' ? d.last_backup : 'n/a'}`,
        `  f2b bans  : ${d.fail2ban_banned | 0}`,
        `  generated : ${d.timestamp ?? 'n/a'}`,
        '───────────────────────────────────────────',
      ].join('\n');
    },

    security: () => [
      '- No inbound web ports: outbound Cloudflare tunnel',
      '- Mandatory 2FA, edge rate limiting on login, brute-force throttling',
      '- SSH: keys only, modern KEX/MAC only, reachable from LAN/VPN only',
      '- Full-disk encryption (LUKS) with remote unlock',
      '- Daily file integrity check (AIDE), weekly rkhunter + package verify',
      '- auditd on sudoers, keys, cron, secrets and root commands',
      '- Exposed services sandboxed (systemd hardening, dedicated users)',
      '- Telegram bot can only start the 2 backup units (polkit rule)',
      '- Secrets never in scripts, chat or screenshots (rotated when exposed)',
    ].join('\n'),

    backup: () => [
      'Borg, encrypted and deduplicated:',
      '  critical : every night',
      '  full     : twice a week',
      '  targets  : local USB disk + BorgBase (off-site)  → 3-2-1',
      '  dedup    : 1.97 TB of history stored in 99.5 GB (measured)',
      '  restore  : automatic monthly test',
    ].join('\n'),

    github: () => [
      'github.com/krasty6699',
      '',
      '  - every commit signed with an SSH key',
      '  - pre-commit hook blocks tokens and private keys',
      '  - server files mirrored + sha256 drift check (read-only account)',
      '  - infra repo is private; a sanitized public one is coming',
    ].join('\n'),

    contact: () => 'contact@nextkrasty.xyz   (reply within 24h) — or use the form below',

    pwd: () => '/home/user',
    date: () => new Date().toString(),
    uname: args => args.includes('-a') ? 'PortfolioOS 1.0 #1 SMP x86_64 GNU/Linux (it\'s fake)' : 'PortfolioOS',

    ls: args => (args.includes('-la') || args.includes('-l') || args.includes('-a')) ? [
      'total 6',
      'drwxr-xr-x 2 user user 4096 Nov 24 10:00 .',
      'drwxr-xr-x 3 user user 4096 Nov 24 09:59 ..',
      '-rw-r--r-- 1 user user  128 Nov 24 09:59 about_me.txt',
      '-rw-r--r-- 1 user user  256 Nov 24 09:59 skills.md',
      '-rw-r--r-- 1 user user   32 Nov 24 09:59 contact.txt',
      '-rw------- 1 root root 9999 Nov 24 09:59 secrets.enc',
      '-rwxr-xr-x 1 user user  512 Nov 24 09:59 coffee.sh',
    ].join('\n') : 'about_me.txt  skills.md  contact.txt  secrets.enc  coffee.sh',

    cat: args => {
      switch (args[0]) {
        case undefined: return 'usage: cat <file>';
        case 'about_me.txt': return 'Self-taught sysadmin moving into cybersecurity. Learning by doing.';
        case 'skills.md': return [
          '# Skills',
          '- Linux administration (Debian / Ubuntu), systemd, LVM/LUKS',
          '- Hardening and auditing (Lynis, AIDE, auditd, rkhunter)',
          '- Networking: WireGuard, MikroTik, Cloudflare Tunnel, DNS (SPF/DMARC)',
          '- Backup and disaster recovery (Borg, restore tests)',
          '- Bash scripting with pre-checks, dry-run and rollback',
          '- Git with signed commits',
        ].join('\n');
        case 'contact.txt': return 'contact@nextkrasty.xyz';
        case 'secrets.enc': return 'cat: secrets.enc: Permission denied (and it lives in a password manager anyway)';
        case 'coffee.sh': return '#!/bin/bash\n# TODO: brew --strong\n# BUG: no coffee machine detected';
        default: return `cat: ${args[0]}: No such file or directory`;
      }
    },

    echo: args => args.join(' '),
    history: () => history.map((h, i) => `  ${String(i + 1).padStart(3)}  ${h}`).join('\n') || '(empty)',
    hack: () => 'Nice try. (Also: this is a fake terminal running in your browser.)',
    sudo: args => args.length ? `user is not in the sudoers file. This incident will be reported. 😉` : 'usage: sudo <command>',
    rm: args => /-rf?\s*\/?\*?$/.test(args.join(' ')) ? 'Nice try. Backups are encrypted, off-site and tested anyway.' : `rm: ${args.join(' ') || 'missing operand'}: protected`,
    cd: () => 'cd: there is nowhere to go',
    matrix: () => 'Wake up, Neo...\nFollow the white rabbit. 🐇\n...or just scroll down and contact me.',
    coffee: () => 'HTTP 418: I\'m a teapot.',
    exit: () => 'There is no escape. (Try "contact" instead.)',
    man: args => args[0] ? `No manual entry for ${args[0]}. Try "help".` : 'What manual page do you want?',
    clear: () => { outputEl.replaceChildren(); return null; },
  };

  async function run(raw) {
    if (busy) return;
    busy = true;
    inputEl.disabled = true;
    echo(raw);

    const parts = raw.trim().split(/\s+/);
    const cmd = (parts[0] || '').toLowerCase();
    const args = parts.slice(1);

    if (cmd) {
      const handler = commands[cmd];
      if (!handler) {
        await typeText(`${parts[0]}: command not found. Type "help".`, 'error');
      } else {
        let out;
        try { out = await handler(args); } catch (e) { out = `${cmd}: internal error`; }
        if (out) await typeText(out, 'response');
      }
    }

    busy = false;
    inputEl.disabled = false;
    inputEl.focus({ preventScroll: true });
  }

  inputEl.addEventListener('keydown', e => {
    if (e.key === 'Enter') {
      e.preventDefault();
      const raw = inputEl.value.slice(0, 200);
      inputEl.value = '';
      if (raw.trim()) { history.push(raw); historyIndex = history.length; }
      run(raw);
    } else if (e.key === 'ArrowUp') {
      e.preventDefault();
      if (!history.length) return;
      historyIndex = Math.max(0, historyIndex - 1);
      inputEl.value = history[historyIndex] || '';
    } else if (e.key === 'ArrowDown') {
      e.preventDefault();
      if (!history.length) return;
      historyIndex = Math.min(history.length, historyIndex + 1);
      inputEl.value = history[historyIndex] || '';
    } else if (e.key === 'Tab') {
      e.preventDefault();
      const prefix = inputEl.value.trim().toLowerCase();
      if (!prefix) return;
      const m = Object.keys(commands).filter(k => k.startsWith(prefix));
      if (m.length === 1) inputEl.value = m[0];
    } else if (e.ctrlKey && (e.key === 'l' || e.key === 'L')) {
      e.preventDefault();
      outputEl.replaceChildren();
    }
  });

  windowEl.addEventListener('click', () => {
    if (window.getSelection().toString()) return;
    inputEl.focus({ preventScroll: true });
  });

  (async function boot() {
    busy = true;
    inputEl.disabled = true;
    await typeText('Krasty Portfolio Shell — welcome, visitor.', 'hint');
    await typeText('Type "help" to see available commands.', 'hint');
    busy = false;
    inputEl.disabled = false;   // niente focus automatico: farebbe saltare la pagina
  })();
})();
