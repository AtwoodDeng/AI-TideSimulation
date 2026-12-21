extends Node3D
## A self-contained tabletop landscape. The three scenes share the same water datum.

const HALF := 5.0
const GRID := 52
const STEP := 10.0 / GRID
const COAST := 0
const RIVER := 1
const REEF := 2

var _scene := COAST
var _content: Node3D
var _boat: Node3D
var _fish: Array[Node3D] = []
var _rng := RandomNumberGenerator.new()
var _materials: Dictionary = {}
var _box_mesh := BoxMesh.new()
var _ico_mesh := SphereMesh.new()
var _pole_mesh := CylinderMesh.new()
var _cone_mesh := CylinderMesh.new()
var _ground := PackedFloat32Array()
var _depth_texture: ImageTexture
var _tree_batches: Dictionary = {}


func _init() -> void:
	_ico_mesh.radial_segments = 6
	_ico_mesh.rings = 2
	_pole_mesh.radial_segments = 6
	_pole_mesh.rings = 0
	_cone_mesh.radial_segments = 7
	_cone_mesh.rings = 0
	_cone_mesh.top_radius = 0.025
	_cone_mesh.bottom_radius = 0.5
	_cone_mesh.height = 1.0
	_pole_mesh.height = 1.0


func rebuild(index: int) -> void:
	_scene = clampi(index, COAST, REEF)
	if is_instance_valid(_content):
		remove_child(_content)
		_content.queue_free()
	_content = Node3D.new()
	_content.name = ["SunlitCove", "TimberValley", "CoralGarden"][_scene]
	add_child(_content)
	_boat = null
	_fish.clear()
	_depth_texture = null
	_rng.seed = 539827 + _scene * 37
	_ground.resize((GRID + 1) * (GRID + 1))
	for j in range(GRID + 1):
		for i in range(GRID + 1):
			_ground[j * (GRID + 1) + i] = _relief(-HALF + i * STEP, -HALF + j * STEP)
	_build_terrain()
	match _scene:
		COAST: _coast()
		RIVER: _river()
		REEF: _reef()
	animate(0.0)


func animate(time: float) -> void:
	if is_instance_valid(_boat):
		_boat.position = Vector3(1.35 + 0.34 * sin(time * 0.38), 0.075 + 0.044 * sin(time * 1.63), 0.93 + 0.29 * cos(time * 0.38))
		_boat.rotation = Vector3(0.06 * sin(time * 1.45), -0.50 + 0.14 * sin(time * 0.44), 0.05 * cos(time * 1.26))
	for i in range(_fish.size()):
		var a := time * 0.42 + i * 0.29
		var p := Vector3(1.4 * cos(a) + 0.18 * (i % 3), -0.55 - 0.11 * (i % 3) + 0.105 * sin(a * 2.0), 0.86 * sin(a) + 0.7)
		_fish[i].position = p
		_fish[i].rotation.y = atan2(-1.4 * sin(a), 0.86 * cos(a))
		_fish[i].rotation.z = 0.09 * sin(time * 4.0 + i)


## Height interpolated using the exact same diagonal as the rendered terrain.
func terrain_height(x: float, z: float) -> float:
	if _ground.is_empty():
		return _relief(x, z)
	var u := clampf((x + HALF) / STEP, 0.0, float(GRID))
	var v := clampf((z + HALF) / STEP, 0.0, float(GRID))
	var i := mini(int(u), GRID - 1)
	var j := mini(int(v), GRID - 1)
	var a := _ground[j * (GRID + 1) + i]
	var b := _ground[j * (GRID + 1) + i + 1]
	var c := _ground[(j + 1) * (GRID + 1) + i]
	var d := _ground[(j + 1) * (GRID + 1) + i + 1]
	u -= i
	v -= j
	if u + v <= 1.0:
		return a + u * (b - a) + v * (c - a)
	return d + (1.0 - u) * (c - d) + (1.0 - v) * (b - d)


## An RF texture with x in columns and z in rows, sampled at texel centers.
func terrain_height_texture(size: int = 128) -> ImageTexture:
	size = clampi(size, 8, 512)
	if _depth_texture != null and _depth_texture.get_width() == size:
		return _depth_texture
	var data := PackedFloat32Array()
	data.resize(size * size)
	for j in range(size):
		var z := -HALF + 10.0 * (j + 0.5) / size
		for i in range(size):
			data[j * size + i] = terrain_height(-HALF + 10.0 * (i + 0.5) / size, z)
	var image := Image.create_from_data(size, size, false, Image.FORMAT_RF, data.to_byte_array())
	_depth_texture = ImageTexture.create_from_image(image)
	return _depth_texture


func _mound(x: float, z: float, cx: float, cz: float, rx: float, rz: float) -> float:
	var q := pow((x - cx) / rx, 2.0) + pow((z - cz) / rz, 2.0)
	return exp(-1.6 * q)


func _channel(z: float) -> float:
	return 0.62 * sin(z * 0.72) - 0.13 * sin(z * 1.58)


func _relief(x: float, z: float) -> float:
	var ripple := 0.08 * sin(x * 2.1 + z * 2.9) + 0.07 * cos(z * 2.25 - x * 1.6)
	if _scene == COAST:
		var h := -0.73 + ripple * 0.61
		h += 1.64 * _mound(x, z, -2.53, -1.53, 2.49, 1.86)
		h += 0.38 * _mound(x, z, -1.15, -2.48, 1.23, 1.07)
		h += 1.28 * _mound(x, z, 3.00, -2.73, 1.78, 1.57)
		h += 1.05 * _mound(x, z, -3.40, 2.78, 1.30, 1.15)
		h += 0.36 * _mound(x, z, 3.60, 1.40, 1.52, 1.08)
		return h
	if _scene == RIVER:
		var d := absf(x - _channel(z))
		var bank := smoothstep(1.09 + 0.16 * cos(z * 1.1), 2.25, d)
		var ridge := smoothstep(2.0, 4.2, d)
		var h := -0.96 + 1.43 * bank + ridge * (0.81 + 0.19 * cos(z * 1.27))
		h += ridge * 0.62 * _mound(x, z, -3.88, -2.18, 2.8, 2.6)
		h += ridge * 0.64 * _mound(x, z, 4.43, 2.36, 2.9, 2.7)
		return h + ripple * (0.55 + 0.45 * bank)
	return -1.69 + ripple + 0.62 * _mound(x, z, -2.89, -1.92, 2.8, 2.17) + 0.51 * _mound(x, z, 2.62, 2.06, 2.38, 2.11) + 0.23 * _mound(x, z, 3.15, -2.77, 1.75, 1.76)


func _land_color(x: float, z: float, y: float) -> Color:
	if _scene == COAST:
		if y < -0.04:
			return Color("287f81").lerp(Color("e4c08d"), smoothstep(-0.75, -0.07, y))
		return Color("cba16c").lerp(Color("ffdf9e"), smoothstep(-0.09, 0.27, y)).lerp(Color("cab575"), smoothstep(0.50, 0.91, y) * 0.42)
	if _scene == RIVER:
		if y < 0.14:
			return Color("3a6562").lerp(Color("b49c76"), smoothstep(-0.85, 0.14, y))
		var meadow := Color("94ad5d").lerp(Color("539468"), smoothstep(0.48, 1.76, y))
		return Color("bea276").lerp(meadow, smoothstep(0.11, 0.42, y)).lerp(Color("477767"), smoothstep(1.09, 1.93, y) * (0.25 + 0.24 * sin(z + x)))
	var texture_val := 0.5 + 0.5 * sin(x * 1.4 - z * 1.9 + sin(z * 1.1))
	return Color("4b7e8b").lerp(Color("a4b8a9"), smoothstep(-1.75, -1.05, y)).lightened(0.10 * texture_val)


func _build_terrain() -> void:
	var bottom: float = [-1.01, -1.22, -1.96][_scene]
	var surf := SurfaceTool.new()
	surf.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in range(GRID):
		for i in range(GRID):
			var a := _grid_point(i, j)
			var b := _grid_point(i + 1, j)
			var c := _grid_point(i, j + 1)
			var d := _grid_point(i + 1, j + 1)
			var m := (a + b + c) / 3.0
			var tint := _land_color(m.x, m.z, m.y)
			_tri(surf, a, b, c, tint.lightened(_range(-0.045, 0.065)))
			m = (b + c + d) / 3.0
			tint = _land_color(m.x, m.z, m.y)
			_tri(surf, b, d, c, tint.lightened(_range(-0.045, 0.065)))
	for i in range(GRID):
		_rim(surf, _grid_point(i, 0), _grid_point(i + 1, 0), bottom)
		_rim(surf, _grid_point(i + 1, GRID), _grid_point(i, GRID), bottom)
		_rim(surf, _grid_point(0, i + 1), _grid_point(0, i), bottom)
		_rim(surf, _grid_point(GRID, i), _grid_point(GRID, i + 1), bottom)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.93
	_instance(surf.commit(), mat, _content, Vector3.ZERO, Vector3.ONE)
	var trim: Color = [Color("d2b481"), Color("b0a879"), Color("72a7a0")][_scene]
	_box(_content, Vector3(0, bottom - 0.038, 0), Vector3(10.12, 0.10, 10.12), trim)
	_box(_content, Vector3(0, bottom - 0.178, 0), Vector3(10.18, 0.20, 10.18), Color("214449"))
	_box(_content, Vector3(0, bottom - 0.298, 0), Vector3(10.03, 0.08, 10.03), Color("142d37"))


func _grid_point(i: int, j: int) -> Vector3:
	return Vector3(-HALF + i * STEP, _ground[j * (GRID + 1) + i], -HALF + j * STEP)


func _rim(surf: SurfaceTool, a: Vector3, b: Vector3, bottom: float) -> void:
	var u := Vector3(a.x, lerpf(a.y, bottom, 0.26), a.z)
	var v := Vector3(b.x, lerpf(b.y, bottom, 0.26), b.z)
	var d := Vector3(a.x, bottom, a.z)
	var c := Vector3(b.x, bottom, b.z)
	var top := _land_color((a.x + b.x) * 0.5, (a.z + b.z) * 0.5, (a.y + b.y) * 0.5)
	var lo: Color = [Color("457273"), Color("516360"), Color("516f7e")][_scene]
	var tint := top.lerp(lo, 0.18).darkened(0.13)
	_tri(surf, a, u, b, tint)
	_tri(surf, b, u, v, tint)
	tint = lo.lightened(_range(-0.045, 0.031))
	_tri(surf, u, d, v, tint)
	_tri(surf, v, d, c, tint)


func _tri(s: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
	s.set_normal((c - a).cross(b - a).normalized())
	s.set_color(color)
	s.add_vertex(a)
	s.add_vertex(b)
	s.add_vertex(c)


func _coast() -> void:
	for palm in [Vector3(-2.96, 1.73, -1.86), Vector3(-2.13, 2.11, -1.38), Vector3(-1.31, 1.52, -2.20), Vector3(2.76, 1.67, -2.61), Vector3(3.47, 1.24, -2.95), Vector3(-3.42, 1.27, 2.76)]:
		_palm(palm.x, palm.z, palm.y)
	for i in range(48):
		var x := _range(-4.8, 4.8)
		var z := _range(-4.7, 4.7)
		var y := terrain_height(x, z)
		if y > -0.08 and y < 0.53:
			var r := _range(0.06, 0.19)
			_rock(Vector3(x, y + r * 0.12, z), Vector3(r, r * 0.67, r * 0.9), Color("c1b197").lerp(Color("867f70"), _rng.randf()))
	var outcrops: Array[Vector3] = [Vector3(3.63, 0.53, 1.22), Vector3(3.18, 0.34, 1.59), Vector3(4.04, 0.28, 1.39), Vector3(-3.91, 0.29, 1.84), Vector3(-4.04, 0.19, 2.09)]
	for rock in outcrops:
		var y := terrain_height(rock.x, rock.z)
		var crest := rock.y * 0.49 - 0.035
		_rock(Vector3(rock.x, (y + crest) * 0.5, rock.z), Vector3(rock.y, (crest - y) * 0.64, rock.y * 0.74), Color("6e827d"))
	for i in range(5):
		var z := -2.19 + i * 0.17
		_box(_content, Vector3(-0.56, 0.15, z), Vector3(0.81, 0.068, 0.15), Color("98704a").lightened(_range(-0.09, 0.12)))
	for x in [-0.87, -0.25]:
		for z in [-2.14, -1.52]:
			_pole(_content, Vector3(x, -0.39, z), Vector3(x, 0.27, z), 0.044, Color("76543e"))
	_make_boat()


func _palm(x: float, z: float, height: float) -> void:
	var root := Vector3(x, terrain_height(x, z) - 0.035, z)
	var lean := Vector3(_range(-0.32, 0.32), 0, _range(-0.28, 0.28))
	var tip := root + Vector3.UP * height + lean
	for i in range(7):
		var t := i / 7.0
		var n := (i + 1) / 7.0
		var a := root + Vector3.UP * height * t + lean * t * t
		var b := root + Vector3.UP * height * n + lean * n * n
		_pole(_content, a, b, lerpf(0.105, 0.050, t) * (0.85 + height * 0.10), Color("89613c").lightened(_range(-0.10, 0.12)))
	var surf := SurfaceTool.new()
	surf.begin(Mesh.PRIMITIVE_TRIANGLES)
	var angle := _range(0.0, TAU)
	for i in range(9):
		var th := angle + TAU * i / 9.0 + _range(-0.14, 0.14)
		var d := Vector3(cos(th), 0, sin(th))
		var across := Vector3(-d.z, 0, d.x)
		var l := height * _range(0.35, 0.56)
		var mid := tip + l * (d * 0.51 + Vector3.UP * _range(0.18, 0.40))
		var end := tip + l * (d + Vector3.DOWN * _range(0.08, 0.31))
		var a := mid - across * l * 0.17 - Vector3.UP * 0.06
		var b := mid + across * l * 0.17 - Vector3.UP * 0.06
		var col := Color("639b46").lerp(Color("b2c953"), _rng.randf())
		_tri(surf, tip, a, mid, col)
		_tri(surf, tip, mid, b, col.darkened(0.18))
		_tri(surf, a, end, mid, col.lightened(0.09))
		_tri(surf, mid, end, b, col.darkened(0.23))
	var mat := _mat(Color.WHITE, true, true)
	_instance(surf.commit(), mat, _content, Vector3.ZERO, Vector3.ONE)
	for i in range(3):
		_rock(tip + Vector3(_range(-0.11, 0.11), -0.085, _range(-0.11, 0.11)), Vector3(0.073, 0.075, 0.069), Color("996737"))


func _make_boat() -> void:
	_boat = Node3D.new()
	_boat.name = "Sloop"
	_content.add_child(_boat)
	var hull := SurfaceTool.new()
	hull.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rim := PackedVector3Array([Vector3(0, 0.18, 0.74), Vector3(-0.25, 0.17, 0.20), Vector3(-0.24, 0.16, -0.43), Vector3(0, 0.16, -0.60), Vector3(0.24, 0.16, -0.43), Vector3(0.25, 0.17, 0.20)])
	for i in range(rim.size()):
		var a := rim[i]
		var b := rim[(i + 1) % rim.size()]
		var c := Vector3(a.x * 0.56, -0.15, a.z * 0.77)
		var d := Vector3(b.x * 0.56, -0.15, b.z * 0.77)
		var red := Color("bb5344").lightened(0.065 * (i % 3))
		_tri(hull, a, c, b, red)
		_tri(hull, c, d, b, red.darkened(0.11))
		_tri(hull, Vector3(0, 0.16, 0), a, b, Color("c7925a"))
		_pole(_boat, a + Vector3.UP * 0.02, b + Vector3.UP * 0.02, 0.020, Color("fff1ce"))
	_instance(hull.commit(), _mat(Color.WHITE, true, true), _boat, Vector3.ZERO, Vector3.ONE)
	_pole(_boat, Vector3(0, 0.16, 0.10), Vector3(0, 1.74, 0.10), 0.031, Color("71452e"))
	_pole(_boat, Vector3(0, 0.40, 0.10), Vector3(0, 0.40, -0.68), 0.020, Color("71452e"))
	var cloth := SurfaceTool.new()
	cloth.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := Vector3(0, 1.64, 0.085)
	var b := Vector3(0, 0.43, 0.066)
	var c := Vector3(0.03, 0.43, -0.65)
	var belly := Vector3(0.12, 0.77, -0.21)
	_tri(cloth, a, b, belly, Color("fff1d3"))
	_tri(cloth, a, belly, c, Color("ffe5b8"))
	_tri(cloth, belly, b, c, Color("f5c279"))
	_tri(cloth, Vector3(0.012, 1.41, 0.13), Vector3(0.14, 0.45, 0.20), Vector3(0.008, 0.27, 0.63), Color("f9f0d8"))
	_tri(cloth, Vector3(0, 1.73, 0.10), Vector3(0, 1.70, -0.17), Vector3(0, 1.60, 0.10), Color("df6245"))
	_instance(cloth.commit(), _mat(Color.WHITE, true, true), _boat, Vector3.ZERO, Vector3.ONE)


func _river() -> void:
	_tree_batches.clear()
	for i in range(78):
		var side := -1.0 if i % 2 == 0 else 1.0
		var x := side * _range(2.0, 4.77)
		var z := _range(-4.68, 4.69)
		if absf(z + 0.50) < 0.70 and absf(x) < 3.1:
			continue
		var y := terrain_height(x, z)
		if y > 0.43:
			_tree(Vector3(x, y, z), _range(0.50, 1.35), _rng.randf())
	_finish_trees()
	for i in range(45):
		var z := _range(-4.76, 4.76)
		var side := -1.0 if i % 2 == 0 else 1.0
		var x := _channel(z) + side * _range(1.12, 2.03)
		var y := terrain_height(x, z)
		var r := _range(0.06, 0.22)
		_rock(Vector3(x, y + 0.04, z), Vector3(r, r * 0.7, r), Color("87917f").lerp(Color("b4b199"), _rng.randf()))
	_bridge()


func _tree(p: Vector3, h: float, hue: float) -> void:
	var hue_id := mini(5, int(hue * 6.0))
	var trunk_height := h * 0.57 + 0.06
	_queue_tree_part(-1, p + Vector3.UP * (trunk_height * 0.5 - 0.06), Vector3(h * 0.086, trunk_height, h * 0.086), 0.0)
	for i in range(3):
		var t := i / 3.0
		_queue_tree_part(hue_id * 3 + i, p + Vector3.UP * h * (0.48 + t * 0.60), Vector3(h * (0.58 - t * 0.35), h * 0.54, h * (0.55 - t * 0.31)), p.x * 2.0 + i * 0.35)


func _queue_tree_part(key: int, p: Vector3, size: Vector3, yaw: float) -> void:
	if not _tree_batches.has(key):
		_tree_batches[key] = []
	var batch: Array = _tree_batches[key]
	batch.append(Transform3D(Basis(Vector3.UP, yaw).scaled_local(size), p))


func _finish_trees() -> void:
	for key_value in _tree_batches:
		var key: int = key_value
		var transforms: Array = _tree_batches[key]
		var color := Color("765841")
		if key >= 0:
			@warning_ignore("integer_division")
			var hue_id := key / 3
			color = Color("2d674e").lerp(Color("80aa57"), hue_id * 0.2).lightened((key % 3) * 0.06)
		var multi := MultiMesh.new()
		multi.transform_format = MultiMesh.TRANSFORM_3D
		multi.mesh = _pole_mesh if key < 0 else _cone_mesh
		multi.instance_count = transforms.size()
		for i in range(transforms.size()):
			multi.set_instance_transform(i, transforms[i])
		var group := MultiMeshInstance3D.new()
		group.multimesh = multi
		group.material_override = _mat(color)
		_content.add_child(group)
	_tree_batches.clear()


func _bridge_profile(x: float) -> float:
	return 0.52 + 0.27 * (1.0 - pow(x / 2.30, 2.0))


func _bridge() -> void:
	var z := -0.50
	for i in range(25):
		var x := -2.32 + i * 0.186
		var h := _bridge_profile(x)
		var plank := _box(_content, Vector3(x, h, z), Vector3(0.180, 0.072, 0.81), Color("ae7646").lightened(_range(-0.08, 0.17)))
		plank.rotation.z = -x * 0.10
	for edge in [-0.39, 0.39]:
		for i in range(9):
			var x := -2.32 + i * 0.56
			var p := Vector3(x, _bridge_profile(x), z + edge)
			_pole(_content, p - Vector3.UP * 0.05, p + Vector3.UP * 0.29, 0.037, Color("634c39"))
			if i < 8:
				var q := Vector3(x + 0.56, _bridge_profile(x + 0.56), z + edge)
				_pole(_content, p + Vector3.UP * 0.22, q + Vector3.UP * 0.22, 0.023, Color("b5885a"))
				_pole(_content, p - Vector3.UP * 0.09, q - Vector3.UP * 0.09, 0.048, Color("664b38"))
		for x in [-1.17, 0.95]:
			_pole(_content, Vector3(x, terrain_height(x, z + edge), z + edge), Vector3(x, _bridge_profile(x) - 0.07, z + edge), 0.075, Color("715341"))


func _reef() -> void:
	var palette: Array[Color] = [Color("ef765d"), Color("d85882"), Color("ffae6f"), Color("a295cf"), Color("e6bf77"), Color("67b394")]
	var gardens: Array[Vector3] = [Vector3(-2.87, 1.12, -1.60), Vector3(2.63, 1.16, 2.06), Vector3(2.51, 0.74, -2.83), Vector3(-2.98, 0.86, 2.72), Vector3(0.13, 0.64, -1.43)]
	for group in gardens:
		for i in range(8):
			var x := group.x + _range(-0.88, 0.88)
			var z := group.z + _range(-0.72, 0.72)
			var p := Vector3(x, terrain_height(x, z) - 0.03, z)
			var h := group.y * _range(0.38, 0.75)
			var col := palette[_rng.randi_range(0, palette.size() - 1)]
			if i % 3 == 0:
				_table_coral(p, h, col)
			elif i % 3 == 1:
				_branch_coral(p, h, col)
			else:
				_reef_grass(p, h, col.lerp(Color("327663"), 0.73))
	for i in range(51):
		var x := _range(-4.72, 4.72)
		var z := _range(-4.71, 4.71)
		var p := Vector3(x, terrain_height(x, z) + 0.012, z)
		var r := _range(0.045, 0.25)
		_rock(p, Vector3(r, r * 0.54, r * 0.9), Color("568891").lerp(Color("b7beaa"), _rng.randf()))
	for i in range(8):
		var fish := Node3D.new()
		_content.add_child(fish)
		_fish.append(fish)
		var color := Color("f8c15a").lerp(Color("eb935a"), _range(0.0, 0.40))
		var h := _range(0.075, 0.128)
		_instance(_ico_mesh, _mat(color), fish, Vector3.ZERO, Vector3(h * 0.55, h * 1.37, h * 2.9))
		var tail := SurfaceTool.new()
		tail.begin(Mesh.PRIMITIVE_TRIANGLES)
		_tri(tail, Vector3(0, 0, -h), Vector3(0, h * 0.66, -h * 2.02), Vector3(0, -h * 0.62, -h * 1.92), Color("ffdd89"))
		_instance(tail.commit(), _mat(Color.WHITE, true, true), fish, Vector3.ZERO, Vector3.ONE)


func _table_coral(p: Vector3, h: float, color: Color) -> void:
	var crown := p + Vector3(_range(-0.09, 0.09), h * 0.64, _range(-0.08, 0.08))
	_pole(_content, p, crown, 0.08, color.darkened(0.32))
	for i in range(3):
		var center := crown + Vector3(_range(-0.15, 0.15), h * (i - 1) * 0.14, _range(-0.15, 0.15))
		_rock(center, Vector3(h * _range(0.36, 0.64), h * 0.14, h * _range(0.4, 0.64)), color.lightened(0.10 * i))


func _branch_coral(p: Vector3, h: float, color: Color) -> void:
	var joint := p + Vector3.UP * h * 0.49
	_pole(_content, p, p + Vector3.UP * h * 0.91, h * 0.12, color.darkened(0.12))
	for i in range(4):
		var t := i * TAU / 4.0 + _range(-0.35, 0.35)
		var d := Vector3(cos(t), 0.0, sin(t))
		var bend := joint + d * h * 0.36 + Vector3.UP * h * _range(0.09, 0.27)
		var end := bend + d * h * 0.16 + Vector3.UP * h * _range(0.17, 0.39)
		_pole(_content, joint, bend, h * 0.079, color)
		_pole(_content, bend, end, h * 0.052, color.lightened(0.16))
		_rock(end, Vector3.ONE * h * 0.061, color.lightened(0.20))


func _reef_grass(p: Vector3, h: float, color: Color) -> void:
	var s := SurfaceTool.new()
	s.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(6):
		var a := _range(0.0, TAU)
		var d := Vector3(cos(a), 0.0, sin(a))
		var across := Vector3(-d.z, 0.0, d.x) * h * 0.13
		var base := p + d * h * 0.14
		var knee := base + Vector3.UP * h * 0.40 + d * h * 0.12
		var tip := base + Vector3.UP * h * _range(0.70, 1.16) + d * h * _range(0.21, 0.55)
		_tri(s, base - across * 0.32, knee - across, knee + across, color.darkened(0.12))
		_tri(s, base - across * 0.32, knee + across, base + across * 0.32, color)
		_tri(s, knee - across, tip, knee + across, color.lightened(0.17))
	_instance(s.commit(), _mat(Color.WHITE, true, true), _content, Vector3.ZERO, Vector3.ONE)


func _range(a: float, b: float) -> float:
	return _rng.randf_range(a, b)


func _mat(color: Color, two_sided: bool = false, vertex_color: bool = false) -> StandardMaterial3D:
	var key := "%08x:%s:%s" % [color.to_rgba32(), str(two_sided), str(vertex_color)]
	if not _materials.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.86
		m.vertex_color_use_as_albedo = vertex_color
		if two_sided:
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		_materials[key] = m
	return _materials[key] as StandardMaterial3D


func _instance(mesh: Mesh, material: Material, parent: Node3D, p: Vector3, s: Vector3) -> MeshInstance3D:
	var result := MeshInstance3D.new()
	result.mesh = mesh
	result.material_override = material
	result.position = p
	result.scale = s
	parent.add_child(result)
	return result


func _box(parent: Node3D, p: Vector3, s: Vector3, color: Color) -> MeshInstance3D:
	return _instance(_box_mesh, _mat(color), parent, p, s)


func _rock(p: Vector3, radii: Vector3, color: Color) -> void:
	var m := _instance(_ico_mesh, _mat(color), _content, p, radii * 2.0)
	m.rotation = Vector3(_range(-0.24, 0.24), _range(0.0, TAU), _range(-0.27, 0.27))


func _pole(parent: Node3D, a: Vector3, b: Vector3, radius: float, color: Color) -> void:
	var d := b - a
	var m := _instance(_pole_mesh, _mat(color), parent, (a + b) * 0.5, Vector3(2.0 * radius, d.length(), 2.0 * radius))
	m.quaternion = Quaternion(Vector3.UP, d.normalized())
