extends SceneTree

const APP = preload("res://main.tscn")
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func _run() -> void:
	var app = APP.instantiate()
	root.add_child(app)
	app.set_process(false)
	await process_frame
	app._toggle_compare()
	await process_frame
	_check(app.right.is_visible_in_tree(), "Comparison panel must be visible")
	app._toggle_play()
	var stopped: float = app.left.sim_time
	app._process(0.02)
	_check(is_equal_approx(stopped, app.left.sim_time), "Pausing must hold the simulation time")
	app._toggle_play()
	for landscape in range(3):
		app._set_landscape(landscape)
		for mode in range(7):
			app._set_primary(mode)
			app._set_secondary((mode + 1) % 7)
			app.left.splash(Vector2.ZERO)
			app.right.splash(Vector2.ZERO)
			for tick in range(5):
				app._process(0.02)
			_check(app.left.mode == mode and app.right.mode == (mode + 1) % 7, "Wave selector mismatch")
			_check(is_equal_approx(app.left.sim_time, app.right.sim_time), "Comparison clocks diverged")
			if mode in [4, 5]:
				var heights: PackedFloat32Array = app.left.wave._height
				var peak := 0.0
				var finite := true
				for height in heights:
					finite = finite and is_finite(height)
					peak = maxf(peak, absf(height))
				_check(finite and heights.size() == 4096 and peak > 0.001 and peak < 10.0, "Invalid height field")
			await process_frame
	for quality in range(3):
		app._set_quality(quality)
		var mesh: PlaneMesh = app.left.water.mesh
		_check(mesh.subdivide_width + 1 == app.RESOLUTIONS[quality], "Unexpected mesh resolution")
	app._reset_parameters()
	app._toggle_compare()
	_check(not app.right.is_visible_in_tree(), "Disabling comparison must hide panel B")
	if failures == 0:
		print("Smoke test passed: three scenes, seven wave modes, comparison, pause and mesh presets.")
	quit(1 if failures else 0)
