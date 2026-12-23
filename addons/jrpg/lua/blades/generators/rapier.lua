local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local blades = import("lua/blades/blades.lua")
local forge = import("lua/blades/forge.lua")
-- a needle of tempered glass metal, with crystals that hover around where it leaves the guard
blades.AddGenerator(
	"rapier",
	{
		category = "blade",
		defaults = {part = "body"},
		build = function(config)
			local steel, ceramic, gold, grip, energy = MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New()
			local flow = forge.FlowUV(0.1, 1.2)
			forge.Rod(
				steel,
				{
					{0.10, 0, 0, 0.0100, 0.0080},
					{0.20, 0, 0, 0.0170, 0.0100},
					{0.27, 0, 0, 0.0125, 0.0085},
					{0.70, 0, 0, 0.0100, 0.0070},
					{1.06, 0, 0, 0.0075, 0.0055},
					{1.24, 0, 0, 0.0004, 0.0004},
				},
				4,
				0
			)
			forge.Plate(
				energy,
				{
					forge.Strip{{0.25, 0, 0.0008}, {0.32, 0, 0.0024}, {0.80, 0, 0.0019}, {1.12, 0, 0.0008}},
				},
				{
					Thickness = 0.0168,
					Taper = function(along)
						return math.clamp(1.12 - (along - 0.32) * 0.50, 0.2, 1.12)
					end,
					UV = flow,
				}
			)

			for i = 0, 2 do
				forge.Shard(energy, 0.235, 0.038, i * 120 + 30, 9, 0.150, 0.0085, flow)
				forge.Shard(energy, 0.360, 0.027, i * 120 + 90, 5, 0.105, 0.0060, flow)
				forge.Shard(energy, 0.470, 0.019, i * 120 + 30, 3, 0.070, 0.0042, flow)
			end

			for i = 0, 5 do
				forge.Shard(ceramic, 0.150, 0.058, i * 60, 38, 0.105, 0.0130)
			end

			forge.Torus(gold, 0.118, 0.052, 0.0050, 0.0060, 30)
			forge.Torus(energy, 0.126, 0.044, 0.0018, 0.0020, 30, 0, 360, flow)
			forge.Torus(gold, 0.100, 0.030, 0.0040, 0.0050, 18)

			for i = 0, 5 do
				local angle = math.rad(i * 60 + 30)
				local w, h = math.cos(angle), math.sin(angle)
				forge.Rod(
					gold,
					{
						{0.086, w * 0.012, h * 0.012, 0.0030},
						{0.104, w * 0.032, h * 0.032, 0.0034},
						{0.120, w * 0.052, h * 0.052, 0.0030},
					},
					5
				)
			end

			local outer = forge.Curve({0.112, -0.060}, {0.020, -0.100}, {-0.095, -0.016}, 14)
			local inner = forge.Curve({-0.082, -0.010}, {0.020, -0.082}, {0.100, -0.050}, 14)
			forge.Plate(
				gold,
				{forge.Join(outer, inner)},
				{Thickness = 0.0085, Edge = 0.0030, Bevel = 0.0028}
			)
			forge.Rod(
				grip,
				{
					{-0.085, 0, 0, 0.0105, 0.0125},
					{-0.01, 0, 0, 0.0130, 0.0155},
					{0.085, 0, 0, 0.0115, 0.0135},
				},
				10
			)

			for _, along in ipairs{-0.080, 0.084} do
				forge.Torus(gold, along, 0.0145, 0.0035, 0.0050, 14)
			end

			forge.Rod(
				gold,
				{
					{-0.148, 0, 0, 0.0010},
					{-0.122, 0, 0, 0.0125},
					{-0.104, 0, 0, 0.0165},
					{-0.090, 0, 0, 0.0095},
				},
				6
			)
			forge.Shard(energy, -0.165, 0, 0, 180, 0.050, 0.0075, flow)
			return blades.Finish(
				config,
				energy,
				{{steel, "tempered"}, {ceramic, "ceramic"}, {gold, "gold"}, {grip, "grip"}}
			)
		end,
	}
)
