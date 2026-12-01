package backend;

#if sys
import sys.FileSystem;
import sys.io.File;
#end

/**
 * D-Engine: errores de scripts. Los scripts convertidos / de V-Slice no muestran texto rojo en pantalla:
 * el error se guarda en saves/logs/script_errors.log y el script sigue (solo se salta esa funcion).
 * Opcion "Script Errors" (tecla C en Opciones): Hide | Show.
 */
class DEngineLog
{
	public static var count:Int = 0;

	/** Devuelve true si el error se oculta (no mostrar texto rojo). */
	public static function scriptError(origin:String, msg:String):Bool
	{
		count++;
		#if sys
		try
		{
			if (!FileSystem.exists('saves/logs')) FileSystem.createDirectory('saves/logs');
			var path:String = 'saves/logs/script_errors.log';
			if (FileSystem.exists(path) && FileSystem.stat(path).size > 300000) FileSystem.deleteFile(path);
			var f = File.append(path, false);
			f.writeString('[' + Date.now().toString() + '] ' + origin + ' - ' + msg + '\n');
			f.close();
		}
		catch (e:Dynamic) {}
		#end
		var generated:Bool = origin != null && (origin.indexOf('files/cache/') >= 0 || origin.indexOf('dengine_cache') >= 0);
		var foreign:Bool = Song.lastFormat != 'psych';
		return (generated || foreign) && ClientPrefs.data.scriptErrors != 'Show';
	}
}
