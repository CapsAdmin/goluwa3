-- glw: --3d --background --no-audio
-- dressed people of addons/gnm_head in the photo studio: what they cost when they stand still, move their faces, their bones, and both
local frame_benchmark = import("goluwa/render3d/core/frame_benchmark.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local source_pose = import("lua/components/source_pose.lua")
local COUNT = tonumber(os.getenv("CROWD_COUNT") or 24)
-- as many different ones, each has a model of its own
local DIFFERENT = tonumber(os.getenv("CROWD_DIFFERENT") or 6)
local ROW, SPACING = 6, 0.85
local SEQUENCES = {"walk_all", "run_all_01", "idle_all_01", "taunt_dance_base"}
-- how many flexes of a face move at once
local FLEXES = 12
local OUTFITS = {"scientist", "sweater_jeans", "t_shirt_jeans", "tweed_suit"}
local people = {}
local phase = {}

local function spawn()
	for i = 1, COUNT do
		local which = (i - 1) % DIFFERENT
		local entity = Entity.New{
			Name = "person " .. i,
			Parent = Entity.World,
			transform = {
				Scale = Vec3(1, 1, 1) / 0.75,
				Position = Vec3(
					((i - 1) % ROW - (ROW - 1) / 2) * SPACING,
					0,
					-math.floor((i - 1) / ROW) * SPACING
				),
			},
			model = {ModelPath = ""},
			animator = {},
			face_skin = {},
			flex = {},
			eyes = {AutoBlink = false, AutoLook = false},
			dressed_body = {
				Outfit = OUTFITS[which % #OUTFITS + 1],
				Build = which >= #OUTFITS and {weight = 0.2, muscle = 0.1 * which} or nil,
			},
			source_pose = {Profile = "gmod_player", Mirror = true},
		}
		entity.transform:SetRotation(QuatDeg3(0, -90, 0))
		people[i] = entity
	end
end

local function is_ready()
	for i, entity in ipairs(people) do
		local rig, body = entity.animator:GetRig(), entity.dressed_body

		if
			not body:IsReady() or
			not body.worn or
			not rig or
			not rig.skinned or
			#rig.skinned < 3
		then
			return false
		end

		if not entity.is_set_up then
			entity.is_set_up = true
			source_pose.AddDonorClips(entity.source_pose, entity.animator.skeleton)
			local sequence = SEQUENCES[i % #SEQUENCES + 1]
			-- one that does not exist would leave them standing still
			assert(table.has_value(entity.animator:GetSequenceNames(), sequence), sequence)
			entity.animator:SetSequence(sequence)
			entity.animator:Restart()
			entity.animator:SetTime(i * 0.37)
			local names = entity.flex:GetFlexNames()
			table.sort(names)
			entity.flex_names = {}

			for k = 1, FLEXES do
				entity.flex_names[k] = names[math.floor((k - 0.5) / FLEXES * #names) + 1]
			end
		end
	end

	return true
end

local function enter(name, bones, flexes)
	return {
		name = name,
		enter = function()
			if not people[1] then spawn() end

			phase = {bones = bones, flexes = flexes, is_new = true}
		end,
		ready = is_ready,
	}
end

system.SetFixedFrameTime(1 / 60)
local time = 0

event.AddListener("Update", "character_crowd", function()
	if not people[1] or not is_ready() then return end

	time = time + 1 / 60

	if phase.is_new then
		phase.is_new = nil

		for _, entity in ipairs(people) do
			entity.animator:SetPlaying(phase.bones)
		end
	end

	if not phase.flexes then return end

	for i, entity in ipairs(people) do
		for k, name in ipairs(entity.flex_names) do
			local low, high = entity.flex:GetFlexRange(name)
			local share = 0.5 + 0.5 * math.sin(time * (2 + k * 0.3) + i + k)
			entity.flex:SetFlexByName(name, low + (high - low) * share * 0.7)
		end
	end
end)

local phases = {
	{name = "nobody"},
	enter("standing", false, false),
	enter("faces", false, true),
	enter("bones", true, false),
	enter("faces and bones", true, true),
}

if os.getenv("CROWD_PHASE") then
	phases = {phases[2], phases[tonumber(os.getenv("CROWD_PHASE"))]}
end

frame_benchmark.Run{
	name = "character crowd",
	fov = 50,
	ev = 8,
	warmup = 2,
	lead_in = 1.5,
	measure = tonumber(os.getenv("CROWD_SECONDS") or 5),
	load = function()
		import("lua/examples/render3d/photo_studio.lua")
		import("lua/studio/face_lights.lua")
		import("lua/studio/studio.lua").Apply("Face Front")
	end,
	view = function()
		return Vec3(0, 1.7, 4.6), -8, 0
	end,
	phases = phases,
}
