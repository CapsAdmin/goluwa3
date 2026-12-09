local ffi = require("ffi")
local memory = import("goluwa/bindings/memory.lua")
local Assembler = {}
Assembler.__index = Assembler
setmetatable(Assembler, {
	__call = function()
		return Assembler.New()
	end,
})

function Assembler.New()
	return setmetatable({code = {}, pos = 1, labels = {}, refs = {}, breakpoints = {}}, Assembler)
end

function Assembler:Emit(...)
	for i = 1, select("#", ...) do
		self.code[self.pos] = select(i, ...)
		self.pos = self.pos + 1
	end
end

function Assembler:EmitString(str)
	for i = 1, #str do
		self.code[self.pos] = str:byte(i)
		self.pos = self.pos + 1
	end
end

function Assembler:GetSize()
	return self.pos - 1
end

function Assembler:Compile()
	self:ResolveLabels()
	local out = {}

	for i = 1, self.pos - 1 do
		out[i] = string.char(self.code[i])
	end

	return table.concat(out)
end

do
	local anchors = setmetatable({}, {__mode = "k"})

	function Assembler:Address(obj)
		list.insert(self.refs, obj)
		return ffi.cast("uintptr_t", obj)
	end

	function Assembler:Build(cdef)
		local code = self:Compile()
		local pointer = memory.NewExecutable(code, #code)
		anchors[pointer] = {self.refs, self:RegisterBreakpoints(pointer)}

		if not cdef then return pointer end

		local func = ffi.cast(cdef, pointer)
		anchors[func] = pointer
		return func
	end
end

do
	local sizes = {byte = true, word = true, dword = true, qword = true}

	function Assembler.Assemble(func, cdef)
		local self = Assembler.New()
		setfenv(
			func,
			setmetatable(
				{},
				{
					__index = function(_, key)
						local reg = rawget(Assembler.Registers, key)

						if reg then return reg end

						if sizes[key] then
							return function(op)
								return op[key](op)
							end
						end

						if type(Assembler[key]) == "function" then
							return function(...)
								return Assembler[key](self, ...)
							end
						end

						return _G[key]
					end,
				}
			)
		)
		func(self)
		return self:Build(cdef)
	end
end

function Assembler:Disassemble()
	local out = {}
	local ctx = import("goluwa/jit/dis_x86.lua").create64(self:Compile(), 0, function(line)
		list.insert(out, (line:gsub("^%x+%s+", ""):gsub("\n$", "")))
	end)
	ctx.hexdump = 0
	ctx:disass()
	return list.concat(out, "\n")
end

function Assembler:GetHex()
	local hex = {}

	for i = 1, self.pos - 1 do
		hex[i] = string.format("%02X", self.code[i])
	end

	return list.concat(hex, " ")
end

do
	local scratch = ffi.new(
		ffi.typeof([[union {
			uint8_t b[8];
			uint16_t u16; uint32_t u32; uint64_t u64;
			int8_t i8; int16_t i16; int32_t i32; int64_t i64;
			float f32; double f64;
		}]])
	)

	local function emit_field(self, field, n, count)
		scratch[field] = n

		for i = 0, count - 1 do
			self:Emit(scratch.b[i])
		end
	end

	Assembler.EmitU8 = Assembler.Emit

	function Assembler:EmitU16(n)
		emit_field(self, "u16", n, 2)
	end

	function Assembler:EmitU32(n)
		emit_field(self, "u32", n, 4)
	end

	function Assembler:EmitU64(n)
		emit_field(self, "u64", n, 8)
	end

	function Assembler:EmitI8(n)
		emit_field(self, "i8", n, 1)
	end

	function Assembler:EmitI16(n)
		emit_field(self, "i16", n, 2)
	end

	function Assembler:EmitI32(n)
		emit_field(self, "i32", n, 4)
	end

	function Assembler:EmitI64(n)
		emit_field(self, "i64", n, 8)
	end

	function Assembler:EmitF32(n)
		emit_field(self, "f32", n, 4)
	end

	function Assembler:EmitF64(n)
		emit_field(self, "f64", n, 8)
	end

	local ranges = {
		[8] = {signed = {-128, 127}, unsigned = {0, 255}},
		[16] = {signed = {-32768, 32767}, unsigned = {0, 65535}},
		[32] = {signed = {-2147483648, 2147483647}, unsigned = {0, 4294967295}},
	}
	local fields = {
		[8] = {signed = "i8", unsigned = "u8"},
		[16] = {signed = "i16", unsigned = "u16"},
		[32] = {signed = "i32", unsigned = "u32"},
		[64] = {signed = "i64", unsigned = "u64"},
	}

	function Assembler:EmitNumber(num, bits, signed)
		local kind = signed and "signed" or "unsigned"

		if bits == 64 then
			assert(type(num) == "cdata", "64-bit numbers must be cdata")
		else
			local min, max = ranges[bits][kind][1], ranges[bits][kind][2]

			if num < min or num > max then
				error(
					bits .. "-bit number must be between " .. min .. " and " .. max .. " but it is " .. tostring(num),
					2
				)
			end
		end

		if bits == 8 and not signed then return self:Emit(num) end

		emit_field(self, fields[bits][kind], num, bits / 8)
	end
end

return Assembler
