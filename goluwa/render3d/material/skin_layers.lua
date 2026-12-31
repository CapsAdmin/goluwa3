-- the color of the skin of a head, mixed out of textures that all faces share and the few numbers of one (the Skin params of
-- features/skin_detail.lua). addons/gnm_head/lua/gnm/skin.lua makes the textures and says what the numbers are
local skin_layers = {}

-- of plain values, so that a texture can be made with it as well
function skin_layers.GetMixGLSL()
	return [[
		struct SkinLooks {
			float4 tint; // how much redder than most the skin and the lips are, and how many freckles and moles it has
			float4 wear; // how old it is, how dark, how deep the sockets of the eyes are and the shadow of a beard
			float4 grown; // the hair on the upper lip, below the lower lip, on the whole jaw and on the head, there below 0 where the vertices say it
			float3 hair; // its color, the skin is 1
			float lid; // how red the edge of the lids is, 1 for most
			float2 finish; // how much blush is on the cheeks and how even the skin is
		};

		float3 skin_add_hair(float3 color, float3 hair, float amount) {
			return lerp(color, min(hair, color * 1.1) * 0.875, saturate(amount));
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
				looks.finish = skin_detail_model.SkinFinish.rg;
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
				s.occlusion = max(s.occlusion, 1.0 - base.a * (1.0 - 0.42 * saturate(places.r * 2.0)));
				// nothing shines where hardly any light gets to, such as in the nostrils
				skin_painted_open = smoothstep(0.1, 0.5, base.a);
			} else {
				color = uv.y > 0.81 ? float3(0.3, 0.12, 0.12) : float3(0.5, 0.4, 0.4);
			}

			s.albedo = lerp(color * color_model.ColorMultiplier.rgb, skin_detail_model.SkinPaintColor.rgb, skin_detail_model.SkinPaint);
		}
#endif
	]]
end

return skin_layers
