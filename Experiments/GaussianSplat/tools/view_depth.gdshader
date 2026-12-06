// Writes the view-space distance along the camera's -Z (metres) of the opaque scene behind
// each pixel, for render_views.gd's depth pass. Drawn as a full-screen quad, unshaded,
// into an HDR viewport with linear tonemapping, so the value comes back as written.
// Pixels with nothing behind them (the sky) get 0.
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

void vertex() {
	// The quad covers clip space whatever the camera, at the far end of reverse z.
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float raw = texture(depth_tex, SCREEN_UV).r;
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
	float d = -view.z / view.w;
	ALBEDO = vec3(raw > 0.0 ? d : 0.0);
}
