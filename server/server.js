#!/usr/bin/env node
/**
 * FNF Online - servidor (FNFVSliceServer)
 * Compatible con el mod "FNF Online" 1.3.0 (PROTOCOL 24) para FNF V-Slice.
 *
 * - Sin dependencias: solo Node.js >= 18 (http, crypto, fs).
 * - El cliente habla por HTTP con long-polling:  POST /poll  {sid, out:[...]}  ->  {sid, msgs:[...], now}
 * - Otras rutas: POST /auth, GET /online, GET /leaderboard, /modchunk /modstatus /modfile /modprep
 *
 * MODIFICADO por D-Engine (basado en el servidor original, licencia Apache-2.0):
 *   + subida/descarga de mods solo con sesion iniciada, dueño por mod (nadie sobrescribe el mod de otro), cupo de disco y caducidad
 *   + salas publicas (rooms_list / room_info), jugadores buscando partida
 *   + relevo de voz (mensaje 'voice') entre jugadores de una sala o partida
 *   + long-poll real ({wait:true} en /poll) para menos latencia
 *
 * Variables de entorno:
 *   PORT         puerto (default 7777; Render/Railway/Fly lo ponen solos)
 *   DATA_DIR     carpeta donde se guarda db.json (default ./data)
 *   OWNER_NAME   nombre de la cuenta que sera OWNER (admin). Si no se pone, la primera cuenta creada.
 *   PROTOCOL     version de protocolo que se acepta (default 24)
 *   MAX_STORAGE_MB   cupo de disco para mods (default 1024)
 *   MOD_TTL_DAYS     dias que se conserva un mod subido (default 7)
 *   NAME_CHANGE_DAYS dias entre cambios de nombre (default 30)
 */
'use strict';
const http = require('http');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

const PORT = parseInt(process.env.PORT || '7777', 10);
const DATA_DIR = process.env.DATA_DIR || path.join(__dirname, 'data');
const PROTOCOL = parseInt(process.env.PROTOCOL || '24', 10);
const OWNER_NAME = (process.env.OWNER_NAME || '').toLowerCase();
const SESSION_TTL = 90 * 1000;       // sin poll durante 90s => sesion muerta (en match se conserva ese tiempo)
const PICK_TIME = 100 * 1000;        // el cliente da 90s para elegir cancion
const MAX_BODY = 12 * 1024 * 1024;   // chunks de mods
const STARTED = Date.now();
const MAX_STORAGE = parseInt(process.env.MAX_STORAGE_MB || '1024', 10) * 1048576;
const MOD_TTL = parseInt(process.env.MOD_TTL_DAYS || '7', 10) * 86400e3;
const NAME_CHANGE_MS = parseInt(process.env.NAME_CHANGE_DAYS || '30', 10) * 86400e3;
if (!OWNER_NAME) console.warn('AVISO: OWNER_NAME no esta definido. La PRIMERA cuenta que se registre sera OWNER (admin). Define OWNER_NAME antes de abrir el servidor al publico.');

fs.mkdirSync(DATA_DIR, { recursive: true });
const MODS_DIR = path.join(DATA_DIR, 'mods');
fs.mkdirSync(MODS_DIR, { recursive: true });

/* ------------------------------------------------------------------ base de datos (JSON) */
const DB_FILE = path.join(DATA_DIR, 'db.json');
let db = { accounts: {}, settings: { maintenance: false, news: null, blockedWords: [], blockedMods: [] }, reports: [], gchat: [], dms: {}, announce: null, mods: {}, stats: { day: '', peak: 0, matches: 0, newAccounts: 0, songs: {} } };
try { db = Object.assign(db, JSON.parse(fs.readFileSync(DB_FILE, 'utf8'))); } catch (e) { /* primera vez */ }
let saveTimer = null;
function save() {
  if (saveTimer) return;
  saveTimer = setTimeout(() => {
    saveTimer = null;
    try { fs.writeFileSync(DB_FILE + '.tmp', JSON.stringify(db)); fs.renameSync(DB_FILE + '.tmp', DB_FILE); } catch (e) { console.error('save error', e.message); }
  }, 1500);
}
function saveNow() { try { fs.writeFileSync(DB_FILE, JSON.stringify(db)); } catch (e) {} }
process.on('SIGTERM', () => { saveNow(); process.exit(0); });
process.on('SIGINT', () => { saveNow(); process.exit(0); });

const low = (s) => String(s || '').toLowerCase();
const now = () => Date.now();
function today() { return new Date().toISOString().slice(0, 10); }
function dayStats() {
  if (db.stats.day !== today()) db.stats = { day: today(), peak: 0, matches: 0, newAccounts: 0, songs: {} };
  return db.stats;
}

/* ------------------------------------------------------------------ cuentas */
function hashPass(pw, salt) { return crypto.scryptSync(pw, salt, 32).toString('hex'); }
function nameValid(n) {
  if (typeof n !== 'string' || n.length < 3 || n.length > 16) return false;
  for (let i = 0; i < n.length; i++) { const c = n.charCodeAt(i); if (c < 33 || c > 126) return false; }
  return true;
}
function newToken() { return crypto.randomBytes(24).toString('hex'); }
function getAcc(name) { return db.accounts[low(name)] || null; }

function makeAccount(name, password) {
  const salt = crypto.randomBytes(12).toString('hex');
  const isFirst = Object.keys(db.accounts).length === 0;
  const acc = {
    name, salt, hash: hashPass(password, salt), tokens: [],
    created: now(), lastSeen: now(), owner: OWNER_NAME ? low(name) === OWNER_NAME : isFirst,
    pfp: 'default1', bg: 0, noFR: false, noJoin: false, badge: '',
    rating: 1000, w: 0, l: 0, streak: 0, best: 0, games: 0,
    friends: [], requests: [], banned: null, muted: 0, timeout: 0, nameChanged: 0, devices: []
  };
  db.accounts[low(name)] = acc;
  dayStats().newAccounts++;
  save();
  return acc;
}

const RANKS = [[1900, 'CHAMPION'], [1700, 'DIAMOND'], [1500, 'PLATINUM'], [1300, 'GOLD'], [1100, 'SILVER'], [0, 'BRONZE']];
function rankOf(r) { for (const [min, n] of RANKS) if (r >= min) return n; return 'BRONZE'; }
function statsOf(a) { return { rank: rankOf(a.rating), rating: a.rating, w: a.w, l: a.l, streak: a.streak, best: a.best, badge: a.badge || null }; }
function pubProfile(a) { return Object.assign({ name: a.name, pfp: a.pfp, owner: !!a.owner }, statsOf(a)); }

function applyElo(winner, loser) {
  const ea = 1 / (1 + Math.pow(10, (loser.rating - winner.rating) / 400));
  const k = 32;
  const gain = Math.max(1, Math.round(k * (1 - ea)));
  const loss = Math.max(1, Math.round(k * ea));
  winner.rating += gain; loser.rating = Math.max(0, loser.rating - loss);
  winner.w++; loser.l++; winner.games++; loser.games++;
  winner.streak++; if (winner.streak > winner.best) winner.best = winner.streak;
  loser.streak = 0;
  save();
  return { gain, loss };
}

/* ------------------------------------------------------------------ sesiones */
const sessions = new Map();   // sid -> session
const byName = new Map();     // lower name -> session
function sessOf(name) { return byName.get(low(name)) || null; }

function push(s, msg) { if (s) { s.box.push(msg); if (s.waiter) { const w = s.waiter; s.waiter = null; w(); } } }
function pushTo(name, msg) { push(sessOf(name), msg); }

function createSession(acc, device) {
  const old = byName.get(low(acc.name));
  if (old) dropSession(old, 'replaced');
  const s = {
    sid: crypto.randomBytes(12).toString('hex'), acc, name: acc.name, device: device || '', box: [],
    last: now(), since: now(), searching: null, room: null, lobby: null, match: null, spectating: null, gchat: false, closing: false
  };
  sessions.set(s.sid, s); byName.set(low(acc.name), s);
  if (device && !acc.devices.includes(device)) acc.devices.push(device);
  const st = dayStats(); if (sessions.size > st.peak) st.peak = sessions.size;
  return s;
}
function dropSession(s, why) {
  if (!s || s.closing) return;
  s.closing = true;
  leaveEverything(s, why || 'bye');
  s.acc.lastSeen = now(); save();
  sessions.delete(s.sid);
  if (byName.get(low(s.name)) === s) byName.delete(low(s.name));
}
setInterval(() => {
  const t = now();
  for (const s of [...sessions.values()]) if (t - s.last > SESSION_TTL) dropSession(s, 'timeout');
  for (const [k, v] of jobs) if (t - v.at > 3600e3) { jobs.delete(k); try { fs.unlinkSync(v.file); } catch (e) {} }
}, 5000);

function statusOf(name) {
  const s = sessOf(name);
  if (!s) return 'offline';
  if (s.match) return 'in a match';
  if (s.room || s.lobby) return 'in a room';
  if (s.searching) return 'searching';
  return 'online';
}

/* ------------------------------------------------------------------ matchmaking */
const queues = { bo3: [], normal: [], party: [] };
const rooms = new Map();      // code -> {code, host, players:[sess], rules}
const matches = new Map();    // id -> match

function removeFromQueues(s) { for (const k in queues) queues[k] = queues[k].filter((x) => x !== s); s.searching = null; }

function modsCommon(a, b) { const sb = new Set(b.mods || []); return (a.mods || []).filter((m) => sb.has(m)); }

function tryMatchmake() {
  for (const mode of ['bo3', 'normal']) {
    const q = queues[mode];
    for (let i = 0; i < q.length; i++) {
      for (let j = i + 1; j < q.length; j++) {
        const a = q[i], b = q[j];
        const common = modsCommon(a.searching, b.searching);
        if ((a.searching.matchMods || b.searching.matchMods) && common.length === 0) continue;
        queues[mode] = q.filter((x) => x !== a && x !== b);
        a.searching = b.searching = null;
        startMatch([a, b], { bestOf: mode === 'normal' ? 1 : 3, ranked: true, common, modsOnly: !!(a.wantMods && b.wantMods), rules: null });
        return tryMatchmake();
      }
    }
  }
  // party: 4 jugadores, o 3 tras 25s
  const pq = queues.party;
  if (pq.length >= 4 || (pq.length >= 3 && now() - pq[0].searching.at >= 25000)) {
    const group = pq.splice(0, 4);
    group.forEach((s) => (s.searching = null));
    startMatch(group, { party: true, bestOf: 1, ranked: false, common: [], rules: null });
  }
}
setInterval(tryMatchmake, 1000);
function queueCounts() {
  for (const mode of Object.keys(queues)) for (const s of queues[mode]) push(s, { t: 'queued', count: queues[mode].length, party: mode === 'party' });
}

function startMatch(players, o) {
  const id = crypto.randomBytes(6).toString('hex');
  const m = {
    id, players, party: !!o.party, bestOf: o.bestOf, ranked: o.ranked, rules: o.rules, wins: players.map(() => 0), round: 0,
    results: new Array(players.length).fill(null), left: new Array(players.length).fill(false), done: false,
    pickTimer: null, spectators: new Set(), song: null, started: now()
  };
  matches.set(id, m);
  dayStats().matches++;
  const pickerIdx = Math.floor(Math.random() * players.length);
  players.forEach((s, i) => {
    s.match = m; s.slot = i; s.searching = null;
    if (s.room) { /* sala privada: se cierra el lobby */ }
    const others = players.filter((x) => x !== s);
    const msg = {
      t: 'match', room: id, song: null, side: i === pickerIdx ? 'bf' : 'dad',
      opponent: m.party ? players[pickerIdx].name : others[0].name, bestOf: o.bestOf,
      common: o.common || [], modsOnly: !!o.modsOnly, ranked: !!o.ranked, rules: o.rules || null
    };
    if (m.party) { msg.party = true; msg.slot = i; msg.players = players.map((x) => x.name); msg.profiles = players.map((x) => pubProfile(x.acc)); }
    else msg.opp = pubProfile(others[0].acc);
    push(s, msg);
  });
  if (!m.party) armPickTimer(m, players[pickerIdx]);
}
function armPickTimer(m, picker) {
  clearTimeout(m.pickTimer);
  m.pickTimer = setTimeout(() => {
    if (m.song || m.done) return;
    m.players.forEach((s) => { if (s !== picker) push(s, { t: 'relay', data: { type: 'pick_timeout' }, slot: picker.slot }); });
    endMatch(m, 'pick timeout');
  }, PICK_TIME + 20000);
}

function relayInMatch(s, data) {
  const m = s.match; if (!m) return;
  if (data && data.type === 'pick') { m.song = data; m.song.at = now(); clearTimeout(m.pickTimer); const sg = dayStats().songs; const k = data.name || data.song; if (k) sg[k] = (sg[k] || 0) + 1; }
  if (data && data.type === 'rematch') { m.song = null; if (!m.party) armPickTimer(m, m.players[0]); }
  for (const o of m.players) if (o !== s && !m.left[o.slot]) push(o, { t: 'relay', data, slot: s.slot });
  for (const w of m.spectators) push(w, { t: 'spec', from: s.name, data });
}

function handleResult(s, msg) {
  const m = s.match; if (!m || m.done) return;
  if (m.results[s.slot]) return;
  m.results[s.slot] = { score: Math.max(0, msg.score | 0), misses: msg.misses | 0, acc: msg.acc };
  const active = m.players.filter((p) => !m.left[p.slot]);
  if (!active.every((p) => m.results[p.slot])) return;
  finishRound(m);
}

function finishRound(m) {
  m.round++;
  const res = m.results; m.results = new Array(m.players.length).fill(null);
  m.song = null;
  const active = m.players.filter((p) => !m.left[p.slot]);
  if (m.party) {
    // party: gana el de mayor score
    let best = -1, wi = -1, tie = false;
    for (const p of active) { const sc = res[p.slot] ? res[p.slot].score : 0; if (sc > best) { best = sc; wi = p.slot; tie = false; } else if (sc === best) tie = true; }
    for (const p of m.players) push(p, { t: 'round', round: m.round, over: true, won: tie ? null : p.slot === wi, seriesWon: tie ? null : p.slot === wi, me: 0, them: 0 });
    return;
  }
  const [a, b] = m.players;
  const sa = res[0] ? res[0].score : 0, sb = res[1] ? res[1].score : 0;
  let winner = null;
  if (sa > sb) winner = 0; else if (sb > sa) winner = 1;
  else if (res[0] && res[1] && res[0].misses !== res[1].misses) winner = res[0].misses < res[1].misses ? 0 : 1;
  if (winner !== null) m.wins[winner]++;
  const need = m.bestOf === 1 ? 1 : 2;
  const over = m.wins[0] >= need || m.wins[1] >= need || m.round >= (m.bestOf === 1 ? 1 : 5);
  let serWinner = null;
  if (over) serWinner = m.wins[0] > m.wins[1] ? 0 : m.wins[1] > m.wins[0] ? 1 : null;
  const change = [0, 0];
  if (over && m.ranked && serWinner !== null) {
    const W = m.players[serWinner].acc, L = m.players[1 - serWinner].acc;
    const r = applyElo(W, L); change[serWinner] = r.gain; change[1 - serWinner] = -r.loss;
  }
  m.players.forEach((p, i) => {
    const o = 1 - i;
    const out = { t: 'round', round: m.round, over, me: m.wins[i], them: m.wins[o], won: winner === null ? null : winner === i };
    if (over) { out.seriesWon = serWinner === null ? null : serWinner === i; }
    if (over && m.ranked) { out.change = change[i]; out.rank = rankOf(p.acc.rating); out.rating = p.acc.rating; }
    push(p, out);
  });
  for (const w of m.spectators) push(w, { t: 'spec_round', winner: winner === null ? null : m.players[winner].name, round: m.round, over });
  if (over) { m.wins = [0, 0]; m.round = 0; }
}

function leaveMatch(s, why) {
  const m = s.match; if (!m) return;
  s.match = null;
  if (m.done || m.left[s.slot]) return;
  m.left[s.slot] = true;
  const remaining = m.players.filter((p) => !m.left[p.slot]);
  const seriesInProgress = !m.party && m.ranked && (m.wins[0] + m.wins[1] > 0 || m.song || m.round >= 0);
  // abandonar un ranked: penalizacion + victoria para el otro
  if (!m.party && m.ranked && remaining.length === 1 && m.round < (m.bestOf === 1 ? 1 : 3) && m.rematchAfterEnd !== true && !m.finishedSeries) {
    const leaver = s.acc, stayer = remaining[0].acc;
    if (m.song || m.wins[0] + m.wins[1] > 0) {
      const r = applyElo(stayer, leaver);
      push(s, { t: 'rank_update', change: -r.loss, rank: rankOf(leaver.rating), rating: leaver.rating, won: false });
      push(remaining[0], { t: 'round', over: true, seriesWon: true, won: true, me: 1, them: 0, change: r.gain, rank: rankOf(stayer.rating), rating: stayer.rating });
    }
  }
  for (const p of remaining) {
    if (m.party) push(p, { t: 'party_left', slot: s.slot, name: s.name });
    else push(p, { t: 'opponent_left' });
  }
  for (const w of m.spectators) push(w, { t: 'spec_end', msg: s.name + ' left the match' });
  if (remaining.length <= (m.party ? 1 : 0) || !m.party) endMatch(m, 'left');
}
function endMatch(m, why) {
  if (m.done) return;
  m.done = true; clearTimeout(m.pickTimer);
  for (const p of m.players) if (p.match === m) p.match = null;
  for (const w of m.spectators) { w.spectating = null; if (why !== 'left') push(w, { t: 'spec_end', msg: 'the match ended' }); }
  matches.delete(m.id);
}

/* ------------------------------------------------------------------ salas privadas */
const CODE_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // sin 0/O/1/I para no confundir
function newCode() { let c; do { c = ''; for (let i = 0; i < 5; i++) c += CODE_CHARS[crypto.randomInt(CODE_CHARS.length)]; } while (rooms.has(c)); return c; }
function roomPlayers(r) { return r.players.map((p) => p.name); }
function broadcastLobby(r) {
  const names = roomPlayers(r);
  const pfps = r.players.map((p) => p.acc.pfp);
  r.players.forEach((p) => push(p, { t: 'lobby', code: r.code, host: r.host.name, you: p === r.host ? 'host' : 'guest', players: names, pfps, title: r.title || '', info: r.info || '', public: !!r.public }));
}
function closeRoom(r, msg) {
  rooms.delete(r.code);
  for (const p of r.players) { p.room = null; p.lobby = null; if (msg && p !== r.host) push(p, { t: 'lobby_closed', msg }); }
}
function leaveRoom(s) {
  if (s.room) { const r = s.room; if (r.host === s) closeRoom(r, r.host.name + ' closed the room'); s.room = null; }
  if (s.lobby) {
    const r = s.lobby; s.lobby = null; r.players = r.players.filter((p) => p !== s);
    if (rooms.has(r.code)) broadcastLobby(r);
  }
}
function leaveEverything(s, why) {
  removeFromQueues(s);
  leaveRoom(s);
  if (s.spectating) { s.spectating.spectators.delete(s); s.spectating = null; }
  if (s.match) leaveMatch(s, why);
  if (s.gchat) s.gchat = false;
}

/* ------------------------------------------------------------------ utilidades de texto */
function cleanText(t, max) { return String(t == null ? '' : t).replace(/[\u0000-\u001f]/g, ' ').slice(0, max || 200); }
function filterWords(t) {
  let out = t;
  for (const w of db.settings.blockedWords || []) if (w) out = out.replace(new RegExp(w.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'gi'), '*'.repeat(w.length));
  return out;
}
function minsLeft(ts) { return ts > now() ? Math.ceil((ts - now()) / 60000) + ' min' : null; }
function areFriends(a, b) { return a.friends.map(low).includes(low(b.name)); }
function chatKey(a, b) { return [low(a), low(b)].sort().join('|'); }

/* ------------------------------------------------------------------ mensajes del cliente */
function friendList(s) {
  const a = s.acc;
  const dms = (k) => db.dms[k] || [];
  return a.friends.map((fn) => {
    const f = getAcc(fn); if (!f) return null;
    const hist = dms(chatKey(a.name, f.name));
    const unread = hist.filter((m) => low(m.from) === low(f.name) && !m.read).length;
    return { name: f.name, status: statusOf(f.name), pfp: f.pfp, owner: !!f.owner, badge: f.badge || null, unread, rank: rankOf(f.rating), rating: f.rating };
  }).filter(Boolean).sort((x, y) => (x.status === 'offline') - (y.status === 'offline') || low(x.name).localeCompare(low(y.name)));
}
function sendFriendList(s) { push(s, { t: 'friends', list: friendList(s), requests: s.acc.requests.length }); }

function handle(s, msg) {
  const a = s.acc;
  const owner = !!a.owner;
  switch (msg.t) {
    case 'bye': dropSession(s, 'bye'); return;
    case 'queue': {
      if (db.settings.maintenance && !owner) return push(s, { t: 'error', msg: 'server under maintenance' });
      if (a.timeout > now()) return push(s, { t: 'error', msg: 'u are timed out for ' + minsLeft(a.timeout) });
      leaveEverything(s, 'requeue');
      const mode = msg.party ? 'party' : (msg.mode === 'normal' ? 'normal' : 'bo3');
      const mods = (Array.isArray(msg.mods) ? msg.mods : []).map((x) => String(x).toLowerCase().slice(0, 60)).filter((x) => !(db.settings.blockedMods || []).includes(x));
      s.searching = { mode, at: now(), matchMods: !!msg.matchMods, mods };
      s.wantMods = !!msg.matchMods;
      queues[mode].push(s);
      queueCounts(); tryMatchmake();
      return;
    }
    case 'cancel': removeFromQueues(s); leaveRoom(s); return;
    case 'leave': leaveEverything(s, 'left'); return;
    case 'relay': relayInMatch(s, msg.data); return;
    case 'result': handleResult(s, msg); return;
    case 'cheat_flag': db.reports.push({ at: now(), from: 'AUTO', name: s.name, reason: cleanText(msg.what, 120) }); save(); return;

    /* salas */
    case 'create_room': {
      leaveEverything(s, 'newroom');
      let code = String(msg.code || '').toUpperCase();
      if (!/^[A-Z0-9]{5}$/.test(code) || rooms.has(code)) code = newCode();
      const rules = { sudden: !!(msg.rules && msg.rules.sudden), fast: !!(msg.rules && msg.rules.fast), sick: !!(msg.rules && msg.rules.sick) };
      const r = { code, host: s, players: [s], rules, public: !!msg.public, title: cleanText(msg.title || '', 40), info: cleanText(msg.info || '', 60) };
      rooms.set(code, r); s.room = r;
      push(s, { t: 'room_created', code, public: r.public });
      return;
    }
    case 'join_room': case 'join_friend': {
      let r = null;
      if (msg.t === 'join_room') r = rooms.get(String(msg.code || '').toUpperCase());
      else { const f = sessOf(msg.name); const fa = f && f.acc; if (!f || !f.room) return push(s, { t: 'error', code: 'room', msg: 'that friend has no open room' }); if (fa.noJoin) return push(s, { t: 'error', code: 'room', msg: 'that friend turned off joining' }); r = f.room; }
      if (!r) return push(s, { t: 'error', code: 'room', msg: 'room not found. check the code!' });
      if (r.host === s || r.players.includes(s)) return broadcastLobby(r);
      if (r.players.length >= 4) return push(s, { t: 'error', code: 'room', msg: 'that room is full' });
      leaveEverything(s, 'joinroom');
      r.players.push(s); s.lobby = r;
      broadcastLobby(r);
      return;
    }
    case 'start_room': {
      const r = s.room; if (!r || r.players.length < 2) return;
      rooms.delete(r.code);
      const ps = r.players.slice(); ps.forEach((p) => { p.room = null; p.lobby = null; });
      if (ps.length === 2) startMatch(ps, { bestOf: 3, ranked: false, common: modsCommon(ps[0].searching || {}, ps[1].searching || {}), rules: r.rules });
      else startMatch(ps, { party: true, bestOf: 1, ranked: false, common: [], rules: r.rules });
      return;
    }
    case 'room_info': {
      const r = s.room; if (!r) return;
      if (typeof msg.title === 'string') r.title = cleanText(msg.title, 40);
      if (typeof msg.info === 'string') r.info = cleanText(msg.info, 60);
      if (typeof msg.public === 'boolean') r.public = msg.public;
      broadcastLobby(r); return;
    }
    case 'rooms_list': {
      const list = [...rooms.values()].filter((r) => r.public && r.players.length < 4).map((r) => ({ code: r.code, host: r.host.name, pfp: r.host.acc.pfp, players: r.players.length, max: 4, title: r.title || '', info: r.info || '', rules: r.rules }));
      const seekers = [];
      for (const mode of Object.keys(queues)) for (const q of queues[mode]) seekers.push({ name: q.name, pfp: q.acc.pfp, mode });
      push(s, { t: 'rooms', list, seekers, online: sessions.size });
      return;
    }
    case 'voice': {
      if (a.muted > now()) return;
      const d = String(msg.d || ''); if (!d || d.length > 8000) return;
      const tt = now(); s.vwin = (s.vwin || []).filter((x) => tt - x < 1000); if (s.vwin.length >= 12) return; s.vwin.push(tt);
      let peers = [];
      if (s.match) peers = s.match.players.filter((p) => p !== s && !s.match.left[p.slot]);
      else { const r = s.room || s.lobby; if (r) peers = r.players.filter((p) => p !== s); }
      for (const p of peers) push(p, { t: 'voice', from: s.name, d, q: msg.q | 0 });
      return;
    }
    case 'invite': {
      const t = sessOf(msg.name); if (!t) return push(s, { t: 'error', msg: msg.name + ' is offline' });
      if (t.acc.noJoin) return push(s, { t: 'error', msg: msg.name + ' doesnt accept invites' });
      push(t, { t: 'invited', from: s.name, code: String(msg.code) });
      push(s, { t: 'invite_sent', to: t.name });
      return;
    }

    /* amigos */
    case 'friends_list': sendFriendList(s); return;
    case 'friend_requests': push(s, { t: 'friend_requests', list: a.requests.map((n) => { const f = getAcc(n); return { name: n, pfp: f ? f.pfp : 'default1', status: statusOf(n) }; }) }); return;
    case 'friend_add': {
      const f = getAcc(msg.name);
      if (!f) return push(s, { t: 'friend_msg', msg: 'no player called ' + cleanText(msg.name, 16) });
      if (f === a) return push(s, { t: 'friend_msg', msg: 'thats u!' });
      if (areFriends(a, f)) return push(s, { t: 'friend_msg', msg: 'already friends!' });
      if (f.noFR) return push(s, { t: 'friend_msg', msg: f.name + ' doesnt accept friend requests' });
      if (a.requests.map(low).includes(low(f.name))) { // ellos ya me pidieron: aceptar
        return handle(s, { t: 'friend_accept', name: f.name });
      }
      if (!f.requests.map(low).includes(low(a.name))) f.requests.push(a.name);
      save();
      push(s, { t: 'friend_msg', msg: 'request sent to ' + f.name + '!' });
      pushTo(f.name, { t: 'friend_request', from: a.name });
      return;
    }
    case 'friend_accept': {
      const f = getAcc(msg.name); if (!f) return;
      a.requests = a.requests.filter((n) => low(n) !== low(f.name));
      if (!areFriends(a, f)) a.friends.push(f.name);
      if (!areFriends(f, a)) f.friends.push(a.name);
      f.requests = f.requests.filter((n) => low(n) !== low(a.name));
      save();
      push(s, { t: 'friend_msg', msg: 'u and ' + f.name + ' are friends now!' });
      pushTo(f.name, { t: 'friend_msg', msg: a.name + ' accepted ur friend request!' });
      sendFriendList(s); handle(s, { t: 'friend_requests' });
      return;
    }
    case 'friend_decline': { a.requests = a.requests.filter((n) => low(n) !== low(msg.name)); save(); handle(s, { t: 'friend_requests' }); sendFriendList(s); return; }
    case 'friend_remove': {
      const f = getAcc(msg.name);
      a.friends = a.friends.filter((n) => low(n) !== low(msg.name));
      if (f) f.friends = f.friends.filter((n) => low(n) !== low(a.name));
      save(); push(s, { t: 'friend_msg', msg: 'removed ' + cleanText(msg.name, 16) }); sendFriendList(s);
      return;
    }

    /* chat */
    case 'chat_history': {
      const f = getAcc(msg.with); if (!f) return;
      push(s, { t: 'chat_history', with: f.name, msgs: (db.dms[chatKey(a.name, f.name)] || []).slice(-50) });
      return;
    }
    case 'chat_read': {
      const k = chatKey(a.name, msg.with); const h = db.dms[k] || [];
      h.forEach((m) => { if (low(m.from) !== low(a.name)) m.read = true; }); save(); return;
    }
    case 'chat_send': {
      const f = getAcc(msg.to);
      if (!f || !areFriends(a, f)) return push(s, { t: 'error', msg: 'u can only chat with friends' });
      if (a.muted > now()) return push(s, { t: 'error', msg: 'u are muted for ' + minsLeft(a.muted) });
      const text = filterWords(cleanText(msg.text, 200)); const sticker = msg.sticker ? cleanText(msg.sticker, 40) : null;
      if (!text && !sticker) return;
      const m = { from: a.name, to: f.name, text, sticker, at: now(), owner: !!a.owner };
      const k = chatKey(a.name, f.name); (db.dms[k] = db.dms[k] || []).push(m); if (db.dms[k].length > 100) db.dms[k].shift(); save();
      push(s, { t: 'chat_msg', msg: m }); pushTo(f.name, { t: 'chat_msg', msg: m });
      return;
    }
    case 'gchat_join': s.gchat = true; push(s, { t: 'gchat_history', msgs: db.gchat.slice(-60) }); return;
    case 'gchat_leave': s.gchat = false; return;
    case 'gchat_send': {
      if (a.muted > now()) return push(s, { t: 'error', msg: 'u are muted for ' + minsLeft(a.muted) });
      const text = filterWords(cleanText(msg.text, 200)); const sticker = msg.sticker ? cleanText(msg.sticker, 40) : null;
      if (!text && !sticker) return;
      const m = { from: a.name, text, sticker, at: now(), owner: !!a.owner, pfp: a.pfp, badge: a.badge || null };
      db.gchat.push(m); if (db.gchat.length > 100) db.gchat.shift(); save();
      for (const o of sessions.values()) if (o.gchat) push(o, { t: 'gchat_msg', msg: m });
      return;
    }

    /* perfil */
    case 'profile_get': push(s, { t: 'profile', p: pubProfile(a), noFR: !!a.noFR, noJoin: !!a.noJoin, bg: a.bg, nameLeft: Math.max(0, a.nameChanged + NAME_CHANGE_MS - now()) }); return;
    case 'profile_set': {
      if (typeof msg.pfp === 'string') a.pfp = msg.pfp.slice(0, 30);
      if (typeof msg.noFR === 'boolean') a.noFR = msg.noFR;
      if (typeof msg.noJoin === 'boolean') a.noJoin = msg.noJoin;
      if (typeof msg.bg === 'number') a.bg = msg.bg | 0;
      save(); return handle(s, { t: 'profile_get' });
    }
    case 'change_name': {
      const n = String(msg.newName || '').trim();
      if (!nameValid(n)) return push(s, { t: 'name_result', ok: false, msg: '3-16 letters, no spaces' });
      if (a.nameChanged + NAME_CHANGE_MS > now() && !a.owner) return push(s, { t: 'name_result', ok: false, msg: 'u can only change ur name every ' + Math.round(NAME_CHANGE_MS / 86400e3) + ' days' });
      if (getAcc(n) && low(n) !== low(a.name)) return push(s, { t: 'name_result', ok: false, msg: 'that name is taken' });
      renameAccount(a, n); a.nameChanged = now(); save();
      push(s, { t: 'name_result', ok: true, name: n, msg: 'name changed to ' + n });
      return;
    }
    case 'change_pass': {
      if (hashPass(String(msg.old || ''), a.salt) !== a.hash) return push(s, { t: 'pass_result', ok: false, msg: 'wrong old password' });
      const p = String(msg.pass || ''); if (p.length < 6) return push(s, { t: 'pass_result', ok: false, msg: 'password needs at least 6 characters' });
      a.salt = crypto.randomBytes(12).toString('hex'); a.hash = hashPass(p, a.salt); a.tokens = [s.token].filter(Boolean); save();
      push(s, { t: 'pass_result', ok: true, msg: 'password changed!' });
      return;
    }
    case 'report': {
      db.reports.push({ at: now(), from: a.name, name: cleanText(msg.name, 16), reason: cleanText(msg.reason, 200) }); save();
      pushTo(a.name, { t: 'friend_msg', msg: 'report sent, thanks!' });
      return;
    }

    /* espectar */
    case 'spectate': {
      const t = sessOf(msg.name);
      if (!t || !t.match || t.match.party) return push(s, { t: 'spec_end', msg: msg.name + ' is not in a 1v1 match' });
      const m = t.match; m.spectators.add(s); s.spectating = m;
      push(s, { t: 'spec_start', a: m.players[0].name, b: m.players[1].name, wins: m.wins.slice() });
      if (m.song) push(s, { t: 'spec', from: m.players[0].name, data: m.song });
      return;
    }
    case 'spectate_stop': if (s.spectating) { s.spectating.spectators.delete(s); s.spectating = null; } return;
  }
  if (msg.t && msg.t.startsWith('admin_')) return handleAdmin(s, msg);
}

function renameAccount(acc, newName) {
  const oldLow = low(acc.name);
  delete db.accounts[oldLow]; acc.name = newName; db.accounts[low(newName)] = acc;
  for (const o of Object.values(db.accounts)) {
    o.friends = o.friends.map((n) => (low(n) === oldLow ? newName : n));
    o.requests = o.requests.map((n) => (low(n) === oldLow ? newName : n));
  }
  const s = byName.get(oldLow);
  if (s) { byName.delete(oldLow); byName.set(low(newName), s); s.name = newName; s.renamed = true; }
}

/* ------------------------------------------------------------------ admin */
function handleAdmin(s, msg) {
  if (!s.acc.owner) return push(s, { t: 'error', msg: 'not allowed' });
  const done = (m) => push(s, { t: 'admin_done', msg: m });
  const target = () => getAcc(msg.name);
  const mins = Math.max(1, msg.mins | 0 || 10);
  switch (msg.t) {
    case 'admin_list': {
      push(s, { t: 'admin_list', players: [...sessions.values()].map((x) => ({ name: x.name, status: statusOf(x.name), device: x.device, owner: !!x.acc.owner })), accounts: Object.values(db.accounts).map((x) => x.name), banned: Object.values(db.accounts).filter((x) => x.banned).map((x) => low(x.name)) });
      return;
    }
    case 'admin_info': {
      const t = target(); if (!t) return done('no such player');
      const ts = sessOf(t.name);
      const info = {
        name: t.name, owner: !!t.owner, banned: !!t.banned, timedOut: minsLeft(t.timeout), muted: minsLeft(t.muted),
        online: !!ts, status: statusOf(t.name), lastSeen: t.lastSeen, onlineFor: ts ? Math.floor((now() - ts.since) / 60000) : 0, device: ts ? ts.device : null,
        roomCode: ts && ts.room ? ts.room.code : null, match: ts && ts.match ? (ts.match.bestOf === 1 ? 'normal' : 'bo3') : null,
        opponent: ts && ts.match ? ts.match.players.filter((p) => p !== ts).map((p) => p.name).join(', ') : null,
        stats: statsOf(t), games: t.games, friends: t.friends.length, created: t.created, devices: t.devices.length
      };
      push(s, { t: 'admin_info', info }); return;
    }
    case 'admin_kick': { const x = sessOf(msg.name); if (!x) return done('not online'); push(x, { t: 'kicked', msg: 'u got kicked by the owner' }); setTimeout(() => dropSession(x, 'kicked'), 500); return done('kicked ' + x.name); }
    case 'admin_ban': {
      const t = target(); if (!t) return done('no such player'); if (t.owner) return done('cant ban an owner');
      t.banned = { until: msg.mins > 0 ? now() + msg.mins * 60000 : 0, reason: cleanText(msg.reason, 100) }; t.tokens = []; save();
      const x = sessOf(t.name); if (x) { push(x, { t: 'kicked', msg: 'u are banned' + (msg.reason ? ': ' + cleanText(msg.reason, 100) : '') }); setTimeout(() => dropSession(x, 'banned'), 500); }
      return done('banned ' + t.name);
    }
    case 'admin_unban': { const t = target(); if (t) { t.banned = null; save(); } return done('unbanned'); }
    case 'admin_mute': { const t = target(); if (!t) return done('no such player'); t.muted = msg.off ? 0 : now() + (msg.mins | 0 || 10) * 60000; save(); return done(msg.off ? 'unmuted ' + t.name : 'muted ' + t.name); }
    case 'admin_timeout': {
      const t = target(); if (!t) return done('no such player'); t.timeout = msg.off ? 0 : now() + mins * 60000; save();
      const x = sessOf(t.name); if (x && !msg.off) { push(x, { t: 'timed_out', msg: 'the owner timed u out for ' + mins + ' min' + (msg.reason ? ': ' + cleanText(msg.reason, 100) : '') }); leaveEverything(x, 'timeout'); }
      return done(msg.off ? 'timeout removed' : 'timed out ' + t.name);
    }
    case 'admin_announce': { const id = String(now()); db.announce = { msg: cleanText(msg.msg, 300), id, until: now() + 10 * 60000 }; save(); for (const x of sessions.values()) push(x, { t: 'announce', msg: db.announce.msg, id }); return done('announced'); }
    case 'admin_dm': { const x = sessOf(msg.name); if (!x) return done('not online'); push(x, { t: 'announce', msg: cleanText(msg.msg, 300), id: 'dm' + now() }); return done('sent'); }
    case 'admin_rename': { const t = target(); const n = String(msg.newName || '').trim(); if (!t) return done('no such player'); if (!nameValid(n) || getAcc(n)) return done('invalid or taken name'); const x = sessOf(t.name); renameAccount(t, n); save(); if (x) { push(x, { t: 'kicked', msg: 'ur name was changed by the owner to ' + n }); setTimeout(() => dropSession(x, 'renamed'), 500); } return done('renamed to ' + n); }
    case 'admin_resetpass': { const t = target(); if (!t) return done('no such player'); const p = crypto.randomBytes(4).toString('hex'); t.salt = crypto.randomBytes(12).toString('hex'); t.hash = hashPass(p, t.salt); t.tokens = []; save(); return done('new password for ' + t.name + ': ' + p); }
    case 'admin_resetrank': { const t = target(); if (!t) return done('no such player'); Object.assign(t, { rating: 1000, w: 0, l: 0, streak: 0, best: 0, games: 0 }); save(); return done('rank reset'); }
    case 'admin_setrating': { const t = target(); if (!t || !(msg.rating >= 0)) return done('bad rating'); t.rating = msg.rating | 0; save(); return done(t.name + ' rating = ' + t.rating); }
    case 'admin_badge': { const t = target(); if (!t) return done('no such player'); t.badge = cleanText(msg.badge, 12); save(); return done('badge set'); }
    case 'admin_delete': {
      const t = target(); if (!t || t.owner) return done('cant delete');
      const x = sessOf(t.name); if (x) { push(x, { t: 'kicked', msg: 'ur account was deleted' }); dropSession(x, 'deleted'); }
      delete db.accounts[low(t.name)]; for (const o of Object.values(db.accounts)) { o.friends = o.friends.filter((n) => low(n) !== low(t.name)); o.requests = o.requests.filter((n) => low(n) !== low(t.name)); }
      save(); return done('deleted ' + t.name);
    }
    case 'admin_matches': {
      push(s, { t: 'admin_matches', list: [...matches.values()].filter((m) => !m.party).map((m) => ({ a: m.players[0].name, b: m.players[1].name, song: m.song ? (m.song.name || m.song.song) : '-', sa: 0, sb: 0, bestOf: m.bestOf, wa: m.wins[0], wb: m.wins[1], ranked: m.ranked, watchers: m.spectators.size })) });
      return;
    }
    case 'admin_endmatch': { const x = sessOf(msg.name); if (!x || !x.match) return done('not in a match'); const m = x.match; m.players.forEach((p) => { push(p, { t: 'opponent_left' }); }); endMatch(m, 'admin'); return done('match ended'); }
    case 'admin_reports': push(s, { t: 'admin_reports', list: db.reports.slice(-100).reverse() }); return;
    case 'admin_clear_report': { if (msg.all) db.reports = []; else db.reports = db.reports.filter((r) => !(r.at === msg.at && r.from === msg.from)); save(); return handleAdmin(s, { t: 'admin_reports' }); }
    case 'admin_gchat_clear': db.gchat = []; save(); return done('global chat cleared');
    case 'admin_stats': {
      const st = dayStats();
      push(s, { t: 'admin_stats', stats: { online: sessions.size, searching: queues.bo3.length + queues.normal.length + queues.party.length, matches: matches.size, rooms: rooms.size, peak: st.peak, matchesToday: st.matches, newAccounts: st.newAccounts, accounts: Object.keys(db.accounts).length, banned: Object.values(db.accounts).filter((x) => x.banned).length, upMins: Math.floor((now() - STARTED) / 60000), topSongs: Object.entries(st.songs).sort((x, y) => y[1] - x[1]).slice(0, 8) } });
      return;
    }
    case 'admin_settings': {
      const st = db.settings;
      if (typeof msg.maintenance === 'boolean') st.maintenance = msg.maintenance;
      if (typeof msg.news === 'string') st.news = msg.news ? { text: cleanText(msg.news, 600), id: String(now()) } : null;
      if (msg.blockWord) st.blockedWords.push(low(cleanText(msg.blockWord, 30)));
      if (msg.unblockWord) st.blockedWords = st.blockedWords.filter((w) => w !== low(msg.unblockWord));
      if (msg.blockMod) st.blockedMods.push(low(cleanText(msg.blockMod, 60)));
      if (msg.unblockMod) st.blockedMods = st.blockedMods.filter((w) => w !== low(msg.unblockMod));
      save();
      push(s, { t: 'admin_settings', settings: st });
      return;
    }
  }
}

/* ------------------------------------------------------------------ HTTP */
function json(res, code, obj) {
  const body = JSON.stringify(obj);
  res.writeHead(code, { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body), 'Access-Control-Allow-Origin': '*', 'Cache-Control': 'no-store' });
  res.end(body);
}
function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = []; let n = 0;
    req.on('data', (c) => { n += c.length; if (n > MAX_BODY) { reject(new Error('too big')); req.destroy(); } else chunks.push(c); });
    req.on('end', () => { try { resolve(JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}')); } catch (e) { reject(e); } });
    req.on('error', reject);
  });
}

// anti-spam simple: intentos de login por IP
const authTries = new Map();
function authLimited(ip) {
  const t = now(); const arr = (authTries.get(ip) || []).filter((x) => t - x < 60000); arr.push(t); authTries.set(ip, arr);
  return arr.length > 15;
}
setInterval(() => { const t = now(); for (const [k, v] of authTries) if (!v.some((x) => t - x < 60000)) authTries.delete(k); }, 60000);

function banMessage(a) {
  if (!a.banned) return null;
  if (a.banned.until && a.banned.until < now()) { a.banned = null; save(); return null; }
  return 'u are banned' + (a.banned.reason ? ': ' + a.banned.reason : '');
}

async function routePoll(req, res) {
  let body; try { body = await readBody(req); } catch (e) { return json(res, 400, { error: 'bad_request' }); }
  const out = Array.isArray(body.out) ? body.out : [];
  let s = body.sid ? sessions.get(body.sid) : null;

  if (!s) {
    if (body.sid) return json(res, 200, { error: 'bad_session', msgs: [], now: now() });
    const hello = out.find((m) => m && m.t === 'hello');
    if (!hello) return json(res, 200, { error: 'bad_session', msgs: [], now: now() });
    const err = (code, msg) => json(res, 200, { msgs: [{ t: 'error', code, msg }], now: now() });
    if (parseInt(hello.protocol, 10) !== PROTOCOL) return err('version', 'outdated mod, update FNF Online (server protocol ' + PROTOCOL + ')');
    const acc = getAcc(hello.name);
    if (!acc || !hello.token || !acc.tokens.includes(hello.token)) return err('auth', 'log in first (go back and press LOGIN)');
    const bm = banMessage(acc); if (bm) return err('banned', bm);
    if (db.settings.maintenance && !acc.owner) return json(res, 200, { msgs: [{ t: 'error', msg: 'server under maintenance, be back soon!' }], now: now() });
    s = createSession(acc, cleanText(hello.device, 20)); s.token = hello.token;
    push(s, { t: 'welcome', name: acc.name, owner: !!acc.owner });
    if (db.announce && db.announce.until > now()) push(s, { t: 'announce', msg: db.announce.msg, id: db.announce.id });
  }
  s.last = now();
  for (const m of out) {
    if (!m || typeof m.t !== 'string' || m.t === 'hello') continue;
    try { handle(s, m); } catch (e) { console.error('handler error', m.t, e); }
    if (s.closing) break;
  }
  if (body.wait && out.length === 0 && s.box.length === 0 && !s.closing) {
    await new Promise((r) => { s.waiter = r; setTimeout(r, 1500); });
    s.waiter = null; s.last = now();
  }
  const msgs = s.box; s.box = [];
  json(res, 200, { sid: s.sid, msgs, now: now() });
}

async function routeAuth(req, res, ip) {
  let b; try { b = await readBody(req); } catch (e) { return json(res, 200, { ok: false, error: 'bad request' }); }
  if (authLimited(ip)) return json(res, 200, { ok: false, error: 'too many tries, wait a minute' });
  if (parseInt(b.protocol, 10) !== PROTOCOL) return json(res, 200, { ok: false, error: 'outdated mod, please update' });
  const name = String(b.name || '').trim(), pw = String(b.password || '');
  if (!nameValid(name)) return json(res, 200, { ok: false, error: '3-16 letters, no spaces' });
  if (pw.length < 6) return json(res, 200, { ok: false, error: 'password needs at least 6 characters' });
  let acc = getAcc(name);
  if (!acc) {
    if (db.settings.maintenance) return json(res, 200, { ok: false, error: 'server under maintenance' });
    acc = makeAccount(name, pw);
  } else if (hashPass(pw, acc.salt) !== acc.hash) return json(res, 200, { ok: false, error: 'wrong password (new name = new account)' });
  const bm = banMessage(acc); if (bm) return json(res, 200, { ok: false, error: bm });
  const token = newToken(); acc.tokens.push(token); if (acc.tokens.length > 8) acc.tokens.shift(); save();
  json(res, 200, { ok: true, name: acc.name, token });
}

/* ----- transferencia de mods (relay por el servidor, SOLO con sesion iniciada) ----- */
const jobs = new Map(); // job -> {file,size,state,at,parts}
const uploads = new Map();
function safeId(s) { return String(s || '').replace(/[^a-zA-Z0-9_.-]/g, '_').slice(0, 120); }
function authReq(name, token) {
  const acc = getAcc(name);
  if (!acc || !token || !acc.tokens.includes(String(token)) || banMessage(acc)) return null;
  return acc;
}
function dirSize(dir) { let n = 0; try { for (const f of fs.readdirSync(dir)) { try { n += fs.statSync(path.join(dir, f)).size; } catch (e) {} } } catch (e) {} return n; }
function deleteMod(id) { try { fs.unlinkSync(path.join(MODS_DIR, id + '.zip')); } catch (e) {} delete db.mods[id]; jobs.delete('up-' + id); }
setInterval(() => {
  const t = now();
  for (const [id, m] of Object.entries(db.mods)) if (t - m.at > MOD_TTL) deleteMod(id);
  try { for (const f of fs.readdirSync(MODS_DIR)) if (f.endsWith('.part')) { const p = path.join(MODS_DIR, f); if (t - fs.statSync(p).mtimeMs > 3600e3) fs.unlinkSync(p); } } catch (e) {}
  save();
}, 10 * 60 * 1000);
async function routeModChunk(req, res) {
  let b; try { b = await readBody(req); } catch (e) { return json(res, 200, { ok: false, error: 'bad body' }); }
  const acc = authReq(b.name, b.token); if (!acc) return json(res, 200, { ok: false, error: 'log in first' });
  const id = safeId(b.id); const i = b.i | 0, n = b.n | 0;
  if (!id || n < 1 || n > 4000 || i < 0 || i >= n) return json(res, 200, { ok: false, error: 'bad chunk' });
  const file = path.join(MODS_DIR, id + '.zip'); const tmp = file + '.part';
  let up = uploads.get(id);
  if (i === 0) {
    const prev = db.mods[id];
    if (prev && low(prev.owner) !== low(acc.name)) return json(res, 200, { ok: false, error: 'id taken by another player' });
    if (dirSize(MODS_DIR) > MAX_STORAGE) return json(res, 200, { ok: false, error: 'server storage is full, try later' });
    const mine = Object.entries(db.mods).filter(([k, v]) => low(v.owner) === low(acc.name) && k !== id).sort((x, y) => x[1].at - y[1].at);
    while (mine.length >= 5) deleteMod(mine.shift()[0]);
    up = { size: 0, owner: low(acc.name) }; uploads.set(id, up); try { fs.unlinkSync(tmp); } catch (e) {}
  } else if (!up || up.owner !== low(acc.name)) return json(res, 200, { ok: false, error: 'upload lost, start again' });
  const buf = Buffer.from(String(b.data || ''), 'base64');
  up.size += buf.length;
  if (up.size > 600 * 1024 * 1024) { uploads.delete(id); try { fs.unlinkSync(tmp); } catch (e) {} return json(res, 200, { ok: false, error: 'mod too big' }); }
  fs.appendFileSync(tmp, buf);
  if (i + 1 === n) { fs.renameSync(tmp, file); db.mods[id] = { owner: acc.name, size: up.size, at: now() }; save(); jobs.set('up-' + id, { file, size: up.size, state: 'ready', at: now() }); uploads.delete(id); }
  json(res, 200, { ok: true });
}
function routeModStatus(res, q) {
  if (!authReq(q.get('name'), q.get('token'))) return json(res, 200, { state: 'auth' });
  const id = safeId((q.get('job') || '').replace(/^up-/, ''));
  const f = path.join(MODS_DIR, id + '.zip');
  if (id && db.mods[id] && fs.existsSync(f)) { const size = fs.statSync(f).size; jobs.set('up-' + id, { file: f, size, state: 'ready', at: now() }); return json(res, 200, { state: 'ready', size, owner: db.mods[id].owner }); }
  json(res, 200, { state: 'none' });
}
function routeModFile(res, q) {
  if (!authReq(q.get('name'), q.get('token'))) { res.writeHead(403); return res.end('log in first'); }
  const id = safeId((q.get('job') || '').replace(/^up-/, ''));
  const f = path.join(MODS_DIR, id + '.zip');
  if (!id || !db.mods[id] || !fs.existsSync(f)) { res.writeHead(404); return res.end('not found'); }
  res.writeHead(200, { 'Content-Type': 'application/zip', 'Content-Length': fs.statSync(f).size });
  fs.createReadStream(f).pipe(res);
}

const server = http.createServer(async (req, res) => {
  const ip = (req.headers['x-forwarded-for'] || req.socket.remoteAddress || '').toString().split(',')[0].trim();
  const u = new URL(req.url, 'http://x');
  try {
    if (req.method === 'OPTIONS') { res.writeHead(204, { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*', 'Access-Control-Allow-Methods': 'GET,POST,OPTIONS' }); return res.end(); }
    if (req.method === 'POST' && u.pathname === '/poll') return await routePoll(req, res);
    if (req.method === 'POST' && u.pathname === '/auth') return await routeAuth(req, res, ip);
    if (req.method === 'POST' && u.pathname === '/modchunk') return await routeModChunk(req, res);
    if (req.method === 'POST' && u.pathname === '/modprep') {
      // Descargar desde GameBanana: no soportado en este servidor; el cliente usa su descarga directa de respaldo.
      await readBody(req).catch(() => {});
      return json(res, 200, { ok: false, error: 'server mod prep not available' });
    }
    if (req.method === 'GET' && u.pathname === '/modstatus') return routeModStatus(res, u.searchParams);
    if (req.method === 'GET' && u.pathname === '/modfile') return routeModFile(res, u.searchParams);
    if (req.method === 'GET' && u.pathname === '/online') {
      const out = { online: sessions.size, maintenance: !!db.settings.maintenance };
      if (db.announce && db.announce.until > now()) { out.announce = db.announce.msg; out.announceId = db.announce.id; }
      if (db.settings.news) out.news = db.settings.news;
      return json(res, 200, out);
    }
    if (req.method === 'GET' && u.pathname === '/leaderboard') {
      const all = Object.values(db.accounts).filter((a) => a.games > 0).sort((x, y) => y.rating - x.rating || y.w - x.w);
      const top = all.slice(0, 100).map((a) => Object.assign({ name: a.name, owner: !!a.owner, badge: a.badge || null }, statsOf(a)));
      const me = getAcc(u.searchParams.get('me'));
      const out = { top };
      if (me) { const place = all.indexOf(me); out.me = Object.assign({ place: place >= 0 ? place + 1 : null }, statsOf(me)); }
      return json(res, 200, out);
    }
    if (req.method === 'GET' && u.pathname === '/' && String(req.headers.accept || '').includes('text/html')) {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      return res.end(fs.readFileSync(path.join(__dirname, 'panel.html')));
    }
    if (req.method === 'GET' && (u.pathname === '/' || u.pathname === '/health' || u.pathname === '/healthz')) {
      return json(res, 200, { ok: true, name: 'FNF Online server', protocol: PROTOCOL, online: sessions.size, uptime: Math.floor((now() - STARTED) / 1000) });
    }
    res.writeHead(404, { 'Content-Type': 'text/plain' }); res.end('not found');
  } catch (e) {
    console.error('request error', e);
    try { json(res, 500, { error: 'server_error' }); } catch (e2) {}
  }
});
server.keepAliveTimeout = 65000;
server.listen(PORT, '0.0.0.0', () => console.log(`FNF Online server listo en el puerto ${PORT} (protocolo ${PROTOCOL}). Datos en ${DATA_DIR}`));
