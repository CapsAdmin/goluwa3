-- Bakes the textures the look of foam is drawn from (foam_look.lua), once, on the gpu. After local_stuff/swash
-- (src/render/foam/foamBake.wgsl). All of them tile:
--   lace      the pattern of holes foam opens into as it thins, as a rank with a normal spread: G, its slope per metre,
--             G squared. Over foam_LACE_TILE metres
--   raft      the small bubbles foam is made of, packed: height, place inside the bubble, when it pops. Over
--             foam_RAFT_TILE metres
--   response  what those bubbles add up to once they are smaller than a pixel, for every thickness (along x) and spread of
--             thickness inside the pixel (along y): white foam, bubble wall, dark window, shaded side
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local look = import("goluwa/render3d/water/foam_look.lua")
local bake = {}
-- texels along a side of the lace and of the raft
bake.SIZE = 1024
local SIZE = bake.SIZE
local BINS = 4096
local LAYERS = {
	-- cells of 6.5 mm, bubbles of 3.4 to 8.6 mm, in clusters
	raft = {
		grid = 120,
		salt = 1,
		tile = 0.78,
		r_min = 0.26,
		r_max = 0.66,
		r_pow = 1.7,
		keep = 0.95,
		contact = 0.80,
		attract = 0.15,
		reach = 0.4,
		roam = 1.6,
		cluster = 0,
		cluster_freq = 8,
		smoothing = 0,
		solid_only = 1,
	},
	-- cells of 2.7 cm, bubbles of 9 to 33 mm. Many to choose from: the drawing shows some of them in each tile
	dome = {
		grid = 52,
		salt = 2,
		tile = 1.4,
		r_min = 0.16,
		r_max = 0.62,
		r_pow = 1.3,
		keep = 0.9,
		contact = 1.0,
		attract = 0.35,
		reach = 0.5,
		roam = 1.2,
		cluster = 0.4,
		cluster_freq = 9,
		smoothing = 0,
		solid_only = 0,
	},
	-- cells of 13 cm, holes of 5 to 38 cm. Groups of holes open together over stretches of about 80 cm, leaving thicker
	-- rafts joined up between them
	lace = {
		grid = 48,
		salt = 3,
		tile = 6.4,
		r_min = 0.20,
		r_max = 1.45,
		r_pow = 2.2,
		keep = 1,
		contact = 0.97,
		attract = 0.1,
		reach = 0.3,
		roam = 1.2,
		cluster = 0.4,
		cluster_freq = 8,
		smoothing = 12,
		solid_only = 0,
	},
}
local FIELDS = {
	{"discs_in", "uint64_t"},
	{"discs_out", "uint64_t"},
	{"raw_in", "uint64_t"},
	{"raw_out", "uint64_t"},
	{"bins", "uint64_t"},
	{"cdf", "uint64_t"},
	{"curve", "uint64_t"},
	{"grid", "int"},
	{"size", "int"},
	{"salt", "int"},
	{"tile", "float"},
	{"r_min", "float"},
	{"r_max", "float"},
	{"r_pow", "float"},
	{"keep", "float"},
	{"contact", "float"},
	{"attract", "float"},
	{"reach", "float"},
	{"roam", "float"},
	{"cluster", "float"},
	{"cluster_freq", "float"},
	{"smoothing", "float"},
	{"solid_only", "float"},
}
local COMMON = [[
	static const uint BINS = ]] .. BINS .. [[u;
	// how far thick foam runs ahead of thin foam, metres for each unit of G
	static const float SKEW = 0.020;

	struct Cells_t { float4 c[]; }; typealias Cells = Ptr<Cells_t>;
	struct Floats_t { float f[]; }; typealias Floats = Ptr<Floats_t>;
	struct Uints_t { uint d[]; }; typealias Uints = Ptr<Uints_t>;

	uint3 pcg(uint3 v) {
		uint3 x = v * 1664525u + 1013904223u;
		x.x += x.y * x.z; x.y += x.z * x.x; x.z += x.x * x.y;
		x ^= x >> 16u;
		x.x += x.y * x.z; x.y += x.z * x.x; x.z += x.x * x.y;
		return x;
	}

	float3 rand3(uint2 c, uint key) {
		return float3(pcg(uint3(c, key + uint(compute.salt) * 7919u)) >> 8u) / 16777216.0;
	}

	// gradient noise that repeats after a whole number of cells, about -1 to 1
	float noise(float2 p, int period, uint key) {
		float2 c = floor(p);
		float2 f = p - c;
		float2 w = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
		float s = 0.0;

		for (int k = 0; k < 4; k++) {
			int2 o = int2(k & 1, k >> 1);
			int2 cell = (int2(c) + o + period * 64) % period;
			float a = rand3(uint2(cell), key).x * 6.2831853;
			float g = dot(float2(cos(a), sin(a)), f - float2(o));
			float2 u = lerp(1.0 - w, w, float2(o));
			s += g * u.x * u.y;
		}

		return s * 1.55;
	}

	// one disc for each cell of a grid: its middle in cells, its radius in cells (none is 0), a random number
	uint disc_index(int2 c) {
		int g = compute.grid;
		int2 w = ((c % g) + g) % g;
		return uint(w.y * g + w.x);
	}

	// what brings a disc found through the wrapped index next to the cell asked for
	float2 disc_shift(int2 c) {
		float g = float(compute.grid);
		return floor(float2(c) / g) * g;
	}

	float4 raw_at(int2 c) {
		int n = compute.size;
		int2 w = ((c % n) + n) % n;
		return Cells(compute.raw_in).c[w.y * n + w.x];
	}

	float rank_of(float v) {
		float x = clamp(v, 0.0, 0.99999) * float(BINS);
		uint i = uint(x);
		return lerp(Floats(compute.cdf).f[i], Floats(compute.cdf).f[i + 1u], x - float(i));
	}

	// the inverse of the normal distribution, near enough for a texture
	float probit(float u) {
		float p = clamp(u, 0.0005, 0.9995);
		float q = min(p, 1.0 - p);
		float t = sqrt(-2.0 * log(q));
		float z = t - (2.515517 + 0.802853 * t + 0.010328 * t * t) / (1.0 + 1.432788 * t + 0.189269 * t * t + 0.001308 * t * t * t);
		return p < 0.5 ? -z : z;
	}
]]
local SHADERS = {
	-- discs of many sizes, one to a cell
	seed = [[
		void main() {
			int2 id = int2(thread_id.xy);

			if (any((id >= int2(compute.grid)))) return;

			float3 a = rand3(uint2(id), 11u);
			float3 b = rand3(uint2(id), 23u);
			// neighbours in a lucky place tend to live together
			float cl = 0.5 + 0.5 * noise((float2(id) + 0.5) * compute.cluster_freq / float(compute.grid), int(compute.cluster_freq), 5u);
			bool alive = b.x < compute.keep * lerp(1.0, 2.0 * cl * cl * 1.6, compute.cluster);
			float r = compute.r_min + (compute.r_max - compute.r_min) * pow(a.z, compute.r_pow);
			Cells(compute.discs_out).c[id.y * compute.grid + id.x] = float4(float2(id) + 0.5 + (a.xy - 0.5) * 0.95, alive ? r : 0.0, b.y);
		}
	]],
	-- which push each other into a packing, the way bubbles pack on water
	relax = [[
		void main() {
			int2 id = int2(thread_id.xy);

			if (any((id >= int2(compute.grid)))) return;

			int i = id.y * compute.grid + id.x;
			float4 me = Cells(compute.discs_in).c[i];

			if (me.z <= 0.0) {
				Cells(compute.discs_out).c[i] = me;
				return;
			}

			float2 push = float2(0.0);

			for (int y = -3; y <= 3; y++) {
				for (int x = -3; x <= 3; x++) {
					if (x == 0 && y == 0) continue;

					int2 c = id + int2(x, y);
					float4 o = Cells(compute.discs_in).c[disc_index(c)];

					if (o.z <= 0.0) continue;

					float2 d = me.xy - (o.xy + disc_shift(c));
					float l = max(length(d), 1e-4);
					float touch = (me.z + o.z) * compute.contact;
					float share = o.z * o.z / (me.z * me.z + o.z * o.z);

					if (l < touch) {
						push += d / l * (touch - l) * share;
					} else if (l < touch + compute.reach) {
						push -= d / l * compute.attract * min(l - touch, 0.15) * share;
					}
				}
			}

			float2 home = float2(id) + 0.5;
			float2 p = me.xy + clamp(push * 0.55, float2(-0.25), float2(0.25));
			Cells(compute.discs_out).c[i] = float4(home + clamp(p - home, float2(-compute.roam), float2(compute.roam)), me.zw);
		}
	]],
	-- the last overlaps go: of two discs that still touch too much, the smaller gives way
	separate = [[
		void main() {
			int2 id = int2(thread_id.xy);

			if (any((id >= int2(compute.grid)))) return;

			int i = id.y * compute.grid + id.x;
			float4 own = Cells(compute.discs_in).c[i];
			float4 me = own;

			if (me.z > 0.0) {
				for (int y = -3; y <= 3; y++) {
					for (int x = -3; x <= 3; x++) {
						int2 c = id + int2(x, y);
						int k = int(disc_index(c));
						float4 o = Cells(compute.discs_in).c[k];

						if (o.z <= 0.0 || k == i || o.z < own.z || (o.z == own.z && k < i)) continue;

						me.z = min(me.z, length(me.xy - o.xy - disc_shift(c)) * 0.985 - o.z);
					}
				}

				if (me.z < compute.r_min * 0.7) me.z = 0.0;
			}

			Cells(compute.discs_out).c[i] = me;
		}
	]],
	-- the large bubbles, few and apart: the way from the bubble's middle and how far inside its edge, both in millimetres
	-- and both exact between texels, so that the edge stays sharp however near the eye is, and when it pops
	raster_dome = [[
		void main() {
			int2 id = int2(thread_id.xy);

			if (any((id >= int2(compute.size)))) return;

			float g = float(compute.grid);
			float2 p = (float2(id) + 0.5) / float(compute.size) * g;
			int2 cell = int2(floor(p));
			float mm = compute.tile / g * 1000.0;
			float best = -1e9;
			float2 bd = float2(0.0);
			float2 bc = float2(0.0);
			float bw = 0.0;

			for (int y = -3; y <= 3; y++) {
				for (int x = -3; x <= 3; x++) {
					int2 c = cell + int2(x, y);
					float4 o = Cells(compute.discs_in).c[disc_index(c)];

					if (o.z <= 0.0) continue;

					float2 d = p - o.xy - disc_shift(c);
					// each tile shows its own choice of them, and a bubble on the border would be cut in half
					float2 at = frac(o.xy / g) * g;

					if (any((at < float2(o.z * 1.1))) || any((at > float2(g - o.z * 1.1)))) continue;

					float q = o.z - length(d);

					if (q > best) {
						best = q;
						bd = d;
						bw = o.w;
						bc = o.xy;
					}
				}
			}

			// neighbours share most of their luck, so pairs and short chains come and go together
			float luck = frac(noise(frac(bc / g) * 17.0, 17, 29u) * 1.7 + bw * 0.28);
			out_dome[id] = float4(bd * mm, max(best, -1.0) * mm, luck);
		}
	]],
	-- the small bubbles: height, where in the bubble (its edge is the unit circle), and when it pops, yet to be ranked
	raster_raft = [[
		void main() {
			int2 id = int2(thread_id.xy);

			if (any((id >= int2(compute.size)))) return;

			float g = float(compute.grid);
			float2 p = (float2(id) + 0.5) / float(compute.size) * g;
			int2 cell = int2(floor(p));
			float best = -1e9;
			float2 bd = float2(0.0);
			float br = 1.0;
			float2 bc = float2(0.0);
			float bw = 0.0;

			for (int y = -3; y <= 3; y++) {
				for (int x = -3; x <= 3; x++) {
					int2 c = cell + int2(x, y);
					float4 o = Cells(compute.discs_in).c[disc_index(c)];

					if (o.z <= 0.0) continue;

					float2 ctr = o.xy + disc_shift(c);
					float2 d = p - ctr;
					float q = o.z * o.z - dot(d, d);

					if (q > best) {
						best = q;
						bd = d;
						br = o.z;
						bc = ctr;
						bw = o.w;
					}
				}
			}

			float rho = length(bd) / br;
			float2 n = bd / br;

			if (rho > 1.0) {
				n = n / rho;
				rho = 1.0;
			}

			// a round cap that stands 0.62 radii over the circle it meets the water in
			float R = 1.116;
			float cap = (sqrt(max(R * R - rho * rho, 0.0)) - (R - 0.62)) / 0.62;
			float h = max(cap, 0.0) * br / compute.r_max;
			// bubbles pop in patches: neighbours share part of their luck, at two sizes
			float2 uv = bc / g;
			float patchy = noise(uv * 26.0, 26, 31u) + noise(uv * 71.0, 71, 37u) * 0.8;
			// small ones go first: the pressure in them drives their air into larger neighbours
			float order = bw + patchy * 0.62 - (br - compute.r_min) / (compute.r_max - compute.r_min) * 0.45;
			Cells(compute.raw_out).c[id.y * compute.size + id.x] = float4(h, n, order * 0.26 + 0.37);
		}
	]],
	-- foam on moving water opens round holes of very different sizes, and what is left between them is the lace. This is
	-- the smooth distance to the nearest holes: most in the knots where three holes meet, which last longest, least in the
	-- middle of big holes
	raster_lace = [[
		void main() {
			int2 id = int2(thread_id.xy);

			if (any((id >= int2(compute.size)))) return;

			float g = float(compute.grid);
			float2 uv = (float2(id) + 0.5) / float(compute.size);
			float2 p = uv * g;
			// the water's churning bends the outlines. Whole numbers to a tile, so that it still tiles
			float f0 = round(g * 0.42);
			float f1 = round(g * 0.95);
			float f2 = round(g * 2.3);
			p += float2(noise(uv * f0, int(f0), 41u), noise(uv * f0, int(f0), 43u)) * 0.46;
			p += float2(noise(uv * f1, int(f1), 47u), noise(uv * f1, int(f1), 53u)) * 0.24;
			p += float2(noise(uv * f2, int(f2), 59u), noise(uv * f2, int(f2), 61u)) * 0.07;
			int2 cell = int2(floor(p));
			float sharp = compute.smoothing;
			float acc = 0.0;

			for (int y = -3; y <= 3; y++) {
				for (int x = -3; x <= 3; x++) {
					int2 c = cell + int2(x, y);
					uint k = disc_index(c);
					float4 o = Cells(compute.discs_in).c[k];

					if (o.z <= 0.0) continue;

					float3 shape = rand3(uint2(k, 97u), 83u);
					float2 d = p - o.xy - disc_shift(c);
					// longer one way than the other
					float a = shape.x * 3.14159265;
					float2 e = float2(cos(a), sin(a));
					d += e * dot(d, e) * (1.0 / (1.0 + 0.6 * shape.y) - 1.0);
					// each hole is a soft bowl. Big holes open earlier, and a weak one stays shallow and keeps a veil of bubbles
					// long after its neighbours are clear
					float s = (length(d) - o.z) / (0.55 + 0.45 * o.z);
					acc += exp(-(s < 0.0 ? s * lerp(0.22, 1.0, smoothstep(0.30, 0.62, shape.z)) : s) * sharp);
				}
			}

			float v = -log(max(acc, 1e-12)) / sharp;
			// the mesh changes slowly: some stretches keep a veil, others tear open
			float s0 = round(g * 0.16);
			float s1 = round(g * 0.34);
			v += noise(uv * s0, int(s0), 67u) * 0.13 + noise(uv * s1, int(s1), 71u) * 0.12;
			// knots and weak links along the threads
			float l0 = round(g * 1.25);
			float l1 = round(g * 2.4);
			v += noise(uv * l0, int(l0), 101u) * 0.13 + noise(uv * l1, int(l1), 103u) * 0.075;
			// ragged edges
			float r0 = round(g * 4.6);
			float r1 = round(g * 9.7);
			v += noise(uv * r0, int(r0), 73u) * 0.040 + noise(uv * r1, int(r1), 79u) * 0.016;
			Cells(compute.raw_out).c[id.y * compute.size + id.x] = float4(0.0, 0.0, 0.0, 0.5 - v * 0.22);
		}
	]],
	-- how many texels have each value, so that a threshold can mean a share of the ground
	histogram = [[
		void main() {
			int2 id = int2(thread_id.xy);

			if (any((id >= int2(compute.size)))) return;

			float4 t = Cells(compute.raw_in).c[id.y * compute.size + id.x];

			if (compute.solid_only > 0.5 && t.x <= 0.0) return;

			InterlockedAdd(Uints(compute.bins).d[uint(clamp(t.w, 0.0, 0.99999) * float(BINS))], 1u);
		}
	]],
	cumulate = [[
		void main() {
			if (any((thread_id.xy != uint2(0u)))) return;

			Uints bins = Uints(compute.bins);
			uint total = 0u;

			for (uint i = 0u; i < BINS; i++) total += bins.d[i];

			uint run = 0u;

			for (uint i = 0u; i < BINS; i++) {
				run += bins.d[i];
				bins.d[i] = run;
			}

			// averaged over the bins around: the noise of the count would show as contour lines in the relief
			int w = 48;

			for (int i = 0; i <= int(BINS); i++) {
				float sum = 0.0;

				for (int k = -w; k <= w; k++) {
					int j = i + k - 1;
					sum += j < 0 ? 0.0 : float(bins.d[clamp(j, 0, int(BINS) - 1)]);
				}

				Floats(compute.cdf).f[i] = sum / float(2 * w + 1) / float(max(total, 1u));
			}
		}
	]],
	finish_raft = [[
		void main() {
			int2 id = int2(thread_id.xy);

			if (any((id >= int2(compute.size)))) return;

			float4 t = Cells(compute.raw_in).c[id.y * compute.size + id.x];
			float4 done = float4(t.x, t.yz * 0.5 + 0.5, rank_of(t.w));
			Cells(compute.raw_out).c[id.y * compute.size + id.x] = done;
			out_raft[id] = done;
		}
	]],
	-- the rank of the lace as a normal one, steepened the way a wave steepens (towards +y): thick foam is pushed ahead, so
	-- ridges have a crisp leading edge and fade into a veil behind it
	rank_lace = [[
		float lace_rank(float2 p) {
			int2 c = int2(floor(p));
			float a = raw_at(c).w;
			float b = raw_at(c + int2(0, 1)).w;
			return probit(rank_of(lerp(a, b, frac(p.y))));
		}

		void main() {
			int2 id = int2(thread_id.xy);

			if (any((id >= int2(compute.size)))) return;

			float2 p = float2(id);
			float reach = SKEW * float(compute.size) / compute.tile;
			float G = lace_rank(p);

			// low G is thick foam, carried further: G = field(y + reach * G), by damped steps
			for (int k = 0; k < 6; k++) G = lerp(G, lace_rank(float2(p.x, p.y + reach * clamp(G, -2.5, 2.5))), 0.7);

			Cells(compute.raw_out).c[id.y * compute.size + id.x] = float4(G);
		}
	]],
	-- G with mean 0 and deviation 1, its slope per metre, and its square
	finish_lace = [[
		void main() {
			int2 c = int2(thread_id.xy);

			if (any((c >= int2(compute.size)))) return;

			float k = float(compute.size) / compute.tile;
			float mean = 0.0;

			for (int j = -1; j <= 1; j++) {
				for (int i = -1; i <= 1; i++) mean += raw_at(c + int2(i, j)).x * float((2 - abs(i)) * (2 - abs(j))) / 16.0;
			}

			// the slope is taken over a wider window, about 1.5 cm: mounds are smooth though their outline is ragged
			float2 g = float2(0.0);
			float spread = 0.015 * k / 2.0;
			int step = max(1, int(round(spread * 0.5)));
			float norm = 0.0;

			for (int j = -5; j <= 5; j++) {
				for (int i = -5; i <= 5; i++) {
					float2 d = float2(float(i), float(j)) * float(step);
					float w = exp(-0.5 * dot(d, d) / (spread * spread));
					g += raw_at(c + int2(i, j) * step).x * d * w;
					norm += 0.5 * dot(d, d) * w;
				}
			}

			out_lace[c] = float4(mean, g / norm * k, mean * mean);
		}
	]],
	-- what the bubbles add up to when they are smaller than a pixel: the drawing's own function averaged over the raft, a
	-- row of threads to each thickness, each averaging its own share of the raft
	respond = [[
		void main() {
			int2 id = int2(thread_id.xy);

			if (any((id >= int2(64)))) return;

			float T = lerp(foam_T_MIN, foam_T_MAX, float(id.y) / 63.0);
			float soft = 0.03;
			float alive = foam_alive(T, 0.36);
			float4 sum = float4(0.0);
			uint n = 1024u;

			for (uint k = 0u; k < n; k++) {
				uint3 r = pcg(uint3(k, uint(id.x), 5u)) % uint3(uint(compute.size), uint(compute.size), 7u);
				float4 t = Cells(compute.raw_in).c[r.y * uint(compute.size) + r.x];
				float2 m = t.yz * 2.0 - 1.0;
				float e = smoothstep(-soft, soft, alive * (1.0 + 2.0 * soft) - soft - t.w);
				float top = t.x / max(foam_cap(length(m)), 0.08) * e;
				// arcs and shaded sides depend on where the sun is: a low one stands for all
				FoamMicro o = foam_micro(t.x * e, top, T, m.x / max(length(m), 0.05) * 0.92, t.w, 0.0, 0.25);
				sum += float4(o.white, o.film, o.pit, o.dim);
			}

			Cells(compute.curve).c[id.y * 64 + id.x] = sum / float(n);
		}
	]],
	respond_table = [[
		float4 curve_at(float T) {
			float x = clamp((T - foam_T_MIN) / (foam_T_MAX - foam_T_MIN), 0.0, 1.0) * 63.0;
			uint i = min(uint(x), 62u);
			float4 a = float4(0.0);
			float4 b = float4(0.0);

			for (uint k = 0u; k < 64u; k++) {
				a += Cells(compute.curve).c[i * 64u + k];
				b += Cells(compute.curve).c[(i + 1u) * 64u + k];
			}

			return lerp(a, b, x - float(i)) / 64.0;
		}

		void main() {
			int2 id = int2(thread_id.xy);

			if (id.x >= 64 || id.y >= 16) return;

			float T = lerp(foam_T_MIN, foam_T_MAX, float(id.x) / 63.0);
			float spread = foam_SPREAD_MAX * float(id.y) / 15.0;
			float4 sum = float4(0.0);
			float total = 0.0;

			for (int k = -8; k <= 8; k++) {
				float z = float(k) * 0.3;
				float w = exp(-0.5 * z * z);
				sum += curve_at(T + z * spread) * w;
				total += w;
			}

			out_response[id] = sum / total;
		}
	]],
}
local IMAGES = {
	finish_raft = {{Name = "out_raft", Format = "rgba8"}},
	finish_lace = {{Name = "out_lace", Format = "rgba16f"}},
	raster_dome = {{Name = "out_dome", Format = "rgba16f"}},
	respond_table = {{Name = "out_response", Format = "rgba16f"}},
}
local params = {}

local function write(self, block)
	for _, field in ipairs(FIELDS) do
		local name = field[1]
		local value = params[name]

		if field[2] == "uint64_t" then
			block[name] = value and value:GetDeviceAddress() or 0
		else
			block[name] = value or 0
		end
	end
end

local function pipeline(name)
	local block = {Write = write}

	for i, field in ipairs(FIELDS) do
		block[i] = field
	end

	return EasyPipelineCompute.New{
		Name = "foam_bake_" .. name,
		LocalSize = {x = 8, y = 8, z = 1},
		StorageImages = IMAGES[name],
		Block = block,
		Shader = COMMON .. look.LIBRARY .. SHADERS[name],
	}
end

local function buffer(bytes, label)
	return render.CreateBuffer{
		byte_size = bytes,
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
		memory_property = {"device_local"},
		label = label,
	}
end

local function texture(width, height, format, mips)
	return Texture.New{
		width = width,
		height = height,
		format = format,
		mip_map_levels = mips and math.floor(math.log(width, 2)) + 1 or 1,
		image = {usage = {"storage", "sampled", "transfer_src", "transfer_dst"}},
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			mipmap_mode = "linear",
			wrap_s = mips and "repeat" or "clamp_to_edge",
			wrap_t = mips and "repeat" or "clamp_to_edge",
			anisotropy = mips and 8 or nil,
		},
	}
end

-- bake.lace, bake.raft and bake.response, once this has been called with a command buffer to bake them in
function bake.Update(cmd)
	if bake.lace then
		-- what the bake handed itself is let go once its commands have run
		if bake.kept then
			bake.age = (bake.age or 0) + 1

			if bake.age > 8 then bake.kept = nil end
		end

		return
	end

	local pipelines = {}

	for name in pairs(SHADERS) do
		pipelines[name] = pipeline(name)
	end

	local slot = render.GetCurrentFrame() or 1
	local lace = texture(SIZE, SIZE, "r16g16b16a16_sfloat", true)
	local raft = texture(SIZE, SIZE, "r8g8b8a8_unorm", true)
	local response = texture(64, 16, "r16g16b16a16_sfloat", false)
	local dome = texture(SIZE, SIZE, "r16g16b16a16_sfloat", true)
	-- kept until the frame's commands have run: the buffers the passes hand each other
	local kept = {}

	local function keep(bytes, label)
		local made = buffer(bytes, label)
		kept[#kept + 1] = made
		cmd:FillBuffer(made, 0, made:GetSize(), 0)
		return made
	end

	local function run(name, count_x, count_y)
		cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
		pipelines[name]:Dispatch(cmd, math.ceil(count_x / 8), math.ceil((count_y or count_x) / 8), 1, slot)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
	end

	local function layer(values)
		for name in pairs(params) do
			params[name] = nil
		end

		for name, value in pairs(values) do
			params[name] = value
		end

		params.size = SIZE
	end

	-- discs pushed into a packing
	local function pack(grid, steps)
		local a, b = keep(grid * grid * 16, "foam discs"), keep(grid * grid * 16, "foam discs")
		params.discs_out = a
		run("seed", grid)

		for _ = 1, steps do
			params.discs_in, params.discs_out = a, b
			run("relax", grid)
			a, b = b, a
		end

		params.discs_in = a
	end

	-- the ranks of a field's w
	local function rank(field)
		params.raw_in = field
		params.bins = keep(BINS * 4, "foam bins")
		params.cdf = keep((BINS + 1) * 4, "foam ranks")
		run("histogram", SIZE)
		run("cumulate", 1)
	end

	local function finish(name, image, target, mips)
		pipelines[name]:BindStorageImage(cmd, slot, image, target)
		run(name, target:GetWidth(), target:GetHeight())
		render.TransitionResourceFrom(
			target,
			"shader_read_only_optimal",
			{
				cmd = cmd,
				srcStage = "compute",
				dstStage = "all_commands",
				srcAccess = "shader_write",
				dstAccess = "shader_read",
			}
		)

		if mips then
			target:GenerateMipmaps(
				"shader_read_only_optimal",
				{cmd = cmd, src_stage = "compute", dst_stage = "compute"}
			)
		end
	end

	-- the raft, and what its bubbles add up to
	layer(LAYERS.raft)
	pack(LAYERS.raft.grid, 24)
	local raft_raw = keep(SIZE * SIZE * 16, "foam raft raw")
	local raft_done = keep(SIZE * SIZE * 16, "foam raft")
	params.raw_out = raft_raw
	run("raster_raft", SIZE)
	rank(raft_raw)
	params.raw_out = raft_done
	finish("finish_raft", "out_raft", raft, true)
	params.raw_in = raft_done
	params.curve = keep(64 * 64 * 16, "foam response curve")
	run("respond", 64)
	finish("respond_table", "out_response", response, false)
	-- the large bubbles
	layer(LAYERS.dome)
	pack(LAYERS.dome.grid, 60)
	params.discs_out = keep(LAYERS.dome.grid * LAYERS.dome.grid * 16, "foam discs")
	run("separate", LAYERS.dome.grid)
	params.discs_in = params.discs_out
	finish("raster_dome", "out_dome", dome, true)
	-- the lace
	layer(LAYERS.lace)
	pack(LAYERS.lace.grid, 60)
	local lace_raw = keep(SIZE * SIZE * 16, "foam lace raw")
	local lace_ranked = keep(SIZE * SIZE * 16, "foam lace ranked")
	params.raw_out = lace_raw
	run("raster_lace", SIZE)
	rank(lace_raw)
	params.raw_out = lace_ranked
	run("rank_lace", SIZE)
	params.raw_in = lace_ranked
	finish("finish_lace", "out_lace", lace, true)
	bake.lace, bake.raft, bake.response, bake.dome = lace, raft, response, dome
	bake.kept = kept
end

return bake
