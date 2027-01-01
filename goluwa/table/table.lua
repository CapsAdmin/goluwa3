function table.random_pairs(tbl)
	local sorted = {}

	for key, val in pairs(tbl) do
		list.insert(sorted, {key = key, val = val, rand = math.random()})
	end

	list.sort(sorted, function(a, b)
		return a.rand > b.rand
	end)

	local i = 0
	return function()
		i = i + 1

		if sorted[i] then return sorted[i].key, sorted[i].val end
	end
end

function table.lowecase_lookup(tbl, key)
	for k, v in pairs(tbl) do
		if k:lower() == key:lower() then return v end
	end
end

function table.to_list(tbl, sort)
	local lst = {}

	for key, val in pairs(tbl) do
		list.insert(lst, {key = key, val = val})
	end

	if sort then list.sort(lst, sort) end

	return lst
end

function table.sorted_pairs(tbl, sort)
	local lst = table.to_list(tbl, sort)
	local i = 0
	return function()
		i = i + 1

		if lst[i] then return lst[i].key, lst[i].val end
	end
end

function table.has_value(tbl, val)
	for k, v in pairs(tbl) do
		if v == val then return k end
	end

	return false
end

function table.get_key(tbl, val)
	for k in pairs(tbl) do
		if k == val then return k end
	end

	return nil
end

function table.count(tbl)
	local i = 0

	for _ in pairs(tbl) do
		i = i + 1
	end

	return i
end

do
	local buffer = require("string.buffer").new()
	-- the keys of a list of each length in the order they are in: as text, 10 is before 2
	local orders = {}

	local function is_before(a, b)
		return tostring(a) < tostring(b)
	end

	local function get_order(count)
		if not orders[count] then
			local order = {}

			for i = 1, count do
				order[i] = i
			end

			table.sort(order, is_before)
			orders[count] = order
		end

		return orders[count]
	end

	local function is_list(value, count)
		for i = 1, count do
			if value[i] == nil then return false end
		end

		local total = 0

		for _ in pairs(value) do
			total = total + 1
		end

		return total == count
	end

	-- by type and then as text
	local function get_keys(value)
		local count = #value

		if count < 64 and is_list(value, count) then return get_order(count) end

		local by_type, types, keys = {}, {}, {}

		for key in pairs(value) do
			local kind = type(key)

			if not by_type[kind] then
				by_type[kind] = {}
				types[#types + 1] = kind
			end

			table.insert(by_type[kind], key)
		end

		table.sort(types)

		for _, kind in ipairs(types) do
			local own = by_type[kind]

			if kind == "string" then
				table.sort(own)
			else
				table.sort(own, is_before)
			end

			for _, key in ipairs(own) do
				keys[#keys + 1] = key
			end
		end

		return keys
	end

	local function serialize(value, seen)
		local value_type = type(value)

		if value_type ~= "table" then
			buffer:put(value_type, ":", tostring(value))
			return
		end

		assert(not seen[value], "cannot serialize a table that contains itself")
		seen[value] = true
		buffer:put("table:{")

		for i, key in ipairs(get_keys(value)) do
			buffer:put(i > 1 and ",[" or "[")
			serialize(key, seen)
			buffer:put("]=")
			serialize(value[key], seen)
		end

		seen[value] = nil
		buffer:put("}")
	end

	function table.serialize_sorted(value)
		buffer:reset()
		serialize(value, {})
		return buffer:get()
	end
end

function table.merge_many(...)
	local args = {...}
	local result = {}

	for _, tbl in ipairs(args) do
		table.merge(result, tbl, true)
	end

	return result
end

function table.merge(a, b, merge_aray, ...)
	for k, v in pairs(b) do
		if type(v) == "table" and type(a[k]) == "table" then
			if merge_aray and list.is_list(a[k]) and list.is_list(v) then
				local offset = #a[k]

				for i = 1, #v do
					a[k][i + offset] = v[i]
				end
			else
				table.merge(a[k], v, merge_aray)
			end
		else
			a[k] = v
		end
	end

	return a
end

function table.virtual_merge(tbl, nodes)
	return setmetatable(
		tbl,
		{
			__index = function(_, key)
				local found = {}

				for _, node in ipairs(nodes) do
					local val = node[key]

					if val ~= nil then
						if type(val) ~= "table" then
							return val
						else
							list.insert(found, val)
						end
					end
				end

				if #found == 0 then return nil end

				return table.virtual_merge(found, found)
			end,
		}
	)
end

function table.add(a, b)
	for _, v in pairs(b) do
		list.insert(a, v)
	end
end

function table.random(tbl)
	local key = math.random(1, table.count(tbl))
	local i = 1

	for _key, _val in pairs(tbl) do
		if i == key then return _val, _key end

		i = i + 1
	end
end

do
	local lookup_table = {}
	local type = type
	local pairs = pairs
	local getmetatable = getmetatable

	local function copy(obj, skip_meta)
		local t = type(obj)

		if t == "number" or t == "string" or t == "function" or t == "boolean" then
			return obj
		end

		if lookup_table[obj] then
			return lookup_table[obj]
		elseif t == "table" then
			local new_table = {}
			lookup_table[obj] = new_table

			for key, val in pairs(obj) do
				new_table[copy(key, skip_meta)] = copy(val, skip_meta)
			end

			if skip_meta then return new_table end

			local meta = getmetatable(obj)

			if meta then setmetatable(new_table, meta) end

			return new_table
		end

		return obj
	end

	function table.copy(obj, skip_meta)
		table.clear(lookup_table)
		return copy(obj, skip_meta)
	end
end

function table.shallow_copy(tbl)
	local new = {}

	for k, v in pairs(tbl) do
		new[k] = v
	end

	return new
end

function table.weak(mode)
	assert(mode == "kv" or mode == "k" or mode == "v", "mode must be kv, k or v")
	return setmetatable({}, {__mode = mode})
end

function table.equal(o1, o2, ignore_mt)
	if o1 == o2 then return true end

	local o1Type = type(o1)
	local o2Type = type(o2)

	if o1Type ~= o2Type then return false end

	if o1Type ~= "table" then return false end

	if not ignore_mt then
		local mt1 = getmetatable(o1)

		if mt1 and mt1.__eq then return o1 == o2 end
	end

	local keySet = {}

	for key1, value1 in pairs(o1) do
		local value2 = o2[key1]

		if value2 == nil or table.equal(value1, value2, ignore_mt) == false then
			return false
		end

		keySet[key1] = true
	end

	for key2, _ in pairs(o2) do
		if not keySet[key2] then return false end
	end

	return true
end

do
	local select = _G.select

	function table.pack(...)
		return {n = select("#", ...), ...}
	end

	local unpack = _G.unpack

	function table.unpack(tbl, i, j)
		return unpack(tbl, i, j or tbl.n)
	end
end

do
	local format = string.format
	local concat = table.concat
	local IDENTIFIER = "^[%a_][%w_]*$"
	local INLINE_WIDTH = 100

	local function key_order(key, order)
		return order[key] or math.huge
	end

	local function write(value, order, indent)
		local kind = type(value)

		if kind == "number" then
			assert(value == value and math.abs(value) ~= math.huge, "cannot write nan or inf")
			local text

			for precision = 6, 17 do
				text = format("%." .. precision .. "g", value)

				if tonumber(text) == value then break end
			end

			return text == "-0" and "0" or text
		elseif kind == "string" then
			if value:find("\n", 1, true) and not value:find("[^\n\t\32-\126]") then
				local level = ""

				while (value .. "]"):find("]" .. level .. "]", 1, true) do
					level = level .. "="
				end

				return "[" .. level .. "[" .. "\n" .. value .. "]" .. level .. "]"
			end

			return format("%q", value)
		elseif kind == "boolean" then
			return tostring(value)
		end

		assert(kind == "table", "cannot write a " .. kind)
		local parts, named = {}, {}

		for i = 1, #value do
			parts[i] = write(value[i], order, indent .. "\t")
		end

		for key in pairs(value) do
			if not (type(key) == "number" and key >= 1 and key <= #value and key % 1 == 0) then
				assert(type(key) == "string", "can only write string keys and list items")
				named[#named + 1] = key
			end
		end

		table.sort(named, function(a, b)
			local oa, ob = key_order(a, order), key_order(b, order)

			if oa ~= ob then return oa < ob end

			return a < b
		end)

		for _, key in ipairs(named) do
			local name = key:find(IDENTIFIER) and key or format("[%q]", key)
			parts[#parts + 1] = name .. " = " .. write(value[key], order, indent .. "\t")
		end

		if parts[1] == nil then return "{}" end

		local inline = "{" .. concat(parts, ", ") .. "}"

		if #inline <= INLINE_WIDTH and not inline:find("\n", 1, true) then
			return inline
		end

		return "{\n" .. indent .. "\t" .. concat(parts, ",\n" .. indent .. "\t") .. ",\n" .. indent .. "}"
	end

	function table.to_source(value, key_priority)
		local order = {}

		for i, key in ipairs(key_priority or {}) do
			order[key] = i
		end

		return "return " .. write(value, order, "") .. "\n"
	end
end

table.sort = import("goluwa/table/sort.lua")
table.new = require("table.new")
table.print = import("goluwa/tostring_object.lua").dump_object
table.tostring = import("goluwa/tostring_object.lua").tostring_object
