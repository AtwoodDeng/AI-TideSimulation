extends SubViewportContainer

const WaveField = preload("res://wave_field.gd")
const Scenery = preload("res://scenery.gd")
const WaterShader = preload("res://water.gdshader")
const SKY := [Color("bfdce7"), Color("bcd8c8"), Color("397e96")]
const DEEP := [Color("08658f"), Color("16696b"), Color("086e9e")]
const SHALLOW := [Color("36d3cd"), Color("6aba9d"), Color("38c7dd")]

var wave = WaveField.new()
var view := SubViewport.new()
var camera := Camera3D.new()
var scenery = Scenery.new()
var environment := Environment.new()
var water_material := ShaderMaterial.new()
var water := MeshInstance3D.new()
var ripples := PackedVector4Array()
var next_ripple := 0
var scene_index := -1
var mode := 0
var sim_time := 0.0


func _ready() -> void:
	stretch = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	custom_minimum_size = Vector2(1, 120)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	view.msaa_3d = Viewport.MSAA_2X
	add_child(view)
	var world := WorldEnvironment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("ccedf4")
	environment.ambient_light_energy = 0.68
	world.environment = environment
	view.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -34, 0)
	sun.light_color = Color("fff0db")
	sun.light_energy = 1.12
	view.add_child(sun)
	view.add_child(scenery)
	water_material.shader = WaterShader
	water_material.set_shader_parameter("height_texture", wave.height_texture)
	water.material_override = water_material
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water.extra_cull_margin = 2.0
	view.add_child(water)
	camera.fov = 43.0
	camera.near = 0.05
	camera.far = 80.0
	view.add_child(camera)
	camera.make_current()
	ripples.resize(8)
	set_quality(216)
	set_landscape(0)
	set_orbit(0.69, 0.55, 18.0)


func set_quality(cells: int) -> void:
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(10.0, 10.0)
	mesh.subdivide_width = cells - 1
	mesh.subdivide_depth = cells - 1
	water.mesh = mesh


func set_landscape(index: int) -> void:
	if scene_index == index:
		return
	scene_index = index
	scenery.rebuild(index)
	environment.background_color = SKY[index]
	water_material.set_shader_parameter("scene_index", index)
	water_material.set_shader_parameter("terrain_height_texture", scenery.terrain_height_texture())
	water_material.set_shader_parameter("has_terrain_height", true)
	water_material.set_shader_parameter("deep_color", DEEP[index])
	water_material.set_shader_parameter("shallow_color", SHALLOW[index])
	reset_wave()


func set_mode(index: int) -> void:
	if index != mode:
		mode = index
		reset_wave()
	water_material.set_shader_parameter("wave_mode", mode)


func reset_wave() -> void:
	wave.reset()
	next_ripple = 0
	for i in range(ripples.size()):
		ripples[i] = Vector4.ZERO
	water_material.set_shader_parameter("ripples", ripples)


func advance(delta: float, speed: float, amplitude: float, extra: float, foam: bool) -> void:
	var step := minf(delta, 0.05) * speed
	sim_time += step
	var frequency := lerpf(0.7, 1.55, extra) if mode == 0 else 1.0
	var wind := Vector2(0.83, 0.56)
	wave.advance(step, sim_time, mode, amplitude, frequency, wind, extra)
	water_material.set_shader_parameter("sim_time", sim_time)
	water_material.set_shader_parameter("amplitude", amplitude)
	water_material.set_shader_parameter("frequency", frequency)
	water_material.set_shader_parameter("wind", wind)
	water_material.set_shader_parameter("extra_control", extra)
	water_material.set_shader_parameter("foam_strength", 1.0 if foam else 0.0)
	scenery.animate(sim_time)


func set_orbit(yaw: float, pitch: float, distance: float) -> void:
	var target := Vector3(0.0, -0.42, 0.0)
	var offset := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
	# A narrower A/B panel needs a wider vertical FOV to keep the diorama in frame.
	var aspect := size.x / maxf(size.y, 1.0)
	camera.fov = rad_to_deg(2.0 * atan(tan(deg_to_rad(43.0) * 0.5) / clampf(aspect, 0.52, 1.0)))
	camera.position = target + offset * distance
	camera.look_at(target)


func pick_water(point: Vector2) -> Vector2:
	var viewport_point := point * Vector2(view.size) / size
	var origin := camera.project_ray_origin(viewport_point)
	var direction := camera.project_ray_normal(viewport_point)
	if absf(direction.y) < 0.0001:
		return Vector2.INF
	var distance := -origin.y / direction.y
	var hit := origin + distance * direction
	if distance < 0.0 or absf(hit.x) > 5.0 or absf(hit.z) > 5.0 or scenery.terrain_height(hit.x, hit.z) > 0.0:
		return Vector2.INF
	return Vector2(hit.x, hit.z)


func splash(point: Vector2) -> void:
	if mode == 4:
		wave.splash(point, 0.3)
	else:
		ripples[next_ripple] = Vector4(point.x, point.y, sim_time, 0.3)
		next_ripple = (next_ripple + 1) % ripples.size()
		water_material.set_shader_parameter("ripples", ripples)
