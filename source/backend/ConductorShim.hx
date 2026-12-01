package backend;

import states.PlayState;

/** V-Slice: Conductor.instance.* (currentBeat, currentStep, songPosition, bpm, ...). */
class ConductorShim
{
	public function new() {}
	public var currentBeat(get, never):Int;
	public var currentStep(get, never):Int;
	public var currentMeasure(get, never):Int;
	public var songPosition(get, never):Float;
	public var bpm(get, never):Float;
	public var beatLengthMs(get, never):Float;
	public var stepLengthMs(get, never):Float;
	public var measureLengthMs(get, never):Float;
	function get_currentBeat():Int return PlayState.instance != null ? PlayState.instance.curBeat : 0;
	function get_currentStep():Int return PlayState.instance != null ? PlayState.instance.curStep : 0;
	function get_currentMeasure():Int return PlayState.instance != null ? PlayState.instance.curSection : 0;
	function get_songPosition():Float return Conductor.songPosition;
	function get_bpm():Float return Conductor.bpm;
	function get_beatLengthMs():Float return Conductor.crochet;
	function get_stepLengthMs():Float return Conductor.stepCrochet;
	function get_measureLengthMs():Float return Conductor.crochet * 4;
}
