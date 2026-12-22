local shader_text = import("goluwa/render/shader_text.lua")
local shader_entry = {}
local BUILTIN_INPUTS = {
	compute = {
		{"thread_id", "uint3", ": SV_DispatchThreadID"},
		{"workgroup_id", "uint3", ": SV_GroupID"},
		{"workgroup_thread_id", "uint3", ": SV_GroupThreadID"},
		{"workgroup_thread_index", "uint", ": SV_GroupIndex"},
		{"workgroup_count", "uint3", nil, "WorkgroupCount()"},
	},
	raygeneration = {
		{"thread_id", "uint3", nil, "DispatchRaysIndex()"},
	},
	vertex = {
		{"vertex_id", "int", ": SV_VulkanVertexID"},
		{"instance_id", "int", ": SV_VulkanInstanceID"},
		{"draw_id", "int", ": SV_DrawIndex"},
	},
	fragment = {
		{"frag_position", "float4", ": SV_Position"},
		{"front_facing", "bool", ": SV_IsFrontFace"},
		{"primitive_id", "int", ": SV_PrimitiveID"},
	},
}
local BUILTIN_OUTPUTS = {
	vertex = {{"clip_position", "float4", ": SV_Position"}},
	fragment = {{"frag_depth", "float", ": SV_Depth"}},
}
local VARYING_STAGES = {vertex = true, fragment = true}
local DEPTH_SEMANTICS = {
	less_equal = ": SV_DepthLessEqual",
	greater_equal = ": SV_DepthGreaterEqual",
}
local VARYING_TEXT = "[vk::location("
local VARYING_PATTERN = "%[vk::location%((%d+)%)%]%s*([^;{}]-)%f[%w_](%a+)%s+([%w_]+)%s+([%w_]+)%s*(%[?%d*%]?)%s*;"
local BRACKET_OPEN, BRACKET_CLOSE = ("[]"):byte(1, 2)

local function is_space(byte)
	return byte == 32 or byte and byte >= 9 and byte <= 13
end

-- slang keeps a global varying's location, except that one input passed as an entry point parameter renumbers every global input,
-- and pervertex inputs and dual source outputs only work as parameters; so those become parameters, and a stage with a pervertex
-- input passes all of its inputs that way
function shader_entry.Build(stage, code, options)
	if not BUILTIN_INPUTS[stage] then return code end

	options = options or {}
	local statics = {}
	local params = {}
	local before = {}
	local after = {}

	for _, builtin in ipairs(BUILTIN_INPUTS[stage]) do
		local name, type, semantic, value = builtin[1], builtin[2], builtin[3], builtin[4]

		if shader_text.FindWord(code, name) then
			statics[#statics + 1] = "static " .. type .. " " .. name .. ";\n"

			if semantic then
				params[#params + 1] = type .. " " .. name .. "_param " .. semantic
				before[#before + 1] = "\t" .. name .. " = " .. name .. "_param;\n"
			else
				before[#before + 1] = "\t" .. name .. " = " .. value .. ";\n"
			end
		end
	end

	for _, builtin in ipairs(BUILTIN_OUTPUTS[stage] or {}) do
		local name, type, semantic = builtin[1], builtin[2], builtin[3]

		if shader_text.FindWord(code, name) then
			if name == "frag_depth" and options.depth then
				semantic = assert(DEPTH_SEMANTICS[options.depth], options.depth)
			end

			statics[#statics + 1] = "static " .. type .. " " .. name .. ";\n"
			params[#params + 1] = "out " .. type .. " " .. name .. "_param " .. semantic
			after[#after + 1] = "\t" .. name .. "_param = " .. name .. ";\n"
		end
	end

	local inputs_as_params = shader_text.Find(code, VARYING_TEXT, "%[vk::location%(%d+%)%][^;{}]-pervertex%s+in%s") ~= nil
	code = shader_text.Replace(
		code,
		VARYING_TEXT,
		VARYING_PATTERN,
		function(location, qualifiers, direction, type, name, array)
			assert(
				direction == "in" or direction == "out",
				"varying " .. name .. " is neither in nor out"
			)

			if not VARYING_STAGES[stage] then
				return "static " .. type .. " " .. name .. array .. ";"
			end

			local attribute = "[vk::location(" .. location .. ")] "

			if direction == "in" and inputs_as_params then
				params[#params + 1] = attribute .. qualifiers .. type .. " " .. name .. "_param"

				if qualifiers:find("pervertex", 1, true) then
					before[#before + 1] = "\tfor (uint i = 0u; i < 3u; i++) " .. name .. "[i] = GetAttributeAtVertex(" .. name .. "_param, i);\n"
				else
					before[#before + 1] = "\t" .. name .. " = " .. name .. "_param;\n"
				end

				return "static " .. type .. " " .. name .. array .. ";"
			end

			local index = qualifiers:match("%[vk::index%((%d+)%)%]")

			if direction == "out" and index then
				params[#params + 1] = "out " .. attribute .. qualifiers .. type .. " " .. name .. "_param : SV_Target" .. (
						tonumber(location) + tonumber(index)
					)
				after[#after + 1] = "\t" .. name .. "_param = " .. name .. ";\n"
				return "static " .. type .. " " .. name .. array .. ";"
			end

			if direction == "out" and stage == "vertex" then
				before[#before + 1] = "\t" .. name .. " = " .. type .. "(0);\n"
			end

			return attribute .. qualifiers .. direction .. " " .. type .. " " .. name .. array .. ";"
		end
	)
	local main_start, main_stop = shader_text.Find(code, "void", "void%s+main%s*%(%s*%)")
	assert(main_start, stage .. " shader has no void main()")
	local attributes_start = main_start

	while true do
		local stop = attributes_start - 1

		while is_space(code:byte(stop)) do
			stop = stop - 1
		end

		if code:byte(stop) ~= BRACKET_CLOSE then break end

		repeat
			stop = stop - 1
			local byte = code:byte(stop)		
		until not byte or byte == BRACKET_OPEN or byte == BRACKET_CLOSE

		if code:byte(stop) ~= BRACKET_OPEN then break end

		attributes_start = stop
	end

	local main_attributes = code:sub(attributes_start, main_start - 1)

	if stage == "compute" then
		local size = options.local_size
		main_attributes = main_attributes .. string.format("[numthreads(%d, %d, %d)]\n", size.x, size.y, size.z)

		if shader_text.FindWord(code, "workgroup_size") then
			statics[#statics + 1] = string.format(
				"static const uint3 workgroup_size = uint3(%du, %du, %du);\n",
				size.x,
				size.y,
				size.z
			)
		end
	end

	if stage == "fragment" then
		statics[#statics + 1] = "#define sample_texture(s, uv) (s).Sample(uv)\n#define sample_texture_bias(s, uv, bias) (s).SampleBias(uv, bias)\n"
	end

	return table.concat(statics) .. code:sub(1, attributes_start - 1) .. "void " .. stage .. "_main()" .. code:sub(main_stop + 1) .. "\n" .. main_attributes .. "void main(" .. table.concat(params, ", ") .. ") {\n" .. table.concat(before) .. "\t" .. stage .. "_main();\n" .. table.concat(after) .. "}\n"
end

return shader_entry
