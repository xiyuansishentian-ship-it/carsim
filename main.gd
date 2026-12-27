extends Node3D

# --- Xboxコントローラー操作設定 ---
# RT: アクセル / LT: ブレーキ・バック / Lスティック: ハンドル / A: サイドブレーキ / B: リセット

var car: VehicleBody3D
var wheels: Array[VehicleWheel3D] = []
var camera: Camera3D
var hud_label: Label

var drift_score: float = 0.0
var current_combo: float = 0.0
var rpm: float = 1000.0
var current_gear: int = 1

var smoke_left: GPUParticles3D
var smoke_right: GPUParticles3D
var skid_mesh_instance: MeshInstance3D
var skid_mesh: ImmediateMesh
var skid_segments: Array = []
var last_left_pos: Vector3 = Vector3.ZERO
var last_right_pos: Vector3 = Vector3.ZERO
var was_skidding: bool = false

var engine_player: AudioStreamPlayer
var engine_playback: AudioStreamGeneratorPlayback
var engine_phase: float = 0.0
var screech_player: AudioStreamPlayer
var screech_playback: AudioStreamGeneratorPlayback
var screech_phase: float = 0.0
var current_screech_vol: float = 0.0

const MAX_ENGINE_FORCE = 2600.0
const MAX_BRAKE_FORCE = 80.0
const MAX_STEER_ANGLE = 0.65
const FRONT_GRIP = 2.6
const REAR_GRIP_NORMAL = 2.3
const REAR_GRIP_DRIFT = 0.95
const MAX_SKID_SEGMENTS = 450

func _ready() -> void:
	_setup_environment()
	_build_circuit()
	_build_car()
	_setup_effects()
	_setup_audio()
	_setup_camera()
	_setup_hud()

func _setup_environment() -> void:
	var env = Environment.new()
	var sky = Sky.new()
	var sky_mat = ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.18, 0.42, 0.78)
	sky_mat.sky_horizon_color = Color(0.75, 0.82, 0.9)
	sky_mat.ground_bottom_color = Color(0.15, 0.17, 0.2)
	sky.sky_material = sky_mat
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.tonemap_mode = Environment.TONE_MAP_ACES
	env.glow_enabled = true
	env.glow_intensity = 0.5
	var world_env = WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)
	var sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, 35, 0)
	sun.light_energy = 1.4
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 180.0
	add_child(sun)

func _build_circuit() -> void:
	var ground_body = StaticBody3D.new()
	var ground_col = CollisionShape3D.new()
	ground_col.shape = WorldBoundaryShape3D.new()
	ground_body.add_child(ground_col)
	var ground_mesh = MeshInstance3D.new()
	var plane = PlaneMesh.new()
	plane.size = Vector2(1200, 1200)
	var grass_mat = StandardMaterial3D.new()
	grass_mat.albedo_color = Color(0.14, 0.26, 0.12)
	grass_mat.roughness = 0.95
	plane.material = grass_mat
	ground_mesh.mesh = plane
	ground_body.add_child(ground_mesh)
	add_child(ground_body)

	var points = [
		Vector3(0, 0, 0), Vector3(0, 0, -90), Vector3(45, 0, -155),
		Vector3(125, 0, -155), Vector3(175, 0, -95), Vector3(145, 0, -25),
		Vector3(195, 0, 35), Vector3(175, 0, 110), Vector3(85, 0, 130),
		Vector3(20, 0, 85)
	]
	var curve = Curve3D.new()
	for p in points:
		curve.add_point(p)
	curve.add_point(points[0])

	var road_mat = StandardMaterial3D.new()
	road_mat.albedo_color = Color(0.13, 0.13, 0.15)
	road_mat.roughness = 0.55

	var curb_red = StandardMaterial3D.new()
	curb_red.albedo_color = Color(0.85, 0.12, 0.12)
	var curb_white = StandardMaterial3D.new()
	curb_white.albedo_color = Color(0.92, 0.92, 0.92)

	var total_len = curve.get_baked_length()
	var step = 4.0
	var idx = 0
	var d = 0.0
	while d < total_len:
		var pos = curve.sample_baked(d)
		var next_pos = curve.sample_baked(fmod(d + 2.0, total_len))
		var forward = (next_pos - pos).normalized()
		var right = forward.cross(Vector3.UP).normalized()

		var road_seg = MeshInstance3D.new()
		var r_box = BoxMesh.new()
		r_box.size = Vector3(22.0, 0.06, 4.6)
		r_box.material = road_mat
		road_seg.mesh = r_box
		road_seg.position = pos + Vector3(0, 0.03, 0)
		road_seg.look_at(road_seg.position + forward, Vector3.UP)
		add_child(road_seg)

		for side in [-1, 1]:
			var curb = MeshInstance3D.new()
			var box = BoxMesh.new()
			box.size = Vector3(1.2, 0.14, 3.8)
			box.material = curb_red if idx % 2 == 0 else curb_white
			curb.mesh = box
			curb.position = pos + right * (side * 11.4) + Vector3(0, 0.07, 0)
			curb.look_at(curb.position + forward, Vector3.UP)
			add_child(curb)

		d += step
		idx += 1

func _build_car() -> void:
	car = VehicleBody3D.new()
	car.mass = 1280.0
	car.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	car.center_of_mass = Vector3(0, -0.35, 0.1)
	car.position = Vector3(0, 1.0, -10)
	add_child(car)
	var col = CollisionShape3D.new()
	var box_shape = BoxShape3D.new()
	box_shape.size = Vector3(1.9, 0.75, 4.3)
	col.shape = box_shape
	col.position = Vector3(0, 0.45, 0)
	car.add_child(col)
	if not _load_glb_car("res://car.glb"):
		_build_fallback_body()
	var wheel_configs = [
		{"pos": Vector3(-0.88, 0.32, -1.35), "steer": true, "traction": false},
		{"pos": Vector3(0.88, 0.32, -1.35), "steer": true, "traction": false},
		{"pos": Vector3(-0.90, 0.32, 1.35), "steer": false, "traction": true},
		{"pos": Vector3(0.90, 0.32, 1.35), "steer": false, "traction": true}
	]
	var tire_mat = StandardMaterial3D.new()
	tire_mat.albedo_color = Color(0.07, 0.07, 0.07)
	tire_mat.roughness = 0.7

	for cfg in wheel_configs:
		var w = VehicleWheel3D.new()
		w.position = cfg["pos"]
		w.use_as_steering = cfg["steer"]
		w.use_as_traction = cfg["traction"]
		w.wheel_radius = 0.35
		w.wheel_rest_length = 0.16
		w.suspension_stiffness = 48.0
		w.suspension_travel = 0.18
		w.damping_compression = 4.2
		w.damping_relaxation = 4.8
		w.wheel_friction_slip = FRONT_GRIP if cfg["steer"] else REAR_GRIP_NORMAL

		var w_mesh = MeshInstance3D.new()
		var cyl = CylinderMesh.new()
		cyl.top_radius = 0.35
		cyl.bottom_radius = 0.35
		cyl.height = 0.28
		cyl.material = tire_mat
		w_mesh.mesh = cyl
		w_mesh.rotation_degrees = Vector3(0, 0, 90)
		w.add_child(w_mesh)

		car.add_child(w)
		wheels.append(w)

func _load_glb_car(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var gltf = GLTFDocument.new()
	var state = GLTFState.new()
	if gltf.append_from_file(path, state) == OK:
		var model = gltf.generate_scene(state)
		model.scale = Vector3(1.0, 1.0, 1.0)
		model.rotation_degrees = Vector3(0, 180, 0)
		car.add_child(model)
		return true
	return false
func _build_fallback_body() -> void:
	var paint_mat = StandardMaterial3D.new()
	paint_mat.albedo_color = Color(0.85, 0.08, 0.14)
	paint_mat.metallic = 0.75
	paint_mat.roughness = 0.18
	paint_mat.clearcoat_enabled = true
	paint_mat.clearcoat = 1.0
	var glass_mat = StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.05, 0.07, 0.1)
	glass_mat.metallic = 0.9
	glass_mat.roughness = 0.05
	var carbon_mat = StandardMaterial3D.new()
	carbon_mat.albedo_color = Color(0.08, 0.08, 0.09)
	carbon_mat.roughness = 0.4

	_add_car_part(Vector3(1.92, 0.52, 4.35), Vector3(0, 0.42, 0), paint_mat)
	_add_car_part(Vector3(1.52, 0.44, 2.05), Vector3(0, 0.86, 0.25), glass_mat)
	_add_car_part(Vector3(1.96, 0.06, 0.32), Vector3(0, 1.02, 1.98), carbon_mat)
	_add_car_part(Vector3(0.06, 0.34, 0.22), Vector3(-0.65, 0.84, 1.98), carbon_mat)
	_add_car_part(Vector3(0.06, 0.34, 0.22), Vector3(0.65, 0.84, 1.98), carbon_mat)

func _add_car_part(size: Vector3, pos: Vector3, mat: Material) -> void:
	var m = MeshInstance3D.new()
	var b = BoxMesh.new()
	b.size = size
	b.material = mat
	m.mesh = b
	m.position = pos
	car.add_child(m)
func _setup_effects() -> void:
	smoke_left = _create_smoke_emitter()
	smoke_left.position = Vector3(-0.90, 0.15, 1.45)
	car.add_child(smoke_left)
	smoke_right = _create_smoke_emitter()
	smoke_right.position = Vector3(0.90, 0.15, 1.45)
	car.add_child(smoke_right)
	skid_mesh = ImmediateMesh.new()
	skid_mesh_instance = MeshInstance3D.new()
	skid_mesh_instance.mesh = skid_mesh
	var skid_mat = StandardMaterial3D.new()
	skid_mat.albedo_color = Color(0.03, 0.03, 0.03, 0.78)
	skid_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	skid_mat.roughness = 0.9
	skid_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	skid_mesh_instance.material_override = skid_mat
	add_child(skid_mesh_instance)

func _create_smoke_emitter() -> GPUParticles3D:
	var particles = GPUParticles3D.new()
	particles.emitting = false
	particles.amount = 100
	particles.lifetime = 1.5
	particles.randomness = 0.4
	particles.local_coords = false
	var proc_mat = ParticleProcessMaterial.new()
	proc_mat.direction = Vector3(0, 0.35, 1.0)
	proc_mat.spread = 28.0
	proc_mat.initial_velocity_min = 1.5
	proc_mat.initial_velocity_max = 3.8
	proc_mat.gravity = Vector3(0, 1.2, 0)
	proc_mat.damping_min = 1.5
	proc_mat.damping_max = 2.5
	proc_mat.scale_min = 0.45
	proc_mat.scale_max = 1.65
	var grad = Gradient.new()
	grad.add_point(0.0, Color(0.92, 0.92, 0.94, 0.55))
	grad.add_point(0.5, Color(0.95, 0.95, 0.97, 0.32))
	grad.add_point(1.0, Color(1.0, 1.0, 1.0, 0.0))
	var grad_tex = GradientTexture1D.new()
	grad_tex.gradient = grad
	proc_mat.color_ramp = grad_tex
	particles.process_material = proc_mat
	var sphere = SphereMesh.new()
	sphere.radius = 0.45
	sphere.height = 0.9
	sphere.radial_segments = 8
	sphere.rings = 4
	var smoke_mat = StandardMaterial3D.new()
	smoke_mat.vertex_color_use_as_albedo = true
	smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smoke_mat.roughness = 1.0
	smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	sphere.material = smoke_mat
	particles.draw_pass_1 = sphere
	return particles

func _setup_audio() -> void:
	engine_player = AudioStreamPlayer.new()
	var eng_gen = AudioStreamGenerator.new()
	eng_gen.mix_rate = 22050.0
	eng_gen.buffer_length = 0.08
	engine_player.stream = eng_gen
	engine_player.volume_db = -8.0
	add_child(engine_player)

	screech_player = AudioStreamPlayer.new()
	var scr_gen = AudioStreamGenerator.new()
	scr_gen.mix_rate = 22050.0
	scr_gen.buffer_length = 0.08
	screech_player.stream = scr_gen
	screech_player.volume_db = -10.0
	add_child(screech_player)

	call_deferred("_start_audio_streams")

func _start_audio_streams() -> void:
	if is_instance_valid(engine_player):
		engine_player.play()
		engine_playback = engine_player.get_stream_playback()
	if is_instance_valid(screech_player):
		screech_player.play()
		screech_playback = screech_player.get_stream_playback()

func _update_audio(throttle: float) -> void:
	if engine_playback:
		var frames = engine_playback.get_frames_available()
		var base_freq = (rpm / 60.0) * 1.5
		var inc = base_freq / 22050.0
		var load_gain = 0.25 + throttle * 0.35
		for i in range(frames):
			engine_phase = fmod(engine_phase + inc, 1.0)
			var w1 = sin(engine_phase * TAU) * 0.5
			var w2 = sin(engine_phase * TAU * 2.0) * 0.35
			var w3 = ((engine_phase * 2.0) - 1.0) * 0.25
			var sample = clamp((w1 + w2 + w3) * load_gain, -0.8, 0.8)
			engine_playback.push_frame(Vector2(sample, sample))
	if screech_playback:
		var frames = screech_playback.get_frames_available()
		var scr_freq = 1150.0 + (rpm * 0.04)
		var inc = scr_freq / 22050.0
		for i in range(frames):
			screech_phase = fmod(screech_phase + inc, 1.0)
			if current_screech_vol > 0.01:
				var squeal = sin(screech_phase * TAU + sin(screech_phase * TAU * 3.1) * 0.8)
				var noise = randf_range(-0.18, 0.18)
				var sample = clamp((squeal * 0.7 + noise) * current_screech_vol, -0.7, 0.7)
				screech_playback.push_frame(Vector2(sample, sample))
			else:
				screech_playback.push_frame(Vector2.ZERO)

func _setup_camera() -> void:
	camera = Camera3D.new()
	camera.fov = 68.0
	camera.far = 500.0
	add_child(camera)

func _setup_hud() -> void:
	var canvas = CanvasLayer.new()
	add_child(canvas)
	hud_label = Label.new()
	hud_label.position = Vector2(36, 28)
	hud_label.add_theme_font_size_override("font_size", 32)
	hud_label.add_theme_color_override("font_color", Color(1, 1, 1))
	hud_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	hud_label.add_theme_constant_override("outline_size", 6)
	canvas.add_child(hud_label)

func _physics_process(delta: float) -> void:
	if not is_instance_valid(car):
		return
	var throttle = Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT)
	var brake_input = Input.get_joy_axis(0, JOY_AXIS_TRIGGER_LEFT)
	var steer_input = -Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	var handbrake = Input.is_joy_button_pressed(0, JOY_BUTTON_A) or Input.is_key_pressed(KEY_SPACE)
	if abs(steer_input) < 0.08:
		steer_input = Input.get_axis("ui_right", "ui_left")
	if throttle < 0.05 and Input.is_key_pressed(KEY_UP):
		throttle = 1.0
	if brake_input < 0.05 and Input.is_key_pressed(KEY_DOWN):
		brake_input = 1.0
	if Input.is_joy_button_pressed(0, JOY_BUTTON_B) or Input.is_key_pressed(KEY_R):
		car.linear_velocity = Vector3.ZERO
		car.angular_velocity = Vector3.ZERO
		car.position = Vector3(0, 1.2, -10)
		car.rotation = Vector3.ZERO
		skid_segments.clear()
		was_skidding = false
	var vel = car.linear_velocity
	var speed_kmh = vel.length() * 3.6
	var forward_dir = -car.global_transform.basis.z
	var drift_angle_deg = 0.0
	var signed_angle = 0.0
	if vel.length() > 3.0:
		var flat_vel = Vector3(vel.x, 0, vel.z).normalized()
		var flat_fwd = Vector3(forward_dir.x, 0, forward_dir.z).normalized()
		signed_angle = flat_fwd.signed_angle_to(flat_vel, Vector3.UP)
		drift_angle_deg = abs(rad_to_deg(signed_angle))
	var counter_assist = clamp(signed_angle * 0.45, -0.35, 0.35) if speed_kmh > 18.0 else 0.0
	var target_steer = clamp(steer_input * MAX_STEER_ANGLE + counter_assist, -MAX_STEER_ANGLE, MAX_STEER_ANGLE)
	car.steering = lerp(car.steering, target_steer, delta * 10.0)
	var forward_speed = vel.dot(forward_dir)
	if brake_input > 0.1 and forward_speed < 2.0:
		car.engine_force = -brake_input * MAX_ENGINE_FORCE * 0.55
		car.brake = 0.0
	else:
		car.engine_force = throttle * MAX_ENGINE_FORCE
		car.brake = brake_input * MAX_BRAKE_FORCE
	var is_drifting = (handbrake or drift_angle_deg > 16.0) and speed_kmh > 18.0
	var target_rear_grip = REAR_GRIP_DRIFT if is_drifting else REAR_GRIP_NORMAL
	wheels[2].wheel_friction_slip = lerp(wheels[2].wheel_friction_slip, target_rear_grip, delta * 8.0)
	wheels[3].wheel_friction_slip = lerp(wheels[3].wheel_friction_slip, target_rear_grip, delta * 8.0)
	if handbrake:
		wheels[2].brake = 45.0
		wheels[3].brake = 45.0
	else:
		wheels[2].brake = 0.0
		wheels[3].brake = 0.0
	var gear_ratios = [0.0, 55.0, 95.0, 140.0, 185.0, 230.0, 280.0]
	if speed_kmh > gear_ratios[current_gear] * 0.92 and current_gear < 6:
		current_gear += 1
	elif current_gear > 1 and speed_kmh < gear_ratios[current_gear - 1] * 0.72:
		current_gear -= 1
	var gear_min = gear_ratios[current_gear - 1] * 0.65
	var gear_max = gear_ratios[current_gear]
	var ratio = clamp((speed_kmh - gear_min) / max(gear_max - gear_min, 1.0), 0.0, 1.0)
	var target_rpm = 1100.0 + ratio * 6400.0 + (throttle * 950.0)
	if is_drifting and throttle > 0.3:
		target_rpm = max(target_rpm, 6200.0 + throttle * 1600.0)
	rpm = lerp(rpm, clamp(target_rpm, 1000.0, 8200.0), delta * 12.0)
	var wheel_slip = (is_drifting or (handbrake and speed_kmh > 10.0)) and (wheels[2].is_in_contact() or wheels[3].is_in_contact())
	smoke_left.emitting = wheel_slip
	smoke_right.emitting = wheel_slip
	var target_screech = clamp((drift_angle_deg - 14.0) / 35.0, 0.0, 0.55) if wheel_slip else 0.0
	current_screech_vol = lerp(current_screech_vol, target_screech, delta * 10.0)
	_update_skidmarks(wheel_slip)
	_update_audio(throttle)
	if drift_angle_deg > 15.0 and drift_angle_deg < 85.0 and speed_kmh > 25.0:
		current_combo += drift_angle_deg * speed_kmh * delta * 0.15
	else:
		if current_combo > 0.0:
			drift_score += current_combo
			current_combo = 0.0
	var cam_dir = forward_dir
	if vel.length() > 5.0:
		cam_dir = forward_dir.lerp(vel.normalized(), 0.42).normalized()
	var desired_cam_pos = car.global_position - cam_dir * 6.2 + Vector3(0, 2.25, 0)
	camera.global_position = camera.global_position.lerp(desired_cam_pos, delta * 9.0)
	camera.look_at(car.global_position + Vector3(0, 1.0, 0) + forward_dir * 2.5, Vector3.UP)
	hud_label.text = "%d km/h  |  GEAR: %d  |  RPM: %d  |  ANGLE: %d°\nSCORE: %d  (+%d)" % [
		int(speed_kmh), current_gear, int(rpm), int(drift_angle_deg),
		int(drift_score), int(current_combo)
	]

func _update_skidmarks(is_skidding: bool) -> void:
	if is_skidding:
		var left_pos = wheels[2].global_position + Vector3(0, -wheels[2].wheel_radius + 0.03, 0)
		var right_pos = wheels[3].global_position + Vector3(0, -wheels[3].wheel_radius + 0.03, 0)
		var right_vec = car.global_transform.basis.x * 0.14
		if was_skidding and last_left_pos.distance_to(left_pos) > 0.25:
			skid_segments.append([
				last_left_pos - right_vec, last_left_pos + right_vec,
				left_pos - right_vec, left_pos + right_vec
			])
			skid_segments.append([
				last_right_pos - right_vec, last_right_pos + right_vec,
				right_pos - right_vec, right_pos + right_vec
			])
			while skid_segments.size() > MAX_SKID_SEGMENTS:
				skid_segments.pop_front()
			last_left_pos = left_pos
			last_right_pos = right_pos
		elif not was_skidding:
			last_left_pos = left_pos
			last_right_pos = right_pos
		was_skidding = true
	else:
		was_skidding = false
	skid_mesh.clear_surfaces()
	if skid_segments.is_empty():
		return
	skid_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for seg in skid_segments:
		skid_mesh.surface_add_vertex(seg[0])
		skid_mesh.surface_add_vertex(seg[1])
		skid_mesh.surface_add_vertex(seg[2])
		skid_mesh.surface_add_vertex(seg[1])
		skid_mesh.surface_add_vertex(seg[3])
		skid_mesh.surface_add_vertex(seg[2])
        skid_mesh.surface_end()
