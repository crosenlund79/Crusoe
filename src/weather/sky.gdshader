// Crusoe: tropical sky. Day / golden hour / night gradient from the sun's
// height, a sun disk with glow, drifting cumulus (fbm on a cloud plane) whose
// cover, darkness and speed follow the weather, an overcast storm deck,
// lightning flashes and a few stars at night.
shader_type sky;
render_mode use_half_res_pass;

global uniform vec2 wind_dir;
global uniform float storm;
global uniform float ocean_time;

uniform float cloud_cover = 0.25;
uniform float flash = 0.0;
uniform vec3 day_zenith : source_color = vec3(0.16, 0.42, 0.85);
uniform vec3 day_horizon : source_color = vec3(0.66, 0.84, 0.95);
uniform vec3 dusk_horizon : source_color = vec3(1.0, 0.62, 0.36);
uniform vec3 night_zenith : source_color = vec3(0.01, 0.02, 0.06);
uniform vec3 night_horizon : source_color = vec3(0.05, 0.08, 0.15);
uniform vec3 storm_zenith : source_color = vec3(0.2, 0.23, 0.26);
uniform vec3 storm_horizon : source_color = vec3(0.38, 0.42, 0.44);

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1.0, 0.0)), f.x), mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(1.7, 9.2);
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 d = EYEDIR;
	vec3 sun = LIGHT0_DIRECTION;
	float sun_h = sun.y;
	float day = smoothstep(-0.12, 0.25, sun_h);
	float dusk = (1.0 - smoothstep(0.05, 0.4, sun_h)) * smoothstep(-0.15, 0.02, sun_h);
	float up = clamp(d.y, 0.0, 1.0);
	float hz = pow(1.0 - up, 3.0);
	vec3 zen = mix(night_zenith, day_zenith, day);
	vec3 hor = mix(night_horizon, day_horizon, day);
	float toward_sun = pow(max(dot(normalize(d.xz + 0.0001), normalize(sun.xz + 0.0001)), 0.0), 3.0);
	hor = mix(hor, dusk_horizon, dusk * (0.45 + 0.55 * toward_sun));
	float s = clamp(storm, 0.0, 1.0);
	zen = mix(zen, storm_zenith * (0.25 + 0.75 * day), s);
	hor = mix(hor, storm_horizon * (0.25 + 0.75 * day), s);
	vec3 col = mix(zen, hor, hz);
	// below the horizon: hazy sea-coloured glow (hidden by the ocean anyway)
	if (d.y < 0.0) {
		col = mix(hor, hor * vec3(0.5, 0.62, 0.7), smoothstep(0.0, -0.3, d.y));
	}
	// sun
	float sd = dot(d, sun);
	float disk = smoothstep(0.99955, 0.9997, sd);
	float glow = pow(max(sd, 0.0), 180.0) * 0.8 + pow(max(sd, 0.0), 12.0) * 0.25;
	vec3 sun_col = mix(vec3(1.0, 0.55, 0.3), vec3(1.0, 0.96, 0.88), smoothstep(0.0, 0.4, sun_h));
	float sun_vis = (1.0 - s * 0.95) * smoothstep(-0.05, 0.02, sun_h);
	if (!AT_CUBEMAP_PASS) {
		col += sun_col * disk * 14.0 * sun_vis;
	}
	col += sun_col * glow * sun_vis * (0.6 + dusk);
	// stars
	if (!AT_CUBEMAP_PASS && d.y > 0.0) {
		vec2 sp = d.xz / (d.y + 0.3) * 120.0;
		float st = step(0.996, hash12(floor(sp))) * (1.0 - day) * (1.0 - s);
		col += vec3(st) * 0.8;
	}
	// clouds on a plane
	if (d.y > 0.0) {
		vec2 uv = d.xz / (d.y + 0.08) * 1.6;
		vec2 drift = wind_dir * ocean_time * (0.004 + 0.02 * s);
		float cov = clamp(cloud_cover, 0.0, 1.0);
		float n = fbm(uv + drift);
		float n2 = fbm(uv * 2.2 - drift * 1.7 + 4.0);
		float dens = smoothstep(1.0 - cov * 0.85 - 0.12, 1.15 - cov * 0.55, n * 0.85 + n2 * 0.3);
		dens *= smoothstep(0.0, 0.12, d.y);
		// light from the sun side, darker bellies, golden edges at dusk
		float lit = clamp(0.55 + 0.6 * (fbm(uv + drift + sun.xz * 0.06) - n) * 4.0, 0.0, 1.0);
		vec3 cloud_lit = mix(vec3(1.0), sun_col, dusk * 0.7) * (0.25 + 0.75 * day);
		vec3 cloud_dark = mix(vec3(0.55, 0.6, 0.68), vec3(0.18, 0.2, 0.23), s) * (0.15 + 0.85 * day);
		vec3 cc = mix(cloud_dark, cloud_lit, lit * (1.0 - s * 0.75));
		cc += sun_col * pow(max(sd, 0.0), 30.0) * 0.6 * (1.0 - s) * day;
		col = mix(col, cc, dens * (0.85 + 0.15 * s));
		// storm deck: everything above is a low, heavy overcast
		float deck = s * smoothstep(0.0, 0.25, d.y);
		vec3 deck_col = mix(vec3(0.3, 0.33, 0.36), vec3(0.17, 0.19, 0.21), n) * (0.2 + 0.8 * day);
		col = mix(col, deck_col, deck * 0.85);
	}
	col += vec3(0.75, 0.8, 1.0) * flash * 2.5 * smoothstep(-0.05, 0.3, d.y);
	COLOR = col;
}
