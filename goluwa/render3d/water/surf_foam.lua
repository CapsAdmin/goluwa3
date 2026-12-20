-- The white water of the surf as the water pass draws it: the foam's clots and threads, and the shading of it. Plain
-- shader text for the pass to include. $B stands for the water pass's block name (the same one the nearshore shader
-- functions are given)
local pvars = import("goluwa/cli/pvars.lua")
local look = import("goluwa/render3d/water/foam_look.lua")
local foam_bake = import("goluwa/render3d/water/foam_bake.lua")
local foam = {}
pvars.StartGroup("Environment", "Water", {store = false, prefix = "water_"})
local foam_still = pvars.Setup2{
	key = "r_water_foam_still",
	default = 0,
	help = "debug: fill the whole sea with one still sheet of foam of this density (0 is off, 9 and up goes from none to thick every 24 metres along x)",
}
pvars.EndGroup()

-- the density of the debug sheet, for the block the water pass reads
function foam.GetStill()
	return foam_still:Get()
end

-- foam_cells, surf_foam and foam_sheet: patterns that need nothing from the scene but noise
function foam.GetGLSL(block_name)
	return (
		[[
			float2 foam_cells(float2 p) {
				float2 i = floor(p);
				float2 f = frac(p);
				float d1 = 8.0;
				float d2 = 8.0;

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						float2 o = float2(float(x), float(y));
						float2 r = o + float2(medium_hash(i + o), medium_hash(i + o + 17.3)) - f;
						float d = dot(r, r);

						if (d < d1) {
							d2 = d1;
							d1 = d;
						} else if (d < d2) {
							d2 = d;
						}
					}
				}

				return sqrt(float2(d1, d2));
			}

			float3 foam_pattern(float2 p, float time, float footprint) {
				float2 flow = float2(time * 0.07, -time * 0.05);
				float2 warp = float2(value_noise2(p * 0.35 + flow), value_noise2(p * 0.35 + flow + 31.7)) - 0.5;
				float2 q = p + warp * 1.6;
				float raft = value_noise2(q * 0.5) * 0.5 + value_noise2(q * 1.3 + 7.0) * 0.3;
				float fine_raft = 1.0 - smoothstep(0.3, 1.0, footprint * 3.1);
				raft += lerp(0.075, value_noise2(q * 3.1 + 3.3) * 0.15, fine_raft);
				float2 big = foam_cells(q * 0.9);
				float strands = 1.0 - smoothstep(0.0, 0.3, big.y - big.x);
				float hole = smoothstep(0.38, 0.62, big.x);
				float lace_fade = 1.0 - smoothstep(0.3, 1.0, footprint * 2.6);
				float2 small = foam_cells(q * 2.6 + 3.1);
				float small_strands = 1.0 - smoothstep(0.0, 0.35, small.y - small.x);
				float density = raft * 0.8 + strands * 0.17 + small_strands * 0.1 * lace_fade - hole * 0.32;
				float bubble_fade = 1.0 - smoothstep(0.3, 1.0, footprint * 11.0);
				float bubbles = lerp(0.5, 1.0 - smoothstep(0.1, 0.35, foam_cells(q * 11.0).x), bubble_fade);
				return float3(density, bubbles, raft);
			}


			// the height the foam stands at, before it is cut open: the lumps it is made of
			float foam_level(float2 q, float footprint) {
				float coarse = value_noise2(q * 1.2) * 0.42 + value_noise2(q * 2.9 + 17.0) * 0.3;
				float fine = lerp(0.14, value_noise2(q * 6.7 + 31.0) * 0.28, 1.0 - smoothstep(0.05, 0.2, footprint));
				return coarse + fine;
			}

			// the cell of a scatter of points that p is in: the distance to the nearest point, to the second nearest, and a random
			// number that belongs to the nearest
			float3 foam_voronoi(float2 p) {
				float2 i = floor(p);
				float2 f = frac(p);
				float d1 = 8.0;
				float d2 = 8.0;
				float chosen = 0.0;

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						float2 o = float2(float(x), float(y));
						float2 r = o + float2(medium_hash(i + o), medium_hash(i + o + 17.3)) - f;
						float d = dot(r, r);

						if (d < d1) {
							d2 = d1;
							d1 = d;
							chosen = medium_hash(i + o + 41.7);
						} else if (d < d2) {
							d2 = d;
						}
					}
				}

				return float3(sqrt(d1), sqrt(d2), chosen);
			}

			// one size of the holes foam is full of: round gaps of water and bubbles, as many cells to a unit as freq, some
			// cells with a hole of their own size and some with none. Returns the signed distance from the edge of the nearest
			// hole in units of q (inside it is negative), and what the hole takes of the cell on the average once it is too small
			// to be seen apart
			float3 foam_holes(float2 q, float freq, float smallest, float largest, float share, float seed) {
				// the shape of the holes is not round: their places are bent by a slow noise
				float2 bent = q * freq + (float2(value_noise2(q * freq * 0.55 + seed), value_noise2(q * freq * 0.55 + seed + 13.7)) - 0.5) * 0.9;
				float3 cell = foam_voronoi(bent + seed);
				float size = lerp(smallest, largest, cell.z * cell.z);
				float has = step(1.0 - share, frac(cell.z * 7.31));
				// and how far from its centre the place is, where the hole is, as a part of its radius
				return float3((cell.x - size * has) / freq, share * 3.14 * lerp(smallest, largest, 0.33) * lerp(smallest, largest, 0.33), has > 0.5 ? cell.x / size : 9.0);
			}

			// the foam surf leaves, at a place q of its own space: a layer of bubbles of every thickness, from a film that the water
			// shows through to heaps that hide it, in voids and clots drawn out the way the water ran, its surface granular with the
			// bubbles it is made of. Returns how much of what is behind it that it hides, how bright it is in itself, and how high it
			// stands (in units of q), the rounded lumps of it and the dents of bubbles that burst in its thick parts
			float3 foam_surface(float2 q, float density, float footprint, float time, float2 along) {
				float level = foam_level(q, footprint);
				// the voids are drawn out along the way the water ran
				float2 drawn = float2(dot(q, along) * 0.55, dot(q, float2(-along.y, along.x)) * 1.6);
				float2 bent = (float2(value_noise2(drawn * 1.3 + 5.0), value_noise2(drawn * 1.3 + 21.0)) - 0.5) * 0.9;
				float n = value_noise2(drawn * 1.0 + bent) * 0.55 + value_noise2(drawn * 3.2 + bent * 1.5 + 7.0) * 0.3 + value_noise2(drawn * 8.0 + 3.0) * 0.15;
				// the more foam there is, the lower the noise it starts at. Its edge goes from nothing to thick over a little way
				float reach = (density - 0.5) * 0.7;
				float edge_width = 0.07 + footprint * 1.2;
				float thick0 = smoothstep(0.4 - edge_width, 0.4 + edge_width + 0.22, n + reach);
				// bubbles that burst: dents with the foam under them where it is thick, open to the water where it is thin
				float thickness = thick0;
				float dent = 0.0;
				float resolved = 1.0 - smoothstep(0.35, 0.9, footprint * 9.0);

				if (resolved > 0.0 && thick0 > 0.0) {
					float3 hole = foam_holes(q, 9.0, 0.16, 0.38, 0.55, 3.0);
					float soft = max(0.004, footprint * 0.7);
					float edge = smoothstep(-soft, soft, hole.x);
					float opens = 1.0 - smoothstep(0.45, 0.8, thick0);
					thickness *= lerp(1.0, edge, opens * resolved);
					float bowl = sqrt(saturate(1.0 - hole.z * hole.z));
					dent = resolved * (1.0 - opens) * bowl * (0.18 / 9.0);
				}

				// the grain: every bubble is a small dome, which the pixel cannot make out past a point and which is then flat
				float grain = 0.5;
				float grain_fine = 1.0 - smoothstep(0.004, 0.02, footprint);

				if (grain_fine > 0.0 && thickness > 0.0) {
					// bubbles of every size, packed: soft pillows with a shallow valley where they meet, not domes and not cracks. Two sizes,
					// the cells of each drifting about so that no two are alike
					float2 drift = (float2(value_noise2(q * 6.0 + 2.0), value_noise2(q * 6.0 + 9.0)) - 0.5) * 0.5;
					float3 big_cells = foam_voronoi(q * 17.0 + drift * 3.0 + 11.0);
					float3 small_cells = foam_voronoi(q * 43.0 - drift * 6.0 + 29.0);
					float big = smoothstep(0.0, 0.9, big_cells.y - big_cells.x);
					float small = smoothstep(0.0, 1.1, small_cells.y - small_cells.x);
					grain = lerp(0.5, big * 0.6 + small * 0.4, grain_fine);
				}

				// how much of what is behind it it hides
				float hides = 1.0 - exp(-2.6 * thickness);
				float shade = lerp(0.82, 1.08, saturate(thickness)) * lerp(0.95, 1.05, grain) * lerp(0.94, 1.06, value_noise2(q * 9.0 + 2.0));
				// where thin foam meets thick it piles into a ridge
				float ridge = exp(-pow((thick0 - 0.45) / 0.2, 2.0)) * thick0;
				float height = 0.045 * thickness * (1.0 + 1.1 * level) + 0.0042 * grain * thickness + 0.02 * ridge - dent * 0.7;
				return float3(hides, shade * (1.0 - saturate(dent * 50.0) * 0.18), height);
			}

			// returns how much of the ground it takes, how bright it is in itself, and the slope of its height along the two axes of
			// the place it is drawn in, to be taken as the foam's normal map. The slope is taken over about a pixel: what the
			// pixel cannot resolve is flat in it, as it is in the pattern
			float4 surf_foam(float2 p, float density, float footprint, float time, bool want_slope, float2 along) {
				// seen at a shallow angle the footprint is long one way only, and foam keeps its grain the other way
				footprint *= 0.45;
				float2 warp = float2(value_noise2(p * 0.9 + float2(time * 0.05, 3.0)), value_noise2(p * 0.9 + float2(11.0, -time * 0.04))) - 0.5;
				float2 bend = float2(value_noise2(p * 3.3 + 5.0), value_noise2(p * 3.3 + 23.0)) - 0.5;
				float2 q = p + warp * 0.25 + bend * 0.05;
				float3 here = float3(0.0);
				float2 slope = float2(0.0);
				float step_size = clamp(footprint * 0.6, 0.0025, 0.06);

				// the point and, for the slope, a step along each axis: one call site, foam_surface is large and everything
				// is inlined
				[loop]
				for (int k = 0; k < 3; k++) {
					float3 tap = foam_surface(q + (k == 1 ? float2(step_size, 0.0) : (k == 2 ? float2(0.0, step_size) : float2(0.0))), density, footprint, time, along);

					if (k == 0) {
						here = tap;
						if (!want_slope || here.x <= 0.01) break;
					} else {
						slope[k - 1] = (tap.z - here.z) / step_size;
					}
				}

				return float4(here.x * smoothstep(0.0, 0.1, density), here.y, slope);
			}

			// the sheet of foam at a place that has ridden the water, place being where it started from
			float4 foam_sheet(float2 place, float churned, float landed, float footprint) {
				float2 p = place + (float2(value_noise2(place * 0.45), value_noise2(place * 0.45 + 19.0)) - 0.5) * 1.4;
				float sheet = churned * lerp(0.5, 1.7, value_noise2(p * 0.35 + 7.0) * 0.65 + value_noise2(p * 1.1) * 0.35);
				// and where a lip is coming down the water boils white
				sheet = max(smoothstep(0.02, 0.8, sheet), landed);
				return sheet > 0.0 ? surf_foam(p * 1.1, sheet, footprint * 1.1, $B.time, true, $B.near_axis.xy) : float4(0.0, 1.0, 0.0, 0.0);
			}
	]]
	):gsub("%$B", block_name)
end

-- surf_foam_shade(color, surface_pos, near, sun, sun_light): what the patch's foam and spray shade do to the colour of the
-- water at a place that the patch speaks for (near says how much). Goes after the pass's lighting and nearshore functions
function foam.GetShadeGLSL(block_name)
	return look.GetGLSL(block_name, foam_bake.SIZE) .. (
			[[
	static const float FOAM_BUMP = 5.0;
	static const float FOAM_BRIGHT = 1.25;
	// foam lets light through: where it is thin (its shade says how thick it is) the water below shows in it, and the sun
	// that does not reach its lit face scatters through it from behind
	float3 foam_transmit(float3 white, float3 water, float shade, float3 sun_light, float lit) {
		float thin = 1.0 - smoothstep(0.82, 1.08, shade);
		float3 through = sun_light * (0.2 / PI) * (1.0 - lit) * (1.0 - thin * 0.5);
		// what a film of foam shows is the water, lit from inside it
		return lerp(white + through, white * 0.4 + water * 1.1, thin * 0.75);
	}

	// the white of foam: it lights up softly, the light that goes into it coming out again all round, so the shading follows a
	// blurred normal as much as the sharp one, and with the sun behind it light comes through the thick parts of it
	float3 foam_white(float3 base_normal, float2 bump, float3 surface_pos, float3 sun, float3 sun_light, float open_sun, float lean, float shade, float3 water) {
		float3 sharp_normal = normalize(base_normal + float3(-bump.x, 0.0, -bump.y) * FOAM_BUMP);
		float3 soft_normal = normalize(base_normal + float3(-bump.x, 0.0, -bump.y) * FOAM_BUMP * 0.25);
		float sharp = saturate((dot(sharp_normal, sun) + 0.15) / 1.15);
		float soft = saturate((dot(soft_normal, sun) + 0.7) / 1.7);
		float lit = saturate(lerp(sharp, soft, 0.55) + lean * 0.4) * lerp(0.4, 1.0, open_sun);
		float hollow = lerp(0.6, 1.0, saturate(shade - 0.2 + 0.3 * lean)) * lerp(0.8, 1.0, saturate(sharp_normal.y / base_normal.y));
		float3 white = sun_light * (lit * 0.95 / PI) + get_ambient_irradiance(surface_pos + float3(0.0, 0.1, 0.0)) * hollow;
		float thick = smoothstep(0.82, 1.08, shade);
		// the sun behind it, shining through
		white += sun_light * (0.45 / PI) * pow(saturate(dot(above_view_dir, sun)), 3.0) * smoothstep(0.0, 0.5, thick) * (1.0 - 0.5 * thick) * open_sun;
		// foam is white: the tint of the sun and the sky is mostly taken off it, as the eye does
		white = lerp(white, float3(dot(white, float3(0.2126, 0.7152, 0.0722))), 0.4);
		return foam_transmit(white, water, shade, sun_light, lit);
	}

	// how much of what is behind it a place in the foam hides: all of it where it is thick, little where it is a film
	float foam_opacity(float cover, float shade) {
		return smoothstep(0.0, 1.0, cover) * 0.95;
	}
	// debug: above zero, the whole sea is one still sheet of foam of that density, whatever the simulation says
	#define FOAM_STILL $B.foam_still
	// the foam is drawn as foam_look.lua says: here it is told how much foam there is at the place, where the water there has
	// come from, and what lights it
	float3 surf_foam_shade(float3 color, float3 surface_pos, float near, float3 sun, float3 sun_light) {
		if ($B.foam_lace_tex < 0) return color;

		float2 xz = surface_pos.xz;
		FoamInput i;
		i.xz = xz;
		i.pos_a = xz;
		i.pos_b = xz;
		i.jac_a.c0 = float2(1.0, 0.0);
		i.jac_a.c1 = float2(0.0, 1.0);
		i.jac_b = i.jac_a;
		i.weight_b = 0.0;
		i.density = 0.0;
		i.density_slope = float2(0.0);
		i.roller = float3(0.0);
		i.depth = 1.0;
		// seen at a shallow angle a pixel is long one way only, away from the eye, and foam keeps its grain the other way
		float2 away = length(above_view_dir.xz) > 1e-3 ? normalize(above_view_dir.xz) : float2(1.0, 0.0);
		float tilt = sqrt(max(abs(above_view_dir.y), 0.03));
		i.dx = away * above_footprint / tilt;
		i.dy = float2(-away.y, away.x) * above_footprint * tilt;
		i.sun = sun;
		i.view = above_view_dir;
		i.time = $B.time;
		float3 base_normal = float3(0.0, 1.0, 0.0);
		float open_sun = 1.0;
		float amount = 1.0;

		if (FOAM_STILL > 0.0) {
			// from 9 on the sheet goes from none to thick every 24 metres along x
			i.density = FOAM_STILL >= 9.0 ? 2.0 * frac(xz.x / 24.0) : FOAM_STILL;
			i.density_slope = FOAM_STILL >= 9.0 ? float2(2.0 / 24.0, 0.0) : float2(0.0);
		} else {
			float height = surface_pos.y + planet_drop(xz) - $B.near_axis.z;
			float4 tumbling = lip_whitewater(xz, height);
			float4 water = nearshore_surface(xz);
			float2 roller = nearshore_roller(xz);
			// foam does not stay on the steep face of a wave that has yet to break: it would be seen climbing it. A face that
			// turns over is white all the way down it
			float2 inland = float2(-$B.near_axis.y, $B.near_axis.x);
			float falls = -dot(water.yz, inland);
			float bare = 1.0 - smoothstep(0.12, 0.4, falls) * (1.0 - saturate(max(tumbling.x, roller.x) * 2.0));
			// what the simulation has: pieces of foam lying on the water, the white it has churned into it, a roller, and
			// what a lip has brought down
			float lying = nearshore_foam(xz, above_footprint);
			float churned = nearshore_churned(xz);
			// the pieces carry the shape of it, the threads and curls the water has drawn them into; the churned white is
			// only a thin veil that fades behind a wave, and a roller or a lip coming down is thick with it
			float fresh = max(max(tumbling.w, tumbling.x), smoothstep(0.1, 0.7, roller.x));
			i.density = min(2.0 * max(fresh, saturate(lying * 1.5)) + 0.6 * churned, 2.0) * bare;
			float reach = 0.25;
			i.density_slope = 0.6 * bare * float2(nearshore_churned(xz + float2(reach, 0.0)) - churned, nearshore_churned(xz + float2(0.0, reach)) - churned) / reach;
			// where the water here has come from, in the two layers of its travel, and how that changes from place to place
			float2 a0, b0, a1, b1, a2, b2;
			nearshore_drift(xz, a0, b0);
			nearshore_drift(xz + float2(reach, 0.0), a1, b1);
			nearshore_drift(xz + float2(0.0, reach), a2, b2);
			i.pos_a = a0;
			i.pos_b = b0;
			i.jac_a.c0 = (a1 - a0) / reach;
			i.jac_a.c1 = (a2 - a0) / reach;
			i.jac_b.c0 = (b1 - b0) / reach;
			i.jac_b.c1 = (b2 - b0) / reach;
			i.weight_b = 1.0 - $B.near_rect.w;
			i.roller = float3(inland * roller.y, roller.x);
			i.depth = water.w;
			base_normal = normalize(float3(-water.y, 1.0, -water.z));
			// spray in the air shades the foam, and the water under the spray is in its shade too
			open_sun = surf_mist_shade(surface_pos, sun);
			color *= lerp(0.8, 1.0, open_sun);
			amount = near;
		}

		if (i.density < 0.004) return color;

		FoamSurface f = foam_surface_at(i);
		float4 white = foam_shade(f, base_normal, above_view_dir, sun, sun_light * open_sun, get_ambient_irradiance(surface_pos + float3(0.0, 0.1, 0.0))) * amount;
		// foam is white: the tint of the sun and the sky is mostly taken off it, as the eye does, and it is as bright here as
		// the rest of what is drawn expects white water to be
		white.rgb = lerp(white.rgb, float3(dot(white.rgb, float3(0.2126, 0.7152, 0.0722))), 0.4) * FOAM_BRIGHT;
		above_unfiltered = max(above_unfiltered, smoothstep(0.0, 0.1, white.a));
		return color * (1.0 - white.a) + white.rgb;
	}
	]]
		):gsub("%$B", block_name)
end

return foam
