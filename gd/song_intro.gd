extends CanvasLayer

signal intro_finished
@onready var bg_box: Control = $BgBox
@onready var center_box: VBoxContainer = $CenterBox
@onready var diff_label: Label = $CenterBox/DiffLabel
@onready var title_label: Label = $CenterBox/TitleLabel
@onready var artist_label: Label = $CenterBox/ArtistLabel
@onready var charter_label: Label = $CenterBox/CharterLabel

func play_intro(song_data: Dictionary, chart_path: String, diff_index: int, background_node: CanvasItem, target_brightness: float) -> void:
	# 初始化文字透明度
	center_box.modulate.a = 0.0
	
	# 初始化背景框：將縮放中心點設在正中央，並把 X 軸縮放設為 0
	bg_box.pivot_offset = bg_box.size / 2.0
	bg_box.scale = Vector2(0.0, 1.0)
	bg_box.modulate.a = 0.0

	# --- 1. 設定文字與難度顏色 ---
	var diffs = song_data.get("difficulty", [])
	var diff_raw = ""
	if diffs.size() > 0:
		var idx = clampi(diff_index, 0, diffs.size() - 1)
		diff_raw = str(diffs[idx])
	else:
		diff_raw = chart_path.get_file().get_basename()

	diff_label.text = diff_raw
	var target_color = _get_diff_color(diff_raw)
	if diff_label.label_settings:
		diff_label.label_settings = diff_label.label_settings.duplicate()
		diff_label.label_settings.font_color = target_color
	else:
		diff_label.add_theme_color_override("font_color", target_color)

	title_label.text = song_data.get("title", "Unknown Title")
	artist_label.text = song_data.get("artist", "Unknown")

	var charter_name = str(song_data.get("charter", ""))
	if charter_name != "" and charter_name != "Unknown":
		charter_label.visible = true
		charter_label.text = "\nCharter: " + charter_name
	else:
		charter_label.visible = false

	# --- 2. 進場與退場動畫 ---
	var tween = create_tween()
	
	# 進場階段：背景框從中間向左右橫向展開（使用 TRANS_EXPO 或 TRANS_QUART 會有很俐落的音遊速度感）
	tween.tween_property(bg_box, "scale:x", 1.0, 0.35).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(bg_box, "modulate:a", 1.0, 0.25)
	
	# 文字稍微延遲一點或同步淡入
	tween.parallel().tween_property(center_box, "modulate:a", 1.0, 0.35).set_delay(0.1).set_trans(Tween.TRANS_SINE)
	
	# 停留展示
	tween.tween_interval(1.5)
	
	# 退場階段：文字淡出，背景框橫向收合（或一起淡出）
	tween.tween_property(center_box, "modulate:a", 0.0, 0.3).set_trans(Tween.TRANS_SINE)
	tween.parallel().tween_property(bg_box, "scale:x", 0.0, 0.35).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_IN)
	tween.parallel().tween_property(bg_box, "modulate:a", 0.0, 0.35)
	
	if background_node:
		tween.parallel().tween_property(
			background_node,
			"modulate",
			Color(target_brightness, target_brightness, target_brightness, 1.0),
			0.35
		)
		
	tween.tween_callback(func():
		intro_finished.emit()
		queue_free()
	)

func _get_diff_color(diff_raw: String) -> Color:
	var upper_diff = diff_raw.to_upper()
	if "NORMAL" in upper_diff: return Color(0, 0.55, 0.65)
	elif "HARD" in upper_diff: return Color(0.95, 0.2, 0.25)
	elif "MEGA" in upper_diff: return Color(0.6, 0.2, 0.8)
	elif "GIGA" in upper_diff: return Color(0.4, 0.4, 0.4)
	elif "CASUAL" in upper_diff: return Color(0, 0.8, 0.5)
	elif "TERA" in upper_diff: return Color(0, 0, 0)
	return Color(0.5, 0.5, 0.5)
