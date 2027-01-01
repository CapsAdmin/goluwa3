local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local pvars = import("goluwa/cli/pvars.lua")
local surface_features = {}
pvars.StartGroup("Rendering", "Materials", {store = false})
local rich_materials = pvars.Setup2{
	key = "r_rich_materials",
	default = true,
	help = "draw what only some materials have: light in skin, hair, eyes and wax, clearcoat, sheen, second highlights, layers of water or ice, fine detail and folds in cloth. off they are as if their materials had none of it, which takes 16 of the 52 bytes a pixel of the gbuffer has and leaves fewer shaders to compile. read when the engine starts",
}
pvars.EndGroup()
surface_features.default_list = {
	import("goluwa/render3d/material/features/core.lua"),
	import("goluwa/render3d/material/features/specular.lua"),
	import("goluwa/render3d/material/features/occlusion.lua"),
	import("goluwa/render3d/material/features/diffuse_roughness.lua"),
	import("goluwa/render3d/material/features/transmission.lua"),
	import("goluwa/render3d/material/features/subsurface.lua"),
	import("goluwa/render3d/material/features/subsurface_color.lua"),
	import("goluwa/render3d/material/features/clearcoat.lua"),
	import("goluwa/render3d/material/features/secondary_specular.lua"),
	import("goluwa/render3d/material/features/strand.lua"),
	import("goluwa/render3d/material/features/eye.lua"),
	import("goluwa/render3d/material/features/sheen.lua"),
	import("goluwa/render3d/material/features/specular_tint.lua"),
	import("goluwa/render3d/material/features/sky_window.lua"),
	import("goluwa/render3d/material/features/emissive_light.lua"),
	import("goluwa/render3d/material/features/reactive.lua"),
	import("goluwa/render3d/material/features/medium.lua"),
	import("goluwa/render3d/material/features/derived_roughness.lua"),
	import("goluwa/render3d/material/features/micro_detail.lua"),
	import("goluwa/render3d/material/features/skin_detail.lua"),
	import("goluwa/render3d/material/features/wrinkles.lua"),
	import("goluwa/render3d/material/features/displacement.lua"),
	import("goluwa/render3d/material/features/refraction.lua"),
	import("goluwa/render3d/material/features/weather_response.lua"),
	import("goluwa/render3d/material/features/weathering.lua"),
	import("goluwa/render3d/material/features/ground_dust.lua"),
	import("goluwa/render3d/material/features/effect_response.lua"),
	import("goluwa/render3d/material/features/acoustics.lua"),
	import("goluwa/render3d/material/features/surface_type.lua"),
	import("goluwa/render3d/material/features/terrain.lua"),
	import("goluwa/render3d/material/features/detail.lua"),
	import("goluwa/render3d/material/features/decal.lua"),
	import("goluwa/render3d/material/features/decal_receiver.lua"),
	import("goluwa/render3d/material/features/vegetation.lua"),
	import("goluwa/render3d/material/features/scatter.lua"),
}

-- without rich, the features that only some materials have stay at their defaults and out of the gbuffer
function surface_features.New(source_list, rich)
	local self = {}
	local list = {}

	for i, source in ipairs(source_list) do
		list[i] = table.copy(source)
	end

	self.list = list

	if rich == false then
		for _, feature in ipairs(list) do
			if feature.rich then
				feature.plain = true
				feature.material_init = nil

				for _, field in ipairs(feature.fields or {}) do
					field.constant = true
					field.material = nil
				end
			end
		end
	end

	for _, feature in ipairs(list) do
		local generated = {
			surface_members = {},
			surface_default = {},
			material_init = {},
			surface_decode = {},
			gbuffer_write = {},
		}

		for _, field in ipairs(feature.fields or {}) do
			local member = field.member

			if member == nil then member = field.name end

			if member then
				local type = field.kind == "octa" and "float3" or "float"
				table.insert(generated.surface_members, string.format("%s %s;", type, member))

				if field.kind ~= "octa" then
					table.insert(generated.surface_default, string.format("s.%s = %s;", member, field.default))
					table.insert(
						generated.surface_decode,
						string.format("s.%s = gbuffer_%s(uv);", member, field.accessor or field.name)
					)
					table.insert(
						generated.gbuffer_write,
						field.encode and
							string.format("set_%s(gbuffer_encode_%s(s.%s));", field.name, field.name, member) or
							string.format("set_%s(s.%s);", field.name, member)
					)
				end

				if field.material then
					table.insert(generated.material_init, string.format("s.%s = %s;", member, field.material))
				end
			end
		end

		for key, lines in pairs(generated) do
			if #lines > 0 then
				feature[key] = table.concat(lines, "\n") .. "\n" .. (feature[key] or "")
			end
		end
	end

	function self.GetParams()
		local params = {}

		for _, feature in ipairs(list) do
			for _, param in ipairs(feature.params or {}) do
				params[#params + 1] = param
			end
		end

		return params
	end

	function self.GetFields()
		local fields = {}

		for _, feature in ipairs(list) do
			for _, field in ipairs(feature.fields or {}) do
				fields[#fields + 1] = field
			end
		end

		return fields
	end

	local function join(key)
		local out = {}

		for _, feature in ipairs(list) do
			if feature[key] then out[#out + 1] = feature[key] end
		end

		return table.concat(out, "\n")
	end

	local function build_function(signature, key)
		return signature .. " {\n" .. join(key) .. "\n}\n"
	end

	function self.GetGetterGLSL()
		local out = {join("getters")}

		for _, feature in ipairs(list) do
			for _, param in ipairs(feature.params or {}) do
				if param.getter then
					local block = feature.block == "own" and feature.name .. "_model" or "factor_model"
					table.insert(
						out,
						string.format(
							"float %s() {\n\tfloat v = %s.%s;\n\treturn %s;\n}\n",
							param.getter,
							block,
							param.name,
							param.getter_expression or "v"
						)
					)
				end
			end
		end

		return table.concat(out, "\n")
	end

	function self.GetCommonGLSL()
		return glsl_common.GetLuminanceGLSL() .. join("common")
	end

	function self.GetEncodersGLSL()
		return join("encoders")
	end

	function self.GetDecodersGLSL()
		return join("decoders")
	end

	function self.GetDirectPeakGLSL()
		return join("direct_peak")
	end

	function self.GetDirectShadowGLSL()
		return join("direct_shadow")
	end

	function self.GetDirectFloorGLSL()
		return join("direct_floor")
	end

	function self.GetDirectLayerGLSL()
		return join("direct_layer")
	end

	function self.GetDirectGLSL()
		return join("direct")
	end

	function self.GetIndirectGLSL()
		return join("indirect")
	end

	function self.GetReflectionGLSL()
		return join("reflection")
	end

	-- the perceptual roughness of what is seen in the reflection of a pixel, without rain. After GetDecodeGLSL of the layout
	function self.GetReflectionRoughnessGLSL()
		return "float gbuffer_reflection_roughness(int2 gbuffer_pos) {\n\tfloat roughness = sqrt(gbuffer_roughness(gbuffer_pos));\n" .. join("reflection_roughness") .. "\n\treturn roughness;\n}\n"
	end

	function self.GetThinExpressionGLSL()
		local out = {}

		for _, feature in ipairs(list) do
			if feature.thin then out[#out + 1] = "(" .. feature.thin .. ")" end
		end

		return #out > 0 and table.concat(out, " || ") or "false"
	end

	function self.GetGBufferLitFromBehindExpressionGLSL()
		local out = {}

		for _, feature in ipairs(list) do
			if feature.gbuffer_lit_from_behind then
				out[#out + 1] = "(" .. feature.gbuffer_lit_from_behind .. ")"
			end
		end

		return #out > 0 and table.concat(out, " || ") or "false"
	end

	function self.GetLitFromBehindExpressionGLSL()
		local out = {}

		for _, feature in ipairs(list) do
			if feature.lit_from_behind then
				out[#out + 1] = "(" .. feature.lit_from_behind .. ")"
			end
		end

		return #out > 0 and table.concat(out, " || ") or "false"
	end

	-- a feature names the member that is 0 where a surface has nothing of it as its presence, when few surfaces have it and
	-- its code for every light is long. Without any the expression is false
	local function get_presences()
		local out = {}

		for _, feature in ipairs(list) do
			if feature.presence and not feature.plain then
				out[#out + 1] = feature.presence
			end
		end

		return out
	end

	function self.HasRareFeatures()
		return #get_presences() > 0
	end

	function self.GetRareExpressionGLSL()
		local out = get_presences()

		for i, member in ipairs(out) do
			out[i] = "s." .. member .. " > 0.0"
		end

		return #out > 0 and table.concat(out, " || ") or "false"
	end

	-- what the compiler then knows to be 0 takes the code of these features out of a shader
	function self.GetRemoveRareGLSL()
		local out = get_presences()

		for i, member in ipairs(out) do
			out[i] = "s." .. member .. " = 0.0;"
		end

		return table.concat(out, "\n")
	end

	function self.GetIndirectLayerGLSL()
		return join("indirect_layer")
	end

	function self.GetSurfaceGLSL()
		return "\n" .. [[
		#ifndef GOLUWA_SURFACE_STRUCT
		#define GOLUWA_SURFACE_STRUCT
		struct SurfaceWeather {
			float snow;
			float wet;
			float film;
			float film_alpha;
			float rain;
			float porosity;
			float wet_scale;
			float snow_scale;
			float hollow;
		};

		struct Surface {
			float3 F0;
			float NdotV;
			float perceptual_roughness;
			float3 world_pos;
			float3 V;
			float3 N;
			float3 geometric_N;
			float3 vertex_N;
			]] .. join("surface_members") .. [[
		};

		void add_surface_film(inout SurfaceWeather w, float film, float film_alpha) {
			if (film <= w.film) return;

			w.film_alpha = lerp(w.film_alpha, film_alpha, (film - w.film) / film);
			w.film = film;
		}
		#endif
	]] .. "\n"
	end

	function self.GetDefaultFunctionGLSL()
		return build_function("void default_surface_features(inout Surface s)", "surface_default")
	end

	function self.GetInitFunctionGLSL()
		return "void init_surface_features(inout Surface s, float2 uv) {\n" .. join("surface_default") .. "\n" .. join("material_init") .. "\n}\n"
	end

	function self.GetPrepareWeatherFunctionGLSL()
		return build_function(
			"void prepare_surface_weather(in Surface s, out SurfaceWeather w)",
			"weather_input"
		)
	end

	function self.GetWeatherFunctionGLSL()
		return build_function("void weather_surface_features(inout Surface s, SurfaceWeather w)", "weather")
	end

	function self.GetFaceFunctionGLSL()
		return build_function("void face_surface_features(inout Surface s, bool back)", "face")
	end

	function self.GetComposeGLSL()
		return join("compose")
	end

	function self.GetFinishFunctionGLSL()
		return build_function("void finish_surface_features(inout Surface s)", "surface_finish")
	end

	function self.GetWriteFunctionGLSL()
		return "void write_surface_features(Surface s) {\n" .. join("gbuffer_write") .. "\ngbuffer_flush_packed();\n}\n"
	end

	function self.GetDecodeFunctionGLSL()
		return build_function(
			"void decode_surface_features(inout Surface s, float2 uv, int2 size)",
			"surface_decode"
		)
	end

	return self
end

local default = surface_features.New(surface_features.default_list, rich_materials:Get())

for key, value in pairs(default) do
	surface_features[key] = value
end

return surface_features
