shader_type sky;
// Procedural day-night sky: vertical gradient, dynamic horizon haze, warm sun
// disc and halo, soft moon disc with subtle surface shading, and a twinkling
// procedural star field that fades in at night. All colours and intensities are
// driven by scripts/world/day_night_cycle.gd; directions point TOWARD each body.

uniform vec3 sun_dir = vec3(-0.68, 0.45, 0.3);
uniform vec3 moon_dir = vec3(0.68, -0.45, -0.3);

uniform vec3 zenith_color : source_color = vec3(0.16, 0.38, 0.74);
uniform vec3 horizon_color : source_color = vec3(0.62, 0.78, 0.95);
uniform vec3 ground_color : source_color = vec3(0.30, 0.34, 0.38);
// Haze band hugging the horizon; sun_haze_color tints the side facing the sun.
uniform vec3 haze_color : source_color = vec3(0.88, 0.92, 0.97);
uniform vec3 sun_haze_color : source_color = vec3(1.0, 0.78, 0.55);
uniform vec3 sun_color : source_color = vec3(1.0, 0.92, 0.78);
uniform vec3 moon_color : source_color = vec3(0.80, 0.87, 1.0);

uniform float sky_curve = 0.42;
uniform float haze_strength = 0.55;
uniform float haze_width = 8.0;
uniform float sun_haze = 0.8;
uniform float sun_intensity = 1.0;
uniform float moon_intensity = 0.0;
uniform float star_intensity = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// One star per grid cell on a stereographic projection of the upper sky.
vec3 star_layer(vec2 p, float scale, float density, float size, float seed) {
	vec2 sp = p * scale + vec2(seed, seed * 1.37);
	vec2 id = floor(sp);
	vec2 f = fract(sp) - 0.5;
	float h = hash21(id + seed);
	if (h > density) {
		return vec3(0.0);
	}
	float h2 = hash21(id + seed + 7.31);
	vec2 off = (vec2(hash21(id + seed + 1.7), hash21(id + seed + 4.3)) - 0.5) * 0.72;
	float d = length(f - off);
	float core = smoothstep(size, 0.0, d);
	float twinkle = 0.72 + 0.28 * sin(TIME * (1.1 + h2 * 2.6) + h2 * 37.0);
	float bright = 0.35 + 0.65 * h2 * h2;
	vec3 tint = mix(vec3(0.72, 0.84, 1.0), vec3(1.0, 0.88, 0.72), hash21(id + seed + 9.1));
	return tint * (core * core * twinkle * bright);
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	vec3 sdir = normalize(sun_dir);
	vec3 mdir = normalize(moon_dir);

	// Base gradient from the horizon colour up to the zenith colour.
	float up = clamp(dir.y, 0.0, 1.0);
	vec3 col = mix(horizon_color, zenith_color, pow(up, sky_curve));
	float below = smoothstep(0.0, -0.18, dir.y);
	col = mix(col, ground_color, below);

	// Stars (background pass only; the radiance cubemap skips them).
	if (!AT_CUBEMAP_PASS && star_intensity > 0.001) {
		float star_fade = smoothstep(0.015, 0.16, dir.y) * star_intensity;
		if (star_fade > 0.001) {
			vec2 sp = dir.xz / (1.0 + up);
			vec3 stars = star_layer(sp, 36.0, 0.32, 0.085, 3.0);
			stars += star_layer(sp, 64.0, 0.36, 0.080, 17.0) * 0.62;
			stars += star_layer(sp, 108.0, 0.34, 0.085, 41.0) * 0.38;
			col += stars * star_fade;
		}
	}

	// Dynamic horizon haze: a band hugging the horizon, warmest toward the sun.
	vec2 flat_dir = normalize(dir.xz + vec2(0.00001, 0.00002));
	vec2 flat_sun = normalize(sdir.xz + vec2(0.00001, 0.00002));
	float warm_side = pow(max(dot(flat_dir, flat_sun), 0.0), 3.0);
	float band = exp(-abs(dir.y) * haze_width);
	vec3 hz = mix(haze_color, sun_haze_color, warm_side * sun_haze);
	col = mix(col, hz, clamp(band * haze_strength, 0.0, 1.0));

	// Warm sun disc and soft glow.
	if (sun_intensity > 0.001) {
		float ang = acos(clamp(dot(dir, sdir), -1.0, 1.0));
		float disc = 1.0 - smoothstep(0.009, 0.014, ang);
		float halo = exp(-ang * 20.0) * 0.75 + exp(-ang * 5.0) * 0.22;
		float vis = smoothstep(-0.015, 0.03, dir.y);
		vec3 disc_col = mix(sun_color, vec3(1.0, 0.96, 0.86), 0.45);
		col += (disc_col * disc * 4.5 + sun_color * halo * 0.55) * sun_intensity * vis;
	}

	// Soft moon disc with halo and subtle surface shading.
	if (moon_intensity > 0.001) {
		float ang = acos(clamp(dot(dir, mdir), -1.0, 1.0));
		float radius = 0.030;
		float disc = 1.0 - smoothstep(radius * 0.84, radius, ang);
		float halo = exp(-ang * 12.0) * 0.22 + exp(-ang * 3.0) * 0.05;
		float vis = smoothstep(-0.015, 0.03, dir.y);
		vec3 mcol = moon_color;
		if (!AT_CUBEMAP_PASS) {
			vec3 mup = abs(mdir.y) < 0.98 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
			vec3 mx = normalize(cross(mup, mdir));
			vec3 my = cross(mdir, mx);
			vec2 muv = vec2(dot(dir, mx), dot(dir, my)) / radius;
			float rr = clamp(length(muv), 0.0, 1.0);
			float limb = sqrt(max(0.0, 1.0 - rr * rr));
			float maria = 0.68 + 0.32 * value_noise2(muv * 2.3 + vec2(3.1, 7.7));
			float craters = 0.88 + 0.12 * smoothstep(0.5, 0.82, value_noise2(muv * 5.0 + vec2(9.0, 2.0)));
			mcol = moon_color * (0.52 + 0.48 * limb) * maria * craters;
		}
		col += (mcol * disc * 1.45 + moon_color * halo) * moon_intensity * vis;
	}

	COLOR = col;
}
