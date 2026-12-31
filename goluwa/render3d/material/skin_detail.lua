-- the shader side of features/skin_detail.lua. Places on a face are in distances between the eyes, from the middle
-- between them: x is up, y to the side and z forward. The params are written by components/face_skin.lua
local skin_detail = {}
skin_detail.PARAM_COUNT = 14
-- in how many places from the inner to the outer corner the fold above the upper lid is given
skin_detail.FOLD_SAMPLES = 8

function skin_detail.GetGLSL()
	return [[
		#if SURFACE_PARAMS_SKIN_DETAIL
		// heads are modeled smaller than they are
		#define SKIN_FOLDS_SCALE 0.75
		// millimeters, as in models/body/source/skin_grain.lua: how large the patches are and what the eyes of most are apart
		#define SKIN_GRAIN_TILE 32.0
		#define SKIN_EYE_DISTANCE 63.0
		// the mean of the blue of skin_lines.dds
		#define SKIN_LINES_MIDDLE 0.481

		struct SkinFaceParams_t { float4 v[]; }; typealias SkinFaceParams = Ptr<SkinFaceParams_t>;

		struct SkinFace {
			float brow; // how high the brows, the tip of the nose and the mouth are
			float nose;
			float mouth;
			float size; // the distance between the eyes in meters
			float wrinkles;
			float pores;
			float shine;
			float seed;
			// how much a muscle pulls, on the right side of the face and on the left
			float2 raise_inner;
			float2 raise_outer;
			float2 frown;
			float2 squint;
			float2 sneer;
			float2 smile;
			float2 sad;
			float pucker;
			float chin;
			float2 closed;
			float2 fold_across; // from where to where the fold above the upper lid goes, off the middle of the face (corner.x) on the texture. Nothing if 0
			float4 lid; // the inner and outer corner to the side, how high they are and the middle of the upper lid
			// the wet skin in the inner corners of the eyes, on the texture: where the middle of the face is, how far off that the corner
			// and the eyeball are, how far down the corner is and the lids at the eyeball. Nothing if they are 0
			float4 corner;
			float2 corner_lids;
			float corner_flesh; // how much of the wet skin is seen there, from 0 to 1
			float4 fold[2]; // how far down that is, at places evenly apart
			// where the lips meet, on the texture: the middle of the face, how far off that the corners of the mouth are, and how far down the
			// upper and the lower lip meet in the middle. Nothing if they are 0
			float4 lips;
			float lips_corner; // how far down the corners are
			float lips_apart; // in millimeters, in the middle of the mouth
			float wet; // how wet the lids are and how red what is around the eyes is, from 0 to 1
			float cried;
			bool drawn; // whether most creases are on a texture (skin_drawn_folds)
		};

		// how much is left of what keeps light out around an eye, which a closing lid pulls out. side is off the middle of the face
		float skin_eye_unfolded(float side) {
			SkinFaceParams p = SkinFaceParams(packUint2x32(uint2(uint(skin_detail_model.SkinFaceParamsLow), uint(skin_detail_model.SkinFaceParamsHigh))));
			return 1.0 - smoothstep(0.05, 0.75, side > 0.0 ? p.v[6].x : p.v[6].y);
		}

		SkinFace get_skin_face() {
			SkinFaceParams p = SkinFaceParams(packUint2x32(uint2(uint(skin_detail_model.SkinFaceParamsLow), uint(skin_detail_model.SkinFaceParamsHigh))));
			SkinFace f;
			f.brow = p.v[0].x;
			f.nose = p.v[0].y;
			f.mouth = p.v[0].z;
			f.size = p.v[0].w;
			f.wrinkles = p.v[1].x;
			f.pores = p.v[1].y;
			f.shine = p.v[1].z;
			f.seed = p.v[1].w;
			f.raise_inner = p.v[2].xy;
			f.raise_outer = p.v[2].zw;
			f.frown = p.v[3].xy;
			f.squint = p.v[3].zw;
			f.sneer = p.v[4].xy;
			f.smile = p.v[4].zw;
			f.sad = p.v[5].xy;
			f.pucker = p.v[5].z;
			f.chin = p.v[5].w;
			f.closed = p.v[6].xy;
			f.fold_across = p.v[6].zw;
			f.lid = p.v[7];
			f.corner = p.v[8];
			f.corner_lids = p.v[9].xy;
			f.corner_flesh = p.v[9].z;
			f.fold[0] = p.v[10];
			f.fold[1] = p.v[11];
			f.lips = p.v[12];
			f.lips_corner = p.v[13].x;
			f.lips_apart = p.v[13].y;
			f.wet = p.v[13].z;
			f.cried = p.v[13].w;
			f.drawn = skin_detail_model.SkinFoldsTexture != -1;
			return f;
		}

		uint skin_hash(int3 p) {
			uint3 q = uint3(p) * uint3(1597334673u, 3812015801u, 2798796415u);
			uint n = (q.x ^ q.y ^ q.z) * 1597334673u;
			n ^= n >> 15;
			n *= 2246822519u;
			return n ^ (n >> 13);
		}

		float skin_hash1(int3 p) {
			return float(skin_hash(p)) / 4294967295.0;
		}

		// value noise from -1 to 1 in w and its slope
		float4 skin_noise(float3 p) {
			int3 i = int3(floor(p));
			float3 f = p - floor(p);
			float3 u = f * f * (3.0 - 2.0 * f);
			float3 du = 6.0 * f * (1.0 - f);
			float a = skin_hash1(i), b = skin_hash1(i + int3(1, 0, 0)), c = skin_hash1(i + int3(0, 1, 0)), d = skin_hash1(i + int3(1, 1, 0));
			float e = skin_hash1(i + int3(0, 0, 1)), g = skin_hash1(i + int3(1, 0, 1)), h = skin_hash1(i + int3(0, 1, 1)), j = skin_hash1(i + int3(1, 1, 1));
			float k1 = b - a, k2 = c - a, k3 = e - a;
			float k4 = a - b - c + d, k5 = a - c - e + h, k6 = a - b - e + g, k7 = -a + b + c - d + e - g - h + j;
			float3 slope = du * float3(
				k1 + k4 * u.y + k6 * u.z + k7 * u.y * u.z,
				k2 + k5 * u.z + k4 * u.x + k7 * u.z * u.x,
				k3 + k6 * u.x + k5 * u.y + k7 * u.x * u.y
			);
			float value = a + k1 * u.x + k2 * u.y + k3 * u.z + k4 * u.x * u.y + k5 * u.y * u.z + k6 * u.z * u.x + k7 * u.x * u.y * u.z;
			return float4(slope * 2.0, value * 2.0 - 1.0);
		}

		// what a patch of skin that repeats adds to the slope, seen from the front, the side and below. at is in patches and in w is how deep or high it is
		float4 skin_patch(int patch, float3 at, float3 at_dx, float3 at_dy, float3 share) {
			float4 sum = float4(0.0);

			if (share.z > 0.0) {
				float3 t = TEXTURE(patch).SampleGrad(at.yx, at_dx.yx, at_dy.yx).xyz;
				float2 s = (t.xy * 255.0 - 128.0) / 127.0;
				sum += float4(s.y, s.x, 0.0, t.z) * share.z;
			}

			if (share.y > 0.0) {
				float3 t = TEXTURE(patch).SampleGrad(at.zx + 0.37, at_dx.zx, at_dy.zx).xyz;
				float2 s = (t.xy * 255.0 - 128.0) / 127.0;
				sum += float4(s.y, 0.0, s.x, t.z) * share.y;
			}

			if (share.x > 0.0) {
				float3 t = TEXTURE(patch).SampleGrad(at.yz + 0.71, at_dx.yz, at_dy.yz).xyz;
				float2 s = (t.xy * 255.0 - 128.0) / 127.0;
				sum += float4(0.0, s.x, s.y, t.z) * share.x;
			}

			return sum;
		}

		// skin whose lines run the way they do on a face, by SkinWaysTexture. The texture of the head is cut into hexagons of about 7 millimeters, each
		// looks up once which way that is and turns and moves the patches by it, and three neighbours are blended ("practical real-time
		// hex-tiling" by Mikkelsen). The maps and most of the numbers are of photohuman, see models/gnm/source/gnm_fine.py of goluwa-assets.
		// scale_u and scale_v are the gradients of u and v on the skin, along and across the tangent for each millimeter.
		// Returns the slopes along those, how dark it is and how much of the slope is too small for a pixel
		#define SKIN_WAYS 1400.0
		#define SKIN_WAYS_SIZE 128.0
		#define SKIN_HEXAGONS 90.0
		// how many millimeters a patch is
		#define SKIN_ALONG_TILE 16.0
		float4 skin_along(float2 uv, float2 dx, float2 dy, float2 scale_u, float2 scale_v) {
			float2 at = float2(uv.x - uv.y * 0.57735, uv.y * 1.154701) * SKIN_HEXAGONS;
			float2 corner = floor(at);
			float2 in_it = at - corner;
			float rest = 1.0 - in_it.x - in_it.y;
			bool lower = rest > 0.0;
			float2 cells[3];
			cells[0] = lower ? corner : corner + 1.0;
			cells[1] = lower ? corner + float2(0.0, 1.0) : corner + float2(1.0, 0.0);
			cells[2] = lower ? corner + float2(1.0, 0.0) : corner + float2(0.0, 1.0);
			float3 share = lower ? float3(rest, in_it.y, in_it.x) : float3(-rest, 1.0 - in_it.y, 1.0 - in_it.x);
			share = share * share * share;
			share /= share.x + share.y + share.z;
			share = max(share - 0.09, float3(0.0));
			share /= share.x + share.y + share.z;
			// a mix of patterns that differ is flatter than each of them
			float flat = 1.0 / lerp(1.0, length(share), 0.8);
			float4 sum = float4(0.0);

			for (int i = 0; i < 3; i++) {
				if (share[i] <= 0.0) continue;

				float2 middle = float2(cells[i].x + cells[i].y * 0.5, cells[i].y * 0.8660254) / SKIN_HEXAGONS;
				float2 texel = (clamp(floor(middle * SKIN_WAYS_SIZE), 0.0, SKIN_WAYS_SIZE - 1.0) + 0.5) / SKIN_WAYS_SIZE * float2(1.0, 0.5);
				float4 way = (TEXTURE(skin_detail_model.SkinWaysTexture).SampleLevel(texel, 0.0) * 255.0 - 128.0) / 127.0 * SKIN_WAYS;
				float3 kind = TEXTURE(skin_detail_model.SkinWaysTexture).SampleLevel(texel + float2(0.0, 0.5), 0.0).xyz;
				float pored = smoothstep(0.12, 0.88, kind.x);
				float strong = kind.y * 2.0;
				float scale = 1.0 / (SKIN_ALONG_TILE * max(kind.z * 1.5, 0.3));
				int3 cell = int3(int2(cells[i]), 3);
				float3 moved = float3(skin_hash1(cell), skin_hash1(cell + int3(0, 0, 7)), skin_hash1(cell + int3(0, 0, 13)));
				float2 off = uv - middle;
				float2 place = float2(dot(way.xy, off), dot(way.zw, off)) * scale + moved.xy;
				float2 x = float2(dot(way.xy, dx), dot(way.zw, dx)) * scale;
				float2 y = float2(dot(way.xy, dy), dot(way.zw, dy)) * scale;
				float4 pores = TEXTURE(skin_detail_model.SkinPoresTexture).SampleGrad(place, x, y);
				float4 net = TEXTURE(skin_detail_model.SkinLinesTexture).SampleGrad(place + moved.yz, x, y);
				pores.xy = pores.xy * 2.0 - 1.0;
				net.xy = net.xy * 2.0 - 1.0;
				float4 found = lerp(
					float4(net.xy, net.z - 0.034, net.w - dot(net.xy, net.xy)),
					float4(pores.xy, pores.z - 0.044, pores.w - dot(pores.xy, pores.xy)),
					pored
				);
				float2 slope = found.x * (way.x * scale_u + way.y * scale_v) + found.y * (way.z * scale_u + way.w * scale_v);
				sum += share[i] * float4(slope * flat * strong, found.z * strong, max(found.w, 0.0) * strong * strong);
			}

			return sum;
		}

		// a fold of skin over one unit of x: round between sharp valleys, which lie at whole numbers
		float skin_fold(float x) {
			float s = sin(x * PI);
			return sqrt(s * s + 0.012);
		}

		// a single crease at 0, with the skin next to it pushed up
		float skin_crease(float x, float width) {
			float t = x / width;
			return 0.3 * exp(-t * t * 0.08) - 0.5 * exp(-t * t * 0.4) - 0.45 * exp(-t * t * 3.0);
		}

		float skin_band(float x, float low, float high, float soft) {
			return smoothstep(low - soft, low + soft, x) * (1.0 - smoothstep(high - soft, high + soft, x));
		}

		// how high the skin is with the creases of the expression, in millimeters. Most lie where those of old skin do on our
		// heads (head_wrinkles.dds), as those come from the same folding, so that the two deepen each other
		float skin_wrinkle_height(SkinFace f, float3 q, float3 wander) {
			// the back of the head is as high and as far to the side as the face
			if (q.z < -0.7) return 0.0;

			float side = smoothstep(-0.12, 0.12, q.y);
			float a = abs(q.y);
			float h = q.x;
			float height = 0.0;
			#define SKIN_PULL(w) lerp(w.y, w.x, side)

			// the forehead, in lines that go along with the brows and are broken here and there
			float raise = lerp(SKIN_PULL(f.raise_inner), SKIN_PULL(f.raise_outer), smoothstep(0.15, 0.6, a));
			float above = h - f.brow;

			if (raise > 0.0 && above > 0.0) {
				// they are the highest above the outer half of a brow and bend down around its end
				float arch = above - 0.05 * smoothstep(0.05, 0.45, a) + 0.3 * smoothstep(0.55, 1.1, a) + wander.x * 0.05;
				float x = arch / 0.165;
				float shape = skin_band(arch, 0.1, 0.72, 0.09) * (1.0 - smoothstep(0.75, 1.05, a + wander.y * 0.12));
				shape *= saturate(0.75 + 0.5 * sin(floor(x + 0.5) * 2.4 + f.seed + wander.z * 1.5));
				height += (skin_fold(x) - 0.6) * raise * shape * 1.5;
			}

			// between the brows: two upright lines, and some lying ones at the root of the nose
			float frown = SKIN_PULL(f.frown);
			float sneer = SKIN_PULL(f.sneer);

			if (max(frown, sneer) > 0.0) {
				float line = 0.145 + max(-above, 0.0) * 0.4 + wander.x * 0.015;
				height += skin_crease(a - line, 0.03) * skin_band(above, -0.08, 0.15, 0.1) * frown * (1.05 + 0.35 * wander.z);
				height += skin_crease(a - line - 0.11, 0.025) * skin_band(above, 0.02, 0.12, 0.1) * frown * 0.35;
				float root = (h - f.brow * 0.35 + wander.x * 0.02 - a * 0.15) / 0.085;
				// the brows that come together fold the skin between their lower ends
				height += skin_crease(h - f.brow * 0.55 + wander.x * 0.02, 0.028) * (1.0 - smoothstep(0.08, 0.2, a)) * frown * 0.8;
				float bare = f.drawn ? 0.0 : 1.0;
				height += bare * (skin_fold(root) - 0.6) * skin_band(h, f.brow * 0.35 - 0.14, f.brow * 0.35 + 0.08, 0.05) * (1.0 - smoothstep(0.08, 0.17, a)) * max(frown * 0.4, sneer) * 0.35;
				// the sides of the nose
				float bridge = (h * 0.75 + a * 0.9 + wander.x * 0.02) / 0.075;
				height += bare * (skin_fold(bridge) - 0.6) * skin_band(h, f.nose * 0.6, f.nose * 0.12, 0.07) * skin_band(a, 0.09, 0.24, 0.05) * sneer * 0.3;
			}

			// crow's feet, fanned out from the outer corner of the eye and bent down, and the lines below it
			float squint = SKIN_PULL(f.squint);

			if (squint > 0.0) {
				if (!f.drawn) {
					float2 corner = float2(max(a - 0.68, 0.0) + max(0.08 - q.z, 0.0), h + 0.03);
					float out_from = length(corner);
					float angle = atan2(corner.y + corner.x * corner.x * 0.5, max(corner.x, 1e-3));
					float feet = angle / 0.33 + wander.x * 0.35 + 0.5;
					float fan = skin_band(out_from, 0.25, 0.54 + wander.y * 0.08, 0.08) * (1.0 - smoothstep(0.65, 1.05, abs(angle + 0.1))) * step(0.68, a);
					height += (skin_fold(feet) - 0.6) * fan * squint * 0.6;
					float below = length(float2((a - 0.5) * 0.85, h - 0.03));
					float bags = (below + wander.x * 0.012) / 0.075;
					height += (skin_fold(bags) - 0.6) * skin_band(below, 0.29, 0.42, 0.04) * smoothstep(0.1, 0.22, -h) * skin_band(a, 0.3, 0.72, 0.08) * squint * 0.15;
				}

				// from the inner corner of the eye down over the cheek, which is pushed up against it
				float over = a - 0.27;
				float trough = h - f.lid.z + 0.125 + over * (1.2 - 1.8 * over) + wander.x * 0.015;
				height += skin_crease(trough * 0.75, 0.035) * skin_band(a, 0.25, 0.54, 0.06) * squint * 0.6;
			}

			// from above the wing of the nose close past the corner of the mouth to below it, with the cheek pushed over it, and one more
			// beside it. It is a sharp line next to the nose and gets wider and shallower on its way, deeper on some than on others
			float smile = SKIN_PULL(f.smile);
			float cheek = max(smile, sneer * 0.7);

			if (cheek > 0.0) {
				float top = f.nose + 0.15;
				float down = max(top - h, 0.0);
				float way = saturate(down / (top - f.mouth + 0.3));
				float line = 0.235 + 0.34 * (1.0 - exp(-down * 2.1)) + wander.x * 0.02;
				float x = a - line;
				float along = smoothstep(0.0, 0.12, way) * (1.0 - smoothstep(0.6, 1.0, way));
				float person = 0.95 + 0.3 * sin(f.seed * 1.7) + 0.2 * wander.z;
				height += (skin_crease(x, lerp(0.042, 0.08, way)) * lerp(0.9, 0.75, way) + 0.6 * (smoothstep(-0.02, 0.07, x) * (1.0 - smoothstep(0.07, 0.34, x)))) * along * cheek * person;
				height += skin_crease(x - 0.15 - wander.y * 0.02, 0.04) * skin_band(h, f.mouth - 0.06, f.mouth + 0.2, 0.08) * smile * person * 0.25;
			}

			// down and out from the corners of the mouth
			float sad = SKIN_PULL(f.sad);

			if (sad > 0.0) {
				float down = f.mouth - h;
				height += skin_crease((a - 0.47 - max(down - 0.2, 0.0) * 0.6 + wander.x * 0.02) * 0.9, 0.04) * skin_band(down, 0.12, 0.33, 0.07) * sad * 0.6;
			}

			// upright lines around pursed lips
			if (f.pucker > 0.0 && !f.drawn) {
				float2 from = float2(q.y, (h - f.mouth) * 1.6);
				float ring = skin_band(length(from), 0.24, 0.42, 0.06);
				height += (skin_fold(q.y / (0.075 + abs(from.y) * 0.05) + wander.x * 0.3) - 0.6) * ring * f.pucker * 0.22;
			}

			// a chin that is pushed up is dimpled
			if (f.chin > 0.0) {
				float there = (1.0 - smoothstep(0.12, 0.34, a)) * skin_band(f.mouth - h, 0.22, 0.6, 0.08);

				if (there > 0.0) height += skin_noise(q * 17.0).w * there * f.chin * 0.35;
			}

			#undef SKIN_PULL
			return height;
		}

		// how far the skin at a place is pushed together by the muscles that fold it, from 0 to 1
		float skin_squeeze(SkinFace f, float3 q) {
			float side = smoothstep(-0.12, 0.12, q.y);
			float a = abs(q.y);
			float h = q.x;
			float above = h - f.brow;
			#define SKIN_PULL(w) lerp(w.y, w.x, side)
			float squeeze = lerp(SKIN_PULL(f.raise_inner), SKIN_PULL(f.raise_outer), smoothstep(0.15, 0.6, a)) * smoothstep(0.02, 0.2, above);
			squeeze = max(squeeze, 0.8 * SKIN_PULL(f.frown) * skin_band(above, -0.4, 0.0, 0.07) * (1.0 - smoothstep(0.24, 0.4, a)));
			float sneer = SKIN_PULL(f.sneer);
			squeeze = max(squeeze, sneer * skin_band(h, f.nose * 0.8, f.brow - 0.1, 0.1) * (1.0 - smoothstep(0.26, 0.38, a)));
			squeeze = max(squeeze, SKIN_PULL(f.squint) * smoothstep(0.24, 0.36, a) * skin_band(h, -0.5, 0.3, 0.12));
			float smile = max(SKIN_PULL(f.smile), sneer * 0.7);
			squeeze = max(squeeze, smile * smoothstep(0.2, 0.3, a) * skin_band(h, f.mouth - 0.15, f.nose + 0.1, 0.1));
			squeeze = max(squeeze, f.pucker * (1.0 - smoothstep(0.35, 0.5, length(float2(a, (h - f.mouth) * 1.4)))));
			squeeze = max(squeeze, SKIN_PULL(f.sad) * smoothstep(0.15, 0.3, a) * (1.0 - smoothstep(f.mouth - 0.1, f.mouth, h)));
			#undef SKIN_PULL
			return saturate(squeeze);
		}

		// the creases of a texture, which are the ones that stay with age and deepen when the skin is pushed together. across is how many
		// millimeters the whole texture of the head is along u and v. Returns the slopes along those and how deep it is, in millimeters
		float3 skin_drawn_folds(SkinFace f, float2 uv, float3 q, float3 wander, float2 across) {
			float2 at = (uv - skin_detail_model.SkinFoldsPlace.xy) / skin_detail_model.SkinFoldsPlace.zw;

			if (any(at <= 0.0) || any(at >= 1.0)) return float3(0.0);

			// no two sides are the same, so that half of all people have them the other way around
			float hand = frac(f.seed * 1.37) > 0.5 ? -1.0 : 1.0;

			if (hand < 0.0) at.y = 1.0 - at.y;

			float2 slope = (sample_texture(TEXTURE(skin_detail_model.SkinFoldsTexture), at).xy * 255.0 - 128.0) / 127.0;
			// how much of the depth stays when nothing pulls, and the depth
			float2 depth = sample_texture(TEXTURE(skin_detail_model.SkinFoldsDepthTexture), at).xy;
			float age = skin_detail_model.SkinWear.x;
			// some have more of them here, others there
			float person = saturate(0.85 + wander.y * 0.5 + 0.25 * sin(f.seed * 2.3 + floor(q.x * 3.0)));
			float resting = depth.x * min(age / 0.6, 1.5) * person;
			// skin that is thick and full folds less
			float most = lerp(0.6, 1.0, saturate(age / 0.6)) * f.wrinkles;
			float amount = lerp(resting, max(most, resting), skin_squeeze(f, q));
			// the texture is of the size of a real head, in millimeters for every pixel of SkinSize
			slope *= amount * SKIN_FOLDS_SCALE * skin_detail_model.SkinSize / max(across, float2(1e-3));
			return float3(slope.x, slope.y * hand, depth.y * 1.7 * amount * SKIN_FOLDS_SCALE);
		}

		// a place in the wet corner of an eye: x is how far it is from the corner to the eyeball, y how far from the upper lid to the lower one and z
		// how far into it, in shares of its height at the eyeball, below 0 outside
		float3 skin_corner(SkinFace f, float2 uv) {
			float t = (abs(uv.y - f.corner.x) - f.corner.y) / (f.corner.z - f.corner.y);
			float open = pow(saturate(t), 0.7);
			float upper = lerp(f.corner.w, f.corner_lids.x, open);
			float lower = lerp(f.corner.w, f.corner_lids.y, open);
			float within = min(uv.x - upper, lower - uv.x) / (f.corner_lids.y - f.corner_lids.x);
			return float3(t, (uv.x - upper) / max(lower - upper, 1e-6), min(within, t * 0.5));
		}

		// where the red flesh begins, on the way from the corner to the eyeball. Before that it is the skin between the lids
		float skin_corner_start(SkinFace f) {
			return lerp(0.55, 0.05, f.corner_flesh);
		}

		// how high it stands: a lump that begins there with small bumps on it, which break the light of lamps up, and a hollow before it. In millimeters
		float skin_corner_height(SkinFace f, float2 uv) {
			float3 place = skin_corner(f, uv);
			float start = skin_corner_start(f);
			float2 lump = float2((place.x - start - 0.45) / 0.45, (place.y - 0.6) / 0.35);
			float round_ = exp(-dot(lump, lump));
			float2 at = float2(place.x * 9.0, place.y * 7.0) + f.seed * 3.1;
			float bumps = sin(at.x + 1.7 * sin(at.y * 0.8)) * sin(at.y + 1.3 * sin(at.x * 0.7 + 2.0));
			float hollow = saturate(4.0 * place.y * (1.0 - place.y)) * (1.0 - smoothstep(start - 0.1, start + 0.25, place.x)) * smoothstep(-0.1, 0.2, place.x);
			return round_ * (0.28 + 0.035 * bumps) - 0.12 * hollow;
		}

		// how much light is kept out where the lips meet: a line as long as they are closed. Below it they go into the mouth, which stays dark
		float skin_lips_occlusion(SkinFace f, float2 uv, float2 millimeters) {
			float across = abs(uv.y - f.lips.x);
			float t = saturate(across / f.lips.y);
			// both lips go to the corner in the same way
			float bent = t * t * t;
			float upper = lerp(f.lips.z, f.lips_corner, bent);
			float lower = lerp(f.lips.w, f.lips_corner, bent);
			float2 off = float2(max(upper - uv.x, uv.x - lower), max(across - f.lips.y, 0.0)) * millimeters;
			float apart = f.lips_apart * (1.0 - t * t);
			float edge = 0.95 / (1.0 + apart * apart * 0.5);

			// the inside of the lips is seen when they are apart, and light gets there
			if (off.x < 0.0 && off.y <= 0.0) return lerp(edge, 0.97, 1.0 - exp(off.x / (1.0 + apart * 3.0)));

			float away = length(max(off, float2(0.0)));
			return edge * (0.8 * exp(-away / 0.5) + 0.2 * exp(-away / 2.0));
		}

		// how far down the texture the fold above the upper lid is, t is from its inner to its outer end
		float skin_fold_line(SkinFace f, float t) {
			float at = saturate(t) * 7.0;
			int i = min(int(at), 6);
			float x = at - float(i);
			int4 k = clamp(int4(i - 1, i, i + 1, i + 2), int4(0), int4(7));
			float a = f.fold[k.x / 4][k.x % 4], b = f.fold[k.y / 4][k.y % 4], c = f.fold[k.z / 4][k.z % 4], d = f.fold[k.w / 4][k.w % 4];
			return b + 0.5 * x * (c - a + x * (2.0 * a - 5.0 * b + 4.0 * c - d + x * (3.0 * (b - c) + d - a)));
		}

		// how deep below the fold above the upper lid it is, which the mesh has: hardly any light gets there. The lid comes out of it as it
		// closes, and a brow that is raised pulls it open: the skin that was in there is in the light then, and lies on the
		// eyeball (skin_around_ball)
		float skin_below_fold(SkinFace f, float2 uv, float closed, float opened) {
			float t = (abs(uv.y - f.corner.x) - f.fold_across.x) / (f.fold_across.y - f.fold_across.x);

			if (t <= 0.0 || t >= 1.0) return 0.0;

			float line = skin_fold_line(f, t);
			float slope = (skin_fold_line(f, t + 0.02) - line) / (0.02 * (f.fold_across.y - f.fold_across.x));
			// in pixels of the texture, which are half a millimeter
			float above = (line - uv.x) / sqrt(1.0 + slope * slope) * skin_detail_model.SkinSize;
			float pit = above > 0.0 ? 1.0 - smoothstep(1.2, 3.6, above) : exp(above * 0.4);
			pit *= 0.75 * (1.0 - smoothstep(0.5, 0.82, t));
			// the skin touches in a thin line, below what hangs over it, which goes on beside the eye
			float touch = (above + lerp(1.4, 0.3, smoothstep(0.45, 0.75, t))) / lerp(1.2, 0.8, smoothstep(0.45, 0.75, t));
			pit = max(pit, exp(-touch * touch) * (1.0 - smoothstep(0.55, 0.95, t)) * lerp(1.0, lerp(0.5, 1.0, saturate(skin_detail_model.SkinWear.x)), smoothstep(0.4, 0.6, t)));
			return pit * (1.0 - opened) * smoothstep(0.04, 0.22, t) * lerp(1.0, 0.1, smoothstep(0.05, 0.8, closed));
		}

		// how much light the dent around the eyeball keeps out, which is there when the fold is open: an arc from one corner of the eye to the
		// other. This is where the skin is at rest, and what ends up at the edge of the eyeball is a little above the lid then. The rest of
		// what is dark there is a shadow, which depends on where the light is
		float skin_around_ball(SkinFace f, float a, float h) {
			float2 size = float2(0.5 * (f.lid.y - f.lid.x), max(f.lid.w - f.lid.z, 0.0) + 0.05);
			float2 at = float2(a - 0.5 * (f.lid.x + f.lid.y), h - f.lid.z) / max(size, float2(0.01));

			if (at.y <= 0.0) return 0.0;

			float off = length(at) - 1.0;
			off /= off > 0.0 ? 0.7 : 0.4;
			return exp(-off * off) * smoothstep(0.0, 0.5, at.y) * 0.3;
		}

		// the skin of the upper lid is thin and creased along the fold, as it slides below it. The slopes along u and v, how deep it is in a
		// crease and how much of the lid it is
		float4 skin_lid_creases(SkinFace f, float2 uv, float pixel) {
			float middle = uv.y - f.corner.x;
			float t = (abs(middle) - f.fold_across.x) / (f.fold_across.y - f.fold_across.x);

			if (t <= 0.0 || t >= 1.0) return float4(0.0);

			float line = skin_fold_line(f, t);
			float below = (uv.x - line) * skin_detail_model.SkinSize;
			float there = smoothstep(-1.0, 1.5, below) * (1.0 - smoothstep(12.0, 17.0, below)) * smoothstep(0.03, 0.15, t) * (1.0 - smoothstep(0.5, 0.75, t));

			if (there <= 0.0) return float4(0.0);

			float slope = (skin_fold_line(f, t + 0.02) - line) / (0.02 * (f.fold_across.y - f.fold_across.x));
			// millimeters
			float2 at = float2(below, abs(middle) * skin_detail_model.SkinSize) * 0.43;
			float age = saturate(skin_detail_model.SkinWear.x);
			float seen = 1.0 - smoothstep(0.3, 0.9, pixel);
			float2 rise = float2(0.0);
			float crease = 0.0;
			float side = middle > 0.0 ? 0.0 : 31.0;
			at.x += skin_noise(float3(at.y / 3.5, at.x / 3.0, f.seed + side)).w * 0.45;

			for (int i = 0; i < 2; i++) {
				float2 cell = i == 0 ? float2(0.62, 4.2) : float2(0.3, 1.5);
				float4 n = skin_noise(float3(at / cell, f.seed * 3.1 + side + float(i) * 7.0));
				// sharp where it goes through 0, round between
				float line_there = exp(-n.w * n.w * 9.0);
				float deep = (i == 0 ? 0.11 : 0.05) * lerp(0.75, 1.5, age);
				rise += 18.0 * n.w * line_there * n.xy / cell * deep;
				crease += line_there * (i == 0 ? 0.65 : 0.35);
			}

			float4 fine = skin_noise(float3(at / 0.26, f.seed + side));
			rise += fine.xy / 0.26 * 0.022;
			rise.y -= rise.x * slope;
			return float4(float2(rise.x, middle > 0.0 ? rise.y : -rise.y) * seen, crease * seen, 1.0) * there;
		}

		// stretch is how much longer the skin has become by the flexes of the face, less than 0 where it is pressed together (Wrinkles of
		// Polygon3D.Skin.Flexes)
		void add_skin_detail(inout Surface s, float2 uv, float3x3 tbn, float stretch) {
			if (skin_detail_model.SkinFaceMap == -1) return;

			float2 texel = 1.0 / float2(texture_size(TEXTURE(skin_detail_model.SkinFaceMap), 0));
			float2 dx = ddx(uv);
			float2 dy = ddy(uv);
			float4 here = TEXTURE(skin_detail_model.SkinFaceMap).SampleLevel(uv, 0.0);

			if (abs(here.w) < 0.5) return;

			SkinFace f = get_skin_face();
			float3 along_u = (TEXTURE(skin_detail_model.SkinFaceMap).SampleLevel(uv + float2(texel.x, 0.0), 0.0).xyz - here.xyz) / texel.x;
			float3 along_v = (TEXTURE(skin_detail_model.SkinFaceMap).SampleLevel(uv + float2(0.0, texel.y), 0.0).xyz - here.xyz) / texel.y;
			float3 T = normalize(along_u + float3(1e-9, 0.0, 0.0));
			float3 B = normalize(along_v - T * dot(along_v, T) + float3(0.0, 1e-9, 0.0));
			float3 q = here.xyz;
			// millimeters from here on
			float size = f.size * 1000.0;
			float pixel = max(length(along_u * dx.x + along_v * dx.y), length(along_u * dy.x + along_v * dy.y)) * size;

			float3 P = q * size + f.seed * 37.0;
			// what is oily shines: the nose, the middle of the forehead and the chin
			float a = abs(q.y);
			float nose = (1.0 - smoothstep(0.12, 0.34, a)) * skin_band(q.x, f.nose - 0.12, f.brow * 0.6, 0.12);
			float forehead = (1.0 - smoothstep(0.25, 0.9, a)) * skin_band(q.x, f.brow + 0.1, f.brow + 0.85, 0.2) * 0.75;
			float chin = (1.0 - smoothstep(0.1, 0.35, a)) * skin_band(q.x, f.mouth - 0.55, f.mouth - 0.2, 0.1) * 0.6;
			float front = smoothstep(-0.5, 0.0, q.z);
			float oil = max(nose, max(forehead, chin)) * front;
			float3 slope = float3(0.0);
			float4 patches = skin_noise(P / 9.0);
			// the skin of the body, which the neck goes on as, has none of it
			float2 head = float2(uv.x, abs(uv.y - 0.5)) * 1372.0;
			float neck = head.x + max(head.y - 80.0, 0.0) * 0.55;
			float on_head = 1.0 - smoothstep(590.0, 690.0, neck);
			float detail = f.pores * on_head * (1.0 - 0.75 * saturate(skin_detail_model.SkinFinish.g));
			// the edge of the lower lid is smooth and wet, that of the upper one is seen from below
			float moist = saturate(skin_painted_lid * 1.6) * smoothstep(403.0, 409.0, uv.x * skin_detail_model.SkinSize);
			float4 lid_creases = f.fold_across.y > 0.0 ? skin_lid_creases(f, uv, pixel) : float4(0.0);
			lid_creases *= 1.0 - max(skin_painted_lid, 0.0);
			// a raised brow pulls them out, and even skin has hardly any
			float brow_raised = q.y > 0.0 ? f.raise_inner.x + f.raise_outer.x : f.raise_inner.y + f.raise_outer.y;
			float lid_opened = smoothstep(0.0, 1.0, brow_raised * 0.75);
			lid_creases.xyz *= (1.0 - 0.85 * lid_opened) * (1.0 - 0.9 * saturate(skin_detail_model.SkinFinish.g));
			lid_creases.w *= 1.0 - 0.7 * lid_opened;
			detail *= (1.0 - 0.95 * moist) * (1.0 - 0.9 * lid_creases.w);
			slope += skin_noise(P / 1.1 + 5.0).xyz / 1.1 * 0.09 * moist;
			// tears on the lids and next to them. They lie thicker below the eye and end here and there, and fill what is fine
			float2 from_eye = float2((a - 0.5 * (f.lid.x + f.lid.y)) / max(0.5 * (f.lid.y - f.lid.x), 0.05), q.x - f.lid.z);
			float wet_skin = 0.0;

			if (f.wet > 0.0) {
				float reach = 0.03 + 0.07 * f.wet + 0.02 * patches.w;
				float2 off = float2(from_eye.x / 1.2, (from_eye.y + 0.02) / (0.09 + reach));
				float some = skin_noise(P / 2.4 + 61.0).w * 0.22 + skin_noise(P / 0.9 + 67.0).w * 0.08;
				wet_skin = smoothstep(1.05, 0.6, length(off) + some) * front * f.wet;
				wet_skin = max(wet_skin, saturate(skin_painted_lid) * f.wet);
				detail *= 1.0 - 0.7 * wet_skin;
				// it stands in drops too flat to be seen one by one
				slope += (skin_noise(P / 0.8 + 71.0).xyz / 0.8 * 0.02 + skin_noise(P / 2.0 + 73.0).xyz / 2.0 * 0.07) * wet_skin * (1.0 - smoothstep(0.4, 1.2, pixel));
			}

			// the skin is never quite even
			slope += skin_noise(P / 3.1).xyz / 3.1 * 0.09 * detail * (1.0 - smoothstep(0.8, 2.0, pixel));
			float dents = 0.0;
			float rough = 0.0;
			// how much higher than what is around it
			float high = 0.0;

			// slopes along the tangent and across it
			float2 fine = float2(0.0);
			float lips_on = smoothstep(0.08, 0.45, skin_painted_lips);

			if (skin_detail_model.SkinWaysTexture != -1 && pixel < 4.0) {
				float real = size / SKIN_FOLDS_SCALE;
				float real_pixel = pixel / SKIN_FOLDS_SCALE;
				float u_length = max(length(along_u) * real, 1e-3);
				float v_beside = dot(along_v, T) * real;
				float v_across = max(dot(along_v, B) * real, 1e-3);
				float2 scale_u = float2(1.0 / u_length, -v_beside / (u_length * v_across));
				float2 scale_v = float2(0.0, 1.0 / v_across);
				float age = saturate(skin_detail_model.SkinWear.x);
				float much = detail * (1.0 - lips_on) * lerp(0.8, 1.15, age) * (1.0 - smoothstep(0.9, 1.5, real_pixel));

				if (much > 0.0) {
					// a pixel that is wider than a pore takes most of it away, what is left of it is lifted
					float lift = lerp(1.0, 2.2, smoothstep(0.12, 0.34, real_pixel));
					float4 along = skin_along(uv, dx, dy, scale_u, scale_v);
					// light is spread below the skin here, which hides slopes as slight as they are, so that they are steeper. Less so where each
					// of them is seen
					fine += along.xy * lerp(1.4, 2.2, smoothstep(0.03, 0.09, real_pixel)) * much * lift;
					dents = max(along.z, 0.0) * 2.0 * much;
					dents /= 1.0 + 1.5 * dents;
					high = -along.z * 0.7 * much;
					rough = along.w * 0.5 * much * much;
				}

				if (skin_detail_model.SkinLipsTexture != -1 && lips_on > 0.01) {
					float2 at = (uv - skin_detail_model.SkinLipsPlace.xy) / skin_detail_model.SkinLipsPlace.zw;

					if (all(at > 0.0) && all(at < 1.0)) {
						float4 groove = TEXTURE(skin_detail_model.SkinLipsTexture).SampleGrad(at, dx / skin_detail_model.SkinLipsPlace.zw, dy / skin_detail_model.SkinLipsPlace.zw);
						groove.xy = groove.xy * 2.0 - 1.0;
						// a smile stretches them flat
						float k = lips_on * f.pores * lerp(1.0, 0.6, saturate(skin_detail_model.SkinFinish.g)) * lerp(0.65, 1.2, age);
						k *= 1.0 - 0.45 * saturate(0.5 * (f.smile.x + f.smile.y));
						// the slopes are in shares of 0.6
						fine += groove.xy * 0.6 * k;
						rough += max(groove.w - dot(groove.xy, groove.xy), 0.0) * 0.36 * k * k;
						// they are redder than the skin between them
						s.albedo *= 1.0 - groove.z * k * float3(0.05, 0.2, 0.17);
						dents = max(dents, groove.z * k * 0.5);
					}
				}
			} else if (skin_detail_model.SkinPoresTexture != -1 && skin_detail_model.SkinLinesTexture != -1 && pixel < 4.0) {
				float scale = SKIN_EYE_DISTANCE / SKIN_GRAIN_TILE;
				// sharper than the size of a pixel asks for, as what is this small is gone too soon otherwise
				float sharp = scale * 0.6;
				float3 at = q * scale + f.seed * 3.7;
				float3 at_dx = (along_u * dx.x + along_v * dx.y) * sharp;
				float3 at_dy = (along_u * dy.x + along_v * dy.y) * sharp;
				float3 share = pow(abs(normalize(cross(T, B))), float3(8.0));
				share = max(share / (share.x + share.y + share.z) - 0.08, float3(0.0));
				share /= share.x + share.y + share.z;
				float age = saturate(skin_detail_model.SkinWear.x);
				// thin skin has lines and hardly a pore: around the eyes. The lips have their own folds
				float eye = 1.0 - smoothstep(0.7, 1.15, length(float2((a - 0.5) / 0.42, (q.x - 0.02) / 0.3)));
				float lips = 1.0 - smoothstep(0.85, 1.15, length(float2(q.y / 0.44, (q.x - f.mouth) / 0.17)));
				float cheek = skin_band(q.x, f.mouth, -0.2, 0.15) * (1.0 - smoothstep(0.4, 0.95, a)) * front;
				// in tenths of a millimeter. They are not the same everywhere
				float some = saturate(0.75 + patches.w * 0.6);
				float deep = lerp(0.45, 1.0, max(nose, max(cheek, max(forehead, chin) * 0.6)));
				deep *= (1.0 - eye) * (1.0 - lips) * front * some * detail * lerp(0.75, 1.15, age);
				float4 pores = skin_patch(skin_detail_model.SkinPoresTexture, at, at_dx, at_dy, share);
				slope += pores.xyz * 0.8 * 1.5 * deep;
				dents = saturate(pores.w * 2.0) * deep;
				// in fiftieths of a millimeter
				float net = lerp(1.0, 0.7, nose) * lerp(1.0, 1.25, eye) * (1.0 - 0.8 * lips) * detail * lerp(0.75, 1.25, age);
				float4 lines = skin_patch(skin_detail_model.SkinLinesTexture, at, at_dx, at_dy, share);
				slope += lines.xyz * 0.5 * 1.6 * net;
				high = (lines.w - SKIN_LINES_MIDDLE) * net;
				// what is too small to be seen one by one still scatters the light
				float unseen = smoothstep(0.03, 0.4, pixel);
				rough = (0.02 * deep * deep + 0.02 * net * net) * unseen;
			}

			float tone = (skin_noise(P / 1.7 + 11.0).w * (1.0 - smoothstep(0.5, 1.2, pixel)) + skin_noise(P / 5.3 + 7.0).w * (1.0 - smoothstep(1.5, 4.0, pixel))) * 0.5;
			float valley = 0.0;
			float2 bump = float2(dot(slope, T), dot(slope, B)) + fine + lid_creases.xy * f.pores;

			if (f.wrinkles > 0.0 && pixel < 4.0) {
				float3 wander = float3(skin_noise(q * 3.3 + f.seed).w, skin_noise(q * 3.3 + f.seed + 19.0).w, skin_noise(q * 2.1 + f.seed + 43.0).w);
				float e = max(pixel, 0.15);
				float fade = f.wrinkles * (1.0 - smoothstep(1.2, 4.0, pixel));
				float height = skin_wrinkle_height(f, q, wander);
				bump.x += (skin_wrinkle_height(f, q + T * (e / size), wander) - height) / e * fade;
				bump.y += (skin_wrinkle_height(f, q + B * (e / size), wander) - height) / e * fade;
				valley = (1.0 - exp(-max(-height - 0.03, 0.0) * 1.8)) * fade;

				if (f.drawn) {
					float3 folds = skin_drawn_folds(f, uv, q, wander, float2(length(along_u), length(along_v)) * size);
					bump += folds.xy;
					valley = max(valley, (1.0 - exp(-max(folds.z - 0.05, 0.0) * 1.2)) * 0.6);
				}
			}

			float3 tangent = tbn[0];
			float3 bitangent = cross(tbn[2], tangent) * sign(here.w);
			s.N = normalize(s.N - tangent * bump.x - bitangent * bump.y);
			// thin skin with blood below it, and little light gets into it
			s.albedo *= lerp(float3(1.0), float3(0.88, 0.68, 0.64), valley);
			float open = 1.0 - 0.85 * valley;
			s.albedo *= lerp(float3(1.0), float3(0.9, 0.78, 0.76), lid_creases.z);
			s.albedo *= 1.0 - dents * float3(0.1, 0.13, 0.14) + high * float3(0.2, 0.3, 0.3);
			// stretched skin has the blood pushed out of it, and it gathers where the skin is pressed together. About what the maps of the g-man have
			float tight = smoothstep(0.02, 0.6, stretch);
			float slack = smoothstep(0.02, 0.35, -stretch);
			// lips are red by nothing but blood
			float3 pale = lerp(float3(1.05, 1.1, 1.04), float3(1.12, 1.4, 1.28), saturate(skin_painted_lips));
			s.albedo *= lerp(float3(1.0), pale, tight * front) * lerp(float3(1.0), float3(0.97, 0.88, 0.88), slack * front);
			// blood lies unevenly below it
			s.albedo *= 1.0 + float3(0.07, 0.15, 0.14) * tone * detail;
			float roughness = sqrt(s.roughness_alpha);
			float uneven = patches.w * (1.0 - smoothstep(3.0, 9.0, pixel));
			float cavity = (1.0 - dents * 0.35) * clamp(1.0 + high * 1.6, 0.5, 1.6);

			if (s.secondary_specular > 0.0) {
				// the skin itself is dull, which is the second specular layer. On top of it is a thin film of oil, whose shine has an edge: thick on
				// the nose, less on the cheekbones and the lids. It lies in patches and is worn off here and there
				float wet_lips = 1.0 - smoothstep(0.75, 1.0, length(float2(q.y / 0.4, (q.x - f.mouth) / 0.13)));

				// wet where they meet, dry further out
				if (skin_painted_lips >= 0.0) wet_lips = lerp(smoothstep(0.3, 0.6, skin_painted_lips) * 0.4, 0.8, smoothstep(0.72, 0.98, skin_painted_lips)) * lerp(1.0, 0.45, saturate(skin_detail_model.SkinWear.x));

				float cheekbone = exp(-dot(float2(a - 0.72, q.x + 0.32), float2(a - 0.72, q.x + 0.32)) * 14.0) * 0.35;
				float lid = exp(-dot(float2((a - 0.5) * 1.6, (q.x - 0.16) * 3.5), float2((a - 0.5) * 1.6, (q.x - 0.16) * 3.5)) * 6.0) * 0.4;
				float film = max(oil, max(max(cheekbone, lid) * front, wet_lips * 0.75));
				float worn = skin_noise(P / 14.0 + 23.0).w * 0.5 + uneven * 0.45 + skin_noise(P / 2.6 + 31.0).w * 0.4 * (1.0 - smoothstep(0.8, 2.0, pixel));
				film = saturate(film * (1.35 + worn * 1.8) * f.shine) * lerp(1.0, 0.7, saturate(skin_detail_model.SkinWear.x)) * (1.0 - valley);
				// in the pores and between the mounds it does not lie even
				film *= 1.0 - saturate(dents * 0.7 - high * 1.5);
				roughness += (0.06 - 0.24 * film + uneven * 0.03) * on_head + dents * 0.06 + valley * 0.12;
				s.specular *= cavity * lerp(1.0, 1.0 + 0.8 * film, on_head);
			} else {
				roughness += (lerp(0.05, -0.18, oil) + uneven * 0.05) * f.shine + dents * 0.1 + valley * 0.15;
				s.specular *= cavity * lerp(0.9, 1.35, oil);
			}

			roughness = clamp(roughness, 0.25, 1.0);
			s.roughness_alpha = min(sqrt(pow(roughness, 4.0) + rough), 1.0);

			if (f.cried > 0.0) {
				// blood behind the thin skin of the lids, the most at their edges and in the corners
				float2 off = float2(from_eye.x / 1.3, (from_eye.y + 0.01) / 0.17);
				float flush = exp(-dot(off, off) * 1.2) * front * (0.75 + 0.15 * patches.w);
				flush = max(flush, saturate(skin_painted_lid * 1.3));
				s.albedo *= pow(float3(0.96, 0.66, 0.67), float3(flush * f.cried));
			}

			if (wet_skin > 0.0) {
				// water on skin takes the edge between it and the air away, so that it is darker, and has a shine of its own
				s.albedo *= lerp(float3(1.0), float3(0.93, 0.89, 0.88), wet_skin);
				s.roughness_alpha = lerp(s.roughness_alpha, 0.08, wet_skin);
				s.specular = lerp(s.specular, 1.2, wet_skin);
				s.secondary_specular *= 1.0 - 0.7 * wet_skin;
			}

			// tears lie on it
			s.roughness_alpha = lerp(s.roughness_alpha, 0.075, moist);
			s.specular = lerp(s.specular, 1.0, moist);

			if (f.corner.z > 0.0) {
				// the pit between the eye and the nose, which the brow, the nose and the lids keep light from. It is too small and shallow
				// for the shadows and the occlusion of the scene
				float2 pit = float2(a - f.lid.x - 0.035, q.x - f.lid.z + 0.01) / float2(0.09, 0.115);
				float shaded = exp(-dot(pit, pit)) * smoothstep(-0.6, -0.3, q.z);
				open *= 1.0 - 0.82 * shaded;
				float3 place = skin_corner(f, uv);

				if (place.x > -0.3 && place.x < 1.6 && place.z > -0.4) {
					float2 step = float2(0.03 * (f.corner_lids.y - f.corner_lids.x));
					float high = skin_corner_height(f, uv);
					float2 rise = float2(skin_corner_height(f, uv + float2(step.x, 0.0)), skin_corner_height(f, uv + float2(0.0, step.y))) - high;
					rise /= step * max(float2(length(along_u), length(along_v)) * size, float2(1e-3));
					// it goes over into the lids
					float there = smoothstep(-0.05, 0.05, place.z);
					float around = smoothstep(-0.25, 0.0, place.z);
					s.N = normalize(s.N - (tangent * rise.x + bitangent * rise.y) * around);
					// skin that little light gets to in the corner itself, and wet flesh from there on
					float start = skin_corner_start(f);
					float flesh = there * smoothstep(start - 0.12, start + 0.25, place.x);
					// the upper lid shades what is right below it
					float below_lid = there * (1.0 - smoothstep(0.0, 0.4, place.y));
					float deep = (there - flesh) * smoothstep(-0.05, 0.25, place.x);
					open *= 1.0 - max(0.55 * deep, 0.6 * below_lid);
					s.albedo *= lerp(float3(1.0), float3(0.72, 0.5, 0.44), max(deep, below_lid * 0.7));
					// it has a color of its own, which the skin of dark people only darkens a little
					float bright = dot(s.albedo, float3(0.3, 0.5, 0.2));
					s.albedo = lerp(s.albedo, float3(0.42, 0.165, 0.145) * lerp(0.55, 1.0, saturate(bright * 2.5)), flesh * 0.8);
					s.roughness_alpha = lerp(s.roughness_alpha, 0.035, flesh);
					s.specular = lerp(s.specular * (1.0 - 0.8 * deep), 1.0, flesh) * (1.0 - 0.7 * below_lid);
					s.secondary_specular *= 1.0 - 0.9 * max(max(deep, flesh), below_lid);
				}
			}

			if (f.fold_across.y > 0.0) {
				float below = skin_below_fold(f, uv, q.y > 0.0 ? f.closed.x : f.closed.y, lid_opened);
				// what gets there is red from the skin around it, as long as it is closed
				s.albedo *= lerp(float3(1.0), float3(0.52, 0.29, 0.24), below * (1.0 - lid_opened));
				open *= 1.0 - 0.8 * below;

				if (lid_opened > 0.0 && q.z > -0.7) open *= 1.0 - skin_around_ball(f, a, q.x) * (1.0 - 0.4 * saturate(skin_detail_model.SkinFinish.g)) * lid_opened * (1.0 - smoothstep(0.05, 0.8, q.y > 0.0 ? f.closed.x : f.closed.y));

				// its shine would be a pale strip there, also on what comes out of it as the lid goes down
				// until the fold is all the way open
				float folded = saturate(skin_below_fold(f, uv, 0.0, smoothstep(1.2, 2.0, brow_raised)) * 1.8);
				s.specular *= 1.0 - 0.95 * folded;
				s.secondary_specular *= 1.0 - 0.95 * folded;
			}

			float2 eye_fold = skin_get_eye_fold(uv);

			if (eye_fold.y > 0.0) {
				float deep = skin_detail_model.SkinFold.x * skin_eye_unfolded(q.y);
				float soft = skin_detail_model.SkinFold.z;
				float2 step = float2(0.4 / skin_detail_model.SkinSize, 0.0);
				float high = skin_get_eye_fold_height(uv);
				float2 rise = float2(skin_get_eye_fold_height(uv + step.xy), skin_get_eye_fold_height(uv + step.yx)) - high;
				rise /= step.x * max(float2(length(along_u), length(along_v)) * size, float2(1e-3));
				rise *= deep * (1.0 - smoothstep(0.6, 2.0, pixel));
				s.N = normalize(s.N - tangent * rise.x - bitangent * rise.y);
				// darkest right below what hangs over it, and softer down the lid than up
				float off = eye_fold.x / soft;
				float below = eye_fold.y * deep * (off > 0.0 ? exp(-off * off) : 0.65 * exp(-off * off / 2.0) + 0.35 * exp(off / 4.0));
				s.albedo *= pow(float3(0.42, 0.25, 0.22), float3(below));
				open *= 1.0 - 0.7 * saturate(below);
				s.specular *= 1.0 - 0.7 * saturate(below);
				s.secondary_specular *= 1.0 - 0.7 * saturate(below);
			}

			float2 eye_pouch = skin_get_eye_pouch(uv);

			if (eye_pouch.y > 0.0) {
				// it is the muscle that a smile and a squint pull together
				float pulled = q.y > 0.0 ? f.squint.x + f.smile.x * 0.5 : f.squint.y + f.smile.y * 0.5;
				float deep = skin_detail_model.SkinPouch.x * (1.0 + 0.5 * saturate(pulled));
				float2 step = float2(0.6 / skin_detail_model.SkinSize, 0.0);
				float high = skin_get_eye_pouch_height(uv);
				float2 rise = float2(skin_get_eye_pouch_height(uv + step.xy), skin_get_eye_pouch_height(uv + step.yx)) - high;
				rise /= step.x * max(float2(length(along_u), length(along_v)) * size, float2(1e-3));
				rise *= 0.75 * deep * (1.0 - smoothstep(0.8, 2.5, pixel));
				s.N = normalize(s.N - tangent * rise.x - bitangent * rise.y);
				// the crease, sharp towards the roll and soft down the cheek
				float off = eye_pouch.x - 1.0;
				off /= off > 0.0 ? 0.45 : 0.16;
				float below = eye_pouch.y * deep * exp(-off * off);
				s.albedo *= pow(float3(0.84, 0.7, 0.67), float3(below));
				// the skin on it is stretched and pale, which also hides the shade below the lashes
				s.albedo = lerp(s.albedo, min(s.albedo * float3(1.12, 1.2, 1.2), float3(0.9)), saturate(high * deep));
				open *= 1.0 - 0.2 * saturate(below);
			}

			if (f.lips.y > 0.0) open *= 1.0 - skin_lips_occlusion(f, uv, float2(length(along_u), length(along_v)) * size);

			s.specular *= skin_painted_open;
			s.secondary_specular *= skin_painted_open;
			s.occlusion = 1.0 - (1.0 - s.occlusion) * open;
		}

		void apply_skin_detail(inout Surface s, float2 uv, float3x3 tbn, float stretch) {
			Surface plain = s;
			add_skin_detail(s, uv, tbn, stretch);
			// how little light gets into the folds stays, that is of the shape of the face
			float detail = skin_detail_model.SkinDetail;
			s.N = normalize(lerp(plain.N, s.N, detail));
			s.roughness_alpha = lerp(plain.roughness_alpha, s.roughness_alpha, detail);
			s.specular = lerp(plain.specular, s.specular, detail);
			s.secondary_specular = lerp(plain.secondary_specular, s.secondary_specular, detail);
			// blood does not show through paint
			s.albedo = lerp(plain.albedo, s.albedo, detail * (1.0 - skin_detail_model.SkinPaint));
		}
		#endif
	]]
end

return skin_detail
