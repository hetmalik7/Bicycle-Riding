shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, specular_schlick_ggx;

// Stream water: translucent sheet laid at each stream's water level. The mesh
// UV.x carries the water depth (m, 0 at the bank) and UV.y the distance from
// the stream centre in half-widths. Ripples are two scrolling sine layers
// driven by TIME and world position, so neighbouring chunks line up and the
// water keeps moving without any per-chunk setup.

uniform vec3 shallow_color : source_color = vec3(0.30, 0.52, 0.47);
uniform vec3 deep_color : source_color = vec3(0.07, 0.22, 0.30);
uniform vec3 foam_color : source_color = vec3(0.86, 0.93, 0.92);
uniform float flow_speed = 0.55;
uniform float wave_scale = 1.0;
uniform float wave_strength = 0.30;
uniform float ripple_strength = 0.14;
uniform float alpha_shallow = 0.38;
uniform float alpha_deep = 0.88;
uniform float depth_full = 0.55;
uniform float roughness = 0.06;
uniform float specular = 0.62;

varying vec3 v_world_pos;
varying float v_depth;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_depth = UV.x;
}

// Height of the rippled surface at p; sum of a few directional waves so the
// normal can be taken from finite differences below.
float wave_height(vec2 p, float t) {
	vec2 q = p * wave_scale;
	float h = sin(q.x * 1.35 + q.y * 0.45 + t * 1.7) * 0.50;
	h += sin(q.y * 2.15 - q.x * 0.55 - t * 1.25 + 1.3) * 0.30;
	h += sin((q.x + q.y) * 3.10 + t * 2.30 + 0.4) * 0.20;
	h += sin((q.x - q.y * 1.4) * 5.30 - t * 2.90 + 2.1) * 0.12;
	return h;
}

void fragment() {
	vec2 wp = v_world_pos.xz;
	float t = TIME * flow_speed;
	// A steady drift makes the ripples travel across the surface.
	vec2 drift = vec2(0.35, -0.22) * TIME * flow_speed;

	float e = 0.12;
	float h0 = wave_height(wp + drift, t);
	float hx = wave_height(wp + drift + vec2(e, 0.0), t);
	float hz = wave_height(wp + drift + vec2(0.0, e), t);
	// Surface gradient -> perturbed up normal (world space, the sheet is level).
	vec3 n = normalize(vec3((h0 - hx) / e * wave_strength * 0.25, 1.0, (h0 - hz) / e * wave_strength * 0.25));
	vec2 jitter = vec2(
		wave_height(wp * 2.3 + drift * 1.4, t * 1.3),
		wave_height(wp * 2.3 - drift * 0.9 + 17.0, t * 1.1)) * ripple_strength;
	n = normalize(n + vec3(jitter.x, 0.0, jitter.y));

	float depth_t = clamp(v_depth / depth_full, 0.0, 1.0);
	float shore = smoothstep(0.0, 0.14, v_depth);

	// Faint foam streaks near the banks and on wave crests.
	float crest = smoothstep(0.55, 1.0, h0) * (1.0 - depth_t);
	float bank_foam = (1.0 - smoothstep(0.03, 0.16, v_depth)) * smoothstep(0.05, 0.22, v_depth);
	float foam = clamp(crest * 0.35 + bank_foam * 0.55, 0.0, 0.6);

	vec3 col = mix(shallow_color, deep_color, depth_t);
	col = mix(col, foam_color, foam * 0.55);
	col *= 0.9 + 0.2 * (h0 * 0.5 + 0.5);

	ALBEDO = col;
	ALPHA = mix(alpha_shallow, alpha_deep, depth_t) * shore + foam * 0.25;
	ROUGHNESS = roughness;
	SPECULAR = specular;
	METALLIC = 0.0;
	NORMAL = n;
}
