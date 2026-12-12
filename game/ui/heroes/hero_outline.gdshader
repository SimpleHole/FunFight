shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;

uniform float selection : hint_range(0.0, 1.0) = 0.0;

const vec2 directions[8] = {
	vec2(1.0, 0.0), vec2(0.0, 1.0), vec2(-1.0, 0.0), vec2(0.0, -1.0),
	vec2(0.7071, 0.7071), vec2(-0.7071, 0.7071),
	vec2(-0.7071, -0.7071), vec2(0.7071, -0.7071)
};

varying vec4 modulate;

void vertex() {
	modulate = COLOR;
}

void fragment() {
	vec4 model = texture(TEXTURE, UV);
	float outline = 0.0;
	if (selection > 0.001 && model.a < 0.995) {
		float rim = 0.0;
		float glow = 0.0;
		for (int i = 0; i < 8; i++) {
			vec2 offset = directions[i] * TEXTURE_PIXEL_SIZE;
			rim = max(rim, texture(TEXTURE, UV + offset * 1.65).a);
			glow += texture(TEXTURE, UV + offset * 5.0).a;
		}
		outline = (rim * 0.77 + glow * 0.025) * (1.0 - model.a) * selection;
	}
	COLOR = vec4((model.rgb * modulate.rgb + vec3(outline)) * modulate.a,
		(model.a + outline) * modulate.a);
}
