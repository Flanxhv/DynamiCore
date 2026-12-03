extends Node2D
@export var note_scene: PackedScene
@export var bg_brightness: float = 0.4 # 預設亮度 40% (避免背景太亮妨礙看譜)

var is_intro_playing: bool = true

var current_note_idx: int = 0
var spawn_lead_time: float = 2.0 
var game_time: float = 0.0 
var current_combo: int = 0
var active_touches: Dictionary = {}
var max_combo: int = 0
var speed: float = 1500
var has_touch_screen: bool = false
var is_ap_animating: bool = false
var total_expected_judgments: int = 0
var blur_effect_material: ShaderMaterial = null
var warning_events: Array[Dictionary] = []
var current_warning_idx: int = 0

@onready var offset_label = $HUD/PauseMenu/OffsetLabel
@onready var offset_minus_btn = $HUD/PauseMenu/OffsetMinusButton
@onready var offset_plus_btn = $HUD/PauseMenu/OffsetPlusButton
@onready var ap_particles = $HUD/AP_Overlay/AP_Center/AP_Particles
@onready var song_label = $HUD/SongLabel
@onready var progress_bar = $HUD/SongProgressBar
@onready var background = $Background
@onready var downrect = $DownRect
@onready var result_screen = $ResultScreen
@onready var combo_label = $HUD/ComboLabel
@onready var audio_player = $AudioStreamPlayer

@onready var track_bottom = $BottomTrack
@onready var track_left = $LeftTrack
@onready var track_right = $RightTrack
@onready var judgement_label = $HUD/JudgmentLabel
@onready var stats_label = $HUD/StatsLabel

@onready var pause_button = $HUD/PauseButton
@onready var pause_menu = $HUD/PauseMenu
@onready var restart_button = $HUD/PauseMenu/RestartButton
@onready var quit_button = $HUD/PauseMenu/QuitButton

@onready var ap_overlay = $HUD/AP_Overlay
@onready var ap_dim_bg = $HUD/AP_Overlay/DimBackground
@onready var ap_center = $HUD/AP_Overlay/AP_Center
@onready var ap_top_line = $HUD/AP_Overlay/AP_Center/TopLine
@onready var ap_bottom_line = $HUD/AP_Overlay/AP_Center/BottomLine
@onready var ap_label = $HUD/AP_Overlay/AP_Center/AP_Label

const HIT_PARTICLES_SCENE = preload("res://tscn/HitParticles.tscn")
const SONG_INTRO_SCENE = preload("res://tscn/SongIntro.tscn")
const PARTICLE_POOL_SIZE: int = 16
var particle_pools: Dictionary = {
	"BottomTrack": [],
	"LeftTrack": [],
	"RightTrack": []
}
var particle_pool_indices: Dictionary = {
	"BottomTrack": 0,
	"LeftTrack": 0,
	"RightTrack": 0
}

const HOLD_PARTICLES_SCENE = preload("res://tscn/HoldParticles.tscn")
const HOLD_POOL_SIZE_PER_TRACK: int = 8 # 每軌同時間能發射長條粒子的上限（一般 4 根綽綽有餘）

var hold_particle_pools: Dictionary = {
	"BottomTrack": [],
	"LeftTrack": [],
	"RightTrack": []
}

const HIT_BEAM_POOL_SIZE: int = 64 # 每軌上限（三軌共 192 個，可依需求再調高）
var hit_beam_pools: Dictionary = {
	"BottomTrack": [],
	"LeftTrack": [],
	"RightTrack": []
}
var hit_beam_pool_indices: Dictionary = {
	"BottomTrack": 0,
	"LeftTrack": 0,
	"RightTrack": 0
}
var cached_beam_gradients: Dictionary = {}
# 追蹤音符與粒子的對應關係 { note_instance_id: particle_node }
var active_hold_particles: Dictionary = {}

var is_game_ended: bool = false
var judge_stats = {"PERFECT": 0, "GOOD": 0, "MISS": 0}
var timing_stats = {"EARLY": 0, "LATE": 0}
var tween_combo: Tween
var tween_judge: Tween

class NoteData:
	var id: int
	var type: String     # NORMAL, CHAIN, HOLD
	var time: float
	var real_time: float
	var position: float
	var width: float
	var sub_id: int
	var side: String
	var tail_real_time: float = 0.0

# 存放所有音符的陣列
var all_notes: Array[NoteData] = []
var left_region: String = "PAD"
var right_region: String = "PAD"

# 用來存放接水果盤的實體節點
var left_paddle: Panel  
var right_paddle: Panel 
var auto_mixer_target_x: Dictionary = {"left": -999.0, "right": -999.0}
var auto_mixer_locked_id: Dictionary = {"left": 0, "right": 0} # 記錄鎖定的音符 instance_id
var bar_per_min: float = 0.0
var time_offset: float = 0.0

func _ready():
	# 1. 確保有拿到歌曲資料 (防呆機制)
	speed = 1800.0 * Global.note_speed_mult
	var max_track_dist = 940.0
	spawn_lead_time = (max_track_dist / speed) + 0.5
	if Global.current_song_data.is_empty():
		Toast.show_toast("The data of the song is broken.")
		get_tree().change_scene_to_file("uid://nfkrp5p1relk")
		return
	
	var song_id = Global.current_song_data.get("id", Global.current_song_data.get("title", "unknown_song"))
	Global.current_song_data["song_offset"] = Global.get_song_offset(song_id)

	if offset_minus_btn and offset_plus_btn:
		offset_minus_btn.pressed.connect(_on_offset_minus_pressed)
		offset_plus_btn.pressed.connect(_on_offset_plus_pressed)
		_update_offset_label()

	background.modulate = Color(1.0, 1.0, 1.0, 1.0)
	if Global.current_song_data.has("cover_path"):
		background.texture = load_external_image(Global.current_song_data["cover_path"])
		background.size = get_viewport_rect().size
		background.position = Vector2(0, 0)
	_set_gameplay_ui_visible(false)
	var chart_path = Global.current_chart_path
	var audio_path = Global.current_song_data["audio_path"]
	song_label.text = Global.current_song_data["title"]

	var audio_stream = load_external_audio(audio_path)
	if audio_stream:
		audio_player.stream = audio_stream
	else:
		Toast.show_toast("Cannot found the music file："+audio_path)
		
	parse_dynamix_xml(chart_path)
	if left_region == "MIXER":
		left_paddle = Panel.new()
		left_paddle.size = Vector2(195, 45)
		left_paddle.mouse_filter = Control.MOUSE_FILTER_IGNORE
		
		var style = StyleBoxFlat.new()
		style.bg_color = Color.BLACK
		style.border_color = Color.WHITE
		style.set_border_width_all(5)
		left_paddle.add_theme_stylebox_override("panel", style)
		
		if Global.mirror_mode:
			track_right.add_child(left_paddle)
			left_paddle.position = Vector2(-159, -22.5)
		else:
			track_left.add_child(left_paddle)
			left_paddle.position = Vector2(-36, -22.5)  # 左軌道的專屬位置

	if right_region == "MIXER":
		right_paddle = Panel.new()
		right_paddle.size = Vector2(195, 45)
		right_paddle.mouse_filter = Control.MOUSE_FILTER_IGNORE
		
		var style = StyleBoxFlat.new()
		style.bg_color = Color.BLACK
		style.border_color = Color.WHITE
		style.set_border_width_all(5)
		right_paddle.add_theme_stylebox_override("panel", style)
		
		# ★ 同理，判斷它最終去了哪裡
		if Global.mirror_mode:
			track_left.add_child(right_paddle)
			right_paddle.position = Vector2(-36, -22.5)  # 左軌道的專屬位置
		else:
			track_right.add_child(right_paddle)
			right_paddle.position = Vector2(-159, -22.5) # 右軌道的專屬位置
	await get_tree().create_timer(0.75).timeout
	var btn_style = StyleBoxFlat.new()
	btn_style.bg_color = Color(0, 0, 0, 0.8)       # 80% 不透明的黑底
	btn_style.border_color = Color(1, 1, 1, 1)     # 純白外框
	btn_style.set_border_width_all(4)              # 外框粗細 4px
	btn_style.set_corner_radius_all(8)             # 圓角 8px
	
	# 將這個樣式強制套用到「重新開始」和「退出」按鈕的所有狀態
	var target_buttons = [restart_button, quit_button]
	
	for btn in target_buttons:
		if btn != null:
			btn.add_theme_stylebox_override("normal", btn_style)
			btn.add_theme_stylebox_override("hover", btn_style)
			btn.add_theme_stylebox_override("pressed", btn_style)
			btn.add_theme_stylebox_override("focus", btn_style)
			
			# 順便強制把字體改成白色，確保黑底上絕對看得清楚
			btn.add_theme_color_override("font_color", Color.WHITE)
			btn.add_theme_color_override("font_hover_color", Color.WHITE)
			btn.add_theme_color_override("font_pressed_color", Color.GRAY) # 按下時字體稍微變暗
	# ==========================================
	if audio_player.stream:
		progress_bar.max_value = audio_player.stream.get_length()
	
	pause_button.pressed.connect(_on_pause_button_pressed)
	restart_button.pressed.connect(_on_restart_button_pressed) #
	quit_button.pressed.connect(_on_quit_button_pressed)
	audio_player.finished.connect(_on_audio_finished)
	_init_blur_material()
	_init_particle_pools()
	_init_hit_beam_pools()
	_init_hold_particle_pools()
	_prewarm_shaders()
	_play_song_intro()

func _prewarm_shaders():
	var dummy = ColorRect.new()
	dummy.material = blur_effect_material
	dummy.modulate.a = 0.001
	dummy.size = Vector2(1, 1)
	add_child(dummy)
	get_tree().process_frame.connect(func(): 
		if is_instance_valid(dummy):
			dummy.queue_free()
	, CONNECT_ONE_SHOT)
	
func _init_particle_pools():
	var tracks = {
		"BottomTrack": track_bottom,
		"LeftTrack": track_left,
		"RightTrack": track_right
	}
	
	for track_name in tracks.keys():
		var target_track = tracks[track_name]
		if target_track == null: continue
		
		for i in range(PARTICLE_POOL_SIZE):
			var p = HIT_PARTICLES_SCENE.instantiate()
			p.emitting = false
			# 預設隱藏並設為一次性發射，避免初始畫面干擾
			p.one_shot = true
			target_track.add_child(p)
			particle_pools[track_name].append(p)

func _init_hold_particle_pools():
	var tracks = {
		"BottomTrack": track_bottom,
		"LeftTrack": track_left,
		"RightTrack": track_right
	}
	
	for track_name in tracks.keys():
		var target_track = tracks[track_name]
		if target_track == null: continue
		
		for i in range(HOLD_POOL_SIZE_PER_TRACK):
			var p = HOLD_PARTICLES_SCENE.instantiate()
			p.emitting = false
			p.one_shot = false # HOLD 是持續噴射，所以不是 one_shot
			p.visible = false
			target_track.add_child(p)
			hold_particle_pools[track_name].append(p)

func _init_hit_beam_pools():
	var effect_style = Global.get("hit_effect_style")
	if effect_style == null:
		effect_style = 1
		
	var tracks = {
		"BottomTrack": track_bottom,
		"LeftTrack": track_left,
		"RightTrack": track_right
	}
	
	for track_name in tracks.keys():
		var target_track = tracks[track_name]
		if target_track == null:
			continue
			
		for i in range(HIT_BEAM_POOL_SIZE):
			var effect: Control
			if !effect_style:
				effect = TextureRect.new()
			else:
				effect = ColorRect.new()
				effect.material = blur_effect_material
				
			effect.mouse_filter = Control.MOUSE_FILTER_IGNORE
			effect.z_index = 5 # 保持光柱顯示在音符與判定線上方
			effect.visible = false
			target_track.add_child(effect)
			hit_beam_pools[track_name].append(effect)

func _get_cached_gradient_texture(hit_color: Color) -> GradientTexture2D:
	var key = hit_color.to_html()
	if not cached_beam_gradients.has(key):
		var grad_tex = GradientTexture2D.new()
		grad_tex.fill_from = Vector2(0, 1)
		grad_tex.fill_to = Vector2(0, 0)
		
		var grad = Gradient.new()
		grad.set_color(0, hit_color)
		grad.set_color(1, Color(hit_color.r, hit_color.g, hit_color.b, 0.0))
		grad_tex.gradient = grad
		cached_beam_gradients[key] = grad_tex
		
	return cached_beam_gradients[key]
	
func start_hold_effect(note: Node2D):
	if not Global.particle_effect_style:
		return
	var track = note.get_parent()
	if track == null or not hold_particle_pools.has(track.name):
		return
		
	var n_id = note.get_instance_id()
	# 如果這個音符已經在發射中，不重複租借
	if active_hold_particles.has(n_id):
		return
		
	var pool: Array = hold_particle_pools[track.name]
	var available_particle: CPUParticles2D = null
	
	# 尋找當前未被使用的粒子節點
	for p in pool:
		if not p.emitting and not p.visible:
			available_particle = p
			break
			
	if available_particle == null:
		return # 池子已滿（防呆）
		
	# 設定粒子發射位置與範圍 (鎖定在判定線上)
	# amount 已固定在 HoldParticles.tscn，執行期不可改（會重新分配緩衝區造成卡頓）
	available_particle.position = Vector2(note.position.x, 0.0)
	available_particle.emission_rect_extents = Vector2(note.hit_width / 2.0, 4.0)
	
	available_particle.visible = true
	available_particle.restart()
	available_particle.emitting = true
	
	# 登記佔用
	active_hold_particles[n_id] = available_particle

# 停止 HOLD 特效（歸還粒子節點）
func stop_hold_effect(note: Node2D):
	var n_id = note.get_instance_id()
	if not active_hold_particles.has(n_id):
		return
		
	var p: CPUParticles2D = active_hold_particles[n_id]
	active_hold_particles.erase(n_id)
	
	# 停止發射
	p.emitting = false
	
	# 等待當前已噴出在空中的粒子自然消失後隱藏備用
	var timer = get_tree().create_timer(p.lifetime)
	timer.timeout.connect(func():
		
		if is_instance_valid(p) and not p.emitting:
			p.visible = false
	)
	
func _play_pooled_particle(track_node: Node2D, note_x: float, width: float, color: Color):
	if not Global.particle_effect_style:
		return
	
	var track_name = track_node.name
	if not particle_pools.has(track_name):
		return
		
	var pool: Array = particle_pools[track_name]
	if pool.is_empty():
		return
		
	# 取出當前游標指向的粒子節點
	var idx = particle_pool_indices[track_name]
	var p = pool[idx]
	particle_pool_indices[track_name] = (idx + 1) % pool.size()
	
	# 更新位置與外觀，重新觸發發射
	p.position = Vector2(note_x, 0.0)
	p.setup(width, color)
	p.restart()
	p.emitting = true
	
func _on_audio_finished():
	if is_ap_animating:
		# 如果正在播 AP 動畫，這裡什麼都不做 (Return)
		# 結算畫面會交給 AP 動畫播完後自己去呼叫
		return 
	else:
		# 如果沒有 AP 動畫 (例如一般通關或斷 Combo)，直接進結算
		_show_result_screen()
		
func _prepare_track_warnings():
	warning_events.clear()
	current_warning_idx = 0
	
	# 設定初始值為極小值，確保該軌道的第一顆音符一定會觸發提示
	var last_time_left: float = -999.0
	var last_time_right: float = -999.0
	
	for n in all_notes:
		if n.side == "left":
			# 條件：距離上一個左側音符大於 5 秒
			if n.real_time - last_time_left > 4.5:
				warning_events.append({"time": n.real_time - 1.7, "side": "left"})
			last_time_left = n.real_time
			
		elif n.side == "right":
			# 條件：距離上一個右側音符大於 5 秒
			if n.real_time - last_time_right > 4.5:
				warning_events.append({"time": n.real_time - 1.7, "side": "right"})
			last_time_right = n.real_time

	# 依照觸發時間排序，確保 _process 依序讀取
	warning_events.sort_custom(func(a, b): return a["time"] < b["time"])
#xml file
func parse_dynamix_xml(file_path: String):
	var parser = XMLParser.new()
	if parser.open(file_path) != OK:
		Toast.show_toast("Illegal chart file.")
		return

	var current_side = "bottom"
	var current_note: NoteData = null
	var current_element = ""
	
	# 我們先用一個暫存陣列把所有東西(包含SUB)存起來
	var temp_all_notes: Array[NoteData] = []

	while parser.read() == OK:
		var node_type = parser.get_node_type()
		var node_name = "" # 先預設為空字串
		
		# ★ 核心修正：只有在它是「標籤開頭」或「標籤結尾」時，才可以去問名字！
		if node_type == XMLParser.NODE_ELEMENT or node_type == XMLParser.NODE_ELEMENT_END:
			node_name = parser.get_node_name()

		if node_type == XMLParser.NODE_ELEMENT:
			current_element = node_name
			if node_name == "m_notesLeft":
				current_side = "left"
			elif node_name == "m_notesRight":
				current_side = "right"
			elif node_name == "CMapNoteAsset":
				current_note = NoteData.new()
				current_note.side = current_side

		elif node_type == XMLParser.NODE_TEXT:
			var text = parser.get_node_data().strip_edges()
			if text == "": continue

			if current_element == "m_barPerMin":
				bar_per_min = text.to_float()
			elif current_element == "m_timeOffset":
				time_offset = text.to_float()
			elif current_element == "m_leftRegion":
				left_region = text
			elif current_element == "m_rightRegion":
				right_region = text
			elif current_note != null:
				match current_element:
					"m_id": current_note.id = text.to_int()
					"m_type": current_note.type = text
					"m_time": current_note.time = text.to_float()
					"m_position": current_note.position = text.to_float()
					"m_width": current_note.width = text.to_float()
					"m_subId": current_note.sub_id = text.to_int()

		elif node_type == XMLParser.NODE_ELEMENT_END:
			if node_name == "CMapNoteAsset" and current_note != null:
				temp_all_notes.append(current_note)
				current_note = null 
			elif node_name == "m_notesLeft" or node_name == "m_notesRight":
				current_side = "bottom"

	# ==========================================
	# ★ MIRROR 模式：左右交換與底部鏡像翻轉
	# ==========================================
	if Global.mirror_mode:
		for n in temp_all_notes:
			# 1. 左右軌道音符對調
			if n.side == "left":
				n.side = "right"
			elif n.side == "right":
				n.side = "left"
			# 2. 底部軌道左右翻轉 (假設 Dynamix 預設底部軌道寬度是 5，即 0~5)
			elif n.side == "bottom":
				n.position = 5.0 - n.position - n.width
	# ==========================================

	# === 核心修正邏輯開始 ===
	# === 核心修正邏輯開始 ===
	var sec_per_bar = 60.0 / bar_per_min if bar_per_min > 0 else 0
	var id_dict = {}
	
	var current_song_offset = Global.current_song_data.get("song_offset", 0.0)
	
	# 步驟 1：計算所有音符的真實時間，並存入字典方便搜尋
	for n in temp_all_notes:
		# 【修正錯位】將 + time_offset 改為 - time_offset
		# ★ 新增：將 current_song_offset 加上去
		n.real_time = (n.time * sec_per_bar) - time_offset + Global.device_offset + current_song_offset
		
		# ★ 修正：將 ID 加上軌道標籤 (side)，避免左中右三條軌道的 ID 互相覆蓋！
		var unique_id = str(n.side) + "_" + str(n.id)
		id_dict[unique_id] = n
		
	# 步驟 2：過濾掉 SUB，並把 SUB 的時間綁定給它的 HOLD 老大
	for n in temp_all_notes:
		if n.type == "SUB":
			continue
			
		if n.type == "HOLD":
			# ★ 修正：尋找尾巴時，一樣要加上自己所在的軌道標籤
			var target_sub_key = str(n.side) + "_" + str(n.sub_id)
			
			if id_dict.has(target_sub_key):
				n.tail_real_time = id_dict[target_sub_key].real_time
			else:
				n.tail_real_time = n.real_time + 0.5 # 防呆機制
			if n.tail_real_time - n.real_time < 0.02:
				# 強制把它拉長到 0.02 秒。
				# 這樣在 speed = 2000 的情況下，它的身體至少會有 40 像素的長度，足以被玩家看見！
				n.tail_real_time = n.real_time + 0.04
		all_notes.append(n)

	# 依照發生時間重新排序
	all_notes.sort_custom(func(a, b): return a.real_time < b.real_time)
	total_expected_judgments = 0
	for n in all_notes:
		if n.type == "HOLD":
			total_expected_judgments += 2
		else:
			total_expected_judgments += 1
	print("===== 修正版譜面讀取完成 =====")
	print("原始載入數: ", temp_all_notes.size(), " | 過濾掉 SUB 後的實際音符數: ", all_notes.size())
	print("BPM (BarPerMin): ", bar_per_min, " | Offset: ", time_offset)
	print("總共載入音符數: ", all_notes.size())
	
	##側邊閃爍預警事件
	_prepare_track_warnings()
	
func _process(delta):
	if not audio_player.playing:
		return
	# 正常情況下，用每一幀的平滑時間(delta)來推進
	game_time += delta 
	
	# 獲取音訊真實時間
	var actual_audio_time = audio_player.get_playback_position() + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency() 
	if progress_bar:
		progress_bar.value = actual_audio_time
	
	# 平滑追蹤：小誤差緩慢收斂（不會讓音符瞬間跳動），差太多（如暫停回來）才直接重設
	var time_err = actual_audio_time - game_time
	if abs(time_err) > 0.1:
		game_time = actual_audio_time
	else:
		game_time += time_err * clampf(delta * 5.0, 0.0, 1.0)
	
	var current_time = game_time
	
	# 預警事件判斷
	while current_warning_idx < warning_events.size():
		var w = warning_events[current_warning_idx]
		if current_time >= w["time"]:
			_play_track_warning(w["side"])
			current_warning_idx += 1
		else:
			break
	# ★ 每一幀都要掃描 CHAIN 和 HOLD 的狀態
	check_chain_notes()
	if Global.auto_play:
		_update_auto_mixer_movement(delta)
	# ==========================================
	# ★ AUTO 模式：由電腦攔截所有點擊時間 (不處理滑塊移動)
	# ==========================================
	if Global.auto_play:
		var active_notes = get_tree().get_nodes_in_group("notes")
		for note in active_notes:
			# 1. 處理所有未點擊的音符頭部 (NORMAL, CHAIN, HOLD)
			if not note.is_head_hit:
				if note.current_time_diff <= 0.01:
					spawn_hit_effect(note, Color(1.0, 1.0, 1.0, 0.8))
					note.hit_head()
					current_combo += 1
					_show_feedback("PERFECT")
			
			# 2. 處理正在按壓的 HOLD 尾部
			elif note.type == "HOLD" and note.is_holding:
				var t_diff_tail = note.tail_time - current_time
				if t_diff_tail <= 0.0:
					spawn_hit_effect(note, Color(1.0, 1.0, 1.0, 0.8))
					note.hit_tail()
					current_combo += 1
					_show_feedback("PERFECT")
	else:
		# 非 AUTO 模式下，才去移動盤子位置
		if left_paddle != null or right_paddle != null:
			var screen_width = get_viewport_rect().size.x
			
			for touch_pos in active_touches.values():
				# ==========================================
				# 1. 處理螢幕「左半邊」的滑動 (對應實體的 track_left)
				# ==========================================
				if touch_pos.x < screen_width * 0.15: # 加大觸控判定區間，手感更好
					var local_pos = track_left.to_local(touch_pos)
					
					# 找出現在是哪個盤子掛在左軌道上 (解決 MIRROR 模式觸控錯亂的問題)
					var paddle_on_left = right_paddle if Global.mirror_mode else left_paddle
					
					if paddle_on_left != null:
						# ★ 左軌道精準數學極限：總長 750 像素
						paddle_on_left.position.x = clamp(local_pos.x - 97.5, -422.5, 327.5) #-402.5 347.5 750
						
				# ==========================================
				# 2. 處理螢幕「右半邊」的滑動 (對應實體的 track_right)
				# ==========================================
				elif touch_pos.x > screen_width * 0.85:
					var local_pos = track_right.to_local(touch_pos)
					
					# 找出現在是哪個盤子掛在右軌道上
					var paddle_on_right = left_paddle if Global.mirror_mode else right_paddle
					
					if paddle_on_right != null:
						# ★ 右軌道精準數學極限：總長 750 像素
						paddle_on_right.position.x = clamp(local_pos.x - 97.5, -522.5, 227.5) #-542.5 207.5 750
		check_hold_notes()
	
	# 持續檢查是否該生成下一個音符
	while current_note_idx < all_notes.size():
		var n = all_notes[current_note_idx]
		
		if current_time + spawn_lead_time >= n.real_time:
			if n.type == "NORMAL" or n.type == "CHAIN" or n.type == "HOLD": 
				spawn_note(n,current_time)
			current_note_idx += 1
		else:
			break 
	
func _play_track_warning(side: String):
	# 決定要掛在哪個軌道上
	var target_track = track_left if side == "left" else track_right
	
	# 動態建立一個警告用的長條光暈 (或者你也可以直接指定你場景裡原本就做好的發光節點)
	var warning_light = ColorRect.new()
	warning_light.color = Color(0.0, 0.0, 0.0, 0.0) # 預設透明紅色
	
	# 尺寸與定位 (需依據你遊戲內的軌道實際長寬微調)
	# ★ 修正：將長度設定在 X 軸 (750)，厚度設定在 Y 軸 (暫設為 20 像素)
	warning_light.size = Vector2(2000, 200) 

	warning_light.position = Vector2(-470.0, -10.0)

	target_track.add_child(warning_light)
	
	# 使用 Tween 製作連續閃爍 3 次的動畫
	var tween = create_tween()
	var blink_duration = 0.15
	
	for i in range(2):
		tween.tween_property(warning_light, "color:a", 0.6, blink_duration).set_ease(Tween.EASE_OUT)
		tween.tween_property(warning_light, "color:a", 0.0, blink_duration).set_ease(Tween.EASE_IN)
		
	# 動畫播完後自動刪除該節點，釋放記憶體
	tween.tween_callback(warning_light.queue_free)
var track_center_pos = 2.5 

func spawn_note(n, current_time):
	var new_note = note_scene.instantiate()
	new_note.target_time = n.real_time
	new_note.audio_player = audio_player
	new_note.tail_time = n.tail_real_time 
	
	var time_diff = n.real_time - current_time
	new_note.position.y = -(time_diff * speed)
	# 將 XML 的「左邊緣座標」轉換回「真正的中心點座標」
	var actual_center_pos = n.position + (n.width / 2.0)
	
	var side_up_offset = -70.0 
	
	if n.side == "bottom":
		new_note.position.x = (actual_center_pos - track_center_pos) * 300.0
		var pixel_w = max(n.width * 300.0 - 30.0, 20.0)
		track_bottom.add_child(new_note)
		new_note.setup_visual(pixel_w, false, n.type)
		
		
	elif n.side == "left":
		new_note.position.x = -(actual_center_pos - track_center_pos) * 150.0 - side_up_offset
		var pixel_w = max(n.width * 150.0 - 30.0, 20.0)
		track_left.add_child(new_note)
		new_note.setup_visual(pixel_w, true, n.type)
		
		
	elif n.side == "right":
		new_note.position.x = (actual_center_pos - track_center_pos) * 150.0 + side_up_offset
		var pixel_w = max(n.width * 150.0 - 30.0, 20.0)
		track_right.add_child(new_note)
		new_note.setup_visual(pixel_w, true, n.type)
		

func _unhandled_input(event):
	if Global.auto_play or is_intro_playing:
		return

	# 1. 處理真實的手指觸控
	if event is InputEventScreenTouch:
		has_touch_screen = true # ★ 只要摸過螢幕，就標記這台裝置有觸控功能
		if event.pressed:
			active_touches[event.index] = event.position
			try_hit_note(event.position) 
		else:
			active_touches.erase(event.index) 
			# ★ 終極防護：只要手放開，強制把可能卡住的假滑鼠也清掉
			active_touches.erase(-1)
			
	elif event is InputEventScreenDrag:
		active_touches[event.index] = event.position
		
	# 2. 處理滑鼠點擊 (加入過濾機制)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if has_touch_screen:
				return # 已經確認是觸控設備了，拒絕新增假滑鼠點擊
			var mouse_pos = get_global_mouse_position()
			active_touches[-1] = mouse_pos 
			try_hit_note(mouse_pos)
		else:
			# ★ 核心修正：放開滑鼠時，無條件清除 -1！不再被 has_touch_screen 阻擋！
			active_touches.erase(-1)
			
	elif event is InputEventMouseMotion:
		if has_touch_screen:
			return 
			
		if active_touches.has(-1):
			active_touches[-1] = get_global_mouse_position()
		
func try_hit_note(touch_pos: Vector2):
	var active_notes = get_tree().get_nodes_in_group("notes")
	
	var early_miss_window = 0.234  
	var late_good_window = -0.152  
	
	var best_time_diff = 999.0
	var has_tap_target = false # ★ 新增：用來標記是否已經鎖定了 NORMAL 或 HOLD
	var valid_notes_under_finger = [] 
	
	for note in active_notes:
		if note.is_head_hit or (note.type != "NORMAL" and note.type != "HOLD" and note.type != "CHAIN"):
			continue
			
		var t_diff = note.current_time_diff 
		
		if t_diff >= late_good_window and t_diff <= early_miss_window:
			var track = note.get_parent()
			var local_touch = track.to_local(touch_pos)
			
			var dist_x = abs(local_touch.x - note.position.x)
			var valid_x = (dist_x <= (note.hit_width / 2.0) + 60.0)
			
			if not valid_x:
				continue
				
			var valid_y = false
			if track.name == "BottomTrack":
				var abs_x = abs(local_touch.x)
				var max_up_reach = -700.0 
				if abs_x > 450.0:
					var drop_off = clamp((abs_x - 450.0) / 450.0, 0.0, 1.0)
					max_up_reach = lerp(-700.0, -350.0, drop_off)
				if local_touch.y >= max_up_reach and local_touch.y <= 200.0:
					valid_y = true
			else:
				if abs(local_touch.y) <= 200.0:
					valid_y = true
					
			if valid_y:
				valid_notes_under_finger.append(note)
				
				# ==========================================
				# ★ 優先級判定系統
				# ==========================================
				var is_tap_note = (note.type == "NORMAL" or note.type == "HOLD")
				
				if is_tap_note:
					if not has_tap_target:
						# 【防誤觸機制】
						# 如果系統已經暫時鎖定了一顆 CHAIN，且玩家點擊時間對 CHAIN 來說「極度完美」 (誤差 <= 0.059 秒)
						# 但這顆 NORMAL 其實還有點距離 (誤差 > 0.08 秒)
						# 那我們就放棄鎖定這顆 NORMAL，把這次點擊還給 CHAIN。
						if best_time_diff != 999.0 and abs(best_time_diff) <= 0.059 and abs(t_diff) > 0.08:
							continue 
							
						best_time_diff = t_diff
						has_tap_target = true
					elif abs(t_diff) < abs(best_time_diff):
						best_time_diff = t_diff
				else:
					# 如果是 CHAIN，只有在還沒鎖定 NORMAL 的情況下才能競爭最佳時間
					if not has_tap_target and abs(t_diff) < abs(best_time_diff):
						best_time_diff = t_diff
	
	if valid_notes_under_finger.is_empty():
		return
		
	# ... (後面的計算 ms_diff、hit_color、以及第二階段的判定邏輯都不用變，維持上一版的即可)
	
	# ==========================================
	var ms_diff = round(best_time_diff * 1000)
	var hit_color = Color(1.0, 1.0, 1.0, 0.8) # 預設 PERFECT 純白光
	
	if ms_diff > 152 and ms_diff <= 234:
		hit_color = Color(1.0, 0.2, 0.2, 0.8) # EARLY MISS：危險的紅光
	elif abs(ms_diff) > 59 and abs(ms_diff) <= 152:
		hit_color = Color(0.2, 1.0, 0.2, 0.8) # GOOD：清脆的綠光
	# ==========================================
		
	var normal_hit_count = 0
	
	# ★ 修正 2：在點擊結算階段，分流 CHAIN 與 NORMAL/HOLD 的邏輯
	for note in valid_notes_under_finger:
		if abs(note.current_time_diff - best_time_diff) <= 0.005:
			
			if note.type == "CHAIN":
				# 如果玩家點到的是 CHAIN，手動觸發它的判定
				# 確保只在 CHAIN 的合法區間 (<=0.059) 才產生擊中效果
				if note.current_time_diff <= 0.059 and note.current_time_diff > -0.158:
					var chain_color = Color(1.0, 1.0, 1.0, 0.8)
					if note.current_time_diff < -0.059:
						chain_color = Color(0.2, 1.0, 0.2, 0.8) # LATE GOOD
						
					spawn_hit_effect(note, chain_color)
					note.hit_head()
					current_combo += 1
					
					if note.current_time_diff >= -0.059:
						_show_feedback("PERFECT")
					else:
						_show_feedback("GOOD")
						timing_stats["LATE"] += 1
			else:
				# NORMAL / HOLD 判定
				if note.type == "HOLD" and ms_diff > 152 and ms_diff <= 234:
					# HOLD 頭太早點擊 (Early Miss)：直接銷毀整根 HOLD，頭尾共計 2 個 MISS
					spawn_hit_effect(note, hit_color)
					note.miss_head()
					normal_hit_count += 2
				else:
					spawn_hit_effect(note, hit_color)
					note.hit_head()
					normal_hit_count += 1
			
	# ★ 修正 3：只有當真的打到 NORMAL 或 HOLD 時，才觸發整體的判定狀態
	if normal_hit_count > 0:
		if ms_diff > 152 and ms_diff <= 234:
			current_combo = 0
			for i in range(normal_hit_count):
				_show_feedback("MISS")
			timing_stats["EARLY"] += normal_hit_count
		elif abs(ms_diff) <= 59:
			current_combo += normal_hit_count
			_show_feedback("PERFECT")
		elif abs(ms_diff) <= 152:
			current_combo += normal_hit_count
			_show_feedback("GOOD")
			if ms_diff > 0:
				timing_stats["EARLY"] += normal_hit_count
			else:
				timing_stats["LATE"] += normal_hit_count


func check_chain_notes():
	# (注意：這裡移除了原本 active_touches.is_empty() 就 return 的設定，因為盤子放著也能接！)
	var active_notes = get_tree().get_nodes_in_group("notes")
	
	for note in active_notes:
		if note.is_head_hit or note.type != "CHAIN":
			continue
			
		var t_diff = note.current_time_diff

		if t_diff <= 0.059 and t_diff > -0.158:
			var track = note.get_parent()
			var is_caught = false
			
			# ==========================================
			# ★ AUTO 模式攔截：自動在 PERFECT 時間接住 CHAIN
			# ==========================================
			if Global.auto_play:
				if t_diff <= 0.03:
					is_caught = true
					
			else:
				# 1. 判斷這顆音符所在的軌道，是不是 MIXER 模式？
				var is_mixer = false
				var current_paddle: Panel = null
				
				if track.name == "LeftTrack" and left_region == "MIXER":
					is_mixer = true
					current_paddle = left_paddle
				elif track.name == "RightTrack" and right_region == "MIXER":
					is_mixer = true
					current_paddle = right_paddle
					
				# ==========================================
				if is_mixer and current_paddle != null:
					# ★ MIXER 模式：檢查音符是否與盤子「重疊」
					var paddle_center_x = current_paddle.position.x + 97.5
					var dist_x = abs(paddle_center_x - note.position.x)
					
					if dist_x <= (note.hit_width / 2.0) + 97.5:
						is_caught = true
				# ==========================================
				else:
					# ★ PAD 模式：維持原本的「手指追蹤」邏輯
					if active_touches.is_empty():
						continue 
						
					for touch_pos in active_touches.values():
						var local_touch = track.to_local(touch_pos)
						var dist_x = abs(local_touch.x - note.position.x)
						
						if dist_x > (note.hit_width / 2.0) + 60.0:
							continue
							
						var valid_y = false
						if track.name == "BottomTrack":
							var abs_x = abs(local_touch.x)
							var max_up_reach = -580.0
							if abs_x > 450.0:
								var drop_off = clamp((abs_x - 450.0) / 450.0, 0.0, 1.0)
								max_up_reach = lerp(-580.0, -150.0, drop_off)
							if local_touch.y >= max_up_reach and local_touch.y <= 150.0:
								valid_y = true
						else:
							if abs(local_touch.y) <= 150.0:
								valid_y = true
								
						if valid_y:
							is_caught = true
							break 
			
			# 2. 結算擊中邏輯
			if is_caught:
				# 根據時間差給顏色 (遲到給綠光，其他給白光)
				var chain_color = Color(1.0, 1.0, 1.0, 0.8)
				if t_diff < -0.059 and not Global.auto_play:
					chain_color = Color(0.2, 1.0, 0.2, 0.8) # LATE GOOD 綠光
					
				spawn_hit_effect(note, chain_color)
				note.hit_head()
				current_combo += 1
				
				if t_diff >= -0.059 or Global.auto_play:
					_show_feedback("PERFECT")
				else:
					_show_feedback("GOOD")
					timing_stats["LATE"] += 1

func _update_auto_mixer_movement(delta: float):
	if left_region == "MIXER":
		var target_track = track_right if Global.mirror_mode else track_left
		var paddle = right_paddle if Global.mirror_mode else left_paddle
		_process_single_mixer_auto(delta, target_track, paddle, "left", -422.5, 327.5)
		
	if right_region == "MIXER":
		var target_track = track_left if Global.mirror_mode else track_right
		var paddle = left_paddle if Global.mirror_mode else right_paddle
		_process_single_mixer_auto(delta, target_track, paddle, "right", -522.5, 227.5)

func _process_single_mixer_auto(delta: float, track: Node2D, paddle: Panel, side_key: String, min_x: float, max_x: float):
	if paddle == null or track == null:
		return
		
	var active_notes = get_tree().get_nodes_in_group("notes")
	var candidates: Array = []
	var min_time_diff: float = 999.0
	
	# 1. 搜尋該軌道上所有「未判定且即將到達」的 CHAIN
	# 範圍：從剛過線 (-0.05s) 到未來 0.35s 內
	for note in active_notes:
		if note.get_parent() != track:
			continue
		if note.is_head_hit or note.type != "CHAIN":
			continue
			
		var t_diff = note.current_time_diff
		# 保留少許負值 (-0.05)，防止音符一碰線滑塊就立刻放棄追蹤
		if t_diff <= 0.35 and t_diff > -0.05:
			if candidates.is_empty():
				candidates.append(note)
				min_time_diff = t_diff
			else:
				# 時間差在 5ms 內視為同拍，加入隨機選擇候選池
				if abs(t_diff - min_time_diff) <= 0.005:
					candidates.append(note)
				# 發現更早抵達的音符，重置候選名單
				elif t_diff < min_time_diff:
					candidates.clear()
					candidates.append(note)
					min_time_diff = t_diff
					
	# 2. 目標選定與切換
	if not candidates.is_empty():
		var current_locked_id = auto_mixer_locked_id[side_key]
		var is_locked_still_valid = false
		
		# 檢查當前鎖定的音符是否依然存在於最優先的候選池內
		for n in candidates:
			if is_instance_valid(n) and n.get_instance_id() == current_locked_id:
				is_locked_still_valid = true
				break
				
		# 如果之前鎖定的音符已經被打掉/過期，或者換了新的一批音符，則重新隨機挑選
		if not is_locked_still_valid:
			var chosen_note = candidates.pick_random()
			auto_mixer_locked_id[side_key] = chosen_note.get_instance_id()
			auto_mixer_target_x[side_key] = chosen_note.position.x - 97.5
	else:
		auto_mixer_locked_id[side_key] = 0

	# 3. 自適應平滑位移
	if auto_mixer_target_x[side_key] != -999.0:
		var target_clamped = clamp(auto_mixer_target_x[side_key], min_x, max_x)
		var current_x = paddle.position.x
		var dist_to_target = abs(target_clamped - current_x)
		
		# 剩餘時間越短，強制提高追蹤靈敏度
		# 平常約 25.0，在密集的連續 SLIDE (時間 < 0.15s) 階段動態提升到 40.0~60.0
		var remaining_time = max(min_time_diff, 0.01)
		var speed_weight = clamp(1.0 / remaining_time, 25.0, 60.0)
		
		# 透過 lerpf 提供絲滑移動過程
		paddle.position.x = lerpf(current_x, target_clamped, speed_weight * delta)
		
		# 保底機制：如果時間只剩不到 0.08 秒且距離還沒進入接球範圍，使用 move_toward 強制切入
		if min_time_diff <= 0.08 and dist_to_target > 50.0:
			var rush_speed = (dist_to_target / remaining_time) * 1.5
			paddle.position.x = move_toward(paddle.position.x, target_clamped, rush_speed * delta)

func check_hold_notes():
	var active_notes = get_tree().get_nodes_in_group("notes")
	
	for note in active_notes:
		if not note.is_holding or note.type != "HOLD":
			continue
			
		var track = note.get_parent()
		var is_finger_still_on_it = false
		
		# 檢查有沒有任何一根手指，還踩在這個長條的 X 寬度範圍內
		for touch_pos in active_touches.values():
			var local_touch = track.to_local(touch_pos)
			var dist_x = abs(local_touch.x - note.position.x)
			
			if dist_x <= (note.hit_width / 2.0) + 60.0:
				if local_touch.y >= -800.0 and local_touch.y <= 250.0:
					is_finger_still_on_it = true
					break
					
		var current_time = game_time
		var t_diff_tail = note.tail_time - current_time
		
		if not is_finger_still_on_it:
			if t_diff_tail <= 0.060:
				spawn_hit_effect(note, Color(1.0, 1.0, 1.0, 0.8))
				note.hit_tail()
				current_combo += 1
				_show_feedback("PERFECT")
			else:
				var grace_time = note.get_meta("grace_timer") if note.has_meta("grace_timer") else 0.0
				grace_time += get_process_delta_time() # 累加玩家鬆開螢幕的時間
				
				if grace_time > 0.234: 
					note.break_hold()
				else:
					note.set_meta("grace_timer", grace_time)
				
		# 狀況 B：玩家手指還在上面
		else:
			if note.has_meta("grace_timer"):
				note.set_meta("grace_timer", 0.0)
				
			if t_diff_tail <= 0.0:
				spawn_hit_effect(note, Color(1.0, 1.0, 1.0, 0.8)) 
				note.hit_tail()
				current_combo += 1
				_show_feedback("PERFECT")


func _show_feedback(judge_text: String):
	if current_combo > max_combo:
		max_combo = current_combo
		
	# ==========================================
	# ★ 優先更新統計表！這樣我們才能立刻知道現在是不是 All Perfect
	judge_stats[judge_text] += 1
	# ==========================================
	
	# 1. 安全清除舊動畫
	if tween_combo and tween_combo.is_valid():
		tween_combo.kill()
	if tween_judge and tween_judge.is_valid():
		tween_judge.kill()
		

	# ★ 2. 動態決定 Combo 的顏色 (AP金 / FC綠 / 斷連白)
	if judge_stats["MISS"] == 0 and judge_stats["GOOD"] == 0:
		combo_label.modulate = Color(1.0, 0.8, 0.2, 1.0) # 金色 (目前是 All Perfect)
	elif judge_stats["MISS"] == 0:
		combo_label.modulate = Color(0.2, 1.0, 0.2, 1.0) # 綠色 (有 Good，但維持 Full Combo)
	else:
		combo_label.modulate = Color(1.0, 1.0, 1.0, 1.0) # 白色 (斷過了)
	
	# 刷新 Combo 動畫
	combo_label.text = "COMBO " + str(current_combo)
	combo_label.scale = Vector2(1.1, 1.1)
	tween_combo = create_tween()
	tween_combo.tween_property(combo_label, "scale", Vector2.ONE, 0.1)
	
	# 3. 顯示動態判定文字
	judgement_label.text = judge_text
	judgement_label.scale = Vector2(1.5, 1.5)
	
	if judge_text == "PERFECT":
		judgement_label.modulate = Color(1.0, 1.0, 1.0, 1.0) 
	elif judge_text == "GOOD":
		judgement_label.modulate = Color(0.2, 1.0, 0.2, 1.0)
	else:
		judgement_label.modulate = Color(1.0, 0.2, 0.2, 1.0)
		
	tween_judge = create_tween().set_parallel(true)
	tween_judge.tween_property(judgement_label, "scale", Vector2.ONE, 0.15)
	tween_judge.chain().tween_property(judgement_label, "modulate:a", 0.0, 0.1).set_delay(0.1)
	
	# 4. 更新底部的統計表 UI
	stats_label.text = "%d/%d/%d" % [
		judge_stats["PERFECT"], 
		judge_stats["GOOD"], 
		judge_stats["MISS"]
	]
	
	var total_notes_judged = judge_stats["PERFECT"] + judge_stats["GOOD"] + judge_stats["MISS"]
	if total_notes_judged == total_expected_judgments and total_expected_judgments > 0:
		if judge_stats["MISS"] == 0 and judge_stats["GOOD"] == 0:
			# 達成 ALL PERFECT 時，先開啟無敵狀態鎖定結算
			is_ap_animating = true 
			_play_ap_animation()

func _init_blur_material():
	var shader = Shader.new()
	shader.code = """
	shader_type canvas_item;
	render_mode blend_add; // ★ 關鍵 1：改為加法混色，產生強烈光暈與穿透感，消除邊界感
	
	void fragment() {
		vec4 base_color = COLOR;
		
		// 1. 水平 X 軸：使用平滑的高斯鐘形曲線衰減，消除直條邊界
		// UV.x 居中後範圍為 [-1.0, 1.0]
		float x_offset = (UV.x - 0.5) * 2.0;
		// 藉由高斯指數 exp(-x^2 * 係數) 營造柔和無邊界的光霧
		float glow_x = exp(-pow(x_offset * 1.75, 2.0));
		
		// 2. 垂直 Y 軸：底部超亮、向上平滑淡出
		// UV.y: 0.0 為頂部，1.0 為底部（判定線）
		float glow_y = pow(UV.y, 1.3);
		
		// 3. 根部核心強光亮斑（模擬剛打擊時的刺眼核心光暈）
		float core_intensity = pow(UV.y, 4.0) * glow_x * 0.8;
		
		// 計算最終 Alpha 與顏色加成
		float final_alpha = glow_x * glow_y;
		
		// 核心區域偏白，外圍保留打擊顏色 (如青色/綠色)
		vec3 final_rgb = mix(base_color.rgb, vec3(1.0), core_intensity);
		
		COLOR = vec4(final_rgb, final_alpha * base_color.a);
	}
	"""
	
	blur_effect_material = ShaderMaterial.new()
	blur_effect_material.shader = shader
func spawn_hit_effect(note: Node2D, hit_color: Color):
	var track = note.get_parent()
	if track == null or not hit_beam_pools.has(track.name):
		return
		
	var pool: Array = hit_beam_pools[track.name]
	if pool.is_empty():
		return
		
	# 1. 依序取出該軌道的下一個光柱節點
	var idx: int = hit_beam_pool_indices[track.name]
	var effect: Control = pool[idx]
	hit_beam_pool_indices[track.name] = (idx + 1) % pool.size()
	
	# 2. 若極端連打導致該光柱還沒播完就被輪到，先終止上一個 Tween 避免位置/透明度衝突
	if effect.has_meta("active_tween"):
		var old_tween: Tween = effect.get_meta("active_tween")
		if old_tween != null and old_tween.is_valid():
			old_tween.kill()
			
	var effect_style = Global.get("hit_effect_style")
	if effect_style == null:
		effect_style = 1
		
	var effect_height = 350.0 * Global.effect_height_ratio
	
	# 3. 重置狀態並顯示
	effect.modulate.a = 1.0
	effect.visible = true
	
	var t = create_tween().set_parallel(true)
	effect.set_meta("active_tween", t)
	
	if !effect_style and effect is TextureRect:
		effect.texture = _get_cached_gradient_texture(hit_color)
		effect.size = Vector2(note.hit_width, effect_height)
		effect.position = Vector2(note.position.x - (note.hit_width / 2.0), -effect_height + 10.0)
		
		t.tween_property(effect, "position:y", effect.position.y - 30.0, 0.2)
		t.tween_property(effect, "modulate:a", 0.0, 0.2)
	elif effect is ColorRect:
		var wider_width = max(note.hit_width * 2.0, note.hit_width + 120.0)
		effect.size = Vector2(wider_width, effect_height)
		effect.position = Vector2(note.position.x - (wider_width / 2.0), -effect_height + 25.0)
		effect.color = hit_color
		
		t.tween_property(effect, "position:y", effect.position.y - 25.0, 0.22).set_ease(Tween.EASE_OUT)
		t.tween_property(effect, "modulate:a", 0.0, 0.22).set_ease(Tween.EASE_IN)
		
	# 4. 播完後隱藏歸還，不銷毀節點
	t.chain().tween_callback(func():
		if is_instance_valid(effect):
			effect.visible = false
	)
	
	_play_pooled_particle(track, note.position.x, note.hit_width, hit_color)
	
func reset_combo_from_miss():
	current_combo = 0
	_show_feedback("MISS")

func _on_pause_button_pressed():
	if is_intro_playing:
		return
	if get_tree().paused:
		get_tree().paused = false
		audio_player.stream_paused = false
		pause_menu.visible = false
		pause_button.text = "||" 
	else:
		get_tree().paused = true
		audio_player.stream_paused = true
		pause_menu.visible = true
		pause_button.text = "▶" 

func _on_restart_button_pressed():
	Transition.reload_scene(true)

func _on_quit_button_pressed():
	#back to Song Select
	Transition.change_scene("uid://nfkrp5p1relk")

func _play_ap_animation():
	# 1. 初始化狀態
	ap_overlay.visible = true
	ap_overlay.modulate.a = 1.0
	ap_dim_bg.modulate.a = 0.0 
	ap_label.modulate.a = 0.0
	ap_label.scale = Vector2(1.5, 1.5) 
	ap_top_line.scale.x = 0.0
	ap_bottom_line.scale.x = 0.0
	
	# ★ 確保粒子一開始處於重置狀態
	ap_particles.emitting = false

	# 2. 開始建立連續動畫
	var tween = create_tween()
	tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS) 
	
	# [階段 1] 整個畫面稍微暗一點
	tween.tween_property(ap_dim_bg, "modulate:a", 0.6, 0.2)
	
	# [階段 2] 上下兩條線從中間快速向外展開
	tween.parallel().tween_property(ap_top_line, "scale:x", 1.0, 0.10).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(ap_bottom_line, "scale:x", 1.0, 0.10).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_callback(func(): ap_particles.emitting = true)
	# [階段 3] 字體閃出並伴隨打擊感的縮放
	tween.chain().tween_property(ap_label, "modulate:a", 1.0, 0.1)
	tween.parallel().tween_property(ap_label, "scale", Vector2.ONE, 0.2).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	
	# [階段 4] 短暫延遲停留
	tween.tween_interval(2.0)
	
	# [階段 5] 漸出並回到正常亮度
	tween.tween_property(ap_overlay, "modulate:a", 0.0, 0.3)
	
	# [階段 6] 動畫結束，處理後續流程
	tween.tween_callback(func():
		ap_overlay.visible = false
		is_ap_animating = false
		
		if not audio_player.playing:
			_show_result_screen()
	)
# ==========================================
# ★ 結算畫面核心邏輯
# ==========================================
func _show_result_screen():
	if is_game_ended:
		return
	is_game_ended = true
	get_tree().paused = true
	pause_button.visible = false
	track_bottom.visible = false
	track_left.visible = false
	track_right.visible = false
	combo_label.visible = false
	judgement_label.visible = false
	stats_label.visible = false
	downrect.visible = false
	song_label.visible = false
	if progress_bar:
		progress_bar.visible = false

	# 呼叫獨立場景展示結果
	result_screen.setup_and_show(judge_stats, max_combo, timing_stats)
	
func load_external_audio(path: String) -> AudioStream:
	if path.begins_with("res://"):
		return load(path)
		
	if not FileAccess.file_exists(path):
		print("❌ 找不到音樂檔案：", path)
		return null
		
	var ext = path.get_extension().to_lower()
	
	if ext == "ogg":
		return AudioStreamOggVorbis.load_from_file(path)
	elif ext == "mp3":
		var file = FileAccess.open(path, FileAccess.READ)
		if file:
			var buffer = file.get_buffer(file.get_length())
			var mp3_stream = AudioStreamMP3.new()
			mp3_stream.data = buffer
			return mp3_stream
			
	print("❌ 不支援的音樂格式：", ext)
	return null

func load_external_image(path: String) -> Texture2D:
	if path == null or path == "":
		return null
		
	if path.begins_with("res://"):
		return load(path)
		
	if FileAccess.file_exists(path):
		var img = Image.load_from_file(path)
		if img != null:
			return ImageTexture.create_from_image(img)
			
	print("找不到圖片檔案或讀取失敗：", path)
	return null

# ==========================================
# ★ 單曲專屬校準系統
# ==========================================
func _on_offset_minus_pressed():
	var current_offset = Global.current_song_data.get("song_offset", 0.0)
	var new_offset = current_offset - 0.01 # 每次減少 10 毫秒
	
	# 更新當前記憶體
	Global.current_song_data["song_offset"] = new_offset
	
	# 觸發 Global 實體存檔
	var song_id = Global.current_song_data.get("id", Global.current_song_data.get("title", "unknown_song"))
	Global.save_song_offset(song_id, new_offset)
	
	_update_offset_label()

func _on_offset_plus_pressed():
	var current_offset = Global.current_song_data.get("song_offset", 0.0)
	var new_offset = current_offset + 0.01 # 每次增加 10 毫秒
	
	# 更新當前記憶體
	Global.current_song_data["song_offset"] = new_offset
	
	# 觸發 Global 實體存檔
	var song_id = Global.current_song_data.get("id", Global.current_song_data.get("title", "unknown_song"))
	Global.save_song_offset(song_id, new_offset)
	
	_update_offset_label()

func _update_offset_label():
	if offset_label:
		var current_offset = Global.current_song_data.get("song_offset", 0.0)
		# 顯示到小數點後 3 位 (毫秒)
		offset_label.text = "Offset\n%+.2fs" % current_offset

func _notification(what):
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_force_pause()

func _force_pause():
	if is_intro_playing or get_tree().paused:
		return
	if get_tree().paused:
		return
	if result_screen.visible or is_ap_animating:
		return
	get_tree().paused = true
	audio_player.stream_paused = true
	pause_menu.visible = true
	if pause_button:
		pause_button.text = "▶"

func _set_gameplay_ui_visible(is_shown: bool):
	var alpha = 1.0 if is_shown else 0.0
	for node in [track_bottom, track_left, track_right, downrect, song_label, progress_bar, combo_label, stats_label, pause_button]:
		if node:
			node.modulate.a = alpha
	if judgement_label:
		judgement_label.visible = is_shown
		
func _play_song_intro():
	is_intro_playing = true
	background.modulate = Color(1.0, 1.0, 1.0, 1.0)

	var intro_instance = SONG_INTRO_SCENE.instantiate()
	add_child(intro_instance)
	intro_instance.intro_finished.connect(_animate_gameplay_ui_enter)
	intro_instance.play_intro(
		Global.current_song_data,
		Global.current_chart_path,
		Global.last_selected_diff_index,
		background,
		Global.bg_brightness
	)

func _animate_gameplay_ui_enter():

	if judgement_label:
		judgement_label.visible = true

	var ui_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var enter_duration = 0.45

	# 底部軌道由下往上微幅移入 + 淡入
	if track_bottom:
		var orig_by = track_bottom.position.y
		track_bottom.position.y = orig_by + 60.0
		ui_tween.tween_property(track_bottom, "position:y", orig_by, enter_duration)
		ui_tween.tween_property(track_bottom, "modulate:a", 1.0, enter_duration)

	# 左側軌道由左往右滑入 + 淡入（若為 MIXER 模式，掛在底下的 left_paddle 會一起滑入）
	if track_left:
		var orig_lx = track_left.position.x
		track_left.position.x = orig_lx - 80.0
		ui_tween.tween_property(track_left, "position:x", orig_lx, enter_duration)
		ui_tween.tween_property(track_left, "modulate:a", 1.0, enter_duration)

	# 右側軌道由右往左滑入 + 淡入
	if track_right:
		var orig_rx = track_right.position.x
		track_right.position.x = orig_rx + 80.0
		ui_tween.tween_property(track_right, "position:x", orig_rx, enter_duration)
		ui_tween.tween_property(track_right, "modulate:a", 1.0, enter_duration)

	# 其餘 HUD 與底部遮罩同步淡入
	for node in [downrect, song_label, progress_bar, combo_label, stats_label, pause_button]:
		if node:
			ui_tween.tween_property(node, "modulate:a", 1.0, enter_duration)

	ui_tween.chain().tween_callback(_start_gameplay)

func _start_gameplay():
	is_intro_playing = false
	if audio_player.stream != null:
		audio_player.play()
