// La casa de la feria: la maqueta dibujada y los controles de la app, con los mismos pines que la placa
// (docs/GUIA-REUNION.md). Al abrir se maneja sola con órdenes de voz; en cuanto alguien toca algo, manda esa persona.
import { icon, start, toast, typeInto, sleep, whenVisible, reduced } from './comun.js?v=40c84dcf0e';
import { IC } from './iconos.js?v=40c84dcf0e';

const LIGHTS = { sala1: ['Luz sala 1', 10], sala2: ['Luz sala 2', 11], cocina: ['Luz cocina', 12], bano: ['Luz baño', 13], cuarto: ['Luz cuarto', 14], garaje: ['Luz garaje', 15] };
const DOORS = { garage: ['Portón del garaje', 0], principal: ['Puerta principal', 1], salon: ['Puerta del salón', 2], bano: ['Puerta del baño', 3], cuarto: ['Puerta del cuarto', 4] };
const BLINDS = { sala: ['Persiana sala', 5], cuarto: ['Persiana cuarto', 6], cocina1: ['Persiana cocina 1', 7], cocina2: ['Persiana cocina 2', 8] };
const WATCHED = ['garage', 'principal']; // lo que vigila la seguridad armada

const fresh = () => ({
  light: Object.fromEntries(Object.keys(LIGHTS).map((k) => [k, false])),
  door: Object.fromEntries(Object.keys(DOORS).map((k) => [k, false])),
  blind: Object.fromEntries(Object.keys(BLINDS).map((k) => [k, 100])),
  armed: false, alarm: false, siren: false, alarmBy: '',
});
let s = fresh();

// ---------------------------------------------------------------- El dibujo de la maqueta

// La posición va en un <g>: si el CSS anima el transform del dibujo, no le borra dónde está.
const ico = (name, x, y, size, cls = 'h-furn') =>
  `<g transform="translate(${x} ${y}) scale(${size / 1024})"><path class="${cls}" d="${IC[name]}"/></g>`;

function lamp(id, lx, ceil, floor, clip) {
  return `<g class="lamp" data-light="${id}">
    <polygon class="cone" points="${lx - 6},${ceil + 13} ${lx + 6},${ceil + 13} ${lx + 36},${floor} ${lx - 36},${floor}" fill="url(#cone)" clip-path="url(#${clip})"/>
    <line class="h-thin" x1="${lx}" y1="${ceil}" x2="${lx}" y2="${ceil + 7}"/>
    <path class="shade" d="M${lx - 3} ${ceil + 7}H${lx + 3}L${lx + 7} ${ceil + 13}H${lx - 7}Z"/>
    <circle class="bulb" cx="${lx}" cy="${ceil + 14.6}" r="2.4"/>
  </g>`;
}
function door(id, x, y, w, h, beam = false) {
  return `<g class="door" data-door="${id}">
    <rect class="doorway" x="${x}" y="${y}" width="${w}" height="${h}"/>
    ${beam ? `<rect class="beam" x="${x + 1}" y="${y + 1}" width="${w - 2}" height="${h - 1}"/>` : ''}
    <rect class="door-panel" x="${x}" y="${y}" width="${w}" height="${h}"/>
    <circle class="door-knob" cx="${x + w - 4}" cy="${y + h * .55}" r="1.4"/>
  </g>`;
}
function windowBlind(id, x, y, w, h) {
  let slats = '';
  for (let yy = y + 3; yy < y + h; yy += 3) slats += `<line x1="${x}" y1="${yy}" x2="${x + w}" y2="${yy}"/>`;
  return `<g data-blind="${id}">
    <rect class="window" x="${x}" y="${y}" width="${w}" height="${h}"/>
    <line class="mullion" x1="${x + w / 2}" y1="${y}" x2="${x + w / 2}" y2="${y + h}"/>
    <line class="mullion" x1="${x}" y1="${y + h / 2}" x2="${x + w}" y2="${y + h / 2}"/>
    <g class="blind"><rect x="${x}" y="${y}" width="${w}" height="${h}"/>${slats}</g>
    <rect x="${x - 2}" y="${y - 3}" width="${w + 4}" height="3" rx="1" fill="var(--text3)"/>
  </g>`;
}

// Los cuartos: arriba cuarto, baño y cocina; abajo garaje, entrada y sala.
const ROOMS = [
  { id: 'cuarto', name: 'Cuarto', x: 24, y: 82, w: 112, h: 88, lights: [['cuarto', 86]], tap: ['light', 'cuarto'] },
  { id: 'bano', name: 'Baño', x: 136, y: 82, w: 88, h: 88, lights: [['bano', 190]], tap: ['light', 'bano'] },
  { id: 'cocina', name: 'Cocina', x: 224, y: 82, w: 112, h: 88, lights: [['cocina', 280]], tap: ['light', 'cocina'] },
  { id: 'garaje', name: 'Garaje', x: 24, y: 170, w: 104, h: 92, lights: [['garaje', 76]], tap: ['door', 'garage'] },
  { id: 'entrada', name: 'Entrada', x: 128, y: 170, w: 68, h: 92, lights: [], tap: ['door', 'principal'] },
  { id: 'sala', name: 'Sala', x: 196, y: 170, w: 140, h: 92, lights: [['sala1', 246], ['sala2', 300]], tap: ['lights', ['sala1', 'sala2']] },
];

function houseSvg() {
  const rooms = ROOMS.map((r) => `<g class="room-g" data-room="${r.id}">
      <clipPath id="clip-${r.id}"><rect x="${r.x}" y="${r.y}" width="${r.w}" height="${r.h}"/></clipPath>
      <rect class="wash" x="${r.x}" y="${r.y}" width="${r.w}" height="${r.h}"/>
    </g>`).join('');
  const lamps = ROOMS.flatMap((r) => r.lights.map(([id, lx]) => lamp(id, lx, r.y, r.y + r.h, `clip-${r.id}`))).join('');
  const labels = ROOMS.map((r) => `<text class="h-label" x="${r.x + 6}" y="${r.y + 11}">${r.name}</text>`).join('');
  const hits = ROOMS.map((r) => `<rect class="room-hit" data-hit="${r.id}" x="${r.x}" y="${r.y}" width="${r.w}" height="${r.h}"><title>${r.name}</title></rect>`).join('');
  let gslats = '';
  for (let y = 198; y < 262; y += 8) gslats += `<line x1="30" y1="${y}" x2="122" y2="${y}"/>`;
  return `<svg viewBox="0 0 360 272" xmlns="http://www.w3.org/2000/svg">
    <defs>
      <linearGradient id="cone" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" style="stop-color:var(--glow);stop-opacity:.55"/>
        <stop offset="1" style="stop-color:var(--glow);stop-opacity:0"/>
      </linearGradient>
    </defs>
    <rect x="24" y="82" width="312" height="180" fill="var(--bg)"/>
    ${rooms}
    <!-- muebles -->
    ${ico('bed', 60, 128, 44)}${ico('bath', 174, 130, 40)}${ico('pot', 263, 134, 34)}${ico('couch', 228, 214, 52)}
    ${ico('car', 38, 196, 70)}
    ${windowBlind('cuarto', 32, 104, 28, 24)}${windowBlind('cocina1', 232, 104, 26, 24)}${windowBlind('cocina2', 302, 104, 26, 24)}${windowBlind('sala', 296, 194, 30, 26)}
    ${door('cuarto', 112, 124, 18, 46)}${door('bano', 144, 124, 18, 46)}${door('principal', 150, 212, 24, 50, true)}${door('salon', 204, 216, 18, 46)}
    ${lamps}
    <g class="garage" data-door="garage"><g class="gdoor"><rect x="30" y="190" width="92" height="72" rx="1"/>${gslats}</g></g>
    <!-- paredes, pisos y techo -->
    <path class="h-line" d="M24 262V82H336V262"/>
    <path class="h-line" d="M10 88 180 14 350 88"/>
    <path class="h-line" d="M268 51V32H282V58"/>
    <line class="h-thin" x1="24" y1="170" x2="336" y2="170"/>
    <line class="h-thin" x1="136" y1="82" x2="136" y2="170"/><line class="h-thin" x1="224" y1="82" x2="224" y2="170"/>
    <line class="h-thin" x1="128" y1="170" x2="128" y2="262"/><line class="h-thin" x1="196" y1="170" x2="196" y2="262"/>
    <line class="h-line" x1="0" y1="262" x2="360" y2="262"/>
    ${labels}
    <!-- la placa escondida en el techo, la sirena y el escudo -->
    ${ico('board', 98, 56, 20)}
    <circle class="ping" id="ping" cx="108" cy="66" r="12"/>
    <g class="rays"><line x1="166" y1="40" x2="161" y2="36"/><line x1="194" y1="40" x2="199" y2="36"/><line x1="180" y1="32" x2="180" y2="27"/></g>
    ${ico('siren', 170, 36, 20, 'siren-ic')}
    ${ico('shieldOn', 238, 58, 18, 'shield-ic')}
    <rect class="redwash" x="24" y="82" width="312" height="180"/>
    ${hits}
  </svg>`;
}

// ---------------------------------------------------------------- Lo que se ve

const $ = (id) => document.getElementById(id);
let house, consoleEl;
let demoOn = true;
let demoToken = 0;

function lightsOn() { return Object.values(s.light).filter(Boolean).length; }

function renderHouse() {
  const svg = house.querySelector('svg');
  for (const [id, on] of Object.entries(s.light)) svg.querySelector(`[data-light="${id}"]`)?.classList.toggle('on', on);
  for (const r of ROOMS) {
    const n = r.lights.filter(([id]) => s.light[id]).length;
    const g = svg.querySelector(`[data-room="${r.id}"]`);
    g.classList.toggle('lit', n === 1);
    g.classList.toggle('lit2', n >= 2);
  }
  for (const [id, open] of Object.entries(s.door)) svg.querySelector(`[data-door="${id}"]`).classList.toggle('open', open);
  for (const [id, v] of Object.entries(s.blind)) {
    svg.querySelector(`[data-blind="${id}"] .blind`).style.transform = `scaleY(${Math.max(0.06, 1 - v / 100)})`;
  }
  const sounding = s.alarm || s.siren;
  house.classList.toggle('alarm', sounding);
  house.classList.toggle('armed', s.armed && !sounding);
  $('house').closest('.house-card').classList.toggle('alarm', sounding);
  const mode = $('mode');
  mode.className = 'status' + (sounding ? ' alarm' : demoOn ? '' : s.armed ? ' armed' : ' you');
  mode.textContent = sounding ? '¡Alarma!' : demoOn ? 'Demostración' : s.armed ? 'Armada' : 'Tú mandas';
}

/** Cambia el contenido de [el] solo si cambió (así un toque nunca cae en un botón que se está rehaciendo). */
function put(el, html) {
  if (el._html !== html) { el._html = html; el.innerHTML = html; }
}

const ROOM_ROWS = [
  ['Entrada', 'door', [['door', 'principal']]],
  ['Sala', 'couch', [['light', 'sala1'], ['light', 'sala2'], ['door', 'salon'], ['blind', 'sala']]],
  ['Cocina', 'pot', [['light', 'cocina'], ['blind', 'cocina1'], ['blind', 'cocina2']]],
  ['Baño', 'bath', [['light', 'bano'], ['door', 'bano']]],
  ['Cuarto', 'bed', [['light', 'cuarto'], ['door', 'cuarto'], ['blind', 'cuarto']]],
  ['Garaje', 'garage', [['light', 'garaje'], ['door', 'garage']]],
];

/** Los controles se arman una vez; después solo cambia lo que dice cada uno. */
function buildControls() {
  $('scenes').innerHTML = Object.entries(SCENES).map(([key, [name, ic]]) => `<button class="scene" data-scene="${key}">${icon(ic)}<b>${name}</b></button>`).join('');
  $('all-lights').innerHTML = `<div class="row"><span class="slot" id="al-ic"></span><span class="t"><b>Todas las luces</b><span class="small" id="al-sub"></span></span>
    <button class="switch" role="switch" aria-label="Todas las luces" data-all id="al-sw"></button></div>`;
  $('security').innerHTML = `<div class="top"><span class="slot" id="sec-ic"></span><div><span class="eyebrow">Seguridad</span><h3 id="sec-title"></h3></div></div>
    <p class="small" id="sec-text"></p>
    <div class="btns"><button class="pill sm" data-arm id="sec-arm"></button><button class="pill sm danger" data-siren id="sec-siren"></button></div>`;
  $('rooms').innerHTML = ROOM_ROWS.map(([name, ic, items]) => `<div class="room">${icon(ic)}<b>${name}</b><div class="chips">${
    items.map(([kind, id]) => `<button class="chip ${kind}" data-kind="${kind}" data-id="${id}"></button>`).join('')}</div></div>`).join('');
}

function renderControls() {
  const n = lightsOn(), total = Object.keys(LIGHTS).length;
  put($('al-ic'), icon(n ? 'lightOn' : 'light'));
  put($('al-sub'), n === 0 ? 'Todas apagadas' : n === total ? 'Todas prendidas' : `${n} de ${total} prendidas`);
  $('al-sw').setAttribute('aria-checked', n > 0);

  const sounding = s.alarm || s.siren, disarm = s.armed || s.alarm;
  const sec = $('security');
  sec.classList.toggle('alarm', sounding);
  sec.classList.toggle('armed', s.armed && !sounding);
  put($('sec-ic'), icon(disarm || sounding ? 'shieldOn' : 'shield'));
  put($('sec-title'), s.alarm ? '¡Alarma!' : s.siren ? 'Sirena sonando' : s.armed ? 'Armada' : 'Desarmada');
  put($('sec-text'), s.alarm ? `Se abrió ${s.alarmBy}. La sirena suena hasta que la desarmes.`
    : s.armed ? 'Vigila el garaje y la puerta principal. Abre uno y verás.' : 'Ármala para vigilar el garaje y la puerta principal.');
  const arm = $('sec-arm');
  arm.classList.toggle('primary', !disarm);
  put(arm, disarm ? 'Desarmar' : 'Armar');
  const siren = $('sec-siren');
  siren.classList.toggle('on', s.siren);
  put(siren, icon(s.siren ? 'sirenOn' : 'siren') + 'Sirena');

  for (const b of document.querySelectorAll('.chip')) {
    const { kind, id } = b.dataset;
    let on, label, ic, extra = '';
    if (kind === 'light') {
      on = s.light[id]; label = `${LIGHTS[id][0]}: ${on ? 'prendida' : 'apagada'}`; ic = on ? 'lightOn' : 'light';
    } else if (kind === 'door') {
      const g = id === 'garage';
      on = s.door[id]; label = `${DOORS[id][0]}: ${on ? 'abierta' : 'cerrada'}`; ic = g ? (on ? 'garageOpen' : 'garage') : (on ? 'doorOpen' : 'door');
    } else {
      const v = s.blind[id];
      on = v > 0; label = `${BLINDS[id][0]}: ${v} %`; ic = on ? 'blindOpen' : 'blind';
      if (v !== 100 && v !== 0) extra = `<span class="pct">${v}</span>`;
    }
    b.classList.toggle('on', on);
    b.setAttribute('aria-pressed', on);
    b.setAttribute('aria-label', label);
    put(b, icon(ic) + extra);
  }
}

function render() {
  renderHouse();
  renderControls();
}

// ---------------------------------------------------------------- Lo que se manda a la placa

let consoleQueue = Promise.resolve();
/** Escribe en la consola lo que viaja (→ V10:1) y, al rato, que la placa lo confirmó (✓). */
function send(pin, value, what) {
  const ping = document.getElementById('ping');
  ping.classList.remove('go');
  void ping.getBoundingClientRect();
  ping.classList.add('go');
  consoleQueue = consoleQueue.then(async () => {
    consoleEl.className = 'msg new';
    consoleEl.innerHTML = `→ <b>V${pin}:${value}</b>`;
    await sleep(reduced ? 0 : 220);
    consoleEl.className = 'msg new';
    consoleEl.innerHTML = `<span class="ok">✓</span> <b>V${pin}:${value}</b> · ${what}`;
  });
}

function setLight(id, on) {
  if (s.light[id] === on) return;
  s.light[id] = on;
  send(LIGHTS[id][1], on ? 1 : 0, `${LIGHTS[id][0]} ${on ? 'prendida' : 'apagada'}`);
}
let alarmTimer = 0;
function setDoor(id, open) {
  if (s.door[id] === open) return;
  s.door[id] = open;
  send(DOORS[id][1], open ? 1 : 0, `${DOORS[id][0]} ${open ? 'abierta' : 'cerrada'}`);
  if (open && s.armed && WATCHED.includes(id)) {
    // En la placa espera 5 s (desde casa-1.2); aquí, 3 para no aburrir.
    clearTimeout(alarmTimer);
    toast(`Seguridad armada: se abrió ${id === 'garage' ? 'el portón' : 'la puerta principal'}…`);
    alarmTimer = setTimeout(() => {
      if (!s.armed || !WATCHED.some((d) => s.door[d])) return;
      s.alarm = true;
      s.alarmBy = id === 'garage' ? 'el portón del garaje' : 'la puerta principal';
      send(9, 1, 'Sirena sonando');
      navigator.vibrate?.([300, 150, 300, 150, 300]);
      render();
    }, 3000);
  }
}
function setBlind(id, v) {
  if (s.blind[id] === v) return;
  s.blind[id] = v;
  send(BLINDS[id][1], v, `${BLINDS[id][0]} al ${v} %`);
}
function setArmed(on) {
  clearTimeout(alarmTimer);
  s.armed = on;
  if (!on) { s.alarm = false; s.siren = false; }
  send(17, on ? 1 : 0, on ? 'Seguridad armada' : 'Seguridad desarmada');
}
function allLights(on) {
  for (const id of Object.keys(LIGHTS)) s.light[id] = on;
  send(16, on ? 1 : 0, on ? 'Todas las luces prendidas' : 'Todas las luces apagadas');
}
function closeAll() {
  for (const id of Object.keys(DOORS)) s.door[id] = false;
  for (const id of Object.keys(BLINDS)) s.blind[id] = 0;
}

const SCENES = {
  night: ['Buenas noches', 'night', () => { closeAll(); allLights(false); setArmed(true); }],
  leave: ['Me voy', 'leave', () => { closeAll(); allLights(false); setArmed(true); }],
  arrive: ['Ya llegué', 'arrive', () => { setArmed(false); setLight('sala1', true); setLight('sala2', true); }],
};

// ---------------------------------------------------------------- La voz y la demostración

const VOICE = [
  ['Prende las luces de la sala', () => { setLight('sala1', true); setLight('sala2', true); }],
  ['Abre el portón', () => setDoor('garage', true)],
  ['Prende la luz de la cocina', () => setLight('cocina', true)],
  ['Pon la persiana de la sala a la mitad', () => setBlind('sala', 50)],
  ['Abre la puerta del baño', () => setDoor('bano', true)],
  ['Buenas noches', () => SCENES.night[2]()],
  ['Ya llegué', () => SCENES.arrive[2]()],
  ['Apaga todas las luces', () => allLights(false)],
  ['Sube todo', () => { for (const id of Object.keys(BLINDS)) setBlind(id, 100); }],
];
const TRY = [1, 2, 3, 5, 6, 7]; // las que se ofrecen como botones

let visible = true;
/** Como la voz de la app: se escucha la frase (con el micrófono prendido) y, al terminar, se manda a la placa. */
async function say(text, run, token) {
  const feed = $('feed');
  await consoleQueue;
  feed.classList.add('listening');
  $('feed-ic').innerHTML = icon('micFill');
  consoleEl.className = 'msg said';
  const ok = await typeInto(consoleEl, `«${text}»`, () => token !== demoToken);
  feed.classList.remove('listening');
  $('feed-ic').innerHTML = icon('terminal');
  if (!ok) return false;
  consoleEl.innerHTML = `«${text}»`;
  await sleep(reduced ? 0 : 350);
  if (token !== demoToken) return false;
  run();
  render();
  return true;
}

async function demo() {
  const token = ++demoToken;
  demoOn = true;
  $('replay').hidden = true;
  s = fresh();
  render();
  await sleep(900);
  for (let i = 0; token === demoToken; i = (i + 1) % VOICE.length) {
    while (!visible && token === demoToken) await sleep(400);
    if (token !== demoToken) return;
    await say(VOICE[i][0], VOICE[i][1], token);
    await sleep(reduced ? 2600 : 1900);
  }
}

function takeOver() {
  if (!demoOn) return;
  demoOn = false;
  demoToken++;
  $('feed').classList.remove('listening');
  $('feed-ic').innerHTML = icon('terminal');
  $('replay').hidden = false;
  toast('Ahora mandas tú: toca lo que quieras');
}

// ---------------------------------------------------------------- Toques

function onTap(e) {
  const t = e.target.closest('button, .room-hit');
  if (!t) return;
  if (t.id === 'replay') { demo(); return; }
  takeOver();
  if (t.dataset.kind) {
    const { kind, id } = t.dataset;
    if (kind === 'light') setLight(id, !s.light[id]);
    if (kind === 'door') setDoor(id, !s.door[id]);
    if (kind === 'blind') setBlind(id, s.blind[id] > 0 ? 0 : 100);
    render();
  } else if ('all' in t.dataset) {
    allLights(lightsOn() === 0);
    render();
  } else if ('arm' in t.dataset) {
    setArmed(!(s.armed || s.alarm));
    render();
  } else if ('siren' in t.dataset) {
    s.siren = !s.siren;
    send(9, s.siren ? 1 : 0, s.siren ? 'Sirena sonando' : 'Sirena apagada');
    if (s.siren) navigator.vibrate?.(200);
    render();
  } else if (t.dataset.scene) {
    const [, , run] = SCENES[t.dataset.scene];
    run();
    render();
    t.classList.add('flash');
    setTimeout(() => t.classList.remove('flash'), 450);
  } else if (t.dataset.say) {
    const [text, run] = VOICE[+t.dataset.say];
    document.querySelectorAll('.phrase').forEach((p) => p.classList.toggle('on', p === t));
    say(text, run, ++demoToken).then(() => setTimeout(() => t.classList.remove('on'), 600));
  } else if (t.dataset.hit) {
    const room = ROOMS.find((r) => r.id === t.dataset.hit);
    const [kind, what] = room.tap;
    if (kind === 'light') setLight(what, !s.light[what]);
    if (kind === 'door') setDoor(what, !s.door[what]);
    if (kind === 'lights') { const on = !what.some((id) => s.light[id]); what.forEach((id) => setLight(id, on)); }
    render();
  }
}

// ---------------------------------------------------------------- Arranque

start();
house = $('house');
house.innerHTML = houseSvg();
consoleEl = $('console');
buildControls();
$('phrases').innerHTML = TRY.map((i) => `<button class="phrase" data-say="${i}">«${VOICE[i][0]}»</button>`).join('');
render();
document.querySelector('.try').addEventListener('click', onTap);
whenVisible(document.querySelector('.house-card'), (v) => { visible = v; });
demo();
