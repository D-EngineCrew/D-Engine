package backend;

import flixel.FlxG;
import objects.Note;
import states.PlayState;

/**
 * D-Engine: puente V-Slice. Cuando se juega un chart V-Slice (modo "vslice"):
 *  1) Despacha a los scripts los eventos de V-Slice con objetos de evento reales
 *     (onNoteHit, onNoteMiss, onNoteIncoming, onNoteGhostMiss, onSongEvent, onCountdownStart, onSongEnd).
 *  2) Aplica las reglas de juego de V-Slice: puntuacion PBOT1, vida por juicio y penalizacion por fallo.
 *  3) Ofrece objetos compatibles: PlayState.instance.currentStage, Conductor.instance, Preferences.
 */
class DEngineVSlice
{
	// ------------------------------------------------------------------ reglas de juego
	public static inline function on():Bool return DEngineMode.isVSlice();

	/** Puntuacion PBOT1 (funkin.play.scoring.Scoring). */
	public static function pbot1Score(ms:Float):Int
	{
		var a:Float = Math.abs(ms);
		if (a > 160.0) return -100;
		if (a < 5.0) return 500;
		var factor:Float = 1.0 - (1.0 / (1.0 + Math.exp(-0.080 * (a - 54.99))));
		return Std.int(500 * factor + 9.0);
	}

	public static function score(ms:Float, original:Int):Int return on() ? pbot1Score(ms) : original;

	/** Vida ganada al acertar (V-Slice: killer +2%, sick +1.5%, good +0.75%, bad 0, shit -1% de HEALTH_MAX=2). */
	public static function hitHealth(note:Note, original:Float):Float
	{
		if (!on()) return original;
		var d:Float = Math.abs(note.strumTime - Conductor.songPosition);
		if (d < 12.5) return 0.04;
		return switch (note.rating)
		{
			case 'sick': 0.03;
			case 'good': 0.015;
			case 'bad': 0.0;
			case 'shit': -0.02;
			default: original;
		};
	}

	/** Penalizacion por fallo: V-Slice -4% (0.08). Se escala manteniendo la proporcion de Psych (0.0475). */
	public static function missHealth(original:Float):Float return on() ? original * (0.08 / 0.0475) : original;
	public static function missScore(original:Int):Int return on() ? 100 : original;

	// ------------------------------------------------------------------ objetos compatibles
	public static function noteObj(n:Note):Dynamic
	{
		var dir:Int = n.noteData % 4;
		var data:Dynamic = {
			data: n.noteData, time: n.strumTime, length: n.sustainLength, kind: n.noteType,
			getDirection: function() return dir, getMustHitNote: function() return n.mustPress,
			getStrumlineIndex: function() return n.mustPress ? 0 : 1, getKind: function() return n.noteType
		};
		return {
			direction: dir, mustPress: n.mustPress, time: n.strumTime, strumTime: n.strumTime, length: n.sustainLength,
			kind: n.noteType, noteKind: n.noteType, isHoldNote: n.isSustainNote, hasBeenHit: n.wasGoodHit,
			noteData: data, native: n
		};
	}

	public static function ev(fields:Dynamic):Dynamic
	{
		var e:Dynamic = fields;
		e.cancelled = false; e.eventCanceled = false; e.shouldPropagate = true;
		var cancel = function() { e.cancelled = true; e.eventCanceled = true; };
		Reflect.setField(e, 'cancel', cancel);
		Reflect.setField(e, 'cancelEvent', cancel);
		Reflect.setField(e, 'preventDefault', cancel);
		Reflect.setField(e, 'stopPropagation', function() { e.shouldPropagate = false; });
		return e;
	}

	static function dispatch(func:String, e:Dynamic):Dynamic
	{
		var p:PlayState = PlayState.instance;
		if (p != null) try p.callOnHScript(func, [e]) catch (err:Dynamic) DEngineLog.scriptError('dispatch:' + func, Std.string(err));
		return e;
	}

	// ------------------------------------------------------------------ puntos de enganche (PlayState)
	public static function noteHit(note:Note, isPlayer:Bool):Void
	{
		var p:PlayState = PlayState.instance;
		if (p == null) return;
		var ms:Float = Math.abs(note.strumTime - Conductor.songPosition);
		var base:Int = pbot1Score(ms);
		var judge:String = ms < 12.5 ? 'killer' : (ms < 45 ? 'sick' : (ms < 90 ? 'good' : (ms < 135 ? 'bad' : 'shit')));
		var e:Dynamic = ev({note: noteObj(note), judgement: judge, score: base, healthChange: 0.0, isComboBreak: false,
			comboCount: p.combo, hitDiff: ms, playSound: true, isPlayer: isPlayer});
		dispatch('onNoteHit', e);
		// los scripts pueden modificar event.score / event.healthChange
		if (isPlayer)
		{
			if (e.score != base) p.songScore += Std.int(e.score - base);
			if (e.healthChange != 0) p.health += e.healthChange;
		}
	}

	public static function noteMiss(note:Note):Void
		dispatch('onNoteMiss', ev({note: noteObj(note), healthChange: -0.08, score: -100, playSound: true, isComboBreak: true, comboCount: 0}));

	public static function ghostMiss(direction:Int):Void
		dispatch('onNoteGhostMiss', ev({direction: direction, healthChange: -0.08, score: -10, playSound: true}));

	public static function noteIncoming(note:Note):Void
		dispatch('onNoteIncoming', ev({note: noteObj(note), index: note.noteData}));

	public static function songEvent(name:String, v1:String, v2:String, time:Float):Void
	{
		var value:Dynamic = {value1: v1, value2: v2};
		dispatch('onSongEvent', ev({eventData: {eventKind: name, time: time, value: value, activated: true}}));
	}

	public static function countdownStart():Void dispatch('onCountdownStart', ev({}));
	public static function songEnd():Void dispatch('onSongEnd', ev({}));

	/** PlayState.instance.currentStage (funkin.play.stage.Stage). */
	public static function stageShim():Dynamic
	{
		var p:PlayState = PlayState.instance;
		return {
			stageId: PlayState.curStage, camZoom: p.defaultCamZoom,
			getBoyfriend: function() return p.boyfriend, getDad: function() return p.dad, getGirlfriend: function() return p.gf,
			getNamedProp: function(n:String) return p.variables.get(n), getProp: function(n:String) return p.variables.get(n)
		};
	}
}
