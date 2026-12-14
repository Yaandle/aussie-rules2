extends Node

## Dev check: load every script, scene and resource in the project and say which
## ones don't. A script nobody has opened since it last changed can sit with a
## parse error for weeks (a dev tool, a menu a mode no longer reaches), and a
## scene with a missing script or a broken sub-resource only fails when
## something instantiates it. Loading is enough to find both: no scene is run.
##
##   Godot_console.exe --headless --path . res://scenes/dev/load_all_check.tscn
##
## Prints one `LOAD_ALL ...` line, then one `FAIL <path>` line per file that did
## not load, and exits 1 if there were any. Godot's own parse errors for a
## failing script are printed above them.

const SKIP_DIRS := ["res://.godot", "res://.git", "res://addons", "res://data", "res://docs",
	"res://userdata", "res://assets/blender"]
const SCRIPT_EXTS := ["gd"]
const SCENE_EXTS := ["tscn", "scn"]
const RESOURCE_EXTS := ["tres", "res", "gdshader", "material", "theme"]

var _scripts := 0
var _scenes := 0
var _resources := 0
var _failed: Array[String] = []


func _ready() -> void:
	_walk("res://")
	print("LOAD_ALL scripts=%d scenes=%d resources=%d failures=%d" % [
		_scripts, _scenes, _resources, _failed.size()])
	for path in _failed:
		print("FAIL ", path)
	get_tree().quit(1 if not _failed.is_empty() else 0)


func _walk(dir_path: String) -> void:
	if SKIP_DIRS.has(dir_path.trim_suffix("/")):
		return
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_walk(dir_path.path_join(sub))
	for file in dir.get_files():
		var path := dir_path.path_join(file)
		var ext := file.get_extension()
		if SCRIPT_EXTS.has(ext):
			_scripts += 1
			var script := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE) as GDScript
			if script == null or not script.can_instantiate() and not _is_static_only(script):
				_failed.append(path)
		elif SCENE_EXTS.has(ext):
			_scenes += 1
			var scene := ResourceLoader.load(path) as PackedScene
			if scene == null or not scene.can_instantiate():
				_failed.append(path)
			else:
				_check_dependencies(path)
		elif RESOURCE_EXTS.has(ext):
			_resources += 1
			if ResourceLoader.load(path) == null:
				_failed.append(path)
			else:
				_check_dependencies(path)


## A scene that names a script, texture or sub-scene that is no longer there
## still loads (the property comes back empty), so loading is not enough: every
## dependency it lists has to exist.
func _check_dependencies(path: String) -> void:
	for dep in ResourceLoader.get_dependencies(path):
		var target := dep.get_slice("::", dep.get_slice_count("::") - 1)
		if not ResourceLoader.exists(target):
			_failed.append("%s (missing %s)" % [path, target])


## A script of only constants and static functions (Tuning, an enum holder) is
## not instantiable by design, but it did load.
func _is_static_only(script: GDScript) -> bool:
	return script.get_script_constant_map().size() > 0 or script.get_script_method_list().size() > 0
