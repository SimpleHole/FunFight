shader_type canvas_item;
render_mode unshaded;

void fragment() {
	vec2 uv = UV;
	float inset = 0.13;
	float left = uv.x - inset * (1.0 - uv.y);
	float right = 1.0 - uv.x - inset * uv.y;
	float mask = smoothstep(0.0, 0.009, min(left, right));
	float hot = exp(-dot((uv - vec2(0.48, 1.04)) * vec2(4.0, 2.5),
		(uv - vec2(0.48, 1.04)) * vec2(4.0, 2.5)));
	float noise = fract(sin(dot(floor(uv * vec2(190.0, 64.0)), vec2(12.9898, 78.233))) * 43758.5453);
	vec3 red = mix(vec3(0.17, 0.045, 0.040), vec3(0.61, 0.15, 0.11), hot * 0.87);
	red += (noise - 0.5) * 0.042;
	float rim = 1.0 - smoothstep(0.0, 0.033, 1.0 - uv.y);
	red = mix(red, vec3(0.66, 0.19, 0.12) + hot * vec3(0.22, 0.19, 0.11), rim);
	COLOR = vec4(red, mask);
}
