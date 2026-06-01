extends Control
# Rolling log overlay. Subscribes to GameState.log_message and shows the
# last N lines stacked at the lower-left of the screen. Voice lines
# (prefix "> ") render larger and warmer so subtitles read distinctly
# from system logs.

const MAX_LINES := 8
const LINE_LIFETIME := 6.0
const FADE_DURATION := 1.2

const SYSTEM_COLOR := Color(0.55, 0.65, 0.70)
const VOICE_COLOR := Color(0.95, 0.92, 0.78)
const SYSTEM_SIZE := 12
const VOICE_SIZE := 17

var _vbox: VBoxContainer = null
var _lines: Array = []  # array of { label, time }

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Anchor: full screen bounds, then offset to leave space above the
	# bottom HUD strip. Lines are bottom-aligned by the VBoxContainer's
	# alignment setting.
	anchor_left = 0.0
	anchor_top = 0.0
	anchor_right = 0.0
	anchor_bottom = 1.0
	offset_left = 16.0
	offset_top = 0.0
	offset_right = 720.0
	offset_bottom = -120.0

	_vbox = VBoxContainer.new()
	_vbox.alignment = BoxContainer.ALIGNMENT_END
	_vbox.add_theme_constant_override("separation", 2)
	_vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_vbox)

	GameState.log_message.connect(_on_log_message)

func _on_log_message(text: String) -> void:
	# Voice lines are rendered by SubtitleDisplay — skip them here so they
	# don't double up in the system log column.
	if text.begins_with("> "):
		return
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_color_override("font_color", SYSTEM_COLOR)
	label.add_theme_font_size_override("font_size", SYSTEM_SIZE)
	_vbox.add_child(label)
	_lines.append({ "label": label, "time": LINE_LIFETIME })
	while _lines.size() > MAX_LINES:
		var oldest = _lines.pop_front()
		oldest["label"].queue_free()

func _process(delta: float) -> void:
	var i := 0
	while i < _lines.size():
		var entry: Dictionary = _lines[i]
		entry["time"] -= delta
		if entry["time"] <= 0.0:
			entry["label"].queue_free()
			_lines.remove_at(i)
			continue
		if entry["time"] < FADE_DURATION:
			var t: float = entry["time"] / FADE_DURATION
			entry["label"].modulate.a = t
		i += 1
