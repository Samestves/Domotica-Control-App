// Pantalla del stand: las diapositivas pasan solas. Las demostraciones son las páginas de los QR funcionando de
// verdad dentro de un teléfono dibujado (se cargan al entrar, así su animación empieza desde el principio, y se
// descargan al salir para no gastar la laptop).
import { fillIcons } from './comun.js?v=f7a08fcdaf';

const slides = [...document.querySelectorAll('.slide')];
const dots = document.getElementById('dots');
const bar = document.getElementById('bar');
let at = -1, timer = 0, startedAt = 0, duration = 0, paused = false, remaining = 0, wake = null;

fillIcons();
dots.innerHTML = slides.map((s, i) => `<button aria-label="Ir a ${s.getAttribute('aria-label')}" data-i="${i}"></button>`).join('');

// El teléfono dibujado muestra la página a 390 × 844 (un teléfono común), achicada a su alto.
function fitPhones() {
  for (const scr of document.querySelectorAll('.phone .screen')) {
    scr.style.setProperty('--s', String(scr.clientHeight / 844));
  }
}
addEventListener('resize', fitPhones);

function frames(slide, on) {
  for (const f of slide.querySelectorAll('iframe[data-src]')) {
    if (on) {
      const [path, hash] = f.dataset.src.split('#');
      f.src = `${path}${path.includes('?') ? '&' : '?'}t=${Date.now()}#${hash}`;
    } else {
      f.src = 'about:blank';
    }
  }
}

function show(i) {
  const next = (i + slides.length) % slides.length;
  if (at >= 0) { slides[at].classList.remove('on'); frames(slides[at], false); }
  at = next;
  const s = slides[at];
  frames(s, true);
  s.classList.remove('on');
  void s.offsetWidth;   // vuelve a empezar sus animaciones de entrada
  s.classList.add('on');
  [...dots.children].forEach((d, k) => d.classList.toggle('on', k === at));
  requestAnimationFrame(fitPhones);
  run(+s.dataset.ms || 15000);
}

function run(ms) {
  clearTimeout(timer);
  duration = ms;
  remaining = ms;
  startedAt = performance.now();
  bar.style.transition = 'none';
  bar.style.width = '0%';
  void bar.offsetWidth;
  if (paused) return;
  bar.style.transition = `width ${ms}ms linear`;
  bar.style.width = '100%';
  timer = setTimeout(() => show(at + 1), ms);
}

function setPaused(p) {
  paused = p;
  document.getElementById('paused').hidden = !p;
  if (p) {
    clearTimeout(timer);
    remaining = Math.max(0, remaining - (performance.now() - startedAt));
    const done = 1 - remaining / duration;
    bar.style.transition = 'none';
    bar.style.width = `${done * 100}%`;
  } else {
    startedAt = performance.now();
    bar.style.transition = `width ${remaining}ms linear`;
    bar.style.width = '100%';
    timer = setTimeout(() => show(at + 1), remaining);
  }
}

// Que la laptop no se apague ni oscurezca la pantalla mientras pasa.
async function keepAwake() {
  try { wake = await navigator.wakeLock?.request('screen'); } catch (e) { /* sin permiso: sigue igual */ }
}
document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible' && at >= 0) keepAwake(); });

function fullscreen() {
  const el = document.documentElement;
  if (!document.fullscreenElement) el.requestFullscreen?.().catch(() => {});
  else document.exitFullscreen?.();
}

function begin() {
  document.getElementById('start').classList.add('gone');
  if (!document.fullscreenElement) document.documentElement.requestFullscreen?.().catch(() => {});
  keepAwake();
  show(0);
}

document.getElementById('play').addEventListener('click', begin);
dots.addEventListener('click', (e) => { const b = e.target.closest('button'); if (b && at >= 0) show(+b.dataset.i); });
addEventListener('keydown', (e) => {
  if (at < 0) { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); begin(); } return; }
  if (e.key === 'ArrowRight') show(at + 1);
  else if (e.key === 'ArrowLeft') show(at - 1);
  else if (e.key === ' ') { e.preventDefault(); setPaused(!paused); }
  else if (e.key === 'f' || e.key === 'F') fullscreen();
});

// El cursor se esconde si no se mueve: en el televisor no estorba.
let idleTimer = 0;
addEventListener('mousemove', () => {
  document.body.classList.remove('idle');
  clearTimeout(idleTimer);
  idleTimer = setTimeout(() => document.body.classList.add('idle'), 2500);
});
