local Color = import("goluwa/structs/color.lua")
local Random = import("goluwa/math/random.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local strands = import("goluwa/render3d/strands/strands.lua")
local guides = import("goluwa/render3d/strands/guides.lua")
local hair = import("lua/hair/hair.lua")
local strips = import("lua/hair/strips.lua")
-- the hair of a model somebody made out of cards, as single hairs (render3d/strands) that go along them, on any head (skull.lua). What is left of
-- the model is a file that strips.Convert has written. The mesh is narrower cards, for the shadows
local PATHS = {
	-- thick pointed locks that stand up and out all around, and long ones next to the face
	spikes = "models/hair/spikes.bin",
	-- a long braid down the back, with locks that hang next to the face
	braid = "models/hair/braid.bin",
}
local names, paths = {}, {}

for name in pairs(PATHS) do
	names[#names + 1] = name
end

table.sort(names)

for i, name in ipairs(names) do
	paths[i] = PATHS[name]
end

-- the files of all of them
hair.ModeledPaths = paths

local function build(config, head)
	local rng = Random.New(config.seed)
	local model = strips.Load(assert(PATHS[config.model], "no hair is called " .. tostring(config.model)))
	-- without a head it is on that of the model
	head = head or model.head
	local own = guides.New({head:GetCapsule()}, config.damping)
	local hairs = strands.New{
		Color = {0.8, 0.74, 0.66},
		ColorTip = {1, 0.97, 0.92},
		Roughness = 0.36,
		IsFree = true,
		Guides = own,
	}
	local move = head:GetMove(model.head)

	local function get_height(x, y, z)
		return head:GetHeight(x, y, z, 1)
	end

	local chains = strips.AddGuides(
		own,
		model,
		move,
		head,
		170,
		{
			stiffness = config.stiffness,
			is_held = function(x, y, z)
				return get_height(x, y, z) < config.held
			end,
		}
	)
	strips.Grow(
		hairs,
		model,
		move,
		head,
		rng:Fork("hairs"),
		{hairs = config.hairs, radius = config.radius, stray = config.stray},
		chains
	)
	strips.GrowGround(hairs, head, rng:Fork("ground"), 30000, config.radius * 2)
	local mesh = MeshBuilder.New()
	strips.BuildCards(mesh, model, move, head, rng:Fork("cards"), own, chains)
	hairs:BakeOpenness(get_height, 0.45, config.dense)
	hairs:RemoveHidden(0.1)
	local polygon = mesh:Build{static = true}
	polygon:SetKeepDetail(true)
	polygon.Strands = hairs
	-- and that it covers the head on its own
	return {{mesh = polygon, material = hair.GetMaterial(config.material)}}, true
end

hair.AddMaterial(
	"locks",
	{
		textures = hair.materials.white.textures,
		material = hair.GetMaterialConfig{
			StrandScatter = 1,
			TransmissionColor = Color(1, 1, 1, 1),
			LightOpacity = 0.6,
		},
	}
)
hair.AddGenerator(
	"modeled",
	{
		category = "long",
		assets = paths,
		fallback = "layered_cut",
		defaults = {
			model = "spikes",
			-- how many hairs there are in a centimeter of a card that is all covered, their radius in meters, and the share that leaves it
			hairs = 91,
			radius = 0.000056,
			stray = 0.04,
			-- how much it keeps its shape, how fast it stops swinging, and up to how far from the skin it does not move
			stiffness = 2.6,
			damping = 7,
			held = 0.006,
			-- how much light the hairs further out keep from those below
			dense = 0.5,
			material = "locks",
		},
		choices = {
			model = function()
				return names
			end,
		},
		build = function(config)
			return (build(config))
		end,
	}
)

for _, style in ipairs(import("lua/hair/styles.lua")) do
	if style.generator == "modeled" then
		hair.AddPreset(style.name, style.name, "modeled", style.options)
	end
end

hair.OnHead = hair.OnHead or {}
hair.OnHead.modeled = build
