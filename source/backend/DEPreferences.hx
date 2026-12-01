package backend;

/** V-Slice: clase Preferences (funkin.Preferences) vista desde los scripts. */
class DEPreferences
{
	public static var downscroll(get, never):Bool;
	public static var flashingLights(get, never):Bool;
	public static var ghostTapping(get, never):Bool;
	public static var zoomCamera(get, never):Bool;
	public static var antialiasing(get, never):Bool;
	public static var autoPause(get, never):Bool;
	public static var debugDisplay(get, never):Bool;
	public static var naughtyness(get, never):Bool;
	public static var framerate(get, never):Int;
	static function get_downscroll():Bool return ClientPrefs.data.downScroll;
	static function get_flashingLights():Bool return ClientPrefs.data.flashing;
	static function get_ghostTapping():Bool return ClientPrefs.data.ghostTapping;
	static function get_zoomCamera():Bool return ClientPrefs.data.camZooms;
	static function get_antialiasing():Bool return ClientPrefs.data.antialiasing;
	static function get_autoPause():Bool return false;
	static function get_debugDisplay():Bool return false;
	static function get_naughtyness():Bool return true;
	static function get_framerate():Int return ClientPrefs.data.framerate;
}
