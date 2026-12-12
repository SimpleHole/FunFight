shader_type canvas_item;
render_mode unshaded;

uniform vec4 accent : source_color = vec4(0.72, 0.38, 0.24, 1.0);
uniform float hover : hint_range(0.0, 1.0) = 0.0;

float glow(vec2 at, vec2 center, vec2 spread) {
	vec2 offset = (at - center) / spread;
	return exp(-dot(offset, offset) * 2.0);
}

float rim(vec2 at, vec2 center, vec2 radius, float width) {
	float edge = abs(length((at - center) / radius) - 1.0);
	return 1.0 - smoothstep(width * 0.25, width, edge);
}

float glint(vec2 at, vec2 center) {
	vec2 offset = abs((at - center) * vec2(360.0, 474.0));
	return 1.0 - smoothstep(1.0, 3.0, offset.x + offset.y);
}

void fragment() {
	vec2 uv = UV;
	vec2 edge = min(uv, 1.0 - uv);
	float vignette = smoothstep(0.0, 0.16, edge.x) * smoothstep(0.0, 0.09, uv.y);
	float halo = glow(uv, vec2(0.5, 0.52), vec2(0.46, 0.63)) * 0.19;
	halo += glow(uv, vec2(0.50, 0.24), vec2(0.27, 0.32)) * 0.14;
	float arch = rim(uv, vec2(0.5, 0.49), vec2(0.38, 0.41), 0.013);
	arch *= (1.0 - smoothstep(0.64, 0.87, uv.y)) * 0.15;
	float floor_light = glow(uv, vec2(0.5, 0.957), vec2(0.43, 0.074)) * 0.21;
	float floor_rim = rim(uv, vec2(0.5, 0.945), vec2(0.34, 0.045), 0.074) * 0.29;
	floor_rim += rim(uv, vec2(0.5, 0.945), vec2(0.40, 0.052), 0.049) * 0.13;
	float shadow = glow(uv, vec2(0.52, 0.963), vec2(0.19, 0.021)) * 0.70;
	float shine = glint(uv, vec2(0.19, 0.26)) * (0.25 + 0.11 * sin(TIME * 1.9));
	shine += glint(uv, vec2(0.80, 0.57)) * (0.26 + 0.13 * sin(TIME * 1.6 + 2.4));
	shine += glint(uv, vec2(0.77, 0.16)) * 0.18;
	float light = (halo + arch + floor_light + floor_rim + shine) * vignette;
	float lower_edge = 1.0 - smoothstep(0.965, 1.0, uv.y);
	light *= 1.0 + hover * 0.30;
	vec3 tint = mix(accent.rgb * vec3(0.79, 0.73, 0.68), accent.rgb, smoothstep(0.46, 0.98, uv.y));
	vec3 staged = mix(tint, vec3(0.041, 0.026, 0.023), shadow * 0.9);
	COLOR = vec4(staged, max(light, shadow) * lower_edge * COLOR.a);
}
