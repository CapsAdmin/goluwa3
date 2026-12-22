-- a scratch scene for checking a conversion: wears a pac3 outfit of Garry's Mod's data/pac3/ on a gmod
-- player model in an empty scene and saves views of it to tmp/. Set the PAC_SHOT_ globals first:
-- luajit glw --3d --background --no-audio --exit-on-error lua 'PAC_SHOT_OUTFIT="finished/robots/megawoman.txt" dofile("addons/pac3/lua/pac3/shot.lua")'
local OUTFIT = PAC_SHOT_OUTFIT or "finished/public/bear adult base.txt"
import("goluwa/steam/steam.lua").MountSourceGame("gmod")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local vfs = import("goluwa/vfs.lua")
local system = import("goluwa/system.lua")
local Shot = import("goluwa/render3d/core/shot.lua")
local pac_outfit = import("addons/pac3/lua/pac3/outfit.lua")
local outfit_pac = import("lua/pac3/register.lua")
import("addons/game/lua/autorun/characters.lua")
-- PAC_SHOT_DATA: a part tree to wear instead of the file (PAC_SHOT_OUTFIT then only names the pictures)
local data = PAC_SHOT_DATA or pac_outfit.Load(assert(outfit_pac.FindOutfit(OUTFIT)))

-- PAC_SHOT_ONLY: a Lua pattern, model parts whose "name model" in lower case does not match (and that hold no part that does) are hidden
-- PAC_SHOT_SHOW_WEARER: the wearer stays visible
do
	local function walk(node)
		local keep = false

		for _, child in ipairs(node.children or node) do
			if walk(child) then keep = true end
		end

		local part = node.self

		-- PAC_SHOT_NOCLIP: clip parts are left out
		if PAC_SHOT_NOCLIP and node.children then
			for i = #node.children, 1, -1 do
				if node.children[i].self.ClassName == "clip" then
					table.remove(node.children, i)
				end
			end
		end

		if part then
			if PAC_SHOT_SHOW_WEARER and part.ClassName == "entity" then
				part.HideEntity = false
				part.Alpha = 1
			end

			if PAC_SHOT_ONLY and part.ClassName == "model" then
				if (tostring(part.Name) .. " " .. tostring(part.Model)):lower():find(PAC_SHOT_ONLY) then
					keep = true
				elseif not keep then
					part.Hide = true
				else
					part.Alpha = 0
					part.Size = part.Size
				end
			end
		end

		return keep
	end

	walk(data)
end

local _, info = outfit_pac.Register(
	"pac_shot",
	data,
	{
		BoneScale = not PAC_SHOT_NODE_SCALE,
		ResolveURL = outfit_pac.ResolveURL,
		PlayerModel = PAC_PLAYER_MODEL or "models/player/alyx.mdl",
		BoneScale = PAC_BONE_SCALE,
	}
)
print("PACSHOT missing", #info.Missing, table.concat(info.Missing, " "))
print("PACSHOT hide owner", info.HideOwner)
print("PACSHOT owner animations", #info.OwnerAnimations)
Entity.New{
	transform = {Position = Vec3(0, -0.5, 0), Scale = Vec3(20, 1, 20)},
	model = {
		ModelPath = "models/box.lua",
		MaterialConfig = {Color = Color(0.4, 0.4, 0.4, 1), Roughness = 0.9, Metallic = 0},
	},
}
Entity.New{
	transform = {Rotation = QuatDeg3(-50, 150, 0)},
	light_sun = {Color = Color(1, 1, 1), Intensity = 1},
}
local character = Entity.New{
	transform = {},
	character_pose = {},
	prefab = {Path = PAC_SHOT_PREFAB or "pac_shot"},
}
character.character_pose:SetRestPose(not PAC_SHOT_ANIMATED)

if PAC_SHOT_SETUP then PAC_SHOT_SETUP(character) end

-- PAC_SHOT_MOVE: metres a second the wearer moves, as a Vec3
if PAC_SHOT_MOVE then
	import("goluwa/event.lua").AddListener("Update", "pac_shot_move", function(dt)
		character.transform:SetPosition(character.transform:GetPosition() + PAC_SHOT_MOVE * dt)
	end)
end

local name = OUTFIT:match("([^/]+)%.txt$"):gsub(" ", "_") .. (PAC_SHOT_TAG or "")
local FOV = math.rad(28)
-- PAC_SHOT_FAR: how many times further away the cameras are, for an outfit larger than a person
local FAR = PAC_SHOT_FAR or 1

local function far(views)
	for _, view in pairs(views) do
		view.Position = view.Position * FAR
	end

	return views
end

Shot.Sequence(
	PAC_SHOT_VIEWS and
		PAC_SHOT_VIEWS(Vec3, QuatDeg3) or
		far{
			{Position = Vec3(3.6, 0.95, 0), Rotation = QuatDeg3(0, 90, 0), FOV = FOV},
			{Position = Vec3(0, 0.95, 3.6), Rotation = QuatDeg3(0, 0, 0), FOV = FOV},
			{Position = Vec3(-2.6, 1.5, -2.6), Rotation = QuatDeg3(-10, -135, 0), FOV = FOV},
			-- an animated wearer faces -z, not +x as the rest pose does
			PAC_SHOT_ANIMATED and
			{Position = Vec3(0, 0.95, -3.6), Rotation = QuatDeg3(0, 180, 0), FOV = FOV} or
			nil,
			PAC_SHOT_ANIMATED and
			{Position = Vec3(-1.6, 0.6, -3.0), Rotation = QuatDeg3(5, 208, 0), FOV = FOV} or
			nil,
		},
	function(texture, _, i)
		if PAC_SHOT_AFTER then PAC_SHOT_AFTER(character, i) end

		print(
			"PACSHOT saved",
			texture:SaveWithoutAlpha(
				"tmp/pac_" .. name .. "_" .. (
						{"front", "side", "back", "ahead", "low"}
					)[i] .. ".png"
			)
		)
	end,
	{settle = 1.5, wait_loaded = true},
	function()
		-- PAC_SHOT_PRINT: prints the world scale of the nodes whose prefab node holds this text
		if PAC_SHOT_PRINT then
			for _, child in ipairs(character:GetChildrenList()) do
				local node = tostring(child.prefab_node)

				if node:find(PAC_SHOT_PRINT) and child.transform then
					local m = child.transform:GetWorldMatrix()
					local sx = math.sqrt(m.m00 ^ 2 + m.m01 ^ 2 + m.m02 ^ 2)
					local sy = math.sqrt(m.m10 ^ 2 + m.m11 ^ 2 + m.m12 ^ 2)
					local sz = math.sqrt(m.m20 ^ 2 + m.m21 ^ 2 + m.m22 ^ 2)
					print(
						"PACNODE",
						node,
						sx,
						sy,
						sz,
						child.transform:GetAttachment(),
						child.transform:GetInheritScale()
					)
					print("PACNODE   at", Vec3(m.m30, m.m31, m.m32) / 0.01905)

					if child.visual then
						local a = child.visual:GetWorldAABB()
						print(
							"PACNODE   box",
							Vec3(a.min_x, a.min_y, a.min_z) / 0.01905,
							Vec3(a.max_x, a.max_y, a.max_z) / 0.01905
						)
					end
				end
			end
		end

		system.ShutDown(0)
	end
)
