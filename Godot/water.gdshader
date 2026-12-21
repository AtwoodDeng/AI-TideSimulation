shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform int wave_mode = 0;
uniform int scene_index = 0;
uniform float sim_time = 0.0;
uniform float sea_level = 0.0;
uniform float amplitude = 0.25;
uniform float frequency = 1.0;
uniform vec2 wind = vec2(0.8, 0.6);
uniform float extra_control : hint_range(0.0, 1.0) = 0.5;
uniform sampler2D height_texture : hint_default_black, filter_linear, repeat_enable;
uniform sampler2D terrain_height_texture : hint_default_black, filter_linear, repeat_disable;
uniform bool has_terrain_height = false;
uniform vec4 ripples[8]; // local x, local z, absolute simulation time, strength
uniform vec2 ripple_origin = vec2(0.0);
uniform float ripple_time = -100.0;
uniform float ripple_strength = 0.0;

uniform vec4 deep_color : source_color = vec4(0.02, 0.32, 0.56, 1.0);
uniform vec4 shallow_color : source_color = vec4(0.04, 0.72, 0.71, 1.0);
uniform float foam_strength : hint_range(0.0, 2.0) = 1.0;
uniform float uv_scale = 3.0;
uniform vec2 uv_speed = vec2(0.18, 0.10);

varying vec3 water_local;
varying vec2 field_xz;
varying vec3 view_axis_x;
varying vec3 view_axis_z;


float hash_cell(vec2 p) {
	vec3 h = fract(vec3(p.xyx) * 0.1031);
	h += dot(h, h.yzx + 33.33);
	return fract((h.x + h.y) * h.z);
}


float noise_value(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 s = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash_cell(i), hash_cell(i + vec2(1.0, 0.0)), s.x),
			mix(hash_cell(i + vec2(0.0, 1.0)), hash_cell(i + vec2(1.0)), s.x), s.y);
}


float fractal(vec2 p, float persistence) {
	float weight = 1.0;
	float sum = 0.0;
	for (int octave = 0; octave < 5; octave++) {
		sum += (noise_value(p) * 2.0 - 1.0) * weight;
		p = mat2(vec2(1.63, 1.21), vec2(-1.21, 1.63)) * p + vec2(5.1, 7.3);
		weight *= persistence;
	}
	return sum;
}


float ring_packet(vec2 p, vec4 event_data) {
	float age = sim_time - event_data.z;
	if (age < 0.0 || age > 5.0 || abs(event_data.w) < 0.0001) {
		return 0.0;
	}
	float distance_from_source = length(p - event_data.xy);
	float travel_speed = 2.6;
	float front_distance = distance_from_source - age * travel_speed;
	float front_width = 0.42 + age * 0.24;
	float envelope = exp(-front_distance * front_distance / (front_width * front_width));
	float density = wave_mode == 3 ? mix(7.5, 23.0, extra_control) : 12.0;
	return event_data.w * sin(front_distance * density - age) * envelope
			* exp(-age * 0.85) * smoothstep(0.0, 0.13, age);
}


float event_ripples(vec2 p) {
	float height = ring_packet(p, vec4(ripple_origin, ripple_time, ripple_strength));
	for (int j = 0; j < 8; j++) {
		height += ring_packet(p, ripples[j]);
	}
	return height;
}


vec3 gerstner_component(vec2 p, vec2 dir, float k, float amp, float phase_offset) {
	float theta = dot(dir, p) * k - sqrt(9.81 * k) * sim_time * 0.68 + phase_offset;
	// Limit the slope of each component to avoid folds on larger amplitude settings.
	float horizontal = min(amp * mix(0.10, 0.92, extra_control), 0.29 / k) * cos(theta);
	return vec3(dir.x * horizontal, amp * sin(theta), dir.y * horizontal);
}


vec3 displace_water(vec2 p) {
	if (wave_mode == 6) {
		return vec3(0.0);
	}
	float k = 1.2 + max(frequency, 0.0) * 1.08;
	vec2 dir = length(wind) > 0.001 ? normalize(wind) : vec2(0.8, 0.6);
	vec2 side = vec2(-dir.y, dir.x);
	float speed = 1.2 + min(length(wind), 4.0) * 0.38 + max(frequency, 0.0) * 0.28;
	vec3 displacement = vec3(0.0);
	if (wave_mode == 0) {
		float primary = sin(k * dot(p, dir) - sim_time * speed);
		float secondary = sin(k * dot(p, normalize(dir + side * 0.66)) * 1.63 + sim_time * speed * 1.29);
		displacement.y = amplitude * (primary + 0.28 * extra_control * secondary);
	} else if (wave_mode == 1) {
		displacement = gerstner_component(p, dir, k * 0.78, amplitude * 0.64, 0.0)
				+ gerstner_component(p, normalize(dir + side * 0.72), k * 1.37, amplitude * 0.26, 1.7)
				+ gerstner_component(p, normalize(dir - side * 1.52), k * 2.02, amplitude * 0.16, 3.4);
		// Keep the rectangular tank boundary closed despite horizontal motion.
		displacement.xz *= smoothstep(0.0, 0.72, 5.0 - max(abs(p.x), abs(p.y)));
	} else if (wave_mode == 2) {
		vec2 moving = p * (0.32 + k * 0.52) - dir * sim_time * speed * 0.35;
		float f = fractal(moving, mix(0.28, 0.68, extra_control));
		displacement.y = amplitude * f * 1.16;
	} else if (wave_mode == 3) {
		float d0 = length(p - vec2(-2.2, -1.35));
		float d1 = length(p - vec2(2.35, 1.6));
		float timer = sim_time * speed * 1.48;
		float density = k * mix(1.1, 3.2, extra_control);
		float a = sin(d0 * density - timer) * (1.0 - exp(-d0 * 8.0)) / (1.0 + d0 * 0.44);
		float b = sin(d1 * density * 0.79 - timer * 1.24 + 1.8) * (1.0 - exp(-d1 * 8.0)) / (1.0 + d1 * 0.48);
		displacement.y = amplitude * (a + 0.57 * b);
	} else if (wave_mode == 4 || wave_mode == 5) {
		// Clamp FD boundaries; interpolate the tiled FFT across its wrap seam.
		vec2 uv = p * 0.1 + 0.5;
		if (wave_mode == 5) {
			displacement.y = texture(height_texture, uv + 0.5 / 64.0).r;
		} else {
			displacement.y = texture(height_texture, clamp(uv, 0.5 / 64.0, 1.0 - 0.5 / 64.0)).r;
		}
	}
	if (wave_mode < 6 && wave_mode != 4) {
		displacement.y += event_ripples(p);
	}
	return displacement;
}


vec3 surface_point(vec2 p) {
	return vec3(p.x, sea_level, p.y) + displace_water(p);
}


void vertex() {
	field_xz = VERTEX.xz;
	water_local = surface_point(field_xz);
	VERTEX = water_local;
	vec3 dx = surface_point(field_xz + vec2(0.032, 0.0)) - water_local;
	vec3 dz = surface_point(field_xz + vec2(0.0, 0.032)) - water_local;
	NORMAL = normalize(cross(dz, dx));
	view_axis_x = normalize(MODELVIEW_NORMAL_MATRIX * vec3(1.0, 0.0, 0.0));
	view_axis_z = normalize(MODELVIEW_NORMAL_MATRIX * vec3(0.0, 0.0, 1.0));
}


void fragment() {
	float depth = 1.35;
	if (has_terrain_height) {
		float bed_height = texture(terrain_height_texture, water_local.xz * 0.1 + 0.5).r;
		depth = water_local.y - bed_height;
		if (depth < 0.006) {
			discard;
		}
	}
	vec2 p = water_local.xz;
	float surface_scale = max(0.1, uv_scale) * (wave_mode == 6 ? mix(0.46, 1.88, extra_control) : 1.0);
	vec2 uv_flow = p * surface_scale - sim_time * uv_speed;
	vec2 uv_cross = mat2(vec2(0.82, 0.57), vec2(-0.57, 0.82)) * p * surface_scale * 1.33
			+ sim_time * uv_speed.yx * 0.65;
	float a = sin(uv_flow.x * 2.1 + 0.85 * sin(uv_flow.y + sim_time * 0.46));
	float b = cos(uv_cross.y * 1.41 + 0.71 * sin(uv_cross.x - sim_time * 0.39));
	float capillary = a * 0.62 + b * 0.38;
	float caustic = 1.0 - smoothstep(0.025, 0.22, abs(a + b * 0.83));
	float uv_detail = 0.052;
	float click_shimmer = 0.0;
	if (wave_mode == 6) {
		// UV flow is deliberately flat: even impacts only distort surface appearance.
		float rings = event_ripples(field_xz);
		click_shimmer = clamp(rings * 5.0, -0.5, 0.8);
		uv_detail = mix(0.08, 0.31, extra_control);
	}
	NORMAL = normalize(NORMAL + (view_axis_x * a + view_axis_z * b) * uv_detail);
	float fresnel = pow(1.0 - clamp(abs(dot(NORMAL, normalize(VIEW))), 0.0, 1.0), 4.0);
	float terrain_fade = smoothstep(0.05, 1.62, depth);
	vec3 sea_color = mix(shallow_color.rgb, deep_color.rgb, terrain_fade);
	sea_color *= 0.93 + capillary * 0.15 + click_shimmer * 0.55;
	sea_color += (0.035 + (1.0 - terrain_fade) * 0.069) * caustic * vec3(0.56, 0.91, 1.0);
	sea_color = mix(sea_color, vec3(0.59, 0.80, 0.91), fresnel * 0.43);

	float shore = (1.0 - smoothstep(0.035, 0.155, depth)) * (0.62 + capillary * 0.34);
	float foam_band = (1.0 - smoothstep(0.018, 0.077, abs(depth - 0.21 + 0.025 * a))) * 0.25;
	float crest_height = (water_local.y - sea_level) / max(0.12, amplitude);
	float crest = smoothstep(0.58, 1.02, crest_height) * smoothstep(0.14, 0.69, capillary) * 0.58;
	float foam = clamp(max(shore + foam_band, crest + max(0.0, click_shimmer) * 0.35) * foam_strength, 0.0, 0.96);
	ALBEDO = mix(sea_color, vec3(0.79, 0.97, 0.96), foam);
	ROUGHNESS = mix(0.23, 0.68, foam);
	METALLIC = 0.06;
	SPECULAR = 0.66;
	EMISSION = sea_color * 0.17 + vec3(0.075, 0.10, 0.10) * foam;
	float opacity = 0.46 + terrain_fade * 0.37 + fresnel * 0.15;
	if (scene_index == 2) {
		opacity = 0.26 + terrain_fade * 0.21 + fresnel * 0.23 + crest * 0.28;
	}
	ALPHA = mix(clamp(opacity, 0.0, 0.97), 0.97, foam);
}
