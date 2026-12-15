-- The beach scene with everything built on it that the surf has had trouble with, to look at and push on:
--
--   shack      a thin roof over low ground that the sea almost touches, with a floor and props under it
--   pier       a deck standing over the water on piles
--   palms      a trunk with a high crown, and a bush that stands low
--   rocks      blocks in the break, which spray should be thrown from
--   seawall    a tall wall at the waterline that the water must meet and not climb
--   ship       a hull far out in deep water with nothing else around it, where a patch of surf must not misbehave
--   props      dynamic bodies on the shack floor, the pier and the low ground, which float if the physics water is wrong
--
-- Run it:
--   luajit glw --3d lua addons/examples/lua/examples/render3d/surf_edge_cases.lua
--
-- Keys and commands (the same things):
--   1 .. 9               go to a viewpoint           surf_view=<n>   (0 lists them)
--   page up / page down  wind speed +- 1 m/s         surf_wind=<m/s>
--   g                    wake every prop             surf_wake
--   r                    put the props back          surf_reset
--
-- Written to be driven from a script too: surf_edge_cases.views, .props, .SetWind(speed), .WakeProps(), .ResetProps(),
-- .GoTo(index). Coordinates are the beach scene's: ocean level 0, +z inland, -z out to sea.
local event = import("goluwa/event.lua")
local commands = import("goluwa/cli/commands.lua")
local Entity = import("goluwa/entities/entity.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local View = import("goluwa/render3d/core/view.lua")
local water = import("goluwa/render3d/water/water.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local nearshore_world = import("goluwa/render3d/water/nearshore_world.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local beach = import("addons/examples/lua/examples/render3d/beach_scene.lua")
local WIND_STEP = 1
local MAX_WIND = 30
local DEFAULT_WIND = tonumber(os.getenv("WIND")) or 6

if _G.surf_edge_cases then
	_G.surf_edge_cases.root:Remove()
	event.RemoveListener("KeyInput", "surf_edge_cases")
end

local scene = {beach = beach}
_G.surf_edge_cases = scene
scene.root = Entity.New{Name = "surf_edge_cases"}
-- the beach scene's bed comes from its terrain alone. Here the seabed is what rays find in the scene, as in any other
-- scene with an ocean, so that what stands on the beach counts
nearshore_world.Start{}

local function material(r, g, b, roughness, metallic)
	return Material.FromConfig{
		Color = Color(r, g, b, 1),
		Roughness = roughness or 0.8,
		Metallic = metallic or 0,
	}
end

local wood = material(0.46, 0.33, 0.2)
local tin = material(0.55, 0.57, 0.58, 0.5)
local rock = material(0.38, 0.37, 0.35, 0.95)
local concrete = material(0.62, 0.62, 0.6)
local hull = material(0.2, 0.28, 0.4, 0.6)
local leaf = material(0.12, 0.35, 0.12, 0.9)
local paint = {material(0.8, 0.15, 0.1), material(0.15, 0.4, 0.75), material(0.9, 0.75, 0.15)}

local function static(name, position, size, mat)
	return shapes.Box{
		Name = name,
		Parent = scene.root,
		Position = position,
		Size = size,
		Material = mat,
		RigidBody = {MotionType = "static"},
	}
end

local function static_sphere(name, position, radius, mat)
	return shapes.Sphere{
		Name = name,
		Parent = scene.root,
		Position = position,
		Radius = radius,
		Material = mat,
		RigidBody = {MotionType = "static"},
	}
end

-- shack: low ground, a floor, posts, and a thin roof well over the sea's reach
do
	local x, z = -40, 12
	static("shack floor", Vec3(x, 0.95, z), Vec3(11, 0.15, 8), wood)
	static("shack roof", Vec3(x, 3.4, z), Vec3(12, 0.1, 9.5), tin)

	for _, dx in ipairs{-5.2, 5.2} do
		for _, dz in ipairs{-3.6, 3.6} do
			static("shack post", Vec3(x + dx, 2.2, z + dz), Vec3(0.2, 2.4, 0.2), wood)
		end
	end

	-- a back wall, so that the water has something to run up to inside
	static("shack back wall", Vec3(x, 2.2, z + 4.4), Vec3(11, 2.4, 0.15), wood)
end

-- pier: a deck over the water on piles that reach the sea floor
do
	local x = 35

	for i = 0, 4 do
		local z = 4 - i * 9
		static("pier deck", Vec3(x, 1.6, z - 4), Vec3(3, 0.2, 9), wood)

		for _, dx in ipairs{-1.2, 1.2} do
			static("pier pile", Vec3(x + dx, -2, z), Vec3(0.3, 7, 0.3), wood)
		end
	end
end

-- palms: one with a crown high over the ground, one with a bush and a low crown
do
	for index, x in ipairs{-5, 8, 20} do
		local high = index ~= 2
		local top = high and 6.6 or 1.3
		static("palm trunk", Vec3(x, top / 2, 24), Vec3(0.4, top, 0.4), wood)
		static(
			"palm crown",
			Vec3(x, top + 0.3, 24),
			Vec3(high and 6 or 2.4, 0.5, high and 6 or 2.4),
			leaf
		)
	end
end

-- rocks in the break
do
	local spots = {
		{-4, -5, 1.5},
		{2, -8, 2.1},
		{9, -4, 1.2},
		{-12, -10, 2.6},
		{15, -11, 1.8},
	}

	for i, spot in ipairs(spots) do
		static_sphere("rock", Vec3(spot[1], 0, spot[2]), spot[3], rock)
	end
end

-- mirror: a polished panel on the land, to see what the sea looks like to rays that bounce off something
static("mirror", Vec3(0, 3, 34), Vec3(40, 6, 0.3), material(0.9, 0.9, 0.9, 0.02, 1))
-- seawall: tall, straight, right at the waterline
static("seawall", Vec3(68, 2, 3), Vec3(26, 4.5, 1), concrete)
-- ship: a hull far out in deep water
static("ship hull", Vec3(0, 0.6, -240), Vec3(34, 4.4, 9), hull)
static("ship cabin", Vec3(8, 3.6, -240), Vec3(9, 3, 6), concrete)
-- props
scene.props = {}
local spawn = {
	{"shack", Vec3(-43, 1.5, 11), Vec3(0.8, 0.8, 0.8)},
	{"shack", Vec3(-40, 1.5, 12.5), Vec3(0.6, 0.6, 0.6)},
	{"shack", Vec3(-37, 1.5, 10.5), Vec3(0.9, 0.5, 0.9)},
	{"pier", Vec3(35, 2.2, -2), Vec3(0.7, 0.7, 0.7)},
	{"pier", Vec3(35.5, 2.2, -14), Vec3(0.5, 0.5, 0.5)},
	{"low ground", Vec3(0, 1.6, 12), Vec3(0.7, 0.7, 0.7)},
	{"low ground", Vec3(14, 2, 14), Vec3(0.6, 0.6, 0.6)},
	{"wall foot", Vec3(62, 1, 1), Vec3(0.8, 0.8, 0.8)},
	{"surf", Vec3(-6, 1.5, -2), Vec3(0.6, 0.6, 0.6)},
}

function scene.ResetProps()
	for _, prop in ipairs(scene.props) do
		if prop:IsValid() then prop:Remove() end
	end

	scene.props = {}

	for i, item in ipairs(spawn) do
		local entity = shapes.Box{
			Name = "prop " .. item[1],
			Parent = scene.root,
			Position = item[2],
			Size = item[3],
			Material = paint[i % #paint + 1],
			RigidBody = {Mass = 20 * item[3].x * item[3].y * item[3].z, AutomaticMass = false},
		}
		scene.props[#scene.props + 1] = entity
	end
end

-- bodies at rest sleep, and a sleeping body is not looked at by the water
function scene.WakeProps()
	local woken = 0

	for _, prop in ipairs(scene.props) do
		if prop:IsValid() and prop.rigid_body then
			prop.rigid_body:Wake()
			woken = woken + 1
		end
	end

	logn("woke ", woken, " props")
end

scene.ResetProps()

function scene.SetWind(speed)
	speed = math.clamp(speed, 0, MAX_WIND)
	weather.SetWind(Vec3(0, 0, speed))
	water.SetOcean{WindSpeed = speed, WindDirection = 90}
	logn("wind speed ", speed, " m/s")
end

scene.SetWind(DEFAULT_WIND)
-- where to stand to see each thing. pos looks at target
scene.views = {
	{
		name = "shack from the sea",
		pos = Vec3(-40, 2.2, -14),
		target = Vec3(-40, 1.5, 12),
	},
	{name = "inside the shack", pos = Vec3(-40, 2.4, 9), target = Vec3(-40, 1, -20)},
	{name = "pier", pos = Vec3(20, 4, 12), target = Vec3(35, 0.5, -16)},
	{name = "palms", pos = Vec3(0, 2, 14), target = Vec3(8, 4, 24)},
	{name = "rocks in the break", pos = Vec3(-2, 2.5, 8), target = Vec3(0, 0.5, -8)},
	{name = "seawall", pos = Vec3(52, 2.2, -8), target = Vec3(68, 1.5, 3)},
	{name = "ship far offshore", pos = Vec3(-26, 5, -215), target = Vec3(0, 1, -240)},
	{name = "under the break", pos = Vec3(0, -1.2, -14), target = Vec3(0, 1.5, -30)},
	{name = "everything from the air", pos = Vec3(0, 45, 40), target = Vec3(5, 0, 0)},
	{name = "mirror", pos = Vec3(0, 2.2, 16), target = Vec3(0, 3, 34)},
}

function scene.GetView(index)
	local view = scene.views[index]
	local dir = (view.target - view.pos):GetNormalized()
	return {
		Position = view.pos,
		Rotation = QuatDeg3(math.deg(math.asin(dir.y)), math.deg(math.atan2(-dir.x, -dir.z)), 0),
		FOV = math.rad(75),
	}
end

function scene.GoTo(index)
	if scene.view then
		scene.view:Remove()
		scene.view = nil
	end

	if not scene.views[index] then return end

	scene.view = View.New(table.merge({Priority = 100}, scene.GetView(index))):Activate()
	logn("view ", index, ": ", scene.views[index].name)
end

commands.Add("surf_view=number[0]", function(index)
	if index == 0 then
		for i, view in ipairs(scene.views) do
			logn(i, ": ", view.name)
		end

		return
	end

	scene.GoTo(index)
end)

commands.Add("surf_wind=number", scene.SetWind)
commands.Add("surf_wake", scene.WakeProps)
commands.Add("surf_reset", scene.ResetProps)

event.AddListener("KeyInput", "surf_edge_cases", function(key, press)
	if not press then return end

	local number = tonumber(key)

	if number and scene.views[number] then
		scene.GoTo(number)
	elseif key == "pageup" then
		scene.SetWind(water.GetOcean().WindSpeed + WIND_STEP)
	elseif key == "pagedown" then
		scene.SetWind(water.GetOcean().WindSpeed - WIND_STEP)
	elseif key == "g" then
		scene.WakeProps()
	elseif key == "r" then
		scene.ResetProps()
	end
end)

logn(
	"surf edge cases: keys 1-",
	#scene.views,
	" views, page up/down wind, g wake props, r reset props"
)
return scene
