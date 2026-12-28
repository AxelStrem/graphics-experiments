extends RefCounted
## What the menu hands the play scene, kept in static variables so that it survives the
## scene change without an autoload (the test scenes promise to need none).

## The scene the play scene opens, and its menu title.
static var scene_path := ""
static var scene_title := ""
## The stack (stack_data.gd) to open instead of a scene as it is; null for none. The play
## scene leaves it here as it was last tuned, for the builder to go on with.
static var stack: RefCounted
## Whether that is written to the user's last_stack.json too: not in a test.
static var keep_stack := true
## Whether the menu is to open with the builder, as the stack was launched from there.
static var from_builder := false
## The menu branch the scene was chosen from (child indices from the root), so that going
## back reopens the menu where it was.
static var menu_branch: Array[int] = []
## Which of the play scene's ways to scale the 3D view is on, kept from scene to scene.
static var view_setting := 0
## Whether the lights of the scenes cast shadows, kept from scene to scene as well.
static var shadows := true
## Which of the play scene's display modes is on (display_modes.gd), kept likewise.
static var display_mode := 0
