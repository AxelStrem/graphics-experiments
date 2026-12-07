extends SceneTree
## Checks the test menu (Menu/): every experiment folder with scenes is in the menu
## exactly once, and every scene the menu opens loads in the play scene with the walker
## standing on something (or flying where there is nothing below the spawn).
##
##   godot --headless --path . -s res://Tools/check_menu.gd [-- --only <substring>]

const Registry := preload("res://Menu/menu_registry.gd")
const State := preload("res://Menu/menu_state.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var only := ""
	var args := OS.get_cmdline_user_args()
	var at := args.find("--only")
	if at >= 0 and at + 1 < args.size():
		only = args[at + 1]
	var errors := 0
	var root := Registry.build()
	if root.has("error"):
		printerr("check_menu: ", root["error"])
		errors += 1
	var paths := Registry.scene_paths(root)
	var seen := {}
	for p in paths:
		if seen.has(p):
			printerr("check_menu: %s is in the menu twice" % p)
			errors += 1
		seen[p] = true
	for dir in ["res://Scenes/Baseline", "res://Scenes/Experiments"]:
		for folder in DirAccess.get_directories_at(dir):
			var base: String = dir.path_join(folder)
			if dir.ends_with("Experiments"):
				for scene in DirAccess.get_directories_at(base):
					var p := base.path_join(scene).path_join(scene + ".tscn")
					if ResourceLoader.exists(p) and not seen.has(p):
						printerr("check_menu: %s is not in the menu" % p)
						errors += 1
			else:
				var p := base.path_join(folder + ".tscn")
				if ResourceLoader.exists(p) and not seen.has(p):
					printerr("check_menu: %s is not in the menu" % p)
					errors += 1
	_print_tree(root, 0)

	var play_packed: PackedScene = load("res://Menu/play.tscn")
	var checked := 0
	for p in paths:
		if only != "" and not p.contains(only):
			continue
		checked += 1
		State.scene_path = p
		State.scene_title = p
		var play := play_packed.instantiate()
		get_root().add_child(play)
		for i in 10:
			await physics_frame
		var player: Variant = play.get("player")
		if player == null:
			printerr("check_menu: %s: no player" % p)
			errors += 1
		else:
			var standing: bool = player.is_on_floor() or player.flying
			print("check_menu: %s: %s at %s, camera current %s" % [p,
					"flying" if player.flying else ("on floor" if player.is_on_floor() else "FALLING"),
					player.global_position.snapped(Vector3.ONE * 0.01), player.camera.current])
			if not standing or not player.camera.current:
				errors += 1
		play.queue_free()
		await process_frame
	print("check_menu: %d scene(s) in the menu, %d opened, %d error(s)" % [paths.size(), checked, errors])
	quit(1 if errors > 0 else 0)


func _print_tree(node: Dictionary, depth: int) -> void:
	print("  ".repeat(depth), node["title"], "" if not node.has("scene") else "  (%s)" % node["scene"])
	for child: Dictionary in node.get("children", []):
		_print_tree(child, depth + 1)
