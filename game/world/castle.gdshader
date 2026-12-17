shader_type spatial;
render_mode cull_disabled;

// A subdivided hanging cloth. The top seam is fixed to a brass rail.
uniform float seconds;
uniform vec3 dye : source_color = vec3(.04, .20, .58);
void vertex() {
	float t = seconds * 2.45 + MODEL_MATRIX[3].x * .71;
	float a = UV.x * 11.0 + UV.y * 3.2 - t;
	float b = UV.x * 22.0 - t * 1.4;
	float f = sin(a) * .075 + sin(b) * .018;
	VERTEX.z += UV.y * (f + .085 * sin(t - UV.y * 4.0));
	VERTEX.x += UV.y * UV.y * (.086 + .072 * sin(t + UV.y));
	VERTEX.y -= smoothstep(.7,1.,UV.y) * (.31 - abs(UV.x - .5) * .62);
	NORMAL = normalize(vec3(-UV.y * (.82*cos(a) + .4*cos(b)), .15*sin(a), 1.));
}
void fragment() {
	vec2 p = vec2(abs(UV.x - .5), UV.y);
	float hem = max(p.x, abs(p.y - .5));
	float trim = max(smoothstep(.454,.462,hem), 1.-smoothstep(.004,.01,abs(hem-.425)));
	vec2 c = vec2(p.x, (p.y-.43)*1.8);
	float crown = step(abs(c.x-.14),.14) * step(c.y,.12) * step(max(-.16 + c.x * 1.3, -.25),c.y);
	crown = max(crown, step(c.x,.28) * step(.40 - 1.9*c.x,c.y) * step(c.y,.12));
	crown = max(crown,step(c.x,.28)*step(abs(c.y-.165),.021));
	crown = max(crown,1.-smoothstep(.029,.039,length(vec2(c.x,c.y+.22))));
	float gold = max(trim,crown);
	ALBEDO = mix(dye,vec3(.98,.52,.085), gold);
	METALLIC = .32*gold;
	ROUGHNESS = .78 - gold*.36;
	EMISSION = ALBEDO * .13;
}
