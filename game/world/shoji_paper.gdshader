shader_type spatial;
render_mode diffuse_burley;

uniform vec4 paper : source_color = vec4(0.39, 0.23, 0.13, 1.0);
uniform float backlight : hint_range(0.0, 2.0) = 0.0;

varying vec3 world_point;

float grain(vec2 p) {
	vec2 cell = floor(p);
	vec2 f = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	vec4 h = vec4(dot(cell, vec2(19.31, 137.17))) + vec4(0.0, 19.31, 137.17, 156.48);
	vec4 n = fract(sin(h) * 43758.5453);
	return mix(mix(n.x, n.y, f.x), mix(n.z, n.w, f.x), f.y);
}

void vertex() {
	world_point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world_point.xy;
	float fibre = grain(p * vec2(120.0, 32.0));
	float stains = grain(p * vec2(5.4, 7.3));
	float cell_glow = exp(-pow((fract(p.x * 0.482) - 0.5) * 2.9, 2.0));
	float vertical = exp(-pow((p.y - 1.42) * 1.8, 2.0));
	ALBEDO = paper.rgb * (0.68 + stains * 0.25 + fibre * 0.18);
	EMISSION = vec3(0.92, 0.42, 0.16) * backlight * (0.18 + cell_glow * vertical * 0.82)
		* (0.80 + stains * 0.30 + fibre * 0.08);
	ROUGHNESS = 0.92;
}
