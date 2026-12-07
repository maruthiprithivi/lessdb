extends SceneTree
## Fixture-only capture with the real renderer (Xvfb/OpenGL in the gate).

const Model = preload("res://scripts/lessville/security_lab_model.gd")
const SecurityPanel = preload("res://scripts/lessville/security_lab_panel.gd")
const K = preload("res://scripts/lessville/ui_kit.gd")
const FIXTURE := "res://test/fixtures/security_state.json"
const WIDTH := 530
const PAD := 6


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var out := OS.get_environment("LESSVILLE_SECURITY_OUT")
	if out.is_empty() or DirAccess.make_dir_recursive_absolute(out) != OK:
		_fail("LESSVILLE_SECURITY_OUT must name a writable output directory")
		return
	var fixture: Variant = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	if not fixture is Dictionary:
		_fail("Invalid Security Lab fixture")
		return
	var responses: Variant = fixture.get("fixture")
	var model := Model.build(fixture, responses.get("tables") if responses is Dictionary else null)
	if model["status"] != Model.RUNNING:
		_fail("Security Lab fixture is missing world data or persisted counts")
		return

	var viewport := SubViewport.new()
	viewport.size = Vector2i(WIDTH, 2048)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var background := ColorRect.new()
	background.color = K.BG
	viewport.add_child(background)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := SecurityPanel.new()
	panel.position = Vector2(PAD, PAD)
	panel.size.x = WIDTH - 2 * PAD
	viewport.add_child(panel)
	panel.show_model(model)
	# Containers wrap labels after their final width has propagated.
	for frame in 3:
		await process_frame
	viewport.size.y = ceili(panel.size.y) + 2 * PAD
	await process_frame
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	if image == null or image.is_empty() or image.save_png(out.path_join("panel.png")) != OK:
		_fail("No Security Lab PNG written; run with a graphical driver")
		return

	var regions := {}
	for section: Node in panel.get_children():
		if section is PanelContainer:
			var rect := Rect2i(section.get_global_rect())
			regions[String(section.name)] = [rect.position.x, rect.position.y, rect.size.x, rect.size.y]
	var meta := FileAccess.open(out.path_join("regions.json"), FileAccess.WRITE)
	if meta == null:
		_fail("Could not write Security Lab render regions")
		return
	meta.store_string(JSON.stringify(regions, "\t") + "\n")
	meta.close()
	quit()


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
