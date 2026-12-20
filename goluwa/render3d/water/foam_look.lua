-- The look of foam, after local_stuff/swash (src/shaders/foam.wgsl): one field T, the foam's thickness at a place, decides
-- everything. It is how much foam there is against a baked pattern of holes that rides the water (the lace), so thin foam
-- is a net of threads around open water and thick foam a closed sheet with a few windows, and the sheet stands up in
-- mounds the higher the thicker it is. What the bubbles of it add up to once they are smaller than a pixel (white foam,
-- bubble walls, dark windows, shaded sides) is looked up in a table baked from the bubbles themselves (foam_bake.lua).
--
-- From up close the bubbles are drawn one by one: the raft of small ones (3 to 9 mm), the fine foam between them as beads
-- of 1 to 2.6 mm, and a few large ones of 9 to 33 mm that stand up as domes. Every bubble is a small round mirror with
-- one image of the sun in it: those that can be made out get theirs where it is, the rest are counted for each pixel.
local look = {}
-- what the bake and the drawing both need: how thickness turns into what is seen of one bubble
look.LIBRARY = [[
	static const float foam_RAFT_TILE = 0.78;
	static const float foam_LACE_TILE = 6.4;
	// the thicknesses, and the spreads of thickness inside a pixel, that the response table covers
	static const float foam_T_MIN = -0.6;
	static const float foam_T_MAX = 3.4;
	static const float foam_SPREAD_MAX = 0.8;

	// a round cap over the unit circle that stands 0.62 radii high: 1 in the middle, 0 at the edge
	float foam_cap(float rho) {
		return max(sqrt(max(1.2455 - rho * rho, 0.0)) - 0.496, 0.0) / 0.62;
	}

	// how many of the raft's bubbles show at a thickness: more and more until the raft closes, then some drown in fine foam
	float foam_alive(float T, float patch01) {
		return smoothstep(0.0, 0.5, T) * lerp(1.0, lerp(0.45, 1.0, patch01), smoothstep(0.55, 1.15, T));
	}

	// how high the fine foam stands around a bubble, 1 is the bubble's top
	float foam_level(float T) {
		return 0.58 * smoothstep(0.15, 1.15, T) + 0.16 * smoothstep(1.2, 2.6, T);
	}

	// how much of the ground fine foam takes
	float foam_fine(float T) {
		return smoothstep(0.25, 0.95, T);
	}

	// a layer of bubbles can cover the water and still let it show: how white it is for how thick
	float foam_scatter(float T) {
		float tau = 3.2 * max(T - 0.25, 0.0);
		return min(1.0, 1.2 * tau / (1.0 + tau));
	}

	// where the fine foam is thick enough to wall a bubble in, which then opens into a dark hollow
	float foam_closed(float T) {
		float f = foam_fine(T);
		return f * smoothstep(0.4, 0.8, f);
	}

	// one small bubble: how much of it is lit film, open window and shade. edge 0 is its middle and 1 its outline, side +1
	// faces the sun, solid 1 sits in closed foam, aa is a pixel in bubble radii
	float3 foam_bubble(float edge, float side, float solid, float aa) {
		float moon = edge * edge + 0.5 * edge * side - 0.5775;
		float k = 0.07 + aa;
		float film0 = 0.03 + 0.97 * smoothstep(0.03 - k, 0.03 + k, moon);
		float shade0 = smoothstep(0.85, 0.97, edge) * (1.0 - smoothstep(-0.4, 0.3, side)) * 0.5;
		float toward = smoothstep(-0.5, 0.5, side);
		float wall = smoothstep(0.45, 0.80, edge) * (1.0 - smoothstep(0.85, 1.0, edge));
		float film1 = wall * (1.0 - toward) * 0.45;
		float shade1 = wall * toward * 0.45;
		float core = 1.0 - smoothstep(0.30, 0.95, edge);
		return float3(lerp(film0, film1, solid), lerp(1.0 - film0 - shade0, core, solid), lerp(shade0, shade1, solid));
	}

	// in closed foam about a third of the small bubbles are covered by fine foam
	float foam_covered(float order) {
		return smoothstep(0.35, 0.75, sin(order * 173.0));
	}

	// steepness of that cap
	float foam_cap_slope(float rho) {
		float r = min(rho, 1.0);
		return r / sqrt(1.2455 - r * r);
	}

	struct FoamMicro {
		float white; float film; float pit; float dim;
		float edge;           // 0 the top of the dome that shows, 1 its foot
		float crumb;          // 1 a lump of fine foam and no open bubble
	};

	// one small bubble against the fine foam around it. h is its height there, top the height of its middle, order when
	// it pops, blur 0 where it is made out and 1 smaller than a pixel, aa a pixel in bubble radii
	FoamMicro foam_micro(float h, float top, float T, float side, float order, float blur, float aa) {
		FoamMicro o;
		float level = foam_level(T);
		float fine = foam_fine(T);
		float w = 0.05 + 0.3 * blur;
		float a = 0.3 * aa;
		float c = h / max(top, 1e-4);
		float bump = smoothstep(level - w * 0.4 - a, level + w + a, c) * smoothstep(0.0, 0.025 + 0.2 * blur, h);
		o.edge = sqrt(1.0 - clamp((c - level) / max(1.0 - level, 0.05), 0.0, 1.0));
		float covered = foam_covered(order) * smoothstep(0.75, 1.0, fine);
		float open = bump * (1.0 - covered);
		o.crumb = bump * covered;
		float closed = foam_closed(T);
		float3 part = foam_bubble(o.edge, side, closed, aa);
		o.film = open * part.x;
		o.dim = open * part.z;
		o.pit = open * part.y * closed;
		o.white = (fine * (1.0 - o.film - o.dim) - o.pit) * foam_scatter(T);
		return o;
	}
]]

-- foam_surface and foam_shade for the water pass. $B is the block with foam_lace_tex and foam_response_tex
function look.GetGLSL(block_name, lace_texels)
	return (
		look.LIBRARY .. [[
		// height of a ridge of foam, and of the lumps in thick foam for each unit of the lace, metres
		static const float foam_RIDGE = 0.040;
		static const float foam_LUMP = 0.0125;
		// the lace once more at a smaller size: how much smaller, its share of the thickness and of the relief
		static const float foam_CRUMB_SCALE = 4.5;
		static const float foam_CRUMB = 0.46;
		static const float foam_CRUMB_RELIEF = 0.22;
		// how fast the surface of a roller turns over against the speed of the bore, and how long its pattern lasts
		static const float foam_TURN_SPEED = 1.22;
		static const float foam_TURN_PERIOD = 0.40;
		static const float foam_TURN_SCALE = 2.4;
		// how much of the ground the large bubbles of thick foam take where they cannot be made out
		static const float foam_DOME_COVER = 0.34;
		static const float foam_LACE_TEXELS = ]] .. lace_texels .. [[.0;
		static const float foam_DOME_TILE = 1.4;
		// the largest raft bubble's height and the raft bubbles' mean width, metres
		static const float foam_RAFT_HEIGHT = 0.0027;
		static const float foam_RAFT_BUBBLE = 0.0053;
		// the pixel's footprint for the small bubbles, under 1 is crisper
		static const float foam_SHARP = 0.55;
		// large bubbles are balls whose middle lies this far under the surface, in radii of the circle they meet the foam in
		static const float foam_DOME_SINK = 0.25;
		static const float foam_DOME_R2 = 1.0 + foam_DOME_SINK * foam_DOME_SINK;
		static const float foam_DOME_BUBBLE = 0.018;
		// the fine foam itself once its bubbles are larger than a pixel: the raft's pattern again, this much smaller and
		// turned against the raft so the two never line up
		static const float foam_FROTH_SCALE = 0.3;
		static const float foam_FROTH_BUBBLE = 0.0016;
		// how many of the small bubbles open into tiny dark pits in closed foam
		static const float foam_FROTH_PITS = 0.12;
		// a glint's cell in pixels, which has to hold its glare, and how often a glint of foam too small to see lives and
		// fades in a second
		static const float foam_GLINT_CELL = 6.0;
		static const float foam_GLINT_RATE = 0.5;
		// how much of the white foam has a nearly flat film on top, how far those tilt, and how wide a step of the half
		// vector a flash lasts over
		static const float foam_FACETS = 0.35;
		static const float foam_FACET_TILT = 0.45;
		static const float foam_FACET_BIN = 0.1;

		// two columns: what a step along x and a step along z turn into
		struct FoamMat { float2 c0; float2 c1; };

		float2 foam_mul(FoamMat m, float2 v) { return m.c0 * v.x + m.c1 * v.y; }
		float2 foam_mul_t(float2 v, FoamMat m) { return float2(dot(v, m.c0), dot(v, m.c1)); }

		struct FoamInput {
			float2 xz;            // where, metres
			float2 pos_a;         // where the water here was when each layer of its travel started
			float2 pos_b;
			FoamMat jac_a;        // how those change with the place
			FoamMat jac_b;
			float weight_b;       // 0 only the first layer, 1 only the second
			float density;        // how much foam, 0 bare to 2 thick and fresh
			float2 density_slope; // per metre
			float3 roller;        // velocity of the breaking front, how hard it turns over
			float depth;
			float2 dx;            // the ground a pixel covers, a step right and a step down
			float2 dy;
			float3 sun;           // towards it
			float3 view;          // towards the eye
			float time;
		};

		struct FoamSurface {
			float coverage;       // how much of the pixel hides what is behind
			float white;          // of that: fine white foam,
			float film;           //   bubble walls,
			float pit;            //   windows of bubbles that sit in thick foam,
			float dim;            //   the shaded far side of single bubbles
			float height;         // metres above the water
			float2 slope;         // of the white foam
			float2 film_slope;    // of the bubble walls
			float occlusion;      // how much of the sky reaches it
			float shadow;         // how much of the sun, past its own mounds
			float thickness;
			float gloss;          // how round the film that shows is against the pixel, 0 where it cannot be made out
			float crease;         // the light fine foam keeps in the creases between its own bubbles, 1 on the average
			float froth;          // how much of the white is small bubbles made out, each with its own image of the sun
			float2 froth_slope;   // of their caps
			float froth_gloss;
			float sparkle;        // sun glints of bubbles smaller than a pixel
			float3 tint;          // the colours of the thin films of large bubbles, 1 on the average
			float mirror;         // how much clear film of large bubbles there is, which mirrors the sky
		};

		float foam_hash21(float2 p) {
			float3 q = frac(p.xyx * float3(0.1031, 0.1030, 0.0973));
			float3 r = q + dot(q, q.yzx + 33.33);
			return frac((r.x + r.y) * r.z);
		}

		// a large bubble: lit wall, window and shade, the rest shows what is behind. From the sun's side across: an arc as
		// bright as the foam, a grey window, a dark core, and in thick foam a light far rim where the light lands that went
		// through it
		float3 foam_bubble_large(float edge, float side, float solid) {
			float s = side * edge;
			float clear = solid * (0.9 * smoothstep(0.5, 0.95, -s) + 0.35 * smoothstep(-0.2, 0.4, s) * (1.0 - smoothstep(0.7, 0.95, s)));
			float rim = smoothstep(0.75, 1.0, edge) * (1.0 - solid);
			float wall = lerp(lerp(0.16, 0.05, solid) + 0.22 * rim, 0.92, smoothstep(lerp(0.52, 0.42, solid), 0.86, s));
			float lee = lerp(0.20, 0.60, solid) * (1.0 - smoothstep(-0.42, 0.10, s));
			return float3(wall * (1.0 - lee), (1.0 - wall) * (1.0 - lee), lee) * (1.0 - clear);
		}

		float foam_turn_share(float intensity) { return smoothstep(0.025, 0.58, intensity); }

		// a slow bend of the place in the pattern, so that the lace never lines up with itself
		float2 foam_warp(float2 p) {
			float2 a = sin(p.yx * float2(0.83, 0.71) + float2(1.3, 4.1));
			float2 b = sin(p.yx * float2(0.37, 0.43) + a * 0.8 + float2(2.7, 0.4));
			return float2(a.x * 0.13 + b.x * 0.34, a.y * 0.15 + b.y * 0.31);
		}

		// how much the second layer counts at a place: patches hand over one after the other, and the less stretched layer
		// takes over earlier
		float foam_phase_weight(float weight_b, float2 xz, float ratio_a, float ratio_b) {
			float s = 0.5 * (sin(xz.x * 5.1 + 2.0 * sin(xz.y * 2.3)) + sin(xz.y * 4.3 + 2.0 * sin(xz.x * 1.9 + 1.7)));
			float n = 0.5 + 0.5 * s * (1.5 - 0.5 * s * s);
			float lean = log2(ratio_b / ratio_a);
			float start = 0.04 + 0.52 * lerp(n, lean > 0.0 ? 1.0 : 0.0, 0.5 * smoothstep(0.5, 2.0, abs(lean)));
			return smoothstep(0.0, 1.0, clamp((weight_b - start) / 0.4, 0.0, 1.0));
		}

		// thickness is mean - spread * G, G being the lace. More foam is thicker and more uneven, so even a rich raft has thin
		// windows between its mounds. Also how both change with the density
		struct FoamProfile { float mean; float spread; float2 slope; };

		FoamProfile foam_profile(float D, float lacing) {
			float d = max(D, 1e-4);
			float k = 1.0 / (1.0 + 0.22 * d);
			float amount = d * k;
			FoamProfile o;
			o.mean = 1.25 * amount - 0.12 + 0.3 * log(d / (d + 0.15));
			o.spread = 0.28 + 0.32 * amount * lacing;
			o.slope = float2(1.25 * k * k + 0.045 / (d * (d + 0.15)), 0.32 * k * k * lacing);
			return o;
		}

		float foam_lump(float D) { return foam_LUMP * smoothstep(0.35, 1.5, D); }

		// height of the white foam for its thickness and the lace
		float foam_relief(float T, float G, float lump) {
			float t = max(T - 0.3, 0.0);
			return foam_RIDGE * t * t / (0.25 + t * (0.6 + t)) - lump * G;
		}

		float foam_relief_slope(float T) {
			float t = max(T - 0.3, 0.0);
			float q = 0.25 + t * (0.6 + t);
			return foam_RIDGE * t * (0.5 + 0.6 * t) / (q * q);
		}

		// what the flow did to the pattern around a point: the strongest squeeze (1 is none), and longest over shortest
		struct FoamStrain {
			float big;
			float ratio;
			FoamMat back;         // a step in the pattern back to a step in the world, the shortest way keeping its length
		};

		FoamStrain foam_strain(FoamMat jac) {
			float det = jac.c0.x * jac.c1.y - jac.c1.x * jac.c0.y;
			float sum = dot(jac.c0, jac.c0) + dot(jac.c1, jac.c1);
			float root = sqrt(max(sum * sum - 4.0 * det * det, 0.0));
			FoamStrain o;
			o.big = sqrt(max(0.5 * (sum + root), 1e-4));
			o.ratio = o.big / max(sqrt(max(0.5 * (sum - root), 0.0)), 0.05 * o.big);
			float k = (det >= 0.0 ? 1.0 : -1.0) / max(abs(det), 0.05 * o.big * o.big) * o.big;
			o.back.c0 = float2(jac.c1.y, -jac.c0.y) * k;
			o.back.c1 = float2(-jac.c1.x, jac.c0.x) * k;
			return o;
		}

		// one layer of travel at a point, made ready for the bubble textures
		struct FoamPhase {
			float2 pos;           // where in the bubble pattern, metres
			float2 gx;            // the pixel's footprint there
			float2 gy;
			float w;
			float round;          // how far a small bubble is pulled back into shape
			float size;           // a bubble's size in the world over its baked size
			FoamMat back;
			FoamMat fwd;          // a step in the world to a step in the bubble pattern
			float seam;           // 0 at the border between two copies of the pattern, where a large bubble would be cut
			float same;           // 1 where the other layer has its bubbles in the same places
		};

		FoamPhase foam_phase(float2 pos, FoamMat jac, FoamStrain st, float w, float apart, FoamInput i) {
			FoamPhase p;
			p.w = w;
			p.same = 1.0 - smoothstep(0.0005, 0.005, apart);
			p.back = st.back;
			// squeezed foam packs more bubbles of the same size: a coarser copy of the pattern, in steps of 1.41 whose
			// border wanders so that it never shows as a line
			float wobble = 0.3 * sin(i.xz.x * 9.0 + 2.0 * sin(i.xz.y * 7.0));
			float level = 2.0 * log2(st.big) + 0.5 + wobble;
			float octave = exp2(0.5 * floor(clamp(level, -3.0, 9.0)));
			p.seam = smoothstep(0.03, 0.16, 0.5 - abs(frac(level) - 0.5));
			p.pos = pos / octave + (octave - 1.0) * float2(0.37, 0.61);
			p.fwd.c0 = jac.c0 / octave;
			p.fwd.c1 = jac.c1 / octave;
			p.gx = foam_mul(p.fwd, i.dx);
			p.gy = foam_mul(p.fwd, i.dy);
			p.size = min(octave / st.big, 1.25);
			// stretched foam opens gaps between its bubbles, which themselves stay nearly round
			float r2 = st.ratio * st.ratio;
			p.round = (max(1.0, r2 / 1.7) - 1.0) / max(r2 - 1.0, 1e-3);
			return p;
		}

		// where in a bubble, turned as the world is: xy on the unit circle, z how far from the middle
		float3 foam_inside(FoamPhase p, float2 m, float round) {
			float2 v = foam_mul(p.back, m);
			float l2 = dot(v, v);
			float m2 = dot(m, m);
			float rho = sqrt(m2 + round * max(l2 - m2, 0.0));
			return float3(v * (rho / max(sqrt(l2), 1e-4)), rho);
		}

		// how many of one layer's bubbles show, so that both layers together keep their number
		float foam_share(float alive, float w, float same) {
			return alive * lerp(pow(w, lerp(1.0, 0.6, alive)), 1.0, same);
		}

		struct FoamRaft { float h; float top; float2 d; float buried; float order; };

		FoamRaft foam_raft(FoamPhase p, float alive, float soft) {
			float4 t = TEXTURE($B.foam_raft_tex).SampleGrad(p.pos / foam_RAFT_TILE, p.gx * foam_SHARP / foam_RAFT_TILE, p.gy * foam_SHARP / foam_RAFT_TILE);
			float2 m = t.yz * 2.0 - 1.0;
			float3 v = foam_inside(p, m, p.round);
			FoamRaft o;
			// a bubble that pops is gone within a fraction of a second
			float e = smoothstep(-soft, soft, foam_share(alive, p.w, p.same) * (1.0 + 2.0 * soft) - soft - t.w);
			float cap = foam_cap(v.z);
			float top = t.x / max(foam_cap(length(m)), 0.08);
			o.top = top * e;
			o.h = min(top * cap, top) * e;
			o.d = v.xy / max(v.z, 0.05);
			o.buried = top * foam_cap_slope(v.z);
			o.order = t.w;
			return o;
		}

		struct FoamFroth {
			float cover;          // 1 fine foam stands here, 0 open water or the bubble behind shows
			float pit;            // how much of that is the dark window of an open small bubble
			float2 d;             // the way from the small bubble's middle
			float tilt;           // how steep its dome is
			float tilt_sun;       // and as the mirror sees it: the bead's own cap, not softened by the pixel
			float crease;         // 1 in the crease between two small bubbles, 0 on top of one
		};

		// the fine foam of one layer, bubble by bubble. That share of its bubbles stand, in the order the raft texture gives,
		// so from afar nothing changes. Few stand alone as round beads, many close up into a sheet whose creases are the
		// water between them. aa is a pixel in small-bubble radii
		FoamFroth foam_froth(FoamPhase p, float share, float closed, float aa, float soft) {
			float k = foam_SHARP / (foam_RAFT_TILE * foam_FROTH_SCALE);
			FoamMat turn;
			turn.c0 = float2(0.8, 0.6);
			turn.c1 = float2(-0.6, 0.8);
			float4 t = TEXTURE($B.foam_raft_tex).SampleGrad(
				foam_mul(turn, p.pos) / (foam_RAFT_TILE * foam_FROTH_SCALE) + float2(0.29, 0.53),
				foam_mul(turn, p.gx) * k,
				foam_mul(turn, p.gy) * k
			);
			// back from the turned texture to the pattern
			float2 m = foam_mul_t(t.yz * 2.0 - 1.0, turn);
			float rho = length(m);
			FoamFroth o;
			float e = smoothstep(-soft, soft, share * (1.0 + 2.0 * soft) - soft - t.w);
			float bead = smoothstep(0.0, 0.06 + 0.25 * aa, t.x);
			o.cover = e * max(bead, smoothstep(0.45, 0.9, share));
			float3 v = foam_inside(p, m, 1.0);
			o.d = v.xy / max(v.z, 0.05);
			o.tilt = foam_cap_slope(rho) * bead;
			o.tilt_sun = foam_cap_slope(rho) * step(1e-4, t.x);
			o.crease = smoothstep(0.7, 1.0, rho);
			// in closed foam some small bubbles have lost their cap of fine foam: a tiny dark window
			float open = 1.0 - smoothstep(foam_FROTH_PITS - 0.03, foam_FROTH_PITS, frac(t.w * 61.0));
			o.pit = closed * open * (1.0 - smoothstep(0.45 - 0.3 * aa, 0.7 + 0.3 * aa, rho));
			return o;
		}

		struct FoamDome {
			float2 d;             // the way from the middle, the unit circle is the dome's foot
			float radius;         // metres
			float inside;         // how much of the pixel the dome covers
			float3 n;             // its normal where the view meets it
			float h;              // how high that point is, in radii
			float seed;           // one number to a bubble
		};

		// the nearest large bubble of one layer. That share of them shows, another choice in each tile. The texture only
		// says where the bubble stands: the view is then cut with the ball itself, so bubbles stand up when seen from the side
		FoamDome foam_dome(FoamPhase p, float share, FoamInput i) {
			FoamDome o;
			o.d = float2(0.0);
			o.radius = 0.0;
			o.inside = 0.0;
			o.n = float3(0.0, 1.0, 0.0);
			o.h = 0.0;
			o.seed = 0.0;
			// seen from the side a bubble hides the foam behind it, where the texture already points at its neighbour: look
			// a little nearer the eye, about the middle of what it hides
			float2 lift = 0.0032 * max(0.8 * length(i.view.xz) / max(i.view.y, 0.16) - 1.0, 0.0) * normalize(i.view.xz + 1e-5);
			float2 uv = (p.pos + foam_mul(p.fwd, lift)) / foam_DOME_TILE;
			float4 t = TEXTURE($B.foam_dome_tex).SampleGrad(uv, p.gx / foam_DOME_TILE, p.gy / foam_DOME_TILE);
			// large bubbles come of smaller ones joining: they grow for some seconds and then burst
			float luck = frac(t.w + foam_hash21(floor(uv) + 17.0) - i.time * 0.015);
			float grown = clamp((share - luck) * 16.0, 0.0, 1.0);

			if (grown <= 0.0 || t.z < -20.0) return o;

			float r = max(t.z + length(t.xy), 0.5);
			float size = lerp(0.45, 1.0, sqrt(grown));
			o.radius = r * size * p.size * 0.001;
			o.seed = frac(t.w * 37.0 + foam_hash21(floor(uv) + 5.0));
			o.d = foam_inside(p, t.xy / r, 1.0).xy / size - lift / o.radius;
			// the view cut with the ball, the radius of its foot being the unit
			float3 foot = float3(o.d.x, foam_DOME_SINK, o.d.y);
			float b = dot(foot, i.view);
			float off = dot(foot, foot) - b * b;
			float s = sqrt(max(foam_DOME_R2 - off, 0.0)) - b;
			float wide = 0.6 * length(i.dx) / o.radius;
			float rim = smoothstep(-wide, wide, sqrt(foam_DOME_R2) - sqrt(off));
			float long_way = 0.6 * sqrt(length(i.dx) * length(i.dy)) / o.radius;
			// behind its middle the outline of the ball counts, before it the circle it meets the foam in
			o.inside = (b < 0.0 ? rim : smoothstep(-long_way, long_way, 1.0 - length(o.d))) * smoothstep(0.0, 0.35, grown);
			float3 q = foot + i.view * max(s, 0.0);
			o.n = normalize(float3(q.x, max(q.y, 0.25), q.z));
			o.h = max(q.y - foam_DOME_SINK, 0.0);
			return o;
		}

		// the shape of an image of the sun on the picture, for each pixel at r2 square pixels from its middle, adding up to
		// 1: a sharp core and the glare around it, as an eye or a lens spreads a bright point
		float foam_glare(float r2) {
			return 0.55 * exp(-r2 / 0.605) / 1.9007 + 0.45 * exp(-r2 / 3.92) / 12.315;
		}

		// how much a film of water in air mirrors, both its faces, for the cosine of the angle the light falls at
		float foam_film_fresnel(float c) {
			float f = 0.02 + 0.98 * pow(1.0 - clamp(c, 0.0, 1.0), 5.0);
			return 2.0 * f / (1.0 + f);
		}

		// the image of the sun in a round film that can be made out: a point with its glare, with the light a ball of that
		// radius mirrors, on a pixel whose ground is foreshortened by mu. gloss is the film's radius over the pixel's size
		float foam_spot(float3 n, float3 h, float gloss, float mu) {
			float2 off = gloss * (n.xz / max(n.y, 0.2) - h.xz / max(h.y, 0.2)) * n.y;
			return 0.25 * min(gloss * gloss, 400.0) * foam_glare(dot(off, off)) / mu;
		}

		// the colour of a film so many micrometres thin, 1 on the average: thin films show the colours of interference,
		// thicker ones wash out to white
		float3 foam_iridescence(float thick, float c) {
			float ct = sqrt(1.0 - (1.0 - c * c) / 1.769);
			float3 phase = 6.2832 * 2.66 * thick * ct / float3(0.65, 0.53, 0.45);
			float3 fade = exp(-0.5 * (phase * 0.08) * (phase * 0.08));
			return 1.0 - 0.75 * cos(phase) * fade;
		}

		float2 foam_pcg2(uint2 v) {
			uint2 q = v * 1664525u + 1013904223u;
			q.x += q.y * 1664525u;
			q.y += q.x * 1664525u;
			q = q ^ (q >> 16u);
			q.x += q.y * 1664525u;
			q.y += q.x * 1664525u;
			q = q ^ (q >> 16u);
			return float2(q) * (1.0 / 4294967296.0);
		}

		// a draw from the law of rare things with that mean, for a number between 0 and 1
		float foam_poisson(float lambda, float u) {
			if (lambda > 10.0) return max(lambda + sqrt(lambda) * 0.5513 * log(max(u, 1e-6) / max(1.0 - u, 1e-6)), 0.0);

			float p = exp(-lambda);
			float cdf = p;
			float k = 0.0;

			for (int j = 0; j < 24; j++) {
				if (u <= cdf) break;

				k += 1.0;
				p *= lambda / k;
				cdf += p;
			}

			return k;
		}

		// the glints of one kind of mirror smaller than a pixel, as a draw over their mean. odds is how many glints are
		// expected on a square of the pattern as wide as size. A cell of a few pixels holds a drawn number of them, from a
		// hash of the cell, so they ride on the foam: a lone one is a dot with its glare somewhere in the cell, several
		// spread over it. Each swells and fades over its life and the cell draws anew only while dark. With a bin the
		// mirrors are flat films, which flash only while the half vector (of slope hs) stays within a bin of that width
		float foam_glitter(float2 pos, float2 gx, float2 gy, float size, float odds, float2 hs, float bin, uint seed, float time) {
			if (odds <= 0.0) return 0.0;

			float footprint = sqrt(max(abs(gx.x * gy.y - gx.y * gy.x), 1e-14));
			float l = max(log2(foam_GLINT_CELL * footprint / size), 0.0);
			float base = floor(l);
			float sum = 0.0;

			[loop]
			for (int j = 0; j < 2; j++) {
				float w = j == 1 ? frac(l) : 1.0 - frac(l);

				if (w <= 0.0) continue;

				float level = base + float(j);
				float cell = size * exp2(level);
				float2 at = pos / cell;
				uint2 id = uint2(int2(floor(at))) ^ uint2(seed * 0x9e3779b9u, uint(level) * 0x85ebca6bu);
				float2 r = foam_pcg2(id);
				uint2 key = uint2(0u);
				float window = 1.0;

				if (bin > 0.0) {
					float2 b = hs / bin + r;
					key = uint2(int2(floor(b)));
					float2 t = sin(3.14159 * frac(b));
					window = 4.0 * t.x * t.x * t.y * t.y;
				}

				float life = time * foam_GLINT_RATE + r.y;
				uint epoch = uint(floor(life));
				float swell = sin(3.14159 * frac(life));
				float2 q = foam_pcg2(id + key * uint2(0x68e31da4u, 0xb5297a4du) + uint2(epoch * 0x27d4eb2du, seed));
				float lambda = odds * exp2(2.0 * level);
				float k = foam_poisson(lambda, q.x);

				if (k <= 0.0) continue;

				float2 middle = 0.3 + 0.4 * foam_pcg2(uint2(q * 4294967040.0) ^ uint2(0x2545f491u));
				float wide = cell / footprint;
				float2 rr = (frac(at) - middle) * wide;
				float dot1 = wide * wide * foam_glare(dot(rr, rr));
				sum += w * k / lambda * 2.0 * swell * swell * window * lerp(1.0, dot1, 1.0 / k);
			}

			return sum;
		}

		// the sun's glints of one layer. Round bubbles (seen of them not hidden) give a soft sheen of many faint points, the
		// nearly flat films on top of closed foam the rare bright flashes, as snow does
		float foam_glitters(FoamPhase q, float froth, float raft, float dome, float facets, float seen, float2 hs, float hc, float time) {
			float g = 0.0;

			// the kinds of mirror through one call site
			[loop]
			for (int k = 0; k < 4; k++) {
				if (k == 3) {
					if (facets <= 0.0) continue;

					float a2 = foam_FACET_TILT * foam_FACET_TILT;
					float d = hc * hc * (a2 - 1.0) + 1.0;
					float D = a2 / (3.14159 * d * d);
					g += facets * D * foam_glitter(q.pos, q.gx, q.gy, foam_FROTH_BUBBLE, facets * D * foam_FACET_BIN * foam_FACET_BIN, hs, foam_FACET_BIN, 4u, time);
				} else {
					float share = k == 0 ? froth : (k == 1 ? raft : dome);
					float size = k == 0 ? foam_FROTH_BUBBLE : (k == 1 ? foam_RAFT_BUBBLE : foam_DOME_BUBBLE);
					g += seen * 0.345 * share * foam_glitter(q.pos, q.gx, q.gy, size, share / 0.9, hs, 0.0, uint(k + 1), time);
				}
			}

			return g;
		}

		struct FoamLace {
			float G;
			float coarse;         // G without the crumbs
			float variance;
			float2 slope;
		};

		// coarser copies of the lace for squeezed foam: the first copy, and how much the next counts
		float2 foam_lace_octave(float big) {
			float o = clamp(log2(big) - 0.65, 0.0, 4.0);
			return float2(floor(o), smoothstep(0.15, 0.85, frac(o)));
		}

		// adds one layer to the lace. The weights are squared sums, so any mix has the spread of a single one
		void foam_lace_add(inout FoamLace o, float2 pos, FoamMat jac, float big, float w, FoamInput i) {
			float2 oct = foam_lace_octave(big);
			float split = 1.0 / sqrt(oct.y * oct.y + (1.0 - oct.y) * (1.0 - oct.y));
			float crumb = w * foam_CRUMB * split;
			float norm = w * sqrt(1.0 - foam_CRUMB * foam_CRUMB) * split;
			float2 p = pos + foam_warp(pos);
			float2 gx = foam_mul(jac, i.dx);
			float2 gy = foam_mul(jac, i.dy);

			[loop]
			for (int k = 0; k < 2; k++) {
				float share = k == 1 ? oct.y : 1.0 - oct.y;

				if (share <= 0.0) continue;

				float v = norm * share;
				float f = exp2(-oct.x - float(k)) / foam_LACE_TILE;
				float4 t = TEXTURE($B.foam_lace_tex).SampleGrad(p * f + float(k) * 0.37 + oct.x * 0.37, gx * f, gy * f);
				o.G += v * t.x;
				o.coarse += v * t.x;
				o.slope += v * foam_mul_t(t.yz, jac) * f * foam_LACE_TILE;
				o.variance += v * v * max(t.w - t.x * t.x, 0.0);
				// the crumbs follow the same coarser copies, so squeezed foam keeps them at their size
				float u = crumb * share;
				float fc = f * foam_CRUMB_SCALE;
				float4 c = TEXTURE($B.foam_lace_tex).SampleGrad(p * fc + 0.71 + (oct.x + float(k)) * 0.29, gx * fc, gy * fc);
				o.G += u * c.x;
				o.slope += u * foam_CRUMB_RELIEF * foam_mul_t(c.yz, jac) * fc * foam_LACE_TILE;
				o.variance += u * u * max(c.w - c.x * c.x, 0.0);
			}
		}

		// the lace some way towards the sun, without the crumbs
		float foam_lace_tap(float2 pos, float2 offset, float big, float reach) {
			float2 oct = foam_lace_octave(big);
			float norm = sqrt((1.0 - foam_CRUMB * foam_CRUMB) / (oct.y * oct.y + (1.0 - oct.y) * (1.0 - oct.y)));
			float2 p = pos + foam_warp(pos) + offset;
			float G = 0.0;

			[loop]
			for (int k = 0; k < 2; k++) {
				float v = norm * (k == 1 ? oct.y : 1.0 - oct.y);

				if (v <= 0.0) continue;

				float o = oct.x + float(k);
				float f = exp2(-o) / foam_LACE_TILE;
				G += v * TEXTURE($B.foam_lace_tex).SampleLevel(p * f + o * 0.37, log2(max(reach * big * f * foam_LACE_TEXELS, 1.0))).x;
			}

			return G;
		}

		// how much the lace is like itself some way off
		float foam_likeness(float apart) { return exp(-pow(apart / 0.112, 1.3)); }

		// the bubbles a roller makes have not been through what the water under them has: they get a short history of their
		// own, moving with the front, in two layers that take turns
		struct FoamTurn { float2 a; float2 b; float2 weights; };

		FoamTurn foam_turn(float2 p, float2 velocity, float time, float scale, float period) {
			float t = time / period;
			float a = frac(t) - 0.5;
			float b = frac(t + 0.5) - 0.5;
			float w = smoothstep(0.0, 0.5, abs(a));
			float2 travel = velocity * period;
			FoamTurn o;
			o.a = (p - a * travel) * scale + 31.0 * frac(floor(t) * 0.618034);
			o.b = (p - b * travel) * scale + 47.0 * frac(floor(t + 0.5) * 0.414214) + 71.0;
			o.weights = normalize(float2(1.0 - w, w));
			return o;
		}

		struct FoamPattern {
			FoamStrain A;
			FoamStrain B;
			float w_a;            // how much each layer counts, 1 together
			float w_b;
			float apart;          // how far apart the two layers are in the pattern, metres
			float k_a;            // how much of the lace each layer gives
			float k_b;
			FoamTurn turn;
			float ratio;
			float calm;           // foam drawn out into threads lies flat
			float lacing;
			FoamProfile profile;
			float T;
			FoamLace lace;
		};

		FoamPattern foam_pattern_at(FoamInput i) {
			FoamPattern o;
			o.A = foam_strain(i.jac_a);
			o.B = foam_strain(i.jac_b);
			float w_b = foam_phase_weight(i.weight_b, i.xz, o.A.ratio, o.B.ratio);
			float apart = length(i.pos_a - i.pos_b);

			if (apart < 0.0005) w_b = 0.0;

			float w_a = 1.0 - w_b;
			o.w_a = w_a;
			o.w_b = w_b;
			o.apart = apart;
			// in calm water both layers carry nearly the same pattern, which is not to count twice
			float correlation = foam_likeness(apart);
			float norm = 1.0 / sqrt(w_a * w_a + w_b * w_b + 2.0 * correlation * w_a * w_b);
			// a raft squeezed past what can be seen keeps as much water showing as when its holes could be made out
			o.k_a = w_a * norm * (1.0 - smoothstep(5.0, 13.0, o.A.big));
			o.k_b = w_b * norm * (1.0 - smoothstep(5.0, 13.0, o.B.big));
			FoamLace lace;
			lace.G = 0.0;
			lace.coarse = 0.0;
			lace.slope = float2(0.0);
			lace.variance = max(1.0 - (o.k_a * o.k_a + o.k_b * o.k_b + 2.0 * correlation * o.k_a * o.k_b), 0.0);
			float turning = foam_turn_share(i.roller.z);
			o.turn.a = float2(0.0);
			o.turn.b = float2(0.0);
			o.turn.weights = float2(0.0);
			FoamMat turn_jac;
			turn_jac.c0 = float2(foam_TURN_SCALE, 0.0);
			turn_jac.c1 = float2(0.0, foam_TURN_SCALE);

			if (turning > 0.0) {
				float2 shares = normalize(float2(1.0 - turning, turning));
				o.k_a *= shares.x;
				o.k_b *= shares.x;
				lace.variance *= shares.x * shares.x;
				o.turn = foam_turn(i.xz, i.roller.xy * foam_TURN_SPEED, i.time, foam_TURN_SCALE, foam_TURN_PERIOD);
				o.turn.weights *= shares.y;
			}

			// the four layers through one call site
			[loop]
			for (int k = 0; k < 4; k++) {
				float w = k == 0 ? o.k_a : (k == 1 ? o.k_b : (k == 2 ? o.turn.weights.x : o.turn.weights.y));

				if (w <= 0.0) continue;

				if (k == 0) foam_lace_add(lace, i.pos_a, i.jac_a, o.A.big, w, i);
				else if (k == 1) foam_lace_add(lace, i.pos_b, i.jac_b, o.B.big, w, i);
				else foam_lace_add(lace, k == 2 ? o.turn.a : o.turn.b, turn_jac, 1.0, w, i);
			}

			o.lace = lace;
			o.ratio = lerp(o.A.ratio, o.B.ratio, w_b);
			// the smaller, fresh clots of a roller stand lower in proportion
			o.calm = lerp(1.0 / (1.0 + 0.4 * max(o.ratio - 2.0, 0.0)), 1.0 / foam_TURN_SCALE, turning);
			// the last film drains between the clots stranded on the sand
			o.lacing = lerp(1.12, 1.0, smoothstep(0.004, 0.05, i.depth));
			o.profile = foam_profile(i.density, o.lacing);
			o.T = o.profile.mean - o.profile.spread * lace.G;
			return o;
		}

		FoamSurface foam_surface_at(FoamInput i) {
			FoamSurface o;
			o.coverage = 0.0;
			o.white = 0.0;
			o.film = 0.0;
			o.pit = 0.0;
			o.dim = 0.0;
			o.height = 0.0;
			o.slope = float2(0.0);
			o.film_slope = float2(0.0);
			o.occlusion = 1.0;
			o.shadow = 1.0;
			o.thickness = 0.0;
			o.gloss = 0.0;
			o.crease = 1.0;
			o.froth = 0.0;
			o.froth_slope = float2(0.0);
			o.froth_gloss = 0.0;
			o.sparkle = 0.0;
			o.tint = float3(1.0);
			o.mirror = 0.0;

			if (i.density < 0.004) return o;

			// centimetres: thickness and relief
			FoamPattern p = foam_pattern_at(i);
			float T = p.T;
			float spread = p.profile.spread * sqrt(p.lace.variance);
			o.thickness = T;

			if (T + 3.0 * spread <= 0.0) return o;

			float lump = foam_lump(i.density);
			o.height = foam_relief(T, p.lace.G, lump) * p.calm;
			float2 by = p.profile.slope;
			float2 grad_T = (by.x - by.y * p.lace.G) * i.density_slope - p.profile.spread * p.calm * p.lace.slope;
			o.slope = grad_T * foam_relief_slope(T) - lump * p.calm * p.lace.slope;
			// what the bubbles add up to, smaller than a pixel
			float2 st = (float2((T - foam_T_MIN) / (foam_T_MAX - foam_T_MIN), spread / foam_SPREAD_MAX) * float2(63.0, 15.0) + 0.5) / float2(64.0, 16.0);
			float4 far = TEXTURE($B.foam_response_tex).SampleLevel(clamp(st, float2(0.5 / 64.0, 0.5 / 16.0), float2(63.5 / 64.0, 15.5 / 16.0)), 0.0);
			o.white = far.x;
			o.film = far.y;
			o.pit = far.z;
			o.dim = far.w;
			float w_a = p.w_a;
			float w_b = p.w_b;
			FoamPhase A = foam_phase(i.pos_a, i.jac_a, p.A, w_a, p.apart, i);
			FoamPhase B = foam_phase(i.pos_b, i.jac_b, p.B, w_b, p.apart, i);
			// metres to a pixel, against the size bubbles have here
			float px = max(sqrt(length(i.dx) * length(i.dy)) / lerp(A.size, B.size, w_b), 1e-5);
			float blur = smoothstep(0.25 * foam_RAFT_BUBBLE, 0.8 * foam_RAFT_BUBBLE, px);
			// walls too small to see: the bright ones face the sun on the average
			float2 micro = -0.16 * i.sun.xz;
			// the domes of the fine foam that is made out, for the white, and as the mirror sees them
			float2 tilt = float2(0.0);
			float2 cap = float2(0.0);
			float fine = foam_fine(T);
			float grain = smoothstep(0.3 * foam_FROTH_BUBBLE, foam_FROTH_BUBBLE, px);
			float closed_T = foam_closed(T);
			// where the fine foam drains away, larger bubbles stand on the shoulders of the holes
			float exposed = smoothstep(-1.0, 0.8, p.lace.coarse);
			float alive = foam_alive(T, exposed);
			float2 macro_slope = o.slope;

			// the raft of small bubbles
			if (blur < 1.0) {
				float soft = 0.025 + 0.2 * blur;
				FoamRaft r;
				r.h = 0.0;
				r.top = 0.0;
				r.d = float2(0.0);
				r.buried = 0.0;
				r.order = 0.0;

				[loop]
				for (int k = 0; k < 2; k++) {
					if ((k == 0 ? w_a : w_b) <= 0.0) continue;

					FoamPhase ph;
					if (k == 0) ph = A; else ph = B;
					FoamRaft q = foam_raft(ph, alive, soft);

					if (k == 0 || w_a <= 0.0 || q.h > r.h) r = q;
				}

				FoamMicro m = foam_micro(r.h, r.top, T, dot(r.d, i.sun.xz), r.order, blur, px / (0.5 * foam_RAFT_BUBBLE));

				// the fine foam between the raft's bubbles, as its own bubbles: instead of a veil over everything, that share
				// of the small bubbles stands in full. Its edge frays into single beads, closed foam has a grain of domes,
				// creases and tiny pits
				if (grain < 1.0 && fine > 0.002) {
					float fsoft = 0.025 + 0.2 * grain;
					float faa = px / (0.5 * foam_FROTH_BUBBLE);
					FoamFroth f;
					f.cover = 0.0;
					f.pit = 0.0;
					f.d = float2(0.0);
					f.tilt = 0.0;
					f.tilt_sun = 0.0;
					f.crease = 0.0;

					[loop]
					for (int k = 0; k < 2; k++) {
						float w = k == 0 ? w_a : w_b;

						if (w <= 0.0) continue;

						FoamPhase ph;
						if (k == 0) ph = A; else ph = B;
						FoamFroth q = foam_froth(ph, foam_share(fine, w, ph.same), closed_T, faa, fsoft);

						if (k == 0 || w_a <= 0.0 || q.cover > f.cover) f = q;
					}

					float near = 1.0 - grain;
					// the micro's white and pit are shares of the pixel at the mean cover, here the cover is none or all
					float k = f.cover / fine;
					float pit = m.pit + m.white * f.pit;
					m.white = lerp(m.white, k * m.white * (1.0 - f.pit), near);
					m.pit = lerp(m.pit, k * pit, near);
					tilt = f.d * f.tilt * 0.45 * near * (1.0 - f.pit);
					cap = f.d * f.tilt_sun;
					o.froth = near * f.cover * (1.0 - f.pit) * (1.0 - blur);
					o.froth_gloss = 0.56 * foam_FROTH_BUBBLE / px;
					// the crease is about 0.3 on the average, so the foam keeps its brightness
					o.crease = 1.0 - 0.5 * near * (f.crease - 0.3) * (1.0 - f.pit);
				}

				o.white = lerp(m.white, o.white, blur);
				o.film = lerp(m.film, o.film, blur);
				o.pit = lerp(m.pit, o.pit, blur);
				o.dim = lerp(m.dim, o.dim, blur);
				// domes on thin foam, hollows in closed foam
				float cup = 1.0 - 2.0 * closed_T;
				micro = lerp(-r.d * foam_cap_slope(m.edge) * cup, micro, blur);
				// crumbs, and the bubbles under the fine foam: their shoulders bulge, in closed foam it dips into the hollows
				o.slope -= r.d * (r.buried * 0.06 * cup + m.crumb * foam_cap_slope(m.edge) * 0.35) * (1.0 - blur);
				o.height += max(r.h - foam_level(T) * r.top, 0.0) * foam_RAFT_HEIGHT;
				o.gloss = 0.34 * foam_RAFT_BUBBLE / px * (1.0 - blur);
			}

			// large bubbles. They stay round when the flow draws the foam out, but strong shear tears half of them
			float many = lerp(0.07, 0.23, exposed) * smoothstep(0.06, 0.4, T) * lerp(1.0, 0.5, smoothstep(3.0, 6.0, p.ratio));
			float solid = smoothstep(0.5, 1.0, T);
			float hazy = smoothstep(0.0035, 0.011, px);

			if (hazy < 1.0 && many > 0.0) {
				FoamDome e;
				e.d = float2(0.0);
				e.radius = 0.0;
				e.inside = 0.0;
				e.n = float3(0.0, 1.0, 0.0);
				e.h = 0.0;
				e.seed = 0.0;

				[loop]
				for (int k = 0; k < 2; k++) {
					float w = k == 0 ? w_a : w_b;

					if (w <= 0.0) continue;

					FoamPhase ph;
					if (k == 0) ph = A; else ph = B;
					FoamDome q = foam_dome(ph, many * lerp(w, 1.0, ph.same) * ph.seam, i);

					if (q.inside > e.inside || e.radius == 0.0) e = q;
				}

				if (e.radius > 0.0) {
					float inside = e.inside * (1.0 - hazy);
					// the outline is the one this view sees, not the circle the bubble meets the foam in
					float facing = clamp(dot(e.n, i.view), 0.0, 1.0);
					float edge = min(sqrt(1.0 - facing * facing) / 0.95, 1.0);
					float3 part = foam_bubble_large(edge, dot(e.n.xz, i.sun.xz) / max(length(e.n.xz), 0.05), solid);
					o.white *= 1.0 - inside * (part.x + part.y + part.z);
					o.film = lerp(o.film, part.x, inside);
					o.dim = lerp(o.dim, part.z, inside);
					o.pit = lerp(o.pit, part.y * solid, inside);
					micro = lerp(micro, -e.n.xz / e.n.y, inside);
					o.slope = lerp(o.slope, macro_slope * 0.3, inside);
					o.height += inside * e.h * e.radius;
					o.gloss = lerp(o.gloss, e.radius / px, inside);
					// their films are about a micrometre thin, thinner towards the top where they drain, and swirl slowly
					float thick = lerp(0.35, 1.6, e.seed) * (1.0 - 0.45 * smoothstep(0.1, 0.75, e.h)) + 0.12 * sin(i.time * 0.8 + 7.0 * (e.d.x - 0.6 * e.d.y) + 6.2832 * e.seed);
					o.tint = lerp(o.tint, foam_iridescence(max(thick, 0.05), facing), inside);
					o.mirror = inside * (part.x + part.y) * (1.0 - solid * 0.5);
					// the shadow the dome throws on the foam around it: a film throws little, most of the light goes through
					float3 c = float3(-e.d.x, -foam_DOME_SINK, -e.d.y);
					float along = dot(c, i.sun);
					float miss = sqrt(max(dot(c, c) - along * along, 0.0));
					float thrown = (1.0 - inside) * (1.0 - hazy) * step(0.0, along) * (1.0 - smoothstep(0.7, 1.15, miss));
					o.shadow *= 1.0 - 0.12 * thrown;
					o.dim += 0.05 * thrown * max(1.0 - o.white - o.film - o.pit - o.dim, 0.0);
				}
			}

			float area = many * foam_DOME_COVER * hazy;
			o.white *= 1.0 - area;
			o.dim *= 1.0 - area;
			o.pit = lerp(o.pit, 0.5 * solid, area);
			o.film = lerp(o.film, 0.5, area);
			o.film_slope = o.slope + micro;
			o.froth_slope = o.slope - cap;
			o.slope -= tilt;
			// glints of the bubbles smaller than a pixel, each kind where it can no longer be made out. Caps reach about 64
			// degrees from upright and neighbours hide what lies lower: with a low sun behind the eye the round bubbles
			// give no glints at all, only the flat films do
			float3 hv = normalize(i.sun + i.view);
			float seen = smoothstep(0.42, 0.62, hv.y);

			if (i.sun.y > 0.0) {
				float raft_share = alive * (1.0 - 0.8 * closed_T) * blur;
				float froth_share = fine * grain * (1.0 - area);
				float dome_share = many * foam_DOME_COVER * hazy;
				float facets = foam_FACETS * closed_T * grain * (1.0 - area);
				// the half vector against the foam's own slope
				float3 nf = normalize(float3(-o.slope.x, 1.0, -o.slope.y));
				float hc = max(dot(hv, nf), 1e-3);
				float2 hs = (hv.xz - nf.xz * hc) / hc;
				float g = 0.0;

				[loop]
				for (int k = 0; k < 2; k++) {
					float w = k == 0 ? w_a : w_b;

					if (w <= 0.0) continue;

					FoamPhase ph;
					if (k == 0) ph = A; else ph = B;
					g += w * foam_glitters(ph, froth_share, raft_share, dome_share, facets, seen, hs, hc, i.time);
				}

				o.sparkle = g / (4.0 * max(i.view.y, 0.15));
			}

			// seen at a flat angle the walls of many bubbles line up and the veil looks denser
			float open = max(1.0 - o.white - o.pit - o.dim, 1e-3);
			o.film = open * (1.0 - pow(max(1.0 - o.film / open, 0.0), 1.0 + 0.45 * (1.0 / max(i.view.y, 0.18) - 1.0)));
			// its own shadow: does a mound towards the sun stand higher than the sun's line?
			float run = length(i.sun.xz);

			if (T > 0.05 && run > 0.7 && i.sun.y > 0.0) {
				float2 dir = i.sun.xz / run;
				float rise = i.sun.y / run;
				float block = 0.0;
				float here = foam_relief(p.profile.mean - p.profile.spread * p.lace.coarse, p.lace.coarse, lump);
				float texel = sqrt(length(i.dx) * length(i.dy));

				[loop]
				for (int k = 0; k < 2; k++) {
					float s = k == 1 ? 0.055 : 0.020;
					float reach = max(s * 0.45, texel);
					float G = 0.0;

					if (p.k_a > 0.0) G += p.k_a * foam_lace_tap(i.pos_a, foam_mul(i.jac_a, dir * s), p.A.big, reach);
					if (p.k_b > 0.0) G += p.k_b * foam_lace_tap(i.pos_b, foam_mul(i.jac_b, dir * s), p.B.big, reach);

					if (any((p.turn.weights > float2(0.0)))) {
						float2 offset = foam_TURN_SCALE * dir * s;
						G += p.turn.weights.x * foam_lace_tap(p.turn.a, offset, 1.0, reach * foam_TURN_SCALE);
						G += p.turn.weights.y * foam_lace_tap(p.turn.b, offset, 1.0, reach * foam_TURN_SCALE);
					}

					float D = max(i.density + dot(i.density_slope, dir) * s, 0.0);
					FoamProfile q = foam_profile(D, p.lacing);
					block = max(block, smoothstep(-0.10, 0.22, (foam_relief(q.mean - q.spread * G, G, foam_lump(D)) - here) * p.calm / s - rise));
				}

				// foam scatters brightly, a good part of the light finds its way through the mound
				o.shadow *= 1.0 - 0.80 * block;
			}

			// crevices see less sky than crests
			o.occlusion = 1.0 - 0.28 * smoothstep(-1.2, 2.2, p.lace.G) * smoothstep(0.4, 1.0, T) - 0.12 * (1.0 - solid);
			o.coverage = clamp(o.white + o.film + o.pit + o.dim, 0.0, 1.0);
			return o;
		}

		// the light of the foam times how much of the pixel it takes, and that in w. normal is the water or sand under it,
		// view towards the eye, sun_light what the sun gives a face turned to it, sky_light what the open sky gives level
		// ground
		float4 foam_shade(FoamSurface f, float3 normal, float3 view, float3 sun, float3 sun_light, float3 sky_light) {
			if (f.coverage <= 0.0) return float4(0.0);

			float inv = 0.31831;
			float3 sun_e = sun_light * f.shadow;
			// fine foam. Light wanders some millimetres inside it, red the farthest: a soft, faintly warm edge of the shade
			float3 n = normalize(normal - float3(f.slope.x, 0.0, f.slope.y));
			float nl = dot(n, sun);
			float3 direct = 0.5 * (nl + sqrt(nl * nl + float3(0.024, 0.018, 0.013)));
			float3 white = float3(0.66, 0.655, 0.645) * inv * (sun_e * direct + sky_light * (f.occlusion * (0.5 + 0.5 * n.y)));
			// bubble walls: a bright arc towards the sun, the sky's light on the far side
			float3 nf = normalize(normal - float3(f.film_slope.x, 0.0, f.film_slope.y));
			float nlf = max((dot(nf, sun) + 0.15) / 1.15, 0.0);
			float3 sky_f = sky_light * (0.45 + 0.45 * nf.y);
			float3 film = float3(0.55, 0.545, 0.535) * inv * (sun_e * nlf + sky_f);
			// the window of a bubble in thick foam: a hollow, lit through films
			float3 pit = float3(0.26, 0.265, 0.265) * inv * (sun_e * nlf * 0.8 + sky_f * 0.8);
			// the images of the sun in the films. A film mirrors far more at a grazing angle: against a low sun foam glitters
			float3 h = normalize(sun + view);
			float mu = max(view.y, 0.15);
			float rf = foam_film_fresnel(dot(sun, h));
			float3 nfr = normalize(normal - float3(f.froth_slope.x, 0.0, f.froth_slope.y));
			float3 mirrors = foam_spot(nf, h, f.gloss, mu) * (f.film + f.pit) * f.tint + foam_spot(nfr, h, f.froth_gloss, mu) * (f.froth * f.white) + f.sparkle;
			// the clear films of large bubbles mirror the sky as well, most at their rims, in the film's colours
			float3 sheen = foam_film_fresnel(dot(nf, view)) * sky_light * inv * f.tint * f.mirror;
			// a pixel never shows more than four suns in glints, or the spot of a large bubble seen from low would be a firefly
			float3 glint = sun_e * min(rf * mirrors, float3(4.0)) + sheen;
			// the far side of a bubble: hardly more than the sky seen through two films
			float3 dim = float3(0.17, 0.17, 0.165) * inv * (sky_light * 0.8 + sun_e * 0.08);
			return float4(white * (f.white * f.crease) + film * f.film + pit * f.pit + dim * f.dim + glint, f.coverage);
		}
	]]
	):gsub("%$B", block_name)
end

return look
