local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local blades = import("lua/blades/blades.lua")
local forge = import("lua/blades/forge.lua")
-- a slim staff that ends in a crescent moon lying on its side, open to where the core in it leaves
local CORE = 0.80
local RADIUS = 0.135
local OPENING = 38
local GAP = 40
blades.AddGenerator(
	"staff",
	{
		category = "blade",
		defaults = {part = "body"},
		build = function(config)
			local steel, plate, gold, grip, energy = MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New()
			local shaft = forge.FlowUV(-0.75, 1)

			-- a sickle around the core that is thickest across from its opening
			local function crescent(radius, width, gap, from, to, bevelled)
				local outer, inner = {}, {}
				local first, last = OPENING + gap, OPENING + 360 - gap
				local steps = 36

				for i = 0, steps do
					local t = from + (to - from) * i / steps
					local angle = math.rad(first + (last - first) * t)
					local half = width * (math.sin(t * math.pi) ^ 0.8 + 0.02) / 2
					local c, s = math.cos(angle), math.sin(angle)
					-- a bevel wider than the horns would turn them inside out
					local bevel = bevelled and half * 0.55 or 0
					outer[#outer + 1] = {CORE + c * (radius + half), s * (radius + half), bevel}
					table.insert(inner, 1, {CORE + c * (radius - half), s * (radius - half), bevel})
				end

				return forge.Join(outer, inner)
			end

			forge.Rod(
				plate,
				{
					{-0.70, 0, 0, 0.0080},
					{-0.62, 0, 0, 0.0125},
					{-0.10, 0, 0, 0.0135},
					{0.20, 0, 0, 0.0130},
					{0.52, 0, 0, 0.0105},
					{0.655, 0, 0, 0.0120},
				},
				10
			)
			forge.Rod(grip, {{-0.13, 0, 0, 0.0150}, {0, 0, 0, 0.0168}, {0.13, 0, 0, 0.0150}}, 12)

			for _, along in ipairs{-0.60, -0.14, 0.14, 0.50} do
				forge.Rod(
					gold,
					{
						{along - 0.013, 0, 0, 0.0145},
						{along - 0.006, 0, 0, 0.0185},
						{along + 0.006, 0, 0, 0.0185},
						{along + 0.013, 0, 0, 0.0145},
					},
					12
				)
			end

			forge.Shard(steel, -0.735, 0, 0, 180, 0.12, 0.0110)
			-- two vines of gold climb out of the last collar and hold the moon
			for side = -1, 1, 2 do
				local path = {}

				for i = 0, 18 do
					local t = i / 18
					local angle = t * math.pi * 1.6 + side * math.pi / 2
					local out = 0.0125 + 0.0100 * math.sin(t * math.pi)
					path[#path + 1] = {
						0.505 + t * 0.165,
						math.cos(angle) * out,
						math.sin(angle) * out,
						0.0042 * (1 - t * 0.5),
					}
				end

				forge.Rod(gold, path, 6)
			end

			forge.Plate(
				gold,
				{crescent(RADIUS, 0.044, GAP, 0, 1, true)},
				{Thickness = 0.022, Edge = 0.003}
			)
			forge.Plate(
				energy,
				{crescent(RADIUS + 0.003, 0.007, GAP, 0.16, 0.84)},
				{Thickness = 0.0245, UV = shaft}
			)
			forge.Plate(
				steel,
				{crescent(RADIUS - 0.045, 0.012, GAP + 45, 0, 1, true)},
				{Thickness = 0.010, Edge = 0.0012}
			)

			-- a crest on the back of it, across from the opening
			for i = -1, 1 do
				local angle = math.rad(OPENING + 180 + i * 17)
				local size = i == 0 and 0.062 or 0.036
				local c, s = math.cos(angle), math.sin(angle)
				local root = RADIUS + 0.016
				forge.Plate(
					steel,
					{
						{
							{CORE + c * root - s * 0.009, s * root + c * 0.009},
							{CORE + c * (root + size), s * (root + size)},
							{CORE + c * root + s * 0.009, s * root - c * 0.009},
						},
					},
					{Thickness = 0.009, Edge = 0.001, Bevel = 0.002}
				)
			end

			forge.Shard(energy, CORE, 0, 0, 0, 0.085, 0.0200, shaft)
			forge.Plate(
				energy,
				{forge.Strip{{0.24, 0, 0.0006}, {0.30, 0, 0.0020}, {0.42, 0, 0.0020}, {0.48, 0, 0.0006}}},
				{Thickness = 0.0265, UV = shaft}
			)
			return blades.Finish(
				config,
				energy,
				{{steel, "tempered"}, {plate, "plate"}, {gold, "gold"}, {grip, "grip"}}
			)
		end,
	}
)
