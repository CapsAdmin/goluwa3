local ffi = require("ffi")
local Assembler = import("goluwa/moondust.lua")
local R = Assembler.Registers
local cpuid = {}
local registers = ffi.new("uint32_t[4]")
local query

function cpuid.Query(leaf, subleaf)
	if not query then
		local asm = Assembler()
		asm:push(R.rbx)
		asm:mov(R.eax, R.edi)
		asm:mov(R.ecx, R.esi)
		asm:mov(R.r8, R.rdx)
		asm:cpuid()
		asm:mov(R.r8:MemoryAddress(), R.eax)
		asm:mov(R.r8 + 4, R.ebx)
		asm:mov(R.r8 + 8, R.ecx)
		asm:mov(R.r8 + 12, R.edx)
		asm:pop(R.rbx)
		asm:ret()
		query = asm:Build("void (*)(uint32_t, uint32_t, uint32_t *)")
	end

	query(leaf, subleaf or 0, registers)
	return registers[0], registers[1], registers[2], registers[3]
end

local function register_string(...)
	local out = {}

	for i = 1, select("#", ...) do
		local value = select(i, ...)

		for byte = 0, 3 do
			list.insert(out, string.char(bit.band(bit.rshift(value, byte * 8), 0xFF)))
		end
	end

	return list.concat(out)
end

local function read_flags(features, value, names)
	for bit_pos, name in pairs(names) do
		if bit.band(value, bit.lshift(1, bit_pos)) ~= 0 then features[name] = true end
	end
end

local leaf1_edx = {
	[0] = "fpu",
	[1] = "vme",
	[2] = "de",
	[3] = "pse",
	[4] = "tsc",
	[5] = "msr",
	[6] = "pae",
	[7] = "mce",
	[8] = "cx8",
	[9] = "apic",
	[11] = "sep",
	[12] = "mtrr",
	[13] = "pge",
	[14] = "mca",
	[15] = "cmov",
	[16] = "pat",
	[17] = "pse36",
	[19] = "clfsh",
	[23] = "mmx",
	[24] = "fxsr",
	[25] = "sse",
	[26] = "sse2",
	[27] = "ss",
	[28] = "htt",
	[29] = "tm",
	[30] = "ia64",
	[31] = "pbe",
}
local leaf1_ecx = {
	[0] = "sse3",
	[1] = "pclmulqdq",
	[2] = "dtes64",
	[3] = "monitor",
	[4] = "ds_cpl",
	[5] = "vmx",
	[6] = "smx",
	[7] = "est",
	[8] = "tm2",
	[9] = "ssse3",
	[10] = "cnxt_id",
	[12] = "fma",
	[13] = "cmpxchg16b",
	[14] = "xtpr",
	[15] = "pdcm",
	[17] = "pcid",
	[18] = "dca",
	[19] = "sse4_1",
	[20] = "sse4_2",
	[21] = "x2apic",
	[22] = "movbe",
	[23] = "popcnt",
	[24] = "tsc_deadline",
	[25] = "aes",
	[26] = "xsave",
	[27] = "osxsave",
	[28] = "avx",
	[29] = "f16c",
	[30] = "rdrand",
}
local leaf7_ebx = {
	[0] = "fsgsbase",
	[1] = "ia32_tsc_adjust",
	[2] = "sgx",
	[3] = "bmi1",
	[4] = "hle",
	[5] = "avx2",
	[7] = "smep",
	[8] = "bmi2",
	[9] = "erms",
	[10] = "invpcid",
	[11] = "rtm",
	[12] = "pqm",
	[13] = "fpucs_fpuds",
	[14] = "mpx",
	[16] = "avx512f",
	[17] = "avx512dq",
	[18] = "rdseed",
	[19] = "adx",
	[20] = "smap",
	[21] = "avx512ifma",
	[23] = "clflushopt",
	[24] = "clwb",
	[26] = "avx512pf",
	[27] = "avx512er",
	[28] = "avx512cd",
	[29] = "sha",
	[30] = "avx512bw",
	[31] = "avx512vl",
}
local leaf7_ecx = {
	[0] = "prefetchwt1",
	[1] = "avx512vbmi",
	[2] = "umip",
	[3] = "pku",
	[4] = "ospke",
	[5] = "waitpkg",
	[6] = "avx512vbmi2",
	[8] = "gfni",
	[9] = "vaes",
	[10] = "vpclmulqdq",
	[11] = "avx512vnni",
	[12] = "avx512bitalg",
	[14] = "avx512vpopcntdq",
}
local cache_types = {[1] = "data", [2] = "instruction", [3] = "unified"}
local info

function cpuid.GetInfo()
	if info then return info end

	local max_leaf, vendor_b, vendor_c, vendor_d = cpuid.Query(0)
	local max_extended_leaf = cpuid.Query(0x80000000)
	info = {
		max_leaf = max_leaf,
		max_extended_leaf = max_extended_leaf,
		vendor = register_string(vendor_b, vendor_d, vendor_c),
		features = {},
		caches = {},
	}

	do
		local a, b, c, d = cpuid.Query(1)
		read_flags(info.features, d, leaf1_edx)
		read_flags(info.features, c, leaf1_ecx)
		local base_model = bit.rshift(bit.band(a, 0xF0), 4)
		local ext_model = bit.rshift(bit.band(a, 0xF0000), 16)
		info.family = bit.rshift(bit.band(a, 0xF00), 8) + bit.rshift(bit.band(a, 0xFF00000), 20)
		info.model = ext_model * 16 + base_model
		info.stepping = bit.band(a, 0xF)
		info.brand_id = bit.band(b, 0xFF)
		info.clflush_size = bit.rshift(bit.band(b, 0xFF00), 8) * 8
		info.logical_processors = bit.rshift(bit.band(b, 0xFF0000), 16)
		info.local_apic_id = bit.rshift(b, 24)
	end

	if max_leaf >= 7 then
		local _, b, c = cpuid.Query(7)
		read_flags(info.features, b, leaf7_ebx)
		read_flags(info.features, c, leaf7_ecx)
	end

	if max_leaf >= 6 then
		local a, b = cpuid.Query(6)
		info.power = {
			digital_thermal_sensor = bit.band(a, 1) ~= 0,
			turbo_boost = bit.band(a, 2) ~= 0,
			arat = bit.band(a, 4) ~= 0,
			pln = bit.band(a, 8) ~= 0,
			ecmd = bit.band(a, 16) ~= 0,
			ptm = bit.band(a, 32) ~= 0,
			hwp = bit.band(a, 64) ~= 0,
			hwp_notification = bit.band(a, 128) ~= 0,
			hwp_activity_window = bit.band(a, 256) ~= 0,
			hwp_energy_performance = bit.band(a, 512) ~= 0,
			hwp_package_level = bit.band(a, 1024) ~= 0,
			temperature_target = bit.rshift(bit.band(b, 0xFF0000), 16),
			interrupt_thresholds = bit.band(b, 0x0F),
		}
	end

	local cache_leaf

	if info.vendor == "AuthenticAMD" and max_extended_leaf >= 0x8000001D then
		cache_leaf = 0x8000001D
	elseif info.vendor ~= "AuthenticAMD" and max_leaf >= 4 then
		cache_leaf = 4
	end

	if cache_leaf then
		for subleaf = 0, 31 do
			local a, b, c = cpuid.Query(cache_leaf, subleaf)
			local cache_type = bit.band(a, 0x1F)

			if cache_type == 0 then break end

			local ways = bit.rshift(b, 22) + 1
			local partitions = bit.band(bit.rshift(b, 12), 0x3FF) + 1
			local line_size = bit.band(b, 0xFFF) + 1
			list.insert(
				info.caches,
				{
					level = bit.band(bit.rshift(a, 5), 0x7),
					type = cache_types[cache_type] or "unknown",
					ways = ways,
					line_size = line_size,
					size = ways * partitions * line_size * (c + 1),
				}
			)
		end
	end

	if max_extended_leaf >= 0x80000004 then
		local parts = {}

		for leaf = 0x80000002, 0x80000004 do
			list.insert(parts, register_string(cpuid.Query(leaf)))
		end

		info.brand = list.concat(parts):match("^[%z%s]*(.-)[%z%s]*$")
	end

	return info
end

return cpuid
