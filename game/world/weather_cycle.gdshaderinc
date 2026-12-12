uniform float time_override = -1.0;

float weather_time() {
	return time_override < 0.0 ? TIME : time_override;
}

float breeze(float time) {
	return 0.42 + 0.19 * sin(time * 0.47) + 0.15 * sin(time * 0.93 + 0.8);
}
