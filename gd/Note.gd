extends Area2D

const NOTE_TEXTURE = preload("res://pic/note_base.png")
const HOLD_BODY_TEXTURE = preload("res://pic/hold_body.png")
const ARROW_SHADER = preload("res://tscn/ProceduralArrow.gdshader")
static var BASE_HOLD_MATERIAL: ShaderMaterial = null
var arrow_material: ShaderMaterial
var target_time: float = 0.0
var tail_time: float = 0.0
var speed: float = 2000.0
var audio_player: AudioStreamPlayer
var type: String = "NORMAL"

var current_time_diff: float = 999.0
var hit_width: float = 0.0
var is_head_hit: bool = false
var is_tail_hit: bool = false
var is_holding: bool = false
var is_missed: bool = false
var is_early_missed: bool = false
var miss_fade_timer: float = 0.0
var early_miss_start_y: float = 0.0

var trigger_threshold_length: float = 1810.0
var spawn_distance: float = 1200.0
var body_rect: ColorRect
var is_side: bool = false
var opposite_screen_distance: float = 1810.0

var visual: NinePatchRect

func _ready():
	add_to_group("notes")
	speed = 1800.0 * Global.note_speed_mult

func setup_visual(pixel_width: float, is_side_track: bool, note_type: String):
	type = note_type
	is_side = is_side_track
	spawn_distance = 850.0 if is_side_track else 940.0
	# 安全獲取節點（若叫 Visual 則抓取，若還是找不到印出警告）
	visual = get_node_or_null("Visual") as NinePatchRect
	if visual == null:
		push_error("Note.tscn 找不到名為 'Visual' 的 NinePatchRect 節點！請檢查節點名稱。")
		return

	visual.mouse_filter = Control.MOUSE_FILTER_IGNORE
	visual.texture = NOTE_TEXTURE

	spawn_distance = 850.0 if is_side_track else 940.0

	visual.size.x = pixel_width
	hit_width = pixel_width
	visual.position.x = -pixel_width / 2.0

	if type == "CHAIN":
		z_index = 2
		visual.size.y = 18.0
		visual.position.y = -9.0
		visual.self_modulate = Color(1.0, 0.234, 0.223, 1.0)

	elif type == "NORMAL":
		z_index = 1
		visual.size.y = 20.0
		visual.position.y = -10.0
		visual.self_modulate = Color(0.681, 0.918, 1.0, 1.0)

	elif type == "HOLD":
		z_index = 0
		visual.size.y = 20.0
		visual.position.y = -10.0
		visual.self_modulate = Color(1.0, 0.8, 0.2, 1.0)
	
		if body_rect == null:
			body_rect = ColorRect.new()
			body_rect.show_behind_parent = true
			body_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
			
			if BASE_HOLD_MATERIAL == null:
				BASE_HOLD_MATERIAL = ShaderMaterial.new()
				BASE_HOLD_MATERIAL.shader = ARROW_SHADER
			
			# ★ 使用 duplicate() 複製已編譯的材質管線，參數各自獨立且不觸發 GPU 編譯阻塞
			arrow_material = BASE_HOLD_MATERIAL.duplicate()
			body_rect.material = arrow_material
			add_child(body_rect)
		
		body_rect.size.x = pixel_width - 10.0
		body_rect.position.x = -(pixel_width - 10.0) / 2.0
		body_rect.color = Color(1.0, 1.0, 1.0, 1.0)
		
			
func _process(delta):
	if audio_player == null or not audio_player.playing:
		return
	if (is_head_hit and type != "HOLD") or is_tail_hit:
		return

	# ==========================================
	# ★ 絕對時間核心：直接讀取主場景經過平滑處理的遊戲時間
	# ==========================================
	var main_scene = get_tree().current_scene
	var current_master_time = main_scene.game_time

	# 用這個統一的時間來計算時間差
	current_time_diff = target_time - current_master_time

	# 處理 HOLD 漏接並斷 Combo
	if current_time_diff < -0.158 and not is_head_hit and not is_missed:
		if type == "NORMAL" or type == "CHAIN" or type == "HOLD":
			is_missed = true
			if main_scene.has_method("reset_combo_from_miss"):
				main_scene.reset_combo_from_miss()
				if type == "HOLD":
					main_scene.reset_combo_from_miss()


	# ==========================================
	# 修正後的座標與長條維持邏輯
	# ==========================================
	var head_y = 0.0

	if is_holding and type == "HOLD":
		head_y = 0.0
		modulate.a = 1.0
	elif is_early_missed:
		# ★ Early Miss 減速淡出流程：從點擊當下的位置下滑 150px 並淡出
		miss_fade_timer += delta
		var fade_duration = 0.25
		var progress = clamp(miss_fade_timer / fade_duration, 0.0, 1.0)
		var max_drop_distance = 150.0
		var ease_out = 1.0 - pow(1.0 - progress, 3.0)
		head_y = early_miss_start_y + ease_out * max_drop_distance

		modulate.a = 1.0 - progress
		if progress >= 1.0:
			queue_free()
			return
	elif is_head_hit and type == "HOLD":
		head_y = -(current_time_diff * speed)
		modulate.a = 1.0
	elif current_time_diff >= 0:
		head_y = -(current_time_diff * speed)
		modulate.a = 1.0
	else:
		# 未擊中的 Late Miss 減速淡出流程
		var past_time = -current_time_diff
		var fade_duration = 0.25
		var progress = clamp(past_time / fade_duration, 0.0, 1.0)
		var max_drop_distance = 150.0
		var ease_out = 1.0 - pow(1.0 - progress, 3.0)
		head_y = ease_out * max_drop_distance

		modulate.a = 1.0 - progress
		if progress >= 1.0:
			queue_free()
			return

	position.y = head_y

	# ★ Early Miss 時保留音符頭部一起淡出（若想隱藏頭部則維持原本的 or is_head_hit）
	if head_y < -spawn_distance or (is_head_hit and not is_early_missed):
		$Visual.visible = false
	else:
		$Visual.visible = true

	# 處理 HOLD 長條的身體繪製
	if type == "HOLD" and body_rect != null:
		var tail_diff = tail_time - current_master_time
		var tail_y = -(tail_diff * speed)
		
		# 計算整條 HOLD 的總像素長度
		var total_hold_length = (tail_time - target_time) * speed
		
		# ★ 關鍵判斷：若為側軌且總長度大於 850px，放寬視覺截斷距離至對側螢幕邊緣 (1810px)
		var is_extended_side_hold = is_side and (total_hold_length > trigger_threshold_length)
		var current_clip_dist = opposite_screen_distance if is_extended_side_hold else spawn_distance
		
		var vis_tail_y = max(tail_y, -current_clip_dist)
		
		var effective_head_y = max(head_y, 0.0) if (is_head_hit and not is_early_missed) else head_y
		var vis_tail_local = vis_tail_y - effective_head_y
		
		if tail_diff >= 0.0:
			body_rect.visible = true
			var current_height = abs(vis_tail_local)
			body_rect.size.y = current_height
			body_rect.position.y = -current_height
			
			if arrow_material:
				arrow_material.set_shader_parameter("rect_size", body_rect.size)
				arrow_material.set_shader_parameter("is_holding_active", 1.0 if is_holding else 0.0)
				arrow_material.set_shader_parameter("is_missed", 1.0 if is_missed else 0.0)
				
				# ★ 傳入漸淡參數給 Shader，讓超過 850px（螢幕中心）的後半段產生空間漸淡
				if is_extended_side_hold:
					# 計算目前可見長條的「底部」距離判定線多遠
					var bottom_dist_from_judge = abs(effective_head_y)
					arrow_material.set_shader_parameter("fade_start_dist", spawn_distance) # 從 850px 開始淡出
					arrow_material.set_shader_parameter("fade_end_dist", opposite_screen_distance) # 到 1810px 完全透明
					arrow_material.set_shader_parameter("current_bottom_dist", bottom_dist_from_judge)
				else:
					# 短 Hold 不啟用遠端空間漸淡
					arrow_material.set_shader_parameter("fade_start_dist", 99999.0)
					arrow_material.set_shader_parameter("fade_end_dist", 99999.0)
					arrow_material.set_shader_parameter("current_bottom_dist", 0.0)
			
			# 頭部剛進入視野時的整體淡入（以實際截斷距離 current_clip_dist 為基準）
			var emerged_length = head_y + spawn_distance
			var spawn_fade = clamp(emerged_length / 400.0, 0.0, 1.0)
			body_rect.color = Color(1.0, 1.0, 1.0, spawn_fade)
		else:
			body_rect.visible = false

	var end_time = tail_time if type == "HOLD" else target_time
	if current_master_time > end_time + 0.5:
		queue_free()

func hit_head():
	if is_head_hit: return
	is_head_hit = true

	if type == "HOLD":
		is_holding = true
		$Visual.visible = false
		
		# ★ 向主場景請求啟動池化長條粒子
		var main_scene = get_tree().current_scene
		if main_scene.has_method("start_hold_effect"):
			main_scene.start_hold_effect(self)
	else:
		queue_free()

func hit_tail():
	if is_tail_hit: return
	is_tail_hit = true
	is_holding = false
	
	# ★ 通知主場景停止發射
	var main_scene = get_tree().current_scene
	if main_scene.has_method("stop_hold_effect"):
		main_scene.stop_hold_effect(self)
		
	# 不用等待，直接銷毀實體
	queue_free()

func break_hold():
	if not is_holding: return
	is_holding = false
	is_missed = true

	# ★ 斷押：通知主場景停止發射
	var main_scene = get_tree().current_scene
	if main_scene.has_method("stop_hold_effect"):
		main_scene.stop_hold_effect(self)
		
	if main_scene.has_method("reset_combo_from_miss"):
		main_scene.reset_combo_from_miss()

	if body_rect != null:
		body_rect.color = Color(0.4, 0.4, 0.4, 1)

func miss_head():
	if is_head_hit: return
	is_head_hit = true
	is_holding = false
	is_missed = true
	is_early_missed = true
	miss_fade_timer = 0.0
	early_miss_start_y = position.y
	
# ★ 確保音符中途因任何原因被 queue_free 時（例如 Miss 掉落或超時）也能安全關閉粒子
func _exit_tree():
	var main_scene = get_tree().current_scene
	if main_scene and main_scene.has_method("stop_hold_effect"):
		main_scene.stop_hold_effect(self)
