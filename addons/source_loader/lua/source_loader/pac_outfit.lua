local vfs = import("goluwa/vfs.lua")
local units = import("goluwa/static_world/units.lua")
local PART_SCRIPT = import("lua/source_loader/pac_script.lua")
local pac_event = import("lua/source_loader/pac_event.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Color = import("goluwa/structs/color.lua")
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

do
	local env = {
		Vector = function(x, y, z)
			return {x = x or 0, y = y or 0, z = z or 0}
		end,
		Angle = function(p, y, r)
			return {p = p or 0, y = y or 0, r = r or 0}
		end,
		Color = function(r, g, b, a)
			return {r = r or 255, g = g or 255, b = b or 255, a = a or 255}
		end,
	}

	-- pac3 outfits are lua files with Vector and Angle calls in the values: either one returning the part tree, or
	-- the fields of the tree as pac3 itself saves them ([1] = {...}, ...)
	function pac_outfit.Load(path)
		local str = assert(vfs.Read(path), "cannot read " .. path):gsub("\r\n?", "\n")

		if not str:find("^%s*return") then str = "return {" .. str .. "\n}" end

		local func = assert(loadstring(str, "@" .. path))
		setfenv(func, env)
		return func()
	end
end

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

-- see pac_event.lua
pac_outfit.DefaultState = pac_event.DefaultState
-- the source of the script the parts of an outfit run
pac_outfit.PartScript = PART_SCRIPT

-- the BoneScales and BoneTransforms of a model whose bone parts follow events. bones is {Model = its path,
-- Scales = bone to {x, y, z} and Moves = bone to {x, y, z, pitch, yaw, roll} of the parts that are always
-- there, Parts = {{Events, Scales, Moves}} of the ones events hide or proxies move (those also have Bone, Rest
-- and Proxied for the part script)}, shown[i] is whether Parts[i] is, and moved[i] its Moves of this frame if a
-- proxy sets them
function pac_outfit.GetBonePose(bones, shown, moved)
	local scales, moves = {}, {}

	for bone, scale in pairs(bones.Scales) do
		scales[bone] = {scale[1], scale[2], scale[3]}
	end

	for bone, move in pairs(bones.Moves) do
		moves[bone] = {unpack(move)}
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
		transforms[bone] = pac_outfit.GetBoneMove(bones.Model, bone, unpack(move))
	end

	return scales, transforms
end

do
	local is_met = pac_event.IsMet
	local WEARER = {self = true, [""] = true}

	-- the part nodes of an outfit that are not shown in state. The event parts hide them: an event hides the part it is under, or what is
	-- under itself with AffectChildrenOnly, while its condition holds, or while it does not with Invert. An
	-- event under an event is left out
	function pac_outfit.GetHidden(root, state)
		local hidden = {}

		local function walk(node)
			for _, child in ipairs(node.children or {}) do
				local part = child.self

				-- a part that is switched off, and a group worn by something else than the player (the things
				-- it shoots, its vehicle)
				if
					part.Hide == true or
					(
						part.ClassName == "group" and
						not WEARER[part.OwnerName or
						"self"]
					)
				then
					hidden[child] = true
				end

				if part.ClassName == "event" and not (node.self and node.self.ClassName == "event") then
					local met = is_met(part, state)

					if met ~= nil and met ~= (part.Invert == true) then
						if part.AffectChildrenOnly then
							for _, sub in ipairs(child.children or {}) do
								hidden[sub] = true
							end
						elseif node.self then
							hidden[node] = true
						end
					end
				end

				walk(child)
			end
		end

		walk(root)
		return hidden
	end

	-- what decides whether the part nodes of an outfit are shown while it is worn: the nodes that are never
	-- shown (switched off, or worn by something else than the player), and for each node the events that hide
	-- it, as {Event, Arguments, Operator, Invert}. GetHidden says the same for one state
	function pac_outfit.GetEvents(root)
		local off, events = {}, {}

		local function add(node, part)
			events[node] = events[node] or {}
			list.insert(
				events[node],
				{
					Event = part.Event,
					Arguments = part.Arguments,
					Operator = part.Operator,
					Invert = part.Invert == true or nil,
				}
			)
		end

		local function walk(node)
			for _, child in ipairs(node.children or {}) do
				local part = child.self

				if
					part.Hide == true or
					(
						part.ClassName == "group" and
						not WEARER[part.OwnerName or
						"self"]
					)
				then
					off[child] = true
				end

				if
					part.ClassName == "event" and
					part.Hide ~= true and
					part.Event and
					not (
						node.self and
						node.self.ClassName == "event"
					)
				then
					if part.AffectChildrenOnly then
						for _, sub in ipairs(child.children or {}) do
							add(sub, part)
						end
					elseif node.self then
						add(node, part)
					end
				end

				walk(child)
			end
		end

		walk(root)
		return off, events
	end
end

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

-- the path a model is given to be drawn with a material made of definition (see pac_material.lua)
pac_outfit.AddMaterial = import("lua/source_loader/pac_material.lua").Add
-- the proxy parts under a part node that set one of variables, as the part script takes them: what is set,
-- the expression (or the input alone), and the part's own value, which an expression can leave in place
local PROXY_KINDS = {
	Angles = "angles",
	AngleOffset = "angles",
	Position = "position",
	PositionOffset = "position",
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

-- what the script of a sound part plays (pac_sound.lua). A part names its sounds with ; between them, and a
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

				-- other names are those of sound scripts, and nothing here decodes mp3
				if name:ends_with(".wav") or name:ends_with(".ogg") then
					list.insert(paths, "sound/" .. name)
				end
			end
		end
	end

	if not paths[1] then return nil end

	local sound = {
		Paths = paths,
		Volume = part.Volume or 1,
		Sequential = part.Sequential == true,
		SequentialStep = part.SequentialStep or 1,
		Overlapping = part.Overlapping == true,
	}

	if legacy then
		-- its pitch is a share of 255 percent, and a random pitch between two percentages takes its place
		sound.PitchScale = 2.55
		sound.Pitch = (part.Pitch or 0.4) * 2.55
		sound.MaxVolume = 1
		sound.Loop = part.Loop == true
		sound.OnHide = sound.Overlapping and "keep" or "stop"

		if (part.MinPitch or 100) ~= (part.MaxPitch or 100) then
			sound.RandomPitch = {(part.MinPitch or 100) / 100, (part.MaxPitch or 100) / 100}
		end
	else
		sound.PitchScale = 1
		sound.Pitch = part.Pitch or 1
		sound.MaxVolume = 4
		sound.Loop = part.PlayCount == 0 or part.Loop == true
		-- one that does not loop and is told to stop when hidden rings out in pac3
		sound.OnHide = part.PauseOnHide and
			"pause" or
			(
				sound.Loop or
				not part.StopOnHide
			)
			and
			"stop" or
			"keep"

		if (part.MinPitch or 0) ~= (part.MaxPitch or 0) then
			sound.RandomPitch = {part.MinPitch or 0, part.MaxPitch or 0}
			sound.RandomAdds = true
		end
	end

	return sound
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
					local angles = PROXY_KINDS[variable] == "angles"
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

local function add_children(state, node, frame_guid, model_guid, default_bone)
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
			class == "light" or
			class == "sprite" or
			SOUND_CLASSES[class] or
			class == "group" or
			class == "jiggle"
		then
			state.count = state.count + 1
			local name = part.Name or class
			-- nodes are named after their part, so code finds them by name; a repeated name gets a number
			local guid = state.prefix .. name

			if state.used[guid] then guid = guid .. "_" .. state.count end

			state.used[guid] = true
			local transform = {Position = position(part.Position), Rotation = rotation(part.Angles)}
			local parent_guid = frame_guid
			local bone = model_guid and get_bone(part, default_bone)

			if bone and state.model_paths[model_guid] then
				-- under a model part the bone is one of that model's. pac3 puts a part that names a bone the
				-- model does not have where the model is
				local name, found = pac_outfit.FindBone(state.model_paths[model_guid], bone)

				if found then
					transform.Attachment = name
					parent_guid = model_guid
					keep_size(state, transform, model_guid)
				end
			elseif bone then
				transform.Attachment = state.bones(bone)
				parent_guid = model_guid
				keep_size(state, transform, model_guid)
			end

			-- a part on no bone ("none") is where the wearer stands, not where the group around it is
			if
				not bone and
				part.Bone and
				model_guid and
				model_guid == state.wearer and
				class ~= "group"
			then
				parent_guid = model_guid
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
			list.insert(state.records, record)
			state.names[name] = state.names[name] or guid
			state.node_guids[child] = guid
			-- what the part does over time is a script on its node (pac_script.lua)
			local values = {}

			if state.event_stack[1] and state.off_count == 0 then
				-- outermost first
				values.Events = {}

				for _, events in ipairs(state.event_stack) do
					for _, event in ipairs(events) do
						list.insert(values.Events, event)
					end
				end
			end

			if class == "jiggle" then
				values.Jiggle = true
				values.JiggleSpeed = part.Speed or 1
				values.JiggleStrain = part.Strain or 0.5
				values.JiggleStopRadius = part.StopRadius or 0
			end

			-- pac3 has names for things to face that are not parts, and EyeAngles faces where the wearer looks
			local aim_name = part.AimPartName or ""
			local aim_at, aim_axis

			if aim_name:find("LOCALEYES_YAW", 1, true) then
				aim_at, aim_axis = "viewer", "yaw"
			elseif aim_name:find("LOCALEYES_PITCH", 1, true) then
				aim_at, aim_axis = "viewer", "pitch"
			elseif aim_name:find("LOCALEYES", 1, true) or aim_name:find("PLAYEREYES", 1, true) then
				aim_at = "viewer"
			elseif aim_name:find("NEAREST_LIFE_YAW", 1, true) then
				aim_at, aim_axis = "nearest", "yaw"
			elseif aim_name:find("NEAREST_LIFE", 1, true) then
				aim_at = "nearest"
			elseif aim_name == "" and part.EyeAngles then
				aim_at = "look"
			end

			if aim_name ~= "" or aim_at then
				local angles = part.Angles
				values.AimPitch, values.AimYaw, values.AimRoll = angles and angles.p or 0, angles and angles.y or 0, angles and angles.r or 0
				values.AimAt, values.AimAxis = aim_at, aim_axis

				if not aim_at then
					list.insert(state.aims, {values = values, node = child, name = aim_name, look = part.EyeAngles})
				end
			end

			-- its proxy parts set its angles and position from an expression. Those on its offsets go on the
			-- offset node
			local proxies, offset_proxies = get_proxies(
				child,
				class == "model" and
					{"Angles", "Position", "Size", "Scale", "Color", "Alpha", "Brightness"} or
					class == "sprite" and
					{"Angles", "Position", "Size", "SizeX", "SizeY", "Color", "Alpha"} or
					SOUND_CLASSES[class] and
					{"Angles", "Position", "Pitch", "Volume"} or
					{"Angles", "Position"}
			),
			nil
			-- what the proxies of a model set besides where it is
			local proxied = {}

			for _, proxy in ipairs(proxies or {}) do
				proxied[proxy.Kind] = true
			end

			if class == "model" then
				offset_proxies = get_proxies(child, {"AngleOffset", "PositionOffset"})
			end

			if proxies then values.Proxies = proxies end

			-- a sprite is drawn by the script where its node is, facing the camera. Its material is a Source
			-- one, and those made to be seen through walls say so in their name
			-- (Source's warp materials bend what is behind them instead, those are left out)
			local path = (part.SpritePath or "sprites/grip"):lower():gsub("\\", "/"):gsub("%.vmt$", "")

			if class == "sprite" and state.off_count == 0 and not path:find("warp", 1, true) then
				values.Sprite = {
					Material = "materials/" .. path .. ".vmt",
					Size = part.Size or 1,
					SizeX = part.SizeX or 1,
					SizeY = part.SizeY or 1,
					Color = {
						part.Color and part.Color.x or 255,
						part.Color and part.Color.y or 255,
						part.Color and part.Color.z or 255,
					},
					Alpha = part.Alpha or 1,
					IgnoreZ = part.IgnoreZ == true or
						path:find("ignorez", 1, true) ~= nil or
						path:find("noz", 1, true) ~= nil,
				}
			end

			-- a sound is played by the script when the part is shown. Those played at every footstep are not
			if SOUND_CLASSES[class] and state.off_count == 0 and not part.PlayOnFootstep then
				values.Sound = get_sound(state, part)
			end

			if next(values) then
				record.components.script = {Source = PART_SCRIPT, Values = values}
			end

			if class == "light" then
				record.components.light_point = {
					Color = Color(
						(part.Color and part.Color.x or 255) / 255,
						(part.Color and part.Color.y or 255) / 255,
						(part.Color and part.Color.z or 255) / 255,
						1
					),
					Lumen = (part.Brightness or 1) * state.light_lumen,
					Range = units.LengthToEngine(part.Size or 100),
				}
				add_children(state, child, guid, state.wearer, state.wearer and "head")
			elseif class == "model" then
				-- children of a model part are placed from where its model is drawn: past the offsets, before the scale
				local frame = guid

				if
					offset_proxies or
					not (
						is_zero(part.PositionOffset) and
						is_zero(part.AngleOffset)
					)
				then
					frame = guid .. "_offset"
					list.insert(
						state.records,
						{
							guid = frame,
							parent = guid,
							properties = {Name = name .. " offset"},
							components = {
								transform = {Position = position(part.PositionOffset), Rotation = rotation(part.AngleOffset)},
								script = offset_proxies and
									{Source = PART_SCRIPT, Values = {Proxies = offset_proxies}} or
									nil,
							},
						}
					)
				end

				local model_path = part.Model or DEFAULT_MODEL
				local moved_item = false
				local model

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

					-- its bone parts size the bones of this model
					state.bone_scales[guid .. "_model"] = bone_scales or {}
					state.model_paths[guid .. "_model"] = model_path:lower()
					state.node_scales[guid .. "_model"] = not (part.BoneMerge and model_guid) and scale or nil
					local planes = {}
					local animator

					for _, sub in ipairs(child.children or {}) do
						local sub_part = sub.self

						if sub_part.ClassName == "clip" then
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

							list.insert(planes, plane)
						elseif sub_part.ClassName == "animation" and sub_part.SequenceName then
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
								-- where in the sequence the model is comes from the part's script (pac_script.lua)
								animator = {Sequence = sequence, Playing = false, Loop = false}
								values.Animate = true
								values.AnimRate = sub_part.Rate or 1
								values.AnimOffset = sub_part.Offset or 0
								values.AnimMin = sub_part.Min or 0
								values.AnimMax = sub_part.Max or 1
								values.AnimPingPong = sub_part.PingPongLoop == true
								values.AnimLoop = sub_part.Loop ~= false
								values.AnimInvert = sub_part.InvertFrames == true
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
						visual.MaterialOverridePath = pac_outfit.AddMaterial{
							Texture = texture,
							-- pac3 draws a model that is not fully opaque with its texture's alpha
							AlphaTest = (part.Alpha or 1) < 1 or part.Translucent == true,
						}
					end

					-- a material part's Color2 (0 to 1) is what tints a model in Source, its Color does nothing there
					local shade = material and material.Color2

					if part.Color or part.Alpha or part.Brightness or shade then
						local color = part.Color or {x = 255, y = 255, z = 255}
						local brightness = part.Brightness or 1
						shade = shade or {x = 1, y = 1, z = 1}

						-- Source takes these as gamma values, a material's colour is linear here
						local function linear(value)
							return math.clamp(math.max(value, 0) ^ 2.2, 0, 1)
						end

						visual.Tint = {
							linear(color.x / 255 * shade.x * brightness),
							linear(color.y / 255 * shade.y * brightness),
							linear(color.z / 255 * shade.z * brightness),
							part.Alpha or
							1,
						}
					end

					-- DoubleFace draws both sides and Fullbright takes no light
					if part.DoubleFace or part.Fullbright then
						visual.Tint = visual.Tint or {1, 1, 1, 1}
						visual.Tint.DoubleSided = part.DoubleFace and true or nil
						visual.Tint.Unlit = part.Fullbright and true or nil
					end

					model = guid .. "_model"
					-- a bone merged model takes the bones of the model it is on: it sits where that model does,
					-- whatever the part's own place and size
					local merged = part.BoneMerge and model_guid

					-- its size sizes what is skinned to each of its bones, where the bone is. An outfit wears a
					-- whole character as a suit this way: the model made tiny, and bone parts under it that make
					-- the calves or the pelvis large again
					if merged and not (scale.x == 1 and scale.y == 1 and scale.z == 1) then
						for _, bone in ipairs(pac_outfit.GetBoneNames(model_path:lower()) or {}) do
							state.bone_scales[model][bone] = {scale.x, scale.y, scale.z}
						end
					end

					local holder = frame
					local transform = {Scale = scale, Rotation = turn}

					-- a proxy on its Size or Scale sizes the node that has the size, one on its Color, Alpha or
					-- Brightness sets the tint (pac_script.lua). A model that is sized by its bones is left as it is
					if (proxied.size or proxied.scale) and not bone_scales and not merged then
						local raw = part.Scale and vector(part.Scale) or Vec3(1, 1, 1)
						values.ScaleNode = bone_rotation and guid .. "_scale" or model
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

					if bone_rotation and not merged then
						holder = guid .. "_scale"
						list.insert(
							state.records,
							{
								guid = holder,
								parent = frame,
								properties = {Name = name .. " scale"},
								components = {
									transform = {Position = holder_position, Rotation = holder_rotation, Scale = scale},
								},
							}
						)
						local back = bone_rotation:GetConjugated()
						transform = {Rotation = back, Position = back:VecMul(bone_position) * -1}
					end

					list.insert(
						state.records,
						{
							guid = model,
							parent = merged or holder,
							properties = {Name = name .. " model"},
							components = {
								transform = merged and {} or transform,
								visual = visual,
								animator = animator or {Playing = false},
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
							},
						}
					)
					state.models[name] = state.models[name] or model
				end

				add_children(state, child, frame, model)
			else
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
			elseif class == "animation" and state.off_count == 0 and model_guid == state.wearer then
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

					if state.event_stack[1] then
						animation.Events = {}

						for _, events in ipairs(state.event_stack) do
							for _, event in ipairs(events) do
								list.insert(animation.Events, event)
							end
						end
					end

					list.insert(state.owner_animations, animation)
				end
			elseif class == "bone" and state.off_count == 0 then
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
					live = {Events = {}, Scales = {}, Moves = {}}

					for _, events in ipairs(state.event_stack) do
						for _, event in ipairs(events) do
							list.insert(live.Events, event)
						end
					end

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
							scales[name] = {old[1] * scale.x, old[2] * scale.y, old[3] * scale.z}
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
-- model parts become a pivot node (Position, Angles, Bone), an offset node when it has PositionOffset or AngleOffset,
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
		light_lumen = options.LightLumen or 20,
		wearer = options.Model,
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
		bone_moves = {},
		bone_live = {},
		owner_size = 1,
		node_scales = {},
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

	-- a part that aims at a part that is not there keeps its own angles, or looks where the wearer does
	for _, aim in ipairs(state.aims) do
		local target = find_named_part(state, aim.node, aim.name)
		aim.values.AimTarget = target and state.node_guids[target] or nil

		if not target and aim.look then aim.values.AimAt = "look" end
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

			if next(transforms) then
				bone_pose.BoneTransforms = transforms
			elseif not next(bone_pose.BoneScales) and not live then
				record.components.bone_pose = nil
			end
		end
	end

	return state.records,
	{
		Nodes = state.names,
		Models = state.models,
		HideOwner = state.hide_owner == true,
		OwnerModel = state.owner_model,
		OwnerSize = state.owner_size,
		OwnerBoneScales = options.Model and state.bone_scales[options.Model] or {},
		OwnerBoneTransforms = options.Model and get_bone_transforms(options.Model) or {},
		-- the wearer's bone parts that events hide, the Bones value of a part script on its model
		-- (PartScript), nil without any
		OwnerBones = options.Model and get_live_bones(options.Model) or nil,
		-- the animation parts the wearer can be in, in the order of the outfit: {Sequence, Rate, Offset, Min, Max,
		-- PingPong, Loop, Invert} or {HoldType}, each with the Events that hide it (as on a part's script) if
		-- any. The last one shown is the one played
		OwnerAnimations = state.owner_animations,
		Missing = state.missing,
	}
end

-- a function from a web address to the file it was saved as under directory: the longest tail of the address's
-- path that is a file there, or the only file of that name, whatever the case. Nothing when there is none or
-- the name alone is not enough to tell. directory is a folder on disk ("/home/...") or a mounted one ("pac3/assets/")
function pac_outfit.CreateResolver(directory)
	local by_path, by_name = {}, {}
	local where = directory:starts_with("/") and "os:" or ""

	local function walk(dir)
		for _, name in ipairs(vfs.Find(where .. directory .. dir) or {}) do
			local path = dir .. name

			if vfs.IsDirectory(where .. directory .. path) then
				walk(path .. "/")
			else
				by_path[path:lower()] = directory .. path
				by_name[name:lower()] = by_name[name:lower()] or {}
				list.insert(by_name[name:lower()], directory .. path)
			end
		end
	end

	walk("")
	return function(url)
		local path = url:match("^%a+://[^/]+/([^?#]*)")

		if not path then return nil end

		path = path:gsub("%%(%x%x)", function(hex)
			return string.char(tonumber(hex, 16))
		end):lower()
		local tail = path

		-- a tail of two or more folders deep is a place in the saved folder, the name alone must be the only one
		while tail:find("/", 1, true) do
			if by_path[tail] then return by_path[tail] end

			tail = tail:match("^[^/]*/(.*)$")
		end

		local named = by_name[tail]

		if not named then return nil end

		if #named == 1 then return named[1] end

		-- copies of one name: the one nearest the top of the folder, when only one is
		local best, depth, tied

		for _, found in ipairs(named) do
			local _, slashes = found:gsub("/", "")

			if not depth or slashes < depth then
				best, depth, tied = found, slashes, false
			elseif slashes == depth then
				tied = true
			end
		end

		return not tied and best or nil
	end
end

do
	local moved
	-- files old outfits name that are gone, and what stands in for them
	local REPLACED = {
		["models/player/miku.mdl"] = "models/vocaloid/hatsune_miku_v3/hatsune_miku_v3_npc.mdl",
	}

	-- TF2 moved many of its item models and materials from (materials/)models/player/items/<class>/ into
	-- (materials/)models/workshop/player/items/<class>/<item>/, sometimes under another class. Old outfits name
	-- the old place: this gives the new one for a path that is not a file, or the path itself
	function pac_outfit.FindMovedPath(path)
		if vfs.IsFile(path) then return path end

		if REPLACED[path] then return REPLACED[path] end

		local kind, name = path:match("^(.-models/)player/items/.-([^/]+)$")

		if not kind then return path end

		if not moved then
			moved = {}

			for _, root in ipairs{"models/", "materials/models/"} do
				local items = root .. "workshop/player/items/"

				for _, class in ipairs(vfs.Find(items) or {}) do
					for _, item in ipairs(vfs.Find(items .. class .. "/") or {}) do
						for _, file in ipairs(vfs.Find(items .. class .. "/" .. item .. "/") or {}) do
							local key = root .. file:lower()
							moved[key] = moved[key] or items .. class .. "/" .. item .. "/" .. file
						end
					end
				end
			end
		end

		if moved[kind .. name] then return moved[kind .. name] end

		-- an item that was one model became one for each class: dappertopper.mdl is dappertopper_soldier.mdl
		local class = path:match("player/items/([^/]+)/")
		local base, extension = name:match("^(.*)(%.[^.]+)$")
		return class and base and moved[kind .. base .. "_" .. class .. extension] or path
	end
end

-- what the editor keeps on a part, which says nothing about how it looks or behaves
local BOOKKEEPING = {
	ClassName = true,
	Description = true,
	EditorExpand = true,
	GlobalID = true,
	Name = true,
	ParentName = true,
	ParentUID = true,
	UniqueID = true,
}

local function values_equal(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end

	for key, value in pairs(a) do
		if not values_equal(value, b[key]) then return false end
	end

	for key in pairs(b) do
		if a[key] == nil then return false end
	end

	return true
end

-- what ToRecords does with every part of an outfit, found by watching what it reads: a list of
-- {Class, Name, Status, Ignored}. Status is "converted", "dropped" (nothing converts its class) or "lost" (it was
-- never looked at, which no part should be). Ignored are the properties of a converted part that were not read. options.Defaults maps a property name to the values it has when left alone, which are not listed
function pac_outfit.Report(data, options)
	options = options or {}
	local defaults = options.Defaults or {}
	local parts = {}

	local function watch(node)
		local out = {children = {}}

		if node.self then
			local read = {}
			list.insert(parts, {raw = node.self, read = read})
			out.self = setmetatable(
				{},
				{
					__index = function(_, key)
						read[key] = true
						return node.self[key]
					end,
				}
			)
		end

		for i, child in ipairs(node.children or (not node.self and node) or {}) do
			out.children[i] = watch(child)
		end

		return out
	end

	pac_outfit.ToRecords(watch(data), options)
	local report = {}

	for i, part in ipairs(parts) do
		local raw = part.raw
		local entry = {Class = raw.ClassName or "?", Name = raw.Name, Ignored = {}}
		-- what is looked at on every part does not make it a converted one
		local only_asked = true

		for key in pairs(part.read) do
			if key ~= "ClassName" and key ~= "Hide" and key ~= "OwnerName" then
				only_asked = false

				break
			end
		end

		if not next(part.read) then
			entry.Status = "lost"
		elseif only_asked then
			entry.Status = "dropped"
		else
			entry.Status = "converted"

			for key, value in pairs(raw) do
				if not part.read[key] and not BOOKKEEPING[key] then
					local is_default = false

					for _, default in ipairs(defaults[key] or {}) do
						if values_equal(value, default) then
							is_default = true

							break
						end
					end

					if not is_default then list.insert(entry.Ignored, key) end
				end
			end

			table.sort(entry.Ignored)
		end

		report[i] = entry
	end

	return report
end

return pac_outfit
