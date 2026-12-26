-- the scripts of a pac3 part: one small script per thing a part does over time (scripts/), each a script
-- component of its own on the part's node ("script:pac_events", ...), so a node has only the ones it needs.
-- The converter gathers what a part needs in one table and Assemble makes the scripts of it
local pac_scripts = {}
-- the source of a script component that Assemble is still to split
pac_scripts.Pending = "pac3 part"
local SOURCES = {}

local function source(name)
	SOURCES[name] = SOURCES[name] or import("lua/pac3/scripts/" .. name .. ".lua")
	return SOURCES[name]
end

-- which script runs a proxy of a kind
local PROXY_SCRIPT = {
	angles = "transform_proxy",
	position = "transform_proxy",
	angle_offset = "transform_proxy",
	position_offset = "transform_proxy",
	pitch = "sound_proxy",
	volume = "sound_proxy",
	anim_offset = "animation",
}

-- components: those of a record. Its script with the Pending source and the gathered Values {Events, Bones,
-- Animate, AnimRate, ..., Proxies, ScaleNode, ScaleObj, ScaleBase, TintBase, SpriteBase, SoundLimits} becomes
-- the scripts those need
function pac_scripts.Assemble(components)
	local pending = components.script

	if not pending or pending.Source ~= pac_scripts.Pending then return end

	components.script = nil
	local values = pending.Values or {}
	local proxies = {}

	for _, proxy in ipairs(values.Proxies or {}) do
		local name = PROXY_SCRIPT[proxy.Kind] or
			(
				values.SpriteBase and
				"sprite_proxy" or
				"model_proxy"
			)
		proxies[name] = proxies[name] or {}
		list.insert(proxies[name], proxy)
	end

	local function add(name, script_values)
		components["script:pac_" .. name] = {Source = source(name), Values = script_values}
	end

	if values.Events then add("events", {Events = values.Events}) end

	if values.Bones then add("bones", {Bones = values.Bones}) end

	if values.Animate then
		add(
			"animation",
			{
				Rate = values.AnimRate,
				Offset = values.AnimOffset,
				Min = values.AnimMin,
				Max = values.AnimMax,
				PingPong = values.AnimPingPong,
				Loop = values.AnimLoop,
				Invert = values.AnimInvert,
				Proxies = proxies.animation,
			}
		)
	end

	if proxies.transform_proxy then
		add("transform_proxy", {Proxies = proxies.transform_proxy})
	end

	if proxies.sound_proxy and values.SoundLimits then
		add("sound_proxy", {Proxies = proxies.sound_proxy, Limits = values.SoundLimits})
	end

	if proxies.sprite_proxy then
		add("sprite_proxy", {Proxies = proxies.sprite_proxy, Base = values.SpriteBase})
	end

	if proxies.model_proxy and (values.ScaleNode or values.TintBase) then
		add(
			"model_proxy",
			{
				Proxies = proxies.model_proxy,
				ScaleNode = values.ScaleNode,
				ScaleObj = values.ScaleObj,
				ScaleBase = values.ScaleBase,
				TintBase = values.TintBase,
			}
		)
	end
end

return pac_scripts
