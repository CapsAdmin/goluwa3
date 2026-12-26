local T = import("test/environment.lua")
local pac_outfit = import("lua/pac3/outfit.lua")

local function part(self, children)
	return {self = self, children = children or {}}
end

local function clip(angles)
	return part{ClassName = "clip", Angles = angles, Position = {x = 0, y = 0, z = 0}}
end

local outfit = {
	children = {
		part(
			{ClassName = "model", Name = "w physics", Model = "models/weapons/w_physics.mdl"},
			{
				part(
					{ClassName = "model", Name = "w toolgun", Model = "models/weapons/w_toolgun.mdl"},
					{
						clip{p = 0, y = 0, r = 0},
						clip{p = 90, y = 0, r = 0},
						clip{p = 0, y = 90, r = 0},
						part{ClassName = "model", Name = "first attach point", Size = 0},
					}
				),
				part(
					{
						ClassName = "model",
						Name = "model 7",
						PositionOffset = {x = 1, y = 0, z = 0},
						AngleOffset = {p = 0, y = 90, r = 0},
					},
					{
						part{ClassName = "model", Name = "screen"},
					}
				),
			}
		),
		part{ClassName = "model", Name = "elsewhere"},
	},
}

T.Test("a pac3 outfit keeps its attach points, offsets and clip planes from the named root part down", function()
	local records, info = pac_outfit.ToRecords(outfit, {Parent = "model", Root = "w physics"})
	local by_guid = {}

	for _, record in ipairs(records) do
		by_guid[record.guid] = record
	end

	T(by_guid[info.Nodes["w physics"]].parent)["=="]("model")
	T(info.Nodes["first attach point"] ~= nil)["=="](true)
	T(info.Models["first attach point"])["=="](nil)
	T(info.Nodes.elsewhere)["=="](nil)
	T(#by_guid[info.Models["w toolgun"]].components.visual.ClipPlanes)["=="](3)
	-- model 7 has a position and angle offset, which its node has for its model and children
	local node = by_guid[info.Nodes["model 7"]]
	T(node.components.transform.PositionOffset ~= nil)["=="](true)
	T(node.components.transform.RotationOffset ~= nil)["=="](true)
	T(by_guid[info.Nodes.screen].parent)["=="](node.guid)
	T(info.Models["model 7"])["=="](node.guid)
end)

T.Test("the report says which parts of an outfit convert, which are dropped and what was not read of them", function()
	local report = import("lua/pac3/report.lua").Report(
		{
			part(
				{ClassName = "group", Name = "my outfit"},
				{
					part(
						{ClassName = "model", Name = "hat", TextureFilter = 1, Translucent = false},
						{
							part({ClassName = "event", Event = "speed"}, {part{ClassName = "effect"}}),
						}
					),
				}
			),
		},
		{Parent = "root", Defaults = {Translucent = {false}}}
	)
	T(#report)["=="](4)
	T(report[1].Status)["=="]("converted")
	T(report[2].Status)["=="]("converted")
	T(table.concat(report[2].Ignored, " "))["=="]("TextureFilter")
	T(report[3].Status)["=="]("converted")
	T(report[4].Status)["=="]("dropped")
end)

T.Test("parts worn by the player go on the bones of its model, and a part under an unconverted part is kept", function()
	local records = pac_outfit.ToRecords(
		{
			part(
				{ClassName = "group", Name = "my outfit"},
				{
					part(
						{ClassName = "model", Name = "hat"},
						{
							part{ClassName = "model", Name = "feather"},
						}
					),
					part(
						{ClassName = "event", Event = "speed"},
						{
							part{ClassName = "model", Name = "glove", Bone = "right hand"},
							part{ClassName = "model", Name = "aura", Bone = "None"},
						}
					),
				}
			),
		},
		{Parent = "root", Model = "player"}
	)
	local by_name = {}

	for _, record in ipairs(records) do
		by_name[record.properties.Name] = record
	end

	-- the group is a plain node where the wearer stands, and what is in it stays under it, on its bone
	T(by_name["my outfit"].parent)["=="]("player")
	T(by_name["my outfit"].components.transform.Attachment)["=="](nil)
	T(by_name.hat.parent)["=="]("pac_my outfit")
	T(by_name.hat.components.transform.Attachment)["=="]("ValveBiped.Bip01_Head1")
	-- under a model a part that names no bone sits at that model's origin
	T(by_name.feather.components.transform.Attachment)["=="](nil)
	T(by_name.glove.parent)["=="]("pac_my outfit")
	T(by_name.glove.components.transform.Attachment)["=="]("ValveBiped.Bip01_R_Hand")
	T(by_name.aura.components.transform.Attachment)["=="](nil)
	-- a part on no bone is at the wearer's origin
	T(by_name.aura.parent)["=="]("pac_my outfit")
end)

T.Test("a sound part is a sound emitter of its game and saved web files", function()
	local records = pac_outfit.ToRecords(
		{
			part(
				{ClassName = "group", Name = "my outfit"},
				{
					part{
						ClassName = "sound",
						Name = "zap",
						Sound = "Ambient/Machines/zap[1,3].wav;*weapons/pistol/pistol_fire2.wav;Weapon_Pistol.Single;music/song.mp3",
						Pitch = 0.5,
						Volume = 2,
					},
					part(
						{
							ClassName = "ogg",
							Name = "voice",
							URL = "https://example.com/saved.ogg;https://example.com/gone.ogg",
							PlayCount = 0,
							MinPitch = 0.5,
							MaxPitch = 0.5001,
						},
						{part{ClassName = "proxy", VariableName = "Pitch", Expression = "2"}}
					),
					part{
						ClassName = "ogg",
						Name = "paused",
						URL = "https://example.com/saved.ogg",
						PauseOnHide = true,
					},
					part{
						ClassName = "sound",
						Name = "steps",
						Sound = "player/footsteps/dirt1.wav",
						PlayOnFootstep = true,
					},
				}
			),
		},
		{
			Parent = "root",
			ResolveURL = function(url)
				return url:find("saved", 1, true) and "pac3/assets/saved.ogg" or nil
			end,
		}
	)
	local sounds, limits = {}, {}

	for _, record in ipairs(records) do
		local script = record.components["script:pac_sound_proxy"]
		sounds[record.properties.Name] = record.components.sound_emitter
		limits[record.properties.Name] = script and script.Values.Limits
	end

	-- a game sound is a wav under sound/, one of each number of a range; sound scripts and mp3 are left out
	T(table.concat(sounds.zap.Paths, " "))["=="](
		"sound/ambient/machines/zap1.wav sound/ambient/machines/zap2.wav sound/ambient/machines/zap3.wav sound/weapons/pistol/pistol_fire2.wav"
	)
	T(sounds.zap.Pitch)["=="](0.5 * 2.55)
	-- a game sound is no louder than 1
	T(sounds.zap.Volume)["=="](1)
	T(sounds.zap.WhenHidden)["=="]("stop")
	T(limits.zap)["=="](nil)
	T(table.concat(sounds.voice.Paths, " "))["=="]("pac3/assets/saved.ogg")
	T(sounds.voice.Loop)["=="](true)
	-- the random pitch of a web sound is added to its pitch, which a proxy sets
	T(sounds.voice.PitchRange.x)["=="](0.5)
	T(limits.voice[1])["=="](1)
	T(sounds.paused.WhenHidden)["=="]("pause")
	-- one that plays on footsteps only plays when told to
	T(sounds.steps.Trigger)["=="]("call")
end)
