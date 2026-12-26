local fields = import("lua/body/garment_fields.lua")
local garments = import("lua/body/garments.lua")
local steps = import("lua/body/garment_steps.lua")
local guides = import("lua/body/garment_guides.lua")
local shape = import("lua/body/shape.lua")
-- what an outfit is made of as a tree, with the settings of whatever is selected in it, for the editor. It changes the
-- tables of the garments in place. A row of the tree is known by its table, so it stays the same one when it is moved
local outline = {}
local META = {}
META.__index = META
-- of the columns of a table together
local TABLE_WIDTH = 310
local GARMENT_ICON = "layers"

-- options: config = {detail, body, skin, layers}, names (of the garments by their tables), origin (what a table is in its
-- file), materials (names), get_available(), which gives names of garments, and document, see garment_document.lua
function outline.New(options)
	local self = setmetatable(options, META)
	self.ids, self.id_count = setmetatable({}, {__mode = "k"}), 0
	-- not shown and not worn, but still there
	self.hidden = setmetatable({}, {__mode = "k"})
	return self
end

-- something was changed: what it was, for the undo, and a key that is the same for changes of the same thing. select is the
-- key of the row to go to, if it is another one
function META.OnChange(name, key, select) end

-- there are other rows or other settings now. select is the key of the one to go to, if it is another one
function META.OnRestructure(select) end

function META:get_key(object)
	if not self.ids[object] then
		self.id_count = self.id_count + 1
		self.ids[object] = "item" .. self.id_count
	end

	return self.ids[object]
end

function META:restructure(name, select)
	local key = select and self:get_key(select)
	self.OnRestructure(key)
	self.OnChange(name, nil, key)
end

-- a setting of the row that is selected
function META:changed(node_key, label)
	self.OnChange(self.settings_title .. ": " .. label:lower(), node_key)
end

local function prettify(name)
	name = tostring(name):gsub("_", " ")
	return name:sub(1, 1):upper() .. name:sub(2)
end

local function index_of(list, object)
	for i, other in ipairs(list) do
		if other == object then return i end
	end
end

-- settings
local function to_shown(value, unit)
	if unit == "plain" then return value end

	return math.floor(value * 100 * 1e5 + 0.5) / 1e5
end

local function to_data(value, unit)
	if unit == "plain" then return value end

	return math.floor(value * 1e6 + 0.5) / 1e8
end

-- a step that is a small part of the number, and as many decimals as it takes
local function get_step(value, unit, integer)
	if integer then return 1, 0 end

	value = math.abs(value)

	if unit == "plain" then return value >= 5 and 0.1 or 0.01, 3 end

	return value >= 3 and 0.1 or 0.01, 3
end

local function number_node(self, key, label, help, unit, info, get, set, default)
	local value = to_shown(get(), unit)
	local step, precision = get_step(value, unit, info.integer)
	return {
		Key = key,
		Text = label,
		Description = help ~= "" and help or nil,
		Type = info.integer and "integer" or "number",
		Value = value,
		Default = default and to_shown(default, unit) or nil,
		Min = info.min,
		Max = info.max,
		Step = step,
		Precision = precision,
		GetValue = function()
			return to_shown(get(), unit)
		end,
		OnChange = function(_, new_value)
			local taken = set(to_data(new_value, unit))
			self:changed(key, label)
			return taken
		end,
	}
end

local function enum_node(self, key, label, help, options, value, default, set)
	return {
		Key = key,
		Text = label,
		Description = help ~= "" and help or nil,
		Type = "enum",
		Options = options,
		Searchable = #options > 8,
		Value = value,
		Default = default,
		OnChange = function(_, new_value)
			set(new_value)
			self:changed(key, label)
		end,
	}
end

local SAME = "same as the garment"
local NONE = "none"

-- the rows of a list in a list, as a table
local function table_node(self, key, info, list, origin)
	local columns = {}

	for i, column in ipairs(info.columns) do
		columns[i] = {Text = column[1], Width = math.floor(TABLE_WIDTH / #info.columns)}
	end

	local least = info.least or 2

	-- half way to the next one, or as far again as the last one was
	local function between(index)
		local a, b = list[index - 1], list[index]
		local row = {}

		if a and b then
			for i in ipairs(a) do
				row[i] = (a[i] + b[i]) / 2
			end
		elseif b then
			local c = list[index + 1] or b

			for i in ipairs(b) do
				row[i] = i == 1 and b[i] * 2 - c[i] or b[i]
			end
		else
			local c = list[index - 2] or a

			for i in ipairs(a) do
				row[i] = i == 1 and a[i] * 2 - c[i] or a[i]
			end
		end

		if row[1] == (a or b)[1] and not (a and b) then row[1] = row[1] + 0.02 end

		return row
	end

	local function insert(index)
		table.insert(list, index, between(index))
		self:restructure("add a row to " .. info.label:lower())
	end

	local items = {}

	for i, row in ipairs(list) do
		local cells = {}
		local before = origin and origin[i]

		for n, column in ipairs(info.columns) do
			cells[n] = number_node(
				self,
				key .. "/" .. i .. "/" .. n,
				column[1],
				"",
				column.unit or "cm",
				column,
				function()
					return row[n]
				end,
				function(value)
					local wanted = value

					-- they are in order, one can not go past the next
					if info.sorted and n == 1 then
						if list[i - 1] then value = math.max(value, list[i - 1][1] + 0.002) end

						if list[i + 1] then value = math.min(value, list[i + 1][1] - 0.002) end
					end

					row[n] = value
					return value == wanted
				end,
				before and before[n]
			)
		end

		items[i] = {Key = key .. "/" .. i, Cells = cells}
	end

	return {
		Key = key,
		Text = info.label,
		Description = info.help ~= "" and info.help or nil,
		Type = "list",
		Display = "table",
		Columns = columns,
		Items = items,
		Actions = {
			Add = function()
				insert(#list + 1)
			end,
			Insert = insert,
			Duplicate = function(index)
				insert(index + 1)
			end,
			Move = function(from, to)
				if info.sorted then return end

				table.insert(list, to, table.remove(list, from))
				self:restructure("move a row of " .. info.label:lower())
			end,
			Remove = function(index)
				if #list <= least then return end

				table.remove(list, index)
				self:restructure("remove a row of " .. info.label:lower())
			end,
			Clear = function()
				for i = #list, least + 1, -1 do
					table.remove(list, i)
				end

				self:restructure("clear " .. info.label:lower())
			end,
		},
	}
end

-- defaults are those of a key that the data does not have
local function add_field(self, out, prefix, info, data, defaults)
	local key, unit = info.key, info.unit or "cm"
	local node_key = prefix .. "/" .. key
	local origin = self.origin[data]
	local value, before = data[key], origin and origin[key]
	local default = defaults and defaults[key]

	if default == nil or default == false then default = info.default end

	local function set(new_value)
		data[key] = new_value
	end

	if info.columns then
		out[#out + 1] = table_node(self, node_key, info, value, before)
		return
	end

	if unit == "text" then
		out[#out + 1] = {
			Key = node_key,
			Text = info.label,
			Description = info.help,
			Type = "string",
			Value = value or "",
			OnChange = function(_, new_value)
				set(new_value ~= "" and new_value or nil)
				self:changed(node_key, info.label)
			end,
		}
		return
	end

	if unit == "bool" then
		out[#out + 1] = {
			Key = node_key,
			Text = info.label,
			Description = info.help ~= "" and info.help or nil,
			Type = "boolean",
			Value = value == true,
			Default = origin and before == true or nil,
			OnChange = function(_, new_value)
				set(new_value or nil)
				self:changed(node_key, info.label)
			end,
		}
		return
	end

	if unit == "material" then
		local options = {}

		if info.optional then options[1] = SAME end

		for _, name in ipairs(self.materials) do
			options[#options + 1] = name
		end

		out[#out + 1] = enum_node(
			self,
			node_key,
			info.label,
			info.help,
			options,
			value or SAME,
			origin and (before or SAME),
			function(name)
				set(name ~= SAME and name or nil)
			end
		)
		return
	end

	if unit == "limb" or unit == "part" or unit == "weave" or unit == "finger" then
		local options = unit == "limb" and
			fields.Limbs or
			unit == "part" and
			fields.Parts or
			unit == "finger" and
			fields.Fingers or
			fields.Weaves

		if unit == "weave" then
			options = {NONE, unpack(options)}
			value, default = value or NONE, NONE
		end

		local labels, values = {}, {}

		for i, name in ipairs(options) do
			labels[i] = prettify(name)
			values[labels[i]] = name
		end

		out[#out + 1] = enum_node(
			self,
			node_key,
			info.label,
			info.help,
			labels,
			prettify(value or default),
			origin and prettify(before or default),
			function(label)
				local name = values[label]
				set(name ~= NONE and name or nil)
			end
		)
		return
	end

	if info.parts or info.names then
		local shown = value or default

		-- one that is left out has nothing to edit
		if type(shown) ~= "table" or shown[1] == nil then return end

		local function write(index, number)
			-- the one of the defaults is shared
			if not data[key] then data[key] = {unpack(shown)} end

			data[key][index] = number
		end

		if info.names then
			local values, was, precision = {}, before and {}, {}

			for i in ipairs(info.names) do
				values[i] = to_shown(shown[i], unit)
				precision[i] = 3

				if was then was[i] = to_shown(before[i], unit) end
			end

			out[#out + 1] = {
				Key = node_key,
				Text = info.label,
				Description = info.help ~= "" and info.help or table.concat(info.names, ", "),
				Type = "numbers",
				Components = info.names,
				Value = values,
				Default = was,
				Min = info.min,
				Precision = precision,
				DragStep = unit == "plain" and 0.01 or 0.025,
				OnChange = function(_, new_value)
					for i in ipairs(info.names) do
						if new_value[i] ~= values[i] then
							values[i] = new_value[i]
							write(i, to_data(new_value[i], unit))
						end
					end

					self:changed(node_key, info.label)
				end,
			}
			return
		end

		for i, label in ipairs(info.parts) do
			out[#out + 1] = number_node(
				self,
				node_key .. "/" .. i,
				label,
				info.help,
				info.units and info.units[i] or unit,
				info,
				function()
					return (data[key] or shown)[i]
				end,
				function(number)
					write(i, number)
				end,
				before and before[i]
			)
		end

		return
	end

	if value == nil and type(default) ~= "number" then return end

	out[#out + 1] = number_node(
		self,
		node_key,
		info.label,
		info.help,
		unit,
		info,
		function()
			return data[key] or default
		end,
		set,
		origin and (before or default)
	)
end

local function add_fields(self, name, prefix, list, data, defaults)
	local children = {}

	for _, info in ipairs(list) do
		add_field(self, children, prefix, info, data, defaults)
	end

	return {Key = prefix, Text = name, Children = children}
end

-- what can be set of what is selected: its title, what it is, and items for a property editor
function META:GetSettings(node)
	local info, data = node.Info, node.Data

	if not data then return node.Text, node.Help or "", {} end

	local prefix = node.Key
	self.settings_title = node.Text
	local items = {add_fields(self, "Settings", prefix, info.fields, data, node.Defaults)}

	if node.IsStep then
		add_field(self, items[1].Children, prefix, fields.Name, data)
	end

	if not node.IsRoot then
		add_field(self, items[1].Children, prefix, fields.Note, data)
	end

	for _, group in ipairs(info.groups or {}) do
		local part = data[group.key]

		-- a jacket has an armhole or not, what is there for every garment is made when it is first set
		if part or group.key ~= "armhole" then
			local shared = part or {}

			if not part then
				shared = setmetatable(
					{},
					{
						__newindex = function(t, key, value)
							setmetatable(t, nil)
							t[key] = value
							data[group.key] = t
						end,
					}
				)
			end

			local item = add_fields(self, group.name, prefix .. "/" .. group.key, group.fields, shared)
			item.Collapsed = not group.open or nil
			items[#items + 1] = item
		end
	end

	self.numbers = {}

	local function collect(items)
		for _, item in ipairs(items) do
			if item.Key and item.OnChange then self.numbers[item.Key] = item end

			collect(item.Children or item.Items or item.Cells or {})
		end
	end

	collect(items)
	return node.Text, info.help or node.Help or "", items
end

-- one number of the settings that were asked for last, by its key: one in a list has the key of that and its place
function META:find_number(key)
	local item = self.numbers and self.numbers[key]

	if item then return item end

	local list, index = key:match("^(.*)/(%d+)$")
	item = list and self.numbers and self.numbers[list]

	if item and item.Type == "numbers" then return item, tonumber(index) end
end

function META:GetNumber(key)
	local item, index = self:find_number(key)

	if not item then return end

	return {
		Text = index and item.Text .. ", " .. item.Components[index] or item.Text,
		Value = index and item.Value[index] or item.GetValue(),
		Unit = " cm",
		PerMeter = 100,
	}
end

function META:SetNumber(key, value)
	local item, index = self:find_number(key)
	value = math.clamp(value, item.Min or -math.huge, item.Max or math.huge)

	if index then
		local values = {unpack(item.Value)}
		values[index] = value
		item.OnChange(item, values)
		item.Value = values
		return value
	end

	item.OnChange(item, value)
	item.Value = item.GetValue()
	return item.Value
end

-- where the numbers of a row are on the model, for the guides.lua of the editor
function META:GetGuides(node, side)
	local data = node.Data
	local kind = data and
		(
			data.kind or
			node.ListKey == "outline" and
			"rod" or
			data == self.config.skin and
			"skin"
		)
	local surface = node.Parts and next(node.Parts) and self.preview:GetSurface(next(node.Parts))
	local found = guides.Get(kind, data, node.Defaults, node.Key, side, surface)
	local scale = shape.Scale

	-- as the model is bent, before the lines, which may have the same points
	for _, handle in ipairs(found.handles) do
		local at, axis = handle.at, handle.axis
		local x, y, z = at[1] * scale, at[2] * scale, at[3] * scale
		local bend = self.preview:GetBend(at[1], at[2], at[3])

		if bend then
			x, y, z = bend(x, y, z, 1)
			handle.axis = {bend(axis[1], axis[2], axis[3], 0)}
		end

		handle.at = {x, y, z}
		handle.rate = handle.rate / scale
	end

	for _, line in ipairs(found.lines) do
		for _, point in ipairs(line.points) do
			if not point.scaled then
				local x, y, z = point[1] * scale, point[2] * scale, point[3] * scale
				local bend = self.preview:GetBend(point[1], point[2], point[3])

				if bend then x, y, z = bend(x, y, z, 1) end

				point[1], point[2], point[3] = x, y, z
				point.scaled = true
			end
		end
	end

	return found
end

-- the tree
local function copy_new(info, list_key)
	local new = info.new or {}
	-- a part of a body can start with the same as that of a garment
	return table.copy(new[list_key] or new[list_key:gsub("^body_", "")] or new)
end

local function get_step_info(list_key, step)
	if list_key == "outline" then return fields.Rod end

	return fields.Steps[step.kind] or
		{
			name = prettify(step.kind),
			icon = "warning",
			help = "This kind is not known.",
			fields = {},
		}
end

function META:new_step(list_key, kind)
	if list_key == "outline" then return copy_new(fields.Rod, list_key) end

	local step = copy_new(fields.Steps[kind], list_key)
	step.kind = kind
	return step
end

-- kinds of steps that can be added to a list, as items of a menu
-- accepts is what they have to be made for
function META:get_step_menu(piece, list_key, accepts)
	local function add(kind)
		local list = piece[list_key]

		if not list then
			list = {}
			piece[list_key] = list
		end

		local step = self:new_step(accepts, kind)
		table.insert(list, step)
		self:restructure("add " .. get_step_info(list_key, step).name:lower(), step)
	end

	if list_key == "outline" then
		return {
			{
				Text = fields.Rod.name,
				Icon = fields.Rod.icon,
				Tooltip = fields.Rod.help,
				OnClick = add,
			},
		}
	end

	local items = {}

	for kind, info in pairs(fields.Steps) do
		if info.lists[accepts] then
			items[#items + 1] = {
				Text = info.name,
				Icon = info.icon,
				Tooltip = info.help,
				OnClick = function()
					add(kind)
				end,
			}
		end
	end

	table.sort(items, function(a, b)
		return a.Text < b.Text
	end)

	return items
end

-- what every row of a list has in its menu
function META:get_list_menu(list, object, info)
	local index = index_of(list, object)
	local name = info.name:lower()

	local function move(to)
		table.insert(list, to, table.remove(list, index))
		self:restructure("move " .. name)
	end

	return {
		{
			Text = "Move up",
			Icon = "arrow_up",
			Disabled = index <= (info.first or 1),
			OnClick = function()
				move(index - 1)
			end,
		},
		{
			Text = "Move down",
			Icon = "arrow_down",
			Disabled = index == #list or info.fixed,
			OnClick = function()
				move(index + 1)
			end,
		},
		{
			Text = "Duplicate",
			Icon = "copy",
			OnClick = function()
				local copy = table.copy(object)

				if self.names[object] then self.document:NameCopy(copy, object) end

				table.insert(list, index + 1, copy)
				self:restructure("duplicate " .. name, copy)
			end,
		},
		{
			Text = "Remove",
			Icon = "trash",
			Disabled = info.fixed,
			OnClick = function()
				table.remove(list, index)
				self:restructure("remove " .. name, list[index] or list[index - 1] or info.parent)
			end,
		},
	}
end

local function join(first, second)
	for _, item in ipairs(second) do
		first[#first + 1] = item
	end

	return first
end

-- hidden is not worn: what is under it is whole again. It is only about what is seen here, not a part of the data
local function add_eye(self, node, object)
	node.IsOff = function()
		return self.hidden[object] == true
	end
	node.Switch = {
		Icons = {"eye", "eye_off"},
		Tooltip = "take off or put on, only in this view",
		OnClick = function()
			self.hidden[object] = not self.hidden[object] or nil
			self:restructure("")
		end,
	}
	return node
end

function META:step_node(piece, list_key, step, parts, accepts)
	local info = get_step_info(list_key, step)
	local list = piece[list_key]
	local name = info.name

	if step.limb then name = name .. ", " .. prettify(step.limb):lower() end

	if step.part and step.part ~= list_key then
		name = name .. ", " .. step.part
	end

	if step.finger then name = prettify(step.finger) end

	if step.name then name = prettify(step.name) end

	return {
		IsStep = true,
		Key = self:get_key(step),
		Text = name,
		Icon = info.icon,
		Tooltip = info.help ~= "" and info.help or nil,
		Info = info,
		Data = step,
		Defaults = list_key ~= "outline" and
			steps.Kinds[step.kind] and
			steps.Kinds[step.kind].defaults or
			nil,
		Parts = parts,
		List = list,
		ListKey = accepts,
		IsOff = function()
			return step.off == true
		end,
		Switch = {
			Icons = {"power", "power"},
			Tooltip = "leave this step out or put it back",
			OnClick = function()
				step.off = not step.off or nil
				self:restructure((step.off and "leave out " or "put back ") .. name:lower())
			end,
		},
		Menu = function()
			return self:get_list_menu(list, step, {parent = piece, name = name})
		end,
	}
end

function META:list_node(piece, info, parts)
	local list, accepts = piece[info.key], info.list or info.key
	local children = {}

	for i, step in ipairs(list) do
		children[i] = self:step_node(piece, info.key, step, parts, accepts)
	end

	return {
		Key = self:get_key(piece) .. "/" .. info.key,
		Text = info.name,
		Icon = "folder",
		Tooltip = info.help,
		Help = info.help .. "\n\nThe steps are done from top to bottom. Drag them to change the order, + adds one.",
		Parts = parts,
		Children = children,
		List = list,
		ListKey = accepts,
		IsList = true,
		Add = function()
			return self:get_step_menu(piece, info.key, accepts)
		end,
	}
end

function META:piece_node(garment, piece, layer, index)
	local info = fields.Pieces[piece.kind] or error("unknown piece " .. tostring(piece.kind), 0)
	local parts = {[layer .. "/" .. index] = true}
	local children, missing = {}, {}

	if piece.kind == "shell" then
		for _, list_info in ipairs(fields.Lists) do
			if piece[list_info.key] and piece[list_info.key][1] then
				children[#children + 1] = self:list_node(piece, list_info, parts)
			elseif list_info.key ~= "outline" then
				missing[#missing + 1] = {
					Text = "Add " .. list_info.name:lower(),
					Icon = "plus",
					OnClick = function()
						local step = self:new_step(list_info.key, list_info.new)
						piece[list_info.key] = {step}
						self:restructure("add " .. list_info.name:lower(), step)
					end,
				}
			end
		end
	end

	-- what is on a cloth comes after it
	local fixed = index == 1
	local name = prettify(piece.name or info.name)
	return add_eye(
		self,
		{
			Key = self:get_key(piece),
			Text = name,
			Icon = info.icon,
			Tooltip = info.help,
			Info = info,
			Data = piece,
			Defaults = garments.Pieces[piece.kind],
			Parts = parts,
			Children = children[1] and children or nil,
			List = garment.pieces,
			ListKey = "pieces",
			Fixed = fixed,
			Menu = function()
				return join(
					missing,
					self:get_list_menu(
						garment.pieces,
						piece,
						{first = 2 + (fixed and 1 or 0), fixed = fixed, parent = garment, name = name}
					)
				)
			end,
		},
		piece
	)
end

function META:garment_node(garment, layer)
	local children, parts = {}, {}

	for i, piece in ipairs(garment.pieces) do
		children[i] = self:piece_node(garment, piece, layer, i)
		parts[layer .. "/" .. i] = true
	end

	local name = prettify(self.names[garment])
	local help = "What is higher in the list is worn over what is lower."
	local others = self.document:GetOtherWearers(garment)

	if others[1] then
		help = help .. "\n\nAlso worn by " .. table.concat(others, ", ") .. ", which " .. (
				others[2] and
				"change" or
				"changes"
			) .. " with it. Right click it in the list to give this outfit its own."
	end

	return add_eye(
		self,
		{
			Key = self:get_key(garment),
			Text = name,
			Icon = GARMENT_ICON,
			Help = help,
			Info = fields.Garment,
			Data = garment,
			Defaults = {tile = 0.11},
			Parts = parts,
			Expanded = true,
			Children = children,
			List = self.config.layers,
			ListKey = "layers",
			Add = function()
				local items = {}

				for _, kind in ipairs{"patch", "buttons"} do
					local info = fields.Pieces[kind]
					items[#items + 1] = {
						Text = info.name,
						Icon = info.icon,
						Tooltip = info.help,
						OnClick = function()
							local piece = table.copy(info.new)
							piece.kind = kind
							piece.name = info.name:lower()
							table.insert(garment.pieces, piece)
							self:restructure("add " .. piece.name, piece)
						end,
					}
				end

				return items
			end,
			Menu = function()
				local layers = self.config.layers
				local menu = self:get_list_menu(layers, garment, {name = name})
				local up, down = menu[1], menu[2]
				-- the outermost one is at the top
				up.Text, down.Text = "Wear under the next one", "Wear over the next one"
				up.Icon, down.Icon = "arrow_down", "arrow_up"
				menu[1], menu[2] = down, up
				table.insert(
					menu,
					3,
					{
						Text = "Save as another garment",
						Icon = "edit",
						Tooltip = "gives it a file of its own, so other outfits keep the one they have",
						OnClick = function()
							import("lua/name_prompt.lua"){
								Title = "NAME OF THE GARMENT",
								Text = self.names[garment] .. "_" .. self.name,
								Validate = function(text)
									return self.document:CheckGarmentName(text)
								end,
								OnSubmit = function(text)
									self.document:Rename(garment, text)
									self:restructure("name it " .. self.names[garment], garment)
								end,
							}
						end,
					}
				)
				return menu
			end,
		},
		garment
	)
end

local SKIN_PARTS = {["skin/body"] = true, ["skin/hands"] = true}

function META:body_node(body)
	local config = self.config
	local children = {}

	for i, info in ipairs(fields.BodyLists) do
		body[info.key] = body[info.key] or {}
		children[i] = self:list_node(body, info, SKIN_PARTS)
	end

	local name = self.document.body_name
	local help = fields.Body.help
	local others = self.document:GetOtherUsers()

	if others[1] then
		help = help .. "\n\nAlso the body of " .. table.concat(others, ", ") .. (
				others[2] and
				", which change" or
				", which changes"
			) .. " with it. Right click it in the list to give this outfit its own."
	end

	local function wear(hidden)
		for _, garment in ipairs(config.layers) do
			self.hidden[garment] = hidden
		end

		self:restructure("")
	end

	return {
		Key = self:get_key(body),
		Text = "Body, " .. prettify(name):lower(),
		Icon = fields.Body.icon,
		Info = setmetatable({help = help}, {__index = fields.Body}),
		Data = body,
		Parts = SKIN_PARTS,
		Children = children,
		Menu = function()
			return {
				{
					Text = "Take off all clothes",
					Icon = "eye_off",
					Tooltip = "only in this view",
					Disabled = not config.layers[1],
					OnClick = function()
						wear(true)
					end,
				},
				{
					Text = "Put them on again",
					Icon = "eye",
					Disabled = not config.layers[1],
					OnClick = function()
						wear(nil)
					end,
				},
				{
					Text = "Save as another body",
					Icon = "edit",
					Tooltip = "gives it a file of its own, so other outfits keep the one they have",
					OnClick = function()
						import("lua/name_prompt.lua"){
							Title = "NAME OF THE BODY",
							Text = name .. "_" .. self.name,
							Validate = function(text)
								return self.document:CheckBodyName(text)
							end,
							OnSubmit = function(text)
								self.document:RenameBody(text)
								self:restructure("name it " .. self.document.body_name, body)
							end,
						}
					end,
				},
			}
		end,
	}
end

-- rows for a tree with one root, the outermost garment first. On top of what a tree takes, a row has
-- Parts: the ids of the pieces it is about, IsOff(), Switch = {Icons, Tooltip, OnClick}, and Menu() and Add(), which give
-- items for a menu
function META:GetItems()
	local config = self.config
	local children = {}

	for i = #config.layers, 1, -1 do
		children[#children + 1] = self:garment_node(config.layers[i], i)
	end

	if config.skin then
		children[#children + 1] = add_eye(
			self,
			{
				Key = self:get_key(config.skin),
				Text = fields.Skin.name,
				Icon = fields.Skin.icon,
				Info = fields.Skin,
				Data = config.skin,
				Defaults = {top = 1.5, cell = 0.0075, hand_cell = 0.0034},
				Parts = SKIN_PARTS,
			},
			config.skin
		)
	end

	children[#children + 1] = self:body_node(config.body)
	return {
		{
			Key = "outfit",
			Text = prettify(self.name),
			Icon = "user",
			Help = "All that is worn, the outermost first. Click something on the model to find it here.",
			Info = {
				help = "All that is worn, the outermost first. Click something on the model to find it here.",
				fields = {
					{
						key = "detail",
						label = "Detail",
						help = "of the whole model. Less is faster",
						unit = "plain",
						min = 0.2,
						max = 1.5,
					},
				},
				groups = fields.Build,
			},
			Data = config,
			Parts = {},
			Expanded = true,
			Children = children,
			IsRoot = true,
			Add = function()
				local items = {}

				for i, name in ipairs(self.get_available()) do
					items[i] = {
						Text = prettify(name),
						Icon = GARMENT_ICON,
						OnClick = function()
							local garment = self.document:Load(name)
							table.insert(config.layers, garment)
							self:restructure("put on " .. prettify(name):lower(), garment)
						end,
					}
				end

				return items
			end,
		},
	}
end

-- can what is dragged go there: steps to a list that has a use for them, pieces within their garment, garments among
-- themselves
function META:CanDrop(drop)
	local from, to = drop.source_node, drop.target_node

	if not from.List or from.IsList or from.Fixed then return false end

	if drop.position == "inside" then
		return to.IsList and get_step_info(from.ListKey, from.Data).lists[to.ListKey] == true
	end

	if not to.List or to.IsList then return false end

	if from.ListKey == "pieces" or from.ListKey == "layers" then
		return to.List == from.List and not (to.Fixed and drop.position == "before")
	end

	if to.ListKey == "pieces" or to.ListKey == "layers" then return false end

	return get_step_info(from.ListKey, from.Data).lists[to.ListKey] == true
end

function META:Drop(drop)
	if not self:CanDrop(drop) then return false end

	local from, to = drop.source_node, drop.target_node
	table.remove(from.List, index_of(from.List, from.Data))

	if drop.position == "inside" then
		table.insert(to.List, from.Data)
	else
		local after = drop.position == "after"

		-- garments are shown the other way around
		if from.ListKey == "layers" then after = not after end

		table.insert(to.List, index_of(to.List, to.Data) + (after and 1 or 0), from.Data)
	end

	self:restructure("move " .. from.Text:lower())
	return true
end

-- the key of the row that is about a place on a piece. where is which part of the cloth it is in, if it has several
function META:Find(id, where)
	local layer, index = id:match("^(%d+)/(%d+)$")

	if not layer then
		return self:get_key(self.config.body) .. (where and "/" .. where or "")
	end

	local garment = self.config.layers[tonumber(layer)]
	local piece = garment and garment.pieces[tonumber(index)]

	if not piece then return end

	local key = self:get_key(piece)

	if where and piece[where] and piece[where][1] then return key .. "/" .. where end

	return key
end

return outline
