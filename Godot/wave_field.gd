extends RefCounted
## CPU height field for water.gdshader. Heights are signed world-space units.

const GRID := 64
const CELLS := GRID * GRID
const TILE_SIZE := 10.0
const CELL_SIZE := TILE_SIZE / GRID
const FD_DT := 1.0 / 90.0
const FFT_DT := 1.0 / 30.0

var height_texture: ImageTexture
var _image: Image
var _height := PackedFloat32Array()
var _velocity := PackedFloat32Array()
var _acceleration := PackedFloat32Array()
var _field_time := 0.0
var _accumulator := 0.0
var _last_mode := -1

var _spectrum := PackedVector2Array()
var _gaussian := PackedVector2Array()
var _fft := PackedVector2Array()
var _wave_number := PackedVector2Array()
var _angular_rate := PackedFloat32Array()
var _negative_index := PackedInt32Array()
var _reverse := PackedInt32Array()
var _twiddle := PackedVector2Array()
var _spectrum_wind := Vector2(INF, INF)
var _spectrum_extra := -1.0
var _spectrum_scale := 1.0
var _last_amplitude := -1.0
var _last_frequency := -1.0


func _init() -> void:
	_height.resize(CELLS)
	_velocity.resize(CELLS)
	_acceleration.resize(CELLS)
	_image = Image.create(GRID, GRID, false, Image.FORMAT_RF)
	height_texture = ImageTexture.create_from_image(_image)
	_prepare_fft()


func reset() -> void:
	_height.fill(0.0)
	_velocity.fill(0.0)
	_acceleration.fill(0.0)
	_field_time = 0.0
	_accumulator = 0.0
	_last_mode = -1
	_upload()


func splash(world_xz: Vector2, strength: float = 0.3) -> void:
	# Add vertical velocity, leaving the surface continuous at the instant of impact.
	var center := (world_xz + Vector2(5.0, 5.0)) / CELL_SIZE - Vector2(0.5, 0.5)
	var cx := roundi(center.x)
	var cz := roundi(center.y)
	for z in range(maxi(0, cz - 4), mini(GRID, cz + 5)):
		for x in range(maxi(0, cx - 4), mini(GRID, cx + 5)):
			var radius_sq := center.distance_squared_to(Vector2(x, z))
			_velocity[z * GRID + x] -= strength * 24.0 * exp(-radius_sq * 0.33)


func advance(delta: float, sim_time: float, mode: int, amplitude: float, frequency: float,
		wind: Vector2, extra_control: float = 0.5) -> void:
	var mode_changed := mode != _last_mode
	_last_mode = mode
	if mode_changed:
		_accumulator = 0.0
		_height.fill(0.0)
		# Preserve an impact queued just before the first FD update.
		if mode != 4:
			_velocity.fill(0.0)
		_field_time = sim_time
	if mode == 4:
		_accumulator += clampf(delta, 0.0, 0.1)
		var advanced := mode_changed
		while _accumulator >= FD_DT:
			_field_time += FD_DT
			_step_fd(amplitude, frequency, wind, extra_control)
			_accumulator -= FD_DT
			advanced = true
		if advanced:
			_upload()
	elif mode == 5:
		_accumulator += clampf(delta, 0.0, 0.1)
		var settings_changed := not is_equal_approx(amplitude, _last_amplitude) \
				or not is_equal_approx(frequency, _last_frequency) \
				or not wind.is_equal_approx(_spectrum_wind) \
				or not is_equal_approx(extra_control, _spectrum_extra)
		if mode_changed or settings_changed or _accumulator >= FFT_DT:
			_last_amplitude = amplitude
			_last_frequency = frequency
			_accumulator = fmod(_accumulator, FFT_DT)
			_step_fft(sim_time, amplitude, frequency, wind, extra_control)
			_upload()


func _step_fd(amplitude: float, frequency: float, wind: Vector2, extra: float) -> void:
	# Semi-implicit five-point wave equation; c*dt/dx stays below the 2-D CFL limit.
	var speed := 2.8
	var base_damping := lerpf(0.26, 1.9, clampf(extra, 0.0, 1.0))
	var wave_speed_sq := speed * speed / (CELL_SIZE * CELL_SIZE)
	var dir := wind.normalized() if wind.length_squared() > 0.0001 else Vector2(0.8, 0.6)
	var drive := amplitude * (1.45 + minf(wind.length(), 4.0) * 0.48)
	var phase := _field_time * (1.5 + 2.0 * maxf(0.0, frequency))
	var wavenumber := 0.8 + maxf(0.0, frequency) * 0.7
	for z in GRID:
		var north := maxi(0, z - 1) * GRID
		var south := mini(GRID - 1, z + 1) * GRID
		var row := z * GRID
		for x in GRID:
			var i := row + x
			var h := _height[i]
			var laplace := _height[row + maxi(0, x - 1)] + _height[row + mini(GRID - 1, x + 1)] \
					+ _height[north + x] + _height[south + x] - 4.0 * h
			# Distributed low-wavenumber wind forcing; boundary sponge limits reflection.
			var px := (x + 0.5) * CELL_SIZE - 5.0
			var pz := (z + 0.5) * CELL_SIZE - 5.0
			var primary := (px * dir.x + pz * dir.y) * wavenumber - phase
			var cross_wind := (px * -dir.y + pz * dir.x) * (wavenumber * 1.7) + phase * 1.24
			_acceleration[i] = wave_speed_sq * laplace + drive * (sin(primary) + 0.4 * cos(cross_wind)) - 0.48 * h
	for z in GRID:
		var z_edge := mini(z, GRID - 1 - z)
		for x in GRID:
			var i := z * GRID + x
			var edge := mini(z_edge, mini(x, GRID - 1 - x))
			var damping := 1.0 - FD_DT * (base_damping + 0.65 * maxf(0.0, 6.0 - edge))
			_velocity[i] = (_velocity[i] + _acceleration[i] * FD_DT) * damping
			_height[i] += _velocity[i] * FD_DT


func _prepare_fft() -> void:
	_spectrum.resize(CELLS)
	_gaussian.resize(CELLS)
	_fft.resize(CELLS)
	_wave_number.resize(CELLS)
	_angular_rate.resize(CELLS)
	_negative_index.resize(CELLS)
	_reverse.resize(GRID)
	_twiddle.resize(GRID >> 1)
	var rng := RandomNumberGenerator.new()
	rng.seed = 15287
	for i in GRID:
		var n := i
		var reverse := 0
		for bit in 6:
			reverse = (reverse << 1) | (n & 1)
			n >>= 1
		_reverse[i] = reverse
	for i in range(GRID >> 1):
		var angle := TAU * float(i) / float(GRID)
		_twiddle[i] = Vector2(cos(angle), sin(angle))
	for z in GRID:
		for x in GRID:
			var i := z * GRID + x
			var kx := x if x < GRID / 2.0 else x - GRID
			var kz := z if z < GRID / 2.0 else z - GRID
			var k := Vector2(kx, kz) * (TAU / TILE_SIZE)
			_wave_number[i] = k
			_angular_rate[i] = sqrt(9.81 * k.length())
			_negative_index[i] = ((-z) & (GRID - 1)) * GRID + ((-x) & (GRID - 1))
			_gaussian[i] = Vector2(rng.randfn(), rng.randfn())


func _refresh_spectrum(wind: Vector2, extra: float) -> void:
	_spectrum_wind = wind
	_spectrum_extra = extra
	var dir := wind.normalized() if wind.length_squared() > 0.0001 else Vector2(0.8, 0.6)
	var significant_length := lerpf(1.1, 3.4, clampf(extra, 0.0, 1.0)) + minf(wind.length(), 4.0) * 0.16
	var power_sum := 0.0
	_spectrum[0] = Vector2.ZERO # No DC offset: tide height is a separate uniform.
	for i in range(1, CELLS):
		var k := _wave_number[i]
		var k2 := k.length_squared()
		var alignment := k.dot(dir) / sqrt(k2)
		var directional := 0.18 + alignment * alignment * (0.82 if alignment >= 0.0 else 0.28)
		var power := exp(-1.0 / (k2 * significant_length * significant_length) - k2 * 0.013) \
				* directional / (k2 * k2)
		var coefficient := _gaussian[i] * sqrt(power * 0.5)
		_spectrum[i] = coefficient
		power_sum += coefficient.length_squared()
	_spectrum_scale = 0.57 / sqrt(maxf(2.0 * power_sum, 0.000001))


static func _complex_product(a: Vector2, b: Vector2) -> Vector2:
	return Vector2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x)


func _step_fft(sim_time: float, amplitude: float, frequency: float, wind: Vector2, extra: float) -> void:
	if not wind.is_equal_approx(_spectrum_wind) or not is_equal_approx(extra, _spectrum_extra):
		_refresh_spectrum(wind, extra)
	var t := sim_time * (0.55 + 0.65 * maxf(0.0, frequency))
	# Hermitian spectrum h(k,t) = h0(k)e^(iwt) + conj(h0(-k)e^(iwt)).
	for i in CELLS:
		var angle := _angular_rate[i] * t
		var phase := Vector2(cos(angle), sin(angle))
		var positive := _complex_product(_spectrum[i], phase)
		var mirrored := _complex_product(_spectrum[_negative_index[i]], phase)
		_fft[i] = positive + Vector2(mirrored.x, -mirrored.y)
	for z in GRID:
		_inverse_fft_line(z * GRID, 1)
	for x in GRID:
		_inverse_fft_line(x, GRID)
	# The unnormalized IFFT is scaled against the energy of the input spectrum.
	for i in CELLS:
		_height[i] = _fft[i].x * amplitude * _spectrum_scale


func _inverse_fft_line(base: int, stride: int) -> void:
	for i in GRID:
		var j := _reverse[i]
		if j > i:
			var a := base + i * stride
			var b := base + j * stride
			var temp := _fft[a]
			_fft[a] = _fft[b]
			_fft[b] = temp
	var span := 2
	while span <= GRID:
		var half := span >> 1
		@warning_ignore("integer_division")
		var step := GRID / span
		for group in range(0, GRID, span):
			for j in half:
				var a := base + (group + j) * stride
				var b := a + half * stride
				var u := _fft[a]
				var v := _complex_product(_fft[b], _twiddle[j * step])
				_fft[a] = u + v
				_fft[b] = u - v
		span <<= 1


func _upload() -> void:
	_image.set_data(GRID, GRID, false, Image.FORMAT_RF, _height.to_byte_array())
	height_texture.update(_image)
