shader_type spatial;
render_mode diffuse_burley;

// Terrain material: blends CC0 photographic ground textures (grass, forest
// floor, cliff rock, mud trail, wet riverbed, asphalt) by world height, slope
// and path fields, then paints the mud single-track trails, asphalt street
// ribbon, road markings and stream banks on top. All noise and UVs are driven
// by world position so neighbouring chunks line up seamlessly.
//
// The flat `*_color` uniforms are the painted fallback used when
// `tex_amount` is 0 (or a texture is missing).

uniform sampler2D grass_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D dirt_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D mud_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D wet_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D asphalt_tex : source_color, filter_linear_mipmap, repeat_enable;

// 0 = painted colours only, 1 = full CC0 ground textures.
uniform float tex_amount = 1.0;
// Metres covered by one texture repeat (kept low-res friendly).
uniform float grass_tile = 4.2;
uniform float dirt_tile = 4.6;
uniform float rock_tile = 4.6;
uniform float mud_tile = 2.9;
uniform float wet_tile = 3.0;
uniform float asphalt_tile = 3.3;
// Per-region multipliers over the source textures.
uniform vec3 grass_tint : source_color = vec3(0.42, 0.70, 0.46);
uniform vec3 dirt_tint : source_color = vec3(0.72, 0.64, 0.52);
uniform vec3 rock_tint : source_color = vec3(0.72, 0.74, 0.80);
uniform vec3 mud_tint : source_color = vec3(0.56, 0.51, 0.43);
uniform vec3 wet_tint : source_color = vec3(0.46, 0.43, 0.36);
uniform vec3 asphalt_tint : source_color = vec3(0.48, 0.53, 0.66);

uniform vec3 grass_color : source_color = vec3(0.20, 0.29, 0.12);
uniform vec3 dirt_color : source_color = vec3(0.40, 0.34, 0.23);
uniform vec3 rock_color : source_color = vec3(0.42, 0.39, 0.34);
uniform vec3 snow_color : source_color = vec3(0.92, 0.93, 0.96);
uniform vec3 mud_color : source_color = vec3(0.26, 0.19, 0.12);
uniform vec3 road_color : source_color = vec3(0.27, 0.28, 0.30);
uniform vec3 road_line_color : source_color = vec3(0.78, 0.76, 0.68);

uniform float dirt_start = 3.0;
uniform float dirt_range = 8.0;
uniform float snow_start = 9.0;
uniform float snow_end = 12.5;
uniform float rock_slope_low = 0.18;
uniform float rock_slope_high = 0.38;
// Mud trail half width in metres; 0 disables the mud ribbon.
uniform float trail_half_width = 1.7;
// Street road half width in metres; 0 disables the asphalt ribbon.
uniform float road_half_width = 3.0;

uniform vec3 wet_color : source_color = vec3(0.16, 0.14, 0.10);
uniform float wet_bank_width = 0.05;
uniform float wet_roughness = 0.26;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
// UV.x = mud trail route field value, UV.y = its gradient magnitude (1/m).
varying vec2 v_trail;
// CUSTOM0.x = road route field value, CUSTOM0.y = its gradient magnitude.
varying vec4 v_road;
// UV2.x = stream water level minus ground height (m; + under water, 0 at the
// waterline, large negative far from any stream). UV2.y = stream distance.
varying vec2 v_stream;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Two octaves is enough for soft variation and stays cheap on mobile GPUs.
float fbm2(vec2 p) {
	return value_noise(p) * 0.65 + value_noise(p * 2.03 + vec2(13.1, 7.7)) * 0.35;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_trail = UV;
	v_road = CUSTOM0;
	v_stream = UV2;
}

void fragment() {
	vec3 n = normalize(v_world_normal);
	float slope = 1.0 - n.y;
	float h = v_world_pos.y;
	vec2 wp = v_world_pos.xz;

	// Broad patches (~20 m) and mid-scale grain (~1 m), plus a fine detail layer.
	float patch = fbm2(wp * 0.05);
	float grain = fbm2(wp * 0.9);
	float fine = value_noise(wp * 6.0);
	// Small UV wobble breaks up visible texture repetition at no extra fetch.
	vec2 wob = (vec2(patch, grain) - 0.5) * 0.42;

	// Region weights.
	float dirt_t = smoothstep(dirt_start - 1.5, dirt_start + dirt_range * 0.65, h + (patch - 0.5) * 5.0);
	float rock_t = smoothstep(rock_slope_low, rock_slope_high, slope + (patch - 0.5) * 0.08);
	float snow_t = clamp(smoothstep(snow_start, snow_end, h + (patch - 0.5) * 2.5)
		* (1.0 - smoothstep(0.12, 0.26, slope)), 0.0, 1.0);

	// Photographic ground layers (CC0 PolyHaven textures), each tinted per region.
	vec3 g_tex = texture(grass_tex, wp / grass_tile + wob).rgb * grass_tint;
	vec3 d_tex = texture(dirt_tex, wp / dirt_tile + wob.yx * 0.8).rgb * dirt_tint;
	vec3 r_tex = texture(rock_tex, wp / rock_tile + wob * 0.6).rgb * rock_tint;

	vec3 grass_c = mix(grass_color, g_tex, tex_amount);
	vec3 dirt_c = mix(dirt_color, d_tex, tex_amount);
	vec3 rock_c = mix(rock_color, r_tex, tex_amount);

	// Grass low down, forest floor higher up; noise breaks the bands organically.
	vec3 col = mix(grass_c, dirt_c, dirt_t);
	// Stray dirt / grass patches so the boundary reads as mossy forest edge.
	float mottle = smoothstep(0.52, 0.78, grain * 0.55 + patch * 0.55);
	col = mix(col, dirt_c, mottle * 0.30 * smoothstep(0.02, 0.35, dirt_t) * (1.0 - rock_t));
	col = mix(col, rock_c, rock_t);

	// Thin snow dusting on the highest, flattest peaks.
	vec3 snow_c = snow_color * (0.94 + 0.10 * fine);
	col = mix(col, snow_c, snow_t);

	// Broad warm/cool variation and surface grain so hills do not look plastic.
	col *= 0.86 + 0.26 * patch;
	col *= 0.94 + 0.12 * grain;

	// Mud single-track ribbon along the zero contour of the trail field.
	// Distance in metres = |field| / |gradient|; the edge wobbles with grain.
	float trail_t = 0.0;
	float trail_rut = 0.0;
	float trail_center = 0.0;
	if (trail_half_width > 0.001) {
		float t_grad = max(v_trail.y, 0.0001);
		float t_dist = abs(v_trail.x) / t_grad;
		float edge = (grain - 0.5) * 1.6 + (fine - 0.5) * 0.5;
		trail_t = 1.0 - smoothstep(trail_half_width - 0.7, trail_half_width + 0.9, t_dist + edge);
		// Two churned wheel ruts either side of the centre, glossy when wet.
		trail_rut = (1.0 - smoothstep(0.10, 0.45, abs(t_dist - 0.62))) * trail_t;
		vec3 m_tex = texture(mud_tex, wp / mud_tile + wob * 0.5).rgb * mud_tint;
		vec3 mud = mix(mud_color, m_tex, tex_amount);
		mud *= 0.86 + 0.20 * grain;
		mud *= 1.0 - 0.26 * trail_rut;
		trail_center = 1.0 - smoothstep(0.15, 0.8, t_dist);
		mud = mix(mud, mud * 1.22 + vec3(0.02, 0.015, 0.008), trail_center * 0.30);
		col = mix(col, mud, trail_t);
	}

	// Asphalt street ribbon along the road field's zero contour.
	float road_t = 0.0;
	if (road_half_width > 0.001) {
		float r_grad = max(v_road.y, 0.0001);
		float r_dist = abs(v_road.x) / r_grad;
		float r_edge = (grain - 0.5) * 0.9 + (fine - 0.5) * 0.35;
		road_t = 1.0 - smoothstep(road_half_width - 0.3, road_half_width + 0.5, r_dist + r_edge);
		// Dirt verge creeping in at the road edges, keeping the asphalt embedded.
		float verge = smoothstep(road_half_width - 0.75, road_half_width + 0.10, r_dist + r_edge);
		vec3 a_tex = texture(asphalt_tex, wp / asphalt_tile + wob * 0.30).rgb * asphalt_tint;
		vec3 asphalt = mix(road_color, a_tex, tex_amount);
		asphalt *= 0.88 + 0.20 * patch;
		// Darker wheel tracks: two damp polished lanes either side of centre.
		float tyres = (1.0 - smoothstep(0.0, 0.50, abs(r_dist - 1.25))) * 0.16;
		asphalt *= 1.0 - tyres;
		// Worn, patchy centre stripe (paint over the asphalt texture).
		float centre = 1.0 - smoothstep(0.045, 0.105, r_dist);
		float wear = smoothstep(0.38, 0.66, grain * 0.65 + patch * 0.45 + fine * 0.10) * 0.78;
		asphalt = mix(asphalt, road_line_color * (0.82 + 0.20 * fine), centre * wear);
		// Ragged dirt shoulders blending into the grass.
		vec3 shoulder = mix(dirt_c, dirt_c * 0.72, 0.35 * grain);
		asphalt = mix(asphalt, shoulder, verge * 0.62);
		col = mix(col, asphalt, road_t);
	}

	// Stream wading: darken the riverbed and the wet banks just above the
	// waterline, with a smooth pebbly band under the water. v_stream.x is the
	// water level minus ground height (+ under water, large negative on dry
	// land far from streams), so the wet band is where it lies above
	// -wet_bank_width — dry terrain far from water (e.g. -50) must stay dry.
	float wet = smoothstep(-wet_bank_width, 0.0, v_stream.x);
	float under = smoothstep(0.0, 0.22, v_stream.x);
	if (wet > 0.001) {
		vec3 w_tex = texture(wet_tex, wp / wet_tile + wob).rgb * wet_tint;
		vec3 wet_base = mix(wet_color, w_tex, tex_amount);
		vec3 wet_col = wet_base * (0.78 + 0.30 * grain);
		col = mix(col, mix(wet_col, wet_base * 0.72 + vec3(0.02, 0.055, 0.05), under), wet * 0.90);
		col *= 1.0 - 0.24 * under;
	}
	ALBEDO = col;
	float rough = mix(mix(0.94, 0.86, rock_t), 0.90, trail_t);
	rough = mix(rough, 0.42, trail_rut * 0.75);
	rough = mix(rough, 0.84 + 0.08 * fine - 0.10 * patch, road_t);
	rough = mix(rough, 0.92, snow_t);
	rough = mix(rough, wet_roughness, wet);
	ROUGHNESS = rough;
	float spec = mix(0.16, 0.32, trail_rut * 0.5);
	spec = mix(spec, 0.34, road_t);
	SPECULAR = mix(spec, 0.44, wet);
}
