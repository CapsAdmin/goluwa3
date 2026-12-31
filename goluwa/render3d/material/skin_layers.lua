-- the color of the skin of a head, mixed out of textures that all faces share and the few numbers of one (the Skin params of
-- features/skin_detail.lua). addons/gnm_head/lua/gnm/skin.lua makes the textures and says what the numbers are
local skin_layers = {}
-- the edge of the lids that is seen, from the inner corner over the upper one: how far off the middle of the face and down it, in pixels of the layers
skin_layers.Lids = {
	{46.5, 410},
	{45.5, 407},
	{47.5, 404},
	{50.5, 402},
	{53.5, 400},
	{59.5, 397},
	{65.5, 395},
	{71.5, 394},
	{77.5, 395},
	{82.5, 397},
	{85.5, 398},
	{87.5, 400},
	{89.5, 401},
	{90.5, 404},
	{89.5, 406},
	{88.5, 408},
	{86.5, 412},
	{83.5, 414},
	{80.5, 416},
	{74.5, 417},
	{62.5, 417},
	{57.5, 416},
	{54.5, 415},
	{51.5, 413},
}
local lids = {}

for i, point in ipairs(skin_layers.Lids) do
	lids[i] = string.format("float2(%.1f, %.1f)", point[1], point[2])
end

-- of plain values, so that a texture can be made with it as well
function skin_layers.GetMixGLSL()
	return "\n#define SKIN_LID_POINTS " .. #lids .. "\nstatic const float2 SKIN_LIDS[SKIN_LID_POINTS] = {" .. table.concat(lids, ", ") .. "};\n" .. [[
		struct SkinLooks {
			float4 tint; // how much redder than most the skin and the lips are, and how many freckles and moles it has
			float4 wear; // how old it is, how dark, how deep the sockets of the eyes are and the shadow of a beard
			float4 grown; // the hair on the upper lip, below the lower lip, on the whole jaw and on the head, there below 0 where the vertices say it
			float3 hair; // its color, the skin is 1
			float lid; // how red the edge of the lids is, 1 for most
			float4 finish; // how much blush is on the cheeks, how even the skin is, how dark the nostrils are and how large, 1 for most
			float3 lids; // how dark the line is that the lashes come out of, how much shade there is around the eyes, and how wide both are, 1 for most
		};

		float3 skin_add_hair(float3 color, float3 hair, float amount) {
			return lerp(color, min(hair, color * 1.1) * 0.875, saturate(amount));
		}

		// how much of a nostril it is
		float skin_in_nostril(float down, float across, SkinLooks looks) {
			// a little further back than the hole, which is the side that is seen from the front
			float edge = length((float2(across, down) - float2(16.0, 488.3)) / float2(5.6, 5.0)) / max(looks.finish.w, 0.05);
			return 1.0 - smoothstep(0.7, 1.02, edge);
		}

		// how far it is from the edge of the lids, less than 0 between them
		float skin_from_lids(float2 p) {
			float nearest = 1e6;
			bool inside = false;

			for (int i = 0; i < SKIN_LID_POINTS; i++) {
				float2 a = SKIN_LIDS[i], b = SKIN_LIDS[(i + 1) % SKIN_LID_POINTS];

				if ((a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) inside = !inside;

				float2 e = b - a;
				nearest = min(nearest, length(p - a - e * saturate(dot(p - a, e) / max(dot(e, e), 1e-6))));
			}

			return inside ? -nearest : nearest;
		}

		// how much of the line along the edge of the lids it is, and of the shade around that
		float2 skin_around_lids(float down, float across, SkinLooks looks) {
			if (looks.lids.x + looks.lids.y <= 0.0 || abs(across - 68.0) > 60.0 || abs(down - 404.0) > 50.0) return float2(0.0);

			// what is between them is seen as they close, and is only dark at the edge
			float nearest = abs(skin_from_lids(float2(across, down)));
			// 1 on the upper one, which has more of both. The line fades towards the nose, where no lashes are
			float upper = 1.0 - smoothstep(401.0, 410.0, down);
			float line = nearest / (looks.lids.z * lerp(1.6, 3.2, upper));
			float wide = nearest / (looks.lids.z * lerp(8.0, 11.0, upper));
			return float2(
				exp(-line * line) * lerp(0.4, 1.0, upper) * smoothstep(46.0, 58.0, across) * looks.lids.x,
				exp(-wide * wide) * lerp(0.7, 1.0, upper) * looks.lids.y
			);
		}

		// how much of the light gets there past the nose and the lashes
		float skin_get_open(float down, float across, SkinLooks looks) {
			float2 lids = skin_around_lids(down, across, looks);
			return (1.0 - 0.97 * saturate(looks.finish.z) * skin_in_nostril(down, across, looks)) * (1.0 - 0.6 * saturate(lids.x)) * (1.0 - 0.45 * saturate(lids.y));
		}

		// base is the skin of most, where 0.5 is the color of the body. marks: freckles, moles, the lips and the wet edge of the lids. places: the
		// brows, the sockets, where blood is close to the surface and how high old skin is. hairs: around the mouth, the whole jaw,
		// the head and what is shaved. down is how far down the face it is, across how far off its middle, in pixels of the layers
		float3 mix_skin(float3 base, float4 marks, float4 places, float4 hairs, float down, float across, SkinLooks looks) {
			float dark = looks.wear.y;
			float3 color = max(base * 2.0, float3(1e-4));
			// what is off the color of the body goes, but not the lips and what is dark in red as well: the nostrils and where the lashes come out.
			// Red skin is not, which would be spotted if only some of it went
			float even = saturate(looks.finish.y) * (1.0 - smoothstep(0.02, 0.3, marks.b));
			color = lerp(color, float3(1.0), even * 0.9 * (1.0 - smoothstep(0.25, 0.6, 1.0 - color.r)));
			// blood shows less through dark skin
			float light = max(dot(color, float3(0.3, 0.6, 0.1)), 1e-3);
			float3 hue = color / light;
			// only what is red is more or less so
			float strength = lerp(1.0, max(1.1 + looks.tint.x, 0.0) / 1.1, smoothstep(0.99, 1.06, hue.r)) * lerp(1.0, 0.7, dark);
			color = pow(light, lerp(1.0, 0.7, dark)) * pow(hue, float3(strength));
			color *= lerp(float3(1.0), float3(0.68, 0.48, 0.36), saturate(marks.r * looks.tint.z * 1.3));
			color *= lerp(float3(1.0), float3(0.34, 0.24, 0.2), saturate(marks.g * looks.tint.w));
			color *= exp((places.a - 0.5) * looks.wear.x * float3(0.9, 1.4, 1.5));
			float3 red = lerp(float3(0.74, 0.4, 0.45), float3(0.8, 0.6, 0.68), dark);
			// less blood in them with the years, and it is darker
			red = lerp(red, lerp(float3(0.78, 0.61, 0.67), float3(0.8, 0.7, 0.76), dark), saturate(looks.wear.x));
			color *= lerp(float3(1.0), pow(red, float3(max(1.0 + looks.tint.y * 0.9, 0.0))), marks.b);
			color *= pow(float3(0.92, 0.79, 0.825), float3(places.b * 1.5 * (1.0 - 0.5 * even) * max(0.7 + looks.tint.x, 0.0) * lerp(1.0, 0.4, dark)));
			// on the cheekbones below the outer half of the eyes, and it fades towards the ears
			float2 cheek = float2(across - 100.0, down - 463.0) / float2(across < 100.0 ? 34.0 : 52.0, down < 463.0 ? 24.0 : 36.0);
			color *= pow(float3(0.97, 0.66, 0.7), float3(exp(-dot(cheek, cheek)) * looks.finish.x * lerp(1.0, 0.7, dark)));
			color *= pow(float3(0.8, 0.72, 0.73), float3(places.g * 3.5 * looks.wear.z));
			color *= pow(float3(0.3, 0.13, 0.1), float3(skin_in_nostril(down, across, looks) * looks.finish.z));
			// thin skin with blood behind it, and the shadow of the lashes where they come out
			float2 lids = skin_around_lids(down, across, looks);
			color *= pow(float3(0.68, 0.5, 0.52), float3(lids.y)) * pow(float3(0.24, 0.13, 0.12), float3(lids.x));
			color = skin_add_hair(color, looks.hair, places.r);
			// in the shade of the lashes above, below it is thin and wet with blood behind it
			float upper = (1.0 - smoothstep(400.0, 412.0, down)) * smoothstep(47.0, 56.0, across);
			float3 lid = pow(lerp(float3(0.95, 0.58, 0.63), float3(1.0, 0.68, 0.7), dark), float3(looks.lid));
			// a pale one is less in the shade too
			float3 shaded = float3(0.12, 0.06, 0.055) * lerp(1.0, 0.6, dark) * lerp(2.5, 1.0, saturate(looks.lid));
			color = lerp(color, lerp(lid, shaded, upper), marks.a);
			float beard = max(hairs.r * (down < 550.0 ? looks.grown.x : looks.grown.y), hairs.g * looks.grown.z);
			color = skin_add_hair(color, looks.hair, max(beard, hairs.a * looks.wear.w) * 1.3);
			color = skin_add_hair(color, looks.hair, hairs.b * max(looks.grown.w, 0.0) * 1.3);
			return saturate(color * 0.5);
		}
	]]
end

-- the head is on a square of so many pixels, of which the layers have the left columns (SkinShare). The rest is what is in the mouth
-- and behind the lids
function skin_layers.GetGLSL()
	return "\n#if SURFACE_PARAMS_SKIN_DETAIL\n" .. skin_layers.GetMixGLSL() .. [[
		// how much of a lip it is, less than 0 where that is not known
		static float skin_painted_lips = -1.0;
		// how much of the edge of a lid it is
		static float skin_painted_lid = 0.0;
		// how much light gets to it, only told apart where that is hardly any
		static float skin_painted_open = 1.0;

		// where on the layers the brow is that is at this place on the face, both how far down it and how far off its middle in pixels of the
		// layers. SkinBrowMove is how far off the middle its inner and its outer end are moved, and how far up the whole and the middle of it are. SkinBrowForm
		// is how much thicker it is, how much thinner at its outer end, how far up that is and how dense it is. As get_bend of
		// addons/gnm_head/lua/hair/eyebrows.lua
		float2 skin_get_brow_place(float2 at) {
			const float first = 25.0, last = 124.0;
			float4 by = skin_detail_model.SkinBrowMove;
			float4 form = skin_detail_model.SkinBrowForm;
			float t = (at.y - first - by.x) / (last - first + by.y - by.x);
			float along = saturate(t);
			float outer = smoothstep(0.4, 1.0, along);
			float middle = 371.0 + 60.0 * (along - 0.57) * (along - 0.57);
			float up = by.z + by.w * sin(PI * pow(along, 1.36)) + form.z * outer;
			float scale = (1.0 + form.x) * (1.0 - form.y * (along - 0.4));
			return float2(middle + (at.x + up - middle) / scale, first + t * (last - first));
		}

		// The fold that the skin above the upper lid makes over it, where the mesh has none: an arc that goes along with the edge of the lid. SkinFold
		// has how deep it is, how far above the lid, 1 for most, and how soft. This is how far above that arc a place is, in pixels of the layers,
		// and how much of a fold is there: it fades out above both corners of the eye
		float2 skin_get_eye_fold(float2 uv) {
			float2 p = float2(abs(uv.y * skin_detail_model.SkinSize - skin_detail_model.SkinMiddle), uv.x * skin_detail_model.SkinSize);

			if (skin_detail_model.SkinFold.x <= 0.0 || abs(p.x - 68.0) > 60.0 || abs(p.y - 390.0) > 50.0) return float2(0.0);

			// as far from the lid everywhere. The texture is stretched next to the nose
			float far = 12.0 * skin_detail_model.SkinFold.y * lerp(0.55, 1.0, smoothstep(34.0, 62.0, p.x));
			// not below the eye
			float there = 1.0 - smoothstep(402.0, 414.0, p.y);
			// it stops at a line that goes up and away from the eye at each corner, and is whole some way in from there
			there *= smoothstep(0.0, 7.0, dot(p - float2(46.0, 407.0), float2(0.61, -0.79)));
			there *= smoothstep(0.0, 11.0, dot(p - float2(95.0, 402.0), float2(-0.89, -0.45)));
			return float2(skin_from_lids(p) - far, there);
		}

		// in millimeters: what hangs over it is higher than the lid
		float skin_get_eye_fold_height(float2 uv) {
			float2 fold = skin_get_eye_fold(uv);
			float soft = skin_detail_model.SkinFold.z;
			return 0.8 * fold.y * smoothstep(-0.9 * soft, 0.9 * soft, fold.x) * exp(-max(fold.x, 0.0) / 6.0);
		}

		// The roll of muscle right below the lashes of the lower lid (aegyo sal). It lies around the eyeball: the crease below it is the outline of
		// the ball, and the roll is what is between that and the lid, so it is thickest below the middle of the eye and ends at both corners.
		// SkinPouch has how thick it is and how far down it goes, 1 for most. This is how far down the roll a place is, from 0 at the lashes to 1
		// in the crease, and how much of a roll is there
		float2 skin_get_eye_pouch(float2 uv) {
			float2 p = float2(abs(uv.y * skin_detail_model.SkinSize - skin_detail_model.SkinMiddle), uv.x * skin_detail_model.SkinSize);

			if (skin_detail_model.SkinPouch.x <= 0.0 || abs(p.x - 68.5) > 34.0 || abs(p.y - 425.0) > 30.0) return float2(0.0);

			// pixels are 0.45 mm and the ball is 24 mm wide
			float2 from = p - float2(68.5, 405.0);
			float2 ball = float2(26.0, 12.0 + 11.5 * skin_detail_model.SkinPouch.y);
			float out_there = length(from / ball);
			float lid = max(skin_from_lids(p), 0.0);
			float wide = lid + length(from) * (1.0 / max(out_there, 1e-3) - 1.0);
			return float2(lid / max(wide, 2.0), smoothstep(2.0, 9.0, wide) * smoothstep(405.0, 412.0, p.y));
		}

		// in millimeters. It is full right from the lashes on and rounds off towards the crease
		float skin_get_eye_pouch_height(float2 uv) {
			float2 pouch = skin_get_eye_pouch(uv);
			float t = saturate(pouch.x);
			return pouch.y * lerp(0.75, 1.0, smoothstep(0.0, 0.6, t)) * (1.0 - t * t * t);
		}

		// scalp is how much hair the vertices have there, for a SkinGrown.w below 0
		void apply_skin_layers(inout Surface s, float2 uv, float scalp) {
			if (skin_detail_model.SkinBaseTexture == -1) return;

			float3 color;
			float share = skin_detail_model.SkinShare;

			if (uv.x < share) {
				float2 at = float2(uv.x / share, uv.y);
				float4 base = sample_texture(TEXTURE(skin_detail_model.SkinBaseTexture), at);
				float4 marks = sample_texture(TEXTURE(skin_detail_model.SkinMarksTexture), at);
				skin_painted_lips = marks.b;
				skin_painted_lid = saturate(marks.a / 0.9);
				SkinLooks looks;
				looks.tint = skin_detail_model.SkinTint;
				looks.wear = skin_detail_model.SkinWear;
				looks.grown = skin_detail_model.SkinGrown;
				looks.hair = skin_detail_model.SkinHair.rgb;
				looks.lid = skin_detail_model.SkinHair.a;
				looks.finish = skin_detail_model.SkinFinish;
				looks.lids = skin_detail_model.SkinLids.rgb;

				if (looks.lids.x + looks.lids.y > 0.0 && skin_detail_model.SkinFaceMap != -1) {
					looks.lids.xy *= skin_eye_unfolded(TEXTURE(skin_detail_model.SkinFaceMap).SampleLevel(uv, 0.0).y);
				}

				float size = skin_detail_model.SkinSize;
				float across = uv.y * size - skin_detail_model.SkinMiddle;
				float4 places = sample_texture(TEXTURE(skin_detail_model.SkinPlacesTexture), at);
				float2 brow = skin_get_brow_place(float2(uv.x * size, abs(across)));
				float2 brow_uv = float2(brow.x / share, (brow.y * (across < 0.0 ? -1.0 : 1.0) + skin_detail_model.SkinMiddle)) / size;
				places.r = sample_texture(TEXTURE(skin_detail_model.SkinPlacesTexture), brow_uv).r * skin_detail_model.SkinBrowForm.w;
				color = mix_skin(
					base.rgb,
					marks,
					places,
					sample_texture(TEXTURE(skin_detail_model.SkinHairsTexture), at),
					uv.x * skin_detail_model.SkinSize,
					abs(uv.y * skin_detail_model.SkinSize - skin_detail_model.SkinMiddle),
					looks
				);

				if (looks.grown.w < 0.0) color = skin_add_hair(color * 2.0, looks.hair, saturate(scalp)) * 0.5;

				// brows stand on the skin and keep light from it
				float open = base.a * skin_get_open(uv.x * size, abs(across), looks);
				s.occlusion = max(s.occlusion, 1.0 - open * (1.0 - 0.42 * saturate(places.r * 2.0)));
				// nothing shines where hardly any light gets to, such as in the nostrils
				skin_painted_open = smoothstep(0.1, 0.5, open);
			} else {
				color = uv.y > 0.81 ? float3(0.3, 0.12, 0.12) : float3(0.5, 0.4, 0.4);
			}

			s.albedo = lerp(color * color_model.ColorMultiplier.rgb, skin_detail_model.SkinPaintColor.rgb, skin_detail_model.SkinPaint);
		}
#endif
	]]
end

return skin_layers
