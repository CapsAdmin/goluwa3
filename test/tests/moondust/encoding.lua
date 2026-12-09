local T = import("test/environment.lua")
local Assembler = import("goluwa/moondust.lua")
local R = Assembler.Registers

local function disp_text(disp)
	return (disp < 0 and "-" or "+") .. ("0x%x"):format(math.abs(disp))
end

-- mod 00 with rbp/r13 as base means rip relative or no base, so they always carry a displacement
local function mem_text(base, index, scale, disp)
	local str = "[" .. base

	if index then
		str = str .. "+" .. index .. (scale == 1 and "" or "*" .. scale)
	end

	if disp and disp ~= 0 then
		str = str .. disp_text(disp)
	elseif base == "rbp" or base == "r13" then
		str = str .. "+0x0"
	end

	return str .. "]"
end

local function mem_operand(base, index, scale, disp)
	local op = R[base]

	if index then op = op + R[index] * scale end

	if disp then
		op = op + disp
	elseif not index then
		op = op:MemoryAddress()
	end

	return op
end

local function imm8_text(n)
	return (n < 0 and "-" or "+") .. ("0x%02x"):format(math.abs(n))
end

local function imm_text(n)
	return ("0x%x"):format(n)
end

local function alu_imm_text(n)
	if n >= -128 and n <= 127 then return imm8_text(n) end

	return imm_text(n)
end

local function collect_cases()
	local cases = {}

	local function add(text, func)
		list.insert(cases, {text = text, func = func})
	end

	local r64 = {
		"rax",
		"rcx",
		"rdx",
		"rbx",
		"rsp",
		"rbp",
		"rsi",
		"rdi",
		"r8",
		"r9",
		"r10",
		"r11",
		"r12",
		"r13",
		"r14",
		"r15",
	}
	local r32 = {"eax", "ecx", "ebx", "esp", "ebp", "r8d", "r12d", "r13d", "r15d"}
	local alu = {
		add = "add",
		sub = "sub",
		cmp = "cmp",
		xor = "xor",
		["and"] = "and_",
		["or"] = "or_",
	}
	local unary = {inc = "inc", dec = "dec", neg = "neg", ["not"] = "not_"}
	local mems = {}

	for _, b in ipairs(r64) do
		for _, d in ipairs{false, 0, 8, -8, 1000} do
			list.insert(mems, {b, nil, nil, d or nil})
		end

		for _, i in ipairs{"rax", "r9", "rbp", "r13"} do
			list.insert(mems, {b, i, 4, nil})
			list.insert(mems, {b, i, 2, 16})
		end
	end

	for _, a in ipairs(r64) do
		for _, b in ipairs(r64) do
			add("mov " .. a .. ", " .. b, function(x)
				x:mov(R[a], R[b])
			end)

			add("add " .. a .. ", " .. b, function(x)
				x:add(R[a], R[b])
			end)
		end
	end

	for _, a in ipairs(r32) do
		for _, b in ipairs(r32) do
			add("mov " .. a .. ", " .. b, function(x)
				x:mov(R[a], R[b])
			end)
		end
	end

	for _, r in ipairs(r64) do
		for op, method in pairs(unary) do
			add(op .. " " .. r, function(x)
				x[method](x, R[r])
			end)
		end

		for _, op in ipairs{"push", "pop", "mul", "imul", "div", "idiv", "call", "jmp"} do
			add(op .. " " .. r, function(x)
				x[op](x, R[r])
			end)
		end

		for op, method in pairs(alu) do
			add(op .. " " .. r .. ", " .. imm8_text(10), function(x)
				x[method](x, R[r], 10)
			end)

			add(op .. " " .. r .. ", " .. imm_text(1000), function(x)
				x[method](x, R[r], 1000)
			end)
		end

		for _, op in ipairs{"shl", "shr", "sar", "rol", "ror"} do
			add(op .. " " .. r .. ", 1", function(x)
				x[op](x, R[r], 1)
			end)

			add(op .. " " .. r .. ", 0x05", function(x)
				x[op](x, R[r], 5)
			end)
		end

		for _, mm in ipairs(mems) do
			local text = mem_text(unpack(mm, 1, 4))

			add("mov " .. r .. ", " .. text, function(x)
				x:mov(R[r], mem_operand(unpack(mm, 1, 4)))
			end)

			add("mov " .. text .. ", " .. r, function(x)
				x:mov(mem_operand(unpack(mm, 1, 4)), R[r])
			end)

			add("lea " .. r .. ", " .. text, function(x)
				x:lea(R[r], mem_operand(unpack(mm, 1, 4)))
			end)
		end

		add("add [r13+r9*8+0x10], " .. r, function(x)
			x:add(R.r13 + R.r9 * 8 + 16, R[r])
		end)

		add("sub " .. r .. ", [rbp-0x8]", function(x)
			x:sub(R[r], R.rbp - 8)
		end)

		add("mov " .. r .. ", [rip+0x40]", function(x)
			x:mov(R[r], R.rip + 64)
		end)
	end

	for _, mm in ipairs(mems) do
		local text = mem_text(unpack(mm, 1, 4))

		add("mov eax, " .. text, function(x)
			x:mov(R.eax, mem_operand(unpack(mm, 1, 4)))
		end)

		add("mov r9d, " .. text, function(x)
			x:mov(R.r9d, mem_operand(unpack(mm, 1, 4)))
		end)
	end

	for _, pair in ipairs({{"rax", "rcx"}, {"r9", "r12"}, {"eax", "ecx"}, {"r15", "rsp"}}) do
		add("imul " .. pair[1] .. ", " .. pair[2], function(x)
			x:imul(R[pair[1]], R[pair[2]])
		end)
		add("imul " .. pair[1] .. ", " .. pair[2] .. ", +0x08", function(x)
			x:imul(R[pair[1]], R[pair[2]], 8)
		end)
		add("imul " .. pair[1] .. ", " .. pair[2] .. ", 0x1a0", function(x)
			x:imul(R[pair[1]], R[pair[2]], 416)
		end)
	end

	add("imul rax, [r13+rax*4+0x10]", function(x)
		x:imul(R.rax, R.r13 + R.rax * 4 + 16)
	end)
	add("imul rax, [rbp+0x8], 0x3e8", function(x)
		x:imul(R.rax, R.rbp + 8, 1000)
	end)
	add("call [r12+0x8]", function(x)
		x:call(R.r12 + 8)
	end)

	add("mov qword [rbp-0x10], -0x5", function(x)
		x:mov(R.rbp - 16, -5)
	end)

	add("add qword [rsp], 0x3e8", function(x)
		x:add(R.rsp:MemoryAddress(), 1000)
	end)

	add("inc qword [r8]", function(x)
		x:inc(R.r8:MemoryAddress())
	end)

	local xmms = {"xmm0", "xmm1", "xmm7", "xmm8", "xmm15"}
	local sse_mems = {{"rax"}, {"r12", nil, nil, 8}, {"rbp", "r9", 8, -16}, {"r13", "rax", 2}}

	for _, a in ipairs(xmms) do
		for _, b in ipairs(xmms) do
			for _, op in ipairs{
				"addss",
				"addsd",
				"addps",
				"addpd",
				"mulsd",
				"subsd",
				"divsd",
				"sqrtsd",
				"minsd",
				"maxps",
				"xorps",
				"andpd",
				"ucomisd",
				"comiss",
				"cvtss2sd",
				"cvtsd2ss",
				"unpcklps",
				"movss",
				"movsd",
				"movaps",
				"movupd",
				"movdqu",
				"movdqa",
				"movq",
			} do
				add(op .. " " .. a .. ", " .. b, function(x)
					x[op](x, R[a], R[b])
				end)
			end
		end

		for _, mm in ipairs(sse_mems) do
			local text = mem_text(unpack(mm, 1, 4))

			for _, op in ipairs{
				"addsd",
				"mulps",
				"sqrtss",
				"ucomisd",
				"cvtss2sd",
				"movsd",
				"movss",
				"movaps",
				"movdqu",
				"movq",
				"movd",
			} do
				add(op .. " " .. a .. ", " .. text, function(x)
					x[op](x, R[a], mem_operand(unpack(mm, 1, 4)))
				end)
			end

			for _, op in ipairs{"movsd", "movss", "movaps", "movupd", "movdqa", "movq", "movd"} do
				add(op .. " " .. text .. ", " .. a, function(x)
					x[op](x, mem_operand(unpack(mm, 1, 4)), R[a])
				end)
			end

			add("cvtsi2sd " .. a .. ", dword " .. text, function(x)
				x:cvtsi2sd(R[a], mem_operand(unpack(mm, 1, 4)))
			end)

			add("cvtsi2sd " .. a .. ", qword " .. text, function(x)
				x:cvtsi2sd(R[a], mem_operand(unpack(mm, 1, 4)):Qword())
			end)

			add("cvttsd2si rax, " .. text, function(x)
				x:cvttsd2si(R.rax, mem_operand(unpack(mm, 1, 4)))
			end)
		end

		for _, r in ipairs{"rax", "r9", "eax", "r12d"} do
			local op = R[r].bits == 64 and "movq" or "movd"

			add(op .. " " .. a .. ", " .. r, function(x)
				x[op](x, R[a], R[r])
			end)

			add(op .. " " .. r .. ", " .. a, function(x)
				x[op](x, R[r], R[a])
			end)

			for _, op in ipairs({"cvtsi2sd", "cvtsi2ss"}) do
				add(op .. " " .. a .. ", " .. r, function(x)
					x[op](x, R[a], R[r])
				end)
			end

			for _, op in ipairs{"cvttsd2si", "cvttss2si", "cvtsd2si", "cvtss2si"} do
				add(op .. " " .. r .. ", " .. a, function(x)
					x[op](x, R[r], R[a])
				end)
			end
		end
	end

	local r8 = {
		"al",
		"cl",
		"dl",
		"bl",
		"spl",
		"bpl",
		"sil",
		"dil",
		"r8b",
		"r12b",
		"r13b",
		"r15b",
	}
	local sized_mems = {
		{"rax"},
		{"rsp", nil, nil, 8},
		{"rbp", "r9", 8, -16},
		{"r13", "rax", 2},
		{"r12", "r12", 4, 1000},
	}

	for _, a in ipairs(r8) do
		for _, b in ipairs(r8) do
			for _, op in ipairs({"mov", "add", "cmp"}) do
				add(op .. " " .. a .. ", " .. b, function(x)
					x[op](x, R[a], R[b])
				end)
			end
		end

		add("mov " .. a .. ", 0xc8", function(x)
			x:mov(R[a], 200)
		end)

		add("mov " .. a .. ", 0xff", function(x)
			x:mov(R[a], -1)
		end)

		for op, method in pairs(alu) do
			add(op .. " " .. a .. ", 0xa", function(x)
				x[method](x, R[a], 10)
			end)

			add(op .. " " .. a .. ", 0xff", function(x)
				x[method](x, R[a], 255)
			end)
		end

		for op, method in pairs(unary) do
			add(op .. " " .. a, function(x)
				x[method](x, R[a])
			end)
		end

		for _, op in ipairs({"mul", "div"}) do
			add(op .. " " .. a, function(x)
				x[op](x, R[a])
			end)
		end

		for _, op in ipairs({"shl", "shr", "sar"}) do
			add(op .. " " .. a .. ", 1", function(x)
				x[op](x, R[a], 1)
			end)

			add(op .. " " .. a .. ", 0x03", function(x)
				x[op](x, R[a], 3)
			end)

			add(op .. " " .. a .. ", cl", function(x)
				x[op](x, R[a], R.cl)
			end)
		end

		for _, mm in ipairs(sized_mems) do
			local text = mem_text(unpack(mm, 1, 4))

			add("mov " .. text .. ", " .. a, function(x)
				x:mov(mem_operand(unpack(mm, 1, 4)), R[a])
			end)

			add("mov " .. a .. ", " .. text, function(x)
				x:mov(R[a], mem_operand(unpack(mm, 1, 4)))
			end)

			add("add " .. a .. ", " .. text, function(x)
				x:add(R[a], mem_operand(unpack(mm, 1, 4)):Byte())
			end)
		end
	end

	for _, r in ipairs({"rax", "r9", "rsp"}) do
		for _, op in ipairs({"shl", "sar", "rol"}) do
			add(op .. " " .. r .. ", cl", function(x)
				x[op](x, R[r], R.cl)
			end)
		end
	end

	for _, mm in ipairs(sized_mems) do
		local text = mem_text(unpack(mm, 1, 4))

		local function m()
			return mem_operand(unpack(mm, 1, 4))
		end

		for name, method in pairs{byte = "Byte", dword = "Dword", qword = "Qword"} do
			local sized = name .. " " .. text
			local small_imm = name == "byte" and imm_text

			add("mov " .. sized .. ", 0x64", function(x)
				x:mov(m()[method](m()), 100)
			end)

			add("add " .. sized .. ", " .. (small_imm or imm8_text)(100), function(x)
				x:add(m()[method](m()), 100)
			end)

			add("cmp " .. sized .. ", " .. (name == "byte" and "0xfb" or imm8_text(-5)), function(x)
				x:cmp(m()[method](m()), -5)
			end)

			add("inc " .. sized, function(x)
				x:inc(m()[method](m()))
			end)

			add("neg " .. sized, function(x)
				x:neg(m()[method](m()))
			end)

			add("shl " .. sized .. ", cl", function(x)
				x:shl(m()[method](m()), R.cl)
			end)

			add("shr " .. sized .. ", 0x04", function(x)
				x:shr(m()[method](m()), 4)
			end)
		end

		add("add dword " .. text .. ", " .. alu_imm_text(1000), function(x)
			x:add(m():Dword(), 1000)
		end)

		add("mov ecx, " .. text, function(x)
			x:mov(R.ecx, m():Dword())
		end)

		add("lea eax, " .. text, function(x)
			x:lea(R.eax, m())
		end)
	end

	for _, d in ipairs{"eax", "r9d", "rax", "rsp", "r15"} do
		local wide = R[d].bits == 64

		for _, b in ipairs({"al", "sil", "r12b"}) do
			add("movzx " .. d .. ", " .. b, function(x)
				x:movzx(R[d], R[b])
			end)

			add("movsx " .. d .. ", " .. b, function(x)
				x:movsx(R[d], R[b])
			end)
		end

		for _, mm in ipairs(sized_mems) do
			local text = mem_text(unpack(mm, 1, 4))

			local function m()
				return mem_operand(unpack(mm, 1, 4))
			end

			for _, op in ipairs({"movzx", "movsx"}) do
				add(op .. " " .. d .. ", byte " .. text, function(x)
					x[op](x, R[d], m():Byte())
				end)

				add(op .. " " .. d .. ", word " .. text, function(x)
					x[op](x, R[d], m():Word())
				end)
			end

			if wide then
				add("movsxd " .. d .. ", dword " .. text, function(x)
					x:movsxd(R[d], m():Dword())
				end)
			end
		end

		if wide then
			add("movsxd " .. d .. ", ecx", function(x)
				x:movsx(R[d], R.ecx)
			end)

			add("movsxd " .. d .. ", r13d", function(x)
				x:movsx(R[d], R.r13d)
			end)
		end
	end

	-- the disassembler prints one name for each condition code
	local condition_names = {
		o = "o",
		no = "no",
		b = "b",
		ae = "nb",
		e = "z",
		ne = "nz",
		be = "be",
		a = "a",
		s = "s",
		ns = "ns",
		p = "pe",
		np = "po",
		l = "l",
		ge = "ge",
		le = "le",
		g = "g",
	}

	for cc, name in pairs(condition_names) do
		for _, r in ipairs({"al", "dil", "r10b"}) do
			add("set" .. name .. " " .. r, function(x)
				x["set" .. cc](x, R[r])
			end)
		end

		add("set" .. name .. " byte [r12+0x8]", function(x)
			x["set" .. cc](x, R.r12 + 8)
		end)

		for _, pair in ipairs{{"eax", "ecx"}, {"rax", "r9"}, {"r15", "rsp"}} do
			add("cmov" .. name .. " " .. pair[1] .. ", " .. pair[2], function(x)
				x["cmov" .. cc](x, R[pair[1]], R[pair[2]])
			end)
		end

		add("cmov" .. name .. " rdx, [rbp-0x8]", function(x)
			x["cmov" .. cc](x, R.rdx, R.rbp - 8)
		end)
	end

	add("mov [eax+0x4], ecx", function(x)
		x:mov(R.eax + 4, R.ecx)
	end)

	add("mov rax, [r12*4+0x100]", function(x)
		x:mov(R.rax, R.r12 * 4 + 256)
	end)

	add("lea rax, [r12+r12*2]", function(x)
		x:lea(R.rax, R.r12 + R.r12 * 2)
	end)

	add("push 0x539", function(x)
		x:push(1337)
	end)

	add("syscall", function(x)
		x:syscall()
	end)

	add("cpuid", function(x)
		x:cpuid()
	end)

	add("nop", function(x)
		x:nop()
	end)

	add("ret", function(x)
		x:ret()
	end)

	add("int3", function(x)
		x:int3()
	end)

	add("mov eax, 0xffffffff", function(x)
		x:mov(R.eax, -1, true)
	end)

	add("mov rax, 0x1122334455667788", function(x)
		x:mov(R.rax, 0x1122334455667788ULL)
	end)

	add("mov rbx, 0x123456789abcdef0\nmov rbx, [rbx]", function(x)
		x:mov(R.rbx, R(0x123456789abcdef0ULL))
	end)

	add("push r11\nmov r11, 0x123456789abcdef0\nmov [r11], rbx\npop r11", function(x)
		x:mov(R(0x123456789abcdef0ULL), R.rbx)
	end)

	add("mov rax, [0x123456789abcdef0]", function(x)
		x:mov(R.rax, R(0x123456789abcdef0ULL))
	end)

	add("mov [0x123456789abcdef0], rax", function(x)
		x:mov(R(0x123456789abcdef0ULL), R.rax)
	end)

	add("mov rcx, [0x0000dead]", function(x)
		x:mov(R.rcx, R(0xdead))
	end)

	add("mov r12, [0x00000001]", function(x)
		x:mov(R.r12, R(1))
	end)

	add("mov r10, 0x0000000000000001\nmov r10, [r10]", function(x)
		x:mov(R.r10, R(1ULL))
	end)

	add("push r11\nmov r11, 0x0000000000000001\nmov [r11], r12\npop r11", function(x)
		x:mov(R(1ULL), R.r12)
	end)

	add("mov rax, [rcx*4+0x0]", function(x)
		x:mov(R.rax, R.rcx * 4)
	end)

	add("mov rax, [rdi+0x10]", function(x)
		x:mov(R.rax, R.rdi + 8 + 8)
	end)

	for _, scale in ipairs({2, 4, 8}) do
		add(("mov rcx, [rbx*%d+0xdead]"):format(scale), function(x)
			x:mov(R.rcx, R.rbx * scale + 0xdead)
		end)

		add(("mov [rbx*%d+0x400], rcx"):format(scale), function(x)
			x:mov(R(R.rbx * scale + 1024), R.rcx)
		end)
	end

	for _, scale in ipairs{1, 2, 4, 8} do
		add(("mov rcx, [rdx+rbx%s+0xdead]"):format(scale == 1 and "" or "*" .. scale), function(x)
			x:mov(R.rcx, R.rdx + R.rbx * scale + 0xdead)
		end)
	end

	return cases
end

T.Test("moondust encodings disassemble as expected", function()
	local cases = collect_cases()
	local failures = {}

	for _, case in ipairs(cases) do
		local asm = Assembler()
		local ok, err = pcall(case.func, asm)
		local got = ok and asm:Disassemble() or tostring(err)

		if got ~= case.text then
			list.insert(
				failures,
				(
					"%-40s got %s (%s)"
				):format(case.text:gsub("\n", "; "), got:gsub("\n", "; "), ok and asm:GetHex() or "")
			)
		end
	end

	if failures[1] then
		error(
			(
				"%d/%d encodings differ:\n%s"
			):format(#failures, #cases, list.concat(failures, "\n", 1, math.min(#failures, 40)))
		)
	end
end)

-- forms that disassemble to the same text as a longer or different encoding
T.Test("moondust compact encodings", function()
	local cases = {
		{
			"48 05 E8 03 00 00",
			function(x)
				x:add(R.rax, 1000)
			end,
		},
		{
			"05 E8 03 00 00",
			function(x)
				x:add(R.eax, 1000)
			end,
		},
		{
			"04 0A",
			function(x)
				x:add(R.al, 10)
			end,
		},
		{
			"48 81 C1 E8 03 00 00",
			function(x)
				x:add(R.rcx, 1000)
			end,
		},
		{
			"48 8B 0C 1D 00 00 00 00",
			function(x)
				x:mov(R.rcx, R.rbx * 1)
			end,
		},
		{
			"48 8B 0C 1D AD DE 00 00",
			function(x)
				x:mov(R.rcx, R.rbx * 1 + 0xdead)
			end,
		},
		{
			"48 8B 0B",
			function(x)
				x:mov(R.rcx, R.rbx + 0)
			end,
		},
		{
			"88 C8",
			function(x)
				x:mov(R.al, R.cl)
			end,
		},
		{
			"40 88 C6",
			function(x)
				x:mov(R.sil, R.al)
			end,
		},
		{
			"89 C8",
			function(x)
				x:mov(R.eax, R.ecx)
			end,
		},
		{
			"B9 05 00 00 00",
			function(x)
				x:mov(R.ecx, 5)
			end,
		},
		{
			"41 54",
			function(x)
				x:push(R.r12)
			end,
		},
		{
			"FF D0",
			function(x)
				x:call(R.rax)
			end,
		},
		{
			"48 8B 04 24",
			function(x)
				x:mov(R.rax, R.rsp:MemoryAddress())
			end,
		},
		{
			"49 8B 45 00",
			function(x)
				x:mov(R.rax, R.r13:MemoryAddress())
			end,
		},
		{
			"48 8B 83 E8 03 00 00",
			function(x)
				x:mov(R.rax, R.rbx + 1000)
			end,
		},
		{
			"F2 45 0F 10 04 24",
			function(x)
				x:movsd(R.xmm8, R.r12:MemoryAddress())
			end,
		},
	}

	for _, case in ipairs(cases) do
		local asm = Assembler()
		case[2](asm)
		T(asm:GetHex())["=="](case[1])
	end
end)
