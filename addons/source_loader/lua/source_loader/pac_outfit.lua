local vfs = import("goluwa/vfs.lua")
local units = import("goluwa/static_world/units.lua")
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

local function get_scale(part)
	local scale = part.Scale and units.ScaleToEngine(vector(part.Scale)) or Vec3(1, 1, 1)
	local size = part.Size or 1
	return Vec3(math.abs(scale.x) * size, math.abs(scale.y) * size, math.abs(scale.z) * size)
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

-- frame_guid is where children of the parent part live, model_guid the model whose bones they can be on, if there
-- is one: the parent's, or the wearer's for parts that are not under a model. default_bone is the bone a part
-- that names none is on, which pac3 has as the head of the wearer
local function add_children(state, node, frame_guid, model_guid, default_bone)
	for _, child in ipairs(node.children or {}) do
		local part = child.self
		local class = part.ClassName

		if class == "model" or class == "trail" or class == "light" or class == "group" then
			state.count = state.count + 1
			local name = part.Name or class
			-- nodes are named after their part, so code finds them by name; a repeated name gets a number
			local guid = state.prefix .. name

			if state.used[guid] then guid = guid .. "_" .. state.count end

			state.used[guid] = true
			local transform = {Position = position(part.Position), Rotation = rotation(part.Angles)}
			local parent_guid = frame_guid
			local bone = model_guid and get_bone(part, default_bone)

			if bone then
				transform.Attachment = state.bones(bone)
				parent_guid = model_guid
			end

			local record = {
				guid = guid,
				parent = parent_guid,
				properties = {Name = name},
				components = {transform = transform},
			}
			list.insert(state.records, record)
			state.names[name] = state.names[name] or guid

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

				if not (is_zero(part.PositionOffset) and is_zero(part.AngleOffset)) then
					frame = guid .. "_offset"
					list.insert(
						state.records,
						{
							guid = frame,
							parent = guid,
							properties = {Name = name .. " offset"},
							components = {
								transform = {Position = position(part.PositionOffset), Rotation = rotation(part.AngleOffset)},
							},
						}
					)
				end

				local model_path = part.Model or DEFAULT_MODEL
				local model

				if model_path:find("^https?://") then
					-- a model from the web is used where the caller has it as a file, and left out otherwise
					local url = model_path
					model_path = state.resolve and state.resolve(url) or ""

					if model_path == "" then list.insert(state.missing, url) end
				else
					model_path = model_path:lower()
				end

				if model_path ~= "" and (part.Size or 1) ~= 0 then
					local scale = get_scale(part)
					local turn

					if model_path:lower():ends_with(".obj") then
						local raw = part.Scale and vector(part.Scale) or Vec3(1, 1, 1)
						local size = (part.Size or 1) * units.meters
						scale = Vec3(math.abs(raw.x) * size, math.abs(raw.y) * size, math.abs(raw.z) * size)
						turn = OBJ_ROTATION
					end

					local planes = {}
					local animator

					for _, sub in ipairs(child.children or {}) do
						local sub_part = sub.self

						if sub_part.ClassName == "clip" then
							list.insert(planes, get_clip_plane(sub_part, scale, turn and OBJ_ROTATION_INVERSE))
						elseif sub_part.ClassName == "animation" and sub_part.SequenceName then
							animator = {
								Sequence = sub_part.SequenceName,
								Speed = sub_part.Rate or 1,
								Playing = (sub_part.Rate or 1) ~= 0,
							}
						end
					end

					local visual = {
						ModelPath = model_path,
						Skin = part.Skin or 0,
						ClipPlanes = planes[1] and planes or nil,
					}

					-- a material that is a material part of the outfit, or comes from the web, is not converted yet
					if
						part.Material and
						part.Material ~= "" and
						not state.materials[part.Material] and
						not part.Material:find("^https?://")
					then
						visual.MaterialOverridePath = "materials/" .. part.Material:lower() .. ".vmt"
					end

					-- of a material part only its colour is used so far, with the model's own colour and brightness
					local material = state.materials[part.Material]
					local shade = material and material.Color

					if part.Color or part.Alpha or part.Brightness or shade then
						local color = part.Color or {x = 255, y = 255, z = 255}
						local brightness = part.Brightness or 1
						shade = shade or {x = 255, y = 255, z = 255}
						visual.Tint = {
							math.min(color.x / 255 * shade.x / 255 * brightness, 1),
							math.min(color.y / 255 * shade.y / 255 * brightness, 1),
							math.min(color.z / 255 * shade.z / 255 * brightness, 1),
							part.Alpha or
							1,
						}
					end

					model = guid .. "_model"
					list.insert(
						state.records,
						{
							guid = model,
							parent = frame,
							properties = {Name = name .. " model"},
							components = {
								transform = {Scale = scale, Rotation = turn},
								visual = visual,
								animator = animator or {Playing = false},
							},
						}
					)
					state.models[name] = state.models[name] or model
				end

				add_children(state, child, frame, model)
			else
				add_children(state, child, guid, state.wearer, state.wearer and "head")
			end
		else
			if class == "entity" then
				state.hide_owner = state.hide_owner or part.Alpha == 0
			end

			-- a part that is not converted is not in the way of what is under it, which is placed as if it were
			-- under the part above
			add_children(state, child, frame_guid, model_guid, default_bone)
		end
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
	add_children(state, root, options.Parent, options.Model, options.Model and "head")
	return state.records,
	{
		Nodes = state.names,
		Models = state.models,
		HideOwner = state.hide_owner == true,
		Missing = state.missing,
	}
end

-- a function from a web address to the file it was saved as under directory: the longest tail of the address's
-- path that is a file there, or the only file of that name, whatever the case. Nothing when there is none or
-- the name alone is not enough to tell
function pac_outfit.CreateResolver(directory)
	local by_path, by_name = {}, {}

	local function walk(dir)
		for _, name in ipairs(vfs.Find("os:" .. directory .. dir) or {}) do
			local path = dir .. name

			if vfs.IsDirectory("os:" .. directory .. path) then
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
		return named and #named == 1 and named[1] or nil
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

		if not next(part.read) then
			entry.Status = "lost"
		elseif part.read.ClassName and next(part.read, next(part.read)) == nil then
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
