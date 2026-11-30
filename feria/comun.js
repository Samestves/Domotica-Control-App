// Lo que comparten las dos páginas de la feria: iconos, tema, entradas al bajar, el aviso y la descarga de la app.
import { IC } from './iconos.js?v=f7a08fcdaf';

const REPO = 'Samestves/Domotica-Control-App';

export const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;

/** Un icono de la app como SVG (el tamaño lo da el font-size del que lo contiene). */
export function icon(name, cls = '') {
  return `<svg class="ic ${cls}" viewBox="0 0 1024 1024" aria-hidden="true"><path d="${IC[name] || ''}"/></svg>`;
}

/** Pone los iconos de los <i data-ic="nombre"> del documento (o de [root]). */
export function fillIcons(root = document) {
  for (const el of root.querySelectorAll('[data-ic]')) {
    el.outerHTML = icon(el.dataset.ic, el.className);
  }
}

/** El tema del teléfono (oscuro si no dice nada), y lo sigue si cambia. */
function theme() {
  // ?tema=oscuro (o claro) lo fija: la pantalla del stand muestra estas páginas adentro, siempre en oscuro.
  const fixed = new URLSearchParams(location.search).get('tema');
  if (fixed === 'oscuro' || fixed === 'claro') { document.documentElement.dataset.theme = fixed; return; }
  const q = matchMedia('(prefers-color-scheme: light)');
  const set = () => { document.documentElement.dataset.theme = q.matches ? 'claro' : 'oscuro'; };
  set();
  q.addEventListener?.('change', set);
}

/** La barra de arriba se marca al bajar, y muestra el botón de bajar la app. */
function bar() {
  const b = document.querySelector('.bar');
  if (!b) return;
  const on = () => b.classList.toggle('scrolled', scrollY > 220);
  on();
  addEventListener('scroll', on, { passive: true });
}

/** Cada .reveal sube cuando aparece en pantalla. [onShow] (opcional) avisa a quien quiera animarse al verse. */
export function revealAll() {
  const els = document.querySelectorAll('.reveal');
  if (!('IntersectionObserver' in window) || reduced) {
    els.forEach((e) => e.classList.add('in'));
    return;
  }
  const io = new IntersectionObserver((list) => {
    for (const e of list) {
      if (e.isIntersecting) {
        e.target.classList.add('in');
        io.unobserve(e.target);
      }
    }
  }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });
  els.forEach((e) => io.observe(e));
}

/** Llama a [fn](true/false) cuando [el] entra o sale de la pantalla (para no animar lo que no se ve). */
export function whenVisible(el, fn) {
  if (!('IntersectionObserver' in window)) { fn(true); return; }
  new IntersectionObserver((list) => { for (const e of list) fn(e.isIntersecting); }, { threshold: 0.05 }).observe(el);
}

let toastTimer = 0;
/** Un aviso corto abajo, como el de la app. */
export function toast(text, ms = 2400) {
  let t = document.querySelector('.toast');
  if (!t) {
    t = document.createElement('div');
    t.className = 'toast';
    t.setAttribute('role', 'status');
    document.body.append(t);
  }
  t.textContent = text;
  void t.offsetWidth;   // sin esperar un cuadro: si la página no se ve, igual se esconde a tiempo
  t.classList.add('show');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => t.classList.remove('show'), ms);
}

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/**
 * Escribe [text] letra por letra en [el], como el reconocimiento de voz de la app. Devuelve una promesa que se
 * cumple al terminar (o se corta si [isCancelled]() dice que sí).
 */
export async function typeInto(el, text, isCancelled = () => false, speed = 42) {
  el.innerHTML = '<span></span><i class="caret"></i>';
  const span = el.firstChild;
  for (let i = 1; i <= text.length; i++) {
    if (isCancelled()) return false;
    span.textContent = text.slice(0, i);
    await sleep(reduced ? 0 : speed + Math.random() * 30);
  }
  return true;
}

/** Megas con una cifra decimal: 18,5 MB. */
const mb = (bytes) => (bytes / 1048576).toFixed(1).replace('.', ',') + ' MB';

/**
 * La descarga: los enlaces a la última versión (los arma tool/publicar_instalador.py en ../app.json). Mientras
 * no carga, el botón lleva a la página de la última versión en GitHub, que siempre sirve.
 * En iPhone dice que la app es solo para Android.
 */
async function download() {
  const ios = /iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  document.querySelectorAll('[data-ios]').forEach((e) => { e.hidden = !ios; });
  document.querySelectorAll('[data-android]').forEach((e) => { e.hidden = ios; });
  const fallback = `https://github.com/${REPO}/releases/latest`;
  document.querySelectorAll('[data-apk]').forEach((a) => { a.href = fallback; });
  let info = null;
  try {
    const r = await fetch('../app.json', { cache: 'no-cache' });
    if (r.ok) info = await r.json();
  } catch (e) { /* sin internet o abierta desde el disco: queda el enlace a GitHub */ }
  if (!info) return;
  document.querySelectorAll('[data-apk="arm64"]').forEach((a) => { a.href = info.arm64.url; a.setAttribute('download', ''); });
  document.querySelectorAll('[data-apk="armeabi"]').forEach((a) => { a.href = info.armeabi.url; a.setAttribute('download', ''); });
  document.querySelectorAll('[data-version]').forEach((e) => { e.textContent = info.version; });
  document.querySelectorAll('[data-size]').forEach((e) => {
    if (info.arm64.size) e.textContent = mb(info.arm64.size); else e.hidden = true;
  });
}

/** Lo de siempre al abrir una página. */
export function start() {
  theme();
  fillIcons();
  bar();
  revealAll();
  download();
  document.querySelectorAll('a[href^="#"]').forEach((a) => a.addEventListener('click', (e) => {
    const target = document.querySelector(a.getAttribute('href'));
    if (!target) return;
    e.preventDefault();
    target.scrollIntoView({ behavior: reduced ? 'auto' : 'smooth', block: 'start' });
  }));
}
