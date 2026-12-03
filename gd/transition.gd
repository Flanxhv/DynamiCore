extends CanvasLayer

@onready var color_rect = $ColorRect

func _ready():
	_reset_overlay()

func reload_scene(skip_transition: bool = false):
	if skip_transition:
		_reset_overlay()
		get_tree().paused = false
		get_tree().reload_current_scene()
		return

	color_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	
	var tween_in = create_tween()
	tween_in.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tween_in.tween_property(color_rect.material, "shader_parameter/progress", 1.0, 0.4)
	await tween_in.finished
	
	get_tree().paused = false
	get_tree().reload_current_scene()
	
	var tween_out = create_tween()
	tween_out.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tween_out.tween_property(color_rect.material, "shader_parameter/progress", 2.0, 0.4)
	await tween_out.finished
	
	_reset_overlay()

func change_scene(target_path: String, skip_transition: bool = false):
	if skip_transition:
		_reset_overlay()
		get_tree().paused = false
		get_tree().change_scene_to_file(target_path)
		return

	color_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	
	var tween_in = create_tween()
	tween_in.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tween_in.tween_property(color_rect.material, "shader_parameter/progress", 1.0, 0.4)
	await tween_in.finished
	
	get_tree().paused = false
	get_tree().change_scene_to_file(target_path)
	
	var tween_out = create_tween()
	tween_out.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tween_out.tween_property(color_rect.material, "shader_parameter/progress", 2.0, 0.4)
	await tween_out.finished
	
	_reset_overlay()

func _reset_overlay():
	color_rect.material.set_shader_parameter("progress", 0.0)
	color_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE

func fade_out_audio(player: AudioStreamPlayer, duration: float = 0.45):
	if not is_instance_valid(player) or not player.playing or player.stream == null:
		return
	
	# 1. 在 Transition 底下建立臨時播放器接力，避免 reparent() 觸發 EXIT_TREE 導致中斷
	var pos = player.get_playback_position()
	var temp_player = AudioStreamPlayer.new()
	temp_player.stream = player.stream
	temp_player.volume_db = player.volume_db
	temp_player.pitch_scale = player.pitch_scale
	temp_player.bus = player.bus
	add_child(temp_player)
	temp_player.play(pos)
	
	# 停止原本選歌畫面的播放器
	player.stop()
	
	# 2. 等待兩幀，避開 change_scene_to_file() 載入譜面與曲繪時的瞬間掉幀，確保淡出不被吃掉
	await get_tree().process_frame
	await get_tree().process_frame
	
	if not is_instance_valid(temp_player):
		return
	
	# 3. 改用線性振幅（linear_to_db）淡出，讓音量在整段 duration 內均勻滑落
	var start_linear = db_to_linear(temp_player.volume_db)
	var tween = create_tween()
	tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tween.tween_method(
		func(val: float):
			if is_instance_valid(temp_player):
				temp_player.volume_db = linear_to_db(maxf(val, 0.0001)),
		start_linear,
		0.0,
		duration
	)
	tween.tween_callback(temp_player.queue_free)
