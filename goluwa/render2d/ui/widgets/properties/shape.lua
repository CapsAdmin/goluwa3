-- property editor nodes for a property that holds a plain table.
-- A property says what its table holds with the "shape" option of GetSet, and gets rows for it:
--   {type = "number"}                   a value: number, integer, string, boolean, vec3, color, enum (with enums),
--                                       code (with code = the language)
--   {fields = {field, ...}}             a record, each field a value with a place in the record:
--                                         key = "Bone"       the record's key; a vec3 or color there is {x, y, z}
--                                         keys = {1, 2, 3}   a vec3 or color spread over these keys of the record
--                                         text               the row's name (the key otherwise)
--                                         default            what the field is in a new record
--                                         optional = true    it can be absent, and is until it is edited
--                                         enums              a list, or function(target) that returns one
--                                         pick = "bone"      it can be picked in the scene, which is asked for
--                                                            with the PickObject event as for a property
--   {list = shape, default = item,     an array of that shape. default is what a new item is (a record's
--    label = function(item, i),        defaults otherwise), label names an item's header. add asks for the
--    add = function(target, insert)}    new item some other way and calls insert(item) when it has it, or
--                                       returns false for a new item as usual. item_buttons gives the
--    item_buttons = function(target,    buttons of an item's header, {Icon, Tooltip, OnClick}. edit(change)
--      item, i, edit)                   calls change(item) and sets the property to the list with that item
--   {map = shape, keys = function(target)}  a table of that shape by name, keys lists the names there can be
-- A table property without a shape is a row of Lua source.
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local shape = {}
local event = import("goluwa/event.lua")
local DEFAULTS = {
	number = 0,
	integer = 0,
	string = "",
	boolean = false,
	enum = "",
	code = "",
}

local function to_lua(value)
	return (table.to_source(value):gsub("^return ", ""):gsub("%s*\n$", ""))
end

-- the value of a field as it is stored in a record
local function get_default(field)
	if field.default ~= nil then
		return type(field.default) == "table" and table.copy(field.default) or field.default
	end

	if field.type == "vec3" then return {0, 0, 0} end

	if field.type == "color" then return {1, 1, 1, 1} end

	return DEFAULTS[field.type]
end

local function new_value(spec)
	if spec.default ~= nil then
		return type(spec.default) == "table" and table.copy(spec.default) or spec.default
	end

	if spec.list or spec.map then return {} end

	if spec.fields then
		local record = {}

		for _, field in ipairs(spec.fields) do
			if not field.optional then
				local value = get_default(field)

				if field.keys then
					for i, key in ipairs(field.keys) do
						record[key] = value[i]
					end
				else
					record[field.key] = value
				end
			end
		end

		return record
	end

	return get_default(spec)
end

-- a record that is being made by editing one of its fields has the others too
local function fill_record(spec, record)
	for _, field in ipairs(spec.fields) do
		if not field.optional then
			local value

			if field.keys then
				for i, key in ipairs(field.keys) do
					if record[key] == nil then
						value = value or get_default(field)
						record[key] = value[i]
					end
				end
			elseif record[field.key] == nil then
				record[field.key] = get_default(field)
			end
		end
	end
end

local function read_field(field, record)
	local stored

	if field.keys then
		stored = {}

		for i, key in ipairs(field.keys) do
			stored[i] = record[key]
		end

		if stored[1] == nil then stored = nil end
	else
		stored = record[field.key]
	end

	if stored == nil then stored = get_default(field) end

	if field.type == "vec3" then
		return Vec3(stored[1] or 0, stored[2] or 0, stored[3] or 0)
	elseif field.type == "color" then
		return Color(stored[1] or 1, stored[2] or 1, stored[3] or 1, stored[4] or 1)
	end

	return stored
end

local function write_field(field, record, value)
	if field.type == "vec3" then
		value = {value.x, value.y, value.z}
	elseif field.type == "color" then
		value = {value.r, value.g, value.b, value.a}
	elseif field.type == "integer" then
		value = math.floor((tonumber(value) or 0) + 0.5)
	end

	if field.keys then
		for i, key in ipairs(field.keys) do
			record[key] = value[i]
		end
	else
		record[field.key] = value
	end
end

local function is_set(field, record)
	if field.keys then return record[field.keys[1]] ~= nil end

	return record[field.key] ~= nil
end

-- context: target, commit(restructure)
local build

local function build_leaf(context, field, record, path, text, parent_spec)
	local node = {
		Key = path,
		Text = text,
		Type = field.type == "enum" and "enum" or field.type,
		Value = read_field(field, record),
		Precision = field.type == "integer" and 0 or field.precision or 3,
		Min = field.min,
		Max = field.max,
		ShowSlider = field.slider,
		CodeLanguage = field.code,
		Description = field.description,
	}

	if field.type == "enum" then
		local enums = type(field.enums) == "function" and
			field.enums(context.target) or
			field.enums or
			{}
		node.Options = {}

		for _, option in ipairs(enums) do
			node.Options[#node.Options + 1] = {Text = tostring(option), Value = option}
		end
	end

	if field.optional then
		node.ContextActions = {
			{
				Text = "Clear",
				OnClick = function()
					if field.keys then
						for _, key in ipairs(field.keys) do
							record[key] = nil
						end
					else
						record[field.key] = nil
					end

					context.commit(true)
				end,
			},
		}
	end

	-- a field that is not in the table shows what it would be, dimmed
	if not is_set(field, record) then node.LabelColor = "text_disabled" end

	node.OnChange = function(_, value)
		if parent_spec and parent_spec.fields then fill_record(parent_spec, record) end

		write_field(field, record, value)
		return context.commit(false)
	end

	if field.pick then
		node.RowButtons = {
			{
				Icon = "target",
				Tooltip = "pick in the scene",
				OnClick = function()
					event.Call(
						"PickObject",
						field.pick,
						function(value)
							if read_field(field, record) == value then return end

							node.OnChange(node, value)
							-- the row and its header show the old value until they are made again
							context.commit(true)
						end,
						{target = context.target, current = read_field(field, record)}
					)
				end,
			},
		}
	end

	return node
end

local function build_record(context, spec, record, path)
	local children = {}

	for _, field in ipairs(spec.fields) do
		local name = field.text or tostring(field.key or field.keys[1])
		children[#children + 1] = build_leaf(context, field, record, path .. "/" .. name, name, spec)
	end

	return children
end

local function is_scalar(spec)
	return not (spec.fields or spec.list or spec.map)
end

-- the nodes under a header for a value of spec that is container[key]
local function build_children(context, spec, container, key, path)
	if spec.fields then
		return build_record(context, spec, container[key], path)
	end

	return {build(context, spec, container, key, path, "value")}
end

local function build_list(context, spec, container, key, path, text)
	local list = container[key]
	local item_spec = spec.list
	local node = {Key = path, Text = text, Type = "list", Display = "rows", Items = {}}

	for i = 1, #list do
		if is_scalar(item_spec) then
			local field = table.shallow_copy(item_spec)
			field.key = i
			node.Items[i] = build_leaf(context, field, list, path .. "/" .. i, tostring(i))
		else
			node.Items[i] = {
				Key = path .. "/" .. i,
				Text = spec.label and spec.label(list[i], i) or "item",
				Collapsed = true,
				Children = build_children(context, item_spec, list, i, path .. "/" .. i),
				HeaderButtons = spec.item_buttons and
					spec.item_buttons(
						context.target,
						list[i],
						i,
						function(change)
							change(list[i])
							context.commit(true)
						end
					) or
					nil,
			}
		end
	end

	local function insert(index)
		table.insert(list, index, new_value(item_spec))
		context.commit(true)
	end

	node.Actions = {
		Add = function()
			local asked = spec.add and
				spec.add(context.target, function(item)
					-- the item can come long after it was asked for: it goes in the list as it is then
					if context.refresh and container == context.holder then
						context.refresh()
						list = container[key] or {}
						container[key] = list
					end

					local made = new_value(item_spec)

					if type(made) == "table" and type(item) == "table" then
						for k, v in pairs(item) do
							made[k] = v
						end
					elseif item ~= nil then
						made = item
					end

					list[#list + 1] = made
					context.commit(true)
				end)

			if asked == false or not spec.add then insert(#list + 1) end
		end,
		Insert = insert,
		Duplicate = function(index)
			local item = list[index]
			table.insert(list, index + 1, type(item) == "table" and table.copy(item) or item)
			context.commit(true)
		end,
		Remove = function(index)
			table.remove(list, index)
			context.commit(true)
		end,
		Move = function(from, to)
			table.insert(list, to, table.remove(list, from))
			context.commit(true)
		end,
		Clear = function()
			for i = #list, 1, -1 do
				list[i] = nil
			end

			context.commit(true)
		end,
		Copy = function()
			return to_lua(list)
		end,
	}
	return node
end

local function build_map(context, spec, container, key, path, text)
	local map = container[key]
	local item_spec = spec.map
	local node = {Key = path, Text = text, IsGroup = true, Children = {}}
	local names = {}

	for name in pairs(map) do
		names[#names + 1] = name
	end

	table.sort(names, function(a, b)
		return tostring(a) < tostring(b)
	end)

	for _, name in ipairs(names) do
		local child_path = path .. "/" .. tostring(name)
		local child
		local remove = {
			{
				Text = "Remove",
				OnClick = function()
					map[name] = nil
					context.commit(true)
				end,
			},
		}

		if is_scalar(item_spec) then
			local field = table.shallow_copy(item_spec)
			field.key = name
			child = build_leaf(context, field, map, child_path, tostring(name))
		else
			child = {
				Key = child_path,
				Text = tostring(name),
				IsGroup = true,
				Collapsed = true,
				Children = build_children(context, item_spec, map, name, child_path),
			}
		end

		child.ContextActions = remove
		node.Children[#node.Children + 1] = child
	end

	local add = {}

	for _, name in ipairs(spec.keys and spec.keys(context.target) or {}) do
		if map[name] == nil then
			add[#add + 1] = {
				Text = tostring(name),
				OnClick = function()
					map[name] = new_value(item_spec)
					context.commit(true)
				end,
			}
		end
	end

	if add[1] then
		node.Children[#node.Children + 1] = {Key = path .. "/+", Type = "add", Tooltip = "Add " .. text, Items = add}
	end

	return node
end

function build(context, spec, container, key, path, text)
	if spec.list then
		if container[key] == nil then container[key] = {} end

		return build_list(context, spec, container, key, path, text)
	elseif spec.map then
		if container[key] == nil then container[key] = {} end

		return build_map(context, spec, container, key, path, text)
	elseif spec.fields then
		if container[key] == nil then container[key] = {} end

		return {
			Key = path,
			Text = text,
			IsGroup = true,
			Children = build_record(context, spec, container[key], path),
		}
	end

	local field = table.shallow_copy(spec)
	field.key = key
	return build_leaf(context, field, container, path, text)
end

local function is_empty(value)
	return type(value) == "table" and next(value) == nil
end

-- the node of a property with a shape. get() is the property's table, set(value) sets it and returns whether
-- it could, rebuild() makes the editor's rows again after items came or went
function shape.BuildNode(spec, options)
	-- the rows edit a copy, and the property is set to a copy of that: its setter sees a new table each time
	local holder = {value = options.get()}

	if type(holder.value) == "table" then holder.value = table.copy(holder.value) end

	local context = {target = options.target, holder = holder}

	function context.refresh()
		holder.value = options.get()

		if type(holder.value) == "table" then holder.value = table.copy(holder.value) end
	end

	function context.commit(restructure)
		local value = holder.value

		-- a table nothing is left in is no table, unless the property starts out as one
		if is_empty(value) and options.default == nil then value = nil end

		if type(value) == "table" then value = table.copy(value) end

		local ok = options.set(value)

		if restructure then options.rebuild() end

		return ok
	end

	local node = build(context, spec, holder, "value", options.key, options.text)

	if spec.fields then
		node.ContextActions = {
			{
				Text = "Clear",
				OnClick = function()
					holder.value = {}
					context.commit(true)
				end,
			},
		}
	end

	node.Description = node.Description or options.description
	return node
end

-- the node of a table property without a shape: its Lua source, set when it reads as a table or as nothing
function shape.BuildSourceNode(options)
	local value = options.get()
	local ok, source = true, ""

	if value ~= nil then ok, source = pcall(to_lua, value) end

	-- a table holding something that has no source form, such as a vector, is shown as it prints and left alone
	if not ok then
		local parts = {}

		for key, held in pairs(value) do
			parts[#parts + 1] = tostring(key) .. " = " .. tostring(held)
		end

		table.sort(parts)
		return {
			Key = options.key,
			Text = options.text,
			Type = "string",
			Value = "{" .. table.concat(parts, ", ") .. "}",
			ReadOnly = true,
			Description = options.description,
			OnChange = function()
				return false
			end,
		}
	end

	return {
		Key = options.key,
		Text = options.text,
		Type = "code",
		CodeLanguage = "lua",
		Value = source,
		Description = options.description,
		OnChange = function(_, text)
			text = tostring(text or "")

			if text:trim() == "" then return options.set(nil) end

			local chunk = loadstring("return " .. text)

			if not chunk then return false end

			setfenv(chunk, {})
			local ok, result = pcall(chunk)

			if not ok or type(result) ~= "table" then return false end

			return options.set(result)
		end,
	}
end

return shape
