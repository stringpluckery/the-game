extends Control
# AudioMixerPanel — debug mixer for tuning every audio bus live. Toggled
# with F9. Each slider sets AudioServer.set_bus_volume_db on its bus.
# Press P while the panel is visible to dump current dB values to the
# log so they can be baked back into Combat.gd / BottomPanel.gd as the
# new defaults.
#
# Not persisted — restart resets to whatever the code initializes the
# buses to. That's intentional: "until we decide to bake em in".

# Buses to expose. Order = display order in the panel.
const BUSES := [
	"Master",
	"Music",
	"BrainVoices",      # voice monologue
	"Shot",             # gunshots
	"FireSFX",
	"FlameSFX",
	"LeakSFX",
	"GoreSFX",
	"Tinnitus",
	"HelmetRadio",
	"World",
]

# Per-bus tunable range. Wide window so the user can isolate (push to
# -60) or push hot (+12) for level-setting.
const RANGE_MIN_DB := -60.0
const RANGE_MAX_DB := 24.0

var _sliders: Dictionary = {}   # bus name -> HSlider
var _val_labels: Dictionary = {} # bus name -> Label (current dB text)
var _root: PanelContainer = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Top-left position, hidden until F9.
	anchor_left = 0.0; anchor_right = 0.0
	anchor_top = 0.0; anchor_bottom = 0.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	visible = false

func _build() -> void:
	_root = PanelContainer.new()
	_root.position = Vector2(20, 80)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)
	var vbox := VBoxContainer.new()
	_root.add_child(vbox)
	var title := Label.new()
	title.text = "AUDIO MIXER — F9 to hide, P to print"
	title.add_theme_font_size_override("font_size", 12)
	vbox.add_child(title)
	for bus in BUSES:
		_add_slider(vbox, bus)
	# Refresh-all button reads the current bus state back into sliders
	# (useful if a bus was created later, after the panel was built).
	var refresh_btn := Button.new()
	refresh_btn.text = "REFRESH FROM BUSES"
	refresh_btn.pressed.connect(_refresh_from_buses)
	vbox.add_child(refresh_btn)

func _add_slider(parent: Node, bus: String) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var name_lbl := Label.new()
	name_lbl.text = bus
	name_lbl.custom_minimum_size = Vector2(120, 0)
	row.add_child(name_lbl)
	var slider := HSlider.new()
	slider.min_value = RANGE_MIN_DB
	slider.max_value = RANGE_MAX_DB
	slider.step = 0.5
	slider.value = _current_bus_db(bus)
	slider.custom_minimum_size = Vector2(200, 18)
	row.add_child(slider)
	var val_lbl := Label.new()
	val_lbl.text = _format_db(slider.value)
	val_lbl.custom_minimum_size = Vector2(60, 0)
	row.add_child(val_lbl)
	slider.value_changed.connect(func(v):
		val_lbl.text = _format_db(v)
		var idx: int = AudioServer.get_bus_index(bus)
		if idx != -1:
			AudioServer.set_bus_volume_db(idx, v))
	_sliders[bus] = slider
	_val_labels[bus] = val_lbl

func _format_db(v: float) -> String:
	if v <= RANGE_MIN_DB + 0.5: return "-inf"
	return "%+.1f dB" % v

func _current_bus_db(bus: String) -> float:
	var idx: int = AudioServer.get_bus_index(bus)
	if idx == -1: return 0.0
	return AudioServer.get_bus_volume_db(idx)

func _refresh_from_buses() -> void:
	for bus in _sliders.keys():
		var v: float = _current_bus_db(bus)
		_sliders[bus].set_value_no_signal(v)
		_val_labels[bus].text = _format_db(v)

func _print_values() -> void:
	var lines: Array = ["[audio mixer] current bus volumes:"]
	for bus in _sliders.keys():
		var idx: int = AudioServer.get_bus_index(bus)
		if idx == -1: continue
		var v: float = AudioServer.get_bus_volume_db(idx)
		lines.append("  %-14s %+.2f dB" % [bus, v])
	print("\n".join(lines))

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var ek := event as InputEventKey
		if ek.keycode == KEY_F9:
			visible = not visible
			_root.visible = visible
			if visible:
				_refresh_from_buses()
		elif ek.keycode == KEY_P and visible:
			_print_values()
