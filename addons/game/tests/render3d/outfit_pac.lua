local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local steam = import("goluwa/steam/steam.lua")
local vfs = import("goluwa/vfs.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local units = import("goluwa/static_world/units.lua")
local outfit_source = import("lua/outfit_source.lua")
local outfit_pac = import("lua/outfit_pac.lua")
import("addons/game/lua/autorun/characters.lua")
local OBJ = [[
v 0 0 0
v 10 0 0
v 0 10 0
v 0 0 10
f 1 2 3
f 1 3 4
f 1 4 2
f 2 4 3
]]

local function part(self, children)
	return {self = self, children = children or {}}
end

local function world(entity)
	local x, y, z = entity.transform:GetWorldMatrix():GetTranslation()
	return Vec3(x, y, z)
end

T.Test3D("a pac3 outfit is worn on the bones of a gmod player model, an obj model turned from Source axes, a bone merged model on its skeleton", function()
	steam.MountSourceGame("gmod")

	if not vfs.IsFile(outfit_source.Model) then
		return T.Unavailable("gmod content not mounted")
	end

	local path = "os:" .. vfs.GetStorageDirectory("working_directory") .. "storage/logs/outfit_pac_test.obj"
	assert(vfs.Write(path, OBJ))
	local definition, info = outfit_pac.Register(
		"outfit_pac_test",
		{
			part(
				{ClassName = "group", Name = "outfit"},
				{
					part{
						ClassName = "model",
						Name = "hat",
						Model = "http://example.com/u/1/shapes/corner.obj",
						Size = 2,
					},
					part{
						ClassName = "model",
						Name = "glove",
						Model = "http://example.com/gone.obj",
						Bone = "right hand",
					},
					part{
						ClassName = "model",
						Name = "suit",
						Model = "models/player/eli.mdl",
						BoneMerge = true,
						Position = {x = 0, y = 50, z = 0},
					},
				}
			),
		},
		{
			ResolveURL = function(url)
				return url:find("corner", 1, true) and path:sub(4) or nil
			end,
		}
	)
	T(#info.Missing)["=="](1)
	local character = Entity.New{transform = {}, character_pose = {}, prefab = {Path = "outfit_pac_test"}}
	character.character_pose:SetRestPose(true)
	local hat = character.prefab:GetNode("pac_hat")
	local mesh = character.prefab:GetNode("pac_hat_model")
	local model = character.prefab:GetNode("model")

	T.WaitUntil(
		function()
			return model.animator and
				model.animator:GetRig() and
				mesh.visual and
				not mesh.visual:IsLoading()
		end,
		30
	)

	model.animator:Animate(1 / 60)
	-- the hat hangs on the head bone, well above the feet
	T(world(hat).y)[">"](1.2)
	-- the corner's edge along the obj x axis (Source forward) points along the hat's -z, 10 Source units * 2
	local tip = mesh.transform:GetWorldMatrix():TransformVector(Vec3(10, 0, 0))
	local expected = hat.transform:GetWorldMatrix():TransformVector(Vec3(0, 0, -20 * units.meters))
	T((tip - expected):GetLength())["<"](1e-4)
	-- a bone merged model has its bones where the wearer's are, wherever its part is
	local suit = character.prefab:GetNode("pac_suit_model")

	T.WaitUntil(function()
		return suit.animator and suit.animator:GetRig()
	end, 30)

	suit.bone_merge:OnLateUpdate()
	local bone = "ValveBiped.Bip01_R_Hand"
	local x, y, z = suit.animator:GetRig():GetBonePosition(bone)
	local wx, wy, wz = model.animator:GetRig():GetBonePosition(bone)
	T((Vec3(x, y, z) - Vec3(wx, wy, wz)):GetLength())["<"](1e-4)
	T((world(suit) - world(model)):GetLength())["<"](1e-4)
	character:Remove()
	vfs.Delete(path)
end)

T.Test3D("a pac3 part with an event is shown and hidden as its wearer picks up a weapon, a Half-Life 2 one by its pac3 name, and as a pac_event command is given", function()
	local system = import("goluwa/system.lua")
	local weapons = import("lua/weapons.lua")
	local pac_event = import("lua/source_loader/pac_event.lua")
	import("lua/components/weapon_holder.lua")
	steam.MountSourceGame("gmod")

	if not vfs.IsFile(outfit_source.Model) then
		return T.Unavailable("gmod content not mounted")
	end

	weapons.Register(
		"weapon_hl2_outfit_pac_probe",
		{Slot = 1},
		{},
		[[
local objects = import("goluwa/objects/objects.lua")
return objects.CreateTemplate("outfit_pac_probe"):Register()
]]
	)
	outfit_pac.Register(
		"outfit_pac_event_test",
		{
			part(
				{ClassName = "group", Name = "outfit"},
				{
					-- shown only while the probe is held
					part(
						{
							ClassName = "model",
							Name = "armed",
							Model = "models/props_junk/watermelon01.mdl",
						},
						{
							part{
								ClassName = "event",
								Event = "weapon_class",
								Arguments = "weapon_outfit_pac_probe@@1",
								Operator = "equal",
								Invert = true,
							},
						}
					),
					-- hidden while the command is on
					part(
						{
							ClassName = "model",
							Name = "quiet",
							Model = "models/props_junk/watermelon01.mdl",
						},
						{part{ClassName = "event", Event = "command", Arguments = "outfit_pac_speak@@0"}}
					),
				}
			),
		}
	)
	-- worn as the game's players wear one: an entity of its own on the character
	local character = Entity.New{transform = {}, character_pose = {}, weapon_holder = {}}
	Entity.New{
		Name = "outfit",
		Parent = character,
		prefab = {Path = "outfit_pac_event_test"},
		visibility = {},
	}
	character.character_pose:SetRestPose(true)
	local nodes = {}

	for _, child in ipairs(character:GetChildrenList()) do
		if child.script and child.script.instance and child.script.instance.Events then
			nodes[child:GetName()] = child
		end
	end

	local function shown()
		system.SetFrameNumber(system.GetFrameNumber() + 1)
		local out = {}

		for _, name in ipairs{"armed", "quiet"} do
			nodes[name].script.instance:UpdateEvents()
			out[#out + 1] = nodes[name].visibility_hidden and "hidden" or "shown"
		end

		return table.concat(out, " ")
	end

	T(shown())["=="]("hidden shown")
	local weapon = character.weapon_holder:Give("weapon_hl2_outfit_pac_probe")
	T(shown())["=="]("shown shown")
	pac_event.Command("outfit_pac_speak", 1)
	T(shown())["=="]("shown hidden")
	pac_event.Command("outfit_pac_speak", 0)
	weapon:Remove()
	T(shown())["=="]("hidden shown")
	character:Remove()
end)
