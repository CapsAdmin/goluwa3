local DEBUG = false
local debug_counter = 0
local deflate = {}
local Buffer = import("goluwa/structs/buffer.lua")
local ffi = require("ffi")
local assert = assert
local error = error
local ipairs = ipairs
local pcall = pcall
local print = print
local require = require
local tostring = tostring
local type = type
local io = io
local math = math
local math_max = math.max
local math_floor = math.floor
local string_char = string.char
local band = bit.band
local bor = bit.bor
local lshift = bit.lshift
local rshift = bit.rshift
local pow2 = {}

for i = 0, 32 do
	pow2[i] = 2 ^ i
end

local function warn(s)
	io.stderr:write(s, "\n")
end

local function debug(...)
	print("DEBUG", ...)
end

local function runtime_error(s, level)
	level = level or 1
	error(s, level + 1)
end

local function make_outstate(outbuf)
	local outstate = {}
	outstate.outbuf = outbuf
	outstate.outptr = outbuf.Buffer
	outstate.outpos = 0
	return outstate
end

local function ensure_out_capacity(outstate, needed)
	local outbuf = outstate.outbuf

	if needed > outbuf.ByteSize then
		outbuf:SetPosition(needed)
		outstate.outptr = outbuf.Buffer
	end
end

local function output(outstate, byte)
	local outpos = outstate.outpos

	if outpos >= outstate.outbuf.ByteSize then
		ensure_out_capacity(outstate, outpos + 1)
	end

	outstate.outptr[outpos] = byte
	outstate.outpos = outpos + 1
end

local function noeof(val, context)
	if val == nil then
		runtime_error("unexpected end of file" .. (context and (" at " .. context) or ""))
	end

	return val
end

local function hasbit(bits, bit)
	return bits % (bit + bit) >= bit
end

local function get_input_buffer(input)
	local input_type = type(input)

	if input_type == "string" then
		local size = #input
		local data = ffi.new("uint8_t[?]", size)
		ffi.copy(data, input, size)
		local buf = Buffer.New(data, size)
		buf:RestartReadBits()
		return buf
	elseif input_type == "table" and input.ReadBits then
		return input
	elseif input_type == "cdata" then
		if input.ReadBits then return input end
	end

	runtime_error("input must be string or Buffer, got: " .. tostring(input_type))
end

local function get_output_buffer(output, initial_size)
	initial_size = initial_size or 262144
	local output_type = type(output)

	if output == nil then
		local data = ffi.new("uint8_t[?]", initial_size)
		return Buffer.New(data, initial_size):MakeWritable()
	elseif output_type == "table" and output.WriteByte then
		return output
	elseif output_type == "cdata" then
		if output.WriteByte then return output end
	end

	runtime_error("output must be Buffer or nil, got: " .. tostring(output_type))
end

local function get_input_state(input)
	if type(input) == "table" and input.ptr and input.size and input.pos then
		return input
	end

	local buf = get_input_buffer(input)
	local bit_pos = buf.BitPos and buf:BitPos() or buf.Position * 8
	local pos = math_floor(bit_pos / 8)
	local bit_offset = bit_pos % 8
	local state = {
		buffer = buf,
		ptr = buf.Buffer,
		size = buf.ByteSize,
		pos = pos,
		bitbuf = 0,
		bitcount = 0,
	}

	if bit_offset > 0 and pos < state.size then
		state.bitbuf = math_floor(state.ptr[pos] / pow2[bit_offset])
		state.bitcount = 8 - bit_offset
		state.pos = pos + 1
	end

	return state
end

local function fill_bits(state, nbits)
	local bitbuf = state.bitbuf
	local bitcount = state.bitcount
	local pos = state.pos
	local ptr = state.ptr
	local size = state.size

	while bitcount < nbits do
		if pos >= size then
			state.bitbuf = bitbuf
			state.bitcount = bitcount
			state.pos = pos
			return false
		end

		bitbuf = bor(bitbuf, lshift(ptr[pos], bitcount))
		pos = pos + 1
		bitcount = bitcount + 8
	end

	state.bitbuf = bitbuf
	state.bitcount = bitcount
	state.pos = pos
	return true
end

local function read_bits(state, nbits)
	if nbits == 0 then return 0 end

	if nbits > 16 then
		local lo = read_bits(state, 16)
		local hi = read_bits(state, nbits - 16)

		if not lo or not hi then return nil end

		return lo + hi * 65536
	end

	if not fill_bits(state, nbits) then return nil end

	local out = band(state.bitbuf, lshift(1, nbits) - 1)
	state.bitbuf = rshift(state.bitbuf, nbits)
	state.bitcount = state.bitcount - nbits
	return out
end

local function align_to_byte(state)
	local discard = state.bitcount % 8
	state.bitbuf = rshift(state.bitbuf, discard)
	state.bitcount = state.bitcount - discard
end

local function input_the_end(state)
	return state.pos >= state.size and state.bitcount == 0
end

local FASTBITS = 10
local FAST_SIZE = 1024
local FAST_MASK = FAST_SIZE - 1
local uint16_array = ffi.typeof("uint16_t[?]")
local int32_array = ffi.typeof("int32_t[?]")

local function HuffmanTable(lengths, ncodes)
	local counts = int32_array(16)

	for sym = 0, ncodes - 1 do
		local len = lengths[sym] or 0
		counts[len] = counts[len] + 1
	end

	counts[0] = 0
	local offsets = int32_array(16)

	for len = 2, 15 do
		offsets[len] = offsets[len - 1] + counts[len - 1]
	end

	local symbols = int32_array(ncodes)

	for sym = 0, ncodes - 1 do
		local len = lengths[sym] or 0

		if len ~= 0 then
			symbols[offsets[len]] = sym
			offsets[len] = offsets[len] + 1
		end
	end

	local fast = uint16_array(FAST_SIZE)
	local code = 0
	local index = 0

	for len = 1, FASTBITS do
		for i = 0, counts[len] - 1 do
			local reversed = 0
			local c = code

			for _ = 1, len do
				reversed = bor(lshift(reversed, 1), band(c, 1))
				c = rshift(c, 1)
			end

			local packed = symbols[index + i] * 32 + len

			for j = reversed, FAST_SIZE - 1, lshift(1, len) do
				fast[j] = packed
			end

			code = code + 1
		end

		index = index + counts[len]
		code = lshift(code, 1)
	end

	return {fast = fast, counts = counts, symbols = symbols}
end

local function decode_slow(state, t)
	local counts = t.counts
	local code = 0
	local first = 0
	local index = 0

	for len = 1, 15 do
		code = bor(code, noeof(read_bits(state, 1)))
		local count = counts[len]

		if code - first < count then return t.symbols[index + code - first] end

		index = index + count
		first = lshift(first + count, 1)
		code = lshift(code, 1)
	end

	runtime_error("invalid huffman code")
end

local function decode_symbol(state, t)
	fill_bits(state, FASTBITS)
	local packed = t.fast[band(state.bitbuf, FAST_MASK)]
	local nbits = band(packed, 31)

	if nbits ~= 0 and nbits <= state.bitcount then
		state.bitbuf = rshift(state.bitbuf, nbits)
		state.bitcount = state.bitcount - nbits
		return rshift(packed, 5)
	end

	return decode_slow(state, t)
end

local function parse_zstring(buf)
	repeat
		local by = read_bits(buf, 8)

		if not by then runtime_error("invalid header") end	
	until by == 0
end

local function parse_gzip_header(buf)
	local FLG_FHCRC = 2 ^ 1
	local FLG_FEXTRA = 2 ^ 2
	local FLG_FNAME = 2 ^ 3
	local FLG_FCOMMENT = 2 ^ 4
	local id1 = read_bits(buf, 8)
	local id2 = read_bits(buf, 8)

	if id1 ~= 31 or id2 ~= 139 then runtime_error("not in gzip format") end

	local cm = read_bits(buf, 8)
	local flg = read_bits(buf, 8)
	local mtime = read_bits(buf, 32)
	local xfl = read_bits(buf, 8)
	local os = read_bits(buf, 8)

	if DEBUG then
		debug("CM=", cm)
		debug("FLG=", flg)
		debug("MTIME=", mtime)
		debug("XFL=", xfl)
		debug("OS=", os)
	end

	if not os then runtime_error("invalid header") end

	if hasbit(flg, FLG_FEXTRA) then
		local xlen = read_bits(buf, 16)
		local extra = 0

		for i = 1, xlen do
			extra = read_bits(buf, 8)
		end

		if not extra then runtime_error("invalid header") end
	end

	if hasbit(flg, FLG_FNAME) then parse_zstring(buf) end

	if hasbit(flg, FLG_FCOMMENT) then parse_zstring(buf) end

	if hasbit(flg, FLG_FHCRC) then
		local crc16 = read_bits(buf, 16)

		if not crc16 then runtime_error("invalid header") end

		if DEBUG then debug("CRC16=", crc16) end
	end
end

local function parse_zlib_header(buf)
	local cm = read_bits(buf, 4)
	local cinfo = read_bits(buf, 4)
	local fcheck = read_bits(buf, 5)
	local fdict = read_bits(buf, 1)
	local flevel = read_bits(buf, 2)
	local cmf = cinfo * 16 + cm
	local flg = fcheck + fdict * 32 + flevel * 64

	if cm ~= 8 then
		runtime_error("unrecognized zlib compression method: " .. cm)
	end

	if cinfo > 7 then
		runtime_error("invalid zlib window size: cinfo=" .. cinfo)
	end

	local window_size = 2 ^ (cinfo + 8)

	if (cmf * 256 + flg) % 31 ~= 0 then
		runtime_error("invalid zlib header (bad fcheck sum)")
	end

	if fdict == 1 then
		runtime_error("FIX:TODO - FDICT not currently implemented")
		local dictid_ = read_bits(buf, 32)
	end

	return window_size
end

local function decode_huffman_codes(buf, codelentable, nlit_codes, ndist_codes)
	local init = {}
	local nbits
	local val = 0
	local ncodes = nlit_codes + ndist_codes

	while val < ncodes do
		local codelen = decode_symbol(buf, codelentable)
		local nrepeat

		if codelen <= 15 then
			nrepeat = 1
			nbits = codelen
		elseif codelen == 16 then
			nrepeat = 3 + noeof(read_bits(buf, 2))
		elseif codelen == 17 then
			nrepeat = 3 + noeof(read_bits(buf, 3))
			nbits = 0
		else
			nrepeat = 11 + noeof(read_bits(buf, 7))
			nbits = 0
		end

		for i = 1, nrepeat do
			init[val] = nbits
			val = val + 1
		end
	end

	local dist_init = {}

	for i = 0, ndist_codes - 1 do
		dist_init[i] = init[nlit_codes + i]
	end

	return HuffmanTable(init, nlit_codes), HuffmanTable(dist_init, ndist_codes)
end

local function parse_huffmantables(buf)
	local hlit = noeof(read_bits(buf, 5))
	local hdist = noeof(read_bits(buf, 5))
	local hclen = noeof(read_bits(buf, 4))
	local codelen_init = {}
	local codelen_vals = {16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15}

	for i = 1, hclen + 4 do
		codelen_init[codelen_vals[i]] = noeof(read_bits(buf, 3))
	end

	return decode_huffman_codes(buf, HuffmanTable(codelen_init, 19), hlit + 257, hdist + 1)
end

local LEN_BASE = ffi.new(
	"int32_t[29]",
	{
		3,
		4,
		5,
		6,
		7,
		8,
		9,
		10,
		11,
		13,
		15,
		17,
		19,
		23,
		27,
		31,
		35,
		43,
		51,
		59,
		67,
		83,
		99,
		115,
		131,
		163,
		195,
		227,
		258,
	}
)
local LEN_EXTRA = ffi.new(
	"int32_t[29]",
	{
		0,
		0,
		0,
		0,
		0,
		0,
		0,
		0,
		1,
		1,
		1,
		1,
		2,
		2,
		2,
		2,
		3,
		3,
		3,
		3,
		4,
		4,
		4,
		4,
		5,
		5,
		5,
		5,
		0,
	}
)
local DIST_BASE = ffi.new(
	"int32_t[30]",
	{
		1,
		2,
		3,
		4,
		5,
		7,
		9,
		13,
		17,
		25,
		33,
		49,
		65,
		97,
		129,
		193,
		257,
		385,
		513,
		769,
		1025,
		1537,
		2049,
		3073,
		4097,
		6145,
		8193,
		12289,
		16385,
		24577,
	}
)
local DIST_EXTRA = ffi.new(
	"int32_t[30]",
	{
		0,
		0,
		0,
		0,
		1,
		1,
		2,
		2,
		3,
		3,
		4,
		4,
		5,
		5,
		6,
		6,
		7,
		7,
		8,
		8,
		9,
		9,
		10,
		10,
		11,
		11,
		12,
		12,
		13,
		13,
	}
)
local COPY_FFI_THRESHOLD = 32

local function inflate_huffman_block(state, outstate, lit, dist)
	local ptr = state.ptr
	local size = state.size
	local pos = state.pos
	local bitbuf = state.bitbuf
	local bitcount = state.bitcount
	local outbuf = outstate.outbuf
	local outptr = outstate.outptr
	local outpos = outstate.outpos
	local outcap = outbuf.ByteSize
	local lit_fast = lit.fast
	local dist_fast = dist.fast

	while true do
		while bitcount <= 24 and pos < size do
			bitbuf = bor(bitbuf, lshift(ptr[pos], bitcount))
			pos = pos + 1
			bitcount = bitcount + 8
		end

		local packed = lit_fast[band(bitbuf, FAST_MASK)]
		local nbits = band(packed, 31)
		local sym

		if nbits ~= 0 and nbits <= bitcount then
			bitbuf = rshift(bitbuf, nbits)
			bitcount = bitcount - nbits
			sym = rshift(packed, 5)
		else
			state.pos = pos
			state.bitbuf = bitbuf
			state.bitcount = bitcount
			sym = decode_slow(state, lit)
			pos = state.pos
			bitbuf = state.bitbuf
			bitcount = state.bitcount
		end

		if sym < 256 then
			if outpos >= outcap then
				ensure_out_capacity(outstate, outpos + 1)
				outptr = outstate.outptr
				outcap = outbuf.ByteSize
			end

			outptr[outpos] = sym
			outpos = outpos + 1
		elseif sym == 256 then
			break
		else
			sym = sym - 257

			if sym >= 29 then runtime_error("invalid length code: " .. (sym + 257)) end

			while bitcount <= 24 and pos < size do
				bitbuf = bor(bitbuf, lshift(ptr[pos], bitcount))
				pos = pos + 1
				bitcount = bitcount + 8
			end

			local extra = LEN_EXTRA[sym]

			if bitcount < extra then runtime_error("unexpected end of file") end

			local len = LEN_BASE[sym] + band(bitbuf, lshift(1, extra) - 1)
			bitbuf = rshift(bitbuf, extra)
			bitcount = bitcount - extra

			while bitcount <= 24 and pos < size do
				bitbuf = bor(bitbuf, lshift(ptr[pos], bitcount))
				pos = pos + 1
				bitcount = bitcount + 8
			end

			packed = dist_fast[band(bitbuf, FAST_MASK)]
			nbits = band(packed, 31)

			if nbits ~= 0 and nbits <= bitcount then
				bitbuf = rshift(bitbuf, nbits)
				bitcount = bitcount - nbits
				sym = rshift(packed, 5)
			else
				state.pos = pos
				state.bitbuf = bitbuf
				state.bitcount = bitcount
				sym = decode_slow(state, dist)
				pos = state.pos
				bitbuf = state.bitbuf
				bitcount = state.bitcount
			end

			if sym >= 30 then runtime_error("invalid distance code: " .. sym) end

			while bitcount <= 24 and pos < size do
				bitbuf = bor(bitbuf, lshift(ptr[pos], bitcount))
				pos = pos + 1
				bitcount = bitcount + 8
			end

			extra = DIST_EXTRA[sym]

			if bitcount < extra then runtime_error("unexpected end of file") end

			local distance = DIST_BASE[sym] + band(bitbuf, lshift(1, extra) - 1)
			bitbuf = rshift(bitbuf, extra)
			bitcount = bitcount - extra

			if distance > outpos then runtime_error("invalid distance: " .. distance) end

			if outpos + len > outcap then
				ensure_out_capacity(outstate, outpos + len)
				outptr = outstate.outptr
				outcap = outbuf.ByteSize
			end

			local src = outpos - distance

			if distance >= len and len >= COPY_FFI_THRESHOLD then
				ffi.copy(outptr + outpos, outptr + src, len)
			else
				for i = 0, len - 1 do
					outptr[outpos + i] = outptr[src + i]
				end
			end

			outpos = outpos + len
		end
	end

	state.pos = pos
	state.bitbuf = bitbuf
	state.bitcount = bitcount
	outstate.outpos = outpos
end

local fixed_littable
local fixed_disttable

do
	local lengths = {}

	for sym = 0, 287 do
		lengths[sym] = sym < 144 and 8 or sym < 256 and 9 or sym < 280 and 7 or 8
	end

	fixed_littable = HuffmanTable(lengths, 288)
	lengths = {}

	for sym = 0, 29 do
		lengths[sym] = 5
	end

	fixed_disttable = HuffmanTable(lengths, 30)
end

local function parse_block(buf, outstate)
	local bfinal = noeof(read_bits(buf, 1))
	local btype = noeof(read_bits(buf, 2))

	if btype == 0 then
		align_to_byte(buf)
		local len = noeof(read_bits(buf, 16))
		noeof(read_bits(buf, 16))

		for i = 1, len do
			output(outstate, noeof(read_bits(buf, 8)))
		end
	elseif btype == 1 then
		inflate_huffman_block(buf, outstate, fixed_littable, fixed_disttable)
	elseif btype == 2 then
		inflate_huffman_block(buf, outstate, parse_huffmantables(buf))
	else
		runtime_error("unrecognized compression type")
	end

	return bfinal ~= 0
end

function deflate.inflate(t)
	local inbuf = get_input_state(t.input)
	local outbuf = get_output_buffer(t.output)
	local outstate = make_outstate(outbuf)

	repeat
		local is_final = parse_block(inbuf, outstate)

		if DEBUG then
			debug(
				"Block complete, output size:",
				outstate.outpos,
				"input pos:",
				inbuf.pos
			)
		end	
	until is_final

	if DEBUG then debug("Inflation complete, output size:", outstate.outpos) end

	outbuf.Position = outstate.outpos
	outbuf:SetPosition(0)
	return outbuf, outstate.outpos
end

local inflate = deflate.inflate

function deflate.gunzip(t)
	local inbuf = get_input_state(t.input)
	local outbuf = get_output_buffer(t.output)
	local disable_crc = t.disable_crc

	if disable_crc == nil then disable_crc = false end

	parse_gzip_header(inbuf)
	local data_crc32 = 0
	local size

	if disable_crc then
		_, size = inflate{input = inbuf, output = outbuf}
	else
		local crc_outbuf = get_output_buffer(nil)
		inflate{input = inbuf, output = crc_outbuf}
		crc_outbuf:SetPosition(0)

		while not crc_outbuf:TheEnd() do
			local byte = crc_outbuf:ReadByte()
			data_crc32 = crc32(byte, data_crc32)
			outbuf:WriteByte(byte)
		end

		size = outbuf:GetPosition()
	end

	align_to_byte(inbuf)
	local expected_crc32 = read_bits(inbuf, 32)
	local isize = read_bits(inbuf, 32)

	if DEBUG then
		debug("crc32=", expected_crc32)
		debug("isize=", isize)
	end

	if not disable_crc and data_crc32 then
		if data_crc32 ~= expected_crc32 then
			runtime_error("invalid compressed data--crc error")
		end
	end

	if not input_the_end(inbuf) then warn("trailing garbage ignored") end

	outbuf:SetPosition(0)
	return outbuf, size
end

function deflate.adler32(byte, crc)
	local s1 = crc % 65536
	local s2 = (crc - s1) / 65536
	s1 = (s1 + byte) % 65521
	s2 = (s2 + s1) % 65521
	return s2 * 65536 + s1
end

function deflate.inflate_zlib(t)
	local inbuf = get_input_state(t.input)
	local outbuf = get_output_buffer(t.output)
	local disable_crc = t.disable_crc

	if disable_crc == nil then disable_crc = false end

	local window_size_ = parse_zlib_header(inbuf)
	local data_adler32 = 1
	local size

	if disable_crc then
		_, size = inflate{input = inbuf, output = outbuf}
	else
		local crc_outbuf = get_output_buffer(nil)
		inflate{input = inbuf, output = crc_outbuf}
		crc_outbuf:SetPosition(0)

		while not crc_outbuf:TheEnd() do
			local byte = crc_outbuf:ReadByte()
			data_adler32 = deflate.adler32(byte, data_adler32)
			outbuf:WriteByte(byte)
		end

		size = outbuf:GetPosition()
	end

	align_to_byte(inbuf)
	local b3 = read_bits(inbuf, 8)
	local b2 = read_bits(inbuf, 8)
	local b1 = read_bits(inbuf, 8)
	local b0 = read_bits(inbuf, 8)
	local expected_adler32 = ((b3 * 256 + b2) * 256 + b1) * 256 + b0

	if DEBUG then debug("alder32=", expected_adler32) end

	if not disable_crc then
		if data_adler32 ~= expected_adler32 then
			runtime_error("invalid compressed data--crc error")
		end
	end

	if not input_the_end(inbuf) then warn("trailing garbage ignored") end

	outbuf:SetPosition(0)
	return outbuf, size
end

local function looks_like_gzip(input)
	return #input >= 2 and input:byte(1) == 0x1f and input:byte(2) == 0x8b
end

local function looks_like_zlib(input)
	if #input < 2 then return false end

	local cmf = input:byte(1)
	local flg = input:byte(2)
	local cm = cmf % 16
	local cinfo = math.floor(cmf / 16)

	if cm ~= 8 then return false end

	if cinfo > 7 then return false end

	return (cmf * 256 + flg) % 31 == 0
end

function deflate.Decode(str, format, output)
	local opts = {
		input = Buffer.New(str),
		output = output,
		disable_crc = true,
	}

	if format == "gzip" then
		return deflate.gunzip(opts)
	elseif format == "zlib" then
		return deflate.inflate_zlib(opts)
	elseif format == "raw" then
		return deflate.inflate(opts)
	elseif format ~= nil and format ~= "auto" then
		runtime_error("unknown deflate container format: " .. tostring(format))
	end

	if looks_like_gzip(str) then return deflate.gunzip(opts) end

	if looks_like_zlib(str) then
		local ok, result, size = pcall(deflate.inflate_zlib, opts)

		if ok then return result, size end
	end

	return deflate.inflate(opts)
end

function deflate.Adler32(input, length)
	local s1, s2 = 1, 0
	local i = 0

	while i < length do
		local stop = math.min(i + 5552, length)

		for j = i, stop - 1 do
			s1 = s1 + input[j]
			s2 = s2 + s1
		end

		s1 = s1 % 65521
		s2 = s2 % 65521
		i = stop
	end

	return s2 * 65536 + s1
end

do
	local bxor = bit.bxor
	local math_min = math.min
	local math_ceil = math.ceil
	local uint8_array = ffi.typeof("uint8_t[?]")
	local uint32_array = ffi.typeof("uint32_t[?]")
	local HASH_SIZE = 32768
	local HASH_MASK = HASH_SIZE - 1
	local WINDOW_SIZE = 32768
	local TOO_FAR = 4096
	local SYMBOL_LIMIT = 32768
	local LEN_BASE = uint16_array(
		29,
		{
			3,
			4,
			5,
			6,
			7,
			8,
			9,
			10,
			11,
			13,
			15,
			17,
			19,
			23,
			27,
			31,
			35,
			43,
			51,
			59,
			67,
			83,
			99,
			115,
			131,
			163,
			195,
			227,
			258,
		}
	)
	local LEN_EXTRA = uint16_array(
		29,
		{
			0,
			0,
			0,
			0,
			0,
			0,
			0,
			0,
			1,
			1,
			1,
			1,
			2,
			2,
			2,
			2,
			3,
			3,
			3,
			3,
			4,
			4,
			4,
			4,
			5,
			5,
			5,
			5,
			0,
		}
	)
	local DIST_BASE = uint16_array(
		30,
		{
			1,
			2,
			3,
			4,
			5,
			7,
			9,
			13,
			17,
			25,
			33,
			49,
			65,
			97,
			129,
			193,
			257,
			385,
			513,
			769,
			1025,
			1537,
			2049,
			3073,
			4097,
			6145,
			8193,
			12289,
			16385,
			24577,
		}
	)
	local DIST_EXTRA = uint16_array(
		30,
		{
			0,
			0,
			0,
			0,
			1,
			1,
			2,
			2,
			3,
			3,
			4,
			4,
			5,
			5,
			6,
			6,
			7,
			7,
			8,
			8,
			9,
			9,
			10,
			10,
			11,
			11,
			12,
			12,
			13,
			13,
		}
	)
	local CODE_LENGTH_ORDER = {[0] = 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15}
	local length_symbol = uint8_array(259)
	local distance_symbol = uint8_array(512)
	-- a loop over the symbols with one over the lengths of each inside of it is miscompiled by luajit on arm64 now and
	-- then: only the first length of each symbol is set, and everything that is encoded is broken
	local symbol = 0

	for length = 3, 258 do
		while symbol < 28 and LEN_BASE[symbol + 1] <= length do
			symbol = symbol + 1
		end

		length_symbol[length] = symbol
	end

	symbol = 0

	for distance = 1, WINDOW_SIZE do
		while symbol < 29 and DIST_BASE[symbol + 1] <= distance do
			symbol = symbol + 1
		end

		distance_symbol[distance <= 256 and
		distance - 1 or
		256 + rshift(distance - 1, 7)] = symbol
	end

	local head = int32_array(HASH_SIZE)
	local symbol_value = uint16_array(SYMBOL_LIMIT)
	local symbol_distance = uint16_array(SYMBOL_LIMIT)
	local literal_freq = uint32_array(286)
	local distance_freq = uint32_array(30)
	local literal_lengths = uint8_array(288)
	local literal_codes = uint16_array(288)
	local distance_lengths = uint8_array(30)
	local distance_codes = uint16_array(30)
	local code_length_lengths = uint8_array(19)
	local code_length_codes = uint16_array(19)
	local fixed_literal_lengths = uint8_array(288)
	local fixed_literal_codes = uint16_array(288)
	local fixed_distance_lengths = uint8_array(30)
	local fixed_distance_codes = uint16_array(30)
	local input
	local out_buf, out_cap, out_pos
	local bit_buf, bit_count
	local symbol_count, block_start, emitted

	local function build_lengths(freq, count, limit, lengths)
		local scaled = {}

		for i = 0, count - 1 do
			scaled[i] = freq[i]
		end

		while true do
			local keys = {}

			for i = 0, count - 1 do
				if scaled[i] > 0 then keys[#keys + 1] = scaled[i] * 1024 + i end
			end

			if #keys == 0 then keys[1] = 1024 end

			if #keys == 1 then keys[2] = 1024 + (keys[1] % 1024 == 0 and 1 or 0) end

			table.sort(keys)
			local leaves = #keys
			local weight = {}
			local parent = {}

			for k = 1, leaves do
				weight[k] = math_floor(keys[k] / 1024)
			end

			local leaf = 1
			local node = leaves + 1
			local next_node = leaves + 1

			for _ = 1, leaves - 1 do
				local sum = 0

				for _ = 1, 2 do
					local pick

					if leaf <= leaves and (node >= next_node or weight[leaf] <= weight[node]) then
						pick = leaf
						leaf = leaf + 1
					else
						pick = node
						node = node + 1
					end

					parent[pick] = next_node
					sum = sum + weight[pick]
				end

				weight[next_node] = sum
				next_node = next_node + 1
			end

			local depth = {[next_node - 1] = 0}
			local max_depth = 0

			for k = next_node - 2, 1, -1 do
				depth[k] = depth[parent[k]] + 1

				if k <= leaves and depth[k] > max_depth then max_depth = depth[k] end
			end

			if max_depth <= limit then
				ffi.fill(lengths, count, 0)

				for k = 1, leaves do
					lengths[keys[k] % 1024] = depth[k]
				end

				return
			end

			for i = 0, count - 1 do
				scaled[i] = math_ceil(scaled[i] / 2)
			end
		end
	end

	local function assign_codes(lengths, count, codes)
		local length_count = {}
		local next_code = {}

		for bits = 0, 15 do
			length_count[bits] = 0
		end

		for i = 0, count - 1 do
			length_count[lengths[i]] = length_count[lengths[i]] + 1
		end

		length_count[0] = 0
		local code = 0

		for bits = 1, 15 do
			code = lshift(code + length_count[bits - 1], 1)
			next_code[bits] = code
		end

		for i = 0, count - 1 do
			local bits = lengths[i]

			if bits > 0 then
				local c = next_code[bits]
				next_code[bits] = c + 1
				local reversed = 0

				for _ = 1, bits do
					reversed = bor(lshift(reversed, 1), band(c, 1))
					c = rshift(c, 1)
				end

				codes[i] = reversed
			end
		end
	end

	for i = 0, 287 do
		fixed_literal_lengths[i] = i < 144 and 8 or i < 256 and 9 or i < 280 and 7 or 8
	end

	for i = 0, 29 do
		fixed_distance_lengths[i] = 5
	end

	assign_codes(fixed_literal_lengths, 288, fixed_literal_codes)
	assign_codes(fixed_distance_lengths, 30, fixed_distance_codes)

	local function ensure_capacity(needed)
		if needed <= out_cap then return end

		local new_cap = math_max(needed, out_cap * 2)
		local new_buf = uint8_array(new_cap)
		ffi.copy(new_buf, out_buf, out_pos)
		out_buf = new_buf
		out_cap = new_cap
	end

	local function put_bits(value, count)
		bit_buf = bor(bit_buf, lshift(value, bit_count))
		bit_count = bit_count + count

		if bit_count >= 8 then
			out_buf[out_pos] = band(bit_buf, 255)
			out_pos = out_pos + 1
			bit_buf = rshift(bit_buf, 8)
			bit_count = bit_count - 8

			if bit_count >= 8 then
				out_buf[out_pos] = band(bit_buf, 255)
				out_pos = out_pos + 1
				bit_buf = rshift(bit_buf, 8)
				bit_count = bit_count - 8
			end
		end
	end

	local function align_bits()
		if bit_count > 0 then
			out_buf[out_pos] = band(bit_buf, 255)
			out_pos = out_pos + 1
		end

		bit_buf = 0
		bit_count = 0
	end

	local function put_symbols(lit_lengths, lit_codes, dist_lengths, dist_codes)
		for i = 0, symbol_count - 1 do
			local value = symbol_value[i]
			local distance = symbol_distance[i]

			if distance == 0 then
				put_bits(lit_codes[value], lit_lengths[value])
			else
				local ls = length_symbol[value]
				put_bits(lit_codes[257 + ls], lit_lengths[257 + ls])
				put_bits(value - LEN_BASE[ls], LEN_EXTRA[ls])
				local ds = distance <= 256 and
					distance_symbol[distance - 1] or
					distance_symbol[256 + rshift(distance - 1, 7)]
				put_bits(dist_codes[ds], dist_lengths[ds])
				put_bits(distance - DIST_BASE[ds], DIST_EXTRA[ds])
			end
		end

		put_bits(lit_codes[256], lit_lengths[256])
	end

	local function flush_block(final)
		local raw_length = emitted - block_start
		local stored_chunks = math_max(math_ceil(raw_length / 65535), 1)
		ensure_capacity(out_pos + raw_length + stored_chunks * 5 + 2048)
		literal_freq[256] = 1
		build_lengths(literal_freq, 286, 15, literal_lengths)
		build_lengths(distance_freq, 30, 15, distance_lengths)
		local extra_bits = 0
		local dynamic_bits = 0
		local fixed_bits = 0

		for i = 0, 285 do
			local freq = literal_freq[i]
			dynamic_bits = dynamic_bits + freq * literal_lengths[i]
			fixed_bits = fixed_bits + freq * fixed_literal_lengths[i]

			if i >= 257 then extra_bits = extra_bits + freq * LEN_EXTRA[i - 257] end
		end

		for i = 0, 29 do
			local freq = distance_freq[i]
			dynamic_bits = dynamic_bits + freq * distance_lengths[i]
			fixed_bits = fixed_bits + freq * 5
			extra_bits = extra_bits + freq * DIST_EXTRA[i]
		end

		local literal_count = 286

		while literal_count > 257 and literal_lengths[literal_count - 1] == 0 do
			literal_count = literal_count - 1
		end

		local distance_count = 30

		while distance_count > 1 and distance_lengths[distance_count - 1] == 0 do
			distance_count = distance_count - 1
		end

		local sequence = {}

		for i = 0, literal_count - 1 do
			sequence[i] = literal_lengths[i]
		end

		for i = 0, distance_count - 1 do
			sequence[literal_count + i] = distance_lengths[i]
		end

		local total = literal_count + distance_count
		local rle_codes = {}
		local rle_extra = {}
		local code_length_freq = {}

		for i = 0, 18 do
			code_length_freq[i] = 0
		end

		local i = 0

		while i < total do
			local value = sequence[i]
			local run = 1

			while i + run < total and sequence[i + run] == value do
				run = run + 1
			end

			i = i + run

			if value == 0 then
				while run >= 11 do
					local n = math_min(run, 138)
					rle_codes[#rle_codes + 1] = 18
					rle_extra[#rle_codes] = n - 11
					run = run - n
				end

				if run >= 3 then
					rle_codes[#rle_codes + 1] = 17
					rle_extra[#rle_codes] = run - 3
					run = 0
				end
			else
				rle_codes[#rle_codes + 1] = value
				rle_extra[#rle_codes] = 0
				run = run - 1

				while run >= 3 do
					local n = math_min(run, 6)
					rle_codes[#rle_codes + 1] = 16
					rle_extra[#rle_codes] = n - 3
					run = run - n
				end
			end

			for _ = 1, run do
				rle_codes[#rle_codes + 1] = value
				rle_extra[#rle_codes] = 0
			end
		end

		for k = 1, #rle_codes do
			code_length_freq[rle_codes[k]] = code_length_freq[rle_codes[k]] + 1
		end

		build_lengths(code_length_freq, 19, 7, code_length_lengths)
		local code_length_count = 19

		while
			code_length_count > 4 and
			code_length_lengths[CODE_LENGTH_ORDER[code_length_count - 1]] == 0
		do
			code_length_count = code_length_count - 1
		end

		dynamic_bits = dynamic_bits + 3 + 14 + code_length_count * 3 + extra_bits

		for k = 1, #rle_codes do
			local code = rle_codes[k]
			dynamic_bits = dynamic_bits + code_length_lengths[code] + (
					code == 16 and
					2 or
					code == 17 and
					3 or
					code == 18 and
					7 or
					0
				)
		end

		fixed_bits = fixed_bits + 3 + extra_bits
		local stored_bits = (raw_length + stored_chunks * 5) * 8 + 7

		if stored_bits <= dynamic_bits and stored_bits <= fixed_bits then
			local offset = block_start
			local remaining = raw_length

			for chunk = 1, stored_chunks do
				local size = math_min(remaining, 65535)
				put_bits(chunk == stored_chunks and final or 0, 1)
				put_bits(0, 2)
				align_bits()
				out_buf[out_pos] = band(size, 255)
				out_buf[out_pos + 1] = rshift(size, 8)
				out_buf[out_pos + 2] = band(bxor(size, 0xFFFF), 255)
				out_buf[out_pos + 3] = rshift(bxor(size, 0xFFFF), 8)
				ffi.copy(out_buf + out_pos + 4, input + offset, size)
				out_pos = out_pos + 4 + size
				offset = offset + size
				remaining = remaining - size
			end
		elseif fixed_bits <= dynamic_bits then
			put_bits(final, 1)
			put_bits(1, 2)
			put_symbols(
				fixed_literal_lengths,
				fixed_literal_codes,
				fixed_distance_lengths,
				fixed_distance_codes
			)
		else
			assign_codes(literal_lengths, 286, literal_codes)
			assign_codes(distance_lengths, 30, distance_codes)
			assign_codes(code_length_lengths, 19, code_length_codes)
			put_bits(final, 1)
			put_bits(2, 2)
			put_bits(literal_count - 257, 5)
			put_bits(distance_count - 1, 5)
			put_bits(code_length_count - 4, 4)

			for k = 0, code_length_count - 1 do
				put_bits(code_length_lengths[CODE_LENGTH_ORDER[k]], 3)
			end

			for k = 1, #rle_codes do
				local code = rle_codes[k]
				put_bits(code_length_codes[code], code_length_lengths[code])

				if code == 16 then
					put_bits(rle_extra[k], 2)
				elseif code == 17 then
					put_bits(rle_extra[k], 3)
				elseif code == 18 then
					put_bits(rle_extra[k], 7)
				end
			end

			put_symbols(literal_lengths, literal_codes, distance_lengths, distance_codes)
		end

		symbol_count = 0
		block_start = emitted
		ffi.fill(literal_freq, 286 * 4, 0)
		ffi.fill(distance_freq, 30 * 4, 0)
	end

	local function emit_literal(value)
		symbol_value[symbol_count] = value
		symbol_distance[symbol_count] = 0
		literal_freq[value] = literal_freq[value] + 1
		symbol_count = symbol_count + 1
		emitted = emitted + 1

		if symbol_count == SYMBOL_LIMIT then flush_block(0) end
	end

	local function emit_match(length, distance)
		symbol_value[symbol_count] = length
		symbol_distance[symbol_count] = distance
		local ls = 257 + length_symbol[length]
		literal_freq[ls] = literal_freq[ls] + 1
		local ds = distance <= 256 and
			distance_symbol[distance - 1] or
			distance_symbol[256 + rshift(distance - 1, 7)]
		distance_freq[ds] = distance_freq[ds] + 1
		symbol_count = symbol_count + 1
		emitted = emitted + length

		if symbol_count == SYMBOL_LIMIT then flush_block(0) end
	end

	function deflate.Encode(data, length, min_match)
		input = data
		out_cap = math_floor(length / 2) + 4096
		out_buf = uint8_array(out_cap)
		out_buf[0] = 0x78
		out_buf[1] = 0x9C
		out_pos = 2
		bit_buf = 0
		bit_count = 0
		symbol_count = 0
		block_start = 0
		emitted = 0
		ffi.fill(head, HASH_SIZE * 4, 0xFF)
		ffi.fill(literal_freq, 286 * 4, 0)
		ffi.fill(distance_freq, 30 * 4, 0)
		local pos = 0

		while pos < length do
			local match_length = 0
			local distance = 0

			if pos + 2 < length then
				local h = band(bxor(lshift(data[pos], 10), lshift(data[pos + 1], 5), data[pos + 2]), HASH_MASK)
				local candidate = head[h]
				head[h] = pos

				if candidate >= 0 and pos - candidate <= WINDOW_SIZE then
					local max_length = math_min(258, length - pos)
					local n = 0

					while n < max_length and data[candidate + n] == data[pos + n] do
						n = n + 1
					end

					if n >= min_match and not (n == 3 and pos - candidate > TOO_FAR) then
						match_length = n
						distance = pos - candidate
					end
				end
			end

			if match_length > 0 then
				emit_match(match_length, distance)

				for p = pos + 1, math_min(pos + match_length - 1, length - 3) do
					head[band(bxor(lshift(data[p], 10), lshift(data[p + 1], 5), data[p + 2]), HASH_MASK)] = p
				end

				pos = pos + match_length
			else
				emit_literal(data[pos])
				pos = pos + 1
			end
		end

		flush_block(1)
		align_bits()
		ensure_capacity(out_pos + 4)
		local adler = deflate.Adler32(data, length)
		out_buf[out_pos] = band(rshift(adler, 24), 255)
		out_buf[out_pos + 1] = band(rshift(adler, 16), 255)
		out_buf[out_pos + 2] = band(rshift(adler, 8), 255)
		out_buf[out_pos + 3] = band(adler, 255)
		local str = ffi.string(out_buf, out_pos + 4)
		out_buf = nil
		input = nil
		return str
	end
end

deflate.thread_job = [[
	local input = ...
	local ffi = require("ffi")
	local deflate = import("goluwa/codecs/deflate.lua")
	local out, size = deflate.Decode(input.data, input.format)
	return {size = size}, ffi.string(out.Buffer, size)
]]

function deflate.DecodeJob(str, format)
	return import("goluwa/thread_pool.lua").Run(deflate.thread_job, {data = str, format = format}, #str)
end

return deflate
