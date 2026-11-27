// Crusoe: the ocean. Gerstner waves (same model as OceanWaves.gd) on a
// camera-centred grid whose spacing grows to the horizon; waves shrink in
// shallow water (seabed height map from the terrain). Colour: refraction of
// the scene through the surface with turquoise absorption along the view
// path, scattering that runs from lagoon turquoise to deep ocean blue with
// seabed depth, sky reflection from the engine's PBR (low roughness), and
// foam at the shoreline, on the reef crest and on wind-driven whitecaps.
shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_disabled, specular_schlick_ggx;

global uniform float wave_height;
global uniform float wind_strength;
global uniform float storm;
global uniform float ocean_time;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear;
uniform sampler2D seabed_map : filter_linear, repeat_disable;
uniform sampler2D foam_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D ripple_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform vec2 map_origin = vec2(-176.0);
uniform vec2 map_size = vec2(352.0);
uniform vec3 shallow_color : source_color = vec3(0.12, 0.86, 0.8);
uniform vec3 mid_color : source_color = vec3(0.0, 0.58, 0.72);
uniform vec3 deep_color : source_color = vec3(0.0, 0.09, 0.26);
uniform vec3 storm_color : source_color = vec3(0.12, 0.2, 0.22);
uniform vec3 absorb = vec3(0.5, 0.11, 0.085);
uniform vec2 swell = vec2(-0.2, -1.0);

varying vec3 w_pos;
varying float v_depth;
varying float v_crest;
varying float v_far;

// [angle, wavelength, relative amplitude] - keep in step with OceanWaves.gd
const int NW = 6;
const float W_ANG[6] = float[](0.0, 0.42, -0.5, 1.0, -1.2, 1.9);
const float W_LEN[6] = float[](42.0, 23.0, 15.0, 9.0, 5.5, 3.2);
const float W_AMP[6] = float[](1.0, 0.62, 0.42, 0.26, 0.15, 0.08);

vec2 rot(vec2 v, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec2(c * v.x - s * v.y, s * v.x + c * v.y);
}

float seabed(vec2 xz) {
	vec2 uv = (xz - map_origin) / map_size;
	return textureLod(seabed_map, clamp(uv, vec2(0.001), vec2(0.999)), 0.0).r;
}

float depth_factor(float d) {
	return 0.25 + 0.75 * smoothstep(0.0, 7.0, d);
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float dist = length(wp.xz - CAMERA_POSITION_WORLD.xz);
	float spacing = 0.55 + 0.045 * dist;
	float d = max(0.0, -seabed(wp.xz));
	float df = depth_factor(d);
	vec2 base = normalize(swell);
	float q = mix(0.35, 0.85, clamp(wind_strength, 0.0, 1.0));
	vec3 disp = vec3(0.0);
	for (int i = 0; i < NW; i++) {
		vec2 dir = rot(base, W_ANG[i]);
		float k = 6.2831853 / W_LEN[i];
		float om = sqrt(9.81 * k);
		float a = wave_height * 0.5 * W_AMP[i];
		float ph = k * dot(dir, wp.xz) - om * ocean_time;
		float fade = smoothstep(W_LEN[i] * 0.6, W_LEN[i] * 0.3, spacing);
		disp.y += a * sin(ph);
		disp.xz += dir * q * a * cos(ph) * fade;
	}
	disp *= df;
	VERTEX += disp;
	w_pos = wp + disp;
	v_depth = d;
	v_crest = disp.y / max(wave_height * 0.5 * df, 0.05);
	v_far = smoothstep(150.0, 1400.0, dist);
}

vec3 wave_normal(vec2 xz, float df) {
	vec2 base = normalize(swell);
	vec2 g = vec2(0.0);
	for (int i = 0; i < NW; i++) {
		vec2 dir = rot(base, W_ANG[i]);
		float k = 6.2831853 / W_LEN[i];
		float om = sqrt(9.81 * k);
		float a = wave_height * 0.5 * W_AMP[i] * df;
		float ph = k * dot(dir, xz) - om * ocean_time;
		g += dir * (a * k * cos(ph));
	}
	return normalize(vec3(-g.x, 1.0, -g.y));
}

void fragment() {
	vec3 wp = w_pos;
	float df = depth_factor(v_depth);
	vec3 n = wave_normal(wp.xz, df);
	// ripples (two scrolling normal maps, stronger with wind)
	float w = clamp(wind_strength, 0.0, 1.2);
	vec2 drift = normalize(swell) * ocean_time;
	vec3 r1 = texture(ripple_tex, wp.xz * 0.045 + drift * 0.011).xyz * 2.0 - 1.0;
	vec3 r2 = texture(ripple_tex, wp.xz * 0.11 - drift.yx * 0.017).xyz * 2.0 - 1.0;
	vec2 rip = (r1.xy + r2.xy * 0.7) * (0.12 + 0.35 * w) * (1.0 - v_far);
	n = normalize(mix(n + vec3(rip.x, 0.0, rip.y), vec3(0.0, 1.0, 0.0), v_far * 0.5));
	vec3 vn = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	NORMAL = FRONT_FACING ? vn : -vn;

	// water thickness along the view ray, from the depth buffer
	float sd = texture(depth_tex, SCREEN_UV).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, sd, 1.0);
	vp.xyz /= vp.w;
	float thick = max(length(vp.xyz) - length(VERTEX), 0.0);
	// refraction: bend the lookup, but never pick up things in front of the water
	vec2 off = vn.xz * 0.045 * clamp(thick * 0.5, 0.0, 1.0);
	vec2 ruv = SCREEN_UV + off;
	float sd2 = texture(depth_tex, ruv).r;
	vec4 vp2 = INV_PROJECTION_MATRIX * vec4(ruv * 2.0 - 1.0, sd2, 1.0);
	vp2.xyz /= vp2.w;
	if (length(vp2.xyz) < length(VERTEX)) {
		ruv = SCREEN_UV;
	} else {
		thick = max(length(vp2.xyz) - length(VERTEX), 0.0);
	}
	vec3 refr = textureLod(screen_tex, ruv, 0.0).rgb;
	float wd = max(wp.y - seabed(wp.xz), 0.0);
	vec3 scatter = mix(shallow_color, mid_color, smoothstep(0.6, 4.5, wd));
	scatter = mix(scatter, deep_color, smoothstep(3.5, 9.5, wd));
	scatter = mix(scatter, storm_color, storm * 0.75);
	vec3 trans = exp(-absorb * thick * (1.0 + storm * 1.5));
	// the far ocean is all scattering (the depth buffer holds the sky there)
	// beyond the reef the bottom falls away into the abyss (the voxel seabed
	// ends at -10.5 m): fade it out so the deep ocean reads as bottomless
	trans *= (1.0 - smoothstep(5.0, 9.5, wd)) * (1.0 - v_far);
	float fres = pow(1.0 - clamp(dot(normalize(VIEW), vn), 0.0, 1.0), 5.0);

	// foam
	float t = ocean_time;
	float f1 = texture(foam_tex, wp.xz * 0.09 + vec2(t * 0.013, -t * 0.021)).r;
	float f2 = texture(foam_tex, wp.xz * 0.23 - vec2(t * 0.031, t * 0.017)).r;
	float fpat = f1 * 0.6 + f2 * 0.55;
	float shore = 1.0 - smoothstep(0.0, 0.5 + wave_height * 0.3, wd);
	float contact = 1.0 - smoothstep(0.0, 0.35, thick);
	float shore_band = smoothstep(0.35, 0.7, fpat + shore * 0.6) * shore + contact * smoothstep(0.3, 0.6, fpat) * 0.8;
	// lines of surf: foam that washes in with each wave near the beach
	float surf = smoothstep(0.55, 1.0, v_crest) * (1.0 - smoothstep(0.3, 1.6 + wave_height * 0.5, wd));
	surf *= smoothstep(0.4, 0.75, fpat);
	// whitecaps on crests when the wind is up
	float caps = smoothstep(0.5, 1.0, v_crest) * smoothstep(0.3, 0.85, w) * smoothstep(0.55, 0.85, fpat + 0.2 * w);
	caps += smoothstep(0.75, 0.95, fpat) * storm * 0.5;
	float foam = clamp(shore_band + surf + caps * (1.0 - v_far * 0.6), 0.0, 1.0);

	if (FRONT_FACING) {
		vec3 body = scatter * (1.0 - trans);
		ALBEDO = mix(body * (1.0 - fres), vec3(0.92, 0.95, 0.95), foam);
		EMISSION = refr * trans * (1.0 - fres) * (1.0 - foam);
		ROUGHNESS = mix(mix(0.03, 0.09, w), 0.75, foam);
		SPECULAR = 0.55;
	} else {
		// from below: the bright, wobbling underside of the surface
		ALBEDO = vec3(0.0);
		EMISSION = mix(refr, shallow_color * 0.5, 0.5) * 0.9;
		ROUGHNESS = 0.2;
		SPECULAR = 0.0;
	}
	ALPHA = 1.0;
}
