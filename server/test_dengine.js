// Pruebas de las extensiones de D-Engine: salas publicas, voz, mods con sesion, long-poll.
const { spawn } = require('child_process');
const PORT = 7792, H = 'http://127.0.0.1:' + PORT;
const post = async (p, b) => (await fetch(H + p, { method: 'POST', body: JSON.stringify(b) })).json();
const get = async (p) => { const r = await fetch(H + p); return r.headers.get('content-type') && r.headers.get('content-type').includes('json') ? r.json() : { status: r.status, text: await r.text() }; };
const assert = (c, m) => { if (!c) { console.error('FAIL', m); process.exit(1); } console.log('ok  ', m); };
class C {
  constructor(name) { this.name = name; this.inbox = []; }
  async login() { const r = await post('/auth', { protocol: 24, name: this.name, password: 'secret1' }); this.token = r.token; return r; }
  async poll(out = [], wait = false) { const r = await post('/poll', { sid: this.sid, out, wait }); if (r.sid) this.sid = r.sid; this.inbox.push(...(r.msgs || [])); return r; }
  async connect() { await this.poll([{ t: 'hello', protocol: 24, name: this.name, token: this.token, device: 'phone' }]); }
  find(t) { const i = this.inbox.findIndex((m) => m.t === t); return i < 0 ? null : this.inbox.splice(i, 1)[0]; }
  async wait(t, n = 30) { for (let i = 0; i < n; i++) { const m = this.find(t); if (m) return m; await this.poll(); await new Promise((r) => setTimeout(r, 80)); } return null; }
}
(async () => {
  const srv = spawn('node', ['server.js'], { env: { ...process.env, PORT, DATA_DIR: '/tmp/fnf_test2_' + Date.now(), OWNER_NAME: 'Dueno' }, stdio: 'inherit' });
  await new Promise((r) => setTimeout(r, 800));
  try {
    const a = new C('Alice'), b = new C('Bobby'), c = new C('Carlos');
    for (const x of [a, b, c]) { assert((await x.login()).ok, 'login ' + x.name); await x.connect(); }
    // salas publicas
    await a.poll([{ t: 'create_room', public: true, title: 'Sala de Alice', info: 'Week 1 - Bopeebo' }]);
    const rc = await a.wait('room_created'); assert(rc.public === true, 'sala publica creada');
    await b.poll([{ t: 'rooms_list' }]); const rl = await b.wait('rooms');
    assert(rl.list.length === 1 && rl.list[0].title === 'Sala de Alice' && rl.list[0].host === 'Alice', 'rooms_list muestra la sala publica');
    await c.poll([{ t: 'create_room' }]); await c.wait('room_created');
    await b.poll([{ t: 'rooms_list' }]); assert((await b.wait('rooms')).list.length === 1, 'sala privada NO aparece en la lista');
    await a.poll([{ t: 'room_info', info: 'Mod X - Cancion Y' }]); const lb0 = await a.wait('lobby'); assert(lb0.info === 'Mod X - Cancion Y', 'room_info actualiza');
    // seekers
    await c.poll([{ t: 'leave' }, { t: 'queue', mode: 'normal', mods: [] }]);
    await b.poll([{ t: 'rooms_list' }]); const rl2 = await b.wait('rooms'); assert(rl2.seekers.some((s) => s.name === 'Carlos'), 'se ve quien esta buscando partida');
    await c.poll([{ t: 'cancel' }]);
    // unirse y voz
    await b.poll([{ t: 'join_room', code: rc.code }]); await a.wait('lobby');
    await a.poll([{ t: 'voice', d: 'AAAA', q: 1 }]); const v = await b.wait('voice'); assert(v && v.from === 'Alice' && v.d === 'AAAA', 'voz llega al otro jugador de la sala');
    await a.poll([{ t: 'voice', d: 'x'.repeat(9000) }]); await b.poll(); assert(!b.find('voice'), 'voz demasiado grande se descarta');
    // long-poll
    const t0 = Date.now(); const lp = b.poll([], true); setTimeout(() => a.poll([{ t: 'voice', d: 'BBBB', q: 2 }]), 300); const r = await lp;
    assert(Date.now() - t0 < 1400 && r.msgs.some((m) => m.t === 'voice'), 'long-poll despierta al llegar un mensaje');
    // mods: auth + dueno
    const chunk = (who, id, i, n, token) => post('/modchunk', { name: who.name, token: token === undefined ? who.token : token, id, i, n, data: Buffer.from('hola' + i).toString('base64') });
    assert(!(await chunk(a, 'mi-mod', 0, 1, 'tokenfalso')).ok, 'subir mod sin sesion valida se rechaza');
    assert((await chunk(a, 'mi-mod', 0, 2)).ok && (await chunk(a, 'mi-mod', 1, 2)).ok, 'subida en 2 partes');
    assert(!(await chunk(b, 'mi-mod', 0, 1)).ok, 'otro jugador NO puede sobrescribir mi mod');
    const st = await get('/modstatus?job=up-mi-mod&name=Bobby&token=' + b.token); assert(st.state === 'ready', 'modstatus con sesion');
    assert((await get('/modstatus?job=up-mi-mod')).state === 'auth', 'modstatus sin sesion se rechaza');
    assert((await get('/modfile?job=up-mi-mod')).status === 403, 'descarga sin sesion se rechaza (403)');
    const f = await fetch(H + '/modfile?job=up-mi-mod&name=Bobby&token=' + b.token); const buf = Buffer.from(await f.arrayBuffer());
    assert(f.status === 200 && buf.toString() === 'hola0hola1', 'descarga con sesion y contenido correcto');
    assert((await chunk(a, '../../etc/passwd', 0, 1)).ok, 'id con ../ se sanea (no sale de la carpeta)');
    console.log('\nTODO OK (extensiones D-Engine)');
  } catch (e) { console.error(e); process.exitCode = 1; }
  srv.kill();
})();
