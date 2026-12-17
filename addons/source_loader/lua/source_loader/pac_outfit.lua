local vfs = import("goluwa/vfs.lua")
local units = import("goluwa/static_world/units.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Color = import("goluwa/structs/color.lua")
local pac_outfit = {}
local FORWARD = Vec3(0, 0, -1)
local DEFAULT_MODEL = "models/dav0r/hoverball.mdl"

do
	local env = {
		Vector = function(x, y, z)
			return {x = x or 0, y = y or 0, z = z or 0}
		end,
		Angle = function(p, y, r)
			return {p = p or 0, y = y or 0, r = r or 0}
		end,
	}

	-- pac3 outfits are lua files returning the part tree, with Vector and Angle calls in the values
	function pac_outfit.Load(path)
		local str = assert(vfs.Read(path))
		local func = assert(loadstring(str:gsub("\r\n?", "\n"), "@" .. path))
		setfenv(func, env)
		return func()
	end
end

-- pac3 names bones by a friendly form of their name: "right hand" for ValveBiped.Bip01_R_Hand
function pac_outfit.GetBoneName(friendly)
	local side, rest = friendly:match("^(%a+) (.+)$")

	if side == "left" or side == "right" then
		return "ValveBiped.Bip01_" .. (
				side == "left" and
				"L_" or
				"R_"
			) .. rest:gsub("^%l", string.upper):gsub(" (%l)", string.upper)
	end

	if
		friendly == "head" or
		friendly == "pelvis" or
		friendly:match("^spine") or
		friendly:match("^neck")
	then
		return "ValveBiped.Bip01_" .. friendly:gsub("^%l", string.upper):gsub(" (%d)", "%1")
	end

	return friendly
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
local function get_clip_plane(part, scale)
	local normal = rotation(part.Angles):VecMul(FORWARD)
	local d = normal:GetDot(position(part.Position)) + units.meters
	normal = normal * scale
	return {normal.x, normal.y, normal.z, d}
end

local function is_zero(v)
	return not v or v.x == 0 and v.y == 0 and v.z == 0
end

local function has_bone(part)
	return part.Bone and part.Bone ~= "" and part.Bone ~= "none"
end

-- frame_guid is where children of the parent part live, model_guid the parent's model with its skeleton, if it has one
local function add_children(state, node, frame_guid, model_guid)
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

			if model_guid and has_bone(part) then
				transform.Attachment = state.bones(part.Bone)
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
				add_children(state, child, guid, nil)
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

				local model_path = (part.Model or DEFAULT_MODEL):lower()
				local model

				if model_path ~= "" and (part.Size or 1) ~= 0 then
					local scale = get_scale(part)
					local planes = {}
					local animator

					for _, sub in ipairs(child.children or {}) do
						local sub_part = sub.self

						if sub_part.ClassName == "clip" then
							list.insert(planes, get_clip_plane(sub_part, scale))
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

					if part.Material and part.Material ~= "" then
						visual.MaterialOverridePath = "materials/" .. part.Material:lower() .. ".vmt"
					end

					if part.Color or part.Alpha then
						local color = part.Color or {x = 255, y = 255, z = 255}
						visual.Tint = {color.x / 255, color.y / 255, color.z / 255, part.Alpha or 1}
					end

					model = guid .. "_model"
					list.insert(
						state.records,
						{
							guid = model,
							parent = frame,
							properties = {Name = name .. " model"},
							components = {
								transform = {Scale = scale},
								visual = visual,
								animator = animator or {Playing = false},
							},
						}
					)
					state.models[name] = state.models[name] or model
				end

				add_children(state, child, frame, model)
			else
				add_children(state, child, guid, nil)
			end
		elseif class == "entity" then
			state.hide_owner = state.hide_owner or part.Alpha == 0
		end
	end
end

-- turns a pac3 part tree into scene records (parents first) under the entity with guid options.Parent:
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
	}
	local root = data

	if options.Root then
		root = nil

		local function find(node)
			if node.self and node.self.Name == options.Root then return node end

			for _, child in ipairs(node.children or {}) do
				local found = find(child)

				if found then return found end
			end
		end

		root = assert(find(data), "no part named " .. options.Root)
		root = {children = {root}}
	end

	add_children(state, root, options.Parent, nil)
	return state.records,
	{
		Nodes = state.names,
		Models = state.models,
		HideOwner = state.hide_owner == true,
	}
end

return pac_outfit
