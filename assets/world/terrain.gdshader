shader_type spatial;
render_mode diffuse_burley;

// Lightweight terrain material: blends grass, dirt, cliff rock and thin snow
// caps from world height and slope, then paints two path networks on top:
// mud single-track trails and asphalt street roads. All noise is driven by
// world position so neighbouring chunks line up seamlessly.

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

uniform vec3 wet_color : source_color = vec3(0.30, 0.33, 0.34);
uniform float wet_bank_width = 0.85;
uniform float wet_roughness = 0.32;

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

	// Grass low down, dirt higher up; noise breaks the bands organically.
	float dirt_t = smoothstep(dirt_start - 1.5, dirt_start + dirt_range * 0.65, h + (patch - 0.5) * 5.0);
	vec3 col = mix(grass_color, dirt_color, dirt_t);

	// Cliff rock on steep faces, with a wobbling noise edge.
	float rock_t = smoothstep(rock_slope_low, rock_slope_high, slope + (patch - 0.5) * 0.08);
	vec3 rock = rock_color * (0.78 + 0.4 * grain);
	col = mix(col, rock, rock_t);

	// Thin snow caps on the highest, flatter peaks.
	float snow_t = smoothstep(snow_start, snow_end, h + (patch - 0.5) * 2.5) * (1.0 - smoothstep(0.12, 0.26, slope));
	col = mix(col, snow_color, clamp(snow_t, 0.0, 1.0));

	// Patchiness and subtle surface grain so smooth-shaded hills do not look plastic.
	col *= 0.84 + 0.32 * patch;
	col *= 0.92 + 0.16 * grain;
	col += (fine - 0.5) * 0.03;

	// Mud single-track ribbon along the zero contour of the trail field.
	// Distance in metres = |field| / |gradient|; the edge wobbles with grain.
	float trail_t = 0.0;
	float trail_rut = 0.0;
	if (trail_half_width > 0.001) {
		float t_grad = max(v_trail.y, 0.0001);
		float t_dist = abs(v_trail.x) / t_grad;
		float edge = (grain - 0.5) * 1.6 + (fine - 0.5) * 0.5;
		trail_t = 1.0 - smoothstep(trail_half_width - 0.7, trail_half_width + 0.9, t_dist + edge);
		// Two churned wheel ruts either side of the centre, glossy when wet.
		trail_rut = (1.0 - smoothstep(0.10, 0.45, abs(t_dist - 0.62))) * trail_t;
		vec3 mud = mud_color * (0.80 + 0.32 * grain + 0.10 * fine);
		mud *= 1.0 - 0.32 * trail_rut;
		mud = mix(mud, mud_color * 1.35, (1.0 - smoothstep(0.15, 0.8, t_dist)) * 0.25);
		col = mix(col, mud, trail_t);
	}

	// Asphalt street ribbon along the road field's zero contour.
	float road_t = 0.0;
	if (road_half_width > 0.001) {
		float r_grad = max(v_road.y, 0.0001);
		float r_dist = abs(v_road.x) / r_grad;
		float r_edge = (grain - 0.5) * 0.9 + (fine - 0.5) * 0.35;
		road_t = 1.0 - smoothstep(road_half_width - 0.3, road_half_width + 0.5, r_dist + r_edge);
		// Dirt verge creeping in at the road edges, keeping the asphalt dark.
		float verge = smoothstep(road_half_width - 0.55, road_half_width + 0.12, r_dist + r_edge);
		vec3 asphalt = road_color * (0.84 + 0.28 * grain) * (0.93 + 0.12 * patch);
		asphalt += (fine - 0.5) * 0.035;
		// Subtle dark wheel tracks and a worn, patchy centre stripe.
		float tyres = (1.0 - smoothstep(0.0, 0.45, abs(r_dist - 1.25))) * 0.12;
		asphalt *= 1.0 - tyres;
		float centre = 1.0 - smoothstep(0.035, 0.10, r_dist);
		float wear = smoothstep(0.40, 0.68, grain * 0.65 + patch * 0.45 + fine * 0.10) * 0.70;
		asphalt = mix(asphalt, road_line_color * (0.82 + 0.20 * fine), centre * wear);
		asphalt = mix(asphalt, dirt_color * (0.72 + 0.25 * grain), verge * 0.48);
		col = mix(col, asphalt, road_t);
	}

	// Stream wading: darken the riverbed and the wet banks just above the
	// waterline, with a smooth pebbly band under the water.
	float wet = 1.0 - smoothstep(-wet_bank_width, 0.0, v_stream.x);
	float under = smoothstep(0.0, 0.22, v_stream.x);
	if (wet > 0.001) {
		vec3 wet_tint = mix(wet_color, vec3(0.24, 0.27, 0.25), under);
		col = mix(col, col * 0.35 + wet_tint * (0.55 + 0.35 * grain), wet * 0.82);
		col *= 1.0 - 0.18 * under;
	}
	ALBEDO = col;
	float rough = mix(mix(0.95, 0.86, rock_t), 0.94, trail_t);
	rough = mix(rough, 0.55, trail_rut * 0.7);
	rough = mix(rough, 0.88 + 0.08 * fine, road_t);
	rough = mix(rough, wet_roughness, wet);
	ROUGHNESS = rough;
	float spec = mix(0.18, 0.34, trail_rut * 0.5);
	spec = mix(spec, 0.32, road_t);
	SPECULAR = mix(spec, 0.42, wet);
}
