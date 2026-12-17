shader_type spatial;
uniform float seconds;
uniform float cheer;
varying vec3 tint;
void vertex() {
	float seed = INSTANCE_CUSTOM.x;
	float t = seconds * (4.0 + seed * 1.8) + seed * 24.0;
	float wave = pow(max(0.,cos(seconds * 1.4 - MODEL_MATRIX[3].x*.58)), 6.);
	float energy = min(1.,.09 + .65*wave + cheer);
	// The two arms have their own shoulder pivots in model space.
	float side = sign(VERTEX.x);
	if (COLOR.a < .5) {
		vec3 shoulder = vec3(.20 * side, 1.09, 0.);
		float angle = side * (-.28 + energy * (2.18 + .37*sin(t+side)));
		mat2 rot = mat2(vec2(cos(angle),sin(angle)),vec2(-sin(angle),cos(angle)));
		VERTEX.xy = shoulder.xy + rot * (VERTEX.xy-shoulder.xy);
		NORMAL.xy = rot * NORMAL.xy;
	}
	float sway = sin(t*.55)*.046;
	VERTEX.x += sway * VERTEX.y;
	VERTEX.y += smoothstep(.25, .92, VERTEX.y) * energy * (.078 + .075*sin(t));
	tint = COLOR.rgb;
	if (COLOR.r > .5 && COLOR.g < .38) {
		tint *= .42 + seed * .64;
	}
	if (COLOR.g < .03 && COLOR.r > .025) {
		tint *= .68 + 2.8 * fract(seed * 3.18);
	}
	if (COLOR.b > .94 && COLOR.r < .02) {
		tint = INSTANCE_CUSTOM.yzw;
	}
}
void fragment() {
	ALBEDO = tint;
	ROUGHNESS = .64;
}
