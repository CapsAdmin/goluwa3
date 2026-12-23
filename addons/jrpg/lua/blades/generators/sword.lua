local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local blades = import("lua/blades/blades.lua")
local forge = import("lua/blades/forge.lua")
-- a longsword split along the middle, with the current that holds the halves together running in between
blades.AddGenerator(
	"sword",
	{
		category = "blade",
		defaults = {part = "body"},
		build = function(config)
			local steel, plate, ceramic, grip, energy = MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New()
			local flow = forge.FlowUV(0.14, 1.27)
			local slot = {
				{0.27, 0},
				{0.3026, -0.01065},
				{0.958, -0.00781},
				{0.9975, 0.003692},
				{0.958, 0.01015},
				{0.3026, 0.01065},
			}
			forge.Plate(
				steel,
				{
					{
						{0.17, -0.0426, 0.0078},
						{0.225, -0.071, 0.013},
						{0.3139, -0.05112, 0.0135},
						{1.048, -0.04402, 0.014},
						{1.263, 0.0142, 0.012},
						{1.116, 0.03692, 0.011},
						{0.7772, 0.03834, 0.0117},
						{0.7094, 0.0284, 0.0078},
						{0.3478, 0.02982, 0.0078},
						{0.27, 0.04686, 0.0104},
						{0.17, 0.0426, 0.0052},
					},
					slot,
				},
				{Thickness = 0.017, Edge = 0.0012, Bevel = 0.003}
			)
			forge.Plate(energy, {slot}, {Thickness = 0.011, UV = flow})
			-- the second edge floats beside the blade
			forge.Plate(
				steel,
				{
					{
						{0.3534, 0.03976, 0.0026},
						{0.7037, 0.03834, 0.0026},
						{0.7546, 0.04828, 0.0104},
						{0.6416, 0.06106, 0.010},
						{0.3026, 0.07952, 0.010},
						{0.2856, 0.06248, 0.0052},
					},
				},
				{Thickness = 0.014, Edge = 0.001, Bevel = 0.004}
			)
			forge.Plate(
				energy,
				{
					forge.Strip{
						{0.3026, 0.04757, 0.00156},
						{0.3534, 0.03479, 0.00312},
						{0.7037, 0.03337, 0.00312},
						{0.7659, 0.04402, 0.0013},
					},
				},
				{Thickness = 0.005, UV = flow}
			)
			forge.Plate(
				energy,
				{
					forge.Strip{
						{0.3365, -0.05183, 0.00104},
						{0.5286, -0.04998, 0.00208},
						{1.048, -0.04501, 0.00208},
						{1.265, 0.0142, 0.00104},
					},
				},
				{Thickness = 0.0022, UV = flow}
			)
			forge.Plate(
				plate,
				{
					{
						{0.120, -0.022},
						{0.128, -0.075},
						{0.178, -0.128},
						{0.250, -0.150},
						{0.212, -0.108},
						{0.198, -0.062},
						{0.212, -0.026},
						{0.262, 0.0},
						{0.212, 0.026},
						{0.198, 0.050},
						{0.206, 0.088},
						{0.232, 0.122},
						{0.162, 0.098},
						{0.128, 0.060},
						{0.120, 0.022},
					},
				},
				{Thickness = 0.026, Edge = 0.010, Bevel = 0.007}
			)

			for _, side in ipairs{-1, 1} do
				local outer = side < 0 and
					{
						{0.146, -0.034},
						{0.150, -0.074},
						{0.188, -0.112},
						{0.196, -0.106},
						{0.184, -0.066},
						{0.186, -0.036},
					} or
					{
						{0.146, 0.034},
						{0.186, 0.036},
						{0.184, 0.056},
						{0.192, 0.086},
						{0.184, 0.090},
						{0.150, 0.060},
					}
				forge.Plate(ceramic, {outer}, {Thickness = 0.032, Edge = 0.020, Bevel = 0.003})
				forge.Plate(
					energy,
					{
						forge.Strip{
							{0.136, side * 0.030, 0.0012},
							{
								0.139,
								side * (
									side < 0 and
									0.072 or
									0.060
								),
								0.0014,
							},
							{
								side < 0 and
								0.186 or
								0.178,
								side * (
									side < 0 and
									0.1215 or
									0.0965
								),
								0.0008,
							},
						},
					},
					{Thickness = 0.0275, UV = flow}
				)
			end

			forge.Plate(
				ceramic,
				{
					{
						{0.140, 0},
						{0.158, -0.019},
						{0.196, -0.019},
						{0.226, 0},
						{0.196, 0.019},
						{0.158, 0.019},
					},
				},
				{Thickness = 0.036, Edge = 0.022, Bevel = 0.005}
			)
			forge.Plate(
				energy,
				{
					{
						{0.160, 0},
						{0.170, -0.009},
						{0.186, -0.009},
						{0.202, 0},
						{0.186, 0.009},
						{0.170, 0.009},
					},
				},
				{Thickness = 0.040, Edge = 0.034, Bevel = 0.004, UV = flow}
			)
			forge.Rod(
				grip,
				{
					{-0.085, 0, 0, 0.0125, 0.0155},
					{-0.02, 0, 0, 0.0150, 0.0185},
					{0.06, 0, 0, 0.0140, 0.0170},
					{0.125, 0, 0, 0.0150, 0.0180},
				},
				10
			)

			for _, along in ipairs{-0.074, 0.112} do
				forge.Rod(
					plate,
					{
						{along - 0.010, 0, 0, 0.0165, 0.0195},
						{along - 0.005, 0, 0, 0.0195, 0.0230},
						{along + 0.005, 0, 0, 0.0195, 0.0230},
						{along + 0.010, 0, 0, 0.0165, 0.0195},
					},
					8
				)
			end

			forge.Torus(energy, 0.112, 0.0212, 0.0018, 0.0022, 12, 0, 360, flow)
			forge.Rod(
				plate,
				{
					{-0.150, 0, 0, 0.0040},
					{-0.128, 0, 0, 0.0170, 0.0140},
					{-0.100, 0, 0, 0.0200, 0.0165},
					{-0.082, 0, 0, 0.0130, 0.0150},
				},
				6
			)
			forge.Plate(
				energy,
				{{{-0.137, 0}, {-0.118, -0.0065}, {-0.100, 0}, {-0.118, 0.0065}}},
				{Thickness = 0.034, UV = flow}
			)
			return blades.Finish(
				config,
				energy,
				{{steel, "steel"}, {plate, "plate"}, {ceramic, "ceramic"}, {grip, "grip"}}
			)
		end,
	}
)
