return {
	Columns = 4,
	Rows = 4,
	TileSize = 128,
	Source = [[
float glyph_segment(float2 p, float2 a, float2 b) {
	float2 d = b - a;
	return length(p - a - d * saturate(dot(p - a, d) / dot(d, d)));
}

float glyph_polygon(float2 p, int sides, float radius, float turn) {
	float d = 9.0;

	for (int i = 0; i < sides; i++) {
		float a = (float(i) / float(sides)) * 6.2831853 + turn;
		float b = (float(i + 1) / float(sides)) * 6.2831853 + turn;
		d = min(d, glyph_segment(p, float2(cos(a), sin(a)) * radius, float2(cos(b), sin(b)) * radius));
	}

	return d;
}

float glyph_inside(float2 p, int sides, float radius, float turn) {
	float inside = 1.0;

	for (int i = 0; i < sides; i++) {
		float a = (float(i) + 0.5) / float(sides) * 6.2831853 + turn;
		inside = min(inside, radius * cos(3.14159265 / float(sides)) - dot(p, float2(cos(a), sin(a))));
	}

	return step(0.0, inside);
}

float4 flipbook_frame(float2 local, float phase, float frame) {
	float2 p = local * 2.0 - 1.0;
	int shape = int(frame + 0.5);
	float d = 9.0;
	float fine = 9.0;
	float fill = 0.0;

	if (shape == 0) {
		d = glyph_polygon(p, 3, 0.78, 1.5708);
		fill = glyph_inside(p, 3, 0.78, 1.5708);
	} else if (shape == 1) {
		d = glyph_polygon(p, 3, 0.8, 0.4);
		fill = glyph_inside(p, 3, 0.8, 0.4);

		for (int i = 0; i < 3; i++) {
			float a = float(i) * 2.0943951 + 0.4;
			fine = min(fine, glyph_segment(p, float2(0.12, -0.08), float2(cos(a), sin(a)) * 0.8));
		}
	} else if (shape == 2) {
		float2 q = p * float2(1.7, 1.0);
		d = glyph_polygon(q, 4, 0.82, 0.0) * 0.75;
		fill = glyph_inside(q, 4, 0.82, 0.0);
	} else if (shape == 3) {
		float2 q = p * float2(1.5, 1.0);
		d = glyph_polygon(q, 4, 0.82, 0.0) * 0.75;
		fine = min(abs(p.x), abs(p.y)) + step(1.0, abs(q.x) + abs(q.y) + 0.2);
		fill = glyph_inside(q, 4, 0.82, 0.0);
	} else if (shape == 4) {
		d = glyph_polygon(p, 4, 0.82, 0.7854);
		fill = glyph_inside(p, 4, 0.82, 0.7854);
	} else if (shape == 5) {
		d = min(glyph_segment(p, float2(-0.6, -0.6), float2(0.25, -0.6)), glyph_segment(p, float2(0.25, -0.6), float2(0.6, -0.25)));
		d = min(d, min(glyph_segment(p, float2(0.6, -0.25), float2(0.6, 0.6)), glyph_segment(p, float2(0.6, 0.6), float2(-0.6, 0.6))));
		d = min(d, glyph_segment(p, float2(-0.6, 0.6), float2(-0.6, -0.6)));
		fine = min(glyph_segment(p, float2(-0.4, 0.35), float2(0.4, 0.35)), glyph_segment(p, float2(-0.4, 0.15), float2(0.1, 0.15)));
	} else if (shape == 6) {
		d = glyph_polygon(p, 6, 0.8, 0.0);
	} else if (shape == 7) {
		d = glyph_polygon(p, 6, 0.8, 0.5236);
		fine = glyph_polygon(p, 3, 0.8, 0.5236);
		fill = glyph_inside(p, 6, 0.8, 0.5236);
	} else if (shape == 8) {
		d = min(glyph_segment(p, float2(-0.8, -0.35), float2(-0.3, 0.4)), glyph_segment(p, float2(-0.3, 0.4), float2(0.1, -0.35)));
		d = min(d, min(glyph_segment(p, float2(0.1, -0.35), float2(0.6, 0.4)), glyph_segment(p, float2(0.6, 0.4), float2(0.82, -0.3))));
		d = min(d, min(glyph_segment(p, float2(-0.8, -0.35), float2(0.82, -0.3)), glyph_segment(p, float2(-0.3, 0.4), float2(0.6, 0.4))));
	} else if (shape == 9) {
		d = min(glyph_segment(p, float2(-0.2, -0.85), float2(0.22, 0.6)), min(glyph_segment(p, float2(0.22, 0.6), float2(-0.1, 0.85)), glyph_segment(p, float2(-0.1, 0.85), float2(-0.2, -0.85))));
	} else if (shape == 10) {
		d = glyph_polygon(p, 3, 0.84, 1.5708);
		fine = glyph_polygon(p + float2(0.0, 0.02), 3, 0.44, 1.5708);
	} else if (shape == 11) {
		d = glyph_polygon(p, 4, 0.8, 0.7854);
		fine = glyph_segment(p, float2(-0.56, -0.56), float2(0.56, 0.56));
		fill = step(p.x, p.y) * glyph_inside(p, 4, 0.8, 0.7854);
	} else if (shape == 12) {
		float a = atan2(p.y, p.x);
		d = abs(length(p) - 0.72) + step(0.55, frac(a / 6.2831853 * 3.0));
		fine = abs(length(p) - 0.5) + step(0.3, frac(a / 6.2831853 * 2.0 + 0.2));
	} else if (shape == 13) {
		d = min(glyph_segment(p, float2(-0.5, -0.6), float2(0.1, 0.0)), glyph_segment(p, float2(0.1, 0.0), float2(-0.5, 0.6)));
		fine = min(glyph_segment(p, float2(-0.1, -0.6), float2(0.5, 0.0)), glyph_segment(p, float2(0.5, 0.0), float2(-0.1, 0.6)));
	} else if (shape == 14) {
		d = min(glyph_segment(p, float2(-0.7, -0.1), float2(0.0, 0.75)), glyph_segment(p, float2(0.0, 0.75), float2(0.7, 0.2)));
		d = min(d, min(glyph_segment(p, float2(0.7, 0.2), float2(0.1, -0.7)), glyph_segment(p, float2(0.1, -0.7), float2(-0.7, -0.1))));
		fine = min(glyph_segment(p, float2(-0.7, -0.1), float2(0.7, 0.2)), glyph_segment(p, float2(0.0, 0.75), float2(0.1, -0.7)));
	} else {
		d = glyph_polygon(p, 4, 0.55, 0.0);
		fill = glyph_inside(p, 4, 0.36, 0.0) * 6.0;
	}

	float v = 1.0 - smoothstep(0.014, 0.036, d);
	v = max(v, (1.0 - smoothstep(0.006, 0.026, fine)) * 0.55);
	v += exp(-d * d * 180.0) * 0.12 + fill * 0.03;
	v = saturate(v) * (1.0 - smoothstep(0.92, 1.0, max(abs(p.x), abs(p.y))));
	return float4(float3(1.0), v);
}
]],
}
