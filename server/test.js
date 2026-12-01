// Prueba de humo: 2 jugadores, matchmaking, relay, resultados, ranking, amigos, chat.
const { spawn } = require('child_process');
const PORT = 7791, H = 'http://127.0.0.1:' + PORT;
const post = async (p, b) => (await fetch(H + p, { method: 'POST', body: JSON.stringify(b) })).json();
const get = async (p) => (await fetch(H + p)).json();
const assert = (c, m) => { if (!c) { console.error('FAIL', m); process.exit(1); } console.log('ok  ', m); };
class C {
  constructor(name) { this.name = name; this.inbox = []; }
  async login() { const r = await post('/auth', { protocol: 24, name: this.name, password: 'secret1' }); this.token = r.token; return r; }
  async poll(out = []) { const r = await post('/poll', { sid: this.sid, out }); if (r.sid) this.sid = r.sid; this.inbox.push(...(r.msgs || [])); return r; }
  async connect() { await this.poll([{ t: 'hello', protocol: 24, name: this.name, token: this.token, device: 'pc' }]); }
  find(t) { const i = this.inbox.findIndex((m) => m.t === t); return i < 0 ? null : this.inbox.splice(i, 1)[0]; }
  async wait(t, n = 30) { for (let i = 0; i < n; i++) { const m = this.find(t); if (m) return m; await this.poll(); await new Promise((r) => setTimeout(r, 100)); } return null; }
}
(async () => {
  const srv = spawn('node', ['server.js'], { env: { ...process.env, PORT, DATA_DIR: '/tmp/fnf_test_' + Date.now() }, stdio: 'inherit' });
  await new Promise((r) => setTimeout(r, 800));
  try {
    assert((await get('/health')).ok, 'health');
    const a = new C('Alice'), b = new C('Bobby');
    assert((await a.login()).ok && (await b.login()).ok, 'login/registro');
    assert(!(await post('/auth', { protocol: 24, name: 'Alice', password: 'badpass1' })).ok, 'password incorrecta rechazada');
    await a.connect(); await b.connect();
    assert((await a.wait('welcome')).owner === true, 'welcome (primera cuenta = owner)');
    await b.wait('welcome');
    assert((await get('/online')).online === 2, '/online = 2');
    await a.poll([{ t: 'queue', mode: 'bo3', mods: [] }]); await b.poll([{ t: 'queue', mode: 'bo3', mods: [] }]);
    const ma = await a.wait('match'), mb = await b.wait('match');
    assert(ma && mb && ma.side !== mb.side && ma.opponent === 'Bobby', 'matchmaking bo3');
    const picker = ma.side === 'bf' ? a : b, other = picker === a ? b : a;
    await picker.poll([{ t: 'relay', data: { type: 'pick', song: 'bopeebo', diff: 'hard', name: 'Bopeebo' } }]);
    const rp = await other.wait('relay'); assert(rp && rp.data.type === 'pick', 'relay de pick');
    for (const round of [1, 2]) {
      await a.poll([{ t: 'result', score: 9000, misses: 1, acc: 90 }]); await b.poll([{ t: 'result', score: 5000, misses: 5, acc: 70 }]);
      const ra = await a.wait('round'); assert(ra.won === true && ra.me === round, 'ronda ' + round + ' (A gana)');
      if (round === 2) assert(ra.over && ra.seriesWon && ra.change > 0 && ra.rating > 1000, 'serie ganada + ELO');
    }
    const lb = await get('/leaderboard?me=Alice'); assert(lb.top[0].name === 'Alice' && lb.me.place === 1, 'leaderboard');
    // amigos + chat
    await a.poll([{ t: 'friend_add', name: 'Bobby' }]); await b.wait('friend_request');
    await b.poll([{ t: 'friend_accept', name: 'Alice' }]);
    await a.poll([{ t: 'friends_list' }]); const fl = await a.wait('friends'); assert(fl.list.length === 1 && fl.list[0].name === 'Bobby', 'amistad');
    await a.poll([{ t: 'chat_send', to: 'Bobby', text: 'hola' }]); const cm = await b.wait('chat_msg'); assert(cm.msg.text === 'hola', 'chat privado');
    // sala privada
    await a.poll([{ t: 'leave' }, { t: 'create_room', rules: { sudden: true } }]); const rc = await a.wait('room_created'); assert(/^[A-Z0-9]{5}$/.test(rc.code), 'codigo de 5 caracteres');
    await b.poll([{ t: 'leave' }, { t: 'join_room', code: rc.code }]); const lob = await a.wait('lobby'); assert(lob.players.length === 2, 'sala privada lobby');
    await a.poll([{ t: 'start_room' }]); const pm = await b.wait('match'); assert(pm && pm.rules.sudden && pm.ranked === false, 'start_room con reglas');
    // admin
    await a.poll([{ t: 'admin_stats' }]); assert((await a.wait('admin_stats')).stats.accounts === 2, 'admin_stats');
    await b.poll([{ t: 'admin_stats' }]); assert((await b.wait('error')).msg === 'not allowed', 'no-owner rechazado');
    console.log('\nTODO OK');
  } catch (e) { console.error(e); process.exitCode = 1; }
  srv.kill();
})();
