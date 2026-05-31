extends MarginContainer
class_name HudBracket
# Floating HUD frame with angular bracket corners + thin edge lines +
# optional title strip. No solid panel background — only the bracket
# silhouette plus an optional faint inner tint. Matches STYLE_GUIDE §10.

@export var accent_color: Color = Color(0.40, 0.85, 1.0)
@export var title_text: String = ""
@export var bracket_size: float = 20.0
@export var border_thickness: float = 1.4
@export var inner_alpha: float = 0.04         # ≤ 0.06 per style guide
@export var title_band_height: float = 18.0
@export var critical: bool = false            # when true, brackets shift to red

func _ready() -> void:
	# Default margins so children sit inside the bracket frame, not on top
	# of the title band or the bottom edge line.
	add_theme_constant_override("margin_left", 12)
	add_theme_constant_override("margin_right", 12)
	add_theme_constant_override("margin_top", int(title_band_height + 6))
	add_theme_constant_override("margin_bottom", 8)
	set_process(true)

func _process(_delta: float) -> void:
	# Allow other code to mutate properties; redraw each frame.
	queue_redraw()

func _color_to_draw() -> Color:
	if critical:
		return Color(0.95, 0.30, 0.25)
	return accent_color

func _draw() -> void:
	var col := _color_to_draw()
	var s := size
	var b := bracket_size
	var t := border_thickness

	# 1. Faint inner fill (almost invisible)
	if inner_alpha > 0.0:
		draw_rect(Rect2(Vector2.ZERO, s),
			Color(col.r, col.g, col.b, inner_alpha))

	# 2. Title band — thin colored strip at the top
	if title_text != "":
		var band_h := title_band_height
		# Background: very faint band (sits behind the title text)
		draw_rect(Rect2(Vector2(b, 0), Vector2(s.x - b * 2, band_h)),
			Color(col.r, col.g, col.b, 0.18))
		# Underline at the bottom of the band
		draw_line(Vector2(b, band_h), Vector2(s.x - b, band_h),
			col, t)
		# Title text — small uppercase, black on accent band
		var font := ThemeDB.fallback_font
		var font_size := 11
		var text := title_text.to_upper()
		draw_string(font,
			Vector2(b + 6, band_h - 5),
			text,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1, font_size,
			Color(0.04, 0.06, 0.08))

	# 3. Top + bottom edge lines (broken by the title band on top)
	if title_text == "":
		draw_line(Vector2(b, 0), Vector2(s.x - b, 0), col, t)
	draw_line(Vector2(b, s.y), Vector2(s.x - b, s.y), col, t)

	# 4. Four angular brackets at the corners
	# top-left
	draw_line(Vector2(0, 0), Vector2(b, 0), col, t)
	draw_line(Vector2(0, 0), Vector2(0, b), col, t)
	# top-right
	draw_line(Vector2(s.x - b, 0), Vector2(s.x, 0), col, t)
	draw_line(Vector2(s.x, 0), Vector2(s.x, b), col, t)
	# bottom-left
	draw_line(Vector2(0, s.y - b), Vector2(0, s.y), col, t)
	draw_line(Vector2(0, s.y), Vector2(b, s.y), col, t)
	# bottom-right
	draw_line(Vector2(s.x - b, s.y), Vector2(s.x, s.y), col, t)
	draw_line(Vector2(s.x, s.y - b), Vector2(s.x, s.y), col, t)

	# 5. Small "tab" detail at top-left corner — a tiny notch that gives
	# the frame personality (refer to ref imagery's angled tabs).
	var tab_w := 6.0
	draw_line(Vector2(0, b), Vector2(tab_w, b + tab_w),
		col, t * 0.8)
	# Mirrored at top-right
	draw_line(Vector2(s.x, b), Vector2(s.x - tab_w, b + tab_w),
		col, t * 0.8)
