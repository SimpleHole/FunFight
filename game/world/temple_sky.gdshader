shader_type sky;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(126.7, 315.1))) * 43758.5453);
}

float cloud(vec2 p) {
	vec2 cell = floor(p);
	vec2 f = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	return mix(mix(hash(cell), hash(cell + vec2(1, 0)), f.x),
		mix(hash(cell + vec2(0, 1)), hash(cell + vec2(1, 1)), f.x), f.y);
}

void sky() {
	vec3 direction = normalize(EYEDIR);
	vec2 coord = direction.xz / (0.34 + abs(direction.y));
	vec3 moon_direction = normalize(vec3(0.38, 0.24, -1.0));
	float moon_distance = distance(direction, moon_direction);
	float moon = 1.0 - smoothstep(0.035, 0.039, moon_distance);
	float glow = exp(-moon_distance * 11.0);
	float horizon = exp(-abs(direction.y + 0.025) * 4.7);
	vec3 color = mix(vec3(0.013, 0.019, 0.034), vec3(0.112, 0.145, 0.19), horizon);
	color += vec3(0.28, 0.42, 0.59) * glow * 0.43;
	vec2 p = coord * 3.6 + vec2(TIME * 0.009, -TIME * 0.004);
	float clouds = cloud(p) * 0.60 + cloud(p * 2.2) * 0.26 + cloud(p * 4.7) * 0.14;
	float cloudy = smoothstep(0.43, 0.76, clouds) * smoothstep(-0.13, 0.22, direction.y);
	float crater = cloud(direction.xy * 165.0) * 0.32;
	COLOR = mix(color, color * 0.54 + vec3(0.028, 0.033, 0.039), cloudy)
		+ vec3(0.95, 0.93, 0.81) * moon * (1.0 - crater) * (1.0 - cloudy * 0.8);
}
