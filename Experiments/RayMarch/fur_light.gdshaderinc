// How light falls on fur, for raymarch_fur.gdshaderinc and life_impostor.gdshaderinc, which say before it what fur_shine
// and fur_gloss are: how strong the light along a hair is, and how narrow.

// For light(), in the camera's space: the hair's direction; how deep under the tips, from 0 to 1;
// 1 on hair, 0 on an eye.
varying vec3 v_hair;
varying vec2 v_fur;

void light() {
	float facing = dot(NORMAL, LIGHT);
	if (v_fur.y < 0.5) {
		float lit = max(facing, 0.0);
		DIFFUSE_LIGHT += lit * ATTENUATION * LIGHT_COLOR / PI;
		SPECULAR_LIGHT += lit * pow(max(dot(NORMAL, normalize(LIGHT + VIEW)), 0.0), 400.0) * 4.0 * SPECULAR_AMOUNT * ATTENUATION * LIGHT_COLOR;
	} else {
		// After Kajiya and Kay: a hair is lit from all sides across it, and shines in a cone round it.
		vec3 hair = normalize(v_hair);
		float to_light = dot(hair, LIGHT);
		float to_view = dot(hair, VIEW);
		float across = sqrt(max(1.0 - to_light * to_light, 0.0));
		// The hair above it takes some of the light, more the lower that comes in.
		float through = exp(-1.6 * v_fur.x / (0.25 + max(facing, 0.0))) * smoothstep(-0.35, 0.5, facing);
		vec3 light = through * ATTENUATION * LIGHT_COLOR / PI;
		DIFFUSE_LIGHT += light * mix(max(facing, 0.0), across, 0.6);
		float shine = across * sqrt(max(1.0 - to_view * to_view, 0.0)) - to_light * to_view;
		SPECULAR_LIGHT += light * fur_shine * pow(max(shine, 0.0), fur_gloss);
	}
}
