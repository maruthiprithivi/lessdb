extends SceneTree
## Dump TownView.nav_contains over the map (1 px) as a PGM, for the nav-vs-art overlays.
const TownView = preload("res://scripts/lessville/town_view.gd")
func _init() -> void:
	var tv: Control = TownView.new()
	root.add_child(tv)
	if tv._adj.is_empty():
		tv._ready()
	var out := OS.get_environment("NAV_OUT")
	var f := FileAccess.open(out, FileAccess.WRITE)
	f.store_string("P5\n1536 1024\n255\n")
	var row := PackedByteArray()
	row.resize(1536)
	for y in 1024:
		for x in 1536:
			row[x] = 255 if tv.nav_contains(Vector2(x + 0.5, y + 0.5)) else 0
		f.store_buffer(row)
	f.close()
	print("navdump ok")
	quit(0)
