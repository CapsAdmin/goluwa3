local input = import("goluwa/input.lua")
local system = import("goluwa/system.lua")
local garment_outline = import("lua/body/garment_outline.lua")
local garment_controls = import("lua/body/garment_controls.lua")
local garment_check = import("lua/body/garment_check.lua")
local garments = import("lua/body/garments.lua")
local wardrobe = import("lua/body/wardrobe.lua")
local dressing = import("lua/body/dressing.lua")
local shape = import("lua/body/shape.lua")
local files = import("lua/body/garment_files.lua")
-- what the garments that a dressed_body wears are made of, to be changed as the tree of garment_outline.lua. That changes tables in place and knows
-- its rows by them, so there is a copy of each garment here: what is changed in it goes to the character (Commit), and what is changed there by
-- others, as undo does, comes back into the same tables (Refresh)
local garment_construction = {}
local MOST_PLACES = 20000
-- how far to the side it surely is no arm
local TRUNK_SIDE = 0.1
local META = {}
META.__index = META

function garment_construction.New(dressed)
	local self = setmetatable(
		{
			component = dressed,
			names = setmetatable({}, {__mode = "k"}),
			-- by slot: {name, garment (as it is worn), text (of that), data (the copy)}
			worn = {},
			-- goes up with every change
			version = 0,
		},
		META
	)
	local materials = {}

	for material in pairs(import("lua/body/body.lua").materials) do
		materials[#materials + 1] = material
	end

	table.sort(materials)
	self.outline = garment_outline.New{
		config = {layers = {}},
		names = self.names,
		origin = setmetatable({}, {__mode = "k"}),
		preview = self,
		materials = materials,
		OnChange = function(name, key)
			self:Commit(name, key)
		end,
		OnRestructure = function(select)
			self.version = self.version + 1
			self.OnRows(select)
		end,
	}
	self:Refresh()
	return self
end

-- there are other rows or other settings, select is the key of the one to go to, if it is another one
function META.OnRows(select) end

function META:IsValid()
	return self.component:IsValid() and
		self.component.Owner:IsValid() and
		self.component.look ~= nil
end

-- which tables of two lists are the same thing: calls same(i, k) for those. What is equal at both ends is, and then what is of the same kind
local function pair(a, b, same)
	local from, a_to, b_to = 1, #a, #b

	local function is_kind(x, y)
		return x.kind == y.kind and x.name == y.name and x.limb == y.limb and x.part == y.part
	end

	for _, is_same in ipairs{table.equal, is_kind} do
		-- those of the same number are the same ones
		if #a == #b then is_same = is_kind end

		while from <= a_to and from <= b_to and is_same(a[from], b[from]) do
			same(from, from)
			from = from + 1
		end

		while from <= a_to and from <= b_to and is_same(a[a_to], b[b_to]) do
			same(a_to, b_to)
			a_to, b_to = a_to - 1, b_to - 1
		end
	end
end

local function is_list_of_tables(value)
	return type(value[1]) == "table"
end

-- makes target be like source, with the tables that it has
local function adopt(target, source)
	if is_list_of_tables(target) and is_list_of_tables(source) then
		local out = {}

		pair(target, source, function(i, k)
			out[k] = adopt(target[i], source[k])
		end)

		local count = #target

		for i = 1, math.max(count, #source) do
			target[i] = nil
		end

		for i, value in ipairs(source) do
			target[i] = out[i] or table.copy(value)
		end

		return target
	end

	for key in pairs(target) do
		if source[key] == nil then target[key] = nil end
	end

	for key, value in pairs(source) do
		if type(value) ~= "table" then
			target[key] = value
		elseif type(target[key]) == "table" then
			adopt(target[key], value)
		else
			target[key] = table.copy(value)
		end
	end

	return target
end

-- which table of the garment that it was made out of each table is, for what a number was before
local function find_origin(origin, data, base)
	origin[data] = base

	if is_list_of_tables(data) and is_list_of_tables(base) then
		pair(data, base, function(i, k)
			find_origin(origin, data[i], base[k])
		end)

		return
	end

	for key, value in pairs(data) do
		if type(value) == "table" and type(base[key]) == "table" then
			find_origin(origin, value, base[key])
		end
	end
end

function META:update_origin(entry)
	find_origin(self.outline.origin, entry.data, files.Garments:Read(entry.name))
end

-- takes over what is worn now. Returns whether something is different
function META:Refresh()
	local look = self.component.look

	if not look then return false end

	local config, layers, changed = self.outline.config, {}, false

	if config.body ~= look.body then config.body, changed = look.body, true end

	for _, slot in ipairs(wardrobe.Slots) do
		local garment, entry = look.worn[slot], self.worn[slot]

		if garment and (not entry or entry.garment ~= garment) then
			local name, data = files.GetGarmentName(garment), files.GetGarment(garment)
			local text = table.serialize_sorted(data)

			if not entry or entry.name ~= name then
				entry = {name = name, data = table.copy(data)}
				self.worn[slot], self.names[entry.data] = entry, name
				self:update_origin(entry)
				changed = true
			elseif entry.text ~= text then
				adopt(entry.data, data)
				self:update_origin(entry)
				self.problem, changed = nil, true
			end

			entry.garment, entry.text = garment, text
		elseif not garment and entry then
			self.worn[slot], changed = nil, true
		end

		layers[#layers + 1] = garment and self.worn[slot].data or nil
	end

	if changed then
		config.layers = layers
		self.version = self.version + 1
	end

	return changed
end

-- why a garment can not be made, or nil
function META:GetProblem(data, slot)
	local problem = garment_check.GetProblem(data, slot)

	if problem then return problem end

	local ok, err = pcall(garments.Plan, {body = self.outline.config.body, layers = {data}})

	if not ok then return tostring(err):gsub("^[^%s]+:%d+: ", "") end
end

local function restore(component, _, value)
	component:SetGarments(table.copy(value))
end

-- the change to all garments that call makes becomes a step of the editor's undo. Quick ones with the same key are one, and so are slow
-- ones while the mouse is held
function META:Record(name, key, call)
	local editor_history = import("lua/editor_history.lua")
	local component, history = self.component, editor_history.history
	local before = table.copy(component:GetGarments() or {})
	key = key and "construction/" .. key
	local last = history:GetEntries()[history:GetIndex()]

	if key and last and last.Key == key and input.IsMouseDown("button_1") then
		last.Time = system.GetUnscaledElapsedTime()
	end

	call()

	-- what is dragged on the character is recorded once it is let go of (drag_tool.lua)
	if import("lua/drag_tool.lua").GetGrab() then return end

	editor_history.Begin(name, key)
	editor_history.RecordProperty(
		component,
		{var_name = "Garments"},
		before,
		component:GetGarments() or {},
		restore
	)
	editor_history.End()
end

-- what was changed in the copies is worn. One that can not be made stays here until it can be, and problem says why
function META:Commit(name, key)
	self.version, self.problem = self.version + 1, nil

	for slot, entry in pairs(self.worn) do
		local text = table.serialize_sorted(entry.data)

		if text ~= entry.text then
			self.problem = self:GetProblem(entry.data, slot)

			if not self.problem then
				entry.text = text

				self:Record(name, key, function()
					self.component:WearGarment(slot, garment_controls.Make(entry.name, table.copy(entry.data)))
				end)
			end
		end
	end
end

-- the slot of the garment that a row of the tree is of, nil for the one of all
function META:GetSlot(node)
	local function has(rows, wanted)
		for _, row in ipairs(rows) do
			if row.Key == wanted.Key or has(row.Children or {}, wanted) then return true end
		end

		return false
	end

	for slot, entry in pairs(self.worn) do
		for _, row in ipairs(self.outline:GetItems()[1].Children) do
			if row.Data == entry.data and has({row}, node) then return slot end
		end
	end
end

function META:GetName(slot)
	return self.worn[slot] and self.worn[slot].name
end

function META:GetKey(slot)
	return self.worn[slot] and self.outline:get_key(self.worn[slot].data)
end

-- whether a garment is not as the file it was made out of
function META:IsChanged(slot)
	local entry = self.worn[slot]
	return entry ~= nil and
		type(self.component.look.worn[slot]) == "table" or
		entry ~= nil and
		entry.text ~= table.serialize_sorted(entry.data)
end

function META:Revert(slot)
	local name = self.worn[slot].name
	-- also what could not be made
	adopt(self.worn[slot].data, files.Garments:Read(name))
	self:Commit("make the " .. slot .. " as it was")
	self.outline.OnRestructure()
end

-- returns why a name can not be had
function META:CheckGarmentName(text)
	local name = files.ToName(text)

	if not name then return "a name needs a letter" end

	if files.Garments:TryRead(name) then
		return "there is a garment named " .. name
	end
end

-- writes a garment into the files of the game, over the one that it was made out of or as another one, which then is what is worn. Returns
-- its name, or nil and why not
function META:Save(slot, text)
	local entry = self.worn[slot]
	local problem = self:GetProblem(entry.data, slot)

	if problem then return nil, problem end

	local name = text and files.ToName(text) or entry.name
	local data = table.copy(entry.data)

	-- one that is of no outfit can only be chosen for the body that it says
	if text then data.body = self.outline.config.body end

	files.Write(files.Garments, name, data)
	import("lua/body/body.lua").OnClothesWritten(text and {} or files.GetWearers(name), {{files = files.Garments, name = name}})

	self:Record("wear " .. name, nil, function()
		-- also if it already is the same one
		self.component:WearGarment(slot, name)
	end)

	if self:Refresh() or not self.worn[slot] then return name end

	-- the numbers go back to these ones now
	self:update_origin(self.worn[slot])
	return name
end

-- places on the character
-- how far forward the cloth of a piece is at a place, by its id, for garment_outline.lua
function META:GetSurface(id)
	if self.plan_version ~= self.version then
		local ok, plan = pcall(garments.Plan, {body = self.outline.config.body, layers = self.outline.config.layers})
		self.plan, self.plan_version = ok and plan or {}, self.version
	end

	for _, piece in ipairs(self.plan) do
		if piece.id == id then return piece.surface end
	end
end

local function get_bones(skeleton)
	local out = {}

	for i, name in ipairs(skeleton.BoneNames) do
		out[name:gsub("^ValveBiped%.Bip01_", "")] = i - 1
	end

	return out
end

-- a place on the body that clothes are cut on, as {x, y, z, bone, weight, bone, weight, ...}: where it is on who wears them, before that is posed
-- they are remembered to a tenth of a millimeter, as each takes a while and only a few are others when a number is changed
-- is_arm is for what is on an arm: what is as far to the side as that would go along with it otherwise
local function attach(self, bones, at, is_arm)
	local x, y, z = at[1], at[2], at[3]
	local key = (
			math.floor((x + 4) * 1e4 + 0.5) * 1e5 + math.floor((y + 4) * 1e4 + 0.5)
		) * 1e5 + math.floor((z + 4) * 1e4 + 0.5)
	key = is_arm and -key or key

	if self.places[key] then return self.places[key] end

	local dx, dy, dz = self.wearer:GetShift(x, y, z)
	local out = {
		(
			x + dx
		) * shape.Scale,
		(
			y + dy
		) * shape.Scale,
		(
			z + dz
		) * shape.Scale,
	}

	self.wearer.body.AddWeights(
		function(name, weight)
			if bones[name] and weight > 0 then
				out[#out + 1] = bones[name]
				out[#out + 1] = weight
			end
		end,
		x,
		y,
		is_arm and z or math.clamp(z, -TRUNK_SIDE, TRUNK_SIDE)
	)

	self.places[key] = out
	self.place_count = self.place_count + 1
	return out
end

-- what garment_outline.lua says about a row, on whoever wears it before that is posed. The body is only measured when there are others
local function get_attached(self, rig, node, side)
	local look = self.component.look
	local key = table.concat({node.Key, side, self.version, look.model_key, tostring(rig.skeleton)}, "\n")

	if self.attached_key == key then return self.attached end

	if self.wearer_key ~= look.model_key then
		-- it is only another body with another build, and not with other clothes
		local build = look.body .. table.serialize_sorted(look.parts.build)

		if self.wearer_build ~= build then
			self.wearer, self.wearer_build = dressing.GetWearer(look.build, look.body, true), build
			self.places = nil
		end

		self.wearer_key = look.model_key
	end

	if
		not self.places or
		self.skeleton ~= rig.skeleton or
		self.place_count > MOST_PLACES
	then
		self.places, self.place_count, self.skeleton = {}, 0, rig.skeleton
	end

	local out = {lines = {}, handles = {}}
	local ok, found = pcall(self.outline.GetGuides, self.outline, node, side)
	local bones = get_bones(rig.skeleton)
	local limb = node.Data.limb
	local is_arm = limb == "upper_arm" or
		limb == "lower_arm" or
		not limb and
		node.ListKey == "arm"

	for i, line in ipairs(ok and found.lines or {}) do
		local points = {}

		for k, point in ipairs(line.points) do
			points[k] = attach(self, bones, point, is_arm)
		end

		out.lines[i] = {points = points, group = line.group, closed = line.closed}
	end

	for i, handle in ipairs(ok and found.handles or {}) do
		out.handles[i] = {
			at = attach(self, bones, handle.at, is_arm),
			axis = handle.axis,
			key = handle.key,
			group = handle.group,
			rate = handle.rate,
		}
	end

	self.attached, self.attached_key = out, key
	return out
end

-- a place, or a way from there, as the bones and the character are
local function pose(rig, world, at, x, y, z, w)
	local m, px, py, pz, total = rig.matrices, 0, 0, 0, 0

	for i = 4, #at, 2 do
		local o, weight = at[i] * 12, at[i + 1]
		px = px + (m[o] * x + m[o + 1] * y + m[o + 2] * z + m[o + 3] * w) * weight
		py = py + (m[o + 4] * x + m[o + 5] * y + m[o + 6] * z + m[o + 7] * w) * weight
		pz = pz + (m[o + 8] * x + m[o + 9] * y + m[o + 10] * z + m[o + 11] * w) * weight
		total = total + weight
	end

	if total == 0 then px, py, pz, total = x, y, z, 1 end

	px, py, pz = px / total, py / total, pz / total
	local wx, wy, wz = world:TransformVectorUnpacked(px, py, pz)

	if w == 1 then return wx, wy, wz end

	local ox, oy, oz = world:TransformVectorUnpacked(0, 0, 0)
	return wx - ox, wy - oy, wz - oz
end

-- where the numbers of a row are in the world, for construction_guides.lua. eye is where that is looked at from
function META:GetGuides(node, eye)
	local out = {lines = {}, handles = {}}
	local model = node.Data and self.component:GetClothesModel()

	if not model then return out end

	local rig, world = model.rig, self.component.Owner.transform:GetWorldMatrix()
	local _, _, side = world:GetInverse():TransformVectorUnpacked(eye:Unpack())
	local attached = get_attached(self, rig, node, side >= 0 and 1 or -1)

	for i, line in ipairs(attached.lines) do
		local points = {}

		for k, at in ipairs(line.points) do
			points[k] = {pose(rig, world, at, at[1], at[2], at[3], 1)}
		end

		out.lines[i] = {points = points, group = line.group, closed = line.closed}
	end

	for i, handle in ipairs(attached.handles) do
		local at, axis = handle.at, handle.axis
		local x, y, z = pose(rig, world, at, axis[1], axis[2], axis[3], 0)
		-- the character can have another size
		local length = math.max(math.sqrt(x * x + y * y + z * z), 1e-6)
		out.handles[i] = {
			at = {pose(rig, world, at, at[1], at[2], at[3], 1)},
			axis = {x / length, y / length, z / length},
			key = handle.key,
			group = handle.group,
			rate = handle.rate / (shape.Scale * length),
		}
	end

	return out
end

local LISTS = {
	upper_arm = "arm",
	lower_arm = "arm",
	thigh = "leg",
	shin = "leg",
}

-- the key of the row for a place on a garment: which piece of it, and the part of the body it goes along with (clothes_warp.PartNames)
function META:Find(slot, piece, limb)
	local entry = self.worn[slot]

	if not entry then return end

	for i, data in ipairs(self.outline.config.layers) do
		if data == entry.data then
			return self.outline:Find(i .. "/" .. (piece or 1), LISTS[limb] or "trunk") or
				self:GetKey(slot)
		end
	end
end

return garment_construction
