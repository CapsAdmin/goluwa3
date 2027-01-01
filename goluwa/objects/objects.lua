local event = import("goluwa/event.lua")
local get_time = import("goluwa/bindings/time.lua")
local traceback = import("goluwa/debug/traceback.lua")
local finalizer_proxy = import("goluwa/table/finalizer_proxy.lua")
local objects = {}
import.loaded["goluwa/objects/objects.lua"] = objects
objects.registered = objects.registered or {}
objects.prepared_metatables = objects.prepared_metatables or {}
objects.invalidate_meta = objects.invalidate_meta or {}
local template_functions = {
	"GetSet",
	"IsSet",
	"Delegate",
	"GetSetDelegate",
	"DelegateProperties",
	"RemoveField",
	"StartStorable",
	"EndStorable",
	"StartOptions",
	"EndOptions",
	"StartCategory",
	"EndCategory",
	"Register",
	"RegisterComponent",
	"CreateObject",
}

function objects.CreateTemplate(type_name)
	local template = {Type = type_name}

	for _, key in ipairs(template_functions) do
		template[key] = objects[key]
	end

	function template.New(...)
		return template:CreateObject(nil, ...)
	end

	local scope = objects.registry_scope

	if scope and debug.getinfo(2, "S").source:starts_with("=script:") then
		template.RegistryKey = scope .. type_name
	end

	return template
end

do
	local blacklist = {
		objects_variables = true,
		Events = true,
		Instances = true,
		Require = true,
		Network = true,
		write_functions = true,
		read_functions = true,
		Args = true,
		type_ids = true,
		storable_variables = true,
		ProtectedFields = true,
	}

	function objects.Register(meta, skip_warning)
		if not HOTRELOAD and not skip_warning then
			if objects.registered[meta.RegistryKey or meta.Type] then
				wlog("objects already registered: " .. meta.Type, 2)
			end
		end

		if not meta.Type then error("The type field was not found!", 2) end

		if meta.Base then
			if type(meta.Base) ~= "table" then
				error(
					string.format(
						"%s: Base must be a table (is %s: %s)",
						meta.Type,
						type(meta.Base),
						tostring(meta.Base)
					),
					2
				)
			end

			if not meta.Base.Type then
				error(string.format("%s: Base table does not have a Type field", meta.Type), 2)
			end

			meta.Base = meta.Base.Type
		end

		for _, key in ipairs(template_functions) do
			if key ~= "CreateObject" and meta[key] == objects[key] then
				meta[key] = nil
			end
		end

		meta.Instances = meta.Instances or table.weak("kv")
		local key = meta.RegistryKey or meta.Type
		objects.registered[key] = meta
		objects.invalidate_meta[key] = true

		if HOTRELOAD then
			logn("Hotreloading objects: " .. meta.Type)
			objects.UpdateObjects(meta)

			for k, v in pairs(meta) do
				if type(v) ~= "function" and not blacklist[k] then
					local found = false

					if meta.objects_variables then
						for _, v in pairs(meta.objects_variables) do
							if v.var_name == k then
								found = true

								break
							end
						end
					end

					local t = type(v)

					if
						t == "number" or
						t == "string" or
						t == "function" or
						t == "boolean" or
						typex(v) == "null"
					then
						found = true
					end

					if not found then
						wlog("%s: META.%s = %s is mutable", meta.Type, k, tostring(v), 2)
					end
				end
			end
		end

		return meta
	end
end

function objects.Unregister(meta)
	local key = meta.RegistryKey or meta.Type
	objects.registered[key] = nil
	objects.prepared_metatables[key] = nil
	objects.invalidate_meta[key] = nil
end

function objects.RebuildMetatables(what)
	for type_name, meta in pairs(objects.registered) do
		if what == nil or what == type_name then
			objects.invalidate_meta[type_name] = nil
			local copy = {}
			local objects_variables = {}
			local storable_variables = {}
			local component_set = {}
			local cmp = {}

			for k, v in pairs(objects.base_metatable) do
				copy[k] = v

				if k == "objects_variables" then
					for k, v in pairs(v) do
						objects_variables[k] = v
					end
				end
			end

			local base_list = {}

			if meta.Base then
				list.insert(base_list, meta.Base)
				local base = meta

				for _ = 1, 50 do
					base = objects.registered[base.Base]

					if not base or not base.Base then break end

					list.insert(base_list, 1, base.Base)
				end

				for _, v in ipairs(base_list) do
					local base = objects.registered[v]

					if base then
						for k, val in pairs(base) do
							copy[k] = val

							if k == "objects_variables" then
								for k, ov in pairs(val) do
									objects_variables[k] = ov
								end
							end

							if k == "storable_variables" then
								for _, sv in ipairs(val) do
									if not list.has_value(storable_variables, sv) then
										list.insert(storable_variables, sv)
									end
								end
							end

							if k == "ComponentSet" then
								for _, cname in ipairs(val) do
									if not list.has_value(component_set, cname) then
										list.insert(component_set, cname)
									end
								end
							end

							if k == "CMP" then
								for ck, cv in pairs(val) do
									local merged = cmp[ck] or {}

									for mk, mv in pairs(cv) do
										merged[mk] = mv
									end

									cmp[ck] = merged
								end
							end
						end
					end
				end
			end

			for k, v in pairs(meta) do
				copy[k] = v

				if k == "objects_variables" then
					for k, v in pairs(v) do
						objects_variables[k] = v
					end
				end

				if k == "storable_variables" then
					for _, sv in ipairs(v) do
						if not list.has_value(storable_variables, sv) then
							list.insert(storable_variables, sv)
						end
					end
				end

				if k == "ComponentSet" then
					for _, cname in ipairs(v) do
						if not list.has_value(component_set, cname) then
							list.insert(component_set, cname)
						end
					end
				end

				if k == "CMP" then
					for ck, cv in pairs(v) do
						local merged = cmp[ck] or {}

						for mk, mv in pairs(cv) do
							merged[mk] = mv
						end

						cmp[ck] = merged
					end
				end
			end

			if next(component_set) then
				copy.ComponentSet = component_set
				meta.ComponentSet = component_set
			end

			if #storable_variables > 0 then
				copy.storable_variables = storable_variables
				meta.storable_variables = storable_variables
			end

			if next(cmp) then
				copy.CMP = cmp
				meta.CMP = cmp
			end

			do
				local tbl = {}

				for _, info in pairs(objects_variables) do
					if info.copy then list.insert(tbl, info) end
				end

				copy.copy_variables = tbl[1] and tbl
			end

			if copy.__index2 then
				copy.__index = function(s, k)
					return copy[k] or copy.__index2(s, k)
				end
			else
				copy.__index = copy
			end

			copy.BaseClass = objects.registered[base_list[#base_list]] or objects.base_metatable
			meta.BaseClass = copy.BaseClass
			copy.objects_variables = objects_variables
			objects.prepared_metatables[type_name] = copy

			if meta.BaseClass then assert(meta.Type ~= meta.BaseClass.Type) end
		end
	end
end

do
	function objects.GetRegistered(type_name)
		if objects.registered[type_name] then
			if objects.invalidate_meta[type_name] then objects.RebuildMetatables() end

			return objects.prepared_metatables[type_name]
		end
	end

	function objects.GetAllRegistered()
		local out = {}

		for _, meta in pairs(objects.registered) do
			list.insert(out, meta)
		end

		return out
	end

	function objects.GetCreated(sorted, type_name)
		if sorted then
			local out = {}

			for _, v in pairs(objects.created_objects) do
				if not type_name or v.Type == type_name then list.insert(out, v) end
			end

			list.sort(out, function(a, b)
				return a:GetCreationTime() < b:GetCreationTime()
			end)

			return out
		end

		return objects.created_objects or {}
	end
end

local function remove_callback(self)
	if (not self.IsValid or self:IsValid()) and self.Remove then self:Remove() end

	if objects.created_objects then objects.created_objects[self] = nil end
end

objects.DisableFinalizer = finalizer_proxy.Disable

do
	local DEBUG = DEBUG or DEBUG_OPENGL
	local setmetatable = setmetatable
	local type = type
	local ipairs = ipairs
	objects.created_objects = objects.created_objects or table.weak("kv")
	objects.created_objects_list = objects.created_objects_list or {}
	local placeholder_keys = {}
	local NO_VARIABLES = {}

	local function build_field_layout(meta)
		local infos = {}

		for _, info in pairs(meta.objects_variables or NO_VARIABLES) do
			infos[#infos + 1] = info
		end

		table.sort(infos, function(a, b)
			if a.order ~= b.order then return (a.order or 0) < (b.order or 0) end

			return a.var_name < b.var_name
		end)

		local layout = {}

		for i = 1, #infos do
			layout[i] = infos[i].var_name
		end

		for _, key in ipairs(meta.FieldLayout) do
			layout[#layout + 1] = key
		end

		meta.FieldLayout = layout
		meta.field_layout_built = true
		local fields = {}

		for i = 1, #layout do
			fields[i] = string.format("[%q] = false", layout[i])
		end

		meta.new_with_layout = assert(loadstring("return {" .. table.concat(fields, ", ") .. "}", "=object layout"))
		return layout
	end

	-- the same as apply_field_layout on an empty table, which would grow by a rehash for every power of two
	local function create_with_layout(meta)
		if not meta.field_layout_built then build_field_layout(meta) end

		local layout = meta.FieldLayout
		local self = meta.new_with_layout()

		for i = 1, #layout do
			local key = layout[i]
			rawset(self, key, rawget(meta, key))
		end

		return self
	end

	-- insert every key in one order so all instances share one hash layout (HREFK guards), keys without a default
	-- are cleared afterwards, which keeps their node
	local function apply_field_layout(self, meta)
		local layout = meta.field_layout_built and meta.FieldLayout or build_field_layout(meta)
		local count = 0

		for i = 1, #layout do
			local key = layout[i]

			if rawget(self, key) == nil then
				local default = rawget(meta, key)

				if default == nil then
					count = count + 1
					placeholder_keys[count] = key
					rawset(self, key, false)
				else
					rawset(self, key, default)
				end
			end
		end

		for i = 1, count do
			rawset(self, placeholder_keys[i], nil)
		end
	end

	function objects.CreateObject(meta, override, a, b, c, d, e, f)
		assert(f == nil)
		meta = assert(objects.GetRegistered(meta.RegistryKey or meta.Type))

		if not meta.__gc then meta.__gc = remove_callback end

		local self

		if meta.FieldLayout and not override then
			self = setmetatable(create_with_layout(meta), meta)
		else
			self = setmetatable(override or {}, meta)

			if meta.FieldLayout then apply_field_layout(self, meta) end
		end

		if meta.copy_variables then
			for _, info in ipairs(meta.copy_variables) do
				self[info.var_name] = info.copy()
			end
		end

		if not meta.Instances then meta.Instances = table.weak("kv") end

		self:SetSuppressEvents(true)

		if self.OnConstruct then self:OnConstruct(a, b, c, d, e) end

		if self.OnCreate then self:OnCreate(a, b, c, d, e) end

		if self.OnPostCreate then self:OnPostCreate(a, b, c, d, e) end

		self:SetSuppressEvents(false)

		if self.OnFirstCreated and not meta.Instances[1] then
			self:OnFirstCreated()
		end

		objects.created_objects[self] = self
		list.insert(meta.Instances, self)
		self.__instance_index = #meta.Instances

		if DEBUG then
			self:SetDebugTrace(debug.traceback())
			self:SetCreationTime(get_time())
		end

		return self
	end
end

function objects.SafeRemove(obj)
	if has_index(obj) and obj.IsValid and obj.Remove and obj:IsValid() then
		obj:Remove()
	end
end

function objects.UpdateObjects(meta)
	if type(meta) == "string" then meta = objects.GetRegistered(meta) end

	if not meta then return end

	for _, obj in pairs(objects.GetCreated()) do
		if obj.Type == meta.Type then
			if HOTRELOAD then
				if obj.OnReload then obj:OnReload() end

				for k, v in pairs(meta) do
					if type(v) == "function" then
						if
							type(obj[k]) == "function" and
							debug.getinfo(v).source ~= debug.getinfo(obj[k]).source and
							#string.dump(v) < #string.dump(obj[k])
						then
							llog(
								"not overriding smaller function %s:%s(%s)",
								meta.Type,
								k,
								list.concat_member(debug.get_upvalues(v), "key", ", ")
							)
						else
							obj[k] = v
						end
					elseif obj[k] == nil then
						obj[k] = v
					end
				end
			else
				for k, v in pairs(meta) do
					if type(v) == "function" then obj[k] = v end
				end
			end
		end
	end
end

function objects.RemoveObjects(type_name)
	for _, obj in pairs(objects.GetCreated()) do
		if obj.Type == type_name then if obj:IsValid() then obj:Remove() end end
	end
end

function objects.DumpObjectCount()
	local found = {}

	for obj in pairs(objects.GetCreated()) do
		local name = obj.Type
		found[name] = (found[name] or 0) + 1
	end

	local sorted = {}

	for k, v in pairs(found) do
		list.insert(sorted, {k = k, v = v})
	end

	list.sort(sorted, function(a, b)
		return a.v > b.v
	end)

	for _, v in ipairs(sorted) do
		logn(v.k, " = ", v.v)
	end
end

do
	local __store = false
	local __meta
	local __options
	local __category

	function objects.StartStorable(meta, options)
		__store = true
		__meta = meta
		__options = options
	end

	function objects.EndStorable()
		__store = false
		__meta = nil
		__options = nil
	end

	function objects.StartOptions(meta, options)
		__options = options
	end

	function objects.EndOptions()
		__options = nil
	end

	function objects.StartCategory(meta, name)
		__category = name
	end

	function objects.EndCategory()
		__category = nil
	end

	function objects.GetStorableVariables(meta)
		return meta.storable_variables or {}
	end

	function objects.GetPropertyInfo(meta, name)
		if meta.objects_variables then return meta.objects_variables[name] end
	end

	local function is_list_property(info)
		return info.compare == "list" or info.list_type or info.list_enums or info.list_length
	end

	local function list_equals(a, b)
		if a == b then return true end

		if type(a) ~= "table" or type(b) ~= "table" then return false end

		for i = 1, math.max(#a, #b) do
			if a[i] ~= b[i] then return false end
		end

		return true
	end

	local function get_expected_description(info)
		if info.validate == "boolean" then return "boolean" end

		if info.validate == "number" then return "number" end

		if info.validate == "integer" then return "integer" end

		if info.validate == "string" then return "string" end

		if info.enums then return "one of: " .. table.concat(info.enums, ", ") end

		if is_list_property(info) then
			local parts = {"list"}

			if info.list_length then list.insert(parts, "length " .. info.list_length) end

			if info.list_type then
				list.insert(parts, "values of type " .. info.list_type)
			end

			if info.list_enums then
				list.insert(parts, "values in: " .. table.concat(info.list_enums, ", "))
			end

			return list.concat(parts, ", ")
		end

		return info.type or "valid value"
	end

	local function validation_error(info, value, level)
		error(
			string.format(
				"property %q: expected %s, got %s",
				info.var_name,
				get_expected_description(info),
				type(value) == "string" and string.format("%q", value) or tostring(value)
			),
			level or 2
		)
	end

	local function validate_scalar(info, value, level)
		if info.validate == "boolean" then
			if type(value) ~= "boolean" then validation_error(info, value, level) end
		elseif info.validate == "number" then
			if type(value) ~= "number" then validation_error(info, value, level) end
		elseif info.validate == "integer" then
			if type(value) ~= "number" or value % 1 ~= 0 then
				validation_error(info, value, level)
			end
		elseif info.validate == "string" then
			if type(value) ~= "string" then validation_error(info, value, level) end
		elseif type(info.validate) == "function" then
			local new_value = info.validate(value, info)

			if new_value ~= nil then value = new_value end
		end

		if info.enums and not info.enum_lookup[value] then
			validation_error(info, value, level)
		end

		return value
	end

	local function has_validation(info)
		return info.validate or
			info.enums or
			info.list_type or
			info.list_enums or
			info.list_length
	end

	function objects.ParsePropertyValue(info, value, level)
		if not has_validation(info) then return value end

		if value == nil then return nil end

		if is_list_property(info) then
			if type(value) ~= "table" then validation_error(info, value, level) end

			if info.list_length and #value ~= info.list_length then
				validation_error(info, value, level)
			end

			for i = 1, #value do
				local item = value[i]

				if info.list_type and type(item) ~= info.list_type then
					validation_error(info, item, level)
				end

				if info.list_enums and not info.list_enum_lookup[item] then
					validation_error(info, item, level)
				end
			end

			return value
		end

		return validate_scalar(info, value, level)
	end

	function objects.IsPropertyValueEqual(info, a, b)
		if info and info.compare == "list" then return list_equals(a, b) end

		return a == b
	end

	local function get_type(val)
		local t = type(val)

		if (t == "table" or t == "userdata" or t == "cdata") and val.Type then
			return val.Type
		end

		return t
	end

	function objects.CommitProperty(obj, key, value)
		local info = objects.GetPropertyInfo(getmetatable(obj), key)

		if info and info.commit then
			info.commit(obj, value)
			return true
		end

		return false
	end

	function objects.SetProperty(obj, key, value)
		local info = objects.GetPropertyInfo(getmetatable(obj), key)

		if info then
			value = objects.ParsePropertyValue(info, value, 2)

			if info.type ~= "nil" and value ~= nil then
				local actual_type = get_type(value)

				if actual_type ~= info.type then
					if not (info.type == "number" and tonumber(value)) then
						error(
							string.format(
								"%s: property %q: expected %s, got %s",
								obj.Type or "unknown",
								key,
								info.type,
								actual_type
							),
							2
						)
					end
				end
			end

			obj[info.set_name](obj, value)
			return true
		end

		local setter = "Set" .. key

		if obj[setter] then
			obj[setter](obj, value)
			return true
		end

		return false
	end

	function objects.GetProperty(obj, key)
		local info = objects.GetPropertyInfo(getmetatable(obj), key)

		if info then return obj[info.get_name](obj) end

		local getter = "Get" .. key

		if obj[getter] then return obj[getter](obj) end

		local is_getter = "Is" .. key

		if obj[is_getter] then return obj[is_getter](obj) end

		return obj[key]
	end

	function objects.DelegateProperties(meta, from, var_name, callback)
		meta[var_name] = NULL

		for _, info in pairs(objects.GetStorableVariables(from)) do
			if not meta[info.var_name] then
				objects.SetupProperty{
					meta = meta,
					var_name = info.var_name,
					default = info.default,
					set_name = info.set_name,
					get_name = info.get_name,
				}

				if callback then
					meta[info.set_name] = function(self, var)
						self[info.var_name] = var

						if self[var_name]:IsValid() then
							self[var_name][info.set_name](self[var_name], var)
						end

						self[callback](self, var)
					end
				else
					meta[info.set_name] = function(self, var)
						self[info.var_name] = var

						if self[var_name]:IsValid() then
							self[var_name][info.set_name](self[var_name], var)
						end
					end
				end

				meta[info.get_name] = function(self)
					if self[var_name]:IsValid() then
						return self[var_name][info.get_name](self[var_name])
					end

					return self[info.var_name]
				end
			end
		end
	end

	local function build_lookup(values)
		local lookup = {}

		for _, v in ipairs(values) do
			lookup[v] = true
		end

		return lookup
	end

	objects.version_counter = objects.version_counter or 0
	objects.VERSION_LOG_SIZE = 65536
	objects.version_log = objects.version_log or setmetatable({}, {__mode = "v"})

	local function notify_property_listeners(self, info, old_value, new_value)
		if info.callback then
			if type(info.callback) == "string" then
				self[info.callback](self, info.var_name, old_value, new_value)
			elseif info.callback then
				info.callback(self, new_value, old_value, info.var_name)
			end
		end

		local listeners = self.property_change_listeners

		if listeners then
			if listeners.any then
				for _, callback in pairs(listeners.any) do
					callback(self, info.var_name, new_value, old_value, info)
				end
			end

			if listeners.by_name and listeners.by_name[info.var_name] then
				for _, callback in pairs(listeners.by_name[info.var_name]) do
					callback(self, info.var_name, new_value, old_value, info)
				end
			end
		end
	end

	objects.NotifyPropertyListeners = notify_property_listeners

	function objects.SetupProperty(info)
		local meta = info.meta or __meta

		if __options then table.merge(info, __options) end

		if __category then info.category = __category end

		local function commit(self, var)
			if var == nil then
				var = info.default
			elseif has_validation(info) then
				var = objects.ParsePropertyValue(info, var, 2)
			elseif type(info.default) == "number" then
				var = tonumber(var) or info.default
			elseif type(info.default) == "string" then
				var = tostring(var)
			end

			local old_value = self[info.var_name]
			self[info.var_name] = var

			if info.versioned and old_value ~= var then
				local version = objects.version_counter + 1
				objects.version_counter = version
				self.property_version = version
				objects.version_log[version % objects.VERSION_LOG_SIZE] = self
			end

			if info.callback or self.property_change_listeners then
				if self.SuppressEvents then return end

				if not objects.IsPropertyValueEqual(info, old_value, var) then
					notify_property_listeners(self, info, old_value, var)
				end
			end
		end

		info.commit = commit
		objects.property_counter = (objects.property_counter or 0) + 1
		info.order = objects.property_counter
		local set_name = info.set_name
		local get_name = info.get_name
		meta[set_name] = meta[set_name] or commit
		local var_name = info.var_name

		if not meta[get_name] then
			info.default_getter = function(self)
				return self[var_name]
			end
			meta[get_name] = info.default_getter
		end

		meta[info.var_name] = info.default
		info.type = info.type or get_type(info.default)

		if info.enums then info.enum_lookup = build_lookup(info.enums) end

		if info.list_enums then info.list_enum_lookup = build_lookup(info.list_enums) end

		if __store then
			info.storable = true
			meta.storable_variables = meta.storable_variables or {}
			list.insert(meta.storable_variables, info)
		end

		local default_type = type(info.default)

		if
			(
				default_type == "table" or
				default_type == "cdata"
			)
			and
			type(info.default.__copy) == "function"
		then
			info.copy = function()
				return info.default:__copy()
			end
		elseif type(info.default) == "table" then
			if not next(info.default) then
				info.copy = function()
					return {}
				end
			elseif getmetatable(info.default) then
				wlog(
					"Default value for %s has a metatable, but does not have a __copy method. This may cause issues if multiple instances of the object are created.",
					name,
					2
				)
			else
				info.copy = function()
					return table.copy(info.default)
				end
			end
		end

		meta.objects_variables = meta.objects_variables or {}
		meta.objects_variables[info.var_name] = info
		return info
	end

	local function add(meta, name, default, extra_info, get)
		local info = {
			meta = meta,
			default = default,
			var_name = name,
			set_name = "Set" .. name,
			get_name = get .. name,
		}

		if extra_info then
			if list.is_list(extra_info) and #extra_info > 1 then
				extra_info = {enums = extra_info}
			end

			table.merge(info, extra_info)
		end

		return objects.SetupProperty(info)
	end

	function objects.GetSet(meta, name, default, extra_info)
		if type(meta) == "string" and __meta then
			return add(__meta, meta, name, default, "Get")
		else
			return add(meta, name, default, extra_info, "Get")
		end
	end

	function objects.IsSet(meta, name, default, extra_info)
		if type(meta) == "string" and __meta then
			return add(__meta, meta, name, default, "Is")
		else
			return add(meta, name, default, extra_info, "Is")
		end
	end

	function objects.Delegate(meta, key, func_name, func_name2)
		if not func_name2 then func_name2 = func_name end

		meta[func_name] = function(self, ...)
			return self[key][func_name2](self[key], ...)
		end
	end

	function objects.GetSetDelegate(meta, func_name, def, key)
		local get = "Get" .. func_name
		local set = "Set" .. func_name
		local info = objects.GetSet(meta, func_name, def)
		objects.Delegate(meta, key, get)
		objects.Delegate(meta, key, set)
		return info
	end

	function objects.RemoveField(meta, name)
		meta["Set" .. name] = nil
		meta["Get" .. name] = nil
		meta["Is" .. name] = nil
		meta[name] = nil
	end
end

objects.ParentingTemplate = import("goluwa/objects/parenting_template.lua")
import("goluwa/objects/base_object.lua")
import("goluwa/objects/null.lua")
import("goluwa/objects/property_link.lua")

do
	objects.focused_obj = NULL

	function objects.SetFocusedObject(obj)
		if obj and obj.Owner and obj.Owner:IsValid() then
			return objects.SetFocusedObject(obj.Owner)
		end

		if objects.focused_obj == obj then return end

		local old = objects.focused_obj or NULL

		if old:IsValid() then if old.OnUnfocus then old:OnUnfocus() end end

		objects.focused_obj = obj or NULL

		if obj and obj:IsValid() then if obj.OnFocus then obj:OnFocus() end end
	end

	function objects.GetFocusedObject()
		return objects.focused_obj
	end
end

return objects
