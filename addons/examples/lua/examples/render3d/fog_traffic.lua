local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local orientation = import("goluwa/render3d/core/orientation.lua")
local commands = import("goluwa/cli/commands.lua")
local traffic_light = import("lua/led_screen/traffic_light.lua")
local shell = import("lua/examples/render3d/fog_scenes/shell.lua")
local ies = import("goluwa/render3d/lighting/ies.lua")
import("lua/saved_views.lua").SetScene()

if _G.fog_traffic then _G.fog_traffic:Remove() end

local root = Entity.New{Name = "fog_traffic", Parent = Entity.World}
root:AddComponent("transform")
_G.fog_traffic = root
local UP = orientation.UP_VECTOR
local FORWARD = orientation.FORWARD_VECTOR
local MAIN = 14
local CROSS = 7
local LENGTH = 260
local CURB = 0.15
local rand = shell.Random(3)
local asphalt = Material.FromConfig{Color = Color(0.05, 0.05, 0.055, 1), Roughness = 0.3, Metallic = 0}
local concrete = shell.Matte(0.2)
local facade = shell.Matte(0.12)
local metal = Material.FromConfig{Color = Color(0.3, 0.3, 0.31, 1), Roughness = 0.5, Metallic = 1}
local paint = Material.FromConfig{Color = Color(0.05, 0.05, 0.05, 1), Roughness = 0.6, Metallic = 0}
local lines = shell.Matte(0.7)

local function box(parent, name, position, size, material, rotation)
	return shapes.Box{
		Name = name,
		Parent = parent,
		Position = position,
		Size = size,
		Rotation = rotation,
		Material = material,
		Collision = false,
		RigidBody = false,
	}
end

local function lens(color, light, size)
	local material = shell.Emissive(color, 1 / (size.x * size.y))
	material:SetEmissiveLight(light)
	return material
end

local function yaw_of(direction)
	return math.deg(math.atan2(-direction.x, -direction.z))
end

shell.Box(root, "road", Vec3(0, -0.5, 0), Vec3(LENGTH, 1, LENGTH), asphalt)

for _, sx in ipairs{-1, 1} do
	for _, sz in ipairs{-1, 1} do
		local x0, z0 = CROSS / 2, MAIN / 2
		shell.Box(
			root,
			"sidewalk",
			Vec3(sx * (x0 + LENGTH / 2) / 2, CURB / 2, sz * (z0 + LENGTH / 2) / 2),
			Vec3(LENGTH / 2 - x0, CURB, LENGTH / 2 - z0),
			concrete
		)

		for i = 0, 7 do
			local width = 10 + rand() * 10
			local height = 6 + rand() * 22
			local along = x0 + 6 + i * 16 + width / 2
			shell.Box(
				root,
				"block",
				Vec3(sx * along, height / 2, sz * (z0 + 4 + 6)),
				Vec3(width, height, 12),
				facade
			)
			shell.Box(
				root,
				"block",
				Vec3(sx * (x0 + 4 + 6), height / 2, sz * (z0 + 6 + i * 16 + width / 2)),
				Vec3(12, height, width),
				facade
			)
		end
	end
end

local LAMPS = {
	main = {
		profile = "ies/eoi_compass_crls_type3_2700k.ies",
		kelvin = 2700,
		height = 10,
		arm = 2.5,
	},
	cross = {
		profile = "ies/eoi_compass_crls_type2_4000k.ies",
		kelvin = 4000,
		height = 9,
		arm = 2,
	},
}

local function street_light(kind, position, toward_road)
	local lamp = LAMPS[kind]
	local color = Color.FromKelvin(lamp.kelvin)
	local head = position + toward_road * lamp.arm + UP * lamp.height
	local rotation = QuatDeg3(0, yaw_of(toward_road), 0)
	box(
		root,
		"lamp_pole",
		position + UP * (lamp.height / 2),
		Vec3(0.18, lamp.height, 0.18),
		metal
	)
	box(
		root,
		"lamp_arm",
		position + toward_road * (lamp.arm / 2) + UP * lamp.height,
		Vec3(0.08, 0.08, lamp.arm),
		metal,
		rotation
	)
	box(root, "lamp_head", head, Vec3(0.4, 0.12, 0.75), metal, rotation)
	local profile = ies.Load(lamp.profile)
	local side = math.sqrt(profile.opening_area)
	local ent = Entity.New{Name = "street_light", Parent = root}
	ent:AddComponent("transform")
	ent.transform:SetPosition(head - UP * 0.1)
	ent.transform:SetRotation(QuatDeg3(-90, yaw_of(toward_road), 0))
	local light = ent:AddComponent("light_point")
	light:SetColor(color)
	light:SetProfile(lamp.profile)
	light:SetLumen(profile.lumens)
	light:SetRange(150)
	light:SetSourceRadius(side / 2)
	box(
		root,
		"lamp_lens",
		head - UP * 0.07,
		Vec3(side, 0.02, side),
		lens(color, light, Vec3(side, side, 0)),
		rotation
	)
end

for side = -1, 1, 2 do
	for i = 0, 8 do
		local x = -120 + i * 30 + (side > 0 and 15 or 0)

		if math.abs(x) > CROSS / 2 + 3 then
			street_light("main", Vec3(x, CURB, side * (MAIN / 2 + 0.8)), Vec3(0, 0, -side))
		end

		local z = -120 + i * 30 + (side > 0 and 15 or 0)

		if math.abs(z) > MAIN / 2 + 3 then
			street_light("cross", Vec3(side * (CROSS / 2 + 0.8), CURB, z), Vec3(-side, 0, 0))
		end
	end
end

local PHASES = {
	{main = "green", cross = "red", seconds = 16},
	{main = "yellow", cross = "red", seconds = 3},
	{main = "red", cross = "red", seconds = 2},
	{main = "red", cross = "green", seconds = 10},
	{main = "red", cross = "yellow", seconds = 3},
	{main = "red", cross = "red", seconds = 2},
}
local CYCLE = 0

for _, phase in ipairs(PHASES) do
	CYCLE = CYCLE + phase.seconds
end

local function signal(axis, time)
	local t = time % CYCLE
	local index = 1

	while t >= PHASES[index].seconds do
		t = t - PHASES[index].seconds
		index = index % #PHASES + 1
	end

	local color = PHASES[index][axis]
	local left = PHASES[index].seconds - t
	local next = index % #PHASES + 1

	while PHASES[next][axis] == color do
		left = left + PHASES[next].seconds
		next = next % #PHASES + 1
	end

	return color, left
end

local function right_of(direction)
	return direction:GetCross(UP)
end

local LANES = {}

for _, info in ipairs{
	{
		axis = "main",
		direction = Vec3(1, 0, 0),
		offsets = {1.75, 5.25},
		cross_width = CROSS,
		width = MAIN,
	},
	{
		axis = "main",
		direction = Vec3(-1, 0, 0),
		offsets = {1.75, 5.25},
		cross_width = CROSS,
		width = MAIN,
	},
	{
		axis = "cross",
		direction = Vec3(0, 0, 1),
		offsets = {1.75},
		cross_width = MAIN,
		width = CROSS,
	},
	{
		axis = "cross",
		direction = Vec3(0, 0, -1),
		offsets = {1.75},
		cross_width = MAIN,
		width = CROSS,
	},
} do
	local right = right_of(info.direction)
	local stop = -(info.cross_width / 2 + 2.5)
	local yaw = yaw_of(info.direction)
	local pole = info.direction * (
			info.cross_width / 2 + 1
		) + right * (
			info.width / 2 + 1
		) + UP * CURB
	local reach = info.width / 4 + 1
	local arm = reach + 0.4
	box(
		root,
		"stop_line",
		info.direction * stop + right * (info.width / 4) + UP * 0.005,
		Vec3(0.4, 0.01, info.width / 2),
		lines,
		QuatDeg3(0, yaw_of(right), 0)
	)
	box(root, "signal_pole", pole + UP * 3, Vec3(0.2, 6, 0.2), paint)
	box(
		root,
		"signal_arm",
		pole + UP * 5.8 - right * (arm / 2),
		Vec3(0.1, 0.1, arm),
		paint,
		QuatDeg3(0, yaw_of(right), 0)
	)
	local heads = {
		traffic_light.Head{
			name = "fog_traffic_signal",
			parent = root,
			position = pole + UP * 5.5 - right * reach,
			yaw = yaw,
			horizontal = true,
			slots = {{color = "red"}, {color = "yellow"}, {color = "green"}},
		},
		traffic_light.Head{
			name = "fog_traffic_signal_pole",
			parent = root,
			position = pole + UP * 2.6 - info.direction * 0.2,
			yaw = yaw,
			slots = {{countdown = true}, {color = "red"}, {color = "yellow"}, {color = "green"}},
		},
	}

	for _, offset in ipairs(info.offsets) do
		LANES[#LANES + 1] = {
			axis = info.axis,
			direction = info.direction,
			right = right,
			offset = offset,
			stop = stop,
			speed = info.axis == "main" and 13.9 or 11,
			heads = heads,
			cars = {},
		}
	end
end

local PAINTS = {
	Color(0.02, 0.02, 0.022, 1),
	Color(0.6, 0.6, 0.62, 1),
	Color(0.8, 0.8, 0.78, 1),
	Color(0.35, 0.02, 0.02, 1),
	Color(0.03, 0.06, 0.15, 1),
	Color(0.25, 0.25, 0.26, 1),
}
local glass = Material.FromConfig{Color = Color(0.02, 0.02, 0.025, 1), Roughness = 0.08, Metallic = 0}
local HEADLIGHT = Color.FromKelvin(5500)
local TAIL = Color(1, 0.015, 0, 1)
local CAR_LENGTH = 4.5
local TAIL_LUMEN = {[false] = 40, [true] = 350}

local function spot(parent, position, rotation, color, lumen, inner, outer, radius, shadows)
	local ent = Entity.New{Name = "car_light", Parent = parent}
	ent:AddComponent("transform")
	ent.transform:SetPosition(position)
	ent.transform:SetRotation(rotation)
	local light = ent:AddComponent("light_spot")
	light:SetColor(color)
	light:SetLumen(lumen)
	light:SetInnerCone(inner)
	light:SetOuterCone(outer)
	light:SetSourceRadius(radius)
	light:SetOcclusionMap(shadows)
	return light
end

local function car(lane, s)
	local ent = Entity.New{Name = "car", Parent = root}
	ent:AddComponent("transform")
	ent.transform:SetRotation(QuatDeg3(0, yaw_of(lane.direction), 0))
	local right = Vec3(1, 0, 0)
	local paint = Material.FromConfig{
		Color = PAINTS[math.floor(rand() * #PAINTS) + 1],
		Roughness = 0.35,
		Metallic = 0,
	}
	box(ent, "car_body", UP * 0.65, Vec3(1.8, 0.7, CAR_LENGTH), paint)
	box(ent, "car_cabin", UP * 1.25 - FORWARD * 0.3, Vec3(1.6, 0.55, 2.4), glass)
	local tails = {}

	for _, side in ipairs{-1, 1} do
		local front = FORWARD * (CAR_LENGTH / 2) + right * (side * 0.65) + UP * 0.72
		local low_beam = spot(
			ent,
			front + FORWARD * 0.05,
			QuatDeg3(-3, 0, 0),
			HEADLIGHT,
			1000,
			6,
			30,
			0.04,
			true
		)
		low_beam:SetCutoff(true)
		low_beam:SetCutoffAngle(2.4)
		box(
			ent,
			"car_headlight",
			front,
			Vec3(0.28, 0.1, 0.04),
			lens(HEADLIGHT, low_beam, Vec3(0.28, 0.1, 0))
		)
		local back = -FORWARD * (CAR_LENGTH / 2) + right * (side * 0.7) + UP * 0.8
		local tail = spot(
			ent,
			back - FORWARD * 0.05,
			QuatDeg3(0, 180, 0),
			TAIL,
			TAIL_LUMEN[false],
			30,
			75,
			0.05,
			false
		)
		box(ent, "car_tail", back, Vec3(0.3, 0.1, 0.04), lens(TAIL, tail, Vec3(0.3, 0.1, 0)))
		tails[#tails + 1] = tail
	end

	local entry = {
		entity = ent,
		s = s,
		speed = lane.speed,
		braking = false,
		tails = tails,
	}
	table.insert(lane.cars, entry)
end

for _, lane in ipairs(LANES) do
	local count = lane.axis == "main" and 3 or 2

	for i = 1, count do
		car(lane, LENGTH / 2 - (i - 0.5) * LENGTH / count - rand() * 10)
	end
end

local ACCELERATION = 2
local BRAKING = 3.5
local GAP = 2.5
local time = 0
local running = true

commands.Add("fog_traffic_fog=number[120]", function(visibility)
	shell.SetNight(visibility, 3000)
end)

commands.Add("fog_traffic_pause", function()
	running = not running
end)

event.AddListener("Update", "fog_traffic", function()
	if not root:IsValid() then return event.destroy_tag end

	local dt = running and math.min(system.GetFrameTime(), 0.1) or 0
	time = time + dt

	for _, lane in ipairs(LANES) do
		local color, left = signal(lane.axis, time)

		for _, head in ipairs(lane.heads) do
			head:Set(color)
			head:SetCountdown(math.ceil(left), color)
		end

		local cars = lane.cars

		for i, entry in ipairs(cars) do
			local leader = cars[(i - 2) % #cars + 1]
			local room = (leader.s - entry.s) % LENGTH - CAR_LENGTH - GAP

			if leader == entry then room = math.huge end

			local front = entry.s + CAR_LENGTH / 2
			local to_stop = lane.stop - front

			if
				color ~= "green" and
				to_stop > -0.5 and
				(
					color == "red" or
					to_stop >= entry.speed * entry.speed / (
						2 * BRAKING
					)
				)
			then
				room = math.min(room, to_stop)
			end

			local allowed = math.min(lane.speed, math.sqrt(2 * BRAKING * math.max(room, 0)))
			local braking = allowed < entry.speed - 0.05 or entry.speed < 0.5

			if allowed < entry.speed then
				entry.speed = math.max(allowed, entry.speed - 2 * BRAKING * dt)
			else
				entry.speed = math.min(allowed, entry.speed + ACCELERATION * dt)
			end

			entry.s = entry.s + entry.speed * dt

			if entry.s > LENGTH / 2 then entry.s = entry.s - LENGTH end

			entry.entity.transform:SetPosition(lane.direction * entry.s + lane.right * lane.offset)

			if braking ~= entry.braking then
				entry.braking = braking

				for _, light in ipairs(entry.tails) do
					light:SetLumen(TAIL_LUMEN[braking])
				end
			end
		end
	end
end)

shell.SetNight(120, 3000)
shell.Spawn(root, Vec3(-45, CURB, MAIN / 2 + 1.5), yaw_of(Vec3(1, 0, 0)))
