local material_graph = {}
material_graph.MAX_SOURCES = 8
local CHANNELS = {"x", "y", "z", "w"}
local SAMPLE_OUTPUTS = {[0] = 3, [1] = "x", [2] = "y", [3] = "z", [4] = "w", [5] = 4}
local ZERO = {0, 0, 0, 0}
local ONE = {1, 1, 1, 1}

local function vec(a, b, c, d)
	return {a, b or a, c or a, d or a}
end

-- every number becomes a param slot, so the generated code only depends on the graph's shape
local function literal(ctx, v, n)
	ctx.params[#ctx.params + 1] = v
	return {
		code = "UE_PARAM(" .. (#ctx.params - 1) .. ")",
		n = n,
		const = v,
		peak = v,
		scale = 1,
	}
end


local function scalar_literal(ctx, x)
	return literal(ctx, vec(x), 1)
end

local function color_literal(ctx, c, n)
	if type(c) ~= "table" then return scalar_literal(ctx, c or 0) end

	return literal(ctx, {c.r or c.x or 0, c.g or c.y or 0, c.b or c.z or 0, c.a or c.w or 1}, n or 3)
end

local function emit(ctx, code, n, const, peak, scale)
	if const then return literal(ctx, const, n) end

	ctx.temp_count = ctx.temp_count + 1
	local name = "t" .. ctx.temp_count
	ctx.lines[#ctx.lines + 1] = string.format("\tfloat4 %s = %s;", name, code)
	return {code = name, n = n, peak = peak or ONE, scale = scale or 1}
end

local function map4(f, ...)
	local args = {...}
	local out = {}

	for i = 1, 4 do
		local values = {}

		for j = 1, #args do
			values[j] = args[j][i]
		end

		out[i] = f(unpack(values))
	end

	return out
end

local function all_const(...)
	for i = 1, select("#", ...) do
		if not select(i, ...).const then return false end
	end

	return true
end

local function fold(f, ...)
	local values = {...}
	local consts, peaks = {}, {}

	for i, v in ipairs(values) do
		consts[i] = v.const
		peaks[i] = v.const or v.peak or ONE
	end

	local peak = map4(f, unpack(peaks))

	if all_const(...) then return map4(f, unpack(consts)), peak end

	return nil, peak
end

local function binary(ctx, a, b, glsl, f)
	local const, peak = fold(f, a, b)
	return emit(ctx, string.format(glsl, a.code, b.code), math.max(a.n, b.n), const, peak, math.max(a.scale or 1, b.scale or 1))
end

local function unary(ctx, a, glsl, f, n)
	local const, peak = fold(f, a)
	return emit(ctx, string.format(glsl, a.code), n or a.n, const, peak, a.scale)
end

local function swizzle(ctx, v, channels)
	if #channels == 1 then
		local c = channels[1]
		local index = ({x = 1, y = 2, z = 3, w = 4})[c]
		local const = v.const and vec(v.const[index])
		local peak = v.peak and vec(v.peak[index]) or ONE
		return emit(ctx, string.format("float4(%s.%s)", v.code, c), 1, const, peak, v.scale)
	end

	local parts = {}
	local const = v.const and {}
	local peak = {}

	for i = 1, 4 do
		local c = channels[i]

		if c then
			local index = ({x = 1, y = 2, z = 3, w = 4})[c]
			parts[i] = v.code .. "." .. c

			if const then const[i] = v.const[index] end

			peak[i] = (v.peak or ONE)[index]
		else
			parts[i] = "0.0"

			if const then const[i] = 0 end

			peak[i] = 0
		end
	end

	return emit(ctx, "float4(" .. table.concat(parts, ", ") .. ")", #channels, const, peak, v.scale)
end

local function components(v)
	if v.n == 1 then return {v.code .. ".x"}, {(v.const or ZERO)[1]} end

	local out, consts = {}, {}

	for i = 1, v.n do
		out[i] = v.code .. "." .. CHANNELS[i]
		consts[i] = (v.const or ZERO)[i]
	end

	return out, consts
end

local function apply_input_mask(ctx, input, v)
	if not input.Mask or input.Mask == 0 or v.texture then return v end

	local channels = {}

	for i, name in ipairs({"MaskR", "MaskG", "MaskB", "MaskA"}) do
		if input[name] and input[name] ~= 0 then
			channels[#channels + 1] = CHANNELS[i]
		end
	end

	if #channels == 0 or #channels == 4 then return v end

	if v.n == 1 then return v end

	return swizzle(ctx, v, channels)
end

local function input_connected(input)
	return type(input) == "table" and type(input.Expression) == "number" and input.Expression > 0
end

material_graph.InputConnected = input_connected

function material_graph.CompileInput(ctx, scope, input, fallback)
	if not input_connected(input) then return fallback end

	local export = scope.pkg.exports[input.Expression]

	if not export then return fallback end

	local v = material_graph.CompileExpression(ctx, scope, export, input.OutputIndex or 0)

	if not v then return fallback end

	return apply_input_mask(ctx, input, v)
end

local function input_or_const(ctx, scope, props, input_name, const_name, default)
	local fallback = scalar_literal(ctx, props[const_name] or default)
	return material_graph.CompileInput(ctx, scope, props[input_name], fallback)
end

local function get_parameter_name(props)
	return props.ParameterName or (type(props.ParameterInfo) == "table" and props.ParameterInfo.Name)
end

local function texture_value(ctx, scope, props)
	local name = get_parameter_name(props)
	local override = name and ctx.parameters.textures[name]

	local texture = override or props.Texture and props.Texture ~= 0 and {pkg = scope.pkg, ref = props.Texture}

	if texture then
		local value = scalar_literal(ctx, 0)
		value.texture = texture
		return value
	end
end

local function add_source(ctx, texture)
	local source = ctx.resolve_texture(texture)

	if not source then return nil end

	for i, existing in ipairs(ctx.sources) do
		if existing.key == source.key then return i - 1, existing end
	end

	if #ctx.sources >= material_graph.MAX_SOURCES then return nil end

	ctx.sources[#ctx.sources + 1] = source
	return #ctx.sources - 1, source
end

local sample_texture

local function sample(ctx, scope, props, output)
	local texture = texture_value(ctx, scope, props)

	if not texture and input_connected(props.TextureObject) then
		local object = material_graph.CompileInput(ctx, scope, props.TextureObject)
		texture = object and object.texture
	end

	if not texture then return scalar_literal(ctx, 0) end

	return sample_texture(
		ctx,
		texture.texture or texture,
		material_graph.CompileInput(ctx, scope, props.Coordinates, ctx.uv),
		output
	)
end

function sample_texture(ctx, texture, coordinates, output)
	local index, source = add_source(ctx, texture)

	if not index then return scalar_literal(ctx, 0.5) end

	local scale = coordinates.scale or 1
	source.max_scale = math.max(source.max_scale or 0, scale)
	local log_scale = scalar_literal(ctx, math.log(math.max(scale, 1e-3)) / math.log(2))
	local v = emit(
		ctx,
		string.format("ue_sample_%d(%s.xy, %s.x)", index, coordinates.code, log_scale.code),
		4,
		nil,
		ONE,
		1
	)
	ctx.samples[#ctx.samples + 1] = {index = index, scale = scale}
	local selection = SAMPLE_OUTPUTS[output or 0] or 3

	if selection == 4 then return v end

	if selection == 3 then
		v.n = 3
		return v
	end

	return swizzle(ctx, v, {selection})
end

-- functions from /Engine are not in the project, the common ones are written out here. call.input(name, default)
-- compiles a named input, call.texture(name) gives a texture object input's texture, call.output is the output name
local ENGINE_FUNCTIONS = {}

local function flat_normal(ctx)
	return literal(ctx, {0, 0, 1, 0}, 3)
end

local function blend_normals(ctx, base, detail)
	return emit(
		ctx,
		string.format(
			"float4(normalize((%s.xyz + float3(0.0, 0.0, 1.0)) * dot(%s.xyz + float3(0.0, 0.0, 1.0), %s.xyz * float3(-1.0, -1.0, 1.0)) / (%s.z + 1.0) - %s.xyz * float3(-1.0, -1.0, 1.0)), 0.0)",
			base.code,
			base.code,
			detail.code,
			base.code,
			detail.code
		),
		3,
		nil,
		ONE
	)
end

ENGINE_FUNCTIONS.BlendAngleCorrectedNormals = function(ctx, call)
	return blend_normals(ctx, call.input("BaseNormal", flat_normal(ctx)), call.input("AdditionalNormal", flat_normal(ctx)))
end
ENGINE_FUNCTIONS.HeightLerp = function(ctx, call)
	local a = call.input("A", scalar_literal(ctx, 0))
	local b = call.input("B", scalar_literal(ctx, 1))
	local phase = call.input("Transition Phase", scalar_literal(ctx, 0.5))
	local height = call.input("Height Texture", scalar_literal(ctx, 0.5))
	local contrast = call.input("Contrast", scalar_literal(ctx, 0))
	local alpha = emit(
		ctx,
		string.format(
			"float4(clamp(lerp(-%s.x, 1.0 + %s.x, clamp(%s.x - 1.0 + %s.x * 2.0, 0.0, 1.0)), 0.0, 1.0))",
			contrast.code,
			contrast.code,
			height.code,
			phase.code
		),
		1,
		nil,
		ONE
	)

	if call.output and call.output:find("Alpha") then return alpha end

	return emit(
		ctx,
		string.format("lerp(%s, %s, %s.x)", a.code, b.code, alpha.code),
		math.max(a.n, b.n),
		nil,
		map4(math.max, a.peak or ONE, b.peak or ONE)
	)
end
ENGINE_FUNCTIONS.DetailTexturing = function(ctx, call)
	local scale = call.input("Scale", scalar_literal(ctx, 1))
	local detail_uv = emit(ctx, string.format("float4(%s.xy * %s.x, 0.0, 0.0)", ctx.uv.code, scale.code), 2, nil, ONE)

	if call.output == "Normal" then
		local normal = call.texture("Normal")
		local detail = call.texture("DetailNormal")
		local intensity = call.input("DetailNormalIntensity", scalar_literal(ctx, 1))
		local base = normal and sample_texture(ctx, normal, ctx.uv) or flat_normal(ctx)

		if not detail then return base end

		local detail_value = sample_texture(ctx, detail, detail_uv)
		local scaled = emit(
			ctx,
			string.format("float4(normalize(float3(%s.xy * %s.x, %s.z)), 0.0)", detail_value.code, intensity.code, detail_value.code),
			3,
			nil,
			ONE
		)
		return blend_normals(ctx, base, scaled)
	end

	local diffuse = call.texture("Diffuse")
	local detail = call.texture("DetailDiffuse")
	local intensity = call.input("DiffuseIntensity", scalar_literal(ctx, 1))
	local base = diffuse and sample_texture(ctx, diffuse, ctx.uv) or scalar_literal(ctx, 0.5)

	if not detail then return base end

	local detail_value = sample_texture(ctx, detail, detail_uv)
	return emit(
		ctx,
		string.format("%s + (%s - float4(0.5)) * %s.x", base.code, detail_value.code, intensity.code),
		3,
		nil,
		ONE
	)
end
ENGINE_FUNCTIONS.ConvertFromDiffSpec = function(ctx, call)
	if call.output == "Metallic" then return scalar_literal(ctx, 0) end

	if call.output == "Specular" then return scalar_literal(ctx, 0.5) end

	return call.input("Diffuse Color", scalar_literal(ctx, 0.5))
end
ENGINE_FUNCTIONS.PowerToRoughness = function(ctx, call)
	local power = call.input("Power", scalar_literal(ctx, 16))
	return unary(ctx, power, "float4(sqrt(sqrt(2.0 / (max(%s.x, 0.0) + 2.0))))", function(x)
		return math.sqrt(math.sqrt(2 / (math.max(x, 0) + 2)))
	end, 1)
end
ENGINE_FUNCTIONS.SafeNormalize = function(ctx, call)
	local v = call.input("Vector", scalar_literal(ctx, 0))
	return emit(ctx, string.format("float4(normalize(%s.xyz + float3(1e-9)), 0.0)", v.code), 3, nil, ONE)
end
ENGINE_FUNCTIONS.FuzzyShading = function(ctx, call)
	return call.input("BaseColor", scalar_literal(ctx, 0.5))
end
-- triplanar: three planar samples of the texture in world space, weighted by the vertex normal
ENGINE_FUNCTIONS.WorldAlignedTexture = function(ctx, call)
	local texture = call.texture("TextureObject")

	if not texture then return scalar_literal(ctx, 0.5) end

	local size = call.input("TextureSize", literal(ctx, {128, 128, 128, 0}, 3))
	local position = call.input("WorldPosition", emit(ctx, "UE_WORLD_POSITION", 3, nil, ONE))
	local p = emit(ctx, string.format("%s / max(%s, float4(1e-3))", position.code, size.code), 3, nil, ONE)

	local function planar(axes)
		return sample_texture(ctx, texture, emit(ctx, string.format("float4(%s.%s, 0.0, 0.0)", p.code, axes), 2, nil, ONE), 4)
	end

	local z = planar("xy")

	if call.output and call.output:find("^Z") then return z end

	local x, y = planar("yz"), planar("xz")
	local weights = emit(
		ctx,
		"float4(pow(abs(UE_VERTEX_NORMAL.xyz), float3(4.0)) / max(dot(pow(abs(UE_VERTEX_NORMAL.xyz), float3(4.0)), float3(1.0)), 1e-6), 0.0)",
		3,
		nil,
		ONE
	)
	return emit(
		ctx,
		string.format("%s * %s.x + %s * %s.y + %s * %s.z", x.code, weights.code, y.code, weights.code, z.code, weights.code),
		3,
		nil,
		ONE
	)
end
ENGINE_FUNCTIONS.WorldAlignedNormal = function(ctx, call)
	return flat_normal(ctx)
end

local function engine_call(ctx, scope, props, output)
	local inputs = {}

	for i, function_input in ipairs(props.FunctionInputs or {}) do
		if type(function_input) == "table" and type(function_input.Input) == "table" then
			inputs[function_input.Input.InputName or i] = function_input.Input
		end
	end

	local wanted = props.Outputs and props.Outputs[(output or 0) + 1]
	return {
		output = type(wanted) == "table" and wanted.OutputName or nil,
		input = function(name, default)
			if input_connected(inputs[name]) then
				return material_graph.CompileInput(ctx, scope, inputs[name], default)
			end

			return default
		end,
		texture = function(name)
			if not input_connected(inputs[name]) then return nil end

			local value = material_graph.CompileInput(ctx, scope, inputs[name])
			return value and value.texture and (value.texture.texture or value.texture)
		end,
	}
end

local function call_function(ctx, scope, props, output)
	local function_pkg, function_export, package_name = ctx.resolve_object(scope.pkg, props.MaterialFunction)

	if not function_export then
		local implementation = package_name and ENGINE_FUNCTIONS[package_name:match("([^/]+)$")]

		if implementation then
			return implementation(ctx, engine_call(ctx, scope, props, output))
		end

		ctx.missing_functions[tostring(package_name or props.MaterialFunction)] = true

		for _, function_input in ipairs(props.FunctionInputs or {}) do
			if type(function_input) == "table" and input_connected(function_input.Input) then
				return material_graph.CompileInput(ctx, scope, function_input.Input)
			end
		end

		return scalar_literal(ctx, 0)
	end

	local function_props = function_pkg:ReadExport(function_export)
	local outputs, inputs = {}, {}

	for _, export in ipairs(function_pkg.exports) do
		if export.class_name == "MaterialExpressionFunctionOutput" then
			outputs[#outputs + 1] = {export = export, props = function_pkg:ReadExport(export)}
		elseif export.class_name == "MaterialExpressionFunctionInput" then
			inputs[#inputs + 1] = {export = export, props = function_pkg:ReadExport(export)}
		end
	end

	local function by_priority(a, b)
		local pa, pb = a.props.SortPriority or 0, b.props.SortPriority or 0

		if pa == pb then return a.export.index < b.export.index end

		return pa < pb
	end

	table.sort(outputs, by_priority)
	table.sort(inputs, by_priority)
	local bindings = {}

	-- the call names its inputs and outputs; sort priorities are often unset and only order ties by export
	for i, call_input in ipairs(props.FunctionInputs or {}) do
		if type(call_input) == "table" and input_connected(call_input.Input) then
			local name = call_input.Input.InputName
			local info

			for _, candidate in ipairs(inputs) do
				if name and candidate.props.InputName == name then info = candidate end
			end

			info = info or inputs[i]

			if info then bindings[info.export] = {scope = scope, input = call_input.Input} end
		end
	end

	local target
	local wanted = props.Outputs and props.Outputs[(output or 0) + 1]

	for _, candidate in ipairs(outputs) do
		if
			type(wanted) == "table" and
			wanted.OutputName and
			candidate.props.OutputName == wanted.OutputName
		then
			target = candidate
		end
	end

	target = target or outputs[(output or 0) + 1] or outputs[1]

	if not target then return scalar_literal(ctx, 0) end

	local function_scope = {
		pkg = function_pkg,
		bindings = bindings,
		id = (scope.id or "") .. "/" .. function_export.object_name .. ":" .. tostring(props),
		depth = (scope.depth or 0) + 1,
	}

	if function_scope.depth > 8 then return scalar_literal(ctx, 0) end

	return material_graph.CompileInput(ctx, function_scope, target.props.A, scalar_literal(ctx, 0))
end

local handlers = {}
handlers.MaterialExpressionConstant = function(ctx, scope, props)
	return scalar_literal(ctx, props.R or 0)
end
handlers.MaterialExpressionConstant2Vector = function(ctx, scope, props)
	return literal(ctx, {props.R or 0, props.G or 0, 0, 0}, 2)
end
handlers.MaterialExpressionConstant3Vector = function(ctx, scope, props)
	return color_literal(ctx, props.Constant or {r = 0, g = 0, b = 0}, 3)
end
handlers.MaterialExpressionConstant4Vector = function(ctx, scope, props)
	return color_literal(ctx, props.Constant or {r = 0, g = 0, b = 0, a = 0}, 4)
end
handlers.MaterialExpressionScalarParameter = function(ctx, scope, props)
	local name = get_parameter_name(props)
	local value = name and ctx.parameters.scalars[name]

	if value == nil then value = props.DefaultValue or 0 end

	return scalar_literal(ctx, value)
end
handlers.MaterialExpressionVectorParameter = function(ctx, scope, props, output)
	local name = get_parameter_name(props)
	local value = name and ctx.parameters.vectors[name] or props.DefaultValue or {r = 0, g = 0, b = 0, a = 0}
	local v = color_literal(ctx, value, 4)

	if output and output >= 1 and output <= 4 then
		return scalar_literal(ctx, v.const[output])
	end

	v.n = 3
	return v
end
handlers.MaterialExpressionStaticBoolParameter = function(ctx, scope, props)
	local name = get_parameter_name(props)
	local value = name and ctx.parameters.switches[name]

	if value == nil then value = props.DefaultValue end

	return scalar_literal(ctx, value and 1 or 0)
end
handlers.MaterialExpressionStaticBool = function(ctx, scope, props)
	return scalar_literal(ctx, props.Value and 1 or 0)
end
handlers.MaterialExpressionStaticSwitchParameter = function(ctx, scope, props)
	local name = get_parameter_name(props)
	local value = name and ctx.parameters.switches[name]

	if value == nil then value = props.DefaultValue end

	local chosen = value and props.A or props.B
	return material_graph.CompileInput(ctx, scope, chosen, scalar_literal(ctx, 0))
end
handlers.MaterialExpressionStaticSwitch = function(ctx, scope, props)
	local value = props.DefaultValue

	if input_connected(props.Value) then
		local v = material_graph.CompileInput(ctx, scope, props.Value)
		value = v.const and v.const[1] ~= 0
	end

	return material_graph.CompileInput(ctx, scope, value and props.A or props.B, scalar_literal(ctx, 0))
end
handlers.MaterialExpressionTextureCoordinate = function(ctx, scope, props)
	local u, v = props.UTiling or 1, props.VTiling or 1
	local tiling = literal(ctx, {u, v, 0, 0}, 2)
	return emit(
		ctx,
		string.format("float4(UE_UV(%d).xy * %s.xy, 0.0, 0.0)", math.min(props.CoordinateIndex or 0, 2), tiling.code),
		2,
		nil,
		{u, v, 0, 0},
		math.max(math.abs(u), math.abs(v))
	)
end
handlers.MaterialExpressionTextureSample = sample
handlers.MaterialExpressionTextureSampleParameter2D = sample
handlers.MaterialExpressionTextureSampleParameterNormal = sample
handlers.MaterialExpressionTextureSampleParameterSubUV = sample
handlers.MaterialExpressionTextureObject = function(ctx, scope, props)
	return texture_value(ctx, scope, props) or scalar_literal(ctx, 0)
end
handlers.MaterialExpressionTextureObjectParameter = handlers.MaterialExpressionTextureObject
local function scaled(a, b)
	if a.const and b.const then return 1 end

	if b.const then return (a.scale or 1) * math.abs(b.const[1]) end

	if a.const then return (b.scale or 1) * math.abs(a.const[1]) end

	return math.max(a.scale or 1, b.scale or 1)
end

handlers.MaterialExpressionMultiply = function(ctx, scope, props)
	local a = input_or_const(ctx, scope, props, "A", "ConstA", 0)
	local b = input_or_const(ctx, scope, props, "B", "ConstB", 1)
	local v = binary(ctx, a, b, "%s * %s", function(x, y)
		return x * y
	end)
	v.scale = scaled(a, b)
	return v
end
handlers.MaterialExpressionAdd = function(ctx, scope, props)
	return binary(
		ctx,
		input_or_const(ctx, scope, props, "A", "ConstA", 0),
		input_or_const(ctx, scope, props, "B", "ConstB", 1),
		"%s + %s",
		function(x, y)
			return x + y
		end
	)
end
handlers.MaterialExpressionSubtract = function(ctx, scope, props)
	return binary(
		ctx,
		input_or_const(ctx, scope, props, "A", "ConstA", 1),
		input_or_const(ctx, scope, props, "B", "ConstB", 1),
		"%s - %s",
		function(x, y)
			return x - y
		end
	)
end
handlers.MaterialExpressionDivide = function(ctx, scope, props)
	local a = input_or_const(ctx, scope, props, "A", "ConstA", 1)
	local b = input_or_const(ctx, scope, props, "B", "ConstB", 2)
	local const, peak = fold(function(x, y)
		return y == 0 and 0 or x / y
	end, a, b)
	local v = emit(
		ctx,
		string.format("%s / lerp(%s, float4(1e-6), float4((abs(%s) < float4(1e-6))))", a.code, b.code, b.code),
		math.max(a.n, b.n),
		const,
		peak
	)
	v.scale = b.const and b.const[1] ~= 0 and (a.scale or 1) / math.abs(b.const[1]) or (a.scale or 1)
	return v
end
handlers.MaterialExpressionLinearInterpolate = function(ctx, scope, props)
	local a = input_or_const(ctx, scope, props, "A", "ConstA", 0)
	local b = input_or_const(ctx, scope, props, "B", "ConstB", 1)
	local alpha = input_or_const(ctx, scope, props, "Alpha", "ConstAlpha", 0.5)
	local const, peak = fold(function(x, y, t)
		return x + (y - x) * t
	end, a, b, alpha)

	if not const then
		peak = map4(math.max, a.const or a.peak or ONE, b.const or b.peak or ONE)
	end

	return emit(
		ctx,
		string.format("lerp(%s, %s, %s)", a.code, b.code, alpha.code),
		math.max(a.n, b.n),
		const,
		peak,
		math.max(a.scale or 1, b.scale or 1)
	)
end
handlers.MaterialExpressionOneMinus = function(ctx, scope, props)
	return unary(ctx, material_graph.CompileInput(ctx, scope, props.Input, scalar_literal(ctx, 0)), "float4(1.0) - %s", function(x)
		return 1 - x
	end)
end
handlers.MaterialExpressionPower = function(ctx, scope, props)
	return binary(
		ctx,
		material_graph.CompileInput(ctx, scope, props.Base, scalar_literal(ctx, 0)),
		material_graph.CompileInput(ctx, scope, props.Exponent, scalar_literal(ctx, props.ConstExponent or 2)),
		"pow(max(%s, float4(0.0)), %s)",
		function(x, y)
			return math.max(x, 0) ^ y
		end
	)
end
handlers.MaterialExpressionClamp = function(ctx, scope, props)
	local v = material_graph.CompileInput(ctx, scope, props.Input, scalar_literal(ctx, 0))
	local min = material_graph.CompileInput(ctx, scope, props.Min, scalar_literal(ctx, props.MinDefault or 0))
	local max = material_graph.CompileInput(ctx, scope, props.Max, scalar_literal(ctx, props.MaxDefault or 1))
	local const, peak = fold(function(x, lo, hi)
		return math.min(math.max(x, lo), hi)
	end, v, min, max)
	return emit(ctx, string.format("clamp(%s, %s, %s)", v.code, min.code, max.code), v.n, const, peak, v.scale)
end
handlers.MaterialExpressionSaturate = function(ctx, scope, props)
	return unary(ctx, material_graph.CompileInput(ctx, scope, props.Input, scalar_literal(ctx, 0)), "clamp(%s, 0.0, 1.0)", function(x)
		return math.min(math.max(x, 0), 1)
	end)
end

local function simple_unary(glsl, f)
	return function(ctx, scope, props)
		return unary(ctx, material_graph.CompileInput(ctx, scope, props.Input, scalar_literal(ctx, 0)), glsl, f)
	end
end

handlers.MaterialExpressionAbs = simple_unary("abs(%s)", math.abs)
handlers.MaterialExpressionFloor = simple_unary("floor(%s)", math.floor)
handlers.MaterialExpressionCeil = simple_unary("ceil(%s)", math.ceil)
handlers.MaterialExpressionFrac = simple_unary("frac(%s)", function(x)
	return x - math.floor(x)
end)
handlers.MaterialExpressionSquareRoot = simple_unary("sqrt(max(%s, float4(0.0)))", function(x)
	return math.sqrt(math.max(x, 0))
end)
handlers.MaterialExpressionSine = function(ctx, scope, props)
	local period = props.Period or 1
	local k = period > 0 and 2 * math.pi / period or 1
	return unary(
		ctx,
		material_graph.CompileInput(ctx, scope, props.Input, scalar_literal(ctx, 0)),
		"sin(%s * " .. scalar_literal(ctx, k).code .. ")",
		function(x)
			return math.sin(x * k)
		end
	)
end
handlers.MaterialExpressionCosine = function(ctx, scope, props)
	local period = props.Period or 1
	local k = period > 0 and 2 * math.pi / period or 1
	return unary(
		ctx,
		material_graph.CompileInput(ctx, scope, props.Input, scalar_literal(ctx, 0)),
		"cos(%s * " .. scalar_literal(ctx, k).code .. ")",
		function(x)
			return math.cos(x * k)
		end
	)
end
handlers.MaterialExpressionMax = function(ctx, scope, props)
	return binary(
		ctx,
		input_or_const(ctx, scope, props, "A", "ConstA", 0),
		input_or_const(ctx, scope, props, "B", "ConstB", 1),
		"max(%s, %s)",
		math.max
	)
end
handlers.MaterialExpressionMin = function(ctx, scope, props)
	return binary(
		ctx,
		input_or_const(ctx, scope, props, "A", "ConstA", 0),
		input_or_const(ctx, scope, props, "B", "ConstB", 1),
		"min(%s, %s)",
		math.min
	)
end
handlers.MaterialExpressionComponentMask = function(ctx, scope, props)
	local v = material_graph.CompileInput(ctx, scope, props.Input, scalar_literal(ctx, 0))
	local channels = {}

	for i, name in ipairs({"R", "G", "B", "A"}) do
		if props[name] then channels[#channels + 1] = CHANNELS[i] end
	end

	if #channels == 0 or v.n == 1 then return v end

	return swizzle(ctx, v, channels)
end
handlers.MaterialExpressionStaticComponentMaskParameter = function(ctx, scope, props)
	local v = material_graph.CompileInput(ctx, scope, props.Input, scalar_literal(ctx, 0))
	local name = get_parameter_name(props)
	local mask = name and ctx.parameters.masks[name] or
		{props.DefaultR == true, props.DefaultG == true, props.DefaultB == true, props.DefaultA == true}
	local channels = {}

	for i = 1, 4 do
		if mask[i] then channels[#channels + 1] = CHANNELS[i] end
	end

	if #channels == 0 or v.n == 1 then return v end

	return swizzle(ctx, v, channels)
end
handlers.MaterialExpressionConstantBiasScale = function(ctx, scope, props)
	local v = material_graph.CompileInput(ctx, scope, props.Input, scalar_literal(ctx, 0))
	local bias, scale = props.Bias or 1, props.Scale or 0.5
	local factors = literal(ctx, {bias, scale, 0, 0}, 2)
	local const, peak = fold(function(x)
		return (x + bias) * scale
	end, v)
	return emit(ctx, string.format("(%s + %s.x) * %s.y", v.code, factors.code, factors.code), v.n, const, peak, v.scale)
end
handlers.MaterialExpressionAppendVector = function(ctx, scope, props)
	local a = material_graph.CompileInput(ctx, scope, props.A, scalar_literal(ctx, 0))
	local b = material_graph.CompileInput(ctx, scope, props.B, scalar_literal(ctx, 0))
	local parts_a, consts_a = components(a)
	local parts_b, consts_b = components(b)
	local parts, consts = {}, {}

	for i, part in ipairs(parts_a) do
		parts[#parts + 1] = part
		consts[#consts + 1] = consts_a[i]
	end

	for i, part in ipairs(parts_b) do
		parts[#parts + 1] = part
		consts[#consts + 1] = consts_b[i]
	end

	local n = math.min(#parts, 4)

	while #parts > 4 do
		parts[#parts] = nil
	end

	while #parts < 4 do
		parts[#parts + 1] = "0.0"
		consts[#parts] = 0
	end

	return emit(
		ctx,
		"float4(" .. table.concat(parts, ", ") .. ")",
		n,
		all_const(a, b) and {consts[1], consts[2], consts[3], consts[4]} or nil,
		ONE,
		math.max(a.scale or 1, b.scale or 1)
	)
end
handlers.MaterialExpressionDotProduct = function(ctx, scope, props)
	local a = material_graph.CompileInput(ctx, scope, props.A, scalar_literal(ctx, 0))
	local b = material_graph.CompileInput(ctx, scope, props.B, scalar_literal(ctx, 0))
	local n = math.max(a.n, b.n)
	local s = ({"x", "xy", "xyz", "xyzw"})[n]
	return emit(ctx, string.format("float4(dot(%s.%s, %s.%s))", a.code, s, b.code, s), 1, nil, ONE)
end
handlers.MaterialExpressionCrossProduct = function(ctx, scope, props)
	local a = material_graph.CompileInput(ctx, scope, props.A, scalar_literal(ctx, 0))
	local b = material_graph.CompileInput(ctx, scope, props.B, scalar_literal(ctx, 0))
	return emit(ctx, string.format("float4(cross(%s.xyz, %s.xyz), 0.0)", a.code, b.code), 3, nil, ONE)
end
handlers.MaterialExpressionNormalize = function(ctx, scope, props)
	local v = material_graph.CompileInput(ctx, scope, props.VectorInput, scalar_literal(ctx, 0))
	return emit(ctx, string.format("float4(normalize(%s.xyz + float3(1e-9)), 0.0)", v.code), 3, nil, ONE)
end
handlers.MaterialExpressionDesaturation = function(ctx, scope, props)
	local v = material_graph.CompileInput(ctx, scope, props.Input, scalar_literal(ctx, 0))
	local fraction = material_graph.CompileInput(ctx, scope, props.Fraction, scalar_literal(ctx, 1))
	local factors = props.LuminanceFactors or {r = 0.3, g = 0.59, b = 0.11}
	return emit(
		ctx,
		string.format(
			"lerp(%s, float4(dot(%s.xyz, %s.xyz)), %s)",
			v.code,
			v.code,
			color_literal(ctx, factors, 3).code,
			fraction.code
		),
		v.n,
		nil,
		v.peak,
		v.scale
	)
end
handlers.MaterialExpressionIf = function(ctx, scope, props)
	local a = material_graph.CompileInput(ctx, scope, props.A, scalar_literal(ctx, 0))
	local b = material_graph.CompileInput(ctx, scope, props.B, scalar_literal(ctx, props.ConstB or 0))
	local greater = material_graph.CompileInput(ctx, scope, props.AGreaterThanB, scalar_literal(ctx, 0))
	local less = material_graph.CompileInput(ctx, scope, props.ALessThanB, scalar_literal(ctx, 0))
	local equal = material_graph.CompileInput(ctx, scope, props.AEqualsB, greater)
	local threshold = scalar_literal(ctx, props.EqualsThreshold or 0.00001).code .. ".x"
	return emit(
		ctx,
		string.format(
			"(abs(%s.x - %s.x) <= %s ? %s : (%s.x > %s.x ? %s : %s))",
			a.code,
			b.code,
			threshold,
			equal.code,
			a.code,
			b.code,
			greater.code,
			less.code
		),
		math.max(greater.n, less.n),
		nil,
		map4(math.max, greater.const or greater.peak or ONE, less.const or less.peak or ONE)
	)
end
handlers.MaterialExpressionFunctionInput = function(ctx, scope, props, output, export)
	local binding = scope.bindings and scope.bindings[export]

	if binding then
		return material_graph.CompileInput(ctx, binding.scope, binding.input, scalar_literal(ctx, 0))
	end

	if props.bUsePreviewValueAsDefault then
		return color_literal(ctx, props.PreviewValue or {x = 0, y = 0, z = 0, w = 0}, 4)
	end

	return material_graph.CompileInput(ctx, scope, props.Preview, scalar_literal(ctx, 0))
end
handlers.MaterialExpressionMaterialFunctionCall = call_function
handlers.MaterialExpressionLightmassReplace = function(ctx, scope, props)
	return material_graph.CompileInput(ctx, scope, props.Realtime, scalar_literal(ctx, 0))
end
handlers.MaterialExpressionDistance = function(ctx, scope, props)
	local a = material_graph.CompileInput(ctx, scope, props.A, scalar_literal(ctx, 0))
	local b = material_graph.CompileInput(ctx, scope, props.B, scalar_literal(ctx, 0))
	local s = ({"x", "xy", "xyz", "xyzw"})[math.max(a.n, b.n)]
	return emit(ctx, string.format("float4(distance(%s.%s, %s.%s))", a.code, s, b.code, s), 1, nil, ONE)
end
-- per pixel values come from UE_* macros: the surface program defines them from the fragment (in unreal space),
-- the uv space bake as constants of a surface facing the camera
handlers.MaterialExpressionVertexColor = function(ctx, scope, props, output)
	local v = emit(ctx, "UE_VERTEX_COLOR", 4, nil, ONE)

	if output and output >= 1 and output <= 4 then return swizzle(ctx, v, {CHANNELS[output]}) end

	v.n = 3
	return v
end
handlers.MaterialExpressionWorldPosition = function(ctx, scope, props)
	return emit(ctx, "UE_WORLD_POSITION", 3, nil, ONE)
end
handlers.MaterialExpressionCameraVectorWS = function(ctx, scope, props)
	return emit(ctx, "UE_CAMERA_VECTOR", 3, nil, ONE)
end
handlers.MaterialExpressionVertexNormalWS = function(ctx, scope, props)
	return emit(ctx, "UE_VERTEX_NORMAL", 3, nil, ONE)
end
handlers.MaterialExpressionPixelNormalWS = handlers.MaterialExpressionVertexNormalWS
handlers.MaterialExpressionReflectionVectorWS = function(ctx, scope, props)
	return emit(ctx, "float4(reflect(-UE_CAMERA_VECTOR.xyz, UE_VERTEX_NORMAL.xyz), 0.0)", 3, nil, ONE)
end
-- tangent and world space are converted; local, view and camera space are taken as world
handlers.MaterialExpressionTransform = function(ctx, scope, props)
	local v = material_graph.CompileInput(ctx, scope, props.Input, scalar_literal(ctx, 0))
	local source = tostring(props.TransformSourceType or "TRANSFORMSOURCE_Tangent")
	local target = tostring(props.TransformType or "TRANSFORM_World")
	local from_tangent = source:find("Tangent") ~= nil
	local to_tangent = target:find("Tangent") ~= nil

	if from_tangent == to_tangent then return v end

	local macro = from_tangent and "UE_TANGENT_TO_WORLD" or "UE_WORLD_TO_TANGENT"
	return emit(ctx, string.format("%s(float4(%s.xyz, 0.0))", macro, v.code), 3, nil, ONE)
end
-- landscape layers map world position (centimeters) onto a plane
handlers.MaterialExpressionLandscapeLayerCoords = function(ctx, scope, props)
	local mapping = tostring(props.MappingType or "TCMT_Auto")
	local axes = mapping:find("XZ") and "xz" or mapping:find("YZ") and "yz" or "xy"
	local scale = props.MappingScale and props.MappingScale ~= 0 and props.MappingScale or 1
	local factors = literal(ctx, {1 / scale, props.MappingPanU or 0, props.MappingPanV or 0, 0}, 3)
	return emit(
		ctx,
		string.format("float4(UE_WORLD_POSITION.%s * %s.x + %s.yz, 0.0, 0.0)", axes, factors.code, factors.code),
		2,
		nil,
		ONE,
		1 / scale
	)
end
-- weightmaps are not read: every layer is taken as fully painted, so a blend shows its first layer
handlers.MaterialExpressionLandscapeLayerWeight = function(ctx, scope, props)
	local base = input_or_const(ctx, scope, props, "Base", "ConstBase", 0)
	local layer = material_graph.CompileInput(ctx, scope, props.Layer, scalar_literal(ctx, 0))
	return binary(ctx, base, layer, "%s + %s", function(a, b)
		return a + b
	end)
end
handlers.MaterialExpressionLandscapeLayerBlend = function(ctx, scope, props)
	for _, layer in ipairs(props.Layers or {}) do
		if type(layer) == "table" then
			if input_connected(layer.LayerInput) then
				return material_graph.CompileInput(ctx, scope, layer.LayerInput)
			end

			if layer.ConstLayerInput then return color_literal(ctx, layer.ConstLayerInput, 3) end
		end
	end

	return scalar_literal(ctx, 0)
end
handlers.MaterialExpressionLandscapeLayerSwitch = function(ctx, scope, props)
	return material_graph.CompileInput(ctx, scope, props.LayerUsed, scalar_literal(ctx, 0))
end
handlers.MaterialExpressionLandscapeLayerSample = function(ctx, scope, props)
	return scalar_literal(ctx, 1)
end
handlers.MaterialExpressionLandscapeVisibilityMask = handlers.MaterialExpressionLandscapeLayerSample
handlers.MaterialExpressionTime = function(ctx, scope, props)
	if props.Period and props.Period > 0 then
		return emit(ctx, string.format("float4(floored_mod(UE_TIME, %s.x))", scalar_literal(ctx, props.Period).code), 1, nil, vec(props.Period))
	end

	return emit(ctx, "float4(UE_TIME)", 1, nil, ONE)
end
handlers.MaterialExpressionFresnel = function(ctx, scope, props)
	local exponent = input_or_const(ctx, scope, props, "ExponentIn", "Exponent", 5)
	local base = input_or_const(ctx, scope, props, "BaseReflectFractionIn", "BaseReflectFraction", 0.04)
	local normal = input_connected(props.Normal) and
		material_graph.CompileInput(ctx, scope, props.Normal).code .. ".xyz" or
		"UE_VERTEX_NORMAL.xyz"
	return emit(
		ctx,
		string.format(
			"float4(%s.x + (1.0 - %s.x) * pow(1.0 - max(dot(normalize(%s + float3(1e-6)), UE_CAMERA_VECTOR.xyz), 0.0), max(%s.x, 0.0)))",
			base.code,
			base.code,
			normal,
			exponent.code
		),
		1,
		nil,
		ONE
	)
end
local CONSTANT_NODES = {
	MaterialExpressionParticleColor = 1,
	MaterialExpressionObjectPositionWS = 0,
	MaterialExpressionActorPositionWS = 0,
	MaterialExpressionCameraPositionWS = 0,
	MaterialExpressionPixelDepth = 1000,
	MaterialExpressionSceneDepth = 1000,
	MaterialExpressionDepthFade = 1,
	MaterialExpressionNoise = 0.5,
	MaterialExpressionPerInstanceRandom = 0.5,
	MaterialExpressionSceneColor = 0,
	MaterialExpressionSceneTexture = 0,
	MaterialExpressionLightVector = 0,
	MaterialExpressionSphereMask = 0,
	MaterialExpressionDistanceFieldGradient = 0,
	MaterialExpressionDistanceToNearestSurface = 1000,
}
local COORDINATE_PASSTHROUGH = {
	MaterialExpressionPanner = "Coordinate",
	MaterialExpressionRotator = "Coordinate",
	MaterialExpressionBumpOffset = "Coordinate",
}

function material_graph.CompileExpression(ctx, scope, export, output)
	local key = (scope.id or "") .. ":" .. export.index .. ":" .. tostring(output)
	local cached = ctx.cache[key]

	if cached then return cached end

	if ctx.visiting[key] then return scalar_literal(ctx, 0) end

	ctx.visiting[key] = true
	local props = scope.pkg:ReadExport(export)
	local class_name = export.class_name
	local handler = handlers[class_name]
	local value

	if handler then
		value = handler(ctx, scope, props, output, export)
	elseif CONSTANT_NODES[class_name] then
		value = scalar_literal(ctx, CONSTANT_NODES[class_name])
	elseif COORDINATE_PASSTHROUGH[class_name] then
		value = material_graph.CompileInput(ctx, scope, props[COORDINATE_PASSTHROUGH[class_name]], ctx.uv)
	elseif class_name == "MaterialExpressionReroute" or class_name == "MaterialExpressionNamedRerouteDeclaration" then
		value = material_graph.CompileInput(ctx, scope, props.Input, scalar_literal(ctx, 0))
	else
		ctx.unknown[class_name] = true

		for _, name in ipairs({"Input", "A", "Base", "Coordinate"}) do
			if input_connected(props[name]) then
				value = material_graph.CompileInput(ctx, scope, props[name])

				break
			end
		end

		value = value or scalar_literal(ctx, 0)
	end

	ctx.visiting[key] = nil
	ctx.cache[key] = value
	return value
end

function material_graph.NewContext(config)
	local ctx = {
		lines = {},
		temp_count = 0,
		cache = {},
		visiting = {},
		unknown = {},
		missing_functions = {},
		sources = {},
		samples = {},
		params = {},
		parameters = config.parameters,
		resolve_texture = config.resolve_texture,
		resolve_object = config.resolve_object,
	}
	ctx.uv = {code = "UE_UV(0)", n = 2, peak = ONE, scale = 1}
	return ctx
end

material_graph.ScalarLiteral = scalar_literal
return material_graph
