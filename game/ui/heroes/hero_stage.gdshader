shader_type canvas_item;
render_mode unshaded;
uniform vec4 accent : source_color = vec4(0.1, 0.6, 1.0, 1.0);
uniform float hover = 0.0;
uniform bool selected = false;

void fragment() {
	vec2 point = (UV - vec2(.5,.46)) * vec2(1.55,1.);
	float rays = step(0., sin(atan(point.y, point.x + .00001) * 15.));
	vec3 light = mix(accent.rgb, vec3(1.), .25 * (1.-smoothstep(.0,.6,length(point))));
	light *= 1.13 + .16*rays + hover*.22 - .65*length(point);
	light *= 1.-.52*exp(-dot(point*vec2(4.,28.)-vec2(0.,13.),point*vec2(4.,28.)-vec2(0.,13.)));
	vec2 edge = abs((UV-.5)/fwidth(UV)) - .5/fwidth(UV) + 15.;
	float dist = length(max(edge,0.)) + min(max(edge.x,edge.y),0.) - 15.;
	vec3 rim = selected ? vec3(1.,.73,.14) : vec3(.06,.12,.20);
	COLOR = vec4(mix(light, rim, smoothstep(-5.,-3.,dist)), 1.-smoothstep(-2.,0.,dist));
}
