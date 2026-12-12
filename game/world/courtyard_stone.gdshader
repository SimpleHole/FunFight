shader_type spatial;

uniform sampler2D stone_surface : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 stone : source_color = vec4(0.24, 0.21, 0.19, 1.0);

varying vec3 world_position;
varying vec3 world_normal;

float hash(vec2 point) {
	return fract(sin(dot(point, vec2(41.31, 289.57))) * 43758.5453);
}

float noise(vec2 point) {
	vec2 cell = floor(point);
	vec2 blend = smoothstep(vec2(0.0), vec2(1.0), fract(point));
	return mix(mix(hash(cell), hash(cell + vec2(1.0, 0.0)), blend.x),
		mix(hash(cell + vec2(0.0, 1.0)), hash(cell + 1.0), blend.x), blend.y);
}

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

void fragment() {
	vec2 position = abs(world_normal.y) > 0.5 ? world_position.xz :
		vec2(world_position.x + world_position.z, -world_position.y);
	vec2 tile = position * vec2(0.91, 1.44);
	tile.x += 0.5 * mod(floor(tile.y), 2.0);
	float chips = noise(position * 23.0);
	vec2 edges = min(fract(tile), 1.0 - fract(tile));
	float seam = min(edges.x, edges.y) + (chips - 0.5) * 0.019;
	float width = max(fwidth(seam), 0.004);
	float face = smoothstep(0.012 - width, 0.012 + width, seam);
	float bevel = smoothstep(0.017, 0.024, seam) - smoothstep(0.026, 0.044, seam);
	float flecks = noise(position * 38.0) * 0.24 + noise(position * 4.6) * 0.29;
	float variation = 0.65 + hash(floor(tile)) * 0.22 + flecks;
	float damp = smoothstep(0.39, 0.67, noise(position * 3.3));
	vec3 grain = texture(stone_surface, position * 1.17 + hash(floor(tile)) * 1.3).rgb;
	float stone_detail = clamp(0.66 + dot(grain, vec3(0.299, 0.587, 0.114)) * 3.8, 0.7, 1.45);
	vec3 surface = stone.rgb * (variation + bevel * 0.22) * stone_detail;
	surface *= mix(1.0, 0.62, damp);
	ALBEDO = mix(stone.rgb * 0.35, surface, face);
	ROUGHNESS = mix(0.94, 0.62 - damp * 0.35, face);
	SPECULAR = 0.36;
}
