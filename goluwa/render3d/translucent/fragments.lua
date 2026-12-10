local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local pvars = import("goluwa/cli/pvars.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local fragments = {}
fragments.PASS_PATHS = {"goluwa/render3d/translucent/pass.lua"}
pvars.StartGroup("Rendering", "Translucency", {store = false})
fragments.deferred = pvars.Setup2{
	key = "r_translucent_deferred",
	friendly = "enabled",
	default = true,
	help = "translucent surfaces store their material per fragment and a compute pass lights them, so the lighting is compiled once instead of into every translucent material variant",
	callback = function(value, initial)
		if initial then return end

		import("goluwa/render3d/render3d.lua").ReloadPasses(fragments.PASS_PATHS)
	end,
}
pvars.EndGroup()
fragments.INITIAL_CAPACITY = 262144
fragments.NONE = 0xFFFFFFFF
-- header words: pixel, next, distance, transmittance, alpha, motion, flags, refraction (2), curvature, additive emission (2), tint, spare
fragments.HEADER_WORDS = 14
local TARGET_WORDS = {
	r8g8b8a8_unorm = 1,
	r16g16_unorm = 1,
	r16g16b16a16_unorm = 2,
	r16g16b16a16_sfloat = 2,
	b10g11r11_ufloat_pack32 = 2,
}
local target_offsets = {}

do
	local offset = fragments.HEADER_WORDS

	for i, target in ipairs(gbuffer_layout.targets) do
		target_offsets[i] = offset
		offset = offset + assert(TARGET_WORDS[target.format], "no fragment packing for " .. target.format)
	end

	fragments.WORDS = offset
end

local state = fragments.state or {capacity = fragments.INITIAL_CAPACITY, retired = {}}
fragments.state = state

local function create_buffer(size, host, label)
	return render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
		memory_property = host and {"host_visible", "host_coherent"} or {"device_local"},
		label = label,
	}
end

local function retire(buffer)
	if buffer then
		state.retired[#state.retired + 1] = {buffer = buffer, frame = render.frame_serial}
	end
end

-- before the translucent material pass: grow the pool if the last frames ran out, fit the heads to the screen
-- and reset the counter
function fragments.Prepare(cmd, width, height)
	for i = #state.retired, 1, -1 do
		if render.frame_serial - state.retired[i].frame > 8 then
			state.retired[i].buffer:Remove()
			table.remove(state.retired, i)
		end
	end

	if not state.counter then
		state.counter = create_buffer(8, true, "translucent fragment counter")
		state.counter_pointer = ffi.cast("uint32_t *", state.counter:Map())
		state.counter_pointer[0], state.counter_pointer[1] = 0, 0
	end

	local peak = state.counter_pointer[1]

	if peak > state.capacity or not state.records then
		state.capacity = math.max(state.capacity, peak * 2)
		state.counter_pointer[1] = 0
		retire(state.records)
		state.records = create_buffer(state.capacity * fragments.WORDS * 4, false, "translucent fragments")
	end

	if state.width ~= width or state.height ~= height then
		retire(state.heads)
		state.heads = create_buffer(width * height * 4, false, "translucent fragment heads")
		state.width, state.height = width, height
		cmd:FillBuffer(state.heads, 0, width * height * 4, fragments.NONE)
	end

	cmd:FillBuffer(state.counter, 0, 4, 0)
	cmd:PipelineBarrier{
		srcStage = {"transfer", "compute"},
		dstStage = {"fragment", "compute"},
		memoryBarrier = true,
	}
end

function fragments.GetCapacity()
	return state.capacity
end

function fragments.WriteBlock(block)
	block.fragment_records = state.records and state.records:GetDeviceAddress() or 0
	block.fragment_heads = state.heads and state.heads:GetDeviceAddress() or 0
	block.fragment_counter = state.counter and state.counter:GetDeviceAddress() or 0
	block.fragment_capacity = state.capacity
	block.fragment_width = state.width or 0
end

fragments.block = {
	{"fragment_records", "uint64_t"},
	{"fragment_heads", "uint64_t"},
	{"fragment_counter", "uint64_t"},
	{"fragment_capacity", "int"},
	{"fragment_width", "int"},
}
local PACK = {
	r8g8b8a8_unorm = {"packUnorm4x8(v)"},
	r16g16_unorm = {"packUnorm2x16(v.xy)"},
	r16g16b16a16_unorm = {"packUnorm2x16(v.xy)", "packUnorm2x16(v.zw)"},
	r16g16b16a16_sfloat = {"packHalf2x16(v.xy)", "packHalf2x16(v.zw)"},
	b10g11r11_ufloat_pack32 = {"packHalf2x16(v.xy)", "packHalf2x16(float2(v.z, 0.0))"},
}
local UNPACK = {
	r8g8b8a8_unorm = "unpackUnorm4x8ToFloat(w[o])",
	r16g16_unorm = "float4(unpackUnorm2x16ToFloat(w[o]), 0.0, 1.0)",
	r16g16b16a16_unorm = "float4(unpackUnorm2x16ToFloat(w[o]), unpackUnorm2x16ToFloat(w[o + 1]))",
	r16g16b16a16_sfloat = "float4(unpackHalf2x16ToFloat(w[o]), unpackHalf2x16ToFloat(w[o + 1]))",
	b10g11r11_ufloat_pack32 = "float4(unpackHalf2x16ToFloat(w[o]), unpackHalf2x16ToFloat(w[o + 1]).x, 1.0)",
}
local COMMON_GLSL = string.format(
	[[
	#define TF_NONE 0xFFFFFFFFu
	#define TF_WORDS %du
	struct TFWords_t { uint w[]; }; typealias TFWords = Ptr<TFWords_t>;
	struct TFCounter_t { uint count; uint peak; }; typealias TFCounter = Ptr<TFCounter_t>;
]],
	fragments.WORDS
)

-- the gbuffer's encoders write the fragment's Surface into these instead of render targets
function fragments.GetWriteGLSL(block_name)
	local out = {COMMON_GLSL}
	local SWIZZLE_TYPES = {"float", "float2", "float3", "float4"}

	for i, target in ipairs(gbuffer_layout.targets) do
		out[#out + 1] = string.format("static float4 tf_target_%d = float4(0.0);\n", i)

		for _, channel in ipairs(target.channels) do
			local swizzle = channel[2]
			out[#out + 1] = string.format(
				"void set_%s(%s v) { tf_target_%d.%s = v; }\n",
				channel[1],
				SWIZZLE_TYPES[#swizzle],
				i,
				swizzle
			)
		end
	end

	if gbuffer_layout.visibility then
		out[#out + 1] = "void set_visibility(uint4 v) {}\n"
	end

	out[#out + 1] = "uint tf_alloc(int2 pixel) {\n"
	out[#out + 1] = string.format(
		[[
		TFCounter counter = TFCounter(%s.fragment_counter);
		uint index = atomic_add(counter.count, 1u);
		atomic_max(counter.peak, index + 1u);

		if (index >= uint(%s.fragment_capacity)) return TF_NONE;

		TFWords heads = TFWords(%s.fragment_heads);
		uint next = atomic_exchange(heads.w[uint(pixel.y) * uint(%s.fragment_width) + uint(pixel.x)], index);
		TFWords w = TFWords(%s.fragment_records);
		uint o = index * TF_WORDS;
		w.w[o] = uint(pixel.x) | (uint(pixel.y) << 16u);
		w.w[o + 1u] = next;
		return index;
	}

	void tf_store(uint index, uint word, uint v) {
		TFWords(%s.fragment_records).w[index * TF_WORDS + word] = v;
	}

	void tf_store_targets(uint index) {
		TFWords w = TFWords(%s.fragment_records);
		uint o = index * TF_WORDS;
		float4 v;
]],
		block_name,
		block_name,
		block_name,
		block_name,
		block_name,
		block_name,
		block_name
	)

	for i, target in ipairs(gbuffer_layout.targets) do
		out[#out + 1] = string.format("\t\tv = tf_target_%d;\n", i)

		for k, expression in ipairs(PACK[target.format]) do
			out[#out + 1] = string.format("\t\tw.w[o + %du] = %s;\n", target_offsets[i] + k - 1, expression)
		end
	end

	out[#out + 1] = "\t}\n"
	return table.concat(out)
end

-- the gbuffer's decoders read a fragment record: a target is fetched at (record index, 0)
function fragments.GetReadGLSL(block_name)
	local block_fields = {}
	local block_values = {}

	for i, field in ipairs(gbuffer_layout.block) do
		local name = field[1]
		local value = -1

		for t, target in ipairs(gbuffer_layout.targets) do
			if name == target.texture .. "_tex" then value = t end
		end

		if value == -1 then
			for t, target in ipairs(gbuffer_layout.targets) do
				for _, channel in ipairs(target.channels) do
					if name == channel[1] .. "_tex" then value = t end
				end
			end
		end

		block_fields[i] = "int " .. name .. ";"
		block_values[i] = tostring(value)
	end

	local fetch = {
		COMMON_GLSL,
		"struct TFTargets { " .. table.concat(block_fields, " ") .. " };\n",
	}
	fetch[#fetch + 1] = "static const TFTargets tf_targets = TFTargets(" .. table.concat(block_values, ", ") .. ");\n"
	fetch[#fetch + 1] = "float4 tf_fetch(int target, int index) {\n"
	fetch[#fetch + 1] = string.format("\tTFWords tf = TFWords(%s.fragment_records);\n", block_name)

	for i, target in ipairs(gbuffer_layout.targets) do
		fetch[#fetch + 1] = string.format(
			"\tif (target == %d) { uint o = uint(index) * TF_WORDS + %du; return %s; }\n",
			i,
			target_offsets[i],
			UNPACK[target.format]:gsub("w%[", "tf.w[")
		)
	end

	fetch[#fetch + 1] = "\treturn float4(0.0);\n}\n"
	local decode = gbuffer_layout.GetDecodeGLSL("tf_targets")
	decode = decode:gsub("sample_texture%(TEXTURE%(tex%), uv%)", "tf_fetch(tex, int(uv.x))")
	decode = decode:gsub("fetch_texel%(TEXTURE%(tex%), pixel, 0%)", "tf_fetch(tex, pixel.x)")
	decode = decode:gsub(
		"int2 size = texture_size%(TEXTURE%(tex%), 0%);%s*return fetch_texel%(TEXTURE%(tex%), clamp%(int2%(uv %* float2%(size%)%), int2%(0%), size %- 1%), 0%);",
		"return tf_fetch(tex, int(uv.x));"
	)
	assert(
		not decode:find("TEXTURE%(tex%)"),
		"a gbuffer fetch was not redirected to the fragment records"
	)
	return table.concat(fetch) .. decode
end

return fragments
