-- The white water of the surf as the water pass draws it: the foam's clots and threads, and the shading of it. Plain
-- shader text for the pass to include. $B stands for the water pass's block name (the same one the nearshore shader
-- functions are given)
local foam = {}

-- foam_cells, foam_lace, surf_foam and foam_sheet: patterns that need nothing from the scene but noise
function foam.GetGLSL(block_name)
	return ([[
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

			float2 foam_lace(float2 p, float density, float footprint, float time) {
				float2 warp = float2(value_noise2(p * 0.45 + float2(time * 0.03, 0.0)), value_noise2(p * 0.45 + float2(5.2, -time * 0.025))) - 0.5;
				float2 bend = float2(value_noise2(p * 1.7 + 2.1), value_noise2(p * 1.7 + 8.4)) - 0.5;
				float2 q = p + warp * 1.4 + bend * 0.7;
				float2 big = foam_cells(q);
				float2 small = foam_cells(q * 2.6 + 11.3);
				float2 tiny = foam_cells(q * 6.5 + 23.7);
				float big_width = lerp(0.02, 0.3, density) * lerp(0.6, 1.3, value_noise2(q * 2.2 + 3.0));
				float small_width = lerp(0.01, 0.2, density);
				float big_soft = 0.03 + footprint * 0.6;
				float small_soft = 0.03 + footprint * 1.6;
				float strands = 1.0 - smoothstep(big_width - big_soft, big_width + big_soft, big.y - big.x);
				float bubbles = 1.0 - smoothstep(small_width - small_soft, small_width + small_soft, small.y - small.x);
				float breakup = value_noise2(q * 1.3 + 17.0) * 0.7 + value_noise2(q * 3.1 + 4.0) * 0.3;
				float lace = max(strands, bubbles * (1.0 - smoothstep(0.1, 0.45, footprint)) * 0.9) * smoothstep(0.75 - density, 0.95 - density, breakup);
				float walls = lerp(0.5, 1.0 - smoothstep(0.0, 0.18, tiny.y - tiny.x), 1.0 - smoothstep(0.03, 0.15, footprint));
				float thickness = clamp(1.0 - (big.y - big.x) / max(big_width, 0.05), 0.0, 1.0);
				float resolved = 1.0 - smoothstep(0.3, 1.0, footprint);
				float alpha = lerp(density * 0.8, lace * lerp(0.6, 1.0, walls), resolved) * smoothstep(0.0, 0.12, density);
				return float2(alpha, lerp(0.75, lerp(0.5, 1.0, max(thickness * 0.5, walls)), resolved));
			}

			// the foam surf leaves: clots and rags with holes in them, joined by thin threads where there is less of it
			// returns how much of the ground it takes, how bright it is in itself, and how far the lumps of it lean towards the
			// sun (towards is the way to the sun over the ground)
			float3 surf_foam(float2 p, float density, float footprint, float time, float2 towards) {
				// seen at a shallow angle the footprint is long one way only, and foam keeps its grain the other way
				footprint *= 0.45;
				float2 warp = float2(value_noise2(p * 0.9 + float2(time * 0.05, 3.0)), value_noise2(p * 0.9 + float2(11.0, -time * 0.04))) - 0.5;
				float2 bend = float2(value_noise2(p * 3.3 + 5.0), value_noise2(p * 3.3 + 23.0)) - 0.5;
				float2 q = p + warp * 0.6 + bend * 0.1;
				float coarse = value_noise2(q * 1.2) * 0.42 + value_noise2(q * 2.9 + 17.0) * 0.3;
				float fine = lerp(0.14, value_noise2(q * 6.7 + 31.0) * 0.28, 1.0 - smoothstep(0.05, 0.2, footprint));
				float level = coarse + fine;
				// how much of the ground it takes: the more of it, the lower the noise it starts at
				float threshold = 0.84 - density * 0.62;
				float body = smoothstep(threshold - 0.03, threshold + 0.07, level);
				float over = smoothstep(0.0, 0.25, level - threshold);
				// bubbles burst out of it: round holes of two sizes, more and larger the thinner it is
				float open = 1.0 - over * 0.75;
				// larger in some places than in others, and nowhere in a row
				// the cell patterns only count while they are resolved: past these footprints their weight is exactly zero
				open *= lerp(0.35, 1.3, value_noise2(q * 1.9 + 13.0));
				float holes = 0.45 * open;

				if (footprint < 0.12) {
					float2 large = foam_cells(q * 4.3 + (float2(value_noise2(q * 3.1 + 41.0), value_noise2(q * 3.1 + 59.0)) - 0.5) * 1.6);
					holes = lerp(holes, smoothstep(0.55, 0.3, large.x + (1.0 - open) * 0.3), 1.0 - smoothstep(0.04, 0.12, footprint));
				}

				float pits = 0.4 * open;

				if (footprint < 0.045) {
					float2 small = foam_cells(q * 13.0 + 7.0);
					pits = lerp(pits, smoothstep(0.5, 0.25, small.x + (1.0 - open) * 0.25), 1.0 - smoothstep(0.012, 0.045, footprint));
				}
				float alpha = body * (1.0 - holes * 0.8) * (1.0 - pits * 0.55);
				// and threads of it hang between the clots
				if (footprint < 0.08 && density > 0.15) {
					float2 net = foam_lace(q * 1.6, density * 0.5, footprint * 1.6, time);
					alpha = max(alpha, net.x * 0.4 * (1.0 - smoothstep(0.02, 0.08, footprint)) * smoothstep(0.15, 0.5, density));
				}
				float shade = lerp(0.72, 1.12, over) * lerp(1.0, 0.86, pits) * lerp(0.92, 1.08, value_noise2(q * 9.0 + 2.0));
				// the clots stand up from it: the side falling away towards the sun is lit, the other side is in its own shade
				float2 r = q + towards * 0.13;
				float nearer = value_noise2(r * 1.2) * 0.42 + value_noise2(r * 2.9 + 17.0) * 0.3;
				nearer += lerp(0.14, value_noise2(r * 6.7 + 31.0) * 0.28, 1.0 - smoothstep(0.05, 0.2, footprint));
				float lean = clamp((level - nearer) * 5.0, -1.0, 1.0);
				return float3(alpha * smoothstep(0.0, 0.1, density), shade, lean);
			}

			// the sheet of foam at a place that has ridden the water, place being where it started from
			float3 foam_sheet(float2 place, float churned, float landed, float footprint, float2 towards) {
				float2 p = place + (float2(value_noise2(place * 0.45), value_noise2(place * 0.45 + 19.0)) - 0.5) * 1.4;
				float sheet = churned * lerp(0.5, 1.7, value_noise2(p * 0.35 + 7.0) * 0.65 + value_noise2(p * 1.1) * 0.35);
				// and where a lip is coming down the water boils white
				sheet = max(smoothstep(0.02, 0.8, sheet), landed);
				return sheet > 0.0 ? surf_foam(p * 1.1, sheet, footprint * 1.1, $B.time, towards) : float3(0.0, 1.0, 0.0);
			}
	]]):gsub("%$B", block_name)
end

-- surf_foam_shade(color, surface_pos, near, sun, sun_light): what the patch's foam and spray shade do to the colour of the
-- water at a place that the patch speaks for (near says how much). Goes after the pass's lighting and nearshore functions
function foam.GetShadeGLSL(block_name)
	return ([[
	float3 surf_foam_shade(float3 color, float3 surface_pos, float near, float3 sun, float3 sun_light) {
				float height = surface_pos.y + planet_drop(surface_pos.xz) - $B.near_axis.z;
				float4 tumbling = lip_whitewater(surface_pos.xz, height);
				// foam does not stay on the steep face of a wave that has yet to break: it would be seen climbing it
				float2 inland = float2(-$B.near_axis.y, $B.near_axis.x);
				float falls = -dot(nearshore_surface(surface_pos.xz).yz, inland);
				float bare = 1.0 - smoothstep(0.12, 0.4, falls) * (1.0 - saturate(tumbling.x * 2.0));
				float cover = max(nearshore_foam(surface_pos.xz, above_footprint) * bare, tumbling.x);
				// a broken wave leaves a sheet behind it, solid while fresh and torn open as it thins. It is drawn where the
				// water has carried it: one of two layers of travel at each spot, handing over as each runs out
				float2 first, second;
				nearshore_drift(surface_pos.xz, first, second);
				second += float2(37.1, 11.7);
				float patch = saturate((value_noise2(surface_pos.xz * 1.3) - 0.5) * 1.8 + 0.5);
				float share = saturate(($B.near_rect.w * 1.3 - 0.15 - patch) / 0.3 + 0.5);
				float churned = nearshore_churned(surface_pos.xz);
				float3 sheet = float3(0.0, 1.0, 0.0);
				float2 towards = normalize(sun.xz + float2(1e-4, 0.0));

				if (share >= 1.0) {
					sheet = foam_sheet(first, churned, tumbling.w, above_footprint, towards);
				} else if (share <= 0.0) {
					sheet = foam_sheet(second, churned, tumbling.w, above_footprint, towards);
				} else {
					sheet = lerp(foam_sheet(second, churned, tumbling.w, above_footprint, towards), foam_sheet(first, churned, tumbling.w, above_footprint, towards), share);
				}

				float shade = 1.0;
				float lean = 0.0;

				sheet.x *= bare;

				if (sheet.x > cover) {
					cover = sheet.x;
					shade = sheet.y;
					lean = sheet.z;
				}

				// threads of it up the face, stretched the way the water is drawn
				if (tumbling.z > 0.0) {
					float2 threads = float2(dot(surface_pos.xz - $B.near_rect.xy, $B.near_axis.xy) * 1.5, height * 0.9 + surface_pos.z * 0.2 + $B.time * 0.8);
					float3 foam = surf_foam(threads, tumbling.z, above_footprint * 1.5, $B.time, float2(0.0, 1.0));

					if (foam.x * 0.75 > cover) {
						cover = foam.x * 0.75;
						shade = foam.y;
						lean = foam.z;
					}
				}

				cover *= near;
				// white water is lit by the way it faces, the slope of the water under it and the lumps of its own, and spray
				// in the air shades it
				float2 slope = nearshore_surface(surface_pos.xz).yz;
				float facing = dot(normalize(float3(-slope.x, 1.0, -slope.y)), sun);
				float open_sun = surf_mist_shade(surface_pos, sun);
				// never wholly: what the spray takes from the sun it scatters on down
				float lit = saturate((facing + 0.15) / 1.15 + lean * 0.4) * lerp(0.4, 1.0, open_sun);
				// and where it is thick and hollow the sky reaches it less
				float hollow = lerp(0.6, 1.0, saturate(shade - 0.2 + 0.3 * lean));
				float3 white = sun_light * (lit * 0.95 / PI) + get_ambient_irradiance(surface_pos + float3(0.0, 0.1, 0.0), RADIANCE_CACHE_NO_VISIBILITY_RAYS, true) * hollow;
				// the water under the spray is in its shade too
				color *= lerp(0.8, 1.0, open_sun);
				color = lerp(color, white * (0.78 + 0.2 * cover) * lerp(shade, tumbling.y, saturate(tumbling.x * 2.0)), smoothstep(0.0, 1.0, cover) * 0.93);
				above_unfiltered = max(above_unfiltered, smoothstep(0.0, 0.1, cover));
		return color;
	}
	]]):gsub("%$B", block_name)
end

return foam
