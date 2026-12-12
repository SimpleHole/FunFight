shader_type canvas_item;
render_mode unshaded;

uniform sampler2D backdrop : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform vec2 panel_size = vec2(320.0, 180.0);
uniform float radius = 23.0;

void fragment() {
	float opacity = COLOR.a;
	vec2 half_size = panel_size * 0.5;
	vec2 edge = abs(UV * panel_size - half_size) - half_size + radius;
	float rounded = length(max(edge, 0.0)) + min(max(edge.x, edge.y), 0.0) - radius;
	float mask = 1.0 - smoothstep(-1.0, 0.7, rounded);
	vec3 background = textureLod(backdrop, SCREEN_UV, 2.6).rgb;
	vec3 tint = mix(vec3(0.090, 0.069, 0.149), vec3(0.181, 0.127, 0.279), 1.0 - UV.y);
	float highlight = (1.0 - smoothstep(0.0, 0.10, UV.y)) *
		(1.0 - smoothstep(0.12, 0.85, UV.x));
	COLOR = vec4(mix(background, tint, 0.64) + vec3(0.095, 0.067, 0.145) * highlight, mask * 0.87 * opacity);
}
