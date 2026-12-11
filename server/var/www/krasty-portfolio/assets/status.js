/* ============================================================
   status.js — widget di stato: legge api/status.json
   (scritto ogni minuto da /usr/local/bin/krasty-status-gen.sh).
   Solo textContent + classi CSS: nessun innerHTML, nessuno style inline.
   ============================================================ */
(function () {
  'use strict';

  const $ = id => document.getElementById(id);
  const el = { core: $('st-core'), extra: $('st-extra'), up: $('st-uptime'),
               bk: $('st-backup'), bans: $('st-bans'), time: $('st-time') };
  if (!el.core) return;

  const T = k => (window.KI18N ? window.KI18N.t(k) : k);
  const ENDPOINT = '/portfolio/api/status.json';
  let last = null;      // ultimo JSON valido
  let failed = false;

  function set(node, text, cls) {
    if (!node) return;
    node.textContent = text;
    node.className = node.className.split(' ').filter(c => !c.startsWith('is-')).join(' ');
    if (cls) node.classList.add(cls);
  }

  function render() {
    if (failed || !last) {
      if (!failed) return;
      el.core.replaceChildren();
      set(el.core, '● ' + T('st.offline'), 'is-bad');
      ['up', 'bk', 'bans'].forEach(k => set(el[k], T('st.na'), 'is-muted'));
      set(el.extra, '');
      return;
    }
    const d = last;

    const dot = document.createElement('span');
    dot.className = 'online-dot';
    dot.setAttribute('aria-hidden', 'true');
    el.core.replaceChildren(dot, document.createTextNode(T('st.online')));
    el.core.className = 'status-value is-good';

    const extra = [];
    if (d.cpu_temp && d.cpu_temp !== 'n/a') extra.push(d.cpu_temp);
    if (d.load) extra.push('load ' + d.load);
    if (d.disk_used_pct !== undefined) extra.push('disk ' + d.disk_used_pct + '%');
    set(el.extra, extra.join(', '));

    const u = d.uptime || {};
    const days = u.days | 0, hours = u.hours | 0;
    set(el.up, days > 0 ? `${days}${T('st.d')} ${hours}${T('st.h')}` : `${hours}${T('st.h')}`);

    if (typeof d.last_backup === 'string' && /^\d{4}-\d{2}-\d{2}/.test(d.last_backup)) {
      // 25/11: data e ora, niente emoji né arancione (l'arancione significa solo "verificato")
      set(el.bk, d.last_backup.slice(0, 10) + ' ' + d.last_backup.slice(11, 16));
    } else {
      set(el.bk, T('st.na'), 'is-muted');
    }

    const n = d.fail2ban_banned | 0;
    set(el.bans, String(n), n > 0 ? 'is-warn' : 'is-good');

    if (typeof d.timestamp === 'string' && d.timestamp.length >= 16) {
      set(el.time, T('st.updated') + ' ' + d.timestamp.slice(11, 16) + ' UTC');
    }
  }

  async function refresh() {
    try {
      const res = await fetch(ENDPOINT + '?t=' + Date.now(), {
        cache: 'no-store', headers: { 'Accept': 'application/json' }
      });
      if (!res.ok) throw new Error('HTTP ' + res.status);
      last = await res.json();
      failed = false;
    } catch (e) {
      failed = true;
    }
    render();
  }

  // condivide l'ultimo stato con il terminale (comando "status")
  window.KStatus = { get: () => last, refresh: refresh };

  if (window.KI18N) window.KI18N.onChange(render);
  refresh();
  setInterval(refresh, 60000);
})();
