extends Node

## UNTRACKED dev helper (video-editor ar2-intro-v2 broll_v6): shows the main-menu CHARACTER screen on its own
## for a Godot --write-movie capture. User arg --page=attributes|customise (customise flips the tab like Tab does).

func _ready() -> void:
	var page := "attributes"
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--page="):
			page = arg.trim_prefix("--page=")
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(1920, 1080)
	CharacterProfile.model_id = "8thbuild"   # Build 8, in memory only (never saved)
	var screen := (load("res://scenes/ui/character_screen.tscn") as PackedScene).instantiate()
	add_child(screen)
	Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)
	for i in 60:
		await get_tree().process_frame
	if page == "customise":
		screen._toggle_customise()
