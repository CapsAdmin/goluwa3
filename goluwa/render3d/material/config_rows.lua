-- a material as something that is edited where it is used: the rows of a table of changes (a material config)
-- over a material that is left as it is. A row shows the change, or what the material has without one, and a
-- row set back to what the material has is no longer a change, so only what was changed is kept.
-- Every property of a material that is a number, a colour, a switch, a vector, a text or a texture has a row,
-- in a group, and a row that needs another one to do anything is left out until that one is set
local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local objects = import("goluwa/objects/objects.lua")
local config_rows = {}
-- the rows that are looked for first. key: what the change is in the config, a short name where a material is
-- made from one. property: what it is on a material. plain: what it is without a material
local BASICS = {
	{
		key = "Color",
		type = "color",
		property = "ColorMultiplier",
		plain = {1, 1, 1, 1},
	},
	{key = "AlbedoTexture", text = "Texture", texture = true},
	{key = "TextureScale", type = "vec2", plain = {1, 1}, requires = "AlbedoTexture"},
	{key = "NormalTexture", text = "NormalMap", texture = true},
	{
		key = "NormalMapScale",
		type = "vec2",
		plain = {1, 1},
		requires = "NormalTexture",
	},
	{
		key = "Roughness",
		type = "number",
		property = "RoughnessMultiplier",
		plain = 0.6,
		min = 0,
		max = 1,
		slider = true,
	},
	{
		key = "Metallic",
		type = "number",
		property = "MetallicMultiplier",
		plain = 0,
		min = 0,
		max = 1,
		slider = true,
	},
	{key = "AlphaTest", type = "boolean", property = "AlphaTest"},
	{key = "Translucent", type = "boolean", property = "Translucent"},
	{key = "Additive", type = "boolean", property = "Additive"},
	{key = "DoubleSided", type = "boolean", property = "DoubleSided"},
	{key = "Unlit", type = "boolean", property = "Unlit"},
}
config_rows.BasicGroup = "basics"
-- how a picture is laid over the surface, past how many times it repeats, which is with the basics. These and
-- the two scales are not properties a material stores but another way of setting its texture transforms
local TILING = {
	{
		key = "TextureOffset",
		type = "vec2",
		plain = {0, 0},
		requires = "AlbedoTexture",
	},
	{key = "TextureRotation", type = "number", plain = 0, requires = "AlbedoTexture"},
	{
		key = "NormalMapOffset",
		type = "vec2",
		plain = {0, 0},
		requires = "NormalTexture",
	},
	{
		key = "NormalMapRotation",
		type = "number",
		plain = 0,
		requires = "NormalTexture",
	},
}
-- the group of a property by how its name starts, the first that fits. Those that fit none are "other"
local GROUPS = {
	{
		"surface",
		{
			"NormalMap",
			"MetallicRoughness",
			"MetallicTexture",
			"MetallicMask",
			"RoughnessTexture",
			"RoughnessM",
			"Specular",
			"SecondarySpecular",
			"DiffuseRoughness",
			"Cavity",
			"PackedSpecular",
			"Clearcoat",
		},
	},
	{"emission", {"Emissive", "Emits", "Rim", "ExposureCompensation"}},
	{
		"skin and cloth",
		{"Skin", "Subsurface", "Sheen", "Strand", "DiffuseTransmission", "Transmission"},
	},
	{"glass", {"Refraction", "IndexOfRefraction", "AbbeNumber", "CastsCaustics"}},
	{"detail", {"MicroDetail", "Height", "Detail", "Albedo2", "Normal2", "Blend"}},
	{
		"weathering",
		{
			"Porosity",
			"Wetness",
			"Snow",
			"Grime",
			"Chip",
			"Moss",
			"GroundDust",
			"TextureCavity",
			"Flammability",
		},
	},
	{
		"blending",
		{
			"Alpha",
			"Dithered",
			"Modulate",
			"VertexTint",
			"Paintable",
			"SimpleLighting",
			"DisplayReferred",
			"Decal",
			"BackMaterial",
			"BentNormals",
		},
	},
}
-- what is of no use where a model's material is changed: the ground, water and sound, and what the engine
-- works out for itself
local LEFT_OUT = {
	"Terrain",
	"Medium",
	"Acoustic",
	"SurfaceProgram",
	"Derived",
	"Name",
	"OriginalMaterial",
	-- what the sliders of a face make
	"SkinTint",
	"SkinWear",
	"SkinGrown",
	"SkinHair",
	"SkinFinish",
	"SkinLids",
	"SkinFold",
	"SkinPouch",
	"SkinBrow",
	"SkinShare",
	"SkinSize",
	"SkinMiddle",
	"SkinFolds",
	"SkinBase",
	"SkinMarks",
	"SkinPlaces",
}
local TYPES = {
	number = true,
	boolean = true,
	color = true,
	vec2 = true,
	vec3 = true,
	string = true,
	render_texture = true,
}

local function starts_with_any(name, prefixes)
	for _, prefix in ipairs(prefixes) do
		if name:sub(1, #prefix) == prefix then return true end
	end

	return false
end

local function is_color(value)
	return type(value) == "cdata" and value.r ~= nil
end

local function equal(a, b)
	if type(a) == "cdata" and type(b) == "cdata" then
		return tostring(a) == tostring(b)
	end

	return a == b
end

local function is_active(value)
	return value ~= nil and
		value ~= false and
		value ~= 0 and
		value ~= "none" and
		value ~= ""
end

local fields

-- every row there can be, as {key, text, type, property or texture, plain, group, requires}, the basics first
function config_rows.GetFields()
	if fields then return fields end

	fields = {}
	local taken = {}
	local infos = {}

	for _, info in ipairs(objects.GetStorableVariables(import("goluwa/render3d/material/material.lua"))) do
		infos[info.var_name] = info
	end

	for _, field in ipairs(BASICS) do
		local info = infos[field.texture and
			field.key or
			field.property] or
			not field.property and
			field

		if info then
			local copy = {}

			for k, v in pairs(field) do
				copy[k] = v
			end

			if copy.texture then
				copy.type = "string"
				copy.asset = "textures"
				copy.plain = ""
				copy.property = field.key
			elseif copy.plain == nil then
				copy.plain = info.default
			end

			copy.property = copy.property or copy.key
			copy.group = config_rows.BasicGroup
			copy.requires = info.requires
			taken[copy.property] = true
			fields[#fields + 1] = copy
		end
	end

	for _, field in ipairs(TILING) do
		local copy = {property = field.key, group = "tiling"}

		for k, v in pairs(field) do
			copy[k] = v
		end

		fields[#fields + 1] = copy
	end

	for _, info in ipairs(objects.GetStorableVariables(import("goluwa/render3d/material/material.lua"))) do
		local name = info.var_name

		if
			not taken[name] and
			not info.Hidden and
			TYPES[info.type] and
			not starts_with_any(name, LEFT_OUT)
		then
			local group = "other"

			for _, entry in ipairs(GROUPS) do
				if starts_with_any(name, entry[2]) then
					group = entry[1]

					break
				end
			end

			local texture = info.type == "render_texture"
			fields[#fields + 1] = {
				key = name,
				property = name,
				type = texture and "string" or info.type,
				asset = texture and "textures" or nil,
				texture = texture or nil,
				plain = texture and "" or info.default,
				min = info.min,
				max = info.max,
				slider = info.slider,
				enums = info.enums,
				group = group,
				requires = info.requires,
			}
		end
	end

	-- a group's rows together, the groups in their order and what fits none last
	local order = {[config_rows.BasicGroup] = 0, tiling = 0.5, other = #GROUPS + 1}

	for i, entry in ipairs(GROUPS) do
		order[entry[1]] = i
	end

	for i, field in ipairs(fields) do
		field.index = i
	end

	table.sort(fields, function(a, b)
		if order[a.group] ~= order[b.group] then
			return order[a.group] < order[b.group]
		end

		return a.index < b.index
	end)

	return fields
end

-- what a material has for a field, the plain value without a material
function config_rows.GetBaseValue(base, field)
	if not base then
		if field.type == "color" and type(field.plain) == "table" then
			return Color(unpack(field.plain))
		end

		if field.type == "vec2" and type(field.plain) == "table" then
			return Vec2(unpack(field.plain))
		end

		if type(field.plain) == "cdata" and field.plain.Copy then
			return field.plain:Copy()
		end

		return field.plain
	end

	local value = base["Get" .. field.property](base)

	if field.texture then
		return value and value.config and value.config.path or ""
	end

	if type(value) == "cdata" and value.Copy then return value:Copy() end

	return value
end

local function get_value(config, base, field)
	local value = config and config[field.key]

	if value == nil then return config_rows.GetBaseValue(base, field) end

	return value
end

-- the fields by the property they are on a material, which is how one names the one it needs
local function by_property()
	local out = {}

	for _, field in ipairs(config_rows.GetFields()) do
		out[field.property] = field
	end

	return out
end

-- whether what a field needs is set, with the changes there are
local function is_shown(field, config, base, lookup)
	local requires = field.requires

	if not requires then return true end

	if type(requires) == "string" then requires = {requires} end

	for _, name in ipairs(requires) do
		local needed = lookup[name]

		if needed then
			if not is_active(get_value(config, base, needed)) then return false end
		elseif name:starts_with("Skin") and not (base and base["Get" .. name](base)) then
			-- only a head has those, and no row for them
			return false
		end
	end

	return true
end

-- which rows there are, as a text: it is another one when a row comes or goes
local function get_shape(config, base)
	local lookup = by_property()
	local shown = {}

	for _, field in ipairs(config_rows.GetFields()) do
		if field.requires and is_shown(field, config, base, lookup) then
			shown[#shown + 1] = field.key
		end
	end

	return table.concat(shown, ",")
end

-- how many changes a config has
function config_rows.CountChanges(config)
	local count = 0

	for _ in pairs(config or {}) do
		count = count + 1
	end

	return count
end

-- the changes that a target has in property, of the material with the name if it is one of several
function config_rows.GetConfig(target, property, name)
	local config = target[property]

	if name then return config and config[name] end

	return config
end

-- the rows for the config a target has in property (its getter and setter are by that name), over the
-- material get_base(target) gives, nil for a plain one. What that material has is a row's default, which is
-- what marks a changed row and what it is set back to. A group is closed unless it is the basics or has a change.
-- With a name the property has the configs of several materials, by their names
function config_rows.Build(target, property, get_base, name)
	local function get_config(target)
		return config_rows.GetConfig(target, property, name)
	end

	local out = {}
	local base = get_base(target, name)
	local config = get_config(target)
	local lookup = by_property()
	local changed_groups = {}

	for _, field in ipairs(config_rows.GetFields()) do
		if config and config[field.key] ~= nil then
			changed_groups[field.group] = true
		end
	end

	for _, field in ipairs(config_rows.GetFields()) do
		if is_shown(field, config, base, lookup) then
			out[#out + 1] = {
				var_name = field.text or field.key,
				key = property .. "." .. (name and name .. "." or "") .. field.key,
				field = field.key,
				category = field.group,
				category_collapsed = field.group ~= config_rows.BasicGroup and not changed_groups[field.group],
				type = field.type,
				asset = field.asset,
				enums = field.enums,
				min = field.min,
				max = field.max,
				slider = field.slider,
				default = config_rows.GetBaseValue(base, field),
				get = function(target)
					return get_value(get_config(target), get_base(target, name), field)
				end,
				set = function(target, value)
					local base = get_base(target, name)
					local before = get_shape(get_config(target), base)
					local changed = {}

					for k, v in pairs(get_config(target) or {}) do
						changed[k] = v
					end

					if equal(value, config_rows.GetBaseValue(base, field)) then
						changed[field.key] = nil
					else
						changed[field.key] = value
					end

					changed = next(changed) and changed or nil

					if name then
						local all = {}

						for k, v in pairs(target[property] or {}) do
							all[k] = v
						end

						all[name] = changed
						changed = next(all) and all or nil
					end

					target["Set" .. property](target, changed)

					-- a row that needed this one comes or goes
					if get_shape(get_config(target), base) ~= before then
						objects.NotifyPropertyListeners(target, {var_name = "DynamicProperties"})
					end
				end,
			}
		end
	end

	return out
end

-- the one row a material has where its owner's properties are listed: what it is, and a button that asks for
-- its rows to be shown (the EditMaterial event, with the target, the property and the name of the material if it is one of several)
function config_rows.BuildSummary(target, property, path, material_name)
	local name = path ~= "" and path:match("([^/]+)%.[^/.]+$") or path

	if name == "" then name = "plain" end

	local changes = config_rows.CountChanges(config_rows.GetConfig(target, property, material_name))
	return {
		type = "action",
		var_name = material_name and
			(
				material_name:match("([^/]+)$") or
				material_name
			)
			or
			"Material",
		category = material_name and "materials" or nil,
		key = property .. "." .. (material_name or "") .. ".edit",
		button_text = (
				material_name and
				"edit" or
				name
			) .. (
				changes > 0 and
				" · " .. changes .. " changed" or
				""
			),
		action = function(target)
			import("goluwa/event.lua").Call("EditMaterial", target, property, material_name)
		end,
	}
end

-- a row for each of the materials of a model, which is what MaterialConfigs of a target changes
function config_rows.AddParts(out, target, visual)
	for _, name in ipairs(visual:GetMaterialNames()) do
		out[#out + 1] = config_rows.BuildSummary(target, "MaterialConfigs", "", name)
	end
end

return config_rows
