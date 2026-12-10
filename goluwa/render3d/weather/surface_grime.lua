local Texture = import("goluwa/render/texture.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local surface_grime = {}
surface_grime.GRIME_COLOR = {0.24, 0.21, 0.17}
surface_grime.DUST_COLOR = {0.56, 0.52, 0.46}

do
	local SIZE = 1024
	local GENERATOR = glsl_common.GetHashGLSL() .. [[
			float detail_noise(vec2 p, ivec2 period, uint seed) {
				ivec2 i = ivec2(floor(p));
				vec2 f = fract(p);
				vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
				float g[4];

				for (int k = 0; k < 4; k++) {
					ivec2 c = i + ivec2(k & 1, k >> 1);
					c = ((c % period) + period) % period;
					float a = pcg_unorm(pcg3d(uvec3(uvec2(c), seed)).x) * 6.2831853;
					g[k] = dot(vec2(cos(a), sin(a)), f - vec2(k & 1, k >> 1));
				}

				return mix(mix(g[0], g[1], u.x), mix(g[2], g[3], u.x), u.y);
			}

			float detail_fbm(vec2 uv, ivec2 period, int octaves, uint seed, float gain) {
				float sum = 0.0;
				float amplitude = 0.5;
				float norm = 0.0;

				for (int i = 0; i < octaves; i++) {
					sum += detail_noise(uv * vec2(period), period, seed + uint(i) * 17u) * amplitude;
					norm += amplitude;
					amplitude *= gain;
					period *= 2;
				}

				return sum / norm;
			}

			// distance to the nearest scattered point in cell units and that cell's random value
			vec2 detail_cells(vec2 uv, int period, uint seed) {
				vec2 p = uv * float(period);
				ivec2 i = ivec2(floor(p));
				vec2 f = fract(p);
				vec2 nearest = vec2(8.0, 0.0);

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						ivec2 c = ((i + ivec2(x, y)) % period + period) % period;
						vec3 h = pcg3d_unorm(uvec3(uvec2(c), seed));
						float d = length(vec2(x, y) + h.xy - f);

						if (d < nearest.x) nearest = vec2(d, h.z);
					}
				}

				return nearest;
			}

			// scattered blobs with ragged borders, some adding and some taking away; the strongest of the neighbouring
			// cells wins so there is no seam where the nearest cell changes
			float detail_blobs(vec2 uv, int period, uint seed, float ragged) {
				vec2 p = uv * float(period);
				ivec2 i = ivec2(floor(p));
				vec2 f = fract(p);
				float add = 0.0;
				float take = 0.0;

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						ivec2 c = ((i + ivec2(x, y)) % period + period) % period;
						vec3 h = pcg3d_unorm(uvec3(uvec2(c), seed));
						float blob = 1.0 - smoothstep(0.15, 0.2 + h.z * 0.3, length(vec2(x, y) + h.xy - f) + ragged);

						if (h.z > 0.55) add = max(add, blob); else if (h.z < 0.3) take = max(take, blob);
					}
				}

				return add - take;
			}

			vec4 detail_mask(vec2 uv) {
				vec2 warp = vec2(detail_fbm(uv, ivec2(4), 4, 11u, 0.5), detail_fbm(uv, ivec2(4), 4, 23u, 0.5)) * 0.08;
				vec2 pits = detail_cells(uv, 160, 5u);
				float pit = pits.y < 0.3 ? 1.0 - smoothstep(0.08, 0.12 + pits.y, pits.x) : 0.0;
				// clumped speckle, not white noise
				float grain = detail_fbm(uv, ivec2(64), 4, 61u, 0.75) * 1.6 + 0.5 + pit * 0.4;
				// splotches with ragged borders on top of clouds that are rough at every scale, so any threshold through
				// them cuts a broken edge
				float splotches = detail_blobs(uv + warp * 3.0, 9, 31u, detail_fbm(uv, ivec2(24), 4, 37u, 0.65) * 0.5);
				float stain = detail_fbm(uv + warp, ivec2(3), 8, 3u, 0.62) * 1.7 + 0.5;
				stain += splotches * 0.35 + (grain - 0.5) * 0.3 + pit * (pits.y < 0.15 ? 0.45 : -0.45);
				float wobble = detail_fbm(uv, ivec2(6), 3, 41u, 0.5) * 0.02;
				float streak = detail_fbm(vec2(uv.x + wobble, uv.y), ivec2(48, 3), 5, 43u, 0.6) * 2.0 + 0.5;
				streak += detail_fbm(uv, ivec2(5), 3, 47u, 0.5) * 0.6 + (grain - 0.5) * 0.25;
				vec2 cushion = detail_cells(uv, 48, 71u);
				float lumps = sqrt(max(1.0 - cushion.x * cushion.x * 2.0, 0.0)) * (0.5 + 0.5 * cushion.y);
				lumps += detail_fbm(uv, ivec2(24), 4, 73u, 0.5) * 0.6 + detail_fbm(uv, ivec2(384), 2, 79u, 0.5) * 0.25;
				return clamp(vec4(stain, streak, grain, lumps), 0.0, 1.0);
			}
	]]
	local textures

	local function make(format, shade)
		local tex = Texture.New{
			width = SIZE,
			height = SIZE,
			format = format,
			mip_map_levels = "auto",
			anisotropy = 8,
			image = {
				usage = {"storage", "sampled", "transfer_dst", "transfer_src", "color_attachment"},
			},
			sampler = {
				min_filter = "linear",
				mag_filter = "linear",
				mipmap_mode = "linear",
				wrap_s = "repeat",
				wrap_t = "repeat",
			},
		}
		tex:Shade(GENERATOR .. shade)
		return tex
	end

	-- a tiling mask in world space that decides the shape of every grime layer up close: x stains (blotches with
	-- ragged borders, pits and speckles), y streaks running down v, z grain, w lumps (cushions for moss and mud); and
	-- its slopes per uv, stain and lumps in one, grain in the other, so relief built from it is mip filtered like the
	-- mask (the mip of a slope is the slope of the blurred mask)
	function surface_grime.GetDetailTextures()
		if textures then return textures end

		textures = {
			noise = Texture.New{
				width = 256,
				height = 256,
				format = "r8g8b8a8_unorm",
				mip_map_levels = 1,
				image = {
					usage = {"storage", "sampled", "transfer_dst", "transfer_src", "color_attachment"},
				},
				sampler = {
					min_filter = "linear",
					mag_filter = "linear",
					wrap_s = "repeat",
					wrap_t = "repeat",
				},
			},
			mask = make(
				"r8g8b8a8_unorm",
				"vec4 shade(vec2 uv, vec3 _cube_dir) { return detail_mask(uv); }"
			),
			slope = make(
				"r16g16b16a16_sfloat",
				(
					[[
				vec4 shade(vec2 uv, vec3 _cube_dir) {
					vec2 e = vec2(1.0 / %d.0, 0.0);
					vec4 du = (detail_mask(uv + e.xy) - detail_mask(uv - e.xy)) / (2.0 * e.x);
					vec4 dv = (detail_mask(uv + e.yx) - detail_mask(uv - e.yx)) / (2.0 * e.x);
					return vec4(du.x, dv.x, du.w, dv.w);
				}
			]]
				):format(SIZE)
			),
			grain_slope = make(
				"r16g16_sfloat",
				(
					[[
				vec4 shade(vec2 uv, vec3 _cube_dir) {
					vec2 e = vec2(1.0 / %d.0, 0.0);
					return vec4((detail_mask(uv + e.xy).z - detail_mask(uv - e.xy).z) / (2.0 * e.x), (detail_mask(uv + e.yx).z - detail_mask(uv - e.yx).z) / (2.0 * e.x), 0.0, 0.0);
				}
			]]
				):format(SIZE)
			),
		}
		textures.noise:Shade(
			glsl_common.GetHashGLSL() .. [[
			vec4 shade(vec2 uv, vec3 _cube_dir) {
				uvec2 p = uvec2(SHADE_PIXEL);
				uvec2 q = (p + uvec2(37u, 17u)) & 255u;
				return vec4(pcg_unorm(pcg3d(uvec3(p, 1u)).x), pcg_unorm(pcg3d(uvec3(q, 1u)).x), pcg_unorm(pcg3d(uvec3(p, 2u)).x), pcg_unorm(pcg3d(uvec3(q, 2u)).x));
			}
		]]
		)
		return textures
	end
end

function surface_grime.WriteBlock(self, block)
	local detail = surface_grime.GetDetailTextures()
	block.grime_detail_tex = self:GetTextureIndex(detail.mask)
	block.grime_slope_tex = self:GetTextureIndex(detail.slope)
	block.grime_grain_slope_tex = self:GetTextureIndex(detail.grain_slope)
	block.grime_noise_tex = self:GetTextureIndex(detail.noise)
	return block
end

function surface_grime.GetGLSL(block_name)
	local g, d = surface_grime.GRIME_COLOR, surface_grime.DUST_COLOR
	return (
		[[
		static const vec3 GRIME_COLOR = vec3(%f, %f, %f);
		static const vec3 GRIME_DUST_COLOR = vec3(%f, %f, %f);
		static const vec3 GRIME_MOULD_COLOR = vec3(0.045, 0.048, 0.042);
		static const vec3 GRIME_SOIL_COLOR = vec3(0.56, 0.49, 0.4);
		static const vec3 GRIME_MOSS_DARK = vec3(0.045, 0.06, 0.03);
		static const vec3 GRIME_MOSS_LIGHT = vec3(0.12, 0.15, 0.06);

		// smooth value noise in 3d from one fetch: the noise texture's green is its red 37, 17 texels on, so the
		// next z slice of the lattice, and the hardware blends x and y (lod 0, so it is fine in any branch)
		float grime_noise(vec3 p) {
			vec3 i = floor(p);
			vec3 f = fract(p);
			f = f * f * (3.0 - 2.0 * f);
			vec2 uv = mod(i.xy + vec2(37.0, 17.0) * i.z, 256.0) + f.xy;
			vec2 slices = textureLod(TEXTURE(BLOCK.grime_noise_tex), (uv + 0.5) / 256.0, 0.0).rg;
			return mix(slices.x, slices.y, f.z);
		}

		// two independent noises at the same point for the price of one fetch
		vec2 grime_noise2(vec3 p) {
			vec3 i = floor(p);
			vec3 f = fract(p);
			f = f * f * (3.0 - 2.0 * f);
			vec2 uv = mod(i.xy + vec2(37.0, 17.0) * i.z, 256.0) + f.xy;
			vec4 slices = textureLod(TEXTURE(BLOCK.grime_noise_tex), (uv + 0.5) / 256.0, 0.0);
			return mix(slices.xz, slices.yw, f.z);
		}

		float grime_fbm(vec3 p) {
			return (grime_noise(p) * 0.65 + grime_noise(p * 2.37 + 5.1) * 0.35);
		}

		static const float GRIME_DETAIL_TILE = 1.6;

		// the detail mask projected along the three axes; v runs down a wall so streaks hang along gravity,
		// which a floor has none of, so it takes the stains there instead
		vec4 grime_detail(vec3 P, vec3 N) {
			vec3 w = max(pow(abs(N), vec3(4.0)) - 0.004, 0.0);
			w /= w.x + w.y + w.z;
			vec3 p = P / GRIME_DETAIL_TILE;
			// planes the surface barely faces are skipped, which on axis aligned walls and floors is two of the three; their
			// gradients come from outside the branches so a quad split by them still picks the right mip
			vec3 dx = dFdx(p);
			vec3 dy = dFdy(p);
			vec4 d = vec4(0.0);

			if (w.x > 0.0) d += textureGrad(TEXTURE(BLOCK.grime_detail_tex), vec2(p.z, -p.y), vec2(dx.z, -dx.y), vec2(dy.z, -dy.y)) * w.x;

			if (w.y > 0.0) d += textureGrad(TEXTURE(BLOCK.grime_detail_tex), p.xz + 0.37, dx.xz, dy.xz) * w.y;

			if (w.z > 0.0) d += textureGrad(TEXTURE(BLOCK.grime_detail_tex), vec2(p.x + 0.61, -p.y), vec2(dx.x, -dx.y), vec2(dy.x, -dy.y)) * w.z;

			d.y = mix(d.y, d.x, w.y);
			// a finer copy on the facing plane breaks up the mask below its texel size, or up close the threshold cuts the
			// bilinear texel grid into squares; far away it averages out in the mips
			vec3 a = abs(N);
			vec2 fine_uv = a.y > max(a.x, a.z) ? p.xz : vec2(a.x > a.z ? p.z : p.x, -p.y);
			d += (texture(TEXTURE(BLOCK.grime_detail_tex), fine_uv * 7.0 + 0.21) - 0.5) * 0.22;
			return d;
		}

		// the mask's slopes per metre in world space, from the plane the surface faces (with its finer copy), so relief
		// built from them is mip filtered like the mask itself
		void grime_detail_slopes(vec3 P, vec3 N, out vec3 stain_slope, out vec3 grain_slope, out vec3 lumps_slope) {
			vec3 a = abs(N);
			vec3 p = P / GRIME_DETAIL_TILE;
			bool floor_plane = a.y > max(a.x, a.z);
			bool x_plane = !floor_plane && a.x > a.z;
			vec2 q = floor_plane ? p.xz : vec2(x_plane ? p.z : p.x, -p.y);
			vec2 uv = q + (floor_plane ? vec2(0.37) : vec2(x_plane ? 0.0 : 0.61, 0.0));
			vec3 U = x_plane ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
			vec3 V = floor_plane ? vec3(0.0, 0.0, 1.0) : vec3(0.0, -1.0, 0.0);
			vec4 slope = texture(TEXTURE(BLOCK.grime_slope_tex), uv) + texture(TEXTURE(BLOCK.grime_slope_tex), q * 7.0 + 0.21) * (7.0 * 0.22);
			vec2 grain = texture(TEXTURE(BLOCK.grime_grain_slope_tex), uv).xy + texture(TEXTURE(BLOCK.grime_grain_slope_tex), q * 7.0 + 0.21).xy * (7.0 * 0.22);
			stain_slope = (slope.x * U + slope.y * V) / GRIME_DETAIL_TILE;
			lumps_slope = (slope.z * U + slope.w * V) / GRIME_DETAIL_TILE;
			grain_slope = (grain.x * U + grain.y * V) / GRIME_DETAIL_TILE;
		}

		// how much of a layer shows where the mask is m: the highest mask values take it first and the rest fills in as
		// the amount grows, so its border stays as crisp as the mask at any coverage
		// the border never gets sharper than a pixel, or it crawls and stair steps once the mask is small on screen
		float grime_cover(float amount, float m, float soft) {
			float x = amount * (1.0 + soft) - (1.0 - m);
			float width = max(soft, fwidth(x) * 1.5);
			return smoothstep(soft * 0.5 - width * 0.5, soft * 0.5 + width * 0.5, x);
		}

		// how deep inside a layer a point is, 0 at its border to 1 reach further in, so a growth can be thin and pale at
		// its edge and dense and dark where it has had the most to grow on
		float grime_cover_depth(float amount, float m, float soft, float reach) {
			return clamp((amount * (1.0 + soft) - (1.0 - m) - soft) / reach, 0.0, 1.0);
		}

		// how fast grime_cover changes with the mask; it flattens as the border widens far away, which is what filters
		// the relief of a cut out layer
		float grime_cover_slope(float amount, float m, float soft) {
			float x = amount * (1.0 + soft) - (1.0 - m);
			float width = max(soft, fwidth(x) * 1.5);
			float t = clamp((x - soft * 0.5 + width * 0.5) / width, 0.0, 1.0);
			return 6.0 * t * (1.0 - t) / width;
		}

		// a dusty place leaves a film on open floors (lighter, flatter, rougher; nothing settles where something covers
		// it, which the sky columns see across objects) and a faint pale band on the sides of everything near the
		// ground, whatever its material; the band's height is above the instance origin, so it follows the object
		void apply_ground_dust(inout Surface s, float amount, float origin_y) {
			amount *= s.ground_dust;

			if (amount <= 0.0) return;

			vec3 P = s.world_pos;
			float height = P.y - origin_y;
			// floors are up facing surfaces at the base of their object; furniture tops and canopies get wiped or blown clean
			float up = smoothstep(0.6, 0.9, s.geometric_N.y) * (1.0 - smoothstep(0.15, 0.3, height));

			if (up > 0.0) {
				float open = get_precipitation_exposure(P, s.geometric_N);
				float film = up * open * amount * mix(0.35, 0.75, grime_fbm(P * 0.35 + 41.0)) * (0.85 + 0.3 * grime_fbm(P * 4.0));
				float flat_tone = dot(s.albedo, vec3(0.3, 0.59, 0.11));
				s.albedo = mix(s.albedo, mix(vec3(flat_tone), GRIME_DUST_COLOR, 0.6), film);
				s.roughness_alpha = mix(s.roughness_alpha, 0.9, film);
				s.metallic *= 1.0 - film;
			}

			if (height > 0.9 || height < -0.05) return;

			float sides = 1.0 - smoothstep(0.4, 0.85, s.geometric_N.y);
			float top = 0.12 + grime_fbm(P * 0.45) * 0.4 + grime_noise(vec3(P.x * 5.0, 0.0, P.z * 5.0)) * 0.15;
			float rise = clamp(1.0 - height / top, 0.0, 1.0);
			float cover = smoothstep(0.1, 0.55, rise * rise * amount * 1.3 + (grime_fbm(P * 12.0 + 17.0) - 0.5) * 0.45) * sides * amount * 0.45;
			s.albedo = mix(s.albedo, GRIME_SOIL_COLOR * (0.9 + 0.2 * rise), cover);
			s.roughness_alpha = mix(s.roughness_alpha, 0.85, cover);
			s.metallic *= 1.0 - cover;
		}

		// from the grime cache: cavity (x), convexity (y), how close a ledge is above a wall (z) and how much of the sky is
		// blocked (w); everything else is world space so it follows gravity and never repeats with the texture
		// instance.x is the instance's weathering age (grime_age overrides it for every instance), instance.y the height of the ground below the point (from the grime cache, the instance origin without it);
		// texture_cavity is how recessed this point of the texture's relief is (grooves, joints, pits)
		void apply_surface_grime(inout Surface s, vec4 weathering, vec2 instance, float texture_cavity) {
			float instance_age = BLOCK.grime_age >= 0.0 ? BLOCK.grime_age : instance.x;
			float age = s.grime * instance_age;

			if (age <= 0.0) return;

			vec3 P = s.world_pos;
			vec3 N = s.geometric_N;
			vec4 detail = grime_detail(P, N);
			vec3 stain_slope, grain_slope, lumps_slope;
			grime_detail_slopes(P, N, stain_slope, grain_slope, lumps_slope);
			float stain = detail.x;
			float streak = detail.y;
			float grain = detail.z;
			float lumps = detail.w;
			// the mask eats into every stain, so up close its border is ragged rather than the soft cell it came from
			float fine = stain - 0.5;
			float hold = mix(0.2, 1.0, clamp(s.porosity_scale, 0.0, 1.0)) * age;
			float cavity = clamp(max(weathering.x, texture_cavity), 0.0, 1.0);
			float edge = clamp(weathering.y, 0.0, 1.0);
			float ledge = clamp(weathering.z, 0.0, 1.0);
			float shelter = clamp(weathering.w, 0.0, 1.0);
			// rain washes what it reaches, so sheltered surfaces keep more dirt
			hold *= mix(0.75, 1.3, shelter);
			float up = clamp(N.y, 0.0, 1.0);
			float wall = 1.0 - abs(N.y);
			// how much of what grows on walls a face takes: fully up to a steep slope, fading toward level, and over convex
			// edges (from the cache, smooth across cells) so a stain wraps a bevel and fringes onto a top instead of stopping
			float side = max(1.0 - smoothstep(0.55, 0.97, abs(N.y)), edge * smoothstep(-0.5, 0.2, N.y) * (0.6 + fine * 0.8));
			float broad = grime_fbm(P * 0.45);
			float patches = grime_fbm(P * 2.7 + 7.1);
			// water off a ledge runs down the wall below it: dark right under the edge, each trail fading out after its
			// own length (ledge is 1 at the edge and falls toward 0 further down)
			float reach = mix(0.15, 0.9, grime_noise(vec3(P.x * 9.0, 0.0, P.z * 9.0) + 5.7));
			float trails = wall * grime_cover(smoothstep(1.0 - reach, 1.0, ledge) * (1.0 - smoothstep(0.6, 0.9, shelter)) * 0.95, streak, 0.15);
			// a broad stained sheet under the same edges, behind the trails
			float sheet = wall * smoothstep(0.3, 1.0, ledge) * smoothstep(0.35, 0.7, broad * 0.7 + streak * 0.5);
			// water sitting on the top of a ledge leaves a dark line along its outer edge
			float rim = up * edge;
			// on porous mineral surfaces what runs down a wall is black mould, elsewhere it stays dirt
			float trail_dirt = 1.0 - s.moss * 0.8;
			float soil = cavity * (0.7 + 0.8 * patches) + trails * 1.5 * trail_dirt + sheet * 0.6 * trail_dirt + rim * 0.8 + smoothstep(0.45, 0.85, broad * 0.7 + patches * 0.4) * 0.5;
			// a thin film everywhere the dirt reaches, toned by the mask, and heavy crisp stains where the mask is highest
			float soiled = clamp(soil * hold * (1.0 - edge * 0.8), 0.0, 1.0);
			float dirt = max(soiled * (0.35 + 0.4 * stain), grime_cover((soiled - 0.05) * 1.6, mix(stain, grain, 0.3), 0.15));
			// dust lies as a film that thins and thickens with the mask rather than in cut out pieces
			float dust = clamp(up * up * smoothstep(0.35, 0.7, patches * 0.5 + broad * 0.6) * hold * (1.0 - cavity * 0.5) * mix(0.7, 1.2, shelter) * (0.4 + 0.9 * mix(grain, stain, 0.5)), 0.0, 1.0);
			float wear = grime_cover(edge * age * 0.6, grain, 0.2);
			// paint and render flake off worn edges first, then in scattered patches over walls, where the stains are not
			float chip = s.chipping * clamp(grime_cover(edge * age * 0.8, 1.0 - stain, 0.1) + wall * grime_cover((age - 0.3) * 0.2, 1.0 - stain, 0.08), 0.0, 1.0);
			// the bottom of a wall wicks water from the ground and grows dark damp and mould
			float height = P.y - instance.y;
			// it climbs in ragged tongues, higher where the wall stays wet
			float tongues = grime_fbm(vec3(P.x * 7.0, P.y * 0.9, P.z * 7.0) + 37.0);
			float damp_top = 0.12 + broad * 0.7 + tongues * 0.55 + shelter * 0.2;
			float damp = side * (1.0 - smoothstep(damp_top - 0.2, damp_top, height + fine * 0.1 + (streak - 0.3) * 0.35)) * hold * smoothstep(-0.05, 0.05, height);
			// rain splashes soil and dust onto everything near the ground: thickest at the base, a ragged top at its own
			// height around the object, caught in relief and recesses
			float splash_top = 0.15 + broad * 0.35 + grime_noise(vec3(P.x * 6.0, 0.0, P.z * 6.0)) * 0.2;
			float rise = clamp(1.0 - height / splash_top, 0.0, 1.0) * smoothstep(-0.05, 0.02, height) * smoothstep(-0.6, 0.0, N.y);
			// mud sticks to glaze too, so this follows age and shelter rather than porosity
			float splash_amount = age * mix(0.8, 1.2, shelter) * (0.8 + cavity * 0.6);
			// crisp flecks thrown onto walls, a soft film where it settles on level ground
			float splash = grime_cover(rise * rise * splash_amount * 1.4 - 0.1, mix(stain, grain, 0.5), mix(0.12, 0.7, up)) * min(splash_amount, 1.0);
			// walls grow black mould where water runs and stays: the damp foot, streaks under ledges and sills, and
			// blotches where the wall is sheltered and never dries; streaked along gravity
			float stained = clamp(damp, 0.0, 1.0) * 0.9 + trails * 1.2 + sheet * 0.35 + cavity * 0.25 + smoothstep(0.55, 0.9, shelter * 0.6 + broad * 0.7) * 0.4 * age;
			// patchy at every age: the paint shows between blotches and streaks, more of it is covered the older the wall
			float blotches = grime_fbm(P * 1.7 + 83.0) - 0.5;
			float mould_mask = mix(stain, streak, wall * 0.6);
			float mould_amount = stained * (0.35 + 0.65 * age) + blotches * 0.5 - 0.05;
			float foot_amount = clamp(damp, 0.0, 1.0) * age * 2.0 - 0.3;
			float mould = min(s.moss * 1.7, 1.0) * side * grime_cover(mould_amount, mould_mask, 0.2) * mix(0.55, 0.95, patches) * (0.8 + 0.2 * grain);
			// where the foot of a wall stays wet the mould is solid, only its ragged top shows the wall
			mould = max(mould, min(s.moss * 1.7, 1.0) * side * grime_cover(foot_amount, mould_mask, 0.2) * (0.85 + 0.15 * grain));
			float mould_density = max(grime_cover_depth(mould_amount, mould_mask, 0.2, 0.45), grime_cover_depth(foot_amount, mould_mask, 0.2, 0.45));
			// its border thins out into the wall rather than stopping
			mould *= mix(0.55, 1.0, mould_density);
			// green moss needs standing water and light from above: the ground, gutters, ledge tops and the corner where a
			// wall meets the floor; a dark green algae stain spreads around it
			float level_ground = smoothstep(0.0, 0.7, N.y);
			float low = (1.0 - smoothstep(0.05, 0.6, height)) * smoothstep(-0.1, 0.0, height);
			float wet = (cavity * 1.8 + low * 0.35) * mix(0.7, 1.4, shelter);
			float growth = grime_fbm(P * 1.3 + 61.0) * 0.6 + stain * 0.4;
			float spread = wet * (0.5 + instance_age) * 0.8 + growth * 0.6;
			float moss = s.moss * level_ground * grime_cover((spread - 0.55) * 1.6, mix(lumps, stain, 0.35), 0.1);
			float moss_density = grime_cover_depth((spread - 0.55) * 1.6, mix(lumps, stain, 0.35), 0.1, 0.35);
			moss *= mix(0.8, 1.0, moss_density);
			// years of dirt, rotted leaves and roots turn the seams and the foot of walls into dark soil, which is what the
			// bigger weeds and grass of the weathering scatter set grow out of
			float humus = s.moss * level_ground * smoothstep(0.4, 0.9, instance_age) * grime_cover((cavity * 1.6 + low * 0.6) * mix(0.7, 1.3, shelter) - 0.45, mix(stain, grain, 0.4), 0.25);
			float algae = s.moss * level_ground * grime_cover((spread - 0.4) * 1.4, stain, 0.25) * 0.55;
			// moss is a pile of tiny fronds: a much finer grain over the cushions, tips paler than the gaps, and thinner
			// toward its border so it rises out of the ground instead of standing on it
			// sampled outside any branch: a quad split by the branch picks a garbage mip and sparkles along the border
			float fuzz = texture(TEXTURE(BLOCK.grime_detail_tex), P.xz * (6.0 / GRIME_DETAIL_TILE) + 0.13).z;
			vec2 fuzz_uv_slope = texture(TEXTURE(BLOCK.grime_grain_slope_tex), P.xz * (6.0 / GRIME_DETAIL_TILE) + 0.13).xy * (6.0 / GRIME_DETAIL_TILE);
			float moss_rise = s.moss * level_ground * grime_cover((spread - 0.55) * 1.6, mix(lumps, stain, 0.35), 0.45);
			// growth differs from place to place: moss from deep green to olive, yellowing where the sun dries it and browning
			// in dead patches; mould from green black to brown black and grey; the densest is the darkest
			vec2 hue = grime_noise2(P * 0.6 + 7.3);
			vec3 moss_dense = mix(GRIME_MOSS_DARK, vec3(0.08, 0.085, 0.035), hue.x);
			moss_dense = mix(moss_dense, vec3(0.11, 0.085, 0.05), smoothstep(0.62, 0.9, hue.y) * 0.7 * (1.0 - shelter * 0.6));
			moss_dense = mix(moss_dense, GRIME_MOSS_LIGHT * vec3(1.2, 1.15, 0.7), (1.0 - shelter) * 0.35);
			// thin moss is a scatter of young pale shoots over the ground, cushions grow dark and deep; tips catch the light
			vec3 moss_color = mix(GRIME_MOSS_LIGHT * vec3(1.3, 1.3, 0.75), moss_dense, smoothstep(0.0, 1.0, moss_density));
			moss_color *= 0.65 + 0.55 * clamp(lumps * 0.45 + fuzz * 0.55, 0.0, 1.0);
			vec3 mould_color = mix(mix(GRIME_MOULD_COLOR, vec3(0.06, 0.045, 0.032), hue.x), vec3(0.055), smoothstep(0.55, 0.85, hue.y) * 0.6);
			mould_color *= mix(2.0, 0.85, mould_density) * (0.8 + 0.4 * grain);
			// dirt is a speckled stain that yellows where it is heaviest
			vec3 dirty = mix(s.albedo * GRIME_COLOR * 2.2, GRIME_COLOR, 0.35) * (0.8 + 0.4 * grain);
			dirty = mix(dirty, dirty * vec3(1.1, 0.95, 0.75), smoothstep(0.6, 0.9, stain) * 0.5);
			s.albedo = mix(s.albedo, dirty, dirt * 0.85);
			s.albedo = mix(s.albedo, GRIME_DUST_COLOR * (0.8 + 0.2 * patches + 0.2 * grain), dust * 0.6);
			s.albedo = mix(s.albedo, min(s.albedo * 1.3 + 0.05, vec3(1.0)), wear * 0.5);
			s.albedo = mix(s.albedo, s.chip_color * (0.75 + 0.5 * grain), chip);
			s.albedo = mix(s.albedo, GRIME_SOIL_COLOR * (0.75 + 0.2 * broad + 0.3 * grain), splash * 0.85);
			// mould is a stain in the render, so the colour under it still shows through its thin edge
			// the moss on the ground climbs the foot of a wall and turns to black mould above it, so the colour changes with
			// height rather than at the corner; how far it climbs is ragged and longer on slanted faces
			float green = s.moss * (1.0 - smoothstep(0.02, 0.18 + growth * 0.25 + up * 0.3, height + fine * 0.1)) * smoothstep(-0.05, 0.0, height);
			vec3 growth_color = mix(mould_color, moss_dense * (0.7 + 0.5 * fuzz), clamp(green, 0.0, 1.0));
			// thin mould darkens the wall's own colour like a stain, dense mould covers it
			vec3 thin_mould = s.albedo * mix(vec3(0.55, 0.56, 0.5), vec3(0.5, 0.58, 0.4), clamp(green, 0.0, 1.0));
			s.albedo = mix(s.albedo, mix(thin_mould, growth_color, smoothstep(0.0, 1.0, mould_density)), mould);
			s.albedo = mix(s.albedo, s.albedo * vec3(0.5, 0.6, 0.42), algae);
			s.albedo = mix(s.albedo, vec3(0.05, 0.042, 0.034) * (0.75 + 0.5 * grain), humus * 0.85);
			s.albedo = mix(s.albedo, moss_color, moss);
			s.metallic *= 1.0 - max(max(max(max(dirt, dust), chip), splash), max(max(moss, algae), mould)) * 0.85;
			// thin stains keep the relief and roughness of what they cover and only add to it; dust, mud and moss bury them
			float rough = sqrt(s.roughness_alpha);
			rough = mix(rough, max(rough, 0.65 + 0.25 * grain), dirt * 0.7);
			rough = mix(rough, max(rough, 0.75), chip * 0.8);
			rough = mix(rough, mix(0.7, 0.95, grain), mould * 0.8);
			rough = mix(rough, 0.82 + 0.15 * grain, max(dust, splash) * 0.9);
			rough = mix(rough, 1.0, max(max(moss, algae * 0.5), humus * 0.9));
			s.roughness_alpha = rough * rough;
			// organic growth and caked dirt are matte: they would otherwise mirror the bright ground at grazing angles
			s.specular *= 1.0 - max(max(mould, moss), dirt * 0.5) * 0.8;
			s.N = normalize(mix(s.N, N, clamp(max(max(dust, splash * 0.8), max(moss, dirt * cavity * 0.7)), 0.0, 1.0)));
			// what has thickness gets relief, in metres: moss cushions, lumps of mud, a step where paint flaked off
			vec3 moss_slope = s.moss * level_ground * grime_cover_slope((spread - 0.55) * 1.6, mix(lumps, stain, 0.35), 0.45) * mix(lumps_slope, stain_slope, 0.35);
			vec3 splash_slope = grime_cover_slope(rise * rise * splash_amount * 1.4 - 0.1, mix(stain, grain, 0.5), mix(0.12, 0.7, up)) * min(splash_amount, 1.0) * 0.5 * (stain_slope + grain_slope);
			vec3 chip_slope = -s.chipping * (grime_cover_slope(edge * age * 0.8, 1.0 - stain, 0.1) + wall * grime_cover_slope((age - 0.3) * 0.2, 1.0 - stain, 0.08)) * stain_slope;
			vec3 thickness_slope = moss_slope * (0.001 + 0.004 * lumps + 0.002 * fuzz) + moss_rise * (0.004 * lumps_slope + 0.002 * vec3(fuzz_uv_slope.x, 0.0, fuzz_uv_slope.y));
			thickness_slope += splash_slope * (0.0006 + 0.0015 * stain) + splash * 0.0015 * stain_slope;
			thickness_slope += (dust * 0.0003 + (mould + dirt) * 0.0002) * grain_slope - chip_slope * 0.0005;
			s.N = normalize(s.N - (thickness_slope - N * dot(thickness_slope, N)));
		}
	]]
	):format(g[1], g[2], g[3], d[1], d[2], d[3]):gsub("BLOCK", block_name)
end

return surface_grime
