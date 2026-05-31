extends Control
# Vertical audio-meter-style power bar. Shows AVAILABLE power
# (generation minus demand) — bar drops as demand rises. Red zone at the
# bottom is the "danger" — when only that's lit, you're critical.

const SEGMENTS := 14
const SEG_GAP := 2.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	PowerManager.demand_changed.connect(queue_redraw)
	# Periodic redraw too (flicker effect picked up)
	set_process(true)

func _process(_delta: float) -> void:
	queue_redraw()

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	# Bezel
	var bezel_col := Color(0.08, 0.12, 0.15)
	draw_rect(Rect2(0, 0, w, h), bezel_col)
	draw_rect(Rect2(0, 0, w, h), Color(0.20, 0.40, 0.50), false, 1.0)
	# Compute lit count from available power
	var avail: float = max(0.0, PowerManager.generation - PowerManager.current_demand())
	var frac: float = avail / max(0.001, PowerManager.generation)
	# Critical flicker — when chaos > 0, jitter the lit count slightly
	var chaos: float = PowerManager.chaos_level()
	if chaos > 0.0:
		frac = clampf(frac + randf_range(-chaos * 0.08, chaos * 0.04), 0.0, 1.0)
	var lit_count: int = int(round(frac * SEGMENTS))
	var pad := 3.0
	var inner_w: float = w - pad * 2.0
	var inner_h: float = h - pad * 2.0
	var seg_h: float = (inner_h - SEG_GAP * (SEGMENTS - 1)) / SEGMENTS
	for i in range(SEGMENTS):
		var t: float = float(i) / float(SEGMENTS - 1)
		var base_color: Color
		if t < 0.25:
			base_color = Color(1.00, 0.30, 0.22)   # red bottom = danger zone
		elif t < 0.65:
			base_color = Color(0.95, 0.72, 0.28)   # amber middle
		else:
			base_color = Color(0.40, 0.95, 0.50)   # green top = healthy
		var lit: bool = i < lit_count
		var color: Color = base_color if lit else base_color.darkened(0.82)
		var y: float = pad + inner_h - (float(i) + 1.0) * seg_h - float(i) * SEG_GAP
		draw_rect(Rect2(pad, y, inner_w, seg_h), color)
		# Subtle highlight stripe on top of lit segments
		if lit:
			draw_rect(Rect2(pad + 1, y + 1, inner_w - 2, 1.5),
				color.lightened(0.35))
