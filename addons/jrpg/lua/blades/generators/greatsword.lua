local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local blades = import("lua/blades/blades.lua")
local forge = import("lua/blades/forge.lua")
-- a slab of plating wider than the one who swings it, driven by the two orbs above its guard
blades.AddGenerator(
	"greatsword",
	{
		category = "blade",
		defaults = {part = "body"},
		build = function(config)
			local steel, plate, ceramic, gold, grip, energy = MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New()
			local flow = forge.FlowUV(0.12, 1.66)
			local fuller = {
				{0.60, -0.040},
				{0.66, -0.072},
				{1.22, -0.076},
				{1.30, -0.030},
				{1.24, -0.012},
				{0.66, -0.008},
			}
			local body = {
				{
					{0.20, -0.090},
					{0.25, -0.118},
					{1.29, -0.118},
					{1.565, 0.082},
					{1.500, 0.104},
					{1.10, 0.104},
					{1.06, 0.086},
					{0.48, 0.086},
					{0.44, 0.104},
					{0.26, 0.104},
					{0.20, 0.070},
				},
				fuller,
			}

			for i = 0, 3 do
				local a = 0.90 + i * 0.050
				body[#body + 1] = {{a, 0.026}, {a + 0.026, 0.026}, {a + 0.046, 0.062}, {a + 0.020, 0.062}}
			end

			forge.Plate(plate, body, {Thickness = 0.046, Edge = 0.030, Bevel = 0.007})
			forge.Plate(
				steel,
				{
					{
						{0.59, -0.044},
						{0.66, -0.080},
						{1.23, -0.082},
						{1.31, -0.026},
						{1.24, -0.004},
						{0.65, -0.002},
					},
				},
				{Thickness = 0.016}
			)
			forge.Plate(
				energy,
				{
					forge.Strip{
						{0.66, -0.040, 0.001},
						{0.72, -0.040, 0.006},
						{1.18, -0.044, 0.006},
						{1.27, -0.036, 0.001},
					},
				},
				{Thickness = 0.022, UV = flow}
			)
			forge.Plate(
				energy,
				{{{0.89, 0.028}, {1.08, 0.028}, {1.10, 0.060}, {0.91, 0.060}}},
				{Thickness = 0.014, UV = flow}
			)
			-- the edge is a blade of its own, bolted on along the plating
			forge.Plate(
				steel,
				{
					{
						{0.27, -0.126, 0.002},
						{0.255, -0.142, 0.010},
						{0.31, -0.182, 0.040},
						{1.325, -0.174, 0.042},
						{1.70, 0.090, 0.012},
						{1.585, 0.092, 0.002},
						{1.300, -0.126, 0.002},
					},
				},
				{Thickness = 0.032, Edge = 0.0014, Bevel = 0.004}
			)
			forge.Plate(
				energy,
				{
					forge.Strip{
						{0.27, -0.122, 0.002},
						{0.34, -0.122, 0.0042},
						{1.295, -0.122, 0.0042},
						{1.575, 0.086, 0.002},
					},
				},
				{Thickness = 0.036, UV = flow}
			)
			forge.Plate(
				energy,
				{
					forge.Strip{
						{0.33, -0.183, 0.001},
						{0.6, -0.1805, 0.0022},
						{1.325, -0.175, 0.0022},
						{1.702, 0.090, 0.001},
					},
				},
				{Thickness = 0.003, UV = flow}
			)
			forge.Plate(
				ceramic,
				{
					{
						{0.225, -0.076},
						{0.40, -0.098},
						{0.52, -0.098},
						{0.575, -0.040},
						{0.62, 0.012},
						{0.84, 0.018},
						{0.88, 0.072},
						{0.50, 0.072},
						{0.42, 0.088},
						{0.27, 0.088},
						{0.225, 0.060},
					},
					{{0.27, -0.030}, {0.45, -0.030}, {0.475, 0.0}, {0.45, 0.034}, {0.27, 0.034}},
				},
				{Thickness = 0.060, Edge = 0.046, Bevel = 0.006}
			)
			forge.Plate(
				energy,
				{
					forge.Strip{
						{0.54, -0.086, 0.0012},
						{0.594, -0.030, 0.0022},
						{0.634, 0.016, 0.0022},
						{0.85, 0.0215, 0.0012},
					},
				},
				{Thickness = 0.056, UV = flow}
			)

			for _, along in ipairs{0.315, 0.405} do
				forge.Orb(energy, along, 0.002, 0, 0.032, 14, flow)
				forge.Rod(
					gold,
					{
						{along - 0.004, 0.002, 0, 0.034, 0.036},
						{along + 0.004, 0.002, 0, 0.034, 0.036},
					},
					14
				)
			end

			for _, along in ipairs{0.52, 0.70, 0.88, 1.04} do
				forge.Rod(
					gold,
					{
						{along - 0.020, 0.094, 0, 0.0145},
						{along - 0.014, 0.094, 0, 0.0185},
						{along + 0.014, 0.094, 0, 0.0185},
						{along + 0.020, 0.094, 0, 0.0145},
					},
					8
				)
			end

			forge.Rod(steel, {{0.45, 0.094, 0, 0.0105}, {1.09, 0.094, 0, 0.0105}}, 8)
			forge.Plate(
				plate,
				{
					{
						{0.115, -0.034},
						{0.135, -0.110},
						{0.190, -0.170},
						{0.275, -0.196},
						{0.240, -0.140},
						{0.235, 0.080},
						{0.262, 0.128},
						{0.190, 0.142},
						{0.140, 0.100},
						{0.115, 0.034},
					},
				},
				{Thickness = 0.078, Edge = 0.040, Bevel = 0.012}
			)
			forge.Plate(
				gold,
				{
					{
						{0.150, -0.050},
						{0.165, -0.100},
						{0.205, -0.138},
						{0.215, -0.126},
						{0.200, -0.050},
					},
				},
				{Thickness = 0.084, Edge = 0.072, Bevel = 0.003}
			)
			forge.Plate(
				gold,
				{
					{{0.150, 0.050}, {0.200, 0.050}, {0.212, 0.104}, {0.190, 0.112}, {0.165, 0.090}},
				},
				{Thickness = 0.084, Edge = 0.072, Bevel = 0.003}
			)
			forge.Plate(
				energy,
				{
					{
						{0.140, 0},
						{0.158, -0.030},
						{0.190, -0.030},
						{0.208, 0},
						{0.190, 0.030},
						{0.158, 0.030},
					},
				},
				{Thickness = 0.082, Edge = 0.076, Bevel = 0.006, UV = flow}
			)
			forge.Rod(
				grip,
				{
					{-0.22, 0, 0, 0.0170, 0.0200},
					{-0.10, 0, 0, 0.0185, 0.0220},
					{0.03, 0, 0, 0.0170, 0.0205},
					{0.12, 0, 0, 0.0195, 0.0230},
				},
				10
			)

			for _, along in ipairs{-0.205, -0.055, 0.104} do
				forge.Rod(
					gold,
					{
						{along - 0.011, 0, 0, 0.0200, 0.0235},
						{along - 0.006, 0, 0, 0.0240, 0.0275},
						{along + 0.006, 0, 0, 0.0240, 0.0275},
						{along + 0.011, 0, 0, 0.0200, 0.0235},
					},
					8
				)
			end

			forge.Plate(
				plate,
				{
					{
						{-0.330, -0.016},
						{-0.300, -0.046},
						{-0.235, -0.040},
						{-0.215, -0.018},
						{-0.215, 0.018},
						{-0.235, 0.040},
						{-0.300, 0.046},
						{-0.330, 0.016},
					},
				},
				{Thickness = 0.052, Edge = 0.030, Bevel = 0.009}
			)
			forge.Plate(
				energy,
				{{{-0.305, 0}, {-0.275, -0.018}, {-0.245, 0}, {-0.275, 0.018}}},
				{Thickness = 0.056, UV = flow}
			)
			return blades.Finish(
				config,
				energy,
				{
					{steel, "steel"},
					{plate, "plate"},
					{ceramic, "ceramic"},
					{gold, "gold"},
					{grip, "grip"},
				}
			)
		end,
	}
)
