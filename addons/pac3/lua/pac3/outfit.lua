local vfs = import("goluwa/vfs.lua")
local units = import("goluwa/static_world/units.lua")
local pac_scripts = import("lua/pac3/scripts.lua")
-- what a part does over time is gathered as the Values of one script, which is split into the scripts it needs
-- at the end (scripts.lua)
local PART_SCRIPT = pac_scripts.Pending
local pac_event = import("lua/pac3/event.lua")
local prop_data = import("lua/source_loader/prop_data.lua")
local tuning = import("lua/pac3/tuning.lua")
local pac_files = import("lua/pac3/files.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local pac_outfit = {}
local FORWARD = Vec3(0, 0, -1)
-- pac3 takes the coordinates of an obj file as Source ones, so its mesh is turned from Source axes to ours and
-- sized from Source units. The turn is a third of the way around (1, -1, -1): x to -z, y to -x, z to y
local OBJ_AXIS = Vec3(1, -1, -1):GetNormalized()
local OBJ_ROTATION = QuatFromAxis(math.pi * 2 / 3, OBJ_AXIS)

if OBJ_ROTATION:VecMul(Vec3(1, 0, 0)).z > 0 then
	OBJ_ROTATION = QuatFromAxis(-math.pi * 2 / 3, OBJ_AXIS)
end

local OBJ_ROTATION_INVERSE = OBJ_ROTATION:GetConjugated()
local DEFAULT_MODEL = "models/dav0r/hoverball.mdl"
-- see files.lua
pac_outfit.Load = pac_files.Load
pac_outfit.CreateResolver = pac_files.CreateResolver
pac_outfit.FindMovedPath = pac_files.FindMovedPath
-- pac3 names bones by a friendly form of their name: "right hand" for ValveBiped.Bip01_R_Hand, "head" for
-- ValveBiped.Bip01_Head1. These are its replacements, in its order
local BONE_REPLACEMENTS = {
	{"Anim_Attachment", "attach"},
	{"RH", "right hand"},
	{"LH", "left hand"},
	{"_L_", " left "},
	{"_R_", " right "},
	{"%p", " "},
	{"ValveBiped", ""},
	{"Bip01", ""},
	{"Neck1", "neck"},
	{"Head1", "head"},
	{"Toe0", "toe"},
	{"lowerarm", "lower arm"},
	{"Bip", ""},
	{" R", " right"},
	{" L", " left"},
}

function pac_outfit.GetFriendlyBoneName(real)
	local friendly = real

	for _, replacement in ipairs(BONE_REPLACEMENTS) do
		friendly = friendly:gsub(replacement[1], replacement[2])
	end

	return (friendly:match("^%s*(.-)%s*$"):lower():gsub("(.-)(%d+)", "%1 %2"))
end

-- the bones of the Source player skeleton by their friendly name
local PLAYER_BONES = {}

do
	local function add(name)
		name = "ValveBiped." .. name
		PLAYER_BONES[pac_outfit.GetFriendlyBoneName(name)] = name
	end

	for _, name in ipairs{"Pelvis", "Spine", "Spine1", "Spine2", "Spine4", "Neck1", "Head1"} do
		add("Bip01_" .. name)
	end

	for _, side in ipairs{"L", "R"} do
		for _, name in ipairs{
			"Clavicle",
			"UpperArm",
			"Forearm",
			"Hand",
			"Thigh",
			"Calf",
			"Foot",
			"Toe0",
			"Ulna",
			"Wrist",
			"Elbow",
			"Bicep",
			"Shoulder",
			"Trapezius",
		} do
			add("Bip01_" .. side .. "_" .. name)
		end

		for finger = 0, 4 do
			for _, joint in ipairs{"", "1", "2"} do
				add("Bip01_" .. side .. "_Finger" .. finger .. joint)
			end
		end

		add("Anim_Attachment_" .. side .. "H")
	end
end

-- the bone of the player skeleton a friendly name stands for, or the name itself for a bone of another model
function pac_outfit.GetBoneName(friendly)
	return PLAYER_BONES[friendly:lower()] or friendly
end

local function vector(v)
	return v and Vec3(v.x, v.y, v.z) or Vec3()
end

local function position(v)
	return v and units.PositionToEngine(vector(v)) or Vec3()
end

local function rotation(a)
	return a and units.AnglesToEngine(a.p, a.y, a.r) or Quat(0, 0, 0, 1)
end

-- the bones of a Source model, when one of them is turned or moved from the model's own axes: an old outfit's
-- Scale is along each bone's axes and not the model's
local get_turned_roots

do
	local cache = {}

	local function find(path)
		local mdl = import("addons/source_loader/lua/model_decoders/mdl.lua")
		local ok, skeleton = pcall(mdl.LoadSkeleton, (path:gsub("%.mdl$", "")))

		if not ok or not skeleton then return false end

		local roots = {}
		local turned = false
		local bind = skeleton.BindLocal

		for i = 0, skeleton.BoneCount - 1 do
			local o = i * 7
			list.insert(roots, skeleton.BoneNames[i + 1])

			if
				math.abs(bind[o + 6]) < 0.9999 or
				math.abs(bind[o]) + math.abs(bind[o + 1]) + math.abs(bind[o + 2]) > 1e-4
			then
				turned = true
			end
		end

		cache[path .. " bones"] = roots
		cache[path .. " skeleton"] = skeleton
		return turned and roots or false
	end

	-- what moving the bone of the model at path by a Source position, in the space of the bone above it, and
	-- turning it by a Source angle is as a move and a turn in the bone's own space, as it is bound:
	-- {x, y, z, qx, qy, qz, qw}. Nothing for a model without that bone
	function pac_outfit.GetBoneMove(path, bone, x, y, z, pitch, yaw, roll)
		if not (path and path:ends_with(".mdl")) then return end

		if cache[path] == nil then cache[path] = find(path) end

		local skeleton = cache[path .. " skeleton"]

		if not skeleton then return end

		for i = 0, skeleton.BoneCount - 1 do
			if skeleton.BoneNames[i + 1]:lower() == bone:lower() then
				local o = i * 7
				local bind = skeleton.BindLocal
				-- the skeleton's bones have the engine's axes, as the model does
				local moved = Quat(bind[o + 3], bind[o + 4], bind[o + 5], bind[o + 6]):GetConjugated():VecMul(units.PositionToEngine(Vec3(x, y, z)))
				local turned = units.AnglesToEngine(pitch, yaw, roll)
				return {moved.x, moved.y, moved.z, turned.x, turned.y, turned.z, turned.w}
			end
		end
	end

	-- the bone of the model at path that pac3 shows under a friendly name, or the player skeleton's bone of that
	-- name when the model has none
	function pac_outfit.FindBone(path, friendly)
		if path and path:ends_with(".mdl") then
			if cache[path] == nil then cache[path] = find(path) end

			for _, name in ipairs(cache[path .. " bones"] or {}) do
				if
					name:lower() == friendly:lower() or
					pac_outfit.GetFriendlyBoneName(name) == friendly:lower()
				then
					return name, true
				end
			end

			-- a model's attachment points are named as they are
			local skeleton = cache[path .. " skeleton"]

			if skeleton and skeleton.Attachments and skeleton.Attachments[friendly:lower()] then
				return friendly:lower(), true
			end
		end

		return pac_outfit.GetBoneName(friendly), false
	end

	-- the rotation and position of the one bone of a Source model that has no more, when it is turned or moved
	function pac_outfit.FindSingleBone(path)
		if not path:ends_with(".mdl") then return end

		local key = path .. " single"

		if cache[key] == nil then
			local mdl = import("addons/source_loader/lua/model_decoders/mdl.lua")
			local ok, rotation, position = pcall(mdl.GetSingleBone, (path:gsub("%.mdl$", "")))
			cache[key] = ok and
				rotation and
				(
					math.abs(rotation.w) < 0.9999 or
					position:GetLength() > 1e-6
				)
				and
				{rotation, position} or
				false
		end

		if cache[key] then return cache[key][1], cache[key][2] end
	end

	-- the first sequence of the Source model at path, which is the one Garry's Mod has a model in that no
	-- animation part plays: often not its idle (a dropship's engines point down in its first and back in idle)
	function pac_outfit.GetFirstSequence(path)
		if not (path and path:ends_with(".mdl")) then return end

		if cache[path] == nil then cache[path] = find(path) end

		local skeleton = cache[path .. " skeleton"]
		local clip = skeleton and skeleton.Clips and skeleton.Clips[1]
		return clip and clip.Name or nil
	end

	-- the names of the bones of the Source model at path, nil when it cannot be read
	function pac_outfit.GetBoneNames(path)
		if not (path and path:ends_with(".mdl")) then return end

		if cache[path] == nil then cache[path] = find(path) end

		return cache[path .. " bones"]
	end

	-- the bone a bone part of the model at path is on. pac3 puts one that names a bone the model lacks on the
	-- model's first bone (a part left on "head" under a scanner sizes the scanner's body)
	function pac_outfit.FindPartBone(path, friendly)
		local bone, found = pac_outfit.FindBone(path, friendly)

		if not found then
			local names = pac_outfit.GetBoneNames(path)

			if names and names[1] then return names[1], true end
		end

		return bone, found
	end

	-- the names of the bones under a bone of the model at path, all the way down
	function pac_outfit.GetBoneDescendants(path, bone)
		local out = {}

		if not pac_outfit.GetBoneNames(path) then return out end

		local skeleton = cache[path .. " skeleton"]

		if not skeleton then return out end

		local under = {}

		for i = 0, skeleton.BoneCount - 1 do
			local parent = skeleton.parents[i]

			if skeleton.BoneNames[i + 1] == bone then
				under[i] = false
			elseif parent >= 0 and under[parent] ~= nil then
				under[i] = true
				out[#out + 1] = skeleton.BoneNames[i + 1]
			end
		end

		return out
	end

	function get_turned_roots(path)
		if not path:ends_with(".mdl") then return false end

		if cache[path] == nil then cache[path] = find(path) end

		return cache[path]
	end
end

-- how the one bone of a TF2 item sits in the model as Garry's Mod draws it: at the origin, its first axis up
local ITEM_BONE_ROTATION = Quat(0.5, 0.5, 0.5, 0.5)

local function get_scale(part)
	local scale = part.Scale and units.ScaleToEngine(vector(part.Scale)) or Vec3(1, 1, 1)

	-- an old outfit's model with AlternativeScaling is sized by its Size, and has no Scale: it is saved as zero
	if part.AlternativeScaling and scale.x == 0 and scale.y == 0 and scale.z == 0 then
		scale = Vec3(1, 1, 1)
	end

	-- OverallSize is from old outfits: pac3 no longer has it, it sized every bone of the model
	local size = (part.Size or 1) * (part.OverallSize or 1)
	-- a negative scale mirrors the model
	return Vec3(scale.x * size, scale.y * size, scale.z * size)
end

-- Garry's Mod makes a bone's scale one unit long when it is longer than 32 (ManipulateBoneScale), the size of
-- the model counted in. Outfits lean on it: the android's thrusters are the ankles of a dropship sized 0.025
-- with those bones sized 1010, which would be fifty metres across and is a good metre. node_scale: the size
-- of the model's node, which the bone has on top of its own
local function limit_bone_scale(scale, node_scale)
	local nx = node_scale and math.abs(node_scale.x) or 1
	local ny = node_scale and math.abs(node_scale.y) or 1
	local nz = node_scale and math.abs(node_scale.z) or 1
	local x, y, z = scale[1] * nx, scale[2] * ny, scale[3] * nz
	local length = math.sqrt(x * x + y * y + z * z)

	if length <= 32 or nx == 0 or ny == 0 or nz == 0 then return scale end

	return {x / length / nx, y / length / ny, z / length / nz}
end

-- a clip part keeps what is in front of it (its forward axis) on its parent model, one unit past its position.
-- the plane is in the frame the model's children live in, scaled into the model's mesh space
-- the plane is in the frame the model's children live in, turned (for an obj) and scaled into the model's mesh space
local function get_clip_plane(part, scale, turn)
	local normal = rotation(part.Angles):VecMul(FORWARD)
	local d = normal:GetDot(position(part.Position)) + units.meters

	if turn then normal = turn:VecMul(normal) end

	normal = normal * scale
	return {normal.x, normal.y, normal.z, d}
end

local function is_zero(v)
	return not v or v.x == 0 and v.y == 0 and v.z == 0
end

-- the bone a part is on: its own, or the one it gets when it names none. "none" in any case is the origin
local function get_bone(part, default)
	local bone = part.Bone or default

	if not bone or bone == "" or bone:lower() == "none" then return nil end

	return bone
end

-- pac3's bones that are not bones but where the wearer aims, and which way a part on one faces (the game's
-- aim_point component). The ones that only hit the world or props hit everything here
local AIM_BONES = {
	["hitpos"] = "normal",
	["hit position"] = "normal",
	["hitpos_world_props"] = "normal",
	["hitpos_world"] = "normal",
	["hitpos_world_noang"] = "none",
	["hitpos_ent_ang"] = "aim",
	["hitpos_ent_ang_zero_pitch"] = "level",
}
-- see event.lua
pac_outfit.DefaultState = pac_event.DefaultState

-- the source of the script the parts of an outfit run
-- bone sizes ({x, y, z} by bone) and moves ({x, y, z, qx, qy, qz, qw} by bone) as the entries of a bone_pose's
-- Bones, which is what the editor shows: one a bone, by name. With named, only the bones in it get an entry,
-- the ones a bone part is on, and the sizes of the others are returned as well: the size of the model itself
-- and of the bones under a bone part that sizes them with it are on every bone, and are not something to edit
-- a bone at a time
function pac_outfit.ToBoneEntries(scales, transforms, named)
	local names, seen = {}, {}
	local others = {}

	for bone, scale in pairs(scales or {}) do
		if named and not named[bone] then others[bone] = scale end
	end

	for _, map in ipairs{scales or {}, transforms or {}} do
		for bone in pairs(map) do
			if not seen[bone] and not others[bone] then
				seen[bone] = true
				names[#names + 1] = bone
			end
		end
	end

	table.sort(names)
	local entries = {}

	local function differs(values, rest)
		for i = 1, 3 do
			if math.abs(values[i] - rest) > 1e-6 then return true end
		end

		return false
	end

	-- a bone that is its own size, where it is and turned as it is has no entry
	for _, bone in ipairs(names) do
		local entry = {Bone = bone}
		local scale, move = scales and scales[bone], transforms and transforms[bone]

		if scale and differs(scale, 1) then
			entry.Scale = {scale[1], scale[2], scale[3]}
		end

		if move then
			local angles = Quat(move[4], move[5], move[6], move[7]):GetAngles()
			local position = {move[1], move[2], move[3]}
			angles = {math.deg(angles.x), math.deg(angles.y), math.deg(angles.z)}

			if differs(position, 0) then entry.Position = position end

			if differs(angles, 0) then entry.Angles = angles end
		end

		if entry.Scale or entry.Position or entry.Angles then
			entries[#entries + 1] = entry
		end
	end

	return entries, others
end

-- the BoneScales and BoneTransforms of a model whose bone parts follow events. bones is {Model = its path,
-- Scales = bone to {x, y, z} and Moves = bone to {x, y, z, pitch, yaw, roll} of the parts that are always
-- there, Parts = {{Events, Scales, Moves}} of the ones events hide or proxies move (those also have Bone, Rest
-- and Proxied for the part script)}, shown[i] is whether Parts[i] is, and moved[i] its Moves of this frame if a
-- proxy sets them. It runs every frame for a moved bone, and unpack would be compiled anew each time
function pac_outfit.GetBonePose(bones, shown, moved)
	local scales, moves = {}, {}

	for bone, scale in pairs(bones.Scales) do
		scales[bone] = {scale[1], scale[2], scale[3]}
	end

	for bone, move in pairs(bones.Moves) do
		moves[bone] = {move[1], move[2], move[3], move[4], move[5], move[6]}
	end

	for i, part in ipairs(bones.Parts) do
		if shown[i] then
			for bone, scale in pairs(part.Scales) do
				local old = scales[bone] or {1, 1, 1}
				scales[bone] = {old[1] * scale[1], old[2] * scale[2], old[3] * scale[3]}
			end

			for bone, move in pairs(moved and moved[i] or part.Moves) do
				local old = moves[bone] or {0, 0, 0, 0, 0, 0}
				moves[bone] = {}

				for n = 1, 6 do
					moves[bone][n] = old[n] + move[n]
				end
			end
		end
	end

	local transforms = {}

	for bone, move in pairs(moves) do
		transforms[bone] = pac_outfit.GetBoneMove(bones.Model, bone, move[1], move[2], move[3], move[4], move[5], move[6])
	end

	return scales, transforms
end

pac_outfit.GetHidden = pac_event.GetHidden
pac_outfit.GetEvents = pac_event.GetEvents
-- the player models Garry's Mod knows by a short name ("gman" is models/player/gman_high.mdl), read from the
-- game's own list
local player_models

local function get_player_models()
	if not player_models then
		player_models = {}
		local source = vfs.Read("lua/includes/modules/player_manager.lua") or ""

		for name, path in source:gmatch("AddPlayerModel%(%s*\"([^\"]+)\",%s*\"[^\"]*\",%s*\"([^\"]+)\"") do
			player_models[name:lower()] = path:lower()
		end
	end

	return player_models
end

-- the path a model is given to be drawn with a material made of definition (see material.lua)
pac_outfit.AddMaterial = import("lua/pac3/material.lua").Add
-- the proxy parts under a part node that set one of variables, as the part script takes them: what is set,
-- the expression (or the input alone), and the part's own value, which an expression can leave in place
local PROXY_KINDS = {
	Angles = "angles",
	AngleOffset = "angle_offset",
	Position = "position",
	PositionOffset = "position_offset",
	Size = "size",
	Scale = "scale",
	Color = "color",
	Alpha = "alpha",
	Brightness = "brightness",
	-- of a sprite part
	SizeX = "size_x",
	SizeY = "size_y",
	-- of a sound part
	Pitch = "pitch",
	Volume = "volume",
	-- of an animation part: where in its sequence it starts
	Offset = "anim_offset",
}
-- what a part has of one of those when it does not say
local PROXY_DEFAULTS = {
	Size = {1},
	Scale = {1, 1, 1},
	Color = {255, 255, 255},
	Alpha = {1},
	Brightness = {1},
	SizeX = {1},
	SizeY = {1},
	Pitch = {1},
	Volume = {1},
	Offset = {0},
}
-- the parts that play a sound: "sound" plays a file of the game, the others a file from the web
local SOUND_CLASSES = {sound = true, ogg = true, sound2 = true, webaudio = true}

-- the sound emitter component of a sound part. A part names its sounds with ; between them, and a
-- [from,to] in a name stands for one of each number. Sounds from the web that are not saved are left out
local function get_sound(state, part)
	local legacy = part.ClassName == "sound"
	local paths = {}

	for entry in tostring(legacy and part.Sound or part.URL or part.Path or ""):gmatch("[^;]+") do
		local from, to = entry:match("%[(%-?%d+),(%-?%d+)%]")
		local names = {}

		if from then
			for i = tonumber(from), math.max(tonumber(to), tonumber(from)) do
				list.insert(names, (entry:gsub("%[.-%]", tostring(i))))
			end
		else
			names[1] = entry
		end

		for _, name in ipairs(names) do
			if name:find("^https?://") then
				local found = state.resolve and state.resolve(name)

				if found then list.insert(paths, found) end
			else
				-- Source's sound characters in front of a name say how to play it, they are not part of it
				name = name:lower():gsub("\\", "/"):gsub("^[%*#@><%^%)}%$!%?]+", ""):gsub("^/+", "")
				-- a name that is not a file is that of a sound script, which names files
				local files = {name}

				if
					not name:find("%.%w+$") or
					not name:find("/", 1, true) and
					not vfs.IsFile("sound/" .. name)
				then
					local script = prop_data.GetSounds(name)
					files = script and script.Waves or {}
				end

				for _, file in ipairs(files) do
					file = file:lower():gsub("\\", "/")

					-- nothing here decodes mp3
					if file:ends_with(".wav") or file:ends_with(".ogg") then
						list.insert(paths, "sound/" .. file)
					end
				end
			end
		end
	end

	if not paths[1] then return nil end

	local sound = {
		Paths = paths,
		Volume = math.min(math.max(part.Volume or 1, 0), legacy and 1 or 4),
		Level = tuning.SoundLevel,
		Order = part.Sequential == true and "sequence" or "random",
		Step = part.SequentialStep or 1,
		Overlap = part.Overlapping == true,
	}
	-- for the part script's proxies: how many times the sound's own speed a pitch of 1 is, and the most its
	-- volume is
	local limits

	if legacy then
		-- its pitch is a share of 255 percent, and a random pitch between two percentages takes its place
		limits = {2.55, 1}
		sound.Pitch = (part.Pitch or 0.4) * 2.55
		sound.Loop = part.Loop == true
		sound.WhenHidden = sound.Overlap and "keep" or "stop"

		if (part.MinPitch or 100) ~= (part.MaxPitch or 100) then
			sound.Pitch = 0
			sound.PitchRange = Vec2((part.MinPitch or 100) / 100, (part.MaxPitch or 100) / 100)
		end
	else
		limits = {1, 4}
		sound.Pitch = part.Pitch or 1
		sound.Loop = part.PlayCount == 0 or part.Loop == true
		-- one that does not loop and is told to stop when hidden rings out in pac3
		sound.WhenHidden = part.PauseOnHide and
			"pause" or
			(
				sound.Loop or
				not part.StopOnHide
			)
			and
			"stop" or
			"keep"

		if (part.MinPitch or 0) ~= (part.MaxPitch or 0) then
			sound.PitchRange = Vec2(part.MinPitch or 0, part.MaxPitch or 0)
		end
	end

	return sound, limits
end

local function get_proxies(node, variables)
	local out = {}

	for _, child in ipairs(node.children or {}) do
		local proxy = child.self

		if proxy.ClassName == "proxy" and proxy.Hide ~= true then
			for _, variable in ipairs(variables) do
				if proxy.VariableName == variable then
					local expression = proxy.Expression

					-- one without an expression is a function of an input, between Min and Max
					if not expression or expression == "" then
						local value = (
							"%s((%s() / %s + %s) * %s%s)"
						):format(
							proxy.Function or "sin",
							proxy.Input or "time",
							tostring(proxy.InputDivider or 1),
							tostring(proxy.Offset or 0),
							tostring(proxy.InputMultiplier or 1),
							proxy.Function == "mod" and ", " .. tostring(proxy.Max or 1) or ""
						)
						expression = (
							"%s + (%s - %s) * ((%s + 1) / 2) ^ %s"
						):format(
							tostring(proxy.Min or 0),
							tostring(proxy.Max or 1),
							tostring(proxy.Min or 0),
							value,
							tostring(proxy.Pow or 1)
						)
					end

					local base = node.self[variable]
					local angles = variable == "Angles" or variable == "AngleOffset"
					list.insert(
						out,
						{
							Kind = PROXY_KINDS[variable],
							Expression = expression,
							Axis = proxy.Axis or "",
							Additive = proxy.Additive == true,
							ZeroEyePitch = proxy.ZeroEyePitch == true,
							Base = type(base) == "number" and
								{base} or
								base and
								(
									angles and
									{base.p, base.y, base.r} or
									{base.x, base.y, base.z}
								)
								or
								PROXY_DEFAULTS[variable] or
								{0, 0, 0},
						}
					)
				end
			end
		end
	end

	return out[1] and out or nil
end

-- frame_guid is where children of the parent part live, model_guid the model whose bones they can be on, if there
-- the part another part names: several parts of an outfit can share a name (a marker "right foot" in two
-- groups), so the one nearest in the tree is taken, the group the asking part is in before the groups around it
-- the part with this UniqueID, of those that have a node
local function find_part_by_id(state, id)
	if not id or id == "" then return nil end

	for node in pairs(state.node_guids) do
		if node.self.UniqueID == id then return node end
	end
end

local function find_named_part(state, from, name)
	local function search(node, skip)
		for _, child in ipairs(node.children or {}) do
			if child ~= skip then
				if child.self and child.self.Name == name and child.self.ClassName ~= "bone" then
					return child
				end

				local found = search(child)

				if found then return found end
			end
		end
	end

	local inner, outer = from, state.parents[from]

	while outer do
		local found = search(outer, inner)

		if found then return found end

		inner, outer = outer, state.parents[outer]
	end
end

-- is one: the parent's, or the wearer's for parts that are not under a model. default_bone is the bone a part
-- that names none is on, which pac3 has as the head of the wearer
-- pac3 sizes a model, or the player, and leaves what is on its bones where the bone is drawn and as large as it
-- was made. The node takes the size back, so that it still follows whatever sizes the wearer as a whole
local function keep_size(state, transform, model_guid)
	-- a model that has its size to itself has nothing to take back
	if state.unpassed[model_guid] then return end

	local scale = state.node_scales[model_guid]

	if model_guid == state.wearer then
		scale = Vec3(state.owner_size, state.owner_size, state.owner_size)
	end

	if not scale or (scale.x == 1 and scale.y == 1 and scale.z == 1) then return end

	if
		scale.x > 0 and
		math.abs(scale.x - scale.y) < 1e-6 and
		math.abs(scale.y - scale.z) < 1e-6
	then
		transform.Position = transform.Position / scale.x
		transform.Scale = Vec3(1 / scale.x, 1 / scale.x, 1 / scale.x)
	else
		-- a model sized unevenly or mirrored has no size to take back
		transform.InheritScale = false
	end
end

-- the events that hide what is being converted, those of the parts it is under first
local function get_events(state)
	local out = {}

	for _, events in ipairs(state.event_stack) do
		for _, event in ipairs(events) do
			list.insert(out, event)
		end
	end

	return out
end

-- what hides a node hides everything under it, so one whose events the nodes above it already have needs no
-- script of its own. A part with a merged model keeps it: that model is not under the part's node, and its
-- script hides it there
local function drop_repeated_events(records)
	local by_guid, repeated = {}, {}

	local function events_of(record)
		local script = record.components.script
		return script and script.Values and script.Values.Events
	end

	for _, record in ipairs(records) do
		by_guid[record.guid] = record
	end

	for _, record in ipairs(records) do
		local events = events_of(record)
		local model = by_guid[record.guid .. "_model"]

		if events and not (model and model.components.bone_merge) then
			local above, up = {}, by_guid[record.parent]

			while up do
				for _, event in ipairs(events_of(up) or {}) do
					above[event] = true
				end

				up = by_guid[up.parent]
			end

			local covered = true

			for _, event in ipairs(events) do
				if not above[event] then covered = false end
			end

			if covered then list.insert(repeated, record) end
		end
	end

	-- only after all of them have been looked at, as each is measured against the ones above
	for _, record in ipairs(repeated) do
		record.components.script.Values.Events = nil
	end
end

-- the sprite component of a sprite part, and what the part script's proxies start from: {Size, SizeX, SizeY (in
-- Source units), red, green, blue (0 to 255), Alpha, the strength}. Its material is a Source one, which says
-- itself whether it is seen through walls. Source's warp materials bend what is behind them instead, those are
-- left out
local function get_sprite(state, part)
	local path = (part.SpritePath or "sprites/grip"):lower():gsub("\\", "/"):gsub("%.vmt$", "")

	if state.off_count > 0 or path:find("warp", 1, true) then return nil end

	local base = {
		part.Size or
		1,
		part.SizeX or
		1,
		part.SizeY or
		1,
		part.Color and
		part.Color.x or
		255,
		part.Color and
		part.Color.y or
		255,
		part.Color and
		part.Color.z or
		255,
		part.Alpha or
		1,
		tuning.SpriteStrength,
	}
	return {
		Material = "materials/" .. path .. ".vmt",
		Size = Vec2(units.LengthToEngine(base[1] * base[2]), units.LengthToEngine(base[1] * base[3])),
		Color = Color(
			base[4] / 255,
			base[5] / 255,
			base[6] / 255,
			math.max(base[7], 0) * tuning.SpriteStrength
		),
		IgnoreZ = part.IgnoreZ == true,
	},
	base
end

-- the beam component of a beam part: a strip from the part to its end point part, which is found when every
-- part has its node
local function get_beam(part)
	local path = (part.Material or "cable/rope"):lower():gsub("\\", "/"):gsub("%.vmt$", "")
	local from, to = part.StartColor, part.EndColor
	return {
		Material = pac_outfit.FindMovedPath("materials/" .. path .. ".vmt"),
		Width = units.LengthToEngine(part.Width or 1),
		WidthBend = units.LengthToEngine(part.WidthBend or 0),
		WidthBendSize = part.WidthBendSize or 1,
		StartWidth = part.StartWidthMultiplier or 1,
		EndWidth = part.EndWidthMultiplier or 1,
		WidthPower = part.WidthMorphPower or 1,
		Bend = units.LengthToEngine(part.Bend or 10),
		Frequency = part.Frequency or 1,
		Resolution = math.clamp(part.Resolution or 16, 1, 256),
		TextureStretch = part.TextureStretch or 1,
		TextureScroll = part.TextureScroll or 0,
		ScrollRate = part.ScrollRate or 0,
		StartColor = Color(
			(from and from.x or 255) / 255,
			(from and from.y or 255) / 255,
			(from and from.z or 255) / 255,
			part.StartAlpha or 1
		),
		EndColor = Color(
			(to and to.x or 255) / 255,
			(to and to.y or 255) / 255,
			(to and to.z or 255) / 255,
			part.EndAlpha or 1
		),
	}
end

local function get_light(state, part)
	return {
		Color = Color(
			(part.Color and part.Color.x or 255) / 255,
			(part.Color and part.Color.y or 255) / 255,
			(part.Color and part.Color.z or 255) / 255,
			1
		),
		Lumen = (part.Brightness or 1) * state.light_lumen,
		Range = units.LengthToEngine(part.Size or 100),
	}
end

-- a particles part as a gpu particle emitter. The basics: how many, for how long, how fast and how widely they
-- are thrown, their size, colour and alpha over their life, gravity, air resistance, spin and the sprite of their
-- Source material. nil for one with nothing to draw. Not done: particles that follow the part, FireOnce (none are made), collision, 3D particles,
-- position spread, animated textures and brownian motion
local UP_TO_FORWARD = QuatFromAxis(-math.pi / 2, Vec3(1, 0, 0))
-- pac3 makes the particles of a part with no delay once a frame
local FRAME = 1 / 60

local function get_particles(part)
	local life = math.clamp(part.DieTime or 3, 0.01, 50)
	local count = math.clamp(part.NumberParticles or 1, 0, 100)
	local rate = part.FireOnce and
		0 or
		math.min(count / math.max(part.FireDelay or 0.2, FRAME), 5000)
	local spread = part.Spread or 0.1
	local gravity = part.Gravity or {x = 0, y = 0, z = -50}
	local roll = math.deg(part.RollDelta or 0)
	local from, to = part.Color1 or {x = 255, y = 255, z = 255},
	part.Color2 or {x = 255, y = 255, z = 255}

	local function color(c, alpha)
		return {
			(
				c.x / 255
			) ^ 2.2,
			(
				c.y / 255
			) ^ 2.2,
			(
				c.z / 255
			) ^ 2.2,
			math.clamp(alpha / 255, 0, 1),
		}
	end

	local function keys(c)
		return {{0, color(c, part.StartAlpha or 255)}, {1, color(c, part.EndAlpha or 0)}}
	end

	local emitter = {
		Rate = rate,
		MaxParticles = math.clamp(math.ceil(rate * life * 1.2) + math.ceil(count), 1, 16384),
		Lifetime = {life, life},
		-- a particle is thrown ahead of the part and as much as Spread to any side of that, so a small one is a
		-- narrow cone and one well over 1 is every way
		Spread = math.min(math.deg(math.atan(math.abs(spread))) * (1 + math.min(math.abs(spread), 1)), 180),
		Speed = math.clamp(units.LengthToEngine(math.abs(part.Velocity or 250)), 0, 100),
		GravityScale = math.clamp(-units.LengthToEngine(gravity.z) / 9.81, -5, 5),
		Drag = math.clamp(part.AirResistance or 5, 0, 20),
		-- Source sizes are from the middle of the sprite to its edge
		Size = {
			Keys = {
				{0, math.clamp(units.LengthToEngine(part.StartSize or 2) * 2, 0, 10)},
				{1, math.clamp(units.LengthToEngine(part.EndSize or 20) * 2, 0, 10)},
			},
		},
		Color = {Keys = keys(from), MaxKeys = part.RandomColor and keys(to) or nil},
		Spin = roll ~= 0 and
			{math.clamp(-roll, -720, 720), math.clamp(roll, -720, 720)} or
			nil,
	}
	-- a particle with a length is a streak along the way it flies
	local first, last = part.StartLength or 0, part.EndLength or 0

	if first ~= 0 or last ~= 0 then
		emitter.Length = {
			math.clamp(units.LengthToEngine(math.abs(first)), 0, 100),
			math.clamp(units.LengthToEngine(math.abs(last)), 0, 100),
		}
	end

	if part.FireDuration and part.FireDuration > 0 then
		emitter.Loop = false
		emitter.Duration = math.min(part.FireDuration, 3600)
	end

	-- what they look like is the texture of their material, which adds its light to what is behind it when the
	-- material or the part says so and is lit like smoke otherwise
	local name = (part.Material or "effects/slime1"):lower():gsub("\\", "/"):gsub("%.vmt$", "")
	local ok, pcf = pcall(import, "lua/pcf.lua")
	local look = ok and not name:find("^https?://") and pcf.GetMaterial(name .. ".vmt") or nil
	local text = (vfs.Read("materials/" .. name .. ".vmt") or ""):lower()
	local shader = text:match("^%s*\"?([%w_]+)")

	-- one that bends what is behind it (heat haze) has nothing to draw here
	if shader == "refract" then return nil end

	-- a Sprite material's texture is light on black
	local additive = part.Additive == true or (look and look.additive) or shader == "sprite" or false

	if look then
		emitter.Shader = "sprite"
		emitter.ShaderParams = {Sprite = look.texture}
	end

	emitter.Lit = not additive
	emitter.AlphaFromColor = additive or nil
	emitter.Emissive = additive and 60000 * math.min(look and look.overbright or 1, 2) or 0
	return emitter
end

-- the file a model part is drawn with ("" when it is not here, which is noted in state.missing), and whether it
-- stands in for a TF2 item that moved
local function find_model(state, part)
	local model_path = part.Model or DEFAULT_MODEL
	local moved_item = false

	if model_path:find("^https?://") then
		-- a model from the web is used where the caller has it as a file, and left out otherwise
		local url = model_path
		model_path = state.resolve and state.resolve(url) or ""

		if model_path == "" then list.insert(state.missing, url) end
	else
		local asked = model_path:lower()
		model_path = pac_outfit.FindMovedPath(asked)
		moved_item = model_path ~= asked and asked:find("^models/player/items/") ~= nil

		-- a model from an addon that is not here is left out too, not drawn as an error. Without
		-- a Source game mounted nothing is here, and nothing is left out
		if
			model_path:ends_with(".mdl") and
			not vfs.IsFile(model_path)
			and
			vfs.IsFile("models/error.mdl")
		then
			list.insert(state.missing, model_path)
			model_path = ""
		end
	end

	return model_path, moved_item
end

-- gives the visual the material of a model part, and returns the material part it took it from if any
local function set_material(state, child, visual)
	local part = child.self
	-- the model is drawn with the material part it names or, when it names none, a material part
	-- under it
	local material = state.materials[part.Material]

	if not material and (part.Material or "") == "" then
		for _, sub in ipairs(child.children or {}) do
			if sub.self.ClassName == "material" and sub.self.BaseTexture then
				material = sub.self

				break
			end
		end
	end

	-- of a material part its texture and colour are used, with the model's own colour and
	-- brightness. A Material that is a web address is a texture too
	local texture = material and material.BaseTexture or part.Material

	if texture and texture:find("^_?https?://") then
		local url = texture:gsub("^_", "")
		texture = state.resolve and state.resolve(url) or ""

		if texture == "" then list.insert(state.missing, url) end
	elseif material and texture and texture ~= "" then
		texture = pac_outfit.FindMovedPath("materials/" .. texture:lower() .. ".vtf")

		if not vfs.IsFile(texture) then texture = "" end
	elseif not material and texture and texture ~= "" then
		visual.MaterialOverridePath = pac_outfit.FindMovedPath("materials/" .. texture:lower() .. ".vmt")
		texture = ""
	end

	if texture and texture ~= "" then
		-- a picture as the colour of a plain surface, which is a material that is all changes
		visual.MaterialConfig = {
			AlbedoTexture = texture,
			-- pac3 draws a model that is not fully opaque with its texture's alpha
			AlphaTest = ((part.Alpha or 1) < 1 or part.Translucent == true) or nil,
		}
	end

	return material
end

local function set_tint(part, material, visual)
	-- a material part's Color2 (0 to 1) is what tints a model in Source, its Color does nothing there
	local shade = material and material.Color2
	-- a model part's TintColor is the paint of a Team Fortress 2 item: it takes the place of the colour
	-- ($color2) of the item's materials that take paint, and black is no paint
	local paint = part.TintColor

	if paint and (paint.x ~= 0 or paint.y ~= 0 or paint.z ~= 0) then
		shade = {x = paint.x / 255, y = paint.y / 255, z = paint.z / 255}
	else
		paint = nil
	end

	if part.Color or part.Alpha or part.Brightness or shade then
		local color = part.Color or {x = 255, y = 255, z = 255}
		local brightness = part.Brightness or 1
		shade = shade or {x = 1, y = 1, z = 1}

		-- Source takes these as gamma values, a material's colour is linear here
		local function linear(value)
			return math.max(value, 0) ^ 2.2
		end

		local r = linear(color.x / 255 * shade.x * brightness)
		local g = linear(color.y / 255 * shade.y * brightness)
		local b = linear(color.z / 255 * shade.z * brightness)
		-- a surface gives back no more light than falls on it: a colour made brighter than white is as bright
		-- as it can be with its hue, not cut off a channel at a time, which washes it out
		local most = math.max(r, g, b)

		if most > 1 then r, g, b = r / most, g / most, b / most end

		visual.Tint = {r, g, b, part.Alpha or 1, Paint = paint and true or nil}
	end

	-- DoubleFace draws both sides and Fullbright takes no light
	if part.DoubleFace or part.Fullbright then
		visual.Tint = visual.Tint or {1, 1, 1, 1}
		visual.Tint.DoubleSided = part.DoubleFace and true or nil
		visual.Tint.Unlit = part.Fullbright and true or nil
	end
end

local add_children

-- the plane of a clip part under a model part, in the terms of the model it cuts. shape: how the model is sized
-- and turned {scale, turn, bone_rotation, bone_position, holder_rotation, holder_position, model_path}
local function get_model_clip(sub_part, shape)
	local scale, turn, model_path = shape.scale, shape.turn, shape.model_path
	local bone_rotation, bone_position = shape.bone_rotation, shape.bone_position
	local holder_rotation, holder_position = shape.holder_rotation, shape.holder_position
	local plane = get_clip_plane(
		sub_part,
		bone_rotation and Vec3(1, 1, 1) or scale,
		turn and OBJ_ROTATION_INVERSE
	)

	if bone_rotation then
		-- the plane is taken from where the model's children live into the model's mesh,
		-- through the sizing along the bone's axes from where the bone is
		local normal = Vec3(plane[1], plane[2], plane[3])
		local sized = bone_rotation:VecMul(holder_rotation:GetConjugated():VecMul(normal) * scale)
		plane = {
			sized.x,
			sized.y,
			sized.z,
			plane[4] - normal:GetDot(holder_position) + sized:GetDot(bone_position),
		}
	end

	-- a clip on a bone the model has is held against that bone where it is drawn, not sized
	-- with it. The model's own size is kept apart for the visual to put in
	local clip_bone, own = nil, false

	if not bone_rotation and not turn and model_path:lower():ends_with(".mdl") then
		clip_bone, own = pac_outfit.FindBone(model_path:lower(), sub_part.Bone or "head")
	end

	if own and #(pac_outfit.GetBoneNames(model_path:lower()) or {}) > 1 then
		local normal = rotation(sub_part.Angles):VecMul(FORWARD)
		plane = {
			normal.x,
			normal.y,
			normal.z,
			normal:GetDot(position(sub_part.Position)) + units.meters,
			Bone = clip_bone,
			Scale = {scale.x, scale.y, scale.z},
		}
	end

	return plane
end

-- what the animation part under a model part makes of its animator, adding to the values of the part's script what
-- it has to do over time. Returns the animator and whether the script is needed
local function get_model_animation(sub, values)
	local sub_part = sub.self
	local animator, scripted
	-- of several names pac3 plays one at random
	local sequence = sub_part.SequenceName:match("^[^;]*")
	local plain = (
			sub_part.Offset or
			0
		) == 0 and
		(
			sub_part.Min or
			0
		) == 0 and
		(
			sub_part.Max or
			1
		) == 1 and
		not sub_part.PingPongLoop and
		not sub_part.InvertFrames and
		sub_part.Loop ~= false
	-- a proxy on the animation part's Offset says where in the sequence the model is
	local offset_proxy = get_proxies(sub, {"Offset"})

	if offset_proxy then
		values.Proxies = values.Proxies or {}

		for _, proxy in ipairs(offset_proxy) do
			list.insert(values.Proxies, proxy)
		end
	end

	if plain and not offset_proxy then
		animator = {
			Sequence = sequence,
			Speed = sub_part.Rate or 1,
			Playing = (sub_part.Rate or 1) ~= 0,
		}
	else
		-- where in the sequence the model is comes from the part's script (script.lua)
		animator = {Sequence = sequence, Playing = false, Loop = false}
		values.Animate = true
		values.AnimRate = sub_part.Rate or 1
		values.AnimOffset = sub_part.Offset or 0
		values.AnimMin = sub_part.Min or 0
		values.AnimMax = sub_part.Max or 1
		values.AnimPingPong = sub_part.PingPongLoop == true
		values.AnimLoop = sub_part.Loop ~= false
		values.AnimInvert = sub_part.InvertFrames == true
		scripted = true
	end

	return animator, scripted
end

local function has_bone_merge(node)
	for _, child in ipairs(node.children or {}) do
		-- only a model part is asked: the report takes a part that is asked for more for one that converts
		if
			child.self.ClassName == "model" and
			child.self.BoneMerge or
			has_bone_merge(child)
		then
			return true
		end
	end

	return false
end

-- the model of a model part: on the part's node where it can be, on a node of its own under it where not
local function add_model(state, child, node, model_guid)
	local part = child.self
	local guid, name, record, values = node.guid, node.name, node.record, node.values
	local proxied = node.proxied
	-- the part's node holds the model on a child: lists show the node as a model
	record.properties.Kind = "model"

	-- the model and the children of a model part are placed from past its offsets, before its scale
	if not is_zero(part.PositionOffset) then
		record.components.transform.PositionOffset = position(part.PositionOffset)
	end

	if not is_zero(part.AngleOffset) then
		record.components.transform.RotationOffset = rotation(part.AngleOffset)
	end

	local model_path, moved_item = find_model(state, part)
	local model

	-- a model with no size or no opacity is not drawn: it is a marker for what is under it
	-- unless a proxy sets the one that is nothing
	if
		model_path ~= "" and
		(
			(
				part.Size or
				1
			) ~= 0 or
			proxied.size
		)
		and
		(
			(
				part.Alpha or
				1
			) ~= 0 or
			proxied.alpha
		)
	then
		local scale = get_scale(part)
		local raw_scale = part.Scale and vector(part.Scale) or Vec3(1, 1, 1)
		local mirrored = raw_scale.x * raw_scale.y * raw_scale.z * (part.Size or 1) < 0
		local turn
		local is_obj = model_path:lower():ends_with(".obj")

		if is_obj then
			local raw = part.Scale and vector(part.Scale) or Vec3(1, 1, 1)
			local size = (part.Size or 1) * units.meters
			scale = Vec3(raw.x * size, raw.y * size, raw.z * size)
			turn = OBJ_ROTATION
		end

		-- old outfits were made when a model's Scale sized each of its bones along the bone's own axes.
		-- Garry's Mod draws them along the model's axes since 2013, which is not how they were meant
		-- to look (a hat's bone is seldom turned like the hat). The bones are scaled and the node is
		-- not, unless options.BoneScale is false. A Size alone has no axes to get wrong: the model is
		-- then sized as a whole, from its origin, bones and all, as pac3 does it now. Sizing each bone
		-- where it is would leave a model of many bones (a scanner) as long as it was, only thinner
		local bone_scales
		local even = math.abs(scale.x - scale.y) < 1e-6 and math.abs(scale.y - scale.z) < 1e-6
		local roots = state.bone_scale and
			not part.BoneMerge and
			not even and
			get_turned_roots(model_path:lower())

		if roots then
			bone_scales = {}

			for _, bone in ipairs(roots) do
				bone_scales[bone] = {scale.x, scale.y, scale.z}
			end

			scale = Vec3(1, 1, 1)
		end

		-- a model with one bone is not skinned: it is sized on two nodes instead, the outer one turned
		-- like the bone and sized, the inner one turning the model back
		local bone_rotation, bone_position

		if (state.bone_scale or moved_item) and not part.BoneMerge and not bone_scales then
			bone_rotation, bone_position = pac_outfit.FindSingleBone(model_path:lower())
		end

		-- where the outer node puts that bone: where the model has it or, for a TF2 item that stands
		-- in for one that moved, where the old items had theirs: at the model's origin, pointing up.
		-- The item that moved can be made another way round than the one the outfit was built on
		local holder_rotation, holder_position = bone_rotation, bone_position

		if bone_rotation and moved_item then
			holder_rotation, holder_position = ITEM_BONE_ROTATION, Vec3()
		end

		-- a bone merged model takes the bones of the model it is on: it sits where that model does,
		-- whatever the part's own place and size
		local merged = part.BoneMerge and model_guid
		local transform = record.components.transform
		-- the model has its own node when it is placed apart from what is under the part (an obj is turned,
		-- an item that moved stands elsewhere), when what is on the part's node would size or turn it anew
		-- (look_at, aim_point, the wearer's size), when a proxy hides the model and not the parts under it,
		-- and when a merged model under it takes its size from it
		local own_node = merged or
			is_obj or
			moved_item and
			bone_rotation or
			record.components.look_at or
			record.components.aim_point or
			transform.Scale or
			proxied.alpha and
			child.children and
			child.children[1] or
			has_bone_merge(child)
		model = own_node and guid .. "_model" or guid
		-- its bone parts size the bones of this model
		state.bone_scales[model] = bone_scales or {}
		state.model_paths[model] = model_path:lower()
		state.node_scales[model] = not merged and scale or nil
		state.unpassed[model] = not own_node or nil
		local planes = {}
		local animator

		for _, sub in ipairs(child.children or {}) do
			local sub_part = sub.self

			if sub_part.ClassName == "clip" then
				list.insert(
					planes,
					get_model_clip(
						sub_part,
						{
							scale = scale,
							turn = turn,
							model_path = model_path,
							bone_rotation = bone_rotation,
							bone_position = bone_position,
							holder_rotation = holder_rotation,
							holder_position = holder_position,
						}
					)
				)
			elseif sub_part.ClassName == "animation" and sub_part.SequenceName then
				local scripted
				animator, scripted = get_model_animation(sub, values)

				if scripted then
					record.components.script = record.components.script or {Source = PART_SCRIPT, Values = values}
				end
			end
		end

		local visual = {
			ModelPath = model_path,
			Skin = part.Skin or 0,
			ClipPlanes = planes[1] and planes or nil,
			-- Invert draws a model's back faces, the way Garry's Mod does: a model mirrored by a
			-- negative scale is inside out there until it is set. An obj is not followed: it is inside
			-- out there without Invert and outfits set it for that, so it is turned right side out
			-- With DoubleFace both sides are drawn whatever Invert is, so it is right side out too
			FlipWinding = (
					(
						is_obj or
						part.DoubleFace
					)
					and
					mirrored or
					not is_obj and
					not part.DoubleFace and
					part.Invert == true
				)
				or
				nil,
		}
		local material = set_material(state, child, visual)
		set_tint(part, material, visual)

		-- its size sizes what is skinned to each of its bones, where the bone is. An outfit wears a
		-- whole character as a suit this way: the model made tiny, and bone parts under it that make
		-- the calves or the pelvis large again
		if merged and not (scale.x == 1 and scale.y == 1 and scale.z == 1) then
			for _, bone in ipairs(pac_outfit.GetBoneNames(model_path:lower()) or {}) do
				state.bone_scales[model][bone] = {scale.x, scale.y, scale.z}
			end
		end

		local placed = {Scale = scale, Rotation = turn}

		if bone_rotation and not merged then
			placed.ScaleAlongBone = true

			-- an item that moved is put where the old ones had their bone
			if moved_item then
				placed.Rotation = holder_rotation * bone_rotation:GetConjugated()
				placed.Position = holder_position - placed.Rotation:VecMul(bone_position)
			end
		end

		-- a proxy on its Size or Scale sizes the node that has the size, one on its Color, Alpha or
		-- Brightness sets the tint (script.lua). A model that is sized by its bones is left as it is
		if (proxied.size or proxied.scale) and not bone_scales and not merged then
			local raw = part.Scale and vector(part.Scale) or Vec3(1, 1, 1)
			values.ScaleNode = model
			values.ScaleObj = is_obj
			values.ScaleBase = {part.Size or 1, raw.x, raw.y, raw.z}
		end

		if proxied.color or proxied.alpha or proxied.brightness then
			local color = part.Color or {x = 255, y = 255, z = 255}
			local by = material and material.Color2 or {x = 1, y = 1, z = 1}
			values.TintBase = {
				color.x,
				color.y,
				color.z,
				part.Alpha or
				1,
				part.Brightness or
				1,
				by.x,
				by.y,
				by.z,
			}
			visual.Tint = visual.Tint or {1, 1, 1, 1}
		end

		local parts = {
			visual = visual,
			animator = animator or
				{Playing = false, Sequence = pac_outfit.GetFirstSequence(model_path:lower())},
			bone_pose = {BoneScales = state.bone_scales[model]},
			-- the bones only the merged model has are as near their parents as the model is small
			bone_merge = merged and {Reach = math.max(scale.x, scale.y, scale.z)} or nil,
			-- a merged model is not under its part's node, which hides it with itself
			-- and so is one a proxy makes see through, which is hidden while it is
			visibility = merged and
				(
					state.off_count > 0 and
					{Visible = false} or
					state.event_stack[1] and
					{}
				)
				or
				proxied.alpha and
				{} or
				nil,
		}

		if own_node then
			parts.transform = merged and {} or placed
			list.insert(
				state.records,
				{
					guid = model,
					parent = merged or guid,
					properties = {Name = name .. " model"},
					components = parts,
				}
			)
		else
			local sized = proxied.size or proxied.scale

			if sized or not (scale.x == 1 and scale.y == 1 and scale.z == 1) then
				transform.Scale = scale
				transform.ScaleChildren = false
				transform.ScaleAlongBone = placed.ScaleAlongBone
			end

			-- what hides the part's node stays
			parts.visibility = record.components.visibility or parts.visibility

			for key, component in pairs(parts) do
				record.components[key] = component
			end
		end

		state.models[name] = state.models[name] or model
	end

	add_children(state, child, guid, model)
end

local function add_wearer_animation(state, child)
	local part = child.self
	-- an animation part that is not under a model is the wearer's: a sequence it is held in, or the
	-- way it holds a weapon. The last one shown is the one pac3 plays, and its events and those of
	-- the parts it is under say when it is shown
	local sequence = (part.SequenceName or ""):match("^[^;]*")
	local hold = (part.WeaponHoldType or "none"):lower()
	local animation

	if sequence ~= "" then
		animation = {
			Sequence = sequence,
			Rate = part.Rate or 1,
			Offset = part.Offset or 0,
			Min = part.Min or 0,
			Max = part.Max or 1,
			PingPong = part.PingPongLoop == true,
			Loop = part.Loop ~= false,
			Invert = part.InvertFrames == true,
		}
	elseif hold ~= "none" and hold ~= "" then
		animation = {HoldType = hold}
	end

	if animation then
		-- a proxy on its Offset says where in the sequence the wearer is
		animation.Proxies = animation.Sequence and get_proxies(child, {"Offset"}) or nil

		if state.event_stack[1] then animation.Events = get_events(state) end

		list.insert(state.owner_animations, animation)
	end
end

-- a holdtype part names the sequence the wearer is in for each thing it does (standing, walking, in the air,
-- ...) and one for everything it names none for. The attack and reload ones are not used
local HOLD_ACTS = {
	"StandIdle",
	"Walk",
	"Run",
	"CrouchIdle",
	"CrouchWalk",
	"Jump",
	"SwimIdle",
	"Swim",
	"Fallback",
	"Noclip",
	"Air",
	"Sitting",
}

local function add_wearer_hold(state, child)
	local part = child.self
	local acts

	for _, name in ipairs(HOLD_ACTS) do
		local sequence = part[name]

		if sequence and sequence ~= "" then
			acts = acts or {}
			acts[name] = sequence:lower()
		end
	end

	if not acts then return end

	local animation = {Acts = acts}

	if state.event_stack[1] then animation.Events = get_events(state) end

	list.insert(state.owner_animations, animation)
end

local function add_bone(state, child, model_guid)
	local part = child.self
	-- a bone part sizes what is skinned to a bone of the model it is under, or of the wearer, and
	-- moves and turns the bone with what is under it. The parts of one bone add up
	local target = model_guid or state.wearer
	local followed = part.FollowPartName
	-- one that events hide is kept apart with them, and adds to the rest while it is shown
	local live
	-- and so is one whose position or angles proxies set, which moves its bone anew every frame
	local proxied = {}

	if not (followed and followed ~= "") then
		for _, variable in ipairs{"Position", "PositionOffset", "Angles", "AngleOffset"} do
			local proxies = get_proxies(child, {variable})

			if proxies then
				list.insert(proxied, proxies)
				proxied[variable] = true
			end
		end
	end

	if (state.event_stack[1] or proxied[1]) and target and state.bone_scales[target] then
		live = {Events = get_events(state), Scales = {}, Moves = {}}
		state.bone_live[target] = state.bone_live[target] or {}
		list.insert(state.bone_live[target], live)
	end

	if target and not (followed and followed ~= "") then
		local px, py, pz, pitch, yaw, roll = 0, 0, 0, 0, 0, 0

		-- what a proxy sets is added while the outfit is worn, from the proxy's own value of it
		for _, name in ipairs{"Position", "PositionOffset"} do
			local v = part[name]

			if v and not (live and proxied[name]) then
				px, py, pz = px + v.x, py + v.y, pz + v.z
			end
		end

		-- one that looks where the eyes or another part are is left as it is
		if not part.EyeAngles and not (part.AimPartName and part.AimPartName ~= "") then
			for _, name in ipairs{"Angles", "AngleOffset"} do
				local a = part[name]

				if a and not (live and proxied[name]) then
					pitch, yaw, roll = pitch + a.p, yaw + a.y, roll + a.r
				end
			end
		end

		if live and proxied[1] then
			live.Bone = pac_outfit.FindPartBone(state.model_paths[target], part.Bone or "head")
			live.Rest = {px, py, pz, pitch, yaw, roll}
			live.Proxied = {}

			for i, proxies in ipairs(proxied) do
				live.Proxied[i] = proxies
			end
		elseif px ~= 0 or py ~= 0 or pz ~= 0 or pitch ~= 0 or yaw ~= 0 or roll ~= 0 then
			local bone = pac_outfit.FindPartBone(state.model_paths[target], part.Bone or "head")
			state.bone_named[target] = state.bone_named[target] or {}
			state.bone_named[target][bone] = true
			state.bone_moves[target] = state.bone_moves[target] or {}
			local moves = live and live.Moves or state.bone_moves[target]
			local move = moves[bone] or {0, 0, 0, 0, 0, 0}
			moves[bone] = {
				move[1] + px,
				move[2] + py,
				move[3] + pz,
				move[4] + pitch,
				move[5] + yaw,
				move[6] + roll,
			}
		end
	end

	local scales = live and live.Scales or target and state.bone_scales[target]
	local scale = get_scale(part)
	-- a bone is not mirrored by a negative size, only what the whole model is
	scale = Vec3(math.abs(scale.x), math.abs(scale.y), math.abs(scale.z))

	if scales and not (scale.x == 1 and scale.y == 1 and scale.z == 1) then
		local bone = pac_outfit.FindPartBone(state.model_paths[target], part.Bone or "head")
		local sized = {bone}
		state.bone_named[target] = state.bone_named[target] or {}
		state.bone_named[target][bone] = true

		-- ScaleChildren sizes the bones under it the same. With MoveChildrenToOrigin pac3 also
		-- draws them in to where the bone is, inside what is skinned to it: they are not drawn
		if part.ScaleChildren then
			for _, name in ipairs(pac_outfit.GetBoneDescendants(state.model_paths[target], bone)) do
				sized[#sized + 1] = name
			end
		end

		for i, name in ipairs(sized) do
			local old = scales[name] or {1, 1, 1}

			if i > 1 and part.MoveChildrenToOrigin then
				scales[name] = {0, 0, 0}
			else
				scales[name] = limit_bone_scale(
					{old[1] * scale.x, old[2] * scale.y, old[3] * scale.z},
					state.node_scales[target]
				)
			end
		end
	end

	-- a bone of a model that follows a part sits where that part is
	local followed = part.FollowPartName

	if model_guid and state.model_paths[model_guid] and followed and followed ~= "" then
		local bone, found = pac_outfit.FindBone(state.model_paths[model_guid], part.Bone or "head")
		local target = find_named_part(state, child, followed)

		if found and target then
			list.insert(state.follows, {model = model_guid, bone = bone, node = target})
		end
	end
end

-- the node of a part that has one: where the part is, on the bone it names, with the script of what it does over
-- time. Returns {guid, name, record, values = of its script, proxied = what its proxies set}
local function add_node(state, child, frame_guid, model_guid, default_bone)
	local part = child.self
	local class = part.ClassName
	state.count = state.count + 1
	local name = part.Name or class
	-- nodes are named after their part, so code finds them by name; a repeated name gets a number
	local guid = state.prefix .. name

	if state.used[guid] then guid = guid .. "_" .. state.count end

	state.used[guid] = true
	local transform = {Position = position(part.Position), Rotation = rotation(part.Angles)}
	local parent_guid = frame_guid
	local bone = model_guid and get_bone(part, default_bone)
	-- the tree keeps the outfit's shape where it can: a group at the wearer's level, or in such a group, is a
	-- plain node where the wearer stands, and what is in it stays under it. A node on a bone of the wearer is
	-- there whatever plain nodes it is under (a transform finds the bone of the model further up)
	local on_wearer = model_guid ~= nil and model_guid == state.wearer
	local aim_point
	local in_folder = on_wearer and state.folders[frame_guid]
	-- what a node on the wearer is under: its folder, the wearer's model without one
	local wearer_parent = in_folder and frame_guid or model_guid

	if class == "group" and on_wearer and (in_folder or frame_guid == state.top) then
		transform = {}
		parent_guid = wearer_parent
		state.folders[guid] = true
		bone = nil
	elseif bone and AIM_BONES[bone:lower()] then
		aim_point = {
			Facing = AIM_BONES[bone:lower()],
			Offset = transform.Position,
			OffsetRotation = transform.Rotation,
		}
		transform = {}
		parent_guid = on_wearer and wearer_parent or model_guid
		bone = nil
	elseif bone and state.model_paths[model_guid] then
		-- under a model part the bone is one of that model's. pac3 puts a part that names a bone the
		-- model does not have where the model is
		local name, found = pac_outfit.FindBone(state.model_paths[model_guid], bone)

		if found then
			transform.Attachment = name
			parent_guid = on_wearer and wearer_parent or model_guid
			keep_size(state, transform, model_guid)
		end
	elseif bone then
		transform.Attachment = state.bones(bone)
		parent_guid = on_wearer and wearer_parent or model_guid
		keep_size(state, transform, model_guid)
	end

	-- a part on no bone ("none") is where the wearer stands, not where the group around it is
	if not bone and part.Bone and on_wearer and class ~= "group" and not aim_point then
		parent_guid = wearer_parent
		keep_size(state, transform, model_guid)
	end

	local record = {
		guid = guid,
		parent = parent_guid,
		properties = {Name = name},
		-- a part that is switched off is there but not shown, and so is everything under it. One that
		-- events hide is hidden and shown by its script
		components = {
			transform = transform,
			visibility = state.off_count > 0 and
				{Visible = false} or
				state.event_stack[1] and
				{} or
				nil,
		},
	}
	record.components.aim_point = aim_point
	list.insert(state.records, record)
	state.names[name] = state.names[name] or guid
	state.node_guids[child] = guid
	-- what the part does over time is a script on its node (script.lua)
	local values = {}

	if state.event_stack[1] and state.off_count == 0 then
		values.Events = get_events(state)
	end

	-- one that jiggles neither where it is nor how it is turned only holds what is under it
	if class == "jiggle" and (part.JigglePosition ~= false or part.JiggleAngle ~= false) then
		record.components.spring_follow = {
			Speed = part.Speed or 1,
			Strain = part.Strain or 0.5,
			StopRadius = (part.StopRadius or 0) * units.meters,
		}
	end

	-- pac3 has names for things to face that are not parts, and EyeAngles faces where the wearer looks
	local aim_name = part.AimPartName or ""
	local aim_at, aim_axis

	if aim_name:find("LOCALEYES_YAW", 1, true) then
		aim_at, aim_axis = "camera", "yaw"
	elseif aim_name:find("LOCALEYES_PITCH", 1, true) then
		aim_at, aim_axis = "camera", "pitch"
	elseif aim_name:find("LOCALEYES", 1, true) or aim_name:find("PLAYEREYES", 1, true) then
		aim_at = "camera"
	elseif aim_name:find("NEAREST_LIFE_YAW", 1, true) then
		aim_at, aim_axis = "nearest", "yaw"
	elseif aim_name:find("NEAREST_LIFE", 1, true) then
		aim_at = "nearest"
	elseif aim_name == "" and part.EyeAngles then
		aim_at = "look"
	end

	if aim_name ~= "" or aim_at then
		local angles = part.Angles
		-- the part's own angles are added to the facing
		local look_at = {
			Angles = Vec3(angles and angles.p or 0, angles and angles.y or 0, angles and angles.r or 0),
			At = aim_at,
			Axis = aim_axis,
		}
		record.components.look_at = look_at

		if not aim_at then
			list.insert(
				state.aims,
				{
					look_at = look_at,
					record = record,
					node = child,
					name = aim_name,
					look = part.EyeAngles,
				}
			)
		end
	end

	-- its proxy parts set its angles and position from an expression
	local proxies = get_proxies(
		child,
		class == "model" and
			{"Angles", "Position", "Size", "Scale", "Color", "Alpha", "Brightness"} or
			class == "sprite" and
			{"Angles", "Position", "Size", "SizeX", "SizeY", "Color", "Alpha"} or
			SOUND_CLASSES[class] and
			{"Angles", "Position", "Pitch", "Volume"} or
			{"Angles", "Position"}
	)
	-- what the proxies of a model set besides where it is
	local proxied = {}

	for _, proxy in ipairs(proxies or {}) do
		proxied[proxy.Kind] = true
	end

	if class == "model" then
		local offsets = get_proxies(child, {"AngleOffset", "PositionOffset"})

		if offsets then
			proxies = proxies or {}

			for _, proxy in ipairs(offsets) do
				list.insert(proxies, proxy)
			end
		end
	end

	if proxies then values.Proxies = proxies end

	if class == "sprite" then
		local sprite, base = get_sprite(state, part)
		record.components.sprite = sprite

		if
			sprite and
			(
				proxied.size or
				proxied.size_x or
				proxied.size_y or
				proxied.color or
				proxied.alpha
			)
		then
			values.SpriteBase = base
		end
	end

	-- a sound is played by a sound emitter when the part is shown, or at every footstep of the wearer
	if SOUND_CLASSES[class] and state.off_count == 0 then
		local sound, limits = get_sound(state, part)
		record.components.sound_emitter = sound

		if sound and part.PlayOnFootstep then
			sound.Trigger = "call"
			record.components.footsteps = {}
		end

		if sound and (proxied.pitch or proxied.volume) then
			values.SoundLimits = limits

			-- a pitch from a proxy takes the place of a legacy sound's random one
			if proxied.pitch and limits[1] ~= 1 then sound.PitchRange = nil end
		end
	end

	if next(values) then
		record.components.script = {Source = PART_SCRIPT, Values = values}
	end

	return {
		guid = guid,
		name = name,
		record = record,
		values = values,
		proxied = proxied,
	}
end

function add_children(state, node, frame_guid, model_guid, default_bone)
	for _, child in ipairs(node.children or {}) do
		local part = child.self
		local class = part.ClassName
		local hides = state.hidden[child]

		if hides then state.hide = state.hide + 1 end

		-- a part node is hidden while it is worn by the events on it and on the parts it is under
		local off, events = state.off[child], state.events[child]

		if off then state.off_count = state.off_count + 1 end

		if events then list.insert(state.event_stack, events) end

		if
			class == "model" or
			class == "trail" or
			class == "beam" or
			class == "light" or
			class == "sprite" or
			class == "particles" or
			SOUND_CLASSES[class] or
			class == "group" or
			class == "jiggle"
		then
			local made = add_node(state, child, frame_guid, model_guid, default_bone)
			local guid = made.guid

			if class == "light" then
				made.record.components.light_point = get_light(state, part)
				add_children(state, child, guid, state.wearer, state.wearer and "head")
			elseif class == "model" then
				add_model(state, child, made, model_guid)
			else
				if class == "particles" and state.off_count == 0 then
					made.record.components.particle_emitter_gpu = get_particles(part)
					-- an emitter throws its particles up, a particles part ahead
					local transform = made.record.components.transform
					transform.Rotation = (transform.Rotation or Quat(0, 0, 0, 1)) * UP_TO_FORWARD
				end

				if class == "beam" and state.off_count == 0 then
					made.record.components.beam = get_beam(part)
					list.insert(state.beams, {node = child, record = made.record})
				end

				if class == "jiggle" then
					-- what is under a jiggle part is where the jiggle is, not on a bone
					add_children(state, child, guid)
				else
					add_children(state, child, guid, state.wearer, state.wearer and "head")
				end
			end
		else
			if class == "entity" then
				state.hide_owner = state.hide_owner or part.Alpha == 0 or part.HideEntity == true
				state.mute_footsteps = state.mute_footsteps or part.MuteFootsteps == true

				-- the wearer is drawn with the entity part's material, colour and brightness, as a model part is
				if state.off_count == 0 and not state.owner_visual then
					local visual = {}
					set_tint(part, set_material(state, child, visual), visual)

					if next(visual) then state.owner_visual = visual end
				end
			elseif class == "animation" and state.off_count == 0 and model_guid == state.wearer then
				add_wearer_animation(state, child)
			elseif class == "holdtype" and state.off_count == 0 and model_guid == state.wearer then
				add_wearer_hold(state, child)
			elseif class == "bone" and state.off_count == 0 then
				add_bone(state, child, model_guid)
			end

			-- a part that is not converted is not in the way of what is under it, which is placed as if it were
			-- under the part above
			add_children(state, child, frame_guid, model_guid, default_bone)
		end

		if hides then state.hide = state.hide - 1 end

		if off then state.off_count = state.off_count - 1 end

		if events then list.remove(state.event_stack) end
	end
end

-- turns a pac3 part tree into scene records (parents first) under the entity with guid options.Parent. With
-- options.Model, the guid of the wearer's model, parts that are not under a model part are put on its bones, the
-- head when they name none; without it they stay at options.Parent. options.ResolveURL(url) returns the path of
-- a model the outfit has as a web address (see pac_outfit.CreateResolver), the ones it has none for are listed
-- in the returned Missing and left out:
-- model parts become a pivot node (Position, Angles, Bone, and PositionOffset and AngleOffset as its offsets),
-- and a visual node (Scale * Size) with the clip parts below it as ClipPlanes and its animation part on its animator;
-- trail, light and invisible models are markers.
-- bone, proxy and event parts are behaviour and left to the caller. A part's pivot is the node prefix .. name, its visual
-- prefix .. name .. "_model"; Nodes and Models map part names to them, the first part of a name wins
function pac_outfit.ToRecords(data, options)
	options = options or {}
	local state = {
		records = {},
		names = {},
		models = {},
		count = 0,
		used = {},
		prefix = options.Prefix or "pac_",
		bones = options.GetBoneName or pac_outfit.GetBoneName,
		light_lumen = options.LightLumen or tuning.LightLumen,
		wearer = options.Model,
		-- what the outfit is put under, and its groups that are plain nodes where the wearer stands
		top = options.Parent,
		folders = {},
		resolve = options.ResolveURL,
		missing = {},
		materials = {},
		hide = 0,
		off_count = 0,
		owner_animations = {},
		event_stack = {},
		bone_scales = {[options.Model or false] = {}},
		model_paths = {},
		bone_scale = options.BoneScale ~= false,
		parents = {},
		node_guids = {},
		follows = {},
		aims = {},
		beams = {},
		bone_moves = {},
		-- by model, the bones a bone part is on
		bone_named = {},
		bone_live = {},
		owner_size = 1,
		node_scales = {},
		-- models whose size is not passed to what is under them
		unpassed = {},
	}
	local root = data

	-- a saved outfit is a list of root parts, or one root part
	if data.self then
		root = {children = {data}}
	elseif not data.children then
		root = {children = data}
	end

	if options.Root then
		local function find(node)
			if node.self and node.self.Name == options.Root then return node end

			for _, child in ipairs(node.children or {}) do
				local found = find(child)

				if found then return found end
			end
		end

		root = assert(find(root), "no part named " .. options.Root)
		root = {children = {root}}
	end

	local function find_materials(node)
		if node.self and node.self.ClassName == "material" and node.self.Name then
			state.materials[node.self.Name] = node.self
		end

		for _, child in ipairs(node.children or {}) do
			find_materials(child)
		end
	end

	find_materials(root)

	-- the entity part says what the wearer is: its model and its size
	local function find_entity(node)
		local part = node.self

		if part and part.ClassName == "entity" then
			state.owner_size = (part.Size or 1)

			if part.Model and part.Model ~= "" then
				local model = part.Model:lower()

				-- a player model is named by its short name too
				if not model:find("/") then
					model = get_player_models()[model] or "models/player/" .. model
				end

				if not model:find("^models/") then model = "models/" .. model end

				if not model:ends_with(".mdl") then model = model .. ".mdl" end

				if vfs.IsFile(model) then state.owner_model = model end
			end
		end

		for _, child in ipairs(node.children or {}) do
			find_entity(child)
		end
	end

	find_entity(root)

	if options.Model then
		state.model_paths[options.Model] = state.owner_model or
			options.PlayerModel and
			options.PlayerModel:lower()
			or
			nil
	end

	local function find_parents(node)
		for _, child in ipairs(node.children or {}) do
			state.parents[child] = node
			find_parents(child)
		end
	end

	find_parents(root)
	state.hidden = pac_outfit.GetHidden(root, options.State or pac_outfit.DefaultState)
	state.off, state.events = pac_outfit.GetEvents(root)
	add_children(state, root, options.Parent, options.Model, options.Model and "head")

	-- bones that follow a part, now that every part has its node
	if state.follows[1] then
		local by_guid = {}

		for _, record in ipairs(state.records) do
			by_guid[record.guid] = record
		end

		for _, follow in ipairs(state.follows) do
			local record, target = by_guid[follow.model], state.node_guids[follow.node]

			if record and target then
				record.components.bone_follow = record.components.bone_follow or {Targets = {}}
				record.components.bone_follow.Targets[follow.bone] = target
			end
		end
	end

	-- a beam ends at the part its end point names, by id before by name as names repeat. One without is left out
	for _, made in ipairs(state.beams) do
		local part = made.node.self
		local target = find_part_by_id(state, part.EndPointUID) or
			find_named_part(state, made.node, part.EndPointName or "")
		local beam = made.record.components.beam
		beam.Target = target and state.node_guids[target] or nil

		if not beam.Target then made.record.components.beam = nil end
	end

	-- a part that aims at a part that is not there keeps its own angles, or looks where the wearer does
	for _, aim in ipairs(state.aims) do
		local target = find_named_part(state, aim.node, aim.name)
		aim.look_at.Target = target and state.node_guids[target] or nil

		if not aim.look_at.Target then
			if aim.look then
				aim.look_at.At = "look"
			else
				aim.record.components.look_at = nil
			end
		end
	end

	local function get_bone_transforms(model)
		local out = {}

		for bone, move in pairs(state.bone_moves[model] or {}) do
			out[bone] = pac_outfit.GetBoneMove(state.model_paths[model], bone, unpack(move))
		end

		return out
	end

	-- the bone parts of a model that events hide, for the part script on it (pac_outfit.GetBonePose)
	local function get_live_bones(model)
		local parts = state.bone_live[model]

		if not parts then return nil end

		return {
			Model = state.model_paths[model],
			Scales = state.bone_scales[model] or {},
			Moves = state.bone_moves[model] or {},
			Parts = parts,
		}
	end

	-- a model none of whose bones are sized, moved or turned needs nothing for it
	for _, record in ipairs(state.records) do
		local bone_pose = record.components.bone_pose

		if bone_pose then
			local transforms = get_bone_transforms(record.guid)
			local live = get_live_bones(record.guid)

			if live then
				record.components.script = record.components.script or {Source = PART_SCRIPT, Values = {}}
				record.components.script.Values.Bones = live
			end

			if live then
				-- the script sizes, moves and turns the bones as its events say
				bone_pose.BoneTransforms = next(transforms) and transforms or nil
			elseif next(transforms) or next(bone_pose.BoneScales) then
				local entries, others = pac_outfit.ToBoneEntries(bone_pose.BoneScales, transforms, state.bone_named[record.guid] or {})
				bone_pose.Bones = entries[1] and entries or nil
				bone_pose.BoneScales = next(others) and others or nil

				if not (bone_pose.Bones or bone_pose.BoneScales) then
					record.components.bone_pose = nil
				end
			else
				record.components.bone_pose = nil
			end
		end
	end

	drop_repeated_events(state.records)

	-- what each part does over time becomes the scripts it needs
	for _, record in ipairs(state.records) do
		pac_scripts.Assemble(record.components)
	end

	return state.records,
	{
		Nodes = state.names,
		Models = state.models,
		HideOwner = state.hide_owner == true,
		OwnerModel = state.owner_model,
		-- the wearer's own footstep sounds are not played
		MuteFootsteps = state.mute_footsteps == true,
		-- what the wearer's model is drawn with: {MaterialOverridePath, MaterialConfig, Tint} of a visual, nil when as it is
		OwnerVisual = state.owner_visual,
		OwnerSize = state.owner_size,
		OwnerBoneScales = options.Model and state.bone_scales[options.Model] or {},
		OwnerBoneNamed = options.Model and state.bone_named[options.Model] or {},
		OwnerBoneTransforms = options.Model and get_bone_transforms(options.Model) or {},
		-- the wearer's bone parts that events hide, the Bones value of the bones script on its model
		-- (scripts.lua), nil without any
		OwnerBones = options.Model and get_live_bones(options.Model) or nil,
		-- the animation parts the wearer can be in, in the order of the outfit: {Sequence, Rate, Offset, Min, Max,
		-- PingPong, Loop, Invert} or {HoldType}, each with the Events that hide it (as on a part's script) if
		-- any. The last one shown is the one played
		OwnerAnimations = state.owner_animations,
		Missing = state.missing,
	}
end

return pac_outfit
