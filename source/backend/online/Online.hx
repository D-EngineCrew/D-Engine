package backend.online;

import haxe.Json;
import haxe.io.Bytes;
import sys.thread.Thread;
import sys.thread.Mutex;
import backend.WeekData;
import backend.Song;
import backend.Song.SwagSong;
import backend.Highscore;
import backend.DEngineDifficulty;
import haxe.crypto.Base64;
import haxe.crypto.Crc32;
import haxe.io.BytesOutput;
import haxe.io.BytesInput;
import haxe.io.Path;
import haxe.zip.Entry;

/**
 * D-Engine Online: cliente del servidor (carpeta server/).
 * La red corre en un hilo aparte; los mensajes se procesan en el hilo del juego.
 */
class Online
{
	public static inline var PROTOCOL:Int = 24;

	public static var playerName:String = '';
	public static var view:String = 'login';
	public static var status:String = '';
	public static var dirty:Bool = true;

	public static var match:Dynamic = null;
	public static var lobby:Dynamic = null;
	public static var rooms:Array<Dynamic> = [];
	public static var board:Array<Dynamic> = [];
	public static var chat:Array<String> = [];
	public static var result:String = '';
	public static var hud:String = '';
	public static var friends:Array<Dynamic> = [];
	public static var requests:Array<Dynamic> = [];
	public static var dm:Array<String> = [];
	public static var dmWith:String = '';
	public static var invite:Dynamic = null;
	public static var isOwner:Bool = false;
	public static var adminText:String = '';
	public static var micOn:Bool = false;
	static var specTitle:String = '';
	static var specSong:String = '';
	static var specLog:String = '';
	static var specScores:Map<String, String> = new Map();
	static var mic:Dynamic = null;
	static var micFn:Dynamic->Void = null;
	static var vqueue:Array<Bytes> = [];
	static var vplaying:Bool = false;
	static var token:String = '';

	public static var inSong:Bool = false;
	public static var startPending:Bool = false;
	public static var myPick:Bool = false;
	public static var picked:Dynamic = null;
	public static var seriesOver:Bool = false;

	static var others:Int = 1;
	static var readyCount:Int = 0;
	static var quitAt:Float = 0;
	static var hooked:Bool = false;
	static var generation:Int = 0;
	static var lock:Mutex = new Mutex();
	static var outbox:Array<Dynamic> = [];
	static var inbox:Array<Dynamic> = [];

	public static function init():Void
	{
		if (hooked) return;
		hooked = true;
		micFn = onMic;
		FlxG.signals.preUpdate.add(pump);
	}

	public static function go(next:String, ?msg:String):Void
	{
		view = next;
		status = msg != null ? msg : '';
		dirty = true;
	}

	public static function send(msg:Dynamic):Void
	{
		lock.acquire();
		outbox.push(msg);
		lock.release();
	}

	static function relay(data:Dynamic):Void send({t: 'relay', data: data});

	public static function normalizeUrl(u:String):String
	{
		u = u.trim();
		while (u.endsWith('/')) u = u.substr(0, u.length - 1);
		if (u.indexOf('://') < 0)
		{
			var local:Bool = u.startsWith('localhost') || ~/^[0-9]+\./.match(u);
			u = (local ? 'http://' : 'https://') + u;
		}
		return u;
	}

	/** Con password inicia sesion (o crea la cuenta); sin password usa el token guardado. */
	public static function login(url:String, user:String, password:String):Void
	{
		var base:String = normalizeUrl(url);
		var token:String = FlxG.save.data.onlineToken;
		var sameAccount:Bool = FlxG.save.data.onlineUrl == base && FlxG.save.data.onlineName == user;
		if (password == '' && (!sameAccount || token == null))
		{
			go('login', 'Escribe tu contraseña');
			return;
		}
		FlxG.save.data.onlineUrl = base;
		FlxG.save.data.onlineName = user;
		FlxG.save.flush();

		Online.token = token != null ? token : '';
		var gen:Int = ++generation;
		lock.acquire();
		outbox = [];
		inbox = [];
		lock.release();
		go('login', 'Conectando... (un servidor gratis puede tardar 1 minuto)');
		Thread.create(function() run(gen, base, user, password, token));
	}

	public static function logout():Void
	{
		generation++; // el hilo envia 'bye' y termina
		match = null;
		lobby = null;
		picked = null;
		setMic(false);
		isOwner = false;
		inSong = false;
		startPending = false;
		chat = [];
		friends = [];
		requests = [];
		invite = null;
		go('login');
	}

	/* ---------------------------------------------------------------- hilo de red */

	static function emit(gen:Int, msg:Dynamic):Void
	{
		lock.acquire();
		if (gen == generation) inbox.push(msg);
		lock.release();
	}

	static function request(url:String, body:Dynamic):Dynamic
	{
		var res:Dynamic = null;
		try
		{
			var http = new haxe.Http(url);
			http.cnxTimeout = 60;
			http.onData = function(d:String) res = Json.parse(d);
			http.onError = function(e:String) trace('Online: $e');
			if (body != null)
			{
				http.addHeader('Content-Type', 'application/json');
				http.setPostBytes(Bytes.ofString(Json.stringify(body)));
			}
			http.request(body != null);
		}
		catch (e:Dynamic) trace('Online: $e');
		return res;
	}

	static function run(gen:Int, base:String, user:String, password:String, token:String):Void
	{
		#if android
		try
		{
			sys.ssl.Socket.DEFAULT_CA = sys.ssl.Certificate.loadPath('/system/etc/security/cacerts');
		}
		catch (e:Dynamic) trace('Online certificados: $e');
		#end

		if (password != '')
		{
			var auth:Dynamic = request(base + '/auth', {protocol: PROTOCOL, name: user, password: password});
			if (auth == null || auth.ok != true)
			{
				emit(gen, {t: '_fail', msg: auth == null ? 'No se pudo conectar con el servidor' : auth.error});
				return;
			}
			token = auth.token;
			user = auth.name;
			emit(gen, {t: '_token', token: token});
			emit(gen, {t: '_auth', token: token});
		}

		var sid:String = null;
		var fails:Int = 0;
		while (gen == generation)
		{
			lock.acquire();
			var out:Array<Dynamic> = outbox;
			outbox = [];
			lock.release();

			var body:Array<Dynamic> = out.copy();
			if (sid == null)
				body.unshift({t: 'hello', protocol: PROTOCOL, name: user, token: token, device: #if mobile 'phone' #else 'pc' #end});

			var r:Dynamic = request(base + '/poll', {sid: sid, out: body, wait: true});
			if (r == null)
			{
				if (++fails > 5)
				{
					emit(gen, {t: '_fail', msg: 'Se perdió la conexión'});
					return;
				}
				lock.acquire();
				outbox = out.concat(outbox);
				lock.release();
				Sys.sleep(1);
				continue;
			}
			fails = 0;
			if (r.error != null)
			{
				emit(gen, {t: '_fail', msg: 'La sesión se cerró, vuelve a entrar'});
				return;
			}
			if (r.sid != null) sid = r.sid;
			var msgs:Array<Dynamic> = r.msgs;
			if (msgs != null) for (m in msgs) emit(gen, m);
			if (sid == null) return; // el servidor rechazo la entrada
			Sys.sleep(0.05);
		}
		if (sid != null) request(base + '/poll', {sid: sid, out: [{t: 'bye'}]});
	}

	public static function loadBoard():Void
	{
		var gen:Int = generation;
		var url:String = FlxG.save.data.onlineUrl + '/leaderboard';
		Thread.create(function()
		{
			var r:Dynamic = request(url, null);
			if (r != null) emit(gen, {t: '_board', top: r.top});
		});
	}

	/* ---------------------------------------------------------------- mensajes */

	static function pump():Void
	{
		lock.acquire();
		var msgs:Array<Dynamic> = inbox;
		inbox = [];
		lock.release();
		for (m in msgs)
		{
			try handle(m)
			catch (e:Dynamic) trace('Online mensaje: $e');
		}
	}

	static function drop(msg:String):Void
	{
		var wasInSong:Bool = inSong;
		logout();
		status = msg;
		if (wasInSong)
		{
			inSong = true;
			seriesOver = true;
			result = msg;
			hud = msg;
		}
	}

	static function handle(m:Dynamic):Void
	{
		switch (Std.string(m.t))
		{
			case '_token': token = m.token;
			case '_mod': status = m.msg;
			case '_modok':
				Mods.updatedOnState = false;
				status = m.msg;
			case '_auth':
				FlxG.save.data.onlineToken = m.token;
				FlxG.save.flush();
			case '_fail': drop(m.msg);
			case 'welcome':
				playerName = m.name;
				isOwner = m.owner == true;
				go('menu', 'Conectado como ' + playerName);
			case 'error':
				status = m.msg;
				if (m.code == 'auth' || m.code == 'version' || m.code == 'banned') drop(m.msg);
			case 'kicked': drop(m.msg);
			case 'announce': status = m.msg;
			case 'timed_out':
				match = null;
				go('menu', m.msg);
			case 'queued': status = 'Buscando rival... en cola: ' + m.count;
			case 'room_created':
				lobby = {code: m.code, players: [playerName], you: 'host'};
				go('lobby');
			case 'lobby':
				lobby = m;
				go('lobby');
			case 'lobby_closed':
				lobby = null;
				go('menu', m.msg);
			case 'rooms': rooms = m.list;
			case 'match':
				match = m;
				lobby = null;
				myPick = m.side == 'bf';
				others = m.party == true ? (m.players : Array<Dynamic>).length - 1 : 1;
				picked = null;
				seriesOver = false;
				hud = '';
				go('match');
			case 'relay': onRelay(m.data, m.slot);
			case 'round':
				var won:Null<Bool> = m.won;
				if (m.over == true) won = m.seriesWon;
				result = (won == null ? 'Empate' : (won ? '¡Ganaste!' : 'Perdiste'));
				if (match != null && match.party != true) result += '\nMarcador ' + m.me + ' - ' + m.them;
				if (m.rating != null) result += '\nRanking: ' + m.rating + ' (' + m.rank + ')';
				seriesOver = m.over == true;
				picked = null;
				if (!seriesOver && match != null && match.party != true) myPick = !myPick;
				if (!inSong) go('result');
			case 'opponent_left':
				if (!seriesOver && match != null) endEarly('El rival se fue');
			case 'party_left':
				if (seriesOver) return;
				others--;
				status = m.name + ' salió de la partida';
				if (others < 1) endEarly('Todos se fueron');
			case 'gchat_history':
				chat = [for (c in (m.msgs : Array<Dynamic>)) c.from + ': ' + c.text];
			case 'gchat_msg': chat.push(m.msg.from + ': ' + m.msg.text);
			case '_board': board = m.top;
			case 'voice':
				playVoice(m.d, m.q);
				return;
			case 'spec_start':
				specTitle = m.a + ' vs ' + m.b;
				specSong = '';
				specLog = '';
				specScores = new Map();
				go('spec');
			case 'spec':
				if (m.data != null && m.data.type == 'pick') specSong = Std.string(m.data.song);
				if (m.data != null && m.data.type == 'score') specScores.set(m.from, m.data.score + ' | fallos ' + m.data.misses);
			case 'spec_round':
				specLog = 'Ronda ' + m.round + ': ' + (m.winner != null ? 'ganó ' + m.winner : 'empate') + (m.over == true ? ' (serie terminada)' : '');
			case 'spec_end': go('menu', m.msg);
			case 'admin_done':
				status = m.msg;
			case 'admin_list':
				adminText = 'Conectados:\n' + [for (p in (m.players : Array<Dynamic>)) p.name + ' - ' + p.status + ' - ' + p.device].slice(0, 12).join('\n');
			case 'admin_stats':
				var st:Dynamic = m.stats;
				adminText = 'Conectados ' + st.online + '  Buscando ' + st.searching + '\nPartidas ' + st.matches + '  Salas ' + st.rooms + '\nCuentas ' + st.accounts + '  Baneadas ' + st.banned + '\nPico hoy ' + st.peak + '  Partidas hoy ' + st.matchesToday;
			case 'friends': friends = m.list;
			case 'friend_requests': requests = m.list;
			case 'friend_msg': status = m.msg;
			case 'friend_request':
				status = m.from + ' te envió una solicitud de amistad';
				send({t: 'friend_requests'});
			case 'invited':
				invite = m;
				status = m.from + ' te invita a su sala';
			case 'invite_sent': status = 'Invitación enviada a ' + m.to;
			case 'chat_history':
				dmWith = m.with;
				dm = [for (c in (m.msgs : Array<Dynamic>)) dmLine(c)];
			case 'chat_msg':
				if (m.msg.from == dmWith || m.msg.to == dmWith) dm.push(dmLine(m.msg));
				else status = 'Mensaje de ' + m.msg.from;
			default:
		}
		dirty = true;
	}

	static function dmLine(c:Dynamic):String
		return c.from + ': ' + (c.text != null && c.text != '' ? c.text : c.sticker);

	/** Si juegas de oponente: cambia de personaje y de lado las notas (tu lado pasa a ser el de Dad). */
	static function flipSong():Void
	{
		var s:SwagSong = PlayState.SONG;
		var p1:String = s.player1;
		s.player1 = s.player2;
		s.player2 = p1;
		for (sec in s.notes)
		{
			sec.mustHitSection = !sec.mustHitSection;
			for (n in sec.sectionNotes) n[1] = (Std.int(n[1]) + 4) % 8;
		}
	}

	/** Juegas de oponente en una partida: la vista se espeja (Dad a la izquierda, tus flechas a la izquierda). */
	public static inline function isMirror():Bool return inSong && FlxG.save.data.onlineOpponent == true;

	public static function specText():String
	{
		var lines:Array<String> = [specTitle, specSong != '' ? 'Canción: ' + specSong : 'Eligiendo canción...'];
		for (k in specScores.keys()) lines.push(k + ': ' + specScores.get(k));
		if (specLog != '') lines.push(specLog);
		return lines.join('\n');
	}

	/* ---------------------------------------------------------------- voz (mejor esfuerzo) */

	public static function setMic(on:Bool):Void
	{
		if (!on)
		{
			micOn = false;
			if (mic != null) try mic.removeEventListener('sampleData', micFn) catch (e:Dynamic) {}
			return;
		}
		#if android
		try
		{
			AndroidPermissions.requestPermissions(['RECORD_AUDIO']);
		}
		catch (e:Dynamic) trace('Online permiso mic: $e');
		#end
		try
		{
			var cls:Dynamic = Type.resolveClass('openfl.media.Microphone');
			if (cls == null) throw 'sin clase';
			mic = Reflect.callMethod(cls, Reflect.field(cls, 'getMicrophone'), []);
			if (mic == null) throw 'sin micrófono';
			Reflect.setProperty(mic, 'rate', 11);
			mic.addEventListener('sampleData', micFn);
			micOn = true;
		}
		catch (e:Dynamic)
		{
			micOn = false;
			status = 'Micrófono no disponible en este dispositivo';
		}
		dirty = true;
	}

	static function onMic(e:Dynamic):Void
	{
		if (!micOn || (match == null && lobby == null)) return;
		var data:Dynamic = e.data;
		data.endian = 'littleEndian';
		data.position = 0;
		var n:Int = Std.int(data.bytesAvailable / 4);
		var pcm:Bytes = Bytes.alloc(n * 2);
		for (i in 0...n)
		{
			var f:Float = data.readFloat();
			var v:Int = Std.int(Math.max(-1, Math.min(1, f)) * 32767);
			if (v < 0) v += 65536;
			pcm.set(i * 2, v & 255);
			pcm.set(i * 2 + 1, v >> 8);
		}
		var pos:Int = 0;
		while (pos < pcm.length)
		{
			var len:Int = Std.int(Math.min(5000, pcm.length - pos));
			send({t: 'voice', d: Base64.encode(pcm.sub(pos, len)), q: 11025});
			pos += len;
		}
	}

	static function playVoice(b64:String, rate:Int):Void
	{
		var pcm:Bytes = Base64.decode(b64);
		var o:BytesOutput = new BytesOutput();
		var r:Int = rate > 0 ? rate : 11025;
		o.writeString('RIFF');
		o.writeInt32(36 + pcm.length);
		o.writeString('WAVEfmt ');
		o.writeInt32(16);
		o.writeUInt16(1);
		o.writeUInt16(1);
		o.writeInt32(r);
		o.writeInt32(r * 2);
		o.writeUInt16(2);
		o.writeUInt16(16);
		o.writeString('data');
		o.writeInt32(pcm.length);
		o.writeBytes(pcm, 0, pcm.length);
		vqueue.push(o.getBytes());
		if (vqueue.length > 8) vqueue.shift();
		nextVoice();
	}

	static function nextVoice():Void
	{
		if (vplaying || vqueue.length == 0) return;
		var buf:lime.media.AudioBuffer = lime.media.AudioBuffer.fromBytes(vqueue.shift());
		if (buf == null) return;
		var snd:FlxSound = new FlxSound();
		snd.loadEmbedded(openfl.media.Sound.fromAudioBuffer(buf));
		snd.autoDestroy = true;
		snd.onComplete = function()
		{
			vplaying = false;
			nextVoice();
		};
		FlxG.sound.list.add(snd);
		vplaying = true;
		snd.play();
	}

	/* ---------------------------------------------------------------- mods (subir / descargar) */

	static function fixId(id:String):String return ~/[^a-zA-Z0-9_.-]/g.replace(id, '_');

	static function addDir(dir:String, rel:String, out:List<Entry>, total:Array<Int>):Void
	{
		for (f in FileSystem.readDirectory(dir))
		{
			var full:String = dir + '/' + f;
			var name:String = rel + f;
			if (FileSystem.isDirectory(full))
			{
				addDir(full, name + '/', out, total);
				continue;
			}
			total[0] += FileSystem.stat(full).size;
			if (total[0] > 80 * 1048576) return;
			var data:Bytes = File.getBytes(full);
			var e:Entry = {fileName: name, fileSize: data.length, fileTime: Date.now(), compressed: false, dataSize: data.length, data: data, crc32: Crc32.make(data)};
			haxe.zip.Tools.compress(e, 1);
			out.add(e);
		}
	}

	static function mkdirs(p:String):Void
	{
		if (p == '' || FileSystem.exists(p)) return;
		mkdirs(Path.directory(p));
		FileSystem.createDirectory(p);
	}

	public static function uploadMod(folder:String):Void
	{
		var gen:Int = generation;
		var base:String = FlxG.save.data.onlineUrl;
		var user:String = FlxG.save.data.onlineName;
		var tk:String = token;
		var dir:String = Paths.mods(folder);
		Thread.create(function()
		{
			function say(msg:String) emit(gen, {t: '_mod', msg: msg});
			try
			{
				say('Comprimiendo ' + folder + '...');
				var entries:List<Entry> = new List<Entry>();
				var total:Array<Int> = [0];
				addDir(dir, '', entries, total);
				if (total[0] > 80 * 1048576)
				{
					say('El mod pesa más de 80 MB');
					return;
				}
				var o:BytesOutput = new BytesOutput();
				new haxe.zip.Writer(o).write(entries);
				var zip:Bytes = o.getBytes();
				var id:String = fixId(folder);
				var step:Int = 3 * 1048576;
				var n:Int = Std.int(Math.ceil(zip.length / step));
				for (i in 0...n)
				{
					var part:Bytes = zip.sub(i * step, Std.int(Math.min(step, zip.length - i * step)));
					var r:Dynamic = request(base + '/modchunk', {name: user, token: tk, id: id, i: i, n: n, data: Base64.encode(part)});
					if (r == null || r.ok != true)
					{
						say('No se pudo subir: ' + (r == null ? 'sin conexión' : r.error));
						return;
					}
					say('Subiendo ' + folder + ' ' + (i + 1) + '/' + n);
				}
				say('Subido. ID del mod: ' + id + ' (pásaselo a tus amigos; dura 7 días)');
			}
			catch (e:Dynamic) say('Error al subir: ' + e);
		});
	}

	public static function downloadMod(rawId:String):Void
	{
		var gen:Int = generation;
		var id:String = fixId(rawId);
		var url:String = FlxG.save.data.onlineUrl + '/modfile?job=up-' + StringTools.urlEncode(id) + '&name=' + StringTools.urlEncode(FlxG.save.data.onlineName) + '&token=' + token;
		var dir:String = Paths.mods(id);
		Thread.create(function()
		{
			function say(msg:String) emit(gen, {t: '_mod', msg: msg});
			if (id.startsWith('.') || FileSystem.exists(dir))
			{
				say('Ya tienes un mod con ese nombre');
				return;
			}
			say('Descargando ' + id + '...');
			var bytes:Bytes = null;
			try
			{
				var http = new haxe.Http(url);
				http.cnxTimeout = 60;
				http.onBytes = function(b:Bytes) bytes = b;
				http.onError = function(e:String) trace('Online: $e');
				http.request(false);
			}
			catch (e:Dynamic) trace('Online: $e');
			if (bytes == null)
			{
				say('No se pudo descargar (revisa el ID)');
				return;
			}
			try
			{
				for (e in haxe.zip.Reader.readZip(new BytesInput(bytes)))
				{
					var name:String = e.fileName;
					if (name.indexOf('..') >= 0 || name.startsWith('/') || name.indexOf(':') >= 0) continue;
					if (name.endsWith('/'))
					{
						mkdirs(dir + '/' + name);
						continue;
					}
					haxe.zip.Tools.uncompress(e);
					mkdirs(Path.directory(dir + '/' + name));
					File.saveBytes(dir + '/' + name, e.data);
				}
				emit(gen, {t: '_modok', msg: 'Mod ' + id + ' instalado. Ya aparece en Mods y Freeplay'});
			}
			catch (e:Dynamic) say('El archivo del mod está dañado: ' + e);
		});
	}

	static function endEarly(msg:String):Void
	{
		seriesOver = true;
		picked = null;
		startPending = false;
		result = msg;
		hud = msg;
		if (!inSong) go('result');
	}

	static function onRelay(d:Dynamic, slot:Int):Void
	{
		if (d == null || match == null) return;
		switch (Std.string(d.type))
		{
			case 'pick':
				if (prepare(d))
				{
					picked = d;
					relay({type: 'ready'});
					status = 'Elegida: ' + d.song + '. Esperando inicio...';
				}
				else
				{
					relay({type: 'nosong'});
					status = 'No tienes la canción ' + d.song;
				}
			case 'ready':
				if (myPick && picked != null && ++readyCount >= others)
				{
					relay({type: 'go'});
					startPending = true;
				}
			case 'nosong':
				if (myPick)
				{
					picked = null;
					relay({type: 'cancel_pick'});
					status = 'Alguien no tiene esa canción. Elige otra';
				}
			case 'cancel_pick': picked = null;
			case 'go':
				if (picked != null) startPending = true;
			case 'score':
				var who:String = match.party == true ? Std.string((match.players : Array<Dynamic>)[slot]) : Std.string(match.opponent);
				var line:String = who + ': ' + d.score + ' | fallos ' + d.misses;
				var lines:Array<String> = [for (l in hud.split('\n')) if (l != '' && !l.startsWith(who + ':')) l];
				lines.push(line);
				hud = lines.join('\n');
			default:
		}
	}

	/* ---------------------------------------------------------------- canciones */

	public static function songList():Array<Dynamic>
	{
		var list:Array<Dynamic> = [];
		WeekData.reloadWeekFiles(false);
		for (weekName in WeekData.weeksList)
		{
			var week:WeekData = WeekData.weeksLoaded.get(weekName);
			for (s in week.songs) list.push({week: weekName, song: Std.string(s[0])});
		}
		return list;
	}

	/** Carpeta del mod + lista de dificultades de una semana. */
	public static function difficulties(weekName:String, song:String):Array<String>
	{
		var week:WeekData = WeekData.weeksLoaded.get(weekName);
		WeekData.setDirectoryFromWeek(week);
		PlayState.storyWeek = WeekData.weeksList.indexOf(weekName);
		Difficulty.loadFromWeek(week);
		DEngineDifficulty.extend(song);
		// solo dificultades que tengan chart (mods como Feat Bad Bunny solo traen -hard)
		var path:String = Paths.formatToSongPath(song);
		var out:Array<String> = [];
		for (i in 0...Difficulty.list.length)
			if (Paths.fileExists('data/' + path + '/' + path + Difficulty.getFilePath(i) + '.json', TEXT)) out.push(Difficulty.list[i]);
		return out.length > 0 ? out : Difficulty.list.copy();
	}

	static function prepare(d:Dynamic):Bool
	{
		try
		{
			var wanted:String = Std.string(d.song);
			var exists:Bool = false;
			// solo canciones que esten instaladas (nunca rutas enviadas por otro jugador)
			for (s in songList()) if (Std.string(s.week) == Std.string(d.week) && Std.string(s.song) == wanted) exists = true;
			if (!exists) return false;
			var diffs:Array<String> = difficulties(Std.string(d.week), wanted);
			var diff:Int = diffs.indexOf(Std.string(d.diff));
			if (diff < 0) return false;
			var path:String = Paths.formatToSongPath(wanted);
			PlayState.SONG = Song.loadFromJson(Highscore.formatSong(path, diff), path);
			PlayState.isStoryMode = false;
			PlayState.storyDifficulty = diff;
			if (FlxG.save.data.onlineOpponent == true) flipSong();
			return PlayState.SONG != null;
		}
		catch (e:Dynamic) trace('Online cancion: $e');
		return false;
	}

	public static function pickSong(week:String, song:String, diff:String):Void
	{
		var d:Dynamic = {type: 'pick', week: week, song: song, name: song, diff: diff};
		if (!prepare(d))
		{
			go('match', 'No se pudo cargar ' + song);
			return;
		}
		picked = d;
		readyCount = 0;
		relay(d);
		go('match', 'Esperando a los demás...');
	}

	public static function sendScore(score:Int, misses:Int):Void
	{
		if (match != null && !seriesOver) relay({type: 'score', score: score, misses: misses});
	}

	public static function finishSong(score:Int, misses:Int, percent:Float):Void
	{
		inSong = false;
		if (match == null)
			go(view == 'login' ? 'login' : 'result', status);
		else if (seriesOver)
			go('result');
		else
		{
			send({t: 'result', score: score, misses: misses, acc: Math.isNaN(percent) ? 0 : Math.round(percent * 10000) / 100});
			go('wait', 'Esperando el resultado de los demás...');
		}
		hud = '';
	}

	/** Pide confirmar: devuelve true en la segunda pulsacion dentro de 3 segundos. */
	public static function confirmQuit():Bool
	{
		var t:Float = Sys.time();
		if (t - quitAt < 3) return true;
		quitAt = t;
		hud = 'Pulsa pausa otra vez para abandonar';
		return false;
	}

	public static function leaveMatch():Void
	{
		setMic(false);
		inSong = false;
		startPending = false;
		match = null;
		lobby = null;
		picked = null;
		hud = '';
		if (view != 'login')
		{
			send({t: 'leave'});
			go('menu');
		}
	}
}
