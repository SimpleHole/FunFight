shader_type canvas_item;
render_mode unshaded;

#include "res://game/world/weather_cycle.gdshaderinc"

uniform bool sheltered = false;
uniform float rain_strength : hint_range(0.0, 1.0) = 0.0;
varying float opacity;

void vertex() {
	opacity = COLOR.a;
}

float random_at(vec2 cell) {
	return fract(sin(dot(cell, vec2(81.792, 38.179))) * 43758.5453);
}

float raindrops(vec2 point, float time, float wind, float strength, float depth) {
	vec2 p = vec2((point.x - point.y * wind * 0.48) * (63.0 + 27.0 * depth),
		point.y * (8.0 + 6.0 * depth) - time * (15.0 + depth * 5.0));
	float column = floor(p.x);
	p.y += random_at(vec2(column, 2.4 + depth)) * 18.0;
	vec2 cell = floor(p);
	float seed = random_at(cell + depth * 11.0);
	float spawn = smoothstep(seed * 0.9, seed * 0.9 + 0.12, strength);
	vec2 f = fract(p);
	float position = mix(0.18, 0.82, random_at(cell + 4.2));
	float line = 1.0 - smoothstep(0.026, 0.084 + 0.023 * depth, abs(f.x - position));
	float head = smoothstep(0.29 + seed * 0.20, 0.67, f.y) * (1.0 - smoothstep(0.70, 0.87, f.y));
	return line * head * spawn * (0.42 + seed * 0.58);
}

vec2 wind_leaves(vec2 point, float time, float wind, float depth) {
	vec2 moved = vec2(point.x - time * (0.054 + depth * 0.04)
		- sin(point.y * 4.0 + time * 1.2) * wind * 0.092,
		point.y - time * (0.033 + depth * 0.027));
	vec2 p = moved * vec2(5.0 + depth * 2.3, 4.0 + depth * 2.3);
	vec2 cell = floor(p);
	float seed = random_at(cell + vec2(depth * 9.0, 46.0));
	vec2 center = vec2(0.24 + seed * 0.52, 0.24 + random_at(cell + 6.3) * 0.52);
	vec2 local = (fract(p) - center) * (47.0 - 10.0 * depth);
	float spin = time * (1.2 + seed) + seed * 50.0;
	local = mat2(vec2(cos(spin), sin(spin)), vec2(-sin(spin), cos(spin))) * local;
	local.x /= 0.42 + 0.58 * abs(sin(spin * 0.57 + seed));
	float segment = abs(local.y) + abs(local.x) * 1.24;
	float notch = step(0.29, local.y) * smoothstep(0.37, 0.63, abs(local.x)) * 0.3;
	float blade = 1.0 - smoothstep(0.73, 1.01, segment + notch);
	float stem = (1.0 - smoothstep(0.04, 0.17, abs(local.x)))
		* smoothstep(0.54, 0.75, local.y) * (1.0 - smoothstep(0.94, 1.22, local.y));
	float present = step(0.50 + depth * 0.15, seed);
	return vec2(max(blade, stem * 0.7) * present, seed);
}

float splashes(vec2 point, float time) {
	vec2 p = point * vec2(28.0, 27.0);
	vec2 cell = floor(p);
	float seed = random_at(cell + 24.7);
	float age = fract(time * (0.82 + seed * 0.91) + seed * 14.0);
	vec2 pos = (fract(p) - vec2(0.23 + seed * 0.5, 0.50)) * vec2(1.0, 2.7);
	float ring = 1.0 - smoothstep(0.022, 0.094, abs(length(pos) - age * 0.31));
	return ring * smoothstep(0.08, 0.24, age) * (1.0 - age) * step(0.56, seed);
}

void fragment() {
	float time = weather_time();
	float wind = breeze(time);
	float rain = rain_strength;
	float aspect = SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
	vec2 point = UV * vec2(aspect, 1.0);
	float edges = smoothstep(0.16, 0.66, abs(UV.x - 0.5) * 2.0);
	float exposure = sheltered ? mix(0.0, 0.52, edges) : 1.0;
	float wet = rain * exposure * 0.34;
	float streaks = 0.0;
	if (wet > 0.005) {
		streaks = raindrops(point, time, wind, wet, 0.23) * 0.20;
		streaks += raindrops(point, time, wind + 0.09, wet, 0.92) * 0.27;
		streaks += splashes(point, time) * smoothstep(0.76, 0.97, UV.y) * rain * exposure * 0.17;
		streaks *= smoothstep(0.0, 0.24, rain);
	}
	vec2 far_leaf = wind_leaves(point, time, wind, 0.2);
	vec2 near_leaf = wind_leaves(point + vec2(0.37, 0.24), time, wind, 0.83);
	float leaves = (far_leaf.x * 0.27 + near_leaf.x * 0.57) * mix(0.44, 0.91, exposure);
	float fleck = mix(0.67, 1.0, max(far_leaf.y, near_leaf.y));
	vec3 leaf_color = mix(vec3(0.32, 0.056, 0.025), vec3(0.83, 0.26, 0.080), fleck);
	float mist = wet * smoothstep(0.54, 0.84, UV.y) * 0.040;
	vec3 water_color = vec3(0.58, 0.68, 0.77);
	float alpha = clamp(leaves + streaks + mist, 0.0, 0.9);
	vec3 color = mix(water_color, leaf_color, leaves / max(leaves + streaks + mist, 0.001));
	COLOR = vec4(color, alpha * opacity);
}
