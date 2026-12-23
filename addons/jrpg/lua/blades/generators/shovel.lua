local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local blades = import("lua/blades/blades.lua")
local forge = import("lua/blades/forge.lua")
-- still a spade, but the ground gets out of the way of the core in its neck
blades.AddGenerator(
	"shovel",
	{
		category = "blade",
		defaults = {part = "body"},
		build = function(config)
			local steel, plate, gold, grip, energy = MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New()
			local flow = forge.FlowUV(-0.3, 1.6)
			forge.Rod(
				plate,
				{
					{-0.30, 0, 0, 0.0160},
					{0.20, 0, 0, 0.0155},
					{0.70, 0, 0, 0.0175},
					{0.93, 0, 0, 0.0230},
				},
				8
			)
			forge.Rod(grip, {{-0.20, 0, 0, 0.0180}, {-0.05, 0, 0, 0.0200}, {0.15, 0, 0, 0.0185}}, 10)

			for _, along in ipairs{-0.215, 0.165, 0.42, 0.66} do
				forge.Rod(
					gold,
					{
						{along - 0.018, 0, 0, 0.0195},
						{along - 0.010, 0, 0, 0.0245},
						{along + 0.010, 0, 0, 0.0245},
						{along + 0.018, 0, 0, 0.0195},
					},
					8
				)
			end

			forge.Plate(
				energy,
				{
					forge.Strip{{0.45, 0, 0.0008}, {0.48, 0, 0.0030}, {0.61, 0, 0.0030}, {0.64, 0, 0.0008}},
				},
				{Thickness = 0.040, UV = flow}
			)
			forge.Plate(
				energy,
				{
					forge.Strip{{0.69, 0, 0.0008}, {0.72, 0, 0.0030}, {0.86, 0, 0.0030}, {0.89, 0, 0.0008}},
				},
				{Thickness = 0.046, UV = flow}
			)
			-- the handle at the end
			forge.Plate(
				plate,
				{
					{
						{-0.285, -0.022},
						{-0.330, -0.062},
						{-0.415, -0.068},
						{-0.435, -0.050},
						{-0.435, 0.050},
						{-0.415, 0.068},
						{-0.330, 0.062},
						{-0.285, 0.022},
					},
					{
						{-0.330, -0.030},
						{-0.350, -0.044},
						{-0.395, -0.046},
						{-0.395, 0.046},
						{-0.350, 0.044},
						{-0.330, 0.030},
					},
				},
				{Thickness = 0.030, Edge = 0.016, Bevel = 0.006}
			)
			forge.Plate(
				plate,
				{
					{
						{0.90, -0.030},
						{0.93, -0.066},
						{1.00, -0.104},
						{1.09, -0.096},
						{1.13, -0.040},
						{1.13, 0.040},
						{1.09, 0.096},
						{1.00, 0.104},
						{0.93, 0.066},
						{0.90, 0.030},
					},
					forge.Arc(1.010, 0, 0.046, 0, 330, 11),
				},
				{Thickness = 0.060, Edge = 0.036, Bevel = 0.010}
			)
			forge.Orb(energy, 1.010, 0, 0, 0.032, 14, flow)
			-- the head: two halves that taper to a point with the current between them
			local slot = {
				{1.150, 0},
				{1.180, -0.013},
				{1.420, -0.010},
				{1.540, 0},
				{1.420, 0.010},
				{1.180, 0.013},
			}
			forge.Plate(
				steel,
				{
					{
						{1.070, -0.060, 0.004},
						{1.055, -0.132, 0.016},
						{1.100, -0.158, 0.022},
						{1.350, -0.142, 0.032},
						{1.500, -0.076, 0.034},
						{1.625, 0, 0.034},
						{1.500, 0.076, 0.032},
						{1.350, 0.142, 0.022},
						{1.100, 0.158, 0.016},
						{1.055, 0.132, 0.004},
						{1.070, 0.060, 0.004},
					},
					slot,
				},
				{Thickness = 0.020, Edge = 0.0014, Bevel = 0.004}
			)
			forge.Plate(energy, {slot}, {Thickness = 0.013, UV = flow})

			for _, side in ipairs{-1, 1} do
				forge.Plate(
					gold,
					{
						{
							{1.090, side * 0.040},
							{1.085, side * 0.112},
							{1.120, side * 0.126},
							{1.310, side * 0.104},
							{1.400, side * 0.056},
							{1.340, side * 0.044},
							{1.270, side * 0.074},
							{1.170, side * 0.080},
							{1.150, side * 0.040},
						},
					},
					{Thickness = 0.034, Edge = 0.022, Bevel = 0.005}
				)
				forge.Plate(
					energy,
					{
						forge.Strip{
							{1.185, side * 0.070, 0.0008},
							{1.262, side * 0.0645, 0.0026},
							{1.345, side * 0.032, 0.0022},
							{1.420, side * 0.030, 0.0008},
						},
					},
					{Thickness = 0.026, UV = flow}
				)
				forge.Plate(
					energy,
					{
						forge.Strip{
							{1.110, side * 0.159, 0.0008},
							{1.350, side * 0.1435, 0.0022},
							{1.500, side * 0.0775, 0.0022},
							{1.627, 0, 0.0008},
						},
					},
					{Thickness = 0.0030, UV = flow}
				)
				forge.Plate(
					plate,
					{
						{
							{0.955, side * 0.088},
							{0.965, side * 0.150},
							{1.040, side * 0.198},
							{1.180, side * 0.206},
							{1.060, side * 0.168},
							{1.035, side * 0.118},
						},
					},
					{Thickness = 0.022, Edge = 0.004, Bevel = 0.008}
				)
			end

			return blades.Finish(
				config,
				energy,
				{{steel, "steel"}, {plate, "plate"}, {gold, "gold"}, {grip, "grip"}}
			)
		end,
	}
)
