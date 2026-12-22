local event = import("goluwa/event.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Rect = import("goluwa/structs/rect.lua")
local base = import("goluwa/render2d/ui/themes/base.lua")
local jrpg = import("goluwa/render2d/ui/themes/jrpg.lua")
local playful = import("goluwa/render2d/ui/themes/playful.lua")
local retro = import("goluwa/render2d/ui/themes/retro.lua")
local derma = import("goluwa/render2d/ui/themes/derma.lua")
local derma_dark = import("goluwa/render2d/ui/themes/derma_dark.lua")
local zsnes = import("goluwa/render2d/ui/themes/zsnes.lua")
local theme = {}
local DEFAULT_PRESET_NAME = jrpg.Name
theme.themes = {base, jrpg, playful, retro, derma, derma_dark, zsnes}

local function find_theme_class(name)
	if name == nil then return jrpg end

	for _, theme_class in ipairs(theme.themes) do
		if theme_class.Name == name then return theme_class end
	end

	return base
end

local cache = {}

-- one shared object per theme name, for trees drawn in a theme other than the active one
function theme.Get(name)
	local object = cache[name]

	if not object then
		object = find_theme_class(name):CreateObject()
		object:Initialize()
		cache[name] = object
	end

	return object
end

-- a panel tree whose root has a tree_theme (a ui_surface with a Theme) resolves, animates and draws in it
function theme.For(entity)
	return entity:GetRoot().tree_theme or rawget(theme, "active")
end

do
	local stack = {}

	-- draws in another theme; theme.active is what drawing code reads
	function theme.Push(object)
		stack[#stack + 1] = rawget(theme, "active")
		theme.active = object
	end

	function theme.Pop()
		theme.active = table.remove(stack)
	end
end

local function add_listeners()
	event.AddListener("OnEntitySetProperty", "ui_theme", function(obj, key, val, owner)
		return theme.For(owner):OnEntitySetProperty(obj, key, val)
	end)

	event.AddListener("OnEntityStateChanged", "ui_theme", function(entity, key, val)
		return theme.For(entity):OnEntityStateChanged(entity, key, val)
	end)
end

function theme.LoadTheme(name)
	local active = rawget(theme, "active")

	if active and active.Name == name then return end

	if not active then add_listeners() end

	local object = find_theme_class(name):CreateObject()
	object:Initialize()
	theme.active = object
	event.Call("ThemeChanged")
	return object
end

function theme.Dynamic(fn, a, b, c)
	return setmetatable({fn, a, b, c}, base.DynamicMeta)
end

function theme.InputSize(active, width, font_size)
	return Vec2(width, active:GetInputHeight(font_size or "M"))
end

function theme.ButtonPadding(active)
	return active:GetButtonPadding()
end

function theme.WindowHeaderPadding(active)
	return active:GetWindowHeaderPadding()
end

function theme.ItemPadding(active)
	local horizontal = active:GetPadding("M")
	local vertical = active:GetPadding("S")
	return Rect(horizontal, vertical, horizontal, vertical)
end

function theme.GetAvailable()
	local out = {}

	for i, theme_class in ipairs(theme.themes) do
		out[i] = theme_class.Name
	end

	return out
end

setmetatable(
	theme,
	{
		__index = function(self, key)
			if key == "active" then return self.LoadTheme(DEFAULT_PRESET_NAME) end
		end,
	}
)
return theme
