local fs = import("goluwa/filesystem/fs.lua")
local crypto = import("goluwa/crypto.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Texture = import("goluwa/render/texture.lua")
local texture_compress = import("goluwa/render/texture_compress.lua")
local Color = import("goluwa/structs/color.lua")
local surface_programs = import("goluwa/render3d/material/surface_programs.lua")
local material_graph = import("lua/unreal_loader/material_graph.lua")
local unreal_texture = import("lua/unreal_loader/texture.lua")
local unreal_material = {}
unreal_material.CacheDirectory = "storage/cache/unreal_materials/"
unreal_material.MAX_SIZE = 2048
unreal_material.CACHE_VERSION = 3
local ENCODINGS = {
	albedo = {format = "bc7", kind = "srgb", srgb = true},
	normal = {format = "bc5", kind = "normal"},
	metallic_roughness = {format = "bc7", kind = "linear"},
	emissive = {format = "bc7", kind = "srgb", srgb = true},
}
local DECODE = {
	srgb = "return float4(to_linear(t.rgb), t.a);",
	linear = "return t;",
	normal = "float2 xy = t.xy * 2.0 - 1.0; return float4(xy, sqrt(max(1.0 - dot(xy, xy), 0.0)), 1.0);",
}

local function parameter_name(value)
	return value.ParameterName or
		(
			type(value.ParameterInfo) == "table" and
			value.ParameterInfo.Name
		)
end

local function enum_value(value)
	return value and tostring(value):match("::(.+)$") or value
end

local read_static_parameters

do
	local function store(parameters, switches, masks)
		for _, value in ipairs(switches or {}) do
			local name = parameter_name(value)

			if name and value.bOverride ~= false and parameters.switches[name] == nil then
				parameters.switches[name] = value.Value == true
			end
		end

		for _, value in ipairs(masks or {}) do
			local name = parameter_name(value)

			if name and value.bOverride ~= false and parameters.masks[name] == nil then
				parameters.masks[name] = {value.R == true, value.G == true, value.B == true, value.A == true}
			end
		end
	end

	-- before static parameters were properties, an instance with a static permutation serialized them after its
	-- properties: switches (name, value, override, guid) then component masks (name, r, g, b, a, override, guid)
	local function read_legacy(pkg, export)
		local buf, stop = pkg:GetExportReader(export)

		local function read_bool()
			local v = buf:ReadU32()
			assert(v <= 1, "not a static parameter set")
			return v == 1
		end

		local switches, masks = {}, {}

		for i = 1, buf:ReadI32() do
			switches[i] = {ParameterName = pkg:ReadName(buf), Value = read_bool(), bOverride = read_bool()}
			buf:Advance(16)
		end

		for i = 1, buf:ReadI32() do
			masks[i] = {
				ParameterName = pkg:ReadName(buf),
				R = read_bool(),
				G = read_bool(),
				B = read_bool(),
				A = read_bool(),
				bOverride = read_bool(),
			}
			buf:Advance(16)
		end

		assert(buf:GetPosition() <= stop, "static parameter set past the export")
		return switches, masks
	end

	function read_static_parameters(pkg, export, props, parameters)
		local set = props.StaticParameters

		if type(set) == "table" then
			store(parameters, set.StaticSwitchParameters, set.StaticComponentMaskParameters)
		elseif props.bHasStaticPermutationResource then
			local ok, switches, masks = pcall(read_legacy, pkg, export)

			if ok then store(parameters, switches, masks) end
		end
	end
end

local function collect(project, pkg, export, parameters, overrides)
	for _ = 1, 16 do
		local props = pkg:ReadExport(export)

		if export.class_name == "Material" then return pkg, export, props end

		read_static_parameters(pkg, export, props, parameters)

		for _, value in ipairs(props.TextureParameterValues or {}) do
			local name = parameter_name(value)

			if
				name and
				parameters.textures[name] == nil and
				value.ParameterValue and
				value.ParameterValue ~= 0
			then
				parameters.textures[name] = {pkg = pkg, ref = value.ParameterValue}
			end
		end

		for _, value in ipairs(props.ScalarParameterValues or {}) do
			local name = parameter_name(value)

			if name and parameters.scalars[name] == nil then
				parameters.scalars[name] = value.ParameterValue
			end
		end

		for _, value in ipairs(props.VectorParameterValues or {}) do
			local name = parameter_name(value)

			if name and parameters.vectors[name] == nil then
				parameters.vectors[name] = value.ParameterValue
			end
		end

		local base = props.BasePropertyOverrides

		if type(base) == "table" then
			for _, key in ipairs{"BlendMode", "TwoSided", "OpacityMaskClipValue", "ShadingModel"} do
				if base["bOverride_" .. key] and overrides[key] == nil then
					overrides[key] = base[key]
				end
			end
		end

		if not props.Parent or props.Parent == 0 then return nil end

		pkg, export = project:ResolveObject(pkg, props.Parent)

		if not export then return nil end
	end
end

local function new_context(project, parameters)
	return material_graph.NewContext{
		parameters = parameters,
		resolve_object = function(pkg, ref)
			return project:ResolveObject(pkg, ref)
		end,
		resolve_texture = function(texture)
			local texture_pkg, texture_export = project:ResolveObject(texture.pkg, texture.ref)

			if not texture_export then return nil end

			return unreal_texture.Describe(texture_pkg, texture_export)
		end,
	}
end

-- a bake has no surface: it is white, at the origin, facing the camera, at time zero
local BAKE_PIXEL_INPUTS = [[
#define UE_VERTEX_COLOR float4(1.0)
#define UE_WORLD_POSITION float4(0.0)
#define UE_CAMERA_VECTOR float4(0.0, 0.0, 1.0, 0.0)
#define UE_VERTEX_NORMAL float4(0.0, 0.0, 1.0, 0.0)
#define UE_TIME 0.0
#define UE_TANGENT_TO_WORLD(v) (v)
#define UE_WORLD_TO_TANGENT(v) (v)
]]

local function bake_shader(program, params, final)
	local out = {
		"static int2 out_size;\nstatic float2 ue_uv0;\n#define UE_UV(k) float4(ue_uv0, 0.0, 0.0)\n" .. BAKE_PIXEL_INPUTS,
	}

	if params[1] then
		local values = {}

		for i, v in ipairs(params) do
			values[i] = string.format("float4(%.9g, %.9g, %.9g, %.9g)", v[1], v[2], v[3], v[4])
		end

		out[#out + 1] = "const float4 ue_params[" .. #params .. "] = float4[](" .. table.concat(values, ", ") .. ");\n#define UE_PARAM(i) ue_params[i]\n"
	end

	for i, kind in ipairs(program.kinds) do
		out[#out + 1] = string.format(
			[[
float4 ue_sample_%d(float2 uv, float log_scale) {
	float lod = max(0.0, log2(float(max(source_size(%d).x, source_size(%d).y)) / float(max(out_size.x, out_size.y))) + log_scale);
	float4 t = (source_%d).SampleLevel(uv, lod);
	%s
}
]],
			i - 1,
			i - 1,
			i - 1,
			i - 1,
			DECODE[kind]
		)
	end

	out[#out + 1] = "float4 edit(int2 position, int2 size, float4 texel) {\n\tout_size = size;\n\tue_uv0 = (float2(position) + 0.5) / float2(size);\n"
	out[#out + 1] = program.body
	out[#out + 1] = "\n\treturn " .. final .. ";\n}\n"
	return table.concat(out)
end

local function output_size(desc)
	local width, height = 16, 16

	for _, sample in ipairs(desc.samples) do
		local source = desc.sources[sample.index + 1]
		local scale = math.min(sample.scale, 1)
		width = math.max(width, source.width * scale)
		height = math.max(height, source.height * scale)
	end

	local function pow2(x)
		return math.min(2 ^ math.ceil(math.log(x) / math.log(2) - 0.01), unreal_material.MAX_SIZE)
	end

	return pow2(width), pow2(height)
end

local function make_output(desc, name, final)
	local width, height = output_size(desc)
	local shader = bake_shader(desc.program, desc.params, final)
	local ids = {}

	for i, source in ipairs(desc.sources) do
		ids[i] = source.id
	end

	local encoding = ENCODINGS[name]
	local key = unreal_material.CACHE_VERSION .. shader .. table.concat(ids, "|") .. width .. "x" .. height .. encoding.format .. encoding.kind
	local file_name = desc.name:gsub("[^%w]+", "_"):sub(-60)
	desc.outputs[name] = {
		name = name,
		shader = shader,
		sources = desc.sources,
		width = width,
		height = height,
		encoding = encoding,
		file = unreal_material.CacheDirectory .. file_name .. "_" .. name .. "_" .. crypto.CRC32(key) .. ".dds",
	}
end

local function const_color(v)
	return Color(v.const[1], v.const[2], v.const[3], 1)
end

-- compiles the material's graph into one program: shared glsl for every output, its texture slots and its params
function unreal_material.Describe(project, pkg, export)
	local parameters = {textures = {}, scalars = {}, vectors = {}, switches = {}, masks = {}}
	local overrides = {}
	local material_pkg, material_export, material_props = collect(project, pkg, export, parameters, overrides)

	if not material_export then return nil end

	local inputs = material_props

	if
		type(material_props.EditorOnlyData) == "number" and
		material_props.EditorOnlyData > 0
	then
		inputs = material_pkg:ReadExport(material_pkg.exports[material_props.EditorOnlyData])
	end

	local desc = {name = export.object_name, outputs = {}, unknown = {}}
	local blend_mode = enum_value(overrides.BlendMode or material_props.BlendMode) or "BLEND_Opaque"
	desc.blend_mode = blend_mode
	desc.two_sided = overrides.TwoSided

	if desc.two_sided == nil then desc.two_sided = material_props.TwoSided end

	desc.unlit = enum_value(overrides.ShadingModel or material_props.ShadingModel) == "MSM_Unlit"
	desc.alpha_cutoff = overrides.OpacityMaskClipValue or material_props.OpacityMaskClipValue or 0.3333
	local scope = {pkg = material_pkg, id = ""}
	local ctx = new_context(project, parameters)

	local function compile(input_name, fallback)
		return material_graph.CompileInput(ctx, scope, inputs[input_name], fallback)
	end

	local base = compile("BaseColor", material_graph.ScalarLiteral(ctx, 0))
	local opacity = material_graph.ScalarLiteral(ctx, 1)

	if blend_mode == "BLEND_Masked" then
		opacity = compile("OpacityMask", material_graph.ScalarLiteral(ctx, 1))
	elseif blend_mode == "BLEND_Translucent" then
		opacity = compile("Opacity", material_graph.ScalarLiteral(ctx, 1))
	end

	local normal = material_graph.InputConnected(inputs.Normal) and compile("Normal")
	local normal_code = normal and
		(
			normal.n < 3 and
			string.format(
				"float3(%s.xy, sqrt(max(1.0 - dot(%s.xy, %s.xy), 0.0)))",
				normal.code,
				normal.code,
				normal.code
			) or
			normal.code .. ".xyz"
		)
	local roughness = compile("Roughness", material_graph.ScalarLiteral(ctx, 0.5))
	local metallic = compile("Metallic", material_graph.ScalarLiteral(ctx, 0))
	local emissive = material_graph.InputConnected(inputs.EmissiveColor) and compile("EmissiveColor")
	local kinds = {}

	for i, source in ipairs(ctx.sources) do
		kinds[i] = source.kind
	end

	desc.unknown = ctx.unknown
	desc.missing_functions = ctx.missing_functions
	desc.sources = ctx.sources
	desc.samples = ctx.samples
	desc.params = ctx.params
	desc.program = {
		body = table.concat(ctx.lines, "\n"),
		kinds = kinds,
		base_color = base.code,
		opacity = opacity.code,
		normal = normal_code,
		roughness = roughness.code,
		metallic = metallic.code,
		emissive = emissive and emissive.code,
	}

	if base.const and opacity.const then
		desc.base_color = const_color(base)
	else
		make_output(
			desc,
			"albedo",
			string.format(
				"float4(from_linear(clamp(%s.xyz, 0.0, 1.0)), clamp(%s.x, 0.0, 1.0))",
				base.code,
				opacity.code
			)
		)
	end

	if normal and not normal.const then
		make_output(
			desc,
			"normal",
			string.format(
				"float4(normalize(%s + float3(0.0, 0.0, 1e-6)).xy * 0.5 + 0.5, 0.0, 1.0)",
				normal_code
			)
		)
	end

	if roughness.const and metallic.const then
		desc.roughness = roughness.const[1]
		desc.metallic = metallic.const[1]
	else
		make_output(
			desc,
			"metallic_roughness",
			string.format(
				"float4(1.0, clamp(%s.x, 0.0, 1.0), clamp(%s.x, 0.0, 1.0), 1.0)",
				roughness.code,
				metallic.code
			)
		)
	end

	if emissive then
		if emissive.const then
			if emissive.const[1] + emissive.const[2] + emissive.const[3] > 0 then
				desc.emissive = const_color(emissive)
			end
		else
			local peak = emissive.peak or {1, 1, 1}
			local scale = math.max(peak[1], peak[2], peak[3])

			if scale > 0 then
				desc.emissive_scale = scale
				make_output(
					desc,
					"emissive",
					string.format("float4(from_linear(clamp(%s.xyz / %.9g, 0.0, 1.0)), 1.0)", emissive.code, scale)
				)
			end
		end
	end

	return desc
end

function unreal_material.NeedsBake(desc)
	for _, output in pairs(desc.outputs) do
		if not fs.exists(output.file) then return true end
	end

	for _, source in ipairs(desc.sources) do
		if unreal_texture.NeedsCompress(source) then return true end
	end

	return false
end

function unreal_material.Prefetch(desc)
	for _, source in ipairs(desc.sources) do
		if unreal_texture.NeedsCompress(source) and not unreal_texture.Prefetch(source) then
			return false
		end
	end

	for _, output in pairs(desc.outputs) do
		if not fs.exists(output.file) then
			for _, source in ipairs(output.sources) do
				if not unreal_texture.Prefetch(source) then return false end
			end
		end
	end

	return true
end

function unreal_material.Bake(desc)
	for _, source in ipairs(desc.sources) do
		unreal_texture.GetRuntimeTexture(source)
	end

	for _, output in pairs(desc.outputs) do
		if not fs.exists(output.file) then
			local sources = {}

			for i, source in ipairs(output.sources) do
				sources[i] = {texture = unreal_texture.GetSourceTexture(source)}
			end

			if not sources[1] then sources[1] = {texture = Texture.GetWhite()} end

			local dds = texture_compress.Recompress{
				sources = sources,
				edit = output.shader,
				width = output.width,
				height = output.height,
				format = output.encoding.format,
				kind = output.encoding.kind,
				wrap = true,
			}
			assert(fs.create_directory_recursive(unreal_material.CacheDirectory))
			assert(fs.write_file(output.file, dds))
		end
	end
end

local function load_output(desc, name)
	local output = desc.outputs[name]

	if not output then return nil end

	return Texture.New{path = output.file, srgb = output.encoding.srgb or false, stream = true}
end

do
	local DECODE = {
		srgb = "return t;",
		linear = "return t;",
		normal = "float2 xy = t.xy * 2.0 - 1.0; return float4(xy, sqrt(max(1.0 - dot(xy, xy), 0.0)), 1.0);",
	}

	-- the program as a surface program: params from its buffer, textures bindless, every uv set live
	function unreal_material.GetRuntimeSource(desc)
		local program = desc.program
		local out = {}

		for i, kind in ipairs(program.kinds) do
			out[#out + 1] = string.format(
				"float4 sp_local_sample_%d(float2 uv, float log_scale) {\n\tfloat4 t = sample_texture(TEXTURE(sp_texture(%d)), uv);\n\t%s\n}\n",
				i - 1,
				i - 1,
				DECODE[kind]
			)
		end

		-- unreal space is (-z, x, y) of the engine's, in centimeters
		out[#out + 1] = [[
#define UE_VERTEX_COLOR in_vertex_color
#define UE_WORLD_POSITION float4(float3(-in_position.z, in_position.x, in_position.y) * 100.0, 0.0)
#define UE_CAMERA_VECTOR float4(sp_to_unreal(normalize(gbuffer_data.camera_position - in_position)), 0.0)
#define UE_VERTEX_NORMAL float4(sp_to_unreal(normalize(in_normal)), 0.0)
#define UE_TIME gbuffer_data.time
#define UE_TANGENT_TO_WORLD(v) float4(sp_to_unreal(mul((v).xyz, sp_tbn())), 0.0)
#define UE_WORLD_TO_TANGENT(v) float4(mul(sp_tbn(), sp_from_unreal((v).xyz)), 0.0)
float3 sp_to_unreal(float3 v) {
	return float3(-v.z, v.x, v.y);
}
float3 sp_from_unreal(float3 v) {
	return float3(v.y, v.z, -v.x);
}
float3x3 sp_tbn() {
	float3 normal = normalize(in_normal);
	float3 tangent = normalize(in_tangent.xyz);
	return float3x3(tangent, cross(normal, tangent) * sign(in_tangent.w), normal);
}
]]
		local body = program.body:gsub("ue_sample_", "sp_local_sample_")
		out[#out + 1] = "void SP_MAIN(float2 uv, inout SurfaceProgramResult r) {\n" .. body .. "\n"
		out[#out + 1] = "\tr.albedo = clamp(" .. program.base_color .. ".xyz, 0.0, 1.0);\n"
		out[#out + 1] = "\tr.alpha = clamp(" .. program.opacity .. ".x, 0.0, 1.0);\n"

		if program.normal then
			out[#out + 1] = "\tr.normal = normalize(" .. program.normal .. " + float3(0.0, 0.0, 1e-6));\n"
		end

		out[#out + 1] = "\tr.roughness = " .. program.roughness .. ".x;\n"
		out[#out + 1] = "\tr.metallic = " .. program.metallic .. ".x;\n"

		if program.emissive then
			out[#out + 1] = "\tr.emissive = " .. program.emissive .. ".xyz;\n"
		end

		out[#out + 1] = "}\n"
		local source = table.concat(out)
		source = source:gsub("UE_PARAM%((%d+)%)", "sp_param(%1)")
		source = source:gsub("UE_UV%((%d)%)", "float4(sp_uv(uv, %1), 0.0, 0.0)")
		return source
	end
end

function unreal_material.Build(desc)
	local material = Material.New{Name = desc.name}
	local albedo = load_output(desc, "albedo")

	if albedo then
		material:SetAlbedoTexture(albedo)
	else
		material:SetColorMultiplier(desc.base_color or Color(0.5, 0.5, 0.5, 1))
	end

	local normal = load_output(desc, "normal")

	if normal then material:SetNormalTexture(normal) end

	local metallic_roughness = load_output(desc, "metallic_roughness")

	if metallic_roughness then
		material:SetMetallicRoughnessTexture(metallic_roughness)
	else
		material:SetRoughnessMultiplier(math.clamp(desc.roughness or 0.5, 0, 1))
		material:SetMetallicMultiplier(math.clamp(desc.metallic or 0, 0, 1))
	end

	local emissive = load_output(desc, "emissive")

	if emissive then
		material:SetEmissiveTexture(emissive)
		material:SetEmissiveTextureIsColor(true)
		material:SetEmissiveMultiplier(Color(desc.emissive_scale, desc.emissive_scale, desc.emissive_scale, 1))
	elseif desc.emissive then
		material:SetEmissiveMultiplier(desc.emissive)
	end

	if desc.blend_mode == "BLEND_Masked" then
		material:SetAlphaMode("MASK")
		material:SetAlphaCutoff(desc.alpha_cutoff)
	elseif desc.blend_mode == "BLEND_Translucent" then
		material:SetAlphaMode("BLEND")
	elseif desc.blend_mode == "BLEND_Additive" then
		material:SetAdditive(true)
	end

	if desc.two_sided then material:SetDoubleSided(true) end

	if desc.sources[1] or desc.outputs.albedo or desc.outputs.metallic_roughness then
		local source = unreal_material.GetRuntimeSource(desc)
		material:SetSurfaceProgram(surface_programs.Register(crypto.CRC32(source), source, desc.name))
		local buffer, low, high = surface_programs.CreateParams(desc.params)
		material.surface_program_params = buffer
		material:SetSurfaceProgramParamsLow(low)
		material:SetSurfaceProgramParamsHigh(high)

		for i, texture_source in ipairs(desc.sources) do
			material["SetSurfaceProgramTexture" .. (i - 1)](material, unreal_texture.GetRuntimeTexture(texture_source))
		end
	end

	if desc.unlit then material:SetUnlit(true) end

	return material
end

return unreal_material
