-- a material as something that is edited where it is used: the rows of a table of changes (a material config)
-- over a material that is left as it is. A row shows the change, or what the material has without one, and a
-- row set back to what the material has is no longer a change, so only what was changed is kept
local Color = import("goluwa/structs/color.lua")
local config_rows = {}
-- key: what the change is in the config. property: what it is on a material. plain: what it is without a material
local FIELDS = {
	{
		key = "Color",
		type = "color",
		property = "ColorMultiplier",
		plain = {1, 1, 1, 1},
	},
	{
		key = "AlbedoTexture",
		text = "Texture",
		type = "string",
		asset = "textures",
		texture = true,
		plain = "",
	},
	{
		key = "NormalTexture",
		text = "NormalMap",
		type = "string",
		asset = "textures",
		texture = true,
		plain = "",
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
	{key = "AlphaTest", type = "boolean", property = "AlphaTest", plain = false},
	{key = "Translucent", type = "boolean", property = "Translucent", plain = false},
	{key = "Additive", type = "boolean", property = "Additive", plain = false},
	{key = "DoubleSided", type = "boolean", property = "DoubleSided", plain = false},
	{key = "Unlit", type = "boolean", property = "Unlit", plain = false},
}
config_rows.Fields = FIELDS

local function is_color(value)
	return type(value) == "cdata" and value.r ~= nil
end

local function equal(a, b)
	if is_color(a) and is_color(b) then
		return a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a
	end

	return a == b
end

-- what a material has for a field, the plain value without a material
function config_rows.GetBaseValue(base, field)
	if not base then
		if field.type == "color" then return Color(unpack(field.plain)) end

		return field.plain
	end

	if field.texture then
		local texture = base["Get" .. field.key](base)
		return texture and texture.config and texture.config.path or ""
	end

	local value = base["Get" .. field.property](base)

	if is_color(value) then return value:Copy() end

	return value
end

-- the rows for the config a target has in property (its getter and setter are by that name), over the
-- material get_base(target) gives, nil for a plain one. What that material has is a row's default, which is
-- what marks a changed row and what it is set back to
function config_rows.Build(target, property, get_base)
	local out = {}
	local base = get_base(target)

	for _, field in ipairs(FIELDS) do
		out[#out + 1] = {
			default = config_rows.GetBaseValue(base, field),
			var_name = field.text or field.key,
			key = property .. "." .. field.key,
			category = "material",
			type = field.type,
			asset = field.asset,
			min = field.min,
			max = field.max,
			slider = field.slider,
			get = function(target)
				local config = target[property]
				local value = config and config[field.key]

				if value == nil then
					return config_rows.GetBaseValue(get_base(target), field)
				end

				return value
			end,
			set = function(target, value)
				local changed = {}

				for k, v in pairs(target[property] or {}) do
					changed[k] = v
				end

				if equal(value, config_rows.GetBaseValue(get_base(target), field)) then
					changed[field.key] = nil
				else
					changed[field.key] = value
				end

				target["Set" .. property](target, next(changed) and changed or nil)
			end,
		}
	end

	return out
end

return config_rows
