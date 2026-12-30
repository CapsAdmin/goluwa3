-- The steps of the renderer's own effects. Those with Renderer are steps of the chain with a place in it, run by
-- post/filters/renderer.lua, those with Engine only hold settings. The passes read both with engine.<name>:Get(key)
-- and :IsOn()
local filters = import("goluwa/render3d/post/filters.lua")
local tonemappers = import("goluwa/render3d/post/tonemappers.lua")
local exposure = import("goluwa/render3d/post/exposure.lua")
local lens = import("goluwa/render3d/post/lens.lua")
local renderer = import("goluwa/render3d/post/filters/renderer.lua")
local engine = {}

local function register(def)
	local run = renderer[def.Name]

	if run then
		def.Renderer = true

		for key, value in pairs(run) do
			def[key] = value
		end
	else
		def.Engine = true
	end

	engine[def.Name] = filters.Register(def)
end

-- the settings that are kept by exposure.lua or lens.lua
local function module_params(module, keys)
	local params = {}

	for i, key in ipairs(keys) do
		local info = assert(module.fields[key], key)
		params[i] = {
			key = key:match("%.(.+)$"),
			field = key,
			default = info.default,
			min = info.min,
			max = info.max,
			enums = info.enums,
			integer = info.integer,
			help = info.help,
		}
	end

	return params
end

local function module_access(module)
	return function(self, key)
		return module.Get(self.fields[key])
	end,
	function(self, key, value)
		module.Set(self.fields[key], value)
	end
end

local function register_module(def, module, keys)
	def.Params = module_params(module, keys)
	def.fields = {}

	for _, param in ipairs(def.Params) do
		def.fields[param.key] = param.field

		for key, value in pairs(def.Defaults or {}) do
			if param.key == key then param.default = value end
		end
	end

	def.Get, def.Set = module_access(module)
	register(def)
end

register_module(
	{
		Name = "exposure",
		Label = "Exposure",
		Category = "Camera",
		Help = "how much light the camera takes, metered or set by hand",
		DefaultOn = true,
		Required = true,
	},
	exposure,
	{
		"camera.mode",
		"camera.ev_min",
		"camera.ev_max",
		"camera.middle_grey_lightness",
		"camera.iso",
		"camera.aperture",
		"camera.shutter",
	}
)
register_module(
	{
		Name = "white_balance",
		Label = "White balance",
		Category = "Camera",
		Help = "the light the camera takes for white",
		DefaultOn = true,
		Off = {white_balance = 6500, white_balance_tint = 0},
	},
	exposure,
	{"camera.white_balance", "camera.white_balance_tint"}
)
register{
	Name = "local_adaptation",
	Label = "Local adaptation",
	Category = "Camera",
	Help = "exposes regions for their surroundings before the tonemapper",
	DefaultOn = true,
	Off = {shadows = 0, highlights = 0, detail = 1, white_balance = 0},
	Params = {
		{
			key = "shadows",
			default = 0,
			min = -1,
			max = 1,
			help = "brings regions darker than middle grey up to it",
		},
		{
			key = "highlights",
			default = 0,
			min = -1,
			max = 1,
			help = "brings regions brighter than middle grey down to it",
		},
		{
			key = "detail",
			default = 1,
			min = 0,
			max = 2,
			help = "contrast of detail inside a region, 1 keeps it",
		},
		{
			key = "white_balance",
			default = 0,
			min = 0,
			max = 1,
			help = "share of each region's color cast that is removed",
		},
	},
}
register{
	Name = "bloom",
	Label = "Bloom",
	Category = "Lens",
	Help = "glow around bright light. After the tonemapper it works on the picture, without threshold and floor",
	DefaultOn = true,
	Off = {strength = 0},
	Params = {
		{
			key = "strength",
			default = 1,
			min = 0,
			max = 4,
			help = "scales the share of the light the glare takes",
		},
		{
			key = "threshold",
			default = 1,
			min = 0,
			max = 4,
			help = "only light brighter than this blooms, 1 is display white. off with a lens",
		},
		{
			key = "floor",
			default = 0.3,
			min = 0,
			max = 2,
			help = "glow dimmer than this is cut, so dark areas stay clean. off with a lens",
		},
		{
			key = "radius",
			default = 0,
			min = 0,
			max = 100,
			help = "0 spreads as optics do, above it a glow of about this many pixels of a 1080 line picture",
		},
	},
}
register{
	Name = "motion_blur",
	Label = "Motion blur",
	Category = "Camera",
	Help = "blur along each pixel's motion",
	DefaultOn = true,
	Params = {
		{
			key = "max",
			default = 40,
			min = 4,
			max = 160,
			help = "the longest blur in pixels",
		},
		{key = "trailing", default = true, help = "blur only behind what moves"},
		{
			key = "soften",
			default = 12,
			min = 0,
			max = 48,
			help = "how far in pixels to smear along the motion over the edges where things move differently, which the blur leaves sharp. 0 is off",
		},
		{
			key = "shutter",
			default = 0,
			min = 0,
			max = 0.5,
			help = "0 takes the camera's shutter time, above it blurs over this many seconds of motion instead, to exaggerate the blur",
		},
		{
			key = "camera_turn",
			default = 1,
			min = 0,
			max = 1,
			help = "how much turning the view blurs",
		},
		{
			key = "camera_move",
			default = 1,
			min = 0,
			max = 1,
			help = "how much moving the camera blurs what it passes",
		},
		{
			key = "objects",
			default = 1,
			min = 0,
			max = 1,
			help = "how much what moves by itself blurs. what moves along with the camera stays sharp whatever these are",
		},
	},
}
register{
	Name = "dof",
	Label = "Depth of field",
	Category = "Camera",
	Help = "blur of what is out of focus, by distance",
	Params = {
		{
			key = "max",
			default = 24,
			min = 2,
			max = 96,
			help = "the largest blur radius in pixels",
		},
		{
			key = "distance",
			default = 0,
			min = 0,
			max = 100,
			help = "meters to the focus, 0 focuses on what is in the middle of the screen",
		},
		{
			key = "scale",
			default = 1,
			min = 1,
			max = 500,
			help = "blurs as if the world were a model at 1 to this, which looks small",
		},
		{
			key = "aperture",
			default = 0,
			min = 0,
			max = 22,
			help = "f number the blur is that of, 0 is the one the camera exposes with",
		},
	},
}
register_module(
	{
		Name = "lens",
		Label = "Lens",
		Category = "Lens",
		Help = "a real lens prescription: its vignetting, distortion, color fringes and aperture",
		Off = {design = "none"},
		Defaults = {design = "double_gauss"},
	},
	lens,
	{
		"lens.design",
		"lens.coating",
		"lens.blades",
		"lens.blade_curvature",
		"lens.blade_rotation",
		"lens.sensor",
		"lens.distortion",
		"lens.vignetting",
		"lens.lateral_color",
		"lens.longitudinal_color",
	}
)
register_module(
	{
		Name = "lens_flare",
		Label = "Lens flare",
		Category = "Lens",
		Help = "ghosts of the lens, needs a lens. Its sunstar is the lens shape of star rays",
		Off = {ghosts = false},
	},
	lens,
	{
		"lens.ghosts",
		"lens.ghost_intensity",
		"lens.ray_traced_ghosts",
	}
)
register_module(
	{
		Name = "lens_dirt",
		Label = "Lens dirt",
		Category = "Lens",
		Help = "dust, scratches and smears on the lens and how far off its elements sit, needs a lens",
		Off = {dust = 0, scratches = 0, smear = 0},
	},
	lens,
	{"lens.dust", "lens.scratches", "lens.smear", "lens.tolerance", "lens.seed"}
)
-- the eye, each thing it does on its own
register_module(
	{
		Name = "eye_adaptation",
		Label = "Eye adaptation",
		Category = "Eye",
		Help = "expose like a person's eye in place of the camera: dim scenes stay dim, bright ones look bright",
		OnToggle = function(on)
			exposure.Set("eye.enabled", on)
		end,
	},
	exposure,
	{"eye.adaptation_min", "eye.adaptation_max", "eye.brightness_boost"}
)
register_module(
	{
		Name = "viewer_adaptation",
		Label = "Viewer adaptation",
		Category = "Eye",
		Help = "dims the display in dim scenes, as the viewer's own eye is adapted to the screen",
		Off = {viewer_adaptation = 0},
	},
	exposure,
	{"eye.viewer_adaptation"}
)
register_module(
	{
		Name = "night_vision",
		Label = "Night vision",
		Category = "Eye",
		Help = "rod vision: color drains from what is dim",
		OnToggle = function(on)
			exposure.Set("eye.night_vision", on)
		end,
	},
	exposure,
	{"eye.night_vision_threshold"}
)
register{
	Name = "retina_noise",
	Label = "Retina noise",
	Category = "Eye",
	Help = "the grain of a dark adapted eye",
	Params = {
		{
			key = "amount",
			default = 0.25,
			min = 0,
			max = 8,
			help = "0.25 is subtle, 1 clear grain, 8 heavy",
		},
	},
}
register{
	Name = "chromatic_defocus",
	Label = "Chromatic defocus",
	Category = "Eye",
	Help = "the eye focuses green, so red and blue are soft by the pupil's size",
}
register{
	Name = "eye_glare",
	Label = "Eye glare",
	Category = "Eye",
	Help = "shapes the bloom like the eye's point spread, in place of a lens's. Needs bloom",
	Params = {
		{
			key = "chromatic_halo",
			default = true,
			help = "a colored fringe around white lights",
		},
	},
}
register{
	Name = "star_rays",
	Label = "Star rays",
	Category = "Lens",
	Help = "rays around small bright lights: a star filter, the eye's pupil and lashes, or the aperture of the lens",
	Params = {
		{
			key = "shape",
			default = "points",
			enums = {"points", "eye", "lens"},
			help = "points is a star filter, lens is the fitted lens's sunstar and draws nothing without one",
		},
		{
			key = "amount",
			default = 1,
			min = 0,
			max = 4,
			help = "brightness of the rays, 1 is the eye's or the lens's own",
		},
		{
			key = "points",
			default = 6,
			min = 2,
			max = 16,
			help = "points shape: how many rays",
		},
		{
			key = "length",
			default = 30,
			min = 8,
			max = 80,
			help = "points shape: length in pixels of a 1080 line picture",
		},
		{
			key = "rotation",
			default = 30,
			min = 0,
			max = 180,
			help = "points shape: the angle of the first ray in degrees",
		},
	},
	Presets = {
		cross = {points = 4, rotation = 45},
		["eight point"] = {points = 8, rotation = 22.5},
		eye = {shape = "eye"},
		lens = {shape = "lens"},
	},
}
register_module(
	{
		Name = "afterimage",
		Label = "Afterimage",
		Category = "Eye",
		Help = "bright lights stay on the retina",
	},
	exposure,
	{
		"eye.afterimage_intensity",
		"eye.afterimage_source_seconds",
		"eye.afterimage_time_scale",
		"eye.afterimage_falloff",
		"eye.afterimage_adaptation_ratio",
	}
)
register_module(
	{
		Name = "screen",
		Label = "Screen size",
		Category = "Eye",
		Help = "how large the screen is to the viewer, which glare, starburst and defocus are measured against",
		DefaultOn = true,
		Required = true,
	},
	exposure,
	{"eye.display_fov"}
)
register{
	Name = "tonemap",
	Label = "Tonemap",
	Category = "Grade",
	Help = "how the scene's light becomes a picture",
	DefaultOn = true,
	Required = true,
	Params = {
		{
			key = "curve",
			default = "neutral",
			enums = tonemappers.names,
			help = "neutral keeps the exposed color and rolls the highlights off, the others are looks",
		},
		{
			key = "lut",
			default = "",
			help = "with slog3, logc or cineon: the look up table that reads the camera log as the display transform",
		},
		{
			key = "lut_strength",
			default = 1,
			min = 0,
			max = 1,
			help = "how much of that table is applied",
		},
		{
			key = "lut_space",
			default = "srgb",
			enums = {"srgb", "gamma24", "linear"},
			help = "the encoding that table writes",
		},
	},
}

-- each lens preset on the three steps it is spread over
for _, filter in ipairs{engine.lens, engine.lens_flare, engine.lens_dirt} do
	for name, preset in pairs(lens.presets) do
		local values = {}

		for _, param in ipairs(filter.Params) do
			if preset[param.field] ~= nil then values[param.key] = preset[param.field] end
		end

		if next(values) then filter.Presets[name] = values end
	end
end

return engine
