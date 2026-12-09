local Assembler = import("goluwa/moondust/assembler.lua")
local NO_BASE = 5
local RIP_RELATIVE = 5
local SIB_INDICATOR = 4

do
	local reginfo = {}

	for i, name in ipairs{"ax", "cx", "dx", "bx", "sp", "bp", "si", "di"} do
		reginfo["r" .. name] = {bits = 64, is_extended = false, i = i - 1}
		reginfo["r" .. (i + 7)] = {bits = 64, is_extended = true, i = i - 1}
		reginfo["e" .. name] = {bits = 32, is_extended = false, i = i - 1}
		reginfo["r" .. (i + 7) .. "d"] = {bits = 32, is_extended = true, i = i - 1}
	end

	-- spl, bpl, sil and dil need a REX prefix, without one the same index encodes ah, ch, dh and bh
	for i, name in ipairs{"al", "cl", "dl", "bl", "spl", "bpl", "sil", "dil"} do
		reginfo[name] = {bits = 8, is_extended = false, i = i - 1, needs_rex = i > 4 or nil}
		reginfo["r" .. (i + 7) .. "b"] = {bits = 8, is_extended = true, i = i - 1}
	end

	for i = 0, 15 do
		reginfo["xmm" .. i] = {bits = 128, is_extended = i > 7, i = i % 8, class = "simd"}
	end

	reginfo.rip = {bits = 64, rip = true, class = "ip", i = 5}
	local Register = {}
	Register.__index = Register

	local function copy(self)
		local new = {}

		for k, v in pairs(self) do
			new[k] = v
		end

		return new
	end

	function Register:IsPureDisplacement()
		return self.indirect and self.disp and not self.reg and not self.base and not self.index
	end

	function Register:IsIndirect()
		return self.indirect or self.index or self.scale or self.base or self.rip
	end

	local size_names = {[8] = "byte", [16] = "word", [32] = "dword", [64] = "qword"}

	function Register:__tostring()
		local str

		if self.reg and not self.indirect then
			return self.reg
		elseif self.reg then
			str = "[" .. self.reg

			if self.disp then
				str = str .. (self.disp >= 0 and " + " or " - ") .. math.abs(self.disp)
			end

			str = str .. "]"
		else
			str = "[" .. (self.base or "")

			if self.index then
				str = str .. (self.base and " + " or "") .. self.index
			end

			if self.scale then str = str .. "*" .. self.scale end

			if self.disp and str == "[" then
				str = str .. ("0x%x"):format(self.disp)
			elseif self.disp then
				str = str .. (
						self.disp >= 0 and
						" + " or
						" - "
					) .. (
						type(self.disp) == "cdata" and
						(
							"%p"
						):format(self.disp) or
						math.abs(self.disp)
					)
			end

			str = str .. "]"
		end

		if self.size then return size_names[self.size] .. " " .. str end

		return str
	end

	function Register:__mul(scale)
		local new = copy(self)
		new.indirect = true
		new.reg = nil
		new.index = self.reg or self.index
		new.scale = scale
		return Register.New(new)
	end

	function Register:__add(other)
		local new = copy(self)
		new.indirect = true
		new.reg = nil

		if type(other) == "number" then
			new.disp = (self.disp or 0) + other

			if self.rip then
				new.reg = self.reg
			elseif not self.index then
				new.reg = self.reg
				new.base = self.reg or self.base
			end
		elseif self.index then
			new.base = other.reg
		elseif other.scale then
			new.base = self.reg
			new.index = other.index
			new.scale = other.scale
		else
			new.base = self.reg
			new.index = other.reg
		end

		return Register.New(new)
	end

	function Register:__sub(other)
		return self:__add(-other)
	end

	for bits, name in pairs(size_names) do
		Register[name:sub(1, 1):upper() .. name:sub(2)] = function(self)
			local new = copy(self)
			new.indirect = true
			new.size = bits
			return Register.New(new)
		end
	end

	function Register:MemoryAddress()
		local new = copy(self)
		new.indirect = true
		return Register.New(new)
	end

	local function validate_register_name(name)
		if not reginfo[name] then error(name .. " is not a valid register", 3) end
	end

	function Register.New(val)
		if tonumber(val) then
			return setmetatable({disp = val, indirect = true, i = 0}, Register)
		elseif type(val) == "string" then
			validate_register_name(val)
			local new = copy(reginfo[val])
			new.reg = val
			return setmetatable(new, Register)
		elseif type(val) == "table" then
			if val.indirect and val.disp and not (val.reg or val.base or val.index) then
				local new = copy(val)
				new.i = 0
				return setmetatable(new, Register)
			end

			local new = {}

			for _, key in ipairs({"reg", "index", "base"}) do
				if val[key] then
					validate_register_name(val[key])

					for k, v in pairs(reginfo[val[key]]) do
						if new[k] == nil then new[k] = v end
					end
				end
			end

			for k, v in pairs(val) do
				new[k] = v
			end

			if not (new.reg or new.index or new.base) then
				error("table must contain at least one register", 2)
			end

			return setmetatable(new, Register)
		end

		error("invalid register specification: " .. tostring(val), 2)
	end

	Assembler.Register = Register
	Assembler.Registers = {}

	for name in pairs(reginfo) do
		Assembler.Registers[name] = Register.New(name)
	end

	setmetatable(
		Assembler.Registers,
		{
			__index = function(_, key)
				error("Invalid register: " .. tostring(key), 2)
			end,
			__call = function(_, val)
				return Register.New(val)
			end,
		}
	)
end

local R = Assembler.Registers

do
	local Instruction = {}
	Instruction.__index = Instruction

	function Instruction:Prefix(what)
		self.ctx.prefix = self.ctx.prefix or {}

		if not table.has_value(self.ctx.prefix, what) then
			list.insert(self.ctx.prefix, what)
		end
	end

	function Instruction:WideMode()
		self:Prefix("rex_w")
	end

	function Instruction:ExtendOpcodeReg()
		self:Prefix("rex_b")
	end

	function Instruction:Opcode(...)
		self.ctx.opcode = {...}
	end

	function Instruction:ModRM(mode, reg, rm)
		self.ctx.modrm = self.ctx.modrm or {}
		self.ctx.modrm.mode = mode or self.ctx.modrm.mode
		self.ctx.modrm.reg = reg or self.ctx.modrm.reg
		self.ctx.modrm.rm = rm or self.ctx.modrm.rm
	end

	function Instruction:SIB(scale, index, base)
		self.ctx.modrm.rm = SIB_INDICATOR
		self.ctx.sib = {scale = scale, index = index, base = base}
	end

	function Instruction:Displace(num)
		self.ctx.disp = num
	end

	function Instruction:Imm8(num)
		self.ctx.imm8 = num
	end

	function Instruction:Imm32(num)
		self.ctx.imm32 = num
	end

	function Instruction:SetupOperands(reg, rm)
		local rm_indirect = rm:IsIndirect()

		if self.allow_simd then
			local sized = type(reg) == "table" and reg or rm

			if sized.bits == 64 then self:WideMode() end

			self.size = sized.bits
		else
			if (type(reg) == "table" and reg.class) or (not rm_indirect and rm.class) then
				error("simd registers cannot be used with this instruction", 3)
			end

			local size = type(reg) == "table" and reg.bits or nil
			local rm_size = rm_indirect and rm.size or (not rm_indirect and rm.bits) or nil

			if size and rm_size and size ~= rm_size and not self.mixed_size then
				error("operand size mismatch between " .. tostring(reg) .. " and " .. tostring(rm), 3)
			end

			size = size or rm_size or 64

			if size == 16 then
				error("16-bit operations are not supported, Word() is only for movzx and movsx", 3)
			end

			if size == 64 and not self.default64 then self:WideMode() end

			if (type(reg) == "table" and reg.needs_rex) or (not rm_indirect and rm.needs_rex) then
				self:Prefix("rex")
			end

			self.size = size
		end

		if type(reg) == "table" then
			if reg.is_extended then self:Prefix("rex_r") end

			self:ModRM(nil, reg.i)
		else
			self:ModRM(nil, reg)
		end

		if not rm_indirect then
			if rm.is_extended then self:Prefix("rex_b") end

			self:ModRM("direct", nil, rm.i)
			return
		end

		if type(rm.disp) == "cdata" then
			error("64-bit displacement " .. tostring(rm) .. " cannot be encoded in ModR/M", 2)
		end

		if rm.rip then
			self:ModRM("indirect", nil, RIP_RELATIVE)
			self:Displace(rm.disp or 0)
			return
		end

		local base = rm.base or rm.reg
		local index = rm.index and R[rm.index]

		if index then
			if index.class or index.bits == 8 then
				error("only 32 and 64-bit general purpose registers can be used for addressing", 3)
			end

			if index.i == 4 and not index.is_extended then
				error("Cannot use RSP as SIB index register", 2)
			end

			if index.is_extended then self:Prefix("rex_x") end
		end

		if not base then
			self:ModRM("indirect")
			self:SIB(index and rm.scale or 1, index and index.i, NO_BASE)
			self:Displace(rm.disp or 0)
			return
		end

		base = R[base]

		if base.class or base.bits == 8 then
			error("only 32 and 64-bit general purpose registers can be used for addressing", 3)
		end

		if base.bits == 32 then self:Prefix("address_size_override") end

		if base.is_extended then self:Prefix("rex_b") end

		local disp = rm.disp or 0

		-- rbp/r13 as base cannot use mod 00, that encoding means rip relative or no base
		if disp == 0 and base.i ~= 5 then
			self:ModRM("indirect")
		elseif disp >= -128 and disp <= 127 then
			self:ModRM("indirect8")
			self:Displace(disp)
		else
			self:ModRM("indirect32")
			self:Displace(disp)
		end

		-- rsp/r12 as base, or any index, requires a SIB byte
		if index or base.i == 4 then
			self:SIB(index and rm.scale or 1, index and index.i, base.i)
		else
			self:ModRM(nil, nil, base.i)
		end
	end

	function Instruction:Encode()
		self.asm:EmitInstruction(self.ctx)
	end

	function Assembler:NewInstruction()
		return setmetatable({ctx = {}, asm = self}, Instruction)
	end
end

do
	local legacy_prefix_groups = {
		{lock = 0xF0, repne = 0xF2, repe = 0xF3},
		{
			cs_segment_override = 0x2E,
			ss_segment_override = 0x36,
			ds_segment_override = 0x3E,
			es_segment_override = 0x26,
			fs_segment_override = 0x64,
			gs_segment_override = 0x65,
			branch_not_taken = 0x2E,
			branch_taken = 0x3E,
		},
		{operand_size_override = 0x66},
		{address_size_override = 0x67},
	}
	local rex_flags = {rex_w = 0x08, rex_r = 0x04, rex_x = 0x02, rex_b = 0x01}
	local modes = {
		indirect = 0x00,
		indirect8 = 0x40,
		indirect32 = 0x80,
		direct = 0xC0,
	}
	local scale_bits = {[1] = 0x00, [2] = 0x40, [4] = 0x80, [8] = 0xC0}

	function Assembler:EmitInstruction(info)
		local prefixes = info.prefix or {}

		for _, group in ipairs(legacy_prefix_groups) do
			local found

			for _, name in ipairs(prefixes) do
				if group[name] then
					if found then error(found .. " cannot coexist with " .. name, 2) end

					found = name
				end
			end

			if found then self:Emit(group[found]) end
		end

		local rex = 0x40

		for flag, mask in pairs(rex_flags) do
			if table.has_value(prefixes, flag) then rex = bit.bor(rex, mask) end
		end

		if rex ~= 0x40 or table.has_value(prefixes, "rex") then self:Emit(rex) end

		if info.opcode then
			assert(#info.opcode >= 1 and #info.opcode <= 3, "opcode must be 1-3 bytes")
			self:Emit(unpack(info.opcode))
		end

		local modrm = info.modrm
		local sib = info.sib
		local mode = modrm and modrm.mode

		if modrm then
			if not modes[mode] then error("invalid ModR/M mode: " .. tostring(mode), 2) end

			assert(modrm.reg >= 0 and modrm.reg <= 7, "reg must be between 0 and 7")
			assert(modrm.rm >= 0 and modrm.rm <= 7, "rm must be between 0 and 7")

			if mode ~= "direct" and not sib and modrm.rm == SIB_INDICATOR then
				error("SIB required", 2)
			end

			if not info.disp then
				if mode == "indirect8" then
					error("8-bit displacement required", 2)
				elseif mode == "indirect32" then
					error("32-bit displacement required", 2)
				elseif mode == "indirect" and modrm.rm == RIP_RELATIVE then
					error("32-bit displacement required for rip-relative addressing", 2)
				elseif mode ~= "indirect8" and sib and sib.base == NO_BASE then
					error("32-bit displacement required for displacement-only addressing", 2)
				end
			end

			self:Emit(bit.bor(modes[mode], bit.lshift(modrm.reg, 3), modrm.rm))
		end

		if sib then
			if not scale_bits[sib.scale] then
				error("Invalid scale value: " .. tostring(sib.scale) .. ". Must be 1, 2, 4, or 8", 2)
			end

			-- index 4 means no index unless REX.X is set, in which case it is r12
			if sib.index == 4 and not table.has_value(prefixes, "rex_x") then
				error("Cannot use RSP as SIB index register, use nil for no index", 2)
			end

			assert(
				sib.index == nil or sib.index >= 0 and sib.index <= 7,
				"index register must be between 0 - 7"
			)
			assert(sib.base >= 0 and sib.base <= 7, "base register must be between 0 - 7")
			self:Emit(bit.bor(scale_bits[sib.scale], bit.lshift(sib.index or 4, 3), sib.base))
		end

		if info.disp then
			local num = info.disp

			if type(num) ~= "number" and not (type(num) == "cdata" and tonumber(num)) then
				error("Displacement must be a number, got: " .. type(num), 2)
			end

			local bits = 8

			if type(num) == "cdata" then
				bits = 64
			elseif
				mode == "indirect32" or
				(
					mode == "indirect" and
					(
						modrm.rm == RIP_RELATIVE or
						(
							sib and
							sib.base == NO_BASE
						)
					)
				)
			then
				bits = 32
			end

			self:EmitNumber(num, bits, true)
		end

		if info.imm8 then
			self:EmitI8(info.imm8)
		elseif info.imm32 then
			self:EmitI32(info.imm32)
		end
	end
end

local function is_imm(v)
	return type(v) == "number" or (type(v) == "cdata" and tonumber(v) ~= nil)
end

local function check_imm32(n)
	local num = tonumber(n)

	if num < -2147483648 or num > 2147483647 then
		error("immediate " .. tostring(n) .. " does not fit in a signed 32-bit integer", 3)
	end

	return num
end

local function check_imm8(n)
	local num = tonumber(n)

	if num < -128 or num > 255 then
		error("immediate " .. tostring(n) .. " does not fit in a byte", 3)
	end

	return num > 127 and num - 256 or num
end

local function operand_size(op)
	if op:IsIndirect() then return op.size or 64 end

	return op.bits
end

local function is_accumulator(op)
	return not op:IsIndirect() and op.i == 0 and not op.is_extended and not op.class
end

-- 64-bit absolute addresses cannot be encoded in ModR/M, so they are loaded into r11 (caller saved, not an argument register)
local function absolute_to_r11(self, op, other)
	if type(op) == "table" and op:IsPureDisplacement() and type(op.disp) == "cdata" then
		if
			type(other) == "table" and
			(
				other.reg == "r11" or
				other.base == "r11" or
				other.index == "r11"
			)
		then
			error(
				"r11 is used as a temporary for 64-bit absolute addresses and cannot be an operand",
				3
			)
		end

		self:mov(R.r11, op.disp)
		local mem = R.r11:MemoryAddress()
		mem.size = op.size
		return mem
	end

	return op
end

function Assembler:mov(dst, src, signed)
	local ins = self:NewInstruction()

	if is_imm(src) and dst:IsIndirect() then
		dst = absolute_to_r11(self, dst)
		ins:SetupOperands(0, dst)

		if ins.size == 8 then
			ins:Opcode(0xC6)
			ins:Imm8(check_imm8(src))
		else
			ins:Opcode(0xC7)
			ins:Imm32(check_imm32(src))
		end

		ins:Encode()
		return
	elseif is_imm(src) then
		if dst.is_extended then ins:ExtendOpcodeReg() end

		if dst.needs_rex then ins:Prefix("rex") end

		if dst.bits == 8 then
			ins:Opcode(0xB0 + dst.i)
			ins:Imm8(check_imm8(src))
			ins:Encode()
			return
		end

		if dst.bits == 64 then ins:WideMode() end

		ins:Opcode(0xB8 + dst.i)
		ins:Encode()

		if dst.bits == 64 then
			if signed then self:EmitI64(src) else self:EmitU64(src) end
		else
			if signed then self:EmitI32(src) else self:EmitU32(src) end
		end

		return
	end

	if src:IsPureDisplacement() and type(src.disp) == "cdata" then
		if dst.reg == "rax" and operand_size(src) == 64 then
			-- moffs encoding, only rax can load from a 64-bit absolute address directly
			ins:WideMode()
			ins:Opcode(0xA1)
			ins:Displace(src.disp)
			ins:Encode()
			return
		elseif dst.bits == 64 then
			local size = src.size
			self:mov(dst, src.disp)
			src = dst:MemoryAddress()
			src.size = size
		else
			src = absolute_to_r11(self, src, dst)
		end
	end

	if dst:IsPureDisplacement() and type(dst.disp) == "cdata" then
		if src.reg == "rax" and operand_size(dst) == 64 then
			ins:WideMode()
			ins:Opcode(0xA3)
			ins:Displace(dst.disp)
			ins:Encode()
			return
		end

		if src.reg == "r11" then
			error("cannot store r11 to a 64-bit absolute address, r11 is used as a temporary", 2)
		end

		local mem = R.r11:MemoryAddress()
		mem.size = dst.size
		self:push(R.r11)
		self:mov(R.r11, dst.disp)
		ins:SetupOperands(src, mem)
		ins:Opcode(ins.size == 8 and 0x88 or 0x89)
		ins:Encode()
		self:pop(R.r11)
		return
	end

	if src:IsIndirect() then
		ins:SetupOperands(dst, src)
		ins:Opcode(ins.size == 8 and 0x8A or 0x8B)
	elseif dst.reg or dst:IsIndirect() then
		ins:SetupOperands(src, dst)
		ins:Opcode(ins.size == 8 and 0x88 or 0x89)
	else
		error(
			"mov " .. tostring(dst) .. ", " .. tostring(src) .. " is not a valid combination",
			2
		)
	end

	ins:Encode()
end

function Assembler:ret()
	self:Emit(0xC3)
end

function Assembler:nop()
	self:Emit(0x90)
end

function Assembler:int3()
	self:Emit(0xCC)
end

function Assembler:syscall()
	self:Emit(0x0F, 0x05)
end

function Assembler:cpuid()
	self:Emit(0x0F, 0xA2)
end

do
	local function check_stack_operand(name, reg)
		if reg:IsIndirect() or reg.class or reg.bits ~= 64 then
			error(
				name .. " " .. tostring(reg) .. " is not valid, only 64-bit registers can be used",
				3
			)
		end
	end

	function Assembler:push(reg)
		local ins = self:NewInstruction()

		if is_imm(reg) then
			ins:Opcode(0x68)
			ins:Imm32(check_imm32(reg))
			ins:Encode()
			return
		end

		check_stack_operand("push", reg)

		if reg.is_extended then ins:ExtendOpcodeReg() end

		ins:Opcode(0x50 + reg.i)
		ins:Encode()
	end

	function Assembler:pop(reg)
		local ins = self:NewInstruction()
		check_stack_operand("pop", reg)

		if reg.is_extended then ins:ExtendOpcodeReg() end

		ins:Opcode(0x58 + reg.i)
		ins:Encode()
	end
end

do
	-- r_rm and rm_r are the 32/64-bit opcodes, the 8-bit opcodes are one less
	local function dst_src_instruction(r_rm, rm_r, opcode_ext)
		return function(self, dst, src)
			dst = absolute_to_r11(self, dst, src)
			src = absolute_to_r11(self, src, dst)
			local ins = self:NewInstruction()

			if is_imm(src) then
				local size = operand_size(dst)

				if size == 8 then
					src = check_imm8(src)

					if is_accumulator(dst) then
						ins:Opcode(opcode_ext * 8 + 4)
						ins:Imm8(src)
						ins:Encode()
						return
					end

					ins:Opcode(0x80)
					ins:Imm8(src)
				else
					src = check_imm32(src)

					if src >= -128 and src <= 127 then
						ins:Opcode(0x83)
						ins:Imm8(src)
					elseif is_accumulator(dst) then
						if size == 64 then ins:WideMode() end

						ins:Opcode(opcode_ext * 8 + 5)
						ins:Imm32(src)
						ins:Encode()
						return
					else
						ins:Opcode(0x81)
						ins:Imm32(src)
					end
				end

				ins:SetupOperands(opcode_ext, dst)
			elseif src:IsIndirect() then
				ins:SetupOperands(dst, src)
				ins:Opcode(ins.size == 8 and r_rm - 1 or r_rm)
			else
				ins:SetupOperands(src, dst)
				ins:Opcode(ins.size == 8 and rm_r - 1 or rm_r)
			end

			ins:Encode()
		end
	end

	Assembler.add = dst_src_instruction(0x03, 0x01, 0)
	Assembler.or_ = dst_src_instruction(0x0B, 0x09, 1)
	Assembler.adc = dst_src_instruction(0x13, 0x11, 2)
	Assembler.sbb = dst_src_instruction(0x1B, 0x19, 3)
	Assembler.and_ = dst_src_instruction(0x23, 0x21, 4)
	Assembler.sub = dst_src_instruction(0x2B, 0x29, 5)
	Assembler.xor = dst_src_instruction(0x33, 0x31, 6)
	Assembler.cmp = dst_src_instruction(0x3B, 0x39, 7)
end

do
	-- opcode is the 32/64-bit opcode, the 8-bit opcode is one less
	local function instruction(opcode, ext)
		return function(self, dst)
			dst = absolute_to_r11(self, dst)
			local ins = self:NewInstruction()
			ins:SetupOperands(ext, dst)
			ins:Opcode(ins.size == 8 and opcode - 1 or opcode)
			ins:Encode()
		end
	end

	Assembler.inc = instruction(0xFF, 0)
	Assembler.dec = instruction(0xFF, 1)
	Assembler.not_ = instruction(0xF7, 2)
	Assembler.neg = instruction(0xF7, 3)
	Assembler.mul = instruction(0xF7, 4)
	Assembler.div = instruction(0xF7, 6)
	Assembler.idiv = instruction(0xF7, 7)
	local widening_imul = instruction(0xF7, 5)

	-- imul r/m multiplies rdx:rax, imul r, r/m and imul r, r/m, imm keep the low half in r
	function Assembler:imul(dst, src, imm)
		if not src then return widening_imul(self, dst) end

		src = absolute_to_r11(self, src, dst)

		if dst:IsIndirect() or (dst.bits ~= 32 and dst.bits ~= 64) then
			error("imul needs a 32 or 64-bit destination register", 2)
		end

		local ins = self:NewInstruction()

		if not imm then
			ins:Opcode(0x0F, 0xAF)
		elseif imm >= -128 and imm <= 127 then
			ins:Opcode(0x6B)
			ins:Imm8(imm)
		else
			ins:Opcode(0x69)
			ins:Imm32(check_imm32(imm))
		end

		ins:SetupOperands(dst, src)
		ins:Encode()
	end
end

do
	local function shift_instruction(ext)
		return function(self, dst, count)
			dst = absolute_to_r11(self, dst)
			local ins = self:NewInstruction()
			local opcode
			local imm

			if type(count) == "table" and count.reg == "cl" then
				opcode = 0xD3
			elseif is_imm(count) then
				count = tonumber(count)
				assert(count >= 0 and count <= 63, "shift count must be between 0 and 63")

				if count == 1 then
					opcode = 0xD1
				else
					opcode = 0xC1
					imm = count
				end
			else
				error("shift count must be an immediate or cl", 2)
			end

			ins:SetupOperands(ext, dst)
			ins:Opcode(ins.size == 8 and opcode - 1 or opcode)

			if imm then ins:Imm8(imm) end

			ins:Encode()
		end
	end

	Assembler.rol = shift_instruction(0)
	Assembler.ror = shift_instruction(1)
	Assembler.shl = shift_instruction(4)
	Assembler.sal = Assembler.shl
	Assembler.shr = shift_instruction(5)
	Assembler.sar = shift_instruction(7)
end

do
	local function extend(self, name, dst, src, opcodes)
		src = absolute_to_r11(self, src, dst)

		if src:IsIndirect() and not src.size then
			error(name .. " needs a sized memory operand, use Byte(), Word() or Dword()", 3)
		end

		local size = operand_size(src)

		if
			dst:IsIndirect() or
			(
				dst.bits ~= 32 and
				dst.bits ~= 64
			)
			or
			not opcodes[size] or
			size >= dst.bits
		then
			error(
				name .. " " .. tostring(dst) .. ", " .. tostring(src) .. " is not a valid combination",
				3
			)
		end

		local ins = self:NewInstruction()
		ins.mixed_size = true
		ins:Opcode(unpack(opcodes[size]))
		ins:SetupOperands(dst, src)
		ins:Encode()
	end

	-- zero extending a 32-bit value is just mov r32, r/m32
	function Assembler:movzx(dst, src)
		extend(self, "movzx", dst, src, {[8] = {0x0F, 0xB6}, [16] = {0x0F, 0xB7}})
	end

	function Assembler:movsx(dst, src)
		extend(self, "movsx", dst, src, {[8] = {0x0F, 0xBE}, [16] = {0x0F, 0xBF}, [32] = {0x63}})
	end

	Assembler.movsxd = Assembler.movsx
end

function Assembler:lea(dst, src)
	if not src:IsIndirect() then
		error("lea requires an indirect source operand", 2)
	end

	if dst.bits ~= 32 and dst.bits ~= 64 then
		error("lea requires a 32 or 64-bit destination register", 2)
	end

	local ins = self:NewInstruction()
	ins.mixed_size = true
	ins:Opcode(0x8D)
	ins:SetupOperands(dst, src)
	ins:Encode()
end

do
	local function is_xmm(op)
		return type(op) == "table" and op.class == "simd" and not op:IsIndirect()
	end

	local function is_gpr(op)
		return type(op) == "table" and
			not op.class and
			not op:IsIndirect()
			and
			(
				op.bits == 32 or
				op.bits == 64
			)
	end

	local function expect(ok, name, dst, src)
		if not ok then
			error(
				name .. " " .. tostring(dst) .. ", " .. tostring(src) .. " is not a valid combination",
				3
			)
		end
	end

	-- prefix selects the variant: none = ps, operand_size_override = pd, repe = ss, repne = sd
	local function emit(self, prefix, opcode, reg, rm)
		local ins = self:NewInstruction()

		if prefix then ins:Prefix(prefix) end

		ins.allow_simd = true
		ins:Opcode(0x0F, opcode)
		ins:SetupOperands(reg, rm)
		return ins
	end

	local function arithmetic(name, prefix, opcode)
		Assembler[name] = function(self, dst, src)
			src = absolute_to_r11(self, src, dst)
			expect(is_xmm(dst) and (is_xmm(src) or src:IsIndirect()), name, dst, src)
			emit(self, prefix, opcode, dst, src):Encode()
		end
	end

	for suffix, prefix in pairs{ps = false, pd = "operand_size_override", ss = "repe", sd = "repne"} do
		arithmetic("add" .. suffix, prefix, 0x58)
		arithmetic("mul" .. suffix, prefix, 0x59)
		arithmetic("sub" .. suffix, prefix, 0x5C)
		arithmetic("min" .. suffix, prefix, 0x5D)
		arithmetic("div" .. suffix, prefix, 0x5E)
		arithmetic("max" .. suffix, prefix, 0x5F)
		arithmetic("sqrt" .. suffix, prefix, 0x51)
	end

	for suffix, prefix in pairs{ps = false, pd = "operand_size_override"} do
		arithmetic("and" .. suffix, prefix, 0x54)
		arithmetic("andn" .. suffix, prefix, 0x55)
		arithmetic("or" .. suffix, prefix, 0x56)
		arithmetic("xor" .. suffix, prefix, 0x57)
		arithmetic("unpckl" .. suffix, prefix, 0x14)
		arithmetic("unpckh" .. suffix, prefix, 0x15)
	end

	arithmetic("ucomiss", false, 0x2E)
	arithmetic("ucomisd", "operand_size_override", 0x2E)
	arithmetic("comiss", false, 0x2F)
	arithmetic("comisd", "operand_size_override", 0x2F)
	arithmetic("cvtss2sd", "repe", 0x5A)
	arithmetic("cvtsd2ss", "repne", 0x5A)
	arithmetic("cvtps2pd", false, 0x5A)
	arithmetic("cvtpd2ps", "operand_size_override", 0x5A)

	local function move(name, prefix, load, store)
		Assembler[name] = function(self, dst, src)
			dst = absolute_to_r11(self, dst, src)
			src = absolute_to_r11(self, src, dst)

			if is_xmm(dst) and (is_xmm(src) or src:IsIndirect()) then
				emit(self, prefix, load, dst, src):Encode()
			elseif dst:IsIndirect() and is_xmm(src) then
				emit(self, prefix, store, src, dst):Encode()
			else
				expect(false, name, dst, src)
			end
		end
	end

	move("movss", "repe", 0x10, 0x11)
	move("movsd", "repne", 0x10, 0x11)
	move("movups", false, 0x10, 0x11)
	move("movupd", "operand_size_override", 0x10, 0x11)
	move("movaps", false, 0x28, 0x29)
	move("movapd", "operand_size_override", 0x28, 0x29)
	move("movdqu", "repe", 0x6F, 0x7F)
	move("movdqa", "operand_size_override", 0x6F, 0x7F)

	-- an unsized memory source converts a 32-bit integer
	local function from_int(name, prefix)
		Assembler[name] = function(self, dst, src)
			src = absolute_to_r11(self, src, dst)
			expect(is_xmm(dst) and (is_gpr(src) or src:IsIndirect()), name, dst, src)
			local ins = emit(self, prefix, 0x2A, dst, src)

			if (is_gpr(src) and src.bits == 64) or (src:IsIndirect() and src.size == 64) then
				ins:WideMode()
			end

			ins:Encode()
		end
	end

	from_int("cvtsi2ss", "repe")
	from_int("cvtsi2sd", "repne")

	local function to_int(name, prefix, opcode)
		Assembler[name] = function(self, dst, src)
			src = absolute_to_r11(self, src, dst)
			expect(is_gpr(dst) and (is_xmm(src) or src:IsIndirect()), name, dst, src)
			emit(self, prefix, opcode, dst, src):Encode()
		end
	end

	to_int("cvttss2si", "repe", 0x2C)
	to_int("cvttsd2si", "repne", 0x2C)
	to_int("cvtss2si", "repe", 0x2D)
	to_int("cvtsd2si", "repne", 0x2D)

	local function movd(name, wide)
		Assembler[name] = function(self, dst, src)
			dst = absolute_to_r11(self, dst, src)
			src = absolute_to_r11(self, src, dst)
			local ins

			if is_xmm(dst) and (is_gpr(src) or (src:IsIndirect() and not wide)) then
				ins = emit(self, "operand_size_override", 0x6E, dst, src)
			elseif (is_gpr(dst) or (dst:IsIndirect() and not wide)) and is_xmm(src) then
				ins = emit(self, "operand_size_override", 0x7E, src, dst)
			elseif wide and is_xmm(dst) and (is_xmm(src) or src:IsIndirect()) then
				ins = emit(self, "repe", 0x7E, dst, src)
			elseif wide and dst:IsIndirect() and is_xmm(src) then
				ins = emit(self, "operand_size_override", 0xD6, src, dst)
			else
				expect(false, name, dst, src)
			end

			if wide and (is_gpr(dst) or is_gpr(src)) then ins:WideMode() end

			ins:Encode()
		end
	end

	movd("movd", false)
	movd("movq", true)
end

local condition_codes = {
	o = 0,
	no = 1,
	b = 2,
	c = 2,
	nae = 2,
	ae = 3,
	nb = 3,
	nc = 3,
	e = 4,
	z = 4,
	ne = 5,
	nz = 5,
	be = 6,
	na = 6,
	a = 7,
	nbe = 7,
	s = 8,
	ns = 9,
	p = 10,
	pe = 10,
	np = 11,
	po = 11,
	l = 12,
	nge = 12,
	ge = 13,
	nl = 13,
	le = 14,
	ng = 14,
	g = 15,
	nle = 15,
}

for name, cc in pairs(condition_codes) do
	Assembler["set" .. name] = function(self, dst)
		dst = absolute_to_r11(self, dst)

		if dst:IsIndirect() and not dst.size then dst = dst:Byte() end

		if operand_size(dst) ~= 8 then
			error(
				"set" .. name .. " " .. tostring(dst) .. " is not valid, the destination must be a byte",
				2
			)
		end

		local ins = self:NewInstruction()
		ins:Opcode(0x0F, 0x90 + cc)
		ins:SetupOperands(0, dst)
		ins:Encode()
	end
	Assembler["cmov" .. name] = function(self, dst, src)
		src = absolute_to_r11(self, src, dst)

		if dst:IsIndirect() or (dst.bits ~= 32 and dst.bits ~= 64) then
			error("cmov" .. name .. " needs a 32 or 64-bit destination register", 2)
		end

		local ins = self:NewInstruction()
		ins:Opcode(0x0F, 0x40 + cc)
		ins:SetupOperands(dst, src)
		ins:Encode()
	end
end

do
	local function jump_function(...)
		local opcodes = {...}
		return function(self, label)
			local jump_pos = self.pos
			local target = self.labels[label]

			if target and target.defined then
				self:Emit(unpack(opcodes))
				self:EmitI32(target.pos - (jump_pos + 4 + #opcodes))
				return
			end

			if not target then
				target = {references = {}, defined = false}
				self.labels[label] = target
			end

			list.insert(target.references, {pos = jump_pos + #opcodes, next_pos = jump_pos + #opcodes + 4})
			self:Emit(unpack(opcodes))
			self:Emit(0, 0, 0, 0)
		end
	end

	local function branch_function(label_func, opcode_ext)
		return function(self, target)
			if type(target) == "string" then return label_func(self, target) end

			if is_imm(target) then
				if opcode_ext ~= 2 then
					error("jmp to an absolute address is not supported, load it into a register first", 2)
				end

				self:mov(R.r11, target)
				target = R.r11
			end

			if not target:IsIndirect() and target.bits ~= 64 then
				error("only 64-bit registers can be used as a branch target", 2)
			end

			local ins = self:NewInstruction()
			ins.default64 = true
			ins:Opcode(0xFF)
			ins:SetupOperands(opcode_ext, target)
			ins:Encode()
		end
	end

	for name, cc in pairs(condition_codes) do
		Assembler["j" .. name] = jump_function(0x0F, 0x80 + cc)
	end

	Assembler.jmp = branch_function(jump_function(0xE9), 4)
	Assembler.call = branch_function(jump_function(0xE8), 2)
	local comparisons = {
		["=="] = Assembler.je,
		["~="] = Assembler.jne,
		["<"] = Assembler.jl,
		["<="] = Assembler.jle,
		[">"] = Assembler.jg,
		[">="] = Assembler.jge,
	}

	function Assembler:Jump(label, comparison)
		if comparison then
			comparisons[comparison](self, label)
		else
			self:jmp(label)
		end
	end

	function Assembler:Label(name)
		local label = self.labels[name]

		if label and label.defined then
			error(string.format("Label '%s' already defined", name), 2)
		end

		if not label then
			label = {references = {}}
			self.labels[name] = label
		end

		label.pos = self.pos
		label.defined = true
	end

	function Assembler:ResolveLabels()
		for name, label in pairs(self.labels) do
			if not label.defined then error("Undefined label: " .. name, 3) end

			for _, ref in ipairs(label.references) do
				local offset = label.pos - ref.next_pos
				assert(offset > -2 ^ 31 and offset < 2 ^ 31)

				for i = 0, 3 do
					self.code[ref.pos + i] = bit.band(bit.rshift(offset, i * 8), 0xFF)
				end
			end
		end
	end
end

return Assembler
