// El robot de la feria: sus ojos, la hoja donde escribe (con las letras de la placa, lib/models/letras.dart) y el
// volante. Todo se mueve con un solo reloj (requestAnimationFrame) y lo que no se ve no se dibuja.
import { start, typeInto, sleep, whenVisible, reduced } from './comun.js?v=9905b203de';
import { ANCHO, ALTO, ESPACIO, MAX_LETRAS, TABLA } from './letras.js?v=9905b203de';

const $ = (id) => document.getElementById(id);
const NS = 'http://www.w3.org/2000/svg';
const el = (tag, attrs = {}, parent) => {
  const e = document.createElementNS(NS, tag);
  for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
  parent?.append(e);
  return e;
};
const ease = (v, to, k) => v + (to - v) * k;
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

// ================================================================ Los ojos

/** Dos pantallitas de 128 × 64 puntos, como cara.h: un ojo en cada una, que parpadea, mira y se alegra. */
class Eyes {
  constructor(host) {
    host.innerHTML = '<div class="screen"><canvas width="128" height="64"></canvas></div>'.repeat(2);
    this.ctx = [...host.querySelectorAll('canvas')].map((c) => c.getContext('2d', { willReadFrequently: true }));
    this.lx = 0; this.ly = 0; this.tx = 0; this.ty = 0;
    this.blink = 0; this.happy = 0; this.toHappy = 0; this.scale = 1;
    this.t = 0; this.nextBlink = 900; this.blinkUntil = 0; this.nextLook = 600; this.holdUntil = 0; this.happyUntil = 0;
    this.visible = true;
    whenVisible(host, (v) => { this.visible = v; });
  }
  /** Que mire hacia (x, y), de −1 a 1, por un rato (si no, mira solo). */
  look(x, y, ms = 900) { this.tx = x; this.ty = y; this.holdUntil = this.t + ms; }
  smile(ms = 1400) { this.happyUntil = this.t + ms; }
  update(dt) {
    this.t += dt;
    if (this.t > this.nextBlink) {
      this.blinkUntil = this.t + 130;
      this.nextBlink = this.t + (Math.random() < .18 ? 260 : 2000 + Math.random() * 3200); // a veces dos seguidos
    }
    if (this.t > this.holdUntil && this.t > this.nextLook) {
      const r = Math.random();
      this.tx = r < .3 ? 0 : (Math.random() * 2 - 1) * .9;
      this.ty = Math.random() < .7 ? 0 : (Math.random() * 2 - 1) * .7;
      this.nextLook = this.t + 1100 + Math.random() * 2200;
      if (Math.random() < .14) this.smile(1600);
    }
    const k = (base) => 1 - Math.pow(1 - base, dt / 33);
    this.blink = ease(this.blink, this.t < this.blinkUntil ? 1 : 0, k(.5));
    this.happy = ease(this.happy, this.t < this.happyUntil ? 1 : 0, k(.18));
    this.lx = ease(this.lx, this.tx, k(.26));
    this.ly = ease(this.ly, this.ty, k(.26));
  }
  draw() {
    if (!this.visible) return;
    for (let i = 0; i < 2; i++) {
      const side = i === 0 ? -1 : 1, c = this.ctx[i];
      c.clearRect(0, 0, 128, 64);
      const toward = Math.sign(this.lx) === side ? .12 : -.06;   // el ojo del lado al que mira, un poco más grande
      const size = 50 * (1 + toward * Math.min(1, Math.abs(this.lx) * 2));
      const h = Math.max(2, size * (1 - this.blink));
      const cx = 64 + this.lx * 26, cy = 32 + this.ly * 7 + (size - h) * .15;
      const x = cx - size / 2, y = cy - h / 2;
      c.fillStyle = '#8FDFFF';
      rrect(c, x, y, size, h, Math.min(h / 2, 12 + 6 * this.happy));
      if (this.happy > .02) {                                      // contento: la parte de abajo se curva
        c.globalCompositeOperation = 'destination-out';
        rrect(c, x - 6, y + h - h * .5 * this.happy, size + 12, h + 4, 18);
        c.globalCompositeOperation = 'source-over';
      }
      // Una pantalla OLED no tiene grises: cada punto está prendido o apagado.
      const img = c.getImageData(0, 0, 128, 64), d = img.data;
      for (let p = 3; p < d.length; p += 4) d[p] = d[p] > 110 ? 255 : 0;
      c.putImageData(img, 0, 0);
    }
  }
}
function rrect(c, x, y, w, h, r) {
  r = Math.max(0, Math.min(r, w / 2, h / 2));
  c.beginPath();
  c.moveTo(x + r, y);
  c.arcTo(x + w, y, x + w, y + h, r);
  c.arcTo(x + w, y + h, x, y + h, r);
  c.arcTo(x, y + h, x, y, r);
  c.arcTo(x, y, x + w, y, r);
  c.closePath();
  c.fill();
}

// ================================================================ Escribir

const SIN_TILDE = { 'Á': 'A', 'É': 'E', 'Í': 'I', 'Ó': 'O', 'Ú': 'U', 'Ü': 'U' };
/** Como Letras.normalizar de la app: mayúsculas sin tildes (la Ñ sí), solo lo que el robot sabe dibujar. */
function normalizar(texto) {
  let out = '';
  for (const ch of texto.toUpperCase()) {
    const c = SIN_TILDE[ch] ?? ch;
    if (c in TABLA) out += c;
  }
  out = out.trim();
  return out.length > MAX_LETRAS ? out.slice(0, MAX_LETRAS).trimEnd() : out;
}
const trazos = (letra) => (TABLA[letra] || '').split('|').filter(Boolean).map((t) => t.trim().split(' ').map((p) => p.split(',').map(Number)));

const PAPER_RATIO = 2.4;
class Writer {
  constructor(host) {
    this.host = host;
    this.job = 0;
    this.busy = false;
    this.layout('HOLA');
  }
  /** La hoja para [text]: las letras centradas, con su cuadrícula y la línea de abajo. */
  layout(text) {
    const n = Math.max(text.length, 4);
    const wide = n * (ANCHO + ESPACIO) - ESPACIO;
    const W = Math.max(wide + 8, (ALTO + 8) * PAPER_RATIO), H = W / PAPER_RATIO;
    this.ox = (W - (text.length * (ANCHO + ESPACIO) - ESPACIO)) / 2;
    this.base = H / 2 + ALTO / 2;
    const svg = el('svg', { viewBox: `0 0 ${W} ${H}`, role: 'img', 'aria-label': 'La hoja donde escribe el robot' });
    el('rect', { class: 'paper', x: .3, y: .3, width: W - .6, height: H - .6, rx: .6 }, svg);
    const grid = el('g', { class: 'grid' }, svg);
    for (let x = 2; x < W; x += 2) el('line', { x1: x, y1: .3, x2: x, y2: H - .3 }, grid);
    for (let y = 2; y < H; y += 2) el('line', { x1: .3, y1: y, x2: W - .3, y2: y }, grid);
    el('line', { class: 'baseline', x1: 1.5, y1: this.base + 1.2, x2: W - 1.5, y2: this.base + 1.2 }, svg);
    this.travelG = el('g', {}, svg);
    this.inkG = el('g', {}, svg);
    this.bot = el('g', { class: 'bot' }, svg);
    el('rect', { class: 'wheel', x: -1.5, y: -.7, width: .45, height: 1.4, rx: .15 }, this.bot);
    el('rect', { class: 'wheel', x: 1.05, y: -.7, width: .45, height: 1.4, rx: .15 }, this.bot);
    el('rect', { class: 'body', x: -1.1, y: -1.2, width: 2.2, height: 2.4, rx: .7 }, this.bot);
    const eyes = el('g', { class: 'eyes' }, this.bot);
    el('rect', { x: -.65, y: -1.0, width: .45, height: .4, rx: .12 }, eyes);
    el('rect', { x: .2, y: -1.0, width: .45, height: .4, rx: .12 }, eyes);
    el('circle', { class: 'pen', cx: 0, cy: 0, r: .38 }, this.bot);
    this.host.replaceChildren(svg);
    this.W = W; this.H = H;
    this.pos = [1.6, H - 1.6]; this.angle = 0;
    this.placeBot();
  }
  at(x, y) { return [this.ox + x, this.base - y]; }
  placeBot() { this.bot.setAttribute('transform', `translate(${this.pos[0]} ${this.pos[1]}) rotate(${this.angle})`); }

  stop() { this.job++; this.busy = false; this.bot.classList.remove('down'); }

  /** Dibuja [text] como el robot: va a cada trazo con el lápiz arriba, lo baja, traza y lo sube. */
  async write(text, onProgress) {
    const job = ++this.job;
    this.busy = true;
    this.layout(text);
    const total = [...text].filter((c) => TABLA[c]).length;
    let drawn = 0;
    const alive = () => job === this.job;
    const move = async (to, speed, line) => {
      const [x0, y0] = this.pos, dx = to[0] - x0, dy = to[1] - y0, dist = Math.hypot(dx, dy);
      if (dist < 1e-3) return true;
      const target = Math.atan2(dx, -dy) * 180 / Math.PI;
      let diff = ((target - this.angle + 540) % 360) - 180;
      this.angle += diff;   // el robot gira hacia donde va (sin animar: ya va rápido)
      const ms = (dist / speed) * 1000;
      const t0 = performance.now();
      for (;;) {
        if (!alive()) return false;
        const k = reduced ? 1 : Math.min(1, (performance.now() - t0) / ms);
        this.pos = [x0 + dx * k, y0 + dy * k];
        line?.(this.pos);
        this.placeBot();
        if (k >= 1) return true;
        await new Promise(requestAnimationFrame);
      }
    };
    const pen = async (down) => {
      this.bot.classList.toggle('down', down);
      if (!reduced) await sleep(140);
      return alive();
    };
    for (let i = 0; i < text.length; i++) {
      const strokes = trazos(text[i]);
      if (!strokes.length) continue;
      drawn++;
      onProgress(drawn, total);
      const dx = i * (ANCHO + ESPACIO);
      const group = el('g', {}, this.inkG);
      for (const s of strokes) {
        const pts = s.map(([x, y]) => this.at(dx + x, y));
        // Ir al comienzo del trazo con el lápiz arriba (se ve la línea punteada por donde pasó).
        const travel = el('polyline', { class: 'travel', points: `${this.pos}` }, this.travelG);
        const tpts = [this.pos.join(',')];
        if (!(await move(pts[0], 30, (p) => travel.setAttribute('points', [...tpts, p.join(',')].join(' '))))) return false;
        if (!(await pen(true))) return false;
        if (pts.length === 1) {
          el('circle', { class: 'dot', cx: pts[0][0], cy: pts[0][1], r: .24 }, group);
        } else {
          const ink = el('polyline', { class: 'ink now', points: pts[0].join(',') }, group);
          const done = [pts[0].join(',')];
          for (const p of pts.slice(1)) {
            if (!(await move(p, 14, (q) => ink.setAttribute('points', [...done, q.join(',')].join(' '))))) return false;
            done.push(p.join(','));
          }
        }
        if (!(await pen(false))) return false;
      }
      group.querySelectorAll('.now').forEach((e) => e.classList.remove('now'));
    }
    await move([this.W - 1.6, this.H - 1.6], 30);
    this.busy = false;
    return alive();
  }
}

// ================================================================ Manejar

class Driver {
  constructor(host, face) {
    this.face = face;
    this.W = 300; this.H = 170;
    const svg = el('svg', { viewBox: `0 0 ${this.W} ${this.H}`, role: 'img', 'aria-label': 'La pista: el robot visto desde arriba' });
    const tile = el('g', { class: 'tile' }, svg);
    for (let x = 20; x < this.W; x += 20) el('line', { x1: x, y1: 0, x2: x, y2: this.H }, tile);
    for (let y = 10; y < this.H; y += 20) el('line', { x1: 0, y1: y, x2: this.W, y2: y }, tile);
    this.track = el('polyline', { class: 'track', points: '' }, svg);
    this.bot = el('g', { class: 'bot' }, svg);
    const s = 11;   // el robot visto de arriba, en unidades de la pista
    el('rect', { class: 'wheel', x: -1.45 * s, y: -.65 * s, width: .42 * s, height: 1.3 * s, rx: .15 * s }, this.bot);
    el('rect', { class: 'wheel', x: 1.03 * s, y: -.65 * s, width: .42 * s, height: 1.3 * s, rx: .15 * s }, this.bot);
    el('rect', { class: 'body', x: -1.05 * s, y: -1.2 * s, width: 2.1 * s, height: 2.4 * s, rx: .7 * s, 'stroke-width': 1 }, this.bot);
    const eyes = el('g', { class: 'eyes' }, this.bot);
    el('rect', { x: -.62 * s, y: -1.0 * s, width: .44 * s, height: .38 * s, rx: .12 * s }, eyes);
    el('rect', { x: .18 * s, y: -1.0 * s, width: .44 * s, height: .38 * s, rx: .12 * s }, eyes);
    el('circle', { class: 'pen', cx: 0, cy: 0, r: .34 * s, 'stroke-width': .6 }, this.bot);
    host.replaceChildren(svg);
    this.x = this.W / 2; this.y = this.H / 2 + 20; this.a = 0;
    this.jx = 0; this.jy = 0;        // el volante, de −1 a 1 (y negativa = adelante)
    this.cmd = null;                 // una orden de voz en curso
    this.pts = [];
    this.auto = true;                // mientras nadie toca, el volante se mueve solo
    this.visible = true;
    whenVisible(host, (v) => { this.visible = v; });
  }
  order(kind) {
    this.auto = false;
    if (kind === 'para') { this.cmd = null; return; }
    this.cmd = kind === 'adelante' || kind === 'atras'
      ? { kind, left: 34, dir: kind === 'adelante' ? 1 : -1 }
      : { kind, left: 90, dir: kind === 'derecha' ? 1 : -1 };
  }
  update(dt, t) {
    const s = dt / 1000;
    let v = 0, w = 0;
    if (this.cmd) {
      const c = this.cmd;
      if (c.kind === 'adelante' || c.kind === 'atras') {
        const step = Math.min(c.left, 55 * s);
        v = c.dir * step / s; c.left -= step;
      } else {
        const step = Math.min(c.left, 140 * s);
        w = c.dir * step / s; c.left -= step;
      }
      if (c.left <= 0) this.cmd = null;
      this.face.look(w ? Math.sign(w) : 0, v < 0 ? .8 : 0, 400);
    } else {
      if (this.auto && this.visible) {
        // De muestra: persigue un punto que dibuja un ocho por la pista, así nunca se queda contra un borde.
        const T = t / 1000;
        const tx = this.W / 2 + Math.sin(T * .5) * (this.W / 2 - 42), ty = this.H / 2 + Math.sin(T) * (this.H / 2 - 34);
        const want = Math.atan2(tx - this.x, -(ty - this.y)) * 180 / Math.PI;
        const diff = ((want - this.a + 540) % 360) - 180;
        this.jx = clamp(diff / 55, -1, 1);
        this.jy = Math.hypot(tx - this.x, ty - this.y) < 8 ? -.3 : -.7;
      }
      v = -this.jy * 70;
      w = this.jx * 150 * (this.jy > .2 ? -1 : 1);
      if (Math.abs(this.jx) > .15 || Math.abs(this.jy) > .15) this.face.look(Math.abs(this.jx) > .25 ? Math.sign(this.jx) * Math.min(1, Math.abs(this.jx) * 1.4) : 0, this.jy > .2 ? .8 : 0, 300);
    }
    this.a += w * s;
    const r = this.a * Math.PI / 180;
    const m = 14;
    this.x = clamp(this.x + Math.sin(r) * v * s, m, this.W - m);
    this.y = clamp(this.y - Math.cos(r) * v * s, m, this.H - m);
    const last = this.pts[this.pts.length - 1];
    if (!last || Math.hypot(last[0] - this.x, last[1] - this.y) > 2.5) {
      this.pts.push([this.x, this.y]);
      if (this.pts.length > 260) this.pts.shift();
    }
    this.state = this.cmd ? { adelante: 'Adelante', atras: 'Atrás', derecha: 'Girando a la derecha', izquierda: 'Girando a la izquierda' }[this.cmd.kind]
      : Math.abs(v) < 2 && Math.abs(w) < 5 ? 'Quieto'
        : Math.abs(v) < 8 ? (w > 0 ? 'Girando a la derecha' : 'Girando a la izquierda')
          : (v > 0 ? 'Adelante' : 'Atrás') + (Math.abs(this.jx) > .3 ? (this.jx > 0 ? ' y a la derecha' : ' y a la izquierda') : '');
  }
  draw() {
    if (!this.visible) return;
    this.bot.setAttribute('transform', `translate(${this.x.toFixed(1)} ${this.y.toFixed(1)}) rotate(${this.a.toFixed(1)})`);
    this.track.setAttribute('points', this.pts.map((p) => `${p[0].toFixed(1)},${p[1].toFixed(1)}`).join(' '));
  }
}

/** El volante: se arrastra el botón del centro; al soltarlo vuelve solo. */
function stick(host, knob, driver, onTouch) {
  let held = false;
  const R = () => host.clientWidth / 2 - knob.clientWidth / 2;
  const set = (x, y) => {
    knob.style.transform = `translate(${x}px, ${y}px)`;
    driver.jx = x / R(); driver.jy = y / R();
  };
  const move = (e) => {
    const b = host.getBoundingClientRect();
    let x = e.clientX - (b.left + b.width / 2), y = e.clientY - (b.top + b.height / 2);
    const d = Math.hypot(x, y), r = R();
    if (d > r) { x *= r / d; y *= r / d; }
    set(x, y);
  };
  host.addEventListener('pointerdown', (e) => {
    held = true;
    onTouch();
    host.setPointerCapture(e.pointerId);
    host.classList.add('held');
    move(e);
  });
  host.addEventListener('pointermove', (e) => { if (held) move(e); });
  const up = () => { held = false; host.classList.remove('held'); set(0, 0); };
  host.addEventListener('pointerup', up);
  host.addEventListener('pointercancel', up);
  // Con el teclado: flechas.
  host.tabIndex = 0;
  const keys = { ArrowUp: [0, -1], ArrowDown: [0, 1], ArrowLeft: [-1, 0], ArrowRight: [1, 0] };
  host.addEventListener('keydown', (e) => { const k = keys[e.key]; if (!k) return; e.preventDefault(); onTouch(); set(k[0] * R(), k[1] * R()); });
  host.addEventListener('keyup', (e) => { if (keys[e.key]) set(0, 0); });
  return { showAuto(jx, jy) { if (!held) knob.style.transform = `translate(${jx * R()}px, ${jy * R()}px)`; } };
}

// ================================================================ Arranque

start();
const heroFace = new Eyes($('face-hero'));
const driveFace = new Eyes($('face-drive'));
const writer = new Writer($('sheet'));
const driver = new Driver($('field'), driveFace);
const wheel = stick($('stick'), $('knob'), driver, () => { driver.auto = false; driver.cmd = null; });

// --- Escribir
const form = $('write-form'), input = $('text'), btn = $('write-btn'), progress = $('progress'), hint = $('write-hint');
function setBusy(busy) {
  btn.classList.toggle('primary', !busy);
  btn.classList.toggle('danger', busy);
  btn.querySelector('span').textContent = busy ? 'Parar' : 'Escribir';
}
async function runWrite(raw) {
  const text = normalizar(raw);
  if (!text) {
    hint.textContent = 'Escribe letras o números: el robot no sabe dibujar esos signos.';
    hint.classList.add('warn');
    return;
  }
  hint.classList.remove('warn');
  hint.textContent = text !== raw.toUpperCase().trim() ? `Va a escribir «${text}» (sin tildes ni signos que no sabe).` : 'Letras, números y signos simples, hasta 24. Prueba tu nombre.';
  setBusy(true);
  progress.className = 'progress busy';
  heroFace.smile(900);
  const ok = await writer.write(text, (n, total) => { progress.textContent = `Letra ${n} de ${total}`; });
  if (!ok) return;
  setBusy(false);
  progress.className = 'progress done';
  progress.textContent = '¡Listo!';
}
form.addEventListener('submit', (e) => {
  e.preventDefault();
  if (writer.busy) {
    writer.stop();
    setBusy(false);
    progress.className = 'progress';
    progress.textContent = 'Parado';
    return;
  }
  input.blur();
  runWrite(input.value || 'HOLA');
});
let wroteOnce = false;
whenVisible($('sheet'), (v) => {
  if (v && !wroteOnce) { wroteOnce = true; setTimeout(() => { if (!writer.busy) runWrite('HOLA'); }, 500); }
});

// --- La voz
const ORDERS = [['Adelante', 'adelante'], ['Gira a la derecha', 'derecha'], ['Gira a la izquierda', 'izquierda'], ['Atrás', 'atras'], ['Para', 'para']];
$('phrases').innerHTML = ORDERS.map(([t, k]) => `<button class="phrase" data-order="${k}">«${t}»</button>`).join('');
let sayToken = 0;
$('phrases').addEventListener('click', async (e) => {
  const b = e.target.closest('[data-order]');
  if (!b) return;
  const token = ++sayToken;
  const [text] = ORDERS.find(([, k]) => k === b.dataset.order);
  document.querySelectorAll('.phrase').forEach((p) => p.classList.toggle('on', p === b));
  const voice = $('voice'), result = $('result');
  driver.auto = false;
  driver.jx = driver.jy = 0;
  $('knob').style.transform = '';
  result.classList.remove('show');
  voice.classList.add('listening');
  $('voice-label').textContent = 'Escuchando…';
  const ok = await typeInto($('said'), `«${text}»`, () => token !== sayToken);
  if (!ok) return;
  voice.classList.remove('listening');
  $('voice-label').textContent = 'O dile';
  driver.order(b.dataset.order);
  result.classList.add('show');
  await sleep(700);
  if (token === sayToken) b.classList.remove('on');
});

// --- El reloj
let last = performance.now();
function frame(now) {
  const dt = Math.min(64, now - last);
  last = now;
  heroFace.update(dt); heroFace.draw();
  driver.update(dt, now);
  driveFace.update(dt); driveFace.draw();
  driver.draw();
  if (driver.auto) wheel.showAuto(driver.jx, driver.jy);
  $('drive-state').textContent = driver.state;
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
