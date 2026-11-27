class_name OceanWaves
extends RefCounted
## CPU copy of the ocean shader's wave model (keep both in step!): a sum of
## Gerstner waves around one swell direction rolling north into the bay.
## Used for swimming / bobbing; ignores the small horizontal displacement.

## [direction angle (rad), wavelength (m), relative amplitude]
const WAVES := [
	[0.0, 42.0, 1.0],
	[0.42, 23.0, 0.62],
	[-0.5, 15.0, 0.42],
	[1.0, 9.0, 0.26],
	[-1.2, 5.5, 0.15],
	[1.9, 3.2, 0.08],
]
const SWELL := Vector2(-0.2, -1.0)


## Shallow water damps the waves (seabed depth in metres, >= 0).
static func depth_factor(depth: float) -> float:
	return 0.25 + 0.75 * smoothstep(0.0, 7.0, depth)


static func height(x: float, z: float, t: float, wave_height: float, depth := 20.0) -> float:
	var base := SWELL.normalized()
	var y := 0.0
	for w in WAVES:
		var d := base.rotated(w[0])
		var k := TAU / float(w[1])
		var om := sqrt(9.81 * k)
		var a := wave_height * 0.5 * float(w[2])
		y += a * sin(k * (d.x * x + d.y * z) - om * t)
	return y * depth_factor(depth)
