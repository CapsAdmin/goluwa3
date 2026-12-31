local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
local families = import("goluwa/render3d/material/families.lua")
local looks = import("lua/gnm/looks.lua")
-- the teeth, the gums and the tongue of a person, without a texture. u says which of them a place is, as mouth_kinds of
-- models/gnm/source/gnm_face.py in goluwa-assets, and v how far behind the front teeth it is, in millimeters
local mouth = {}
local SOURCE = [[
void SP_MAIN(float2 uv, inout SurfaceProgramResult r) {
	// little light gets in behind the lips, and less the further back it is
	float back = smoothstep(4.0, 34.0, uv.y);

	if (uv.x < 0.5) {
		r.albedo = lerp(float3(0.72, 0.67, 0.58), float3(0.62, 0.53, 0.41), back);
		r.roughness = 0.3;
		r.occlusion = lerp(0.8, 0.22, back);
	} else if (uv.x < 1.5) {
		r.albedo = lerp(float3(0.5, 0.23, 0.2), float3(0.34, 0.12, 0.11), back);
		r.roughness = 0.35;
		r.occlusion = lerp(0.6, 0.18, back);
	} else {
		r.albedo = float3(0.46, 0.19, 0.17);
		r.roughness = 0.42;
		r.occlusion = lerp(0.8, 0.25, back);
	}
}
]]
local PROGRAM

mouth.Kind = "mouth"

local function get_color(data)
	-- teeth get yellow with the years
	return Color(1 - data.age * 0.1, 1 - data.age * 0.2, 1 - data.age * 0.32, 1)
end

-- data is from GetData
function mouth.Update(material, data)
	material:SetColorMultiplier(get_color(data))
end

function mouth.New(data)
	local material = Material.New{
		RoughnessMultiplier = 1,
		MetallicMultiplier = 0,
		SpecularMultiplier = 0.7,
		Subsurface = families.SKIN.Subsurface,
		SubsurfaceRadius = families.SKIN.SubsurfaceRadius,
		SubsurfaceColor = Color(0.9, 0.7, 0.5, 1),
		ColorMultiplier = get_color(data),
	}
	material:SetName("body/mouth")

	if RENDER_3D then
		PROGRAM = PROGRAM or
			import("goluwa/render3d/material/surface_programs.lua").Register("gnm mouth", SOURCE, "gnm mouth", true)
		material:SetSurfaceProgram(PROGRAM)
	end

	return material
end

-- in steps, so that people share it
function mouth.GetData(build)
	return {age = math.round(math.clamp(looks.Get(build, "age"), 0, 1) * 8) / 8}
end

return mouth
