package states;

import backend.online.Online;
import flixel.group.FlxGroup;
import flixel.input.keyboard.FlxKey;
import lime.app.Application;
import lime.ui.KeyCode;
import lime.ui.KeyModifier;

/** D-Engine: interfaz del modo online (tactil y raton). */
class OnlineState extends MusicBeatState
{
	static inline var PER_PAGE:Int = 10;

	var ui:FlxGroup;
	var buttons:Array<{x:Float, y:Float, w:Float, h:Float, fn:Void->Void}> = [];
	var values:Map<String, String> = new Map();
	var field:String = '';
	var page:Int = 0;
	var songs:Array<Dynamic> = null;
	var chosen:Dynamic = null;
	var diffs:Array<String> = [];
	var sel:String = '';

	override function create()
	{
		Online.init();
		if (Online.inSong) Online.leaveMatch(); // se salio de la cancion por otra via

		var url:String = FlxG.save.data.onlineUrl;
		var user:String = FlxG.save.data.onlineName;
		values.set('url', url != null ? url : '');
		values.set('user', user != null ? user : '');
		values.set('pass', '');
		values.set('code', '');
		values.set('chat', '');
		values.set('friend', '');
		values.set('modid', '');
		values.set('adminname', '');
		values.set('announce', '');

		var bg:FlxSprite = new FlxSprite().loadGraphic(Paths.image('menuDesat'));
		bg.color = 0xFF3B2A6E;
		bg.screenCenter();
		add(bg);
		ui = new FlxGroup();
		add(ui);

		// al escribir, 0/+/- no deben cambiar el volumen
		FlxG.sound.muteKeys = [];
		FlxG.sound.volumeDownKeys = [];
		FlxG.sound.volumeUpKeys = [];
		FlxG.mouse.visible = true;
		Application.current.window.onTextInput.add(onText);
		Application.current.window.onKeyDown.add(onKey);
		Online.dirty = true;
		super.create();
	}

	override function destroy()
	{
		Application.current.window.onTextInput.remove(onText);
		Application.current.window.onKeyDown.remove(onKey);
		Application.current.window.textInputEnabled = false;
		FlxG.sound.muteKeys = TitleState.muteKeys;
		FlxG.sound.volumeDownKeys = TitleState.volumeDownKeys;
		FlxG.sound.volumeUpKeys = TitleState.volumeUpKeys;
		FlxG.mouse.visible = false;
		super.destroy();
	}

	function onText(text:String):Void
	{
		if (field == '') return;
		var max:Int = field == 'url' ? 100 : (field == 'chat' ? 120 : (field == 'code' ? 5 : 32));
		var value:String = values.get(field) + text;
		if (field != 'chat') value = StringTools.replace(value, ' ', '');
		if (field == 'code') value = value.toUpperCase();
		values.set(field, value.substr(0, max));
		Online.dirty = true;
	}

	function onKey(key:KeyCode, mod:KeyModifier):Void
	{
		if (field == '') return;
		if (key == KeyCode.BACKSPACE)
		{
			var v:String = values.get(field);
			values.set(field, v.substr(0, v.length - 1));
		}
		else if (key == KeyCode.RETURN)
			focus('');
		Online.dirty = true;
	}

	function focus(id:String):Void
	{
		field = id;
		Application.current.window.textInputEnabled = id != '';
		Online.dirty = true;
	}

	override function update(elapsed:Float)
	{
		super.update(elapsed);

		if (Online.startPending)
		{
			Online.startPending = false;
			Online.inSong = true;
			focus('');
			FlxG.sound.music.volume = 0;
			LoadingState.loadAndSwitchState(new PlayState());
			return;
		}

		var back:Bool = FlxG.keys.justPressed.ESCAPE #if android || FlxG.android.justReleased.BACK #end;
		if (back)
		{
			goBack();
			return;
		}

		var tapped:Bool = false;
		var tx:Float = 0;
		var ty:Float = 0;
		#if mobile
		for (touch in FlxG.touches.list)
			if (touch.justPressed)
			{
				tapped = true;
				tx = touch.screenX;
				ty = touch.screenY;
			}
		#else
		if (FlxG.mouse.justPressed)
		{
			tapped = true;
			tx = FlxG.mouse.screenX;
			ty = FlxG.mouse.screenY;
		}
		#end
		if (tapped)
			for (b in buttons)
				if (tx >= b.x && tx <= b.x + b.w && ty >= b.y && ty <= b.y + b.h)
				{
					FlxG.sound.play(Paths.sound('scrollMenu'));
					Online.dirty = true;
					b.fn();
					break;
				}

		if (Online.dirty) redraw();
	}

	function goBack():Void
	{
		if (Online.view == 'lobby' || Online.view == 'queue') Online.setMic(false);
		focus('');
		chosen = null;
		switch (Online.view)
		{
			case 'spec':
				Online.send({t: 'spectate_stop'});
				Online.go('friend');
			case 'mods', 'admin':
				Online.go('menu');
			case 'admin_text': Online.go('admin');
			case 'friends': Online.go(Online.lobby != null ? 'lobby' : 'menu');
			case 'friend': Online.go('friends');
			case 'dm': Online.go('friend');
			case 'login', 'menu':
				Online.logout();
				MusicBeatState.switchState(new MainMenuState());
			case 'match', 'wait', 'result':
				Online.leaveMatch();
			default:
				Online.lobby = null;
				if (Online.view == 'chat') Online.send({t: 'gchat_leave'});
				Online.send({t: 'cancel'});
				Online.go('menu');
		}
	}

	/* ---------------------------------------------------------------- dibujo */

	function label(text:String, y:Float, size:Int = 24, color:Int = 0xFFFFFFFF):Void
	{
		var t:FlxText = new FlxText(40, y, FlxG.width - 80, text, size);
		t.setFormat(Paths.font('vcr.ttf'), size, color, CENTER, OUTLINE, 0xFF000000);
		ui.add(t);
	}

	function button(text:String, x:Float, y:Float, w:Int, fn:Void->Void, color:Int = 0xE6151025):Void
	{
		var box:FlxSprite = new FlxSprite(x, y).makeGraphic(w, 56, color);
		ui.add(box);
		var t:FlxText = new FlxText(x + 8, y + 15, w - 16, text, 22);
		t.setFormat(Paths.font('vcr.ttf'), 22, 0xFFFFFFFF, CENTER);
		t.wordWrap = false;
		ui.add(t);
		buttons.push({x: x, y: y, w: w, h: 56, fn: fn});
	}

	function wide(text:String, y:Float, fn:Void->Void, color:Int = 0xE6151025):Void
		button(text, (FlxG.width - 600) / 2, y, 600, fn, color);

	function half(text:String, side:Int, y:Float, fn:Void->Void, color:Int = 0xE6151025):Void
		button(text, side == 0 ? 160 : 680, y, 440, fn, color);

	function input(id:String, title:String, y:Float):Void
	{
		var v:String = values.get(id);
		if (id == 'pass') v = [for (i in 0...v.length) '*'].join('');
		wide(title + ': ' + v + (field == id ? '_' : ''), y, function() focus(id), field == id ? 0xFF5B3FC4 : 0xE6151025);
	}

	function redraw():Void
	{
		Online.dirty = false;
		for (item in ui.members.copy())
			if (item != null) item.destroy();
		ui.clear();
		buttons = [];

		label('D-Engine Online', 16, 40, 0xFFFFC838);
		label(Online.status, 70, 20, 0xFF9FE8FF);
		button('Volver', 20, 16, 160, goBack, 0xFF8A2846);
		if (Online.view == 'lobby' || Online.view == 'match' || Online.view == 'wait')
			button('Mic: ' + (Online.micOn ? 'ON' : 'OFF'), 190, 16, 260, function() Online.setMic(!Online.micOn));
		if (Online.invite != null && Online.view != 'login')
			button('Sala de ' + Online.invite.from, 860, 16, 400, function()
			{
				Online.send({t: 'join_room', code: Online.invite.code});
				Online.invite = null;
			}, 0xFF2E7D4F);

		switch (Online.view)
		{
			case 'login':
				input('url', 'Servidor', 130);
				input('user', 'Usuario', 200);
				input('pass', 'Contraseña', 270);
				wide('Entrar / Crear cuenta', 360, function()
				{
					focus('');
					if (values.get('url') == '' || values.get('user') == '') Online.go('login', 'Falta el servidor o el usuario');
					else Online.login(values.get('url'), values.get('user'), values.get('pass'));
				}, 0xFF2E7D4F);
				label('Un usuario nuevo crea la cuenta. Contraseña: mínimo 6 caracteres.\nSi ya entraste antes puedes dejarla vacía.', 450, 20);

			case 'menu':
				var items:Array<Array<Dynamic>> = [
					['Partida rápida', function() { Online.send({t: 'queue', mode: 'normal', mods: []}); Online.go('queue', 'Buscando rival...'); }],
					['Crear sala pública', function() { var o:Dynamic = {t: 'create_room'}; Reflect.setField(o, 'public', true); Online.send(o); }],
					['Salas abiertas', function() { Online.send({t: 'rooms_list'}); Online.go('rooms'); }],
					['Unirse con código', function() Online.go('code')],
					['Amigos', function() { Online.send({t: 'friends_list'}); Online.send({t: 'friend_requests'}); Online.go('friends'); }],
					['Ranking', function() { Online.loadBoard(); Online.go('board'); }],
					['Chat global', function() { Online.send({t: 'gchat_join'}); Online.go('chat'); }],
					['Mods', function() { page = 0; Online.go('mods'); }],
					['Jugar como: ' + (FlxG.save.data.onlineOpponent == true ? 'Oponente' : 'Jugador'), function() { FlxG.save.data.onlineOpponent = FlxG.save.data.onlineOpponent != true; FlxG.save.flush(); }]
				];
				if (Online.isOwner) items.push(['Admin', function() Online.go('admin')]);
				for (i in 0...items.length) half(items[i][0], i % 2, 110 + Std.int(i / 2) * 72, items[i][1]);
				wide('Cerrar sesión', 110 + Std.int((items.length + 1) / 2) * 72 + 10, Online.logout, 0xFF8A2846);

			case 'mods':
				input('modid', 'ID del mod', 105);
				wide('Descargar mod', 168, function()
				{
					focus('');
					if (values.get('modid') != '') Online.downloadMod(values.get('modid'));
				}, 0xFF2E7D4F);
				label('Tus mods (toca uno para subirlo):', 242, 20);
				var inst:Array<String> = Mods.getModDirectories();
				var modPages:Int = Std.int(Math.max(1, Math.ceil(inst.length / 4)));
				page = (page + modPages) % modPages;
				for (i in 0...4)
				{
					var f:String = inst[page * 4 + i];
					if (f == null) break;
					wide('Subir: ' + f, 275 + i * 62, function() Online.uploadMod(f));
				}
				button('< Anterior', 160, 560, 300, function() page--);
				button('Siguiente >', 820, 560, 300, function() page++);

			case 'spec':
				label(Online.specText(), 140, 28);

			case 'admin':
				input('adminname', 'Jugador', 105);
				var who:String = values.get('adminname');
				half('Expulsar', 0, 168, function() Online.send({t: 'admin_kick', name: who}));
				half('Banear', 1, 168, function() Online.send({t: 'admin_ban', name: who, mins: 0, reason: ''}), 0xFF8A2846);
				half('Desbanear', 0, 230, function() Online.send({t: 'admin_unban', name: who}));
				half('Silenciar 10 min', 1, 230, function() Online.send({t: 'admin_mute', name: who, mins: 10}));
				half('Timeout 10 min', 0, 292, function() Online.send({t: 'admin_timeout', name: who, mins: 10}));
				half('Quitar timeout', 1, 292, function() Online.send({t: 'admin_timeout', name: who, off: true}));
				half('Estadísticas', 0, 354, function() { Online.adminText = ''; Online.send({t: 'admin_stats'}); Online.go('admin_text'); });
				half('Conectados', 1, 354, function() { Online.adminText = ''; Online.send({t: 'admin_list'}); Online.go('admin_text'); });
				input('announce', 'Anuncio', 440);
				wide('Enviar anuncio a todos', 504, function()
				{
					focus('');
					if (values.get('announce') != '') Online.send({t: 'admin_announce', msg: values.get('announce')});
					values.set('announce', '');
				}, 0xFF2E7D4F);

			case 'admin_text':
				label(Online.adminText == '' ? 'Cargando...' : Online.adminText, 140, 26);

			case 'friends':
				input('friend', 'Añadir amigo', 105);
				wide('Enviar solicitud', 168, function()
				{
					focus('');
					if (values.get('friend') != '') Online.send({t: 'friend_add', name: values.get('friend')});
					values.set('friend', '');
				}, 0xFF2E7D4F);
				if (Online.friends.length == 0) label('Aún no tienes amigos', 260, 24);
				for (i in 0...Std.int(Math.min(4, Online.friends.length)))
				{
					var f:Dynamic = Online.friends[i];
					wide(f.name + '  (' + f.status + ')' + (f.unread > 0 ? '  *' + f.unread : ''), 240 + i * 62, function()
					{
						sel = f.name;
						Online.go('friend');
					});
				}
				for (i in 0...Std.int(Math.min(2, Online.requests.length)))
				{
					var r:Dynamic = Online.requests[i];
					button('Aceptar ' + r.name, 340, 500 + i * 62, 290, function() Online.send({t: 'friend_accept', name: r.name}), 0xFF2E7D4F);
					button('Rechazar', 650, 500 + i * 62, 290, function() Online.send({t: 'friend_decline', name: r.name}), 0xFF8A2846);
				}

			case 'friend':
				label(sel, 120, 36);
				wide('Chat', 200, function()
				{
					Online.dm = [];
					Online.send({t: 'chat_history', with: sel});
					Online.send({t: 'chat_read', with: sel});
					Online.go('dm');
				});
				wide('Unirse a su sala', 270, function() Online.send({t: 'join_friend', name: sel}));
				for (fr in Online.friends)
					if (fr.name == sel && fr.status == 'in a match')
						wide('Espectar partida', 410, function() Online.send({t: 'spectate', name: sel}));
				if (Online.lobby != null)
					wide('Invitar a mi sala', 340, function() Online.send({t: 'invite', name: sel, code: Online.lobby.code}));
				wide('Eliminar amigo', 480, function()
				{
					Online.send({t: 'friend_remove', name: sel});
					Online.go('friends');
				}, 0xFF8A2846);

			case 'dm':
				label('Chat con ' + sel, 100, 26);
				input('chat', 'Mensaje', 140);
				wide('Enviar', 206, function()
				{
					if (values.get('chat').trim() != '') Online.send({t: 'chat_send', to: sel, text: values.get('chat')});
					values.set('chat', '');
					focus('');
				}, 0xFF2E7D4F);
				label(Online.dm.slice(Std.int(Math.max(0, Online.dm.length - 9))).join('\n'), 285, 22);

			case 'queue':
				wide('Cancelar', 330, goBack, 0xFF8A2846);

			case 'rooms':
				if (Online.rooms.length == 0) label('No hay salas abiertas', 220);
				for (i in 0...Std.int(Math.min(6, Online.rooms.length)))
				{
					var r:Dynamic = Online.rooms[i];
					wide(r.host + '  [' + r.code + ']  ' + r.players + '/4', 120 + i * 68, function() Online.send({t: 'join_room', code: r.code}));
				}
				wide('Actualizar', 560, function() Online.send({t: 'rooms_list'}), 0xFF2E7D4F);

			case 'code':
				input('code', 'Código', 200);
				wide('Unirse', 290, function()
				{
					focus('');
					Online.send({t: 'join_room', code: values.get('code')});
				}, 0xFF2E7D4F);

			case 'lobby':
				var players:Array<Dynamic> = Online.lobby.players;
				label('Código de la sala: ' + Online.lobby.code, 140, 36);
				label(players.join('\n'), 220, 30);
				wide('Invitar amigos', 400, function()
				{
					Online.send({t: 'friends_list'});
					Online.go('friends');
				});
				if (Online.lobby.you == 'host' && players.length > 1)
					wide('Empezar', 470, function() Online.send({t: 'start_room'}), 0xFF2E7D4F);
				else
					label(players.length > 1 ? 'Esperando al anfitrión...' : 'Esperando jugadores...', 480);
				wide('Salir de la sala', 560, goBack, 0xFF8A2846);

			case 'match':
				drawMatch();

			case 'wait':
				wide('Abandonar', 480, goBack, 0xFF8A2846);

			case 'result':
				label(Online.result, 180, 40);
				if (Online.seriesOver || Online.match == null)
					wide('Continuar', 480, Online.leaveMatch, 0xFF2E7D4F);
				else
					wide('Siguiente canción', 480, function() Online.go('match'), 0xFF2E7D4F);

			case 'board':
				var rows:Array<String> = [];
				for (i in 0...Std.int(Math.min(12, Online.board.length)))
				{
					var p:Dynamic = Online.board[i];
					rows.push((i + 1) + '. ' + p.name + '  ' + p.rating + '  ' + p.w + 'V/' + p.l + 'D');
				}
				label(rows.length > 0 ? rows.join('\n') : 'Todavía no hay partidas clasificatorias', 140, 28);

			case 'chat':
				input('chat', 'Mensaje', 110);
				wide('Enviar', 180, function()
				{
					if (values.get('chat').trim() != '') Online.send({t: 'gchat_send', text: values.get('chat')});
					values.set('chat', '');
					focus('');
				}, 0xFF2E7D4F);
				label(Online.chat.slice(Std.int(Math.max(0, Online.chat.length - 10))).join('\n'), 260, 22);
		}
	}

	function drawMatch():Void
	{
		var m:Dynamic = Online.match;
		if (m == null) return;
		label(m.party == true ? (m.players : Array<Dynamic>).join(' / ') : 'Tú contra ' + m.opponent, 100, 28);

		if (!Online.myPick || Online.picked != null)
		{
			label(Online.picked == null ? 'El otro jugador está eligiendo canción...' : 'Preparando ' + Online.picked.song, 280, 30);
			wide('Abandonar', 560, goBack, 0xFF8A2846);
			return;
		}

		if (chosen != null)
		{
			label(chosen.song + ': elige dificultad', 150, 26);
			for (i in 0...Std.int(Math.min(6, diffs.length)))
			{
				var d:String = diffs[i];
				wide(d, 200 + i * 62, function()
				{
					var c:Dynamic = chosen;
					chosen = null;
					Online.pickSong(c.week, c.song, d);
				});
			}
			wide('Otra canción', 590, function() chosen = null, 0xFF8A2846);
			return;
		}

		if (songs == null) songs = Online.songList();
		var pages:Int = Std.int(Math.max(1, Math.ceil(songs.length / PER_PAGE)));
		page = (page + pages) % pages;
		for (i in 0...PER_PAGE)
		{
			var s:Dynamic = songs[page * PER_PAGE + i];
			if (s == null) break;
			button(s.song, 90 + (i % 2) * 560, 160 + Std.int(i / 2) * 68, 540, function()
			{
				diffs = Online.difficulties(s.week, s.song);
				chosen = s;
			});
		}
		button('< Anterior', 90, 540, 300, function() page--);
		button('Siguiente >', 890, 540, 300, function() page++);
		label('Elige canción (' + (page + 1) + '/' + pages + ')', 555, 22);
		wide('Abandonar', 630, goBack, 0xFF8A2846);
	}
}
