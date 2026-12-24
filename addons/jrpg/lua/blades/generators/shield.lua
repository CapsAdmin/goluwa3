local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local blades = import("lua/blades/blades.lua")
local forge = import("lua/blades/forge.lua")
-- a kite of two halves folded back from the current between them, under plating with the horns of the sword's guard.
-- along is up, its face is on the side the height goes to and the hand is at the origin
local FACE = 0.085
local FOLD = 0.3
blades.AddGenerator(
	"shield",
	{
		category = "blade",
		defaults = {part = "body"},
		build = function(config)
			local steel, plate, ceramic, grip, energy = MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New()
			local flow = forge.FlowUV(-0.47, 0.28)

			for side = -1, 1, 2 do
				local function add(mesh, contours, options)
					if side < 0 then
						for i, contour in ipairs(contours) do
							contours[i] = forge.Mirror(contour)
						end
					end

					options.Height = FACE + (options.Height or 0)
					forge.Plate(forge.Lean(mesh, -FOLD * side), contours, options)
				end

				add(
					steel,
					{
						{
							{-0.470, 0.008, 0.016},
							{-0.330, 0.078, 0.016},
							{-0.120, 0.148, 0.010},
							{0.170, 0.160, 0.004},
							{0.180, 0.012, 0.004},
						},
					},
					{Thickness = 0.018, Edge = 0.0016, Bevel = 0.004}
				)
				add(
					plate,
					{
						{
							{0.138, 0.012},
							{0.118, 0.070},
							{0.070, 0.112},
							{-0.070, 0.112},
							{-0.165, 0.122},
							{-0.120, 0.170},
							{0.060, 0.200},
							{0.160, 0.214},
							{0.280, 0.258},
							{0.214, 0.160},
							{0.188, 0.070},
							{0.212, 0.012},
						},
					},
					{Thickness = 0.034, Edge = 0.016, Bevel = 0.008}
				)
				add(
					ceramic,
					{
						{
							{0.146, 0.054},
							{0.128, 0.086},
							{0.070, 0.126},
							{0.076, 0.178},
							{0.156, 0.194},
							{0.212, 0.212},
							{0.186, 0.150},
							{0.168, 0.062},
						},
					},
					{Thickness = 0.041, Edge = 0.032, Bevel = 0.004}
				)
				add(
					energy,
					{
						forge.Strip{
							{-0.122, 0.142, 0.0010},
							{-0.060, 0.146, 0.0026},
							{0.020, 0.150, 0.0026},
							{0.058, 0.153, 0.0010},
						},
					},
					{Thickness = 0.037, UV = flow}
				)
				add(
					energy,
					{
						forge.Strip{
							{0.160, 0.030, 0.0008},
							{0.178, 0.072, 0.0020},
							{0.200, 0.158, 0.0020},
							{0.258, 0.236, 0.0008},
						},
					},
					{Thickness = 0.037, UV = flow}
				)
				-- an edge of its own floats beside each half
				add(
					steel,
					{
						{
							{-0.405, 0.066, 0.003},
							{-0.190, 0.140, 0.003},
							{-0.132, 0.184, 0.003},
							{-0.020, 0.206, 0.010},
							{-0.180, 0.182, 0.012},
							{-0.440, 0.072, 0.004},
						},
					},
					{Thickness = 0.014, Edge = 0.0012, Bevel = 0.004}
				)
				add(
					energy,
					{
						forge.Strip{
							{-0.405, 0.058, 0.0010},
							{-0.330, 0.084, 0.0024},
							{-0.186, 0.132, 0.0024},
							{-0.150, 0.150, 0.0010},
						},
					},
					{Thickness = 0.006, UV = flow}
				)
			end

			forge.Plate(
				energy,
				{
					{
						{-0.440, 0},
						{-0.380, -0.0100},
						{0.160, -0.0135},
						{0.192, 0},
						{0.160, 0.0135},
						{-0.380, 0.0100},
					},
				},
				{Thickness = 0.010, Height = FACE, UV = flow}
			)
			-- the hub the halves meet in
			forge.Plate(
				plate,
				{
					{
						{-0.125, 0},
						{-0.060, -0.066},
						{0.060, -0.066},
						{0.125, 0},
						{0.060, 0.066},
						{-0.060, 0.066},
					},
				},
				{Thickness = 0.052, Edge = 0.020, Bevel = 0.014, Height = FACE - 0.004}
			)
			forge.Plate(
				ceramic,
				{
					{
						{-0.088, 0},
						{-0.042, -0.044},
						{0.042, -0.044},
						{0.088, 0},
						{0.042, 0.044},
						{-0.042, 0.044},
					},
				},
				{Thickness = 0.024, Edge = 0.014, Bevel = 0.006, Height = FACE + 0.020}
			)
			forge.Plate(
				energy,
				{
					{
						{-0.052, 0},
						{-0.024, -0.024},
						{0.024, -0.024},
						{0.052, 0},
						{0.024, 0.024},
						{-0.024, 0.024},
					},
				},
				{
					Thickness = 0.020,
					Edge = 0.010,
					Bevel = 0.007,
					Height = FACE + 0.028,
					UV = flow,
				}
			)
			-- the fist closes around a grip that stands off the hub on two arms
			forge.Rod(
				grip,
				{
					{-0.066, 0, 0, 0.0135, 0.0150},
					{0, 0, 0, 0.0155, 0.0175},
					{0.066, 0, 0, 0.0135, 0.0150},
				},
				10
			)

			for side = -1, 1, 2 do
				forge.Plate(
					plate,
					{
						{
							{side * 0.062, -0.018},
							{side * 0.090, -0.012},
							{side * 0.090, 0.012},
							{side * 0.062, 0.018},
						},
					},
					{Thickness = FACE, Bevel = 0.004, Edge = FACE - 0.010, Height = FACE / 2 - 0.020}
				)
			end

			return blades.Finish(
				config,
				energy,
				{{steel, "steel"}, {plate, "plate"}, {ceramic, "ceramic"}, {grip, "grip"}}
			)
		end,
	}
)
