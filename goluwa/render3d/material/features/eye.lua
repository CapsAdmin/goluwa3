-- the light of a lamp in an eye (material/eye.lua), whose iris lies behind the cornea. How much of it comes to which place there is in
-- lighting/eye_light.lua, and nothing is traced here, so there is no noise. What an eye has no use for, the angles of
-- hairs, has the place on the iris
return {
	name = "eye",
	rich = true,
	presence = "eye",
	fields = {
		-- 0 for what is no eye, and then from a bit more than that on the white to 1 on the iris
		{
			name = "eye",
			kind = "unorm8",
			default = "0.0",
			readers = {"lighting"},
		},
		-- where the eye looks
		{
			name = "eye_axis_x",
			kind = "unorm8",
			member = false,
			default = "0.5",
			readers = {"lighting"},
		},
		{
			name = "eye_axis_y",
			kind = "unorm8",
			member = false,
			default = "0.5",
			readers = {"lighting"},
		},
	},
	surface_members = [[

		float3 eye_axis;
		// the place on the iris in radii of it, as a way from its middle in the world
		float3 eye_place;
		float3 eye_position;
	]],
	surface_default = [[
		s.eye_axis = float3(0.0, 0.0, 1.0);
		s.eye_place = float3(0.0);
		s.eye_position = float3(0.0);
	]],
	encoders = [[
		float3 eye_frame_side(float3 axis) {
			return normalize(abs(axis.y) < 0.9 ? float3(axis.z, 0.0, -axis.x) : float3(0.0, -axis.z, axis.y));
		}

		// in the hair's fields, 8 bits each
		void set_eye(Surface s) {
			float2 axis = floor(gbuffer_encode_normal(s.eye_axis) * 255.0 + 0.5) / 255.0;
			set_eye_axis_x(axis.x);
			set_eye_axis_y(axis.y);
			// the axis that is read
			float3 forward = oct_decode(axis * 2.0 - 1.0);
			float3 side = eye_frame_side(forward);
			float2 place = saturate(float2(dot(s.eye_place, side), dot(s.eye_place, cross(forward, side))) * 0.5 + 0.5);
			set_strand_angle(place.x);
			float across = floor(place.y * 255.0 + 0.5);
			set_strand_scatter(floor(across / 16.0) / 15.0);
			set_strand_tilt(fmod(across, 16.0) / 15.0);
		}
	]],
	decoders = [[
		float3 gbuffer_eye_axis(COORD c) {
			return oct_decode(float2(gbuffer_eye_axis_x(c), gbuffer_eye_axis_y(c)) * 2.0 - 1.0);
		}
	]],
	gbuffer_write = [[
		if (s.eye > 0.0) set_eye(s);
	]],
	surface_decode = [[
		if (s.eye > 0.0) {
			// see material/eye.lua
			s.clearcoat = saturate((s.clearcoat - 0.52) / 0.48);
			s.eye_axis = gbuffer_eye_axis(uv);
			float3 eye_side = normalize(abs(s.eye_axis.y) < 0.9 ? float3(s.eye_axis.z, 0.0, -s.eye_axis.x) : float3(0.0, -s.eye_axis.z, s.eye_axis.y));
			float2 eye_at = float2(gbuffer_strand_angle(uv), (s.strand_scatter * 15.0 * 16.0 + s.strand_tilt * 15.0) / 255.0) * 2.0 - 1.0;
			s.eye_place = eye_side * eye_at.x + cross(s.eye_axis, eye_side) * eye_at.y;
		}
	]],
	weather = [[
		if (w.snow > 0.5) s.eye = 0.0;
	]],
	surface_finish = [[
		s.eye_position = s.world_pos;
	]],
	common = [[
		// in meters, for how far shadows are moved
		static const float EYE_IRIS_RADIUS = 0.0055;
		// how much of what the lids keep from the light from everywhere they keep from that of a lamp, as a power
		static const float EYE_LID_FRONT = 0.55;
		static const float EYE_LID_SIDE = 0.8;

		float eye_iris_share(Surface s) {
			return saturate((s.eye - 0.02) / 0.98);
		}

		// the light on the iris from this way, see lighting/eye_light.lua, and the way from there to where it comes in through the cornea
		float eye_iris_light(Surface s, float3 way, float wide, out float3 entry) {
			float forward = dot(way, s.eye_axis);
			float3 side = way - s.eye_axis * forward;
			float side_length = length(side);
			side = side_length > 1e-4 ? side / side_length : normalize(cross(s.eye_axis, abs(s.eye_axis.y) < 0.9 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0)));
			float3 over = cross(s.eye_axis, side);
			float2 at = float2(dot(s.eye_place, side), dot(s.eye_place, over));
			float slice = (forward - EYE_LIGHT_LOW) / (1.0 - EYE_LIGHT_LOW) * (EYE_LIGHT_SLICES - 1.0);
			float fade = saturate(slice + 1.0);
			slice = clamp(slice, 0.0, EYE_LIGHT_SLICES - 1.0);
			float below = min(floor(slice), EYE_LIGHT_SLICES - 2.0);
			float2 uv = float2(
				(saturate(at.x * 0.5 + 0.5) * (EYE_LIGHT_WIDTH - 1.0) + 0.5) / EYE_LIGHT_WIDTH,
				(min(abs(at.y), 1.0) * (EYE_LIGHT_HEIGHT - 1.0) + 0.5) / (EYE_LIGHT_HEIGHT * EYE_LIGHT_SLICES)
			);
			float4 light = lerp(
				sample_eye_light(uv + float2(0.0, below / EYE_LIGHT_SLICES)),
				sample_eye_light(uv + float2(0.0, (below + 1.0) / EYE_LIGHT_SLICES)),
				slice - below
			);
			entry = side * light.z + over * (light.w * (at.y < 0.0 ? -1.0 : 1.0));
			return lerp(light.x, light.y, wide) * fade;
		}
	]],
	lit_from_behind = "s.eye > 0.0",
	gbuffer_lit_from_behind = "gbuffer_eye(c) > 0.0",
	-- what is in the way of the light on the iris is so where that comes in through the cornea, not where the iris is seen
	direct_shadow = [[

		if (s.eye > 0.0) {
			s.world_pos = s.eye_position;

			if (s.eye > 0.02) {
				float3 lamp_entry, seen_entry;
				eye_iris_light(s, L, 0.0, lamp_entry);
				eye_iris_light(s, s.V, 0.0, seen_entry);
				float3 seen = s.eye_place + seen_entry, lit = s.eye_place + lamp_entry;
				float lower = 0.34 * (dot(lit, lit) - dot(seen, seen));
				s.world_pos += (lit - seen - s.eye_axis * lower) * EYE_IRIS_RADIUS * eye_iris_share(s);
			}
		}
	]],
	direct_layer = [[
		if (s.eye > 0.0) {
			// the lids and lashes have shadows of their own, but those have no soft edge. The more from the side a lamp is the wider that is
			radiance *= pow(1.0 - s.occlusion, lerp(EYE_LID_SIDE, EYE_LID_FRONT, saturate(dot(L, s.eye_axis))));
		}

		if (s.eye > 0.0) {
			// light goes on in the white, red the furthest, and so around the edge of its shade
			float3 wrap = float3(0.2, 0.12, 0.1);
			float3 around = saturate((dot(s.N, L) + wrap) / ((1.0 + wrap) * (1.0 + wrap)));
			float white = (1.0 - eye_iris_share(s)) * (1.0 - s.metallic);
			diffuse += white * s.albedo * 0.31830989 * around * radiance;
			Fd = float3(0.0);
		}

		if (s.eye > 0.02) {
			float iris = eye_iris_share(s);
			float3 entry;
			float light_width = type == 0 ? 0.0 : saturate(light.direction.w / max(distance(light.position.xyz, s.eye_position), 1e-3) / EYE_LIGHT_LARGE);
			float iris_light = eye_iris_light(s, L, light_width, entry);
			// the way it goes on below the cornea, which the slope of the fibers is for
			float3 below = normalize(L - s.eye_axis * dot(L, s.eye_axis) + s.eye_axis * 1.336);
			float relief = clamp(dot(s.N, below) / max(dot(s.eye_axis, below), 0.1), 0.0, 2.0);
			diffuse += iris * s.albedo * (1.0 - s.metallic) * 0.31830989 * iris_light * relief * radiance;
			// it lies in water, so only the tears on it shine
			Fr *= 1.0 - iris * (1.0 - s.metallic);
		}
	]],
	-- the cornea gathers what comes from everywhere as well
	indirect = [[
		if (s.eye > 0.02) {
			ambient_diffuse *= lerp(1.0, 1.35, eye_iris_share(s));
			ambient_specular *= 1.0 - eye_iris_share(s) * (1.0 - s.metallic);
		}
	]],
}
