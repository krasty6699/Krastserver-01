/* ============================================================
   chat.js — chat con l'assistente (backend: api/ask.php)
   La risposta del modello è testo NON fidato: viene inserita solo
   con textContent / nodi DOM (grassetto e liste ricostruiti a mano),
   mai con innerHTML.
   ============================================================ */
(function () {
  'use strict';

  const body  = document.getElementById('chat-body');
  const input = document.getElementById('chat-input');
  const send  = document.getElementById('chat-send');
  if (!body || !input || !send) return;

  const T = k => (window.KI18N ? window.KI18N.t(k) : k);
  const MAX = 500;
  let busy = false;

  function addMsg(who, text, extraClass) {
    const div = document.createElement('div');
    div.className = 'msg ' + who + (extraClass ? ' ' + extraClass : '');
    div.textContent = text || '';
    body.appendChild(div);
    body.scrollTop = body.scrollHeight;
    return div;
  }

  // Markdown minimo e sicuro: righe "- " / "* " → punto elenco, **testo** → <strong>
  function renderSafe(el, text) {
    el.replaceChildren();
    const lines = text.replace(/\r/g, '').split('\n');
    lines.forEach((line, i) => {
      const m = line.match(/^\s*[-*]\s+(.*)$/);
      if (m) line = '• ' + m[1];
      line.split(/(\*\*[^*]+\*\*)/g).forEach(part => {
        if (/^\*\*[^*]+\*\*$/.test(part)) {
          const s = document.createElement('strong');
          s.textContent = part.slice(2, -2);
          el.appendChild(s);
        } else if (part) {
          el.appendChild(document.createTextNode(part.replace(/\*([^*]+)\*/g, '$1')));
        }
      });
      if (i < lines.length - 1) el.appendChild(document.createElement('br'));
    });
  }

  function typeOut(el, text) {
    const reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    return new Promise(resolve => {
      if (reduce) { renderSafe(el, text); return resolve(); }
      let i = 0;
      (function tick() {
        if (i < text.length) {
          el.textContent = text.slice(0, i += 3);
          body.scrollTop = body.scrollHeight;
          setTimeout(tick, 12);
        } else {
          renderSafe(el, text);
          body.scrollTop = body.scrollHeight;
          resolve();
        }
      })();
    });
  }

  async function sendMessage() {
    const text = input.value.trim().slice(0, MAX);
    if (!text || busy) return;

    input.value = '';
    busy = true;
    input.disabled = true;
    send.disabled = true;

    addMsg('user', text);
    const loading = addMsg('bot', T('chat.thinking'), 'loading');

    try {
      const res = await fetch('/portfolio/api/ask.php', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ message: text, lang: window.KI18N ? window.KI18N.lang() : 'it' })
      });
      const data = await res.json().catch(() => ({}));
      loading.remove();
      if (!res.ok || data.error || typeof data.reply !== 'string') {
        addMsg('bot', T('chat.err') + ': ' + (data.error || ('HTTP ' + res.status)), 'error');
      } else {
        await typeOut(addMsg('bot', ''), data.reply);
      }
    } catch (e) {
      loading.remove();
      addMsg('bot', T('chat.neterr'), 'error');
    } finally {
      busy = false;
      input.disabled = false;
      send.disabled = false;
      input.focus({ preventScroll: true });
    }
  }

  send.addEventListener('click', sendMessage);
  input.addEventListener('keydown', e => { if (e.key === 'Enter') { e.preventDefault(); sendMessage(); } });
})();
