// Crusoe: voxel island terrain. Built on VoxelRacing's voxel_model shader
// (sRGB vertex colour -> linear, baked vertex AO, per-voxel bevel that fades
// out with distance) with tropical additions: large-scale colour variation
// per material, a fine "micro voxel" speckle on faces, wet sand at the
// waterline and animated caustics on everything under the sea.
// UV.x = material id (TerrainData). Faces are greedy-merged quads, so the
// per-voxel random, colour jitter and bevel are derived from world position.
shader_type spatial;
render_mode depth_draw_opaque, cull_back, specular_schlick_ggx;

global uniform float wave_height;
global uniform float storm;

uniform float bevel = 0.22;
uniform float voxel = 0.5;

varying vec3 w_pos;
varying vec3 w_nrm;

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float caustic(vec2 p, float t) {
	// two drifting cell patterns, sharpened where they overlap
	vec2 q = p * 0.9;
	float c1 = abs(sin(q.x + sin(q.y * 1.3 + t * 0.9) * 1.1 + t * 0.4));
	float c2 = abs(sin(q.y * 1.1 + sin(q.x * 0.9 - t * 0.7) * 1.2 - t * 0.5));
	float c3 = abs(sin((q.x + q.y) * 0.7 + sin(q.x * 1.7 + t) * 0.8));
	float c = min(min(c1, c2), c3);
	return pow(1.0 - c, 8.0);
}

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = NORMAL;
}

void fragment() {
	int m = int(UV.x + 0.5);
	vec3 c = to_linear(COLOR.rgb);
	vec3 n = normalize(w_nrm);
	bool top = n.y > 0.5;
	// voxel cell this fragment belongs to
	vec3 cell = floor((w_pos - n * 0.25 * voxel) / voxel);
	float rnd = hash13(cell + 0.37);
	// per-voxel brightness jitter (was baked per vertex before greedy meshing)
	c *= 1.0 + (rnd - 0.5) * (m == 1 ? 0.06 : 0.16);
	float macro = vnoise(w_pos.xz / 23.0) * 0.65 + vnoise(w_pos.xz / 7.0) * 0.35;
	float rough = 0.9;
	if (m == 2) { // grass: lush to sun-dried, sides slightly darker
		vec3 lush = vec3(0.07, 0.33, 0.04);
		vec3 dry = vec3(0.32, 0.4, 0.07);
		vec3 g = mix(lush, dry, smoothstep(0.35, 0.85, macro));
		c = mix(c, g * (0.85 + 0.3 * rnd), 0.55);
		if (!top) c *= 0.82;
		// sand showing through near the beach
		c = mix(c, vec3(0.75, 0.62, 0.42), smoothstep(2.6, 1.8, w_pos.y) * 0.35);
	} else if (m == 1) { // sand: warm white with drifts
		c *= 0.94 + 0.12 * macro;
		rough = 0.95;
	} else if (m == 4 || m == 5) {
		c *= 0.86 + 0.28 * macro;
	} else if (m >= 6 && m <= 8) { // coral: a little emissive-looking saturation
		c *= 0.9 + 0.25 * rnd;
	} else if (m == 9) { // iron: rusty speckles in rock
		float s = hash13(floor(w_pos * 6.0));
		c = mix(vec3(0.21, 0.19, 0.17), c, step(0.45, s));
	} else if (m == 10) {
		rough = 0.5;
	}
	// micro voxels: 1/8 voxel speckle on every face
	vec3 mp = floor(w_pos * (8.0 / voxel) + n * 0.01);
	float mic = hash13(mp);
	c *= 0.95 + 0.1 * mic;
	if (m == 1) c *= 1.0 + 0.12 * step(0.93, mic);  // sparkling grains
	// wet sand / rock at the waterline
	float wl = 0.15 + wave_height * 0.35;
	float wet = 1.0 - smoothstep(wl, wl + 0.7, w_pos.y);
	wet *= (m == 1 || m == 4 || m == 5) ? 1.0 : 0.4;
	c *= 1.0 - 0.38 * wet;
	rough = mix(rough, 0.35, wet * step(-0.05, w_pos.y));
	// under the sea: caustics, fading with depth
	if (w_pos.y < 0.0) {
		float depth = -w_pos.y;
		float k = caustic(w_pos.xz * 1.1, TIME * 1.3) + caustic(w_pos.xz * 0.6 + 3.1, TIME * 0.9) * 0.6;
		float fade = exp(-depth * 0.18) * (1.0 - storm * 0.7) * (top ? 1.0 : 0.5);
		c *= 1.0 + k * 1.4 * fade;
	}
	// bevel: each voxel reads as a block up close
	// position inside the voxel face, from world position
	vec3 lp = fract(w_pos / voxel);
	vec3 an = abs(n);
	vec2 fc = an.x > 0.5 ? lp.yz : (an.y > 0.5 ? lp.xz : lp.xy);
	vec2 e2 = min(fc, 1.0 - fc);
	float edge = min(e2.x, e2.y);
	float px = length(fwidth(w_pos)) / voxel;
	float show = 1.0 - smoothstep(0.08, 0.35, px);
	// flat ground (sand, grass tops) reads as tiles with a full bevel: soften it
	if (top && (m == 1 || m == 2 || m == 11)) show *= 0.25;
	c *= 1.0 - bevel * show * (1.0 - smoothstep(0.0, 0.07, edge));
	c *= 1.0 + 0.05 * show * smoothstep(0.05, 0.1, edge) * (1.0 - smoothstep(0.12, 0.2, edge));
	ALBEDO = c;
	AO = COLOR.a;
	AO_LIGHT_AFFECT = 0.6;
	ROUGHNESS = rough;
	SPECULAR = 0.3;
}
