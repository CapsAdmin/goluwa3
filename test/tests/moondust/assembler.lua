local T = import("test/environment.lua")
local attest = import("goluwa/attest.lua")
local ffi = require("ffi")
local Assembler = import("goluwa/moondust.lua")
local memory = import("goluwa/bindings/memory.lua")
local cpuid = import("goluwa/moondust/cpuid.lua")
local R = Assembler.Registers

-- a test that runs what it assembles
local function test_code(name, cb)
	T.Test(
		name,
		ffi.arch == "x64" and
			cb or
			function()
				return T.Unavailable("x86-64 code only runs on x64")
			end
	)
end

local function fails(func, msg)
	attest.fails(func, msg:patternsafe())
end

local function emitted(info)
	local asm = Assembler()
	asm:EmitInstruction(info)
	return asm.code
end

local function bytes_equal(got, ...)
	local expected = {...}
	T(#got)["=="](#expected)

	for i = 1, #expected do
		T(got[i])["=="](expected[i])
	end
end

local test_values = {
	0ULL,
	42ULL,
	0xFFULL,
	0xFFFFULL,
	0xFFFFFFFFULL,
	0x7FFFFFFFFFFFFFFFLL,
	-1LL,
	0x1234567890ABCDEFULL,
	0x0F0F0F0F0F0F0F0FULL,
	0xF0F0F0F0F0F0F0F0ULL,
	0x8000000000000000ULL,
	0xFFFFFFFFFFFFFFFFULL,
}
local general_registers = {
	R.rax,
	R.rbx,
	R.rcx,
	R.rdx,
	R.rsi,
	R.rdi,
	R.r8,
	R.r9,
	R.r10,
	R.r11,
	R.r12,
	R.r13,
	R.r14,
	R.r15,
}

T.Test("moondust raw instructions", function()
	bytes_equal(emitted({opcode = {0x90}}), 0x90)
	bytes_equal(
		emitted{opcode = {0x89}, modrm = {mode = "direct", reg = 0, rm = 1}},
		0x89,
		0xC1
	)
	bytes_equal(
		emitted{opcode = {0x89}, modrm = {mode = "indirect8", reg = 0, rm = 1}, disp = 0x42},
		0x89,
		0x41,
		0x42
	)
	bytes_equal(
		emitted{
			opcode = {0x89},
			modrm = {mode = "indirect32", reg = 0, rm = 1},
			disp = 0x12345678,
		},
		0x89,
		0x81,
		0x78,
		0x56,
		0x34,
		0x12
	)
	bytes_equal(
		emitted{
			opcode = {0x89},
			modrm = {mode = "indirect", reg = 0, rm = 4},
			sib = {scale = 4, index = 2, base = 1},
		},
		0x89,
		0x04,
		0x91
	)
	bytes_equal(
		emitted{prefix = {"rex_w"}, opcode = {0x89}, modrm = {mode = "direct", reg = 0, rm = 1}},
		0x48,
		0x89,
		0xC1
	)
	bytes_equal(
		emitted{prefix = {"lock"}, opcode = {0x89}, modrm = {mode = "direct", reg = 0, rm = 1}},
		0xF0,
		0x89,
		0xC1
	)
	bytes_equal(
		emitted{
			prefix = {"lock", "rex_w"},
			opcode = {0x89},
			modrm = {mode = "direct", reg = 0, rm = 1},
		},
		0xF0,
		0x48,
		0x89,
		0xC1
	)
	bytes_equal(
		emitted{
			prefix = {"fs_segment_override"},
			opcode = {0x89},
			modrm = {mode = "direct", reg = 0, rm = 1},
		},
		0x64,
		0x89,
		0xC1
	)
	bytes_equal(
		emitted{
			prefix = {"rex_w"},
			opcode = {0x89},
			modrm = {mode = "indirect8", reg = 0, rm = 4},
			sib = {scale = 8, index = 3, base = 5},
			disp = 127,
		},
		0x48,
		0x89,
		0x44,
		0xDD,
		127
	)
	bytes_equal(
		emitted{
			prefix = {
				"rex_w",
				"lock",
				"cs_segment_override",
				"operand_size_override",
				"address_size_override",
			},
			opcode = {0x81},
			modrm = {mode = "indirect32", reg = 1, rm = 1},
			sib = {scale = 2, index = 0, base = 0},
			disp = 0,
		},
		0xF0,
		0x2E,
		0x66,
		0x67,
		0x48,
		0x81,
		0x89,
		0x40,
		0x00,
		0x00,
		0x00,
		0x00
	)

	fails(
		function()
			emitted{opcode = {0x89}, modrm = {mode = "invalid_mode", reg = 0, rm = 1}}
		end,
		"invalid ModR/M mode"
	)

	fails(
		function()
			emitted{opcode = {0x89}, modrm = {mode = "indirect8", reg = 0, rm = 1}, disp = 128}
		end,
		"8-bit number must be between -128 and 127"
	)

	fails(
		function()
			emitted{
				prefix = {"lock", "repne"},
				opcode = {0x89},
				modrm = {mode = "direct", reg = 0, rm = 1},
			}
		end,
		"cannot coexist with"
	)
end)

T.Test("moondust modrm and sib errors", function()
	local cases = {
		{{modrm = {mode = "indirect", reg = 0, rm = 4}}, "SIB required"},
		{{modrm = {mode = "indirect8", reg = 0, rm = 1}}, "8-bit displacement required"},
		{
			{modrm = {mode = "indirect32", reg = 0, rm = 1}},
			"32-bit displacement required",
		},
		{
			{modrm = {mode = "indirect", reg = 0, rm = 5}},
			"32-bit displacement required for rip-relative addressing",
		},
		{
			{
				modrm = {mode = "indirect", reg = 0, rm = 4},
				sib = {base = 5, index = 0, scale = 1},
			},
			"32-bit displacement required for displacement-only addressing",
		},
		{
			{
				modrm = {mode = "indirect", reg = 0, rm = 4},
				sib = {scale = 1, index = 4, base = 0},
			},
			"Cannot use RSP as SIB index register",
		},
		{
			{
				modrm = {mode = "indirect", reg = 0, rm = 4},
				sib = {scale = 3, index = 0, base = 0},
			},
			"Invalid scale value",
		},
		{
			{modrm = {mode = "indirect8", reg = 0, rm = 1}, disp = "invalid"},
			"Displacement must be a number",
		},
	}

	for _, case in ipairs(cases) do
		case[1].opcode = {0x89}

		fails(function()
			emitted(case[1])
		end, case[2])
	end

	fails(function()
		Assembler():mov(R.invalid_reg, R.rax)
	end, "Invalid register")

	fails(function()
		Assembler():mov(R.rax, R.rcx * 3)
	end, "Invalid scale value")
end)

T.Test("moondust register formatting", function()
	T(tostring(R.rax))["=="]("rax")
	T(tostring(R.rax:MemoryAddress()))["=="]("[rax]")
	T(tostring(R.rax * 1))["=="]("[rax*1]")
	T(tostring(R.rax * 8))["=="]("[rax*8]")
	T(tostring(R.rax + 0))["=="]("[rax + 0]")
	T(tostring(R.rax - 1))["=="]("[rax - 1]")
	T(tostring(R.rax + R.rbx))["=="]("[rax + rbx]")
	T(tostring(R.rax + R.rbx * 4 + 0x1))["=="]("[rax + rbx*4 + 1]")
	T(tostring((R.rsi + 4):Byte()))["=="]("byte [rsi + 4]")
	T(tostring(R.rdi + 8 + 8))["=="]("[rdi + 16]")
end)

T.Test("moondust disassemble", function()
	local asm = Assembler()
	asm:mov(R.rax, R.rbx + R.rcx * 4 - 0x20)
	asm:movsd(R.xmm0, R.rdi:MemoryAddress())
	asm:mov(R.rax, R(0x123456789abcdef0ULL))
	asm:sete(R.al)
	asm:ret()
	T(asm:Disassemble())["=="](
		"mov rax, [rbx+rcx*4-0x20]\nmovsd xmm0, [rdi]\nmov rax, [0x123456789abcdef0]\nsetz al\nret"
	)
	T(asm:GetHex())["contains"]("48 8B 44 8B E0")
end)

test_code("moondust cpuid", function()
	local info = cpuid.GetInfo()
	T(#info.vendor)["=="](12)
	T(info.features.sse2)["=="](true)
	T(info.family)[">"](0)
	T(#info.caches)[">"](0)

	for _, cache in ipairs(info.caches) do
		T(cache.size)[">"](0)
	end
end)

test_code("moondust syscall", function()
	if ffi.os ~= "Linux" then
		return T.Unavailable("syscall numbers are linux only")
	end

	ffi.cdef("int getpid(void);")
	local asm = Assembler()
	asm:mov(R.rax, 39)
	asm:syscall()
	asm:ret()
	T(asm:Build("int64_t (*)(void)")())["=="](ffi.cast("int64_t", ffi.C.getpid()))
end)

test_code("moondust call library function", function()
	local asm = Assembler()
	asm:sub(R.rsp, 8)
	asm:call(asm:Address(memory.GetSymbolAddress("labs")))
	asm:add(R.rsp, 8)
	asm:ret()
	T(asm:Build("int64_t (*)(int64_t)")(-5))["=="](5LL)
end)

test_code("moondust assemble with globals", function()
	local func = Assembler.Assemble(
		function()
			local values = ffi.new("int64_t[2]", 40, 2)
			mov(rcx, Address(values))
			mov(rax, rcx:MemoryAddress())
			add(rax, rcx + 8)
			jmp("done")
			mov(rax, 777)
			Label("done")
			ret()
		end,
		"int64_t (*)(void)"
	)
	collectgarbage()
	T(func())["=="](42LL)
end)

test_code("moondust mov imm to reg", function()
	for _, reg in ipairs(general_registers) do
		for _, val in ipairs(test_values) do
			local asm = Assembler()

			if reg.reg ~= "rax" then asm:push(reg) end

			asm:mov(reg, val)

			if reg.reg ~= "rax" then
				asm:mov(R.rax, reg)
				asm:pop(reg)
			end

			asm:ret()
			T(asm:Build("uint64_t (*)(void)")())["=="](val)
		end
	end
end)

test_code("moondust mov reg to reg", function()
	local val = 0x1234567890ABCDEFLL

	for _, src in ipairs(general_registers) do
		for _, dst in ipairs(general_registers) do
			local asm = Assembler()

			if src.reg ~= "rax" then asm:push(src) end

			if dst.reg ~= "rax" and dst ~= src then asm:push(dst) end

			asm:mov(src, val)
			asm:mov(dst, src)

			if dst.reg ~= "rax" then asm:mov(R.rax, dst) end

			if dst.reg ~= "rax" and dst ~= src then asm:pop(dst) end

			if src.reg ~= "rax" then asm:pop(src) end

			asm:ret()
			T(asm:Build("uint64_t (*)(void)")())["=="](ffi.cast("uint64_t", val))
		end
	end
end)

test_code("moondust mov through absolute addresses", function()
	for _, val in ipairs(test_values) do
		local mem = ffi.new("uint64_t[1]", 0)
		local asm = Assembler()
		asm:mov(R.rax, val)
		asm:mov(R(asm:Address(mem)), R.rax)
		asm:ret()
		asm:Build("void (*)(void)")()
		T(mem[0])["=="](val)
		mem[0] = val
		asm = Assembler()
		asm:mov(R.rax, R(asm:Address(mem)))
		asm:mov(R(asm:Address(mem)), R.rax)
		asm:mov(R.rax, R(asm:Address(mem)))
		asm:ret()
		T(asm:Build("uint64_t (*)(void)")())["=="](val)
		asm = Assembler()
		asm:mov(R.r9, R(asm:Address(mem)))
		asm:mov(R.rax, R.r9)
		asm:ret()
		T(asm:Build("uint64_t (*)(void)")())["=="](val)
	end
end)

test_code("moondust displacement and sib addressing", function()
	local mem = ffi.new("uint64_t[64]")
	local val = 0x1234567890ABCDEFULL

	for _, disp in ipairs{0, 8, -8, 24, -24, 120, -120, 240, -240} do
		local asm = Assembler()
		asm:mov(R.rcx, asm:Address(mem) + 32 * 8)
		asm:mov(R.rax, val)
		asm:mov(R.rcx + disp, R.rax)
		asm:mov(R.rax, R.rcx + disp)
		asm:ret()
		T(asm:Build("uint64_t (*)(void)")())["=="](val)
	end

	for _, scale in ipairs{1, 2, 4, 8} do
		local asm = Assembler()
		asm:mov(R.rcx, asm:Address(mem))
		asm:mov(R.rdx, 1)
		asm:mov(R.rax, val)
		asm:mov(R.rcx + R.rdx * scale, R.rax)
		asm:mov(R.rax, R.rcx + R.rdx * scale)
		asm:ret()
		T(asm:Build("uint64_t (*)(void)")())["=="](val)
	end
end)

test_code("moondust jumps", function()
	local asm = Assembler()
	asm:xor(R.rax, R.rax)
	asm:Jump("skip")
	asm:mov(R.rax, 1)
	asm:Label("skip")
	asm:ret()
	T(asm:Build("uint64_t (*)(void)")())["=="](0ULL)
	asm = Assembler()
	asm:mov(R.rax, 5)
	asm:cmp(R.rax, 5)
	asm:Jump("not_equal", "~=")
	asm:mov(R.rax, 1)
	asm:Jump("end")
	asm:Label("not_equal")
	asm:mov(R.rax, 0)
	asm:Label("end")
	asm:ret()
	T(asm:Build("uint64_t (*)(void)")())["=="](1ULL)
	asm = Assembler()
	asm:mov(R.rax, 0)
	asm:Jump("middle")
	asm:mov(R.rax, 1)
	asm:Jump("end")
	asm:Label("middle")
	asm:mov(R.rax, 2)
	asm:Jump("end")
	asm:Label("end")
	asm:ret()
	T(asm:Build("uint64_t (*)(void)")())["=="](2ULL)
	asm = Assembler()
	asm:mov(R.rax, 0)
	asm:mov(R.rcx, 5)
	asm:Label("loop")
	asm:inc(R.rax)
	asm:dec(R.rcx)
	asm:cmp(R.rcx, 0)
	asm:Jump("loop", ">")
	asm:ret()
	T(asm:Build("uint64_t (*)(void)")())["=="](5ULL)
	asm = Assembler()
	asm:mov(R.rax, 0)
	asm:mov(R.rcx, 3)
	asm:Jump("start")
	asm:Label("loop")
	asm:inc(R.rax)
	asm:dec(R.rcx)
	asm:Label("start")
	asm:cmp(R.rcx, 0)
	asm:Jump("loop", ">")
	asm:ret()
	T(asm:Build("uint64_t (*)(void)")())["=="](3ULL)

	fails(
		function()
			local asm = Assembler()
			asm:Jump("undefined")
			asm:ret()
			asm:Build()
		end,
		"Undefined label: undefined"
	)

	fails(
		function()
			local asm = Assembler()
			asm:Label("same")
			asm:Label("same")
		end,
		"Label 'same' already defined"
	)
end)

T.Test("moondust breakpoints", function()
	if ffi.os ~= "Linux" or ffi.arch ~= "x64" then
		return T.Unavailable("breakpoints are only supported on x64 linux")
	end

	local asm = Assembler()
	local seen = {}

	local function record()
		asm:Debug(function(state)
			list.insert(seen, state.r15)
		end)
	end

	record()
	asm:push(R.r15)
	asm:mov(R.r15, 2)
	record()
	asm:mov(R.r15, 3)
	record()
	asm:pop(R.r15)
	record()
	asm:ret()
	local func = asm:Build("void (*)(void)")
	func()
	func()
	T(#seen)["=="](8)

	for i = 0, 1 do
		T(seen[i * 4 + 2])["=="](2ULL)
		T(seen[i * 4 + 3])["=="](3ULL)
		T(seen[i * 4 + 4])["=="](seen[i * 4 + 1])
	end
end)

test_code("moondust basic operations", function()
	local asm = Assembler()
	local results = {}

	local function record(name)
		asm:Debug(function(state)
			results[name] = state.rax
		end)
	end

	asm:mov(R.rax, 0)
	asm:inc(R.rax)
	record("inc")
	asm:dec(R.rax)
	record("dec")
	asm:add(R.rax, 1)
	record("add")
	asm:sub(R.rax, 1)
	record("sub")
	asm:add(R.rax, 2)
	asm:mov(R.rcx, 2)
	asm:mul(R.rcx)
	record("mul")
	asm:xor(R.rax, R.rax)
	asm:add(R.rax, 1000)
	record("add 1000")
	asm:mov(R.rax, 5)
	asm:xor(R.rax, 3)
	record("xor imm")
	asm:mov(R.rax, 0x12345678)
	asm:xor(R.rax, 0x11111111)
	record("xor imm32")
	asm:mov(R.rax, -1)
	asm:xor(R.rax, R.rax)
	record("xor self")
	asm:ret()
	asm:Build("void (*)(void)")()
	T(results["inc"])["=="](1ULL)
	T(results["dec"])["=="](0ULL)
	T(results["add"])["=="](1ULL)
	T(results["sub"])["=="](0ULL)
	T(results["mul"])["=="](4ULL)
	T(results["add 1000"])["=="](1000ULL)
	T(results["xor imm"])["=="](6ULL)
	T(results["xor imm32"])["=="](0x03254769ULL)
	T(results["xor self"])["=="](0ULL)
end)

test_code("moondust xor with memory", function()
	local mem = ffi.new("uint64_t[3]", 12, 15, 255)
	local asm = Assembler()
	asm:mov(R.rax, 5)
	asm:xor(R.rax, R(asm:Address(mem)))
	asm:mov(R.rcx, 8)
	asm:xor(R(asm:Address(mem + 1)), R.rcx)
	asm:xor(R(asm:Address(mem + 2)), 170)
	asm:ret()
	T(asm:Build("uint64_t (*)(void)")())["=="](9ULL)
	T(mem[1])["=="](7ULL)
	T(mem[2])["=="](85ULL)
end)

test_code("moondust sse vec3 length", function()
	local x, y, z = 10.5, 23, 123
	local input = ffi.new("double[3]", x, y, z)
	local output = ffi.new("double[1]", 0)
	local asm = Assembler()
	asm:movsd(R.xmm0, R(asm:Address(input + 0)))
	asm:movsd(R.xmm1, R(asm:Address(input + 1)))
	asm:movsd(R.xmm2, R(asm:Address(input + 2)))
	asm:mulsd(R.xmm0, R.xmm0)
	asm:mulsd(R.xmm1, R.xmm1)
	asm:mulsd(R.xmm2, R.xmm2)
	asm:addsd(R.xmm0, R.xmm1)
	asm:addsd(R.xmm0, R.xmm2)
	asm:sqrtsd(R.xmm0, R.xmm0)
	asm:movsd(R(asm:Address(output)), R.xmm0)
	asm:ret()
	asm:Build("void (*)(void)")()
	T(output[0])["=="](math.sqrt(x * x + y * y + z * z))
end)

test_code("moondust sse arguments and return values", function()
	local asm = Assembler()
	asm:subsd(R.xmm0, R.xmm1)
	asm:cvtsi2sd(R.xmm1, R.rdi)
	asm:divsd(R.xmm0, R.xmm1)
	asm:ret()
	T(asm:Build("double (*)(double, double, int64_t)")(10, 4, 3))["=="](2)
	asm = Assembler()
	asm:movq(R.rax, R.xmm0)
	asm:movq(R.xmm8, R.rax)
	asm:cvttsd2si(R.rax, R.xmm8)
	asm:ret()
	T(asm:Build("int64_t (*)(double)")(-7.9))["=="](-7LL)
end)

T.Test("moondust simd register validation", function()
	fails(
		function()
			Assembler():mov(R.rax, R.xmm0)
		end,
		"simd registers cannot be used with this instruction"
	)

	fails(
		function()
			Assembler():mov(R.rax, R.xmm0 + 8)
		end,
		"only 32 and 64-bit general purpose registers can be used for addressing"
	)

	fails(function()
		Assembler():movsd(R.xmm0, R.rax)
	end, "is not a valid combination")
end)

test_code("moondust byte registers and sized memory operands", function()
	local buf = ffi.new("uint8_t[8]", 250)
	local wide = ffi.new("uint64_t[1]", 0xFFFFFFFFULL)
	local asm = Assembler()
	asm:mov(R.rdi, asm:Address(buf))
	asm:mov(R.sil, 0x41)
	asm:mov(R.rdi + 1, R.sil)
	asm:mov(R.r9b, 0x42)
	asm:mov(R.rdi + 2, R.r9b)
	asm:mov((R.rdi + 3):Byte(), 0x43)
	asm:add(R.rdi:Byte(), 10)
	asm:mov(R.rsi, asm:Address(wide))
	asm:add(R.rsi:Dword(), 1)
	asm:mov(R.al, R.rdi + 2)
	asm:ret()
	T(asm:Build("uint8_t (*)(void)")())["=="](0x42)
	T(buf[0])["=="](4)
	T(buf[1])["=="](0x41)
	T(buf[3])["=="](0x43)
	T(wide[0])["=="](0ULL)
end)

test_code("moondust imul forms", function()
	local asm = Assembler()
	asm:mov(R.rax, R.rdi)
	asm:imul(R.rax, R.rsi)
	asm:imul(R.rax, R.rax, 416)
	asm:imul(R.rax, R.rax, -3)
	asm:ret()
	T(asm:Build("int64_t (*)(int64_t, int64_t)")(7, 11))["=="](-96096LL)
	asm = Assembler()
	asm:mov(R.rax, R.rdi)
	asm:imul(R.rsi)
	asm:ret()
	T(asm:Build("int64_t (*)(int64_t, int64_t)")(-6, 7))["=="](-42LL)

	fails(
		function()
			Assembler():imul(R.al, R.cl)
		end,
		"imul needs a 32 or 64-bit destination register"
	)
end)

test_code("moondust shift by cl", function()
	local asm = Assembler()
	asm:mov(R.rax, 3)
	asm:mov(R.cl, 4)
	asm:shl(R.rax, R.cl)
	asm:ret()
	T(asm:Build("uint64_t (*)(void)")())["=="](48ULL)
end)

T.Test("moondust operand size validation", function()
	fails(function()
		Assembler():mov(R.rax, R.ecx)
	end, "operand size mismatch")

	fails(
		function()
			Assembler():mov(R.eax, (R.rsi + 4):Byte())
		end,
		"operand size mismatch"
	)

	fails(
		function()
			Assembler():inc(R.rsi:Word())
		end,
		"16-bit operations are not supported"
	)

	fails(function()
		Assembler():push(R.eax)
	end, "only 64-bit registers can be used")

	fails(function()
		Assembler():mov(R.al, 300)
	end, "does not fit in a byte")

	fails(
		function()
			Assembler():shl(R.rax, R.rcx)
		end,
		"shift count must be an immediate or cl"
	)
end)

test_code("moondust zero and sign extension", function()
	local data = ffi.new("int8_t[4]", -2)
	local words = ffi.new("int16_t[1]", -300)
	local asm = Assembler()
	asm:mov(R.rdi, asm:Address(data))
	asm:mov(R.rsi, asm:Address(words))
	asm:movzx(R.rax, R.rdi:Byte())
	asm:movsx(R.rcx, R.rdi:Byte())
	asm:add(R.rax, R.rcx)
	asm:movsx(R.rcx, R.rsi:Word())
	asm:add(R.rax, R.rcx)
	asm:mov(R.edx, -1, true)
	asm:movsxd(R.rdx, R.edx)
	asm:add(R.rax, R.rdx)
	asm:ret()
	T(asm:Build("int64_t (*)(void)")())["=="](254LL - 2 - 300 - 1)

	fails(
		function()
			Assembler():movzx(R.eax, R.rdi:MemoryAddress())
		end,
		"needs a sized memory operand"
	)

	fails(function()
		Assembler():movzx(R.eax, R.ecx)
	end, "is not a valid combination")
end)

test_code("moondust condition codes", function()
	local values = {-5LL, -1LL, 0LL, 1LL, 7LL, 0x7FFFFFFFFFFFFFFFLL}
	local conditions = {
		l = {
			false,
			function(a, b)
				return a < b
			end,
		},
		ge = {
			false,
			function(a, b)
				return a >= b
			end,
		},
		le = {
			false,
			function(a, b)
				return a <= b
			end,
		},
		g = {
			false,
			function(a, b)
				return a > b
			end,
		},
		e = {
			false,
			function(a, b)
				return a == b
			end,
		},
		ne = {
			false,
			function(a, b)
				return a ~= b
			end,
		},
		b = {
			true,
			function(a, b)
				return a < b
			end,
		},
		ae = {
			true,
			function(a, b)
				return a >= b
			end,
		},
		be = {
			true,
			function(a, b)
				return a <= b
			end,
		},
		a = {
			true,
			function(a, b)
				return a > b
			end,
		},
	}

	for cc, condition in pairs(conditions) do
		local unsigned, predicate = condition[1], condition[2]
		local asm = Assembler()
		asm:cmp(R.rdi, R.rsi)
		asm["set" .. cc](asm, R.al)
		asm:movzx(R.eax, R.al)
		asm:ret()
		local set = asm:Build("int64_t (*)(int64_t, int64_t)")
		asm = Assembler()
		asm:xor(R.eax, R.eax)
		asm:mov(R.ecx, 1)
		asm:cmp(R.rdi, R.rsi)
		asm["cmov" .. cc](asm, R.eax, R.ecx)
		asm:ret()
		local cmov = asm:Build("int64_t (*)(int64_t, int64_t)")
		asm = Assembler()
		asm:mov(R.eax, 1)
		asm:cmp(R.rdi, R.rsi)
		asm["j" .. cc](asm, "taken")
		asm:xor(R.eax, R.eax)
		asm:Label("taken")
		asm:ret()
		local jump = asm:Build("int64_t (*)(int64_t, int64_t)")

		for _, a in ipairs(values) do
			for _, b in ipairs(values) do
				local x, y = a, b

				if unsigned then x, y = ffi.cast("uint64_t", a), ffi.cast("uint64_t", b) end

				local expected = predicate(x, y) and 1LL or 0LL
				T(set(a, b))["=="](expected)
				T(cmov(a, b))["=="](expected)
				T(jump(a, b))["=="](expected)
			end
		end
	end
end)
