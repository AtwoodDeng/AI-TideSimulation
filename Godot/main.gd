extends Control

const TidalView = preload("res://tidal_view.gd")
const SCENES := ["海岸", "河流", "海底"]
const WAVES := ["正弦叠波", "Gerstner 波", "分形噪声", "环形涟漪", "有限差分", "FFT 频谱", "纹理流动"]
const EXTRAS := ["主波频率", "陡峭度", "细节", "波环密度", "阻尼", "风浪尺度", "纹理尺度"]
const NOTES := [
	"几组方向不同的正弦波叠加。改变主波频率，观察浪峰间距。",
	"同时改变顶点的高度和水平位置。降低视角，比较不同陡峭度下的浪峰。",
	"将多层不同频率的噪声叠加。降低速度，可看清各尺度的波峰。",
	"波纹从点击处向外传播。连续点击两处，观察波环如何干涉。",
	"在 64 × 64 网格求解阻尼波动方程；点击水面，观察扰动的扩散。",
	"在 64 × 64 周期网格上对动态频谱执行逆 FFT，合成不同尺度的风浪。",
	"只改变水面纹理和光照，网格高度不变。建议从侧面与 Gerstner 波对比。",
]
const RESOLUTIONS := [108, 216, 324]
const CAMERA_PRESETS := [Vector3(0.69, 0.55, 18.0), Vector3(0.0, 1.54, 16.5), Vector3(0.70, 0.17, 18.2)]

var left: TidalView
var right: TidalView
var right_column: VBoxContainer
var header: PanelContainer
var footer: PanelContainer
var compare_button: Button
var clean_button: Button
var play_button: Button
var side_a: OptionButton
var side_b: OptionButton
var wave_selector: OptionButton
var quality_selector: OptionButton
var landscape_selector: OptionButton
var amplitude: HSlider
var speed: HSlider
var extra: HSlider
var extra_label: Label
var note: Label
var foam: CheckButton
var guide: AcceptDialog
var comparing := false
var playing := true
var spinning := false
var clean := false
var landscape := 0
var orbit := Vector3(0.69, 0.55, 18.0)
var camera_preset := 0
var held_view: TidalView
var press_position := Vector2.ZERO
var dragged := false


func _ready() -> void:
	get_window().min_size = Vector2i(900, 520)
	_install_theme()
	var backdrop := ColorRect.new()
	backdrop.color = Color("0c202a")
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var layout := VBoxContainer.new()
	add_child(layout)
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layout.add_theme_constant_override("separation", 3)
	_build_header(layout)
	var panels := HBoxContainer.new()
	panels.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(panels)
	var a := VBoxContainer.new()
	a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panels.add_child(a)
	side_a = _options(a, WAVES, 0, _set_primary)
	side_a.hide()
	left = TidalView.new()
	a.add_child(left)
	right_column = VBoxContainer.new()
	right_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panels.add_child(right_column)
	side_b = _options(right_column, WAVES, 1, _set_secondary)
	right = TidalView.new()
	right_column.add_child(right)
	right.set_mode(1)
	right_column.hide()
	for pane in [left, right]:
		pane.gui_input.connect(_pane_input.bind(pane))
	_build_footer(layout)
	clean_button = _button(self, "退出纯净模式 [H]", _toggle_clean)
	clean_button.position = Vector2(12, 12)
	clean_button.hide()
	guide = AcceptDialog.new()
	guide.title = "原理手册 · 潮汐图鉴"
	var handbook := ""
	for i in range(WAVES.size()):
		handbook += "%d  %s\n%s\n\n" % [i + 1, WAVES[i], NOTES[i]]
	guide.dialog_text = handbook.strip_edges()
	add_child(guide)
	_refresh_labels()


func _install_theme() -> void:
	theme = Theme.new()
	theme.default_font_size = 16
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("102b37")
	panel.content_margin_left = 14
	panel.content_margin_right = 14
	panel.content_margin_top = 9
	panel.content_margin_bottom = 9
	theme.set_stylebox("panel", "PanelContainer", panel)
	for type in ["Button", "OptionButton"]:
		for state in ["normal", "hover", "pressed"]:
			var style := StyleBoxFlat.new()
			style.bg_color = Color("234350") if state == "normal" else Color("28616b")
			style.set_corner_radius_all(6)
			style.content_margin_left = 11
			style.content_margin_right = 11 if type == "Button" else 22
			style.content_margin_top = 6
			style.content_margin_bottom = 6
			theme.set_stylebox(state, type, style)


func _build_header(layout: VBoxContainer) -> void:
	header = PanelContainer.new()
	layout.add_child(header)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	header.add_child(row)
	var brand := _label(row, "潮汐图鉴  /  TIDAL FORMS")
	brand.add_theme_font_size_override("font_size", 23)
	brand.add_theme_color_override("font_color", Color("a8f1eb"))
	brand.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	landscape_selector = _options(row, SCENES, 0, _set_landscape)
	compare_button = _button(row, "并排对比", _toggle_compare)
	_button(row, "原理手册", func(): guide.popup_centered())


func _build_footer(layout: VBoxContainer) -> void:
	footer = PanelContainer.new()
	layout.add_child(footer)
	var controls := VBoxContainer.new()
	controls.add_theme_constant_override("separation", 8)
	footer.add_child(controls)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	controls.add_child(row)
	wave_selector = _options(row, WAVES, 0, _set_primary)
	note = _label(row, "")
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	play_button = _button(row, "暂停", _toggle_play)
	_button(row, "旋转", _toggle_spin)
	_button(row, "视角", _next_view)
	_button(row, "复位", _home)
	_button(row, "纯净", _toggle_clean)
	var settings := HBoxContainer.new()
	settings.add_theme_constant_override("separation", 10)
	controls.add_child(settings)
	_label(settings, "波幅")
	amplitude = _slider(settings, 0.0, 1.5, 1.0)
	_label(settings, "速度")
	speed = _slider(settings, 0.1, 2.2, 1.0)
	extra_label = _label(settings, "主波频率")
	extra = _slider(settings, 0.0, 1.0, 0.5)
	quality_selector = _options(settings, ["108 × 108", "216 × 216", "324 × 324"], 1, _set_quality)
	foam = CheckButton.new()
	foam.text = "浪花与反光"
	foam.button_pressed = true
	settings.add_child(foam)
	_button(settings, "重置参数", _reset_parameters)
	var help := _label(controls, "拖动旋转 · 滚轮缩放 · 点击水面扰动 · 1–7 切换波形 · 空格暂停 · H 纯净模式")
	help.add_theme_font_size_override("font_size", 13)
	help.add_theme_color_override("font_color", Color("a4c1ca"))


func _label(parent: Control, text: String) -> Label:
	var label := Label.new()
	label.text = text
	parent.add_child(label)
	return label


func _button(parent: Control, text: String, handler: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(handler)
	parent.add_child(button)
	return button


func _options(parent: Control, items: Array, selected: int, handler: Callable) -> OptionButton:
	var option := OptionButton.new()
	for item in items:
		option.add_item(item)
	option.select(selected)
	option.item_selected.connect(handler)
	parent.add_child(option)
	return option


func _slider(parent: Control, low: float, high: float, initial: float) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = 0.01
	slider.value = initial
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.custom_minimum_size.x = 60
	slider.tooltip_text = "%.2f" % initial
	slider.value_changed.connect(func(value: float): slider.tooltip_text = "%.2f" % value)
	parent.add_child(slider)
	return slider


func _process(delta: float) -> void:
	if spinning:
		orbit.x += delta * 0.25
	left.set_orbit(orbit.x, orbit.y, orbit.z)
	var rate: float = speed.value if playing else 0.0
	left.advance(delta, rate, amplitude.value, extra.value, foam.button_pressed)
	if comparing:
		right.set_orbit(orbit.x, orbit.y, orbit.z)
		right.advance(delta, rate, amplitude.value, extra.value, foam.button_pressed)


func _set_primary(index: int) -> void:
	left.set_mode(index)
	side_a.select(index)
	wave_selector.select(index)
	_refresh_labels()


func _set_secondary(index: int) -> void:
	right.set_mode(index)
	_refresh_labels()


func _set_landscape(index: int) -> void:
	landscape = index
	left.set_landscape(index)
	right.set_landscape(index)


func _set_quality(index: int) -> void:
	left.set_quality(RESOLUTIONS[index])
	right.set_quality(RESOLUTIONS[index])


func _refresh_labels() -> void:
	note.text = NOTES[left.mode]
	note.tooltip_text = note.text
	extra_label.text = EXTRAS[left.mode] if not comparing else "波形强度参数"
	extra_label.tooltip_text = "%s / %s" % [EXTRAS[left.mode], EXTRAS[right.mode]] if comparing else EXTRAS[left.mode]


func _toggle_compare() -> void:
	comparing = not comparing
	if comparing:
		right.sim_time = left.sim_time
		right.reset_wave()
	right_column.visible = comparing
	side_a.visible = comparing and not clean
	side_b.visible = not clean
	compare_button.text = "结束对比" if comparing else "并排对比"
	_refresh_labels()


func _toggle_clean() -> void:
	clean = not clean
	header.visible = not clean
	footer.visible = not clean
	side_a.visible = comparing and not clean
	side_b.visible = not clean
	clean_button.visible = clean


func _toggle_play() -> void:
	playing = not playing
	play_button.text = "暂停" if playing else "继续"


func _toggle_spin() -> void:
	spinning = not spinning


func _next_view() -> void:
	camera_preset = (camera_preset + 1) % CAMERA_PRESETS.size()
	orbit = CAMERA_PRESETS[camera_preset]


func _home() -> void:
	spinning = false
	camera_preset = 0
	orbit = CAMERA_PRESETS[0]


func _reset_parameters() -> void:
	amplitude.value = 1.0
	speed.value = 1.0
	extra.value = 0.5
	quality_selector.select(1)
	_set_quality(1)
	foam.button_pressed = true
	left.reset_wave()
	right.reset_wave()


func _pane_input(event: InputEvent, pane: TidalView) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			held_view = pane
			press_position = pane.get_local_mouse_position()
			dragged = false
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			orbit.z = maxf(6.5, orbit.z * 0.91)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			orbit.z = minf(34.0, orbit.z / 0.91)


func _input(event: InputEvent) -> void:
	if event is InputEventKey and is_instance_valid(guide) and not guide.visible:
		if not event.ctrl_pressed and not event.alt_pressed and not event.meta_pressed:
			if (event.keycode >= KEY_1 and event.keycode <= KEY_7) or event.keycode in [KEY_H, KEY_SPACE]:
				get_viewport().set_input_as_handled()
				if event.pressed and not event.echo:
					if event.keycode == KEY_H:
						_toggle_clean()
					elif event.keycode == KEY_SPACE:
						_toggle_play()
					else:
						_set_primary(event.keycode - KEY_1)
				return
	if not is_instance_valid(held_view):
		return
	if event is InputEventMouseMotion:
		if held_view.get_local_mouse_position().distance_to(press_position) > 4.0:
			dragged = true
		if dragged:
			orbit.x -= event.relative.x * 0.008
			orbit.y = clampf(orbit.y + event.relative.y * 0.006, 0.10, 1.54)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		var point := held_view.get_local_mouse_position()
		if not dragged and Rect2(Vector2.ZERO, held_view.size).has_point(point):
			var hit := held_view.pick_water(point)
			if hit.is_finite():
				left.splash(hit)
				if comparing:
					right.splash(hit)
		held_view = null
