local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local blades = import("lua/blades/blades.lua")
local forge = import("lua/blades/forge.lua")
-- a scythe whose cutting edge is only light, held by a crescent of black plating
blades.AddGenerator(
	"reaper",
	{
		category = "blade",
		defaults = {part = "body"},
		build = function(config)
			local steel, plate, ceramic, grip, energy = MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New()
			local shaft = forge.FlowUV(-0.4, 1.3)

			local function flow(along, width, height)
				return 0.7 - width * 0.6 + (along - 1) * 0.2, 0.5 + height
			end

			forge.Rod(
				plate,
				{
					{-0.40, 0, 0, 0.0120},
					{-0.36, 0, 0, 0.0170},
					{-0.10, 0, 0, 0.0150},
					{0.20, 0, 0, 0.0150},
					{0.70, 0, 0, 0.0165},
					{0.96, 0, 0, 0.0210},
					{1.08, 0, 0, 0.0260},
				},
				8
			)
			forge.Rod(grip, {{-0.075, 0, 0, 0.0175}, {0.03, 0, 0, 0.0195}, {0.165, 0, 0, 0.0175}}, 10)

			for _, along in ipairs{-0.35, -0.085, 0.175, 0.46, 0.74} do
				forge.Rod(
					steel,
					{
						{along - 0.014, 0, 0, 0.0185},
						{along - 0.008, 0, 0, 0.0230},
						{along + 0.008, 0, 0, 0.0230},
						{along + 0.014, 0, 0, 0.0185},
					},
					8
				)
				forge.Torus(energy, along, 0.0222, 0.0022, 0.0022, 12, 0, 360, shaft)
			end

			forge.Plate(
				energy,
				{
					forge.Strip{{0.50, 0, 0.0008}, {0.56, 0, 0.0028}, {0.90, 0, 0.0028}, {0.96, 0, 0.0008}},
				},
				{Thickness = 0.042, UV = shaft}
			)
			forge.Shard(steel, -0.450, 0, 0, 180, 0.130, 0.0150)
			-- the crescent: its back is the plating, its inside the edge
			local back = forge.Curve({1.215, 0.055}, {1.420, -0.400}, {0.780, -0.860}, 20)
			local front = forge.Curve({0.800, -0.820}, {1.270, -0.420}, {1.060, -0.020}, 20)
			forge.Plate(
				plate,
				{forge.Join(back, front)},
				{
					Thickness = 0.030,
					Edge = 0.008,
					Bevel = 0.012,
					Taper = function(along)
						return 0.35 + 0.65 * math.smoothstep(0.78, 1.10, along)
					end,
				}
			)
			local seam = forge.Curve({0.802, -0.815}, {1.268, -0.420}, {1.062, -0.030}, 20)
			local edge = forge.Curve({1.020, -0.060}, {1.170, -0.420}, {0.735, -0.900}, 20)

			for i, p in ipairs(seam) do
				p[3] = 0.012
			end

			for i, p in ipairs(edge) do
				p[3] = 0.018
			end

			forge.Plate(
				steel,
				{forge.Join(seam, edge)},
				{Thickness = 0.014, Edge = 0.0012, Bevel = 0.004}
			)
			local glow = forge.Curve({1.018, -0.064}, {1.166, -0.420}, {0.728, -0.908}, 24)
			local line = forge.Curve({1.072, -0.040}, {1.262, -0.420}, {0.815, -0.805}, 24)

			for i, p in ipairs(glow) do
				p[3] = 0.0032 * math.sin((i - 1) / 24 * math.pi) ^ 0.5 + 0.0004
				line[i][3] = 0.0030 * math.sin((i - 1) / 24 * math.pi) ^ 0.5 + 0.0004
			end

			forge.Plate(energy, {forge.Strip(glow)}, {Thickness = 0.005, UV = flow})
			forge.Plate(energy, {forge.Strip(line)}, {Thickness = 0.026, UV = flow})

			for i = 0, 5 do
				local t = 0.20 + i * 0.12
				local s = 1 - t
				local a = s * s * 1.215 + 2 * s * t * 1.420 + t * t * 0.780
				local w = s * s * 0.055 + 2 * s * t * -0.400 + t * t * -0.860
				local da = 2 * s * (1.420 - 1.215) + 2 * t * (0.780 - 1.420)
				local dw = 2 * s * (-0.400 - 0.055) + 2 * t * (-0.860 + 0.400)
				local length = math.sqrt(da * da + dw * dw)
				da, dw = da / length, dw / length
				local na, nw = -dw, da
				local size = 0.060 - i * 0.006
				-- fins that float off the back of it
				forge.Plate(
					i % 2 == 0 and ceramic or steel,
					{
						{
							{a + na * 0.012 - da * size * 0.7, w + nw * 0.012 - dw * size * 0.7},
							{a + na * 0.012 + da * size * 0.5, w + nw * 0.012 + dw * size * 0.5},
							{a + na * size * 0.95 + da * size * 1.1, w + nw * size * 0.95 + dw * size * 1.1},
						},
					},
					{Thickness = 0.013, Edge = 0.002, Bevel = 0.005}
				)
			end

			forge.Plate(
				ceramic,
				{
					{
						{1.000, -0.036},
						{1.030, -0.085},
						{1.120, -0.150},
						{1.215, -0.130},
						{1.250, -0.030},
						{1.235, 0.060},
						{1.150, 0.082},
						{1.040, 0.058},
						{1.000, 0.036},
					},
					{
						{1.090, -0.045},
						{1.150, -0.060},
						{1.190, -0.020},
						{1.160, 0.030},
						{1.090, 0.020},
					},
				},
				{Thickness = 0.056, Edge = 0.034, Bevel = 0.009}
			)
			forge.Orb(energy, 1.135, -0.015, 0, 0.033, 14, shaft)
			forge.Plate(
				steel,
				{
					{
						{1.060, 0.066, 0.002},
						{1.180, 0.080, 0.016},
						{1.330, 0.270, 0.014},
						{1.120, 0.165, 0.010},
					},
				},
				{Thickness = 0.016, Edge = 0.0012, Bevel = 0.004}
			)
			forge.Plate(
				energy,
				{
					forge.Strip{{1.185, 0.082, 0.0008}, {1.260, 0.176, 0.0020}, {1.333, 0.272, 0.0008}},
				},
				{Thickness = 0.003, UV = flow}
			)
			return blades.Finish(
				config,
				energy,
				{{steel, "tempered"}, {plate, "plate"}, {ceramic, "ceramic"}, {grip, "grip"}}
			)
		end,
	}
)
