// ES: Script de MEDICIÓN para teléfonos (320-414 px): desbordes, objetivos táctiles, campos que hacen zoom en iOS. Solo en la copia de prueba.
// EN: MEASUREMENT script for phones (320-414 px): overflow, touch targets, fields that trigger iOS zoom. Test copy only.
// IT: Script di MISURA per i telefoni (320-414 px): sbordature, bersagli touch, campi che fanno zoomare iOS. Solo nella copia di prova.
// ----------------------------------------------------------------------
// Script di MISURA (solo nella copia di prova, mai sul server)
window.addEventListener('load', () => setTimeout(() => {
  const vw = document.documentElement.clientWidth, out = [];
  out.push('innerWidth=' + window.innerWidth + ' clientWidth=' + vw + ' scrollWidth=' + document.documentElement.scrollWidth);
  const over = [...document.querySelectorAll('body *')].filter(e => {
    const r = e.getBoundingClientRect(); return r.width > 0 && (r.right > vw + 1 || r.left < -1) && getComputedStyle(e).position !== 'fixed' && !e.closest('.skip');
  }).filter(e => !e.parentElement || ![...e.parentElement.children].includes(e) || true);
  const tops = over.filter(e => !over.includes(e.parentElement));
  out.push('SBORDANO: ' + tops.length + (tops.length ? ' → ' + tops.slice(0, 6).map(e => e.tagName.toLowerCase() + (e.className ? '.' + String(e.className).split(' ')[0] : '') + '(' + Math.round(e.getBoundingClientRect().right) + 'px)').join(', ') : ''));
  const tap = [...document.querySelectorAll('a, button, input, textarea')].filter(e => { const r = e.getBoundingClientRect(); return r.width > 0 && !e.classList.contains('hp') && !e.classList.contains('skip'); });
  const small = tap.filter(e => { const r = e.getBoundingClientRect(); return r.height < 24 || r.width < 24; });
  const under44 = tap.filter(e => { const r = e.getBoundingClientRect(); return r.height < 44; });
  out.push('BERSAGLI touch: ' + tap.length + ' · sotto 24px (minimo WCAG AA): ' + small.length + (small.length ? ' → ' + small.slice(0, 8).map(e => (e.textContent.trim() || e.id || e.tagName).slice(0, 18) + '(' + Math.round(e.getBoundingClientRect().width) + 'x' + Math.round(e.getBoundingClientRect().height) + ')').join(', ') : '') + ' · sotto 44px di altezza: ' + under44.length);
  const zoom = [...document.querySelectorAll('input:not([type=hidden]), textarea')].filter(e => !e.classList.contains('hp') && parseFloat(getComputedStyle(e).fontSize) < 16);
  out.push('ZOOM iOS (campi <16px): ' + zoom.length + (zoom.length ? ' → ' + zoom.map(e => (e.id || e.name) + '=' + getComputedStyle(e).fontSize).join(', ') : ''));
  const tiny = new Set(); document.querySelectorAll('body *').forEach(e => { if ([...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim()) && parseFloat(getComputedStyle(e).fontSize) < 11.5 && e.getBoundingClientRect().width > 0) tiny.add(e.className || e.tagName); });
  out.push('TESTO <11.5px: ' + [...tiny].slice(0, 10).join(', '));
  try { const box = parent.document.getElementById('r' + window.innerWidth); if (box && parent !== window) box.textContent = out.join('\n'); } catch (e) {}
  const pre = document.createElement('pre'); pre.id = 'RISULTATO'; pre.textContent = out.join('\n'); document.body.appendChild(pre);
}, 1500));
