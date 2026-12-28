local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
-- radius and height from the middle of the foot, up the outside, over the rim and down the inside, for a height of 1
local FORMS = {
	bottle = {
		{0, 0},
		{0.13, 0},
		{0.145, 0.015},
		{0.145, 0.55},
		{0.135, 0.62},
		{0.1, 0.69},
		{0.06, 0.74},
		{0.045, 0.8},
		{0.043, 0.96},
		{0.052, 0.965},
		{0.052, 1},
		{0.034, 1},
		{0.034, 0.8},
		{0.05, 0.74},
		{0.09, 0.68},
		{0.125, 0.61},
		{0.135, 0.55},
		{0.135, 0.03},
		{0, 0.03},
	},
	vase = {
		{0, 0},
		{0.17, 0},
		{0.18, 0.02},
		{0.26, 0.18},
		{0.3, 0.36},
		{0.27, 0.55},
		{0.17, 0.72},
		{0.11, 0.82},
		{0.12, 0.92},
		{0.18, 1},
		{0.165, 1},
		{0.105, 0.92},
		{0.095, 0.82},
		{0.155, 0.71},
		{0.255, 0.54},
		{0.285, 0.36},
		{0.245, 0.18},
		{0.16, 0.04},
		{0, 0.04},
	},
	bowl = {
		{0, 0},
		{0.4, 0},
		{0.42, 0.08},
		{0.75, 0.3},
		{0.98, 0.65},
		{1.05, 1},
		{1, 1},
		{0.93, 0.66},
		{0.71, 0.34},
		{0.35, 0.13},
		{0, 0.12},
	},
	jar = {
		{0, 0},
		{0.36, 0},
		{0.38, 0.02},
		{0.38, 0.62},
		{0.36, 0.64},
		{0.36, 0.66},
		{0.39, 0.66},
		{0.4, 0.68},
		{0.4, 0.98},
		{0.38, 1},
		{0, 1},
	},
}

-- cuts the corners off, the ends stay
local function smooth(profile)
	local out = {profile[1]}

	for i = 1, #profile - 1 do
		local a, b = profile[i], profile[i + 1]
		out[#out + 1] = {a[1] * 0.75 + b[1] * 0.25, a[2] * 0.75 + b[2] * 0.25}
		out[#out + 1] = {a[1] * 0.25 + b[1] * 0.75, a[2] * 0.25 + b[2] * 0.75}
	end

	out[#out + 1] = profile[#profile]
	return out
end

for _, name in ipairs{"bottle", "vase", "bowl"} do
	FORMS[name] = smooth(smooth(smooth(FORMS[name])))
end

props.AddGenerator(
	"still_life",
	{
		category = "studio",
		keep = 32,
		choices = {
			form = function()
				return {"bottle", "bowl", "jar", "vase"}
			end,
		},
		defaults = {form = "vase", height = 0.3, material = "studio_object"},
		build = function(config)
			local mesh = MeshBuilder.New()
			local profile = {}

			for i, point in ipairs(FORMS[config.form]) do
				profile[i] = {point[1] * config.height, point[2] * config.height}
			end

			mesh:Lathe(profile, 64, 0.3)
			return {
				{
					mesh = mesh:Build{name = "props_still_life", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
