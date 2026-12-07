local ffi = require("ffi")
local oodle = {}
local band, bor, rshift, lshift = bit.band, bit.bor, bit.rshift, bit.lshift
local floor = math.floor
local uint8_array_t = ffi.typeof("uint8_t[?]")
local int32_array_t = ffi.typeof("int32_t[?]")
local POW2 = {}

for i = 0, 40 do
	POW2[i] = 2 ^ i
end

local TWO32 = 4294967296
local CODE_PREFIX_ORG = {[0] = 0x0, 0x0, 0x2, 0x6, 0xE, 0x1E, 0x3E, 0x7E, 0xFE, 0x1FE, 0x2FE, 0x3FE}

local function fail(message)
	error("oodle: " .. message, 2)
end

local function clz32(x)
	if x <= 0 then return 32 end

	local n = 0

	if x < 65536 then
		n = n + 16
		x = x * 65536
	end

	if x < 16777216 then
		n = n + 8
		x = x * 256
	end

	if x < 268435456 then
		n = n + 4
		x = x * 16
	end

	if x < 1073741824 then
		n = n + 2
		x = x * 4
	end

	if x < 2147483648 then n = n + 1 end

	return n
end

-- msb first reader over a 32 bit window, like oodle's BitReader
local Reader = {}
Reader.__index = Reader

local function new_reader(src, p, p_end, backwards)
	local r = setmetatable(
		{src = src, p = p, p_end = p_end, bits = 0, bitpos = 24, backwards = backwards},
		Reader
	)
	r:Refill()
	return r
end

function Reader:Refill()
	local src = self.src

	if self.backwards then
		while self.bitpos > 0 do
			self.p = self.p - 1
			local byte = self.p >= self.p_end and src[self.p] or 0
			self.bits = self.bits + byte * POW2[self.bitpos]
			self.bitpos = self.bitpos - 8
		end
	else
		while self.bitpos > 0 do
			local byte = self.p < self.p_end and src[self.p] or 0
			self.bits = self.bits + byte * POW2[self.bitpos]
			self.bitpos = self.bitpos - 8
			self.p = self.p + 1
		end
	end
end

function Reader:ReadBitsNoRefill(n)
	if n == 0 then return 0 end

	local r = floor(self.bits / POW2[32 - n])
	self.bits = (self.bits * POW2[n]) % TWO32
	self.bitpos = self.bitpos + n
	return r
end

function Reader:ReadBit()
	local r = self:ReadBitsNoRefill(1)
	self:Refill()
	return r
end

function Reader:ReadBits(n)
	local r = self:ReadBitsNoRefill(n)
	self:Refill()
	return r
end

function Reader:ReadGamma()
	local n = clz32(self.bits)
	return self:ReadBitsNoRefill(2 * (n + 1)) - 2 + 1
end

function Reader:ReadMoreThan24Bits(n)
	local rv

	if n <= 24 then
		rv = self:ReadBitsNoRefill(n)
	else
		rv = self:ReadBitsNoRefill(24) * POW2[n - 24]
		self:Refill()
		rv = rv + self:ReadBitsNoRefill(n - 24)
	end

	self:Refill()
	return rv
end

function Reader:ReadDistance(v)
	local rv

	if v < 0xF0 then
		local n = rshift(v, 4) + 4
		local w = self:ReadBitsNoRefill(n)
		rv = (w + POW2[n]) * 16 + band(v, 0xF) - 248
	else
		local n = v - 0xF0 + 4
		local w = self:ReadBitsNoRefill(n)
		rv = 8322816 + (w + POW2[n]) * 4096
		self:Refill()
		rv = rv + self:ReadBitsNoRefill(12)
	end

	self:Refill()
	return rv
end

function Reader:ReadLength()
	local n = clz32(self.bits)

	if n > 12 then fail("bad length") end

	self:ReadBitsNoRefill(n)
	self:Refill()
	n = n + 7
	local rv = self:ReadBitsNoRefill(n) - 64
	self:Refill()
	return rv
end

local function make_lut(code_prefix, syms)
	local bits2len = uint8_array_t(2048)
	local bits2sym = uint8_array_t(2048)
	local slot = 0

	for i = 1, 10 do
		local start = CODE_PREFIX_ORG[i]
		local count = code_prefix[i] - start

		if count > 0 then
			local step = POW2[11 - i]
			local num = count * step

			if slot + num > 2048 then fail("bad huffman table") end

			ffi.fill(bits2len + slot, num, i)

			for j = 0, count - 1 do
				ffi.fill(bits2sym + slot + j * step, step, syms[start + j])
			end

			slot = slot + num
		end
	end

	local count11 = code_prefix[11] - CODE_PREFIX_ORG[11]

	if count11 > 0 then
		if slot + count11 > 2048 then fail("bad huffman table") end

		ffi.fill(bits2len + slot, count11, 11)

		for j = 0, count11 - 1 do
			bits2sym[slot + j] = syms[CODE_PREFIX_ORG[11] + j]
		end

		slot = slot + count11
	end

	if slot ~= 2048 then fail("incomplete huffman table") end

	local rev_len = uint8_array_t(2048)
	local rev_sym = uint8_array_t(2048)

	for i = 0, 2047 do
		local r = 0
		local x = i

		for _ = 1, 11 do
			r = r * 2 + band(x, 1)
			x = rshift(x, 1)
		end

		rev_len[i] = bits2len[r]
		rev_sym[i] = bits2sym[r]
	end

	return rev_len, rev_sym
end

local function read_code_lengths_old(br, syms, code_prefix)
	if br:ReadBitsNoRefill(1) == 1 then
		local sym, num_symbols = 0, 0
		local avg_bits_x4 = 32
		local forced_bits = br:ReadBitsNoRefill(2)
		local threshold = POW2[31 - rshift(20, forced_bits)]
		local skip_initial_zeros = br:ReadBit() == 1

		while sym ~= 256 do
			if skip_initial_zeros then
				if br.bits < 16777216 then fail("bad gamma") end

				sym = sym + br:ReadGamma()

				if sym >= 256 then break end
			end

			br:Refill()
			skip_initial_zeros = true

			if br.bits < 16777216 then fail("bad gamma") end

			local n = br:ReadGamma()

			if sym + n > 256 then fail("too many symbols") end

			br:Refill()
			num_symbols = num_symbols + n

			repeat
				if br.bits < threshold then fail("bad code length") end

				local lz = clz32(br.bits)
				local v = br:ReadBitsNoRefill(lz + forced_bits + 1) + (lz - 1) * POW2[forced_bits]
				local half = floor(v / 2)
				local codelen = (band(v, 1) == 1 and (-half - 1) or half) + rshift(avg_bits_x4 + 2, 2)

				if codelen < 1 or codelen > 11 then fail("bad code length") end

				avg_bits_x4 = codelen + rshift(3 * avg_bits_x4 + 2, 2)
				br:Refill()
				syms[code_prefix[codelen]] = sym
				code_prefix[codelen] = code_prefix[codelen] + 1
				sym = sym + 1
				n = n - 1			
			until n == 0
		end

		if sym ~= 256 or num_symbols < 2 then fail("bad symbol count") end

		return num_symbols
	end

	local num_symbols = br:ReadBitsNoRefill(8)

	if num_symbols == 0 then fail("no symbols") end

	if num_symbols == 1 then
		syms[0] = br:ReadBitsNoRefill(8)
	else
		local codelen_bits = br:ReadBitsNoRefill(3)

		if codelen_bits > 4 then fail("bad codelen bits") end

		for _ = 1, num_symbols do
			br:Refill()
			local sym = br:ReadBitsNoRefill(8)
			local codelen = br:ReadBitsNoRefill(codelen_bits) + 1

			if codelen > 11 then fail("bad code length") end

			syms[code_prefix[codelen]] = sym
			code_prefix[codelen] = code_prefix[codelen] + 1
		end
	end

	return num_symbols
end

local function read_fluff(br, num_symbols)
	if num_symbols == 256 then return 0 end

	local x = 257 - num_symbols

	if x > num_symbols then x = num_symbols end

	x = x * 2
	local y = 32 - clz32(x - 1)
	local v = floor(br.bits / POW2[32 - y])
	local z = POW2[y] - x

	if floor(v / 2) >= z then
		br.bits = (br.bits * POW2[y]) % TWO32
		br.bitpos = br.bitpos + y
		return v - z
	end

	br.bits = (br.bits * POW2[y - 1]) % TWO32
	br.bitpos = br.bitpos + y - 1
	return floor(v / 2)
end

local function read_code_lengths_new(br, syms, code_prefix)
	local forced_bits = br:ReadBitsNoRefill(2)
	local num_symbols = br:ReadBitsNoRefill(8) + 1
	local fluff = read_fluff(br, num_symbols)
	local src = br.src
	-- msb first single bit reader that starts where the 32 bit window starts
	local bitpos = (br.bitpos - 24) % 8
	local p = br.p - floor((24 - br.bitpos + 7) / 8)
	local p_end = br.p_end

	local function read_bit()
		if p >= p_end then fail("golomb rice overrun") end

		local b = band(rshift(src[p], 7 - bitpos), 1)
		bitpos = bitpos + 1

		if bitpos == 8 then
			bitpos = 0
			p = p + 1
		end

		return b
	end

	local code_len = {}
	local total = num_symbols + fluff

	for i = 0, total - 1 do
		local count = 0

		while read_bit() == 0 do
			count = count + 1
		end

		code_len[i] = count
	end

	if forced_bits > 0 then
		for i = 0, num_symbols - 1 do
			local v = 0

			for _ = 1, forced_bits do
				v = v * 2 + read_bit()
			end

			code_len[i] = code_len[i] * POW2[forced_bits] + v
		end
	end

	br.bitpos = 24
	br.p = p
	br.bits = 0
	br:Refill()
	br.bits = (br.bits * POW2[bitpos]) % TWO32
	br.bitpos = br.bitpos + bitpos
	local running_sum = 0x1e

	for i = 0, num_symbols - 1 do
		local v = code_len[i]
		local half = floor(v / 2)
		v = band(v, 1) == 1 and (-half - 1) or half
		local len = v + rshift(running_sum, 2) + 1

		if len < 1 or len > 11 then fail("bad code length") end

		code_len[i] = len
		running_sum = running_sum + v
	end

	local ranges = {}
	local num_ranges = rshift(fluff, 1)
	local sym_idx = 0
	local symlen = num_symbols

	if band(fluff, 1) == 1 then
		br:Refill()
		local v = code_len[symlen]
		symlen = symlen + 1

		if v >= 8 then fail("bad range") end

		sym_idx = br:ReadBitsNoRefill(v + 1) + POW2[v + 1] - 1
	end

	local syms_used = 0

	for i = 1, num_ranges do
		br:Refill()
		local v = code_len[symlen]

		if v >= 9 then fail("bad range") end

		local num = br:ReadBitsNoRefill(v) + POW2[v]
		v = code_len[symlen + 1]

		if v >= 8 then fail("bad range") end

		local space = br:ReadBitsNoRefill(v + 1) + POW2[v + 1] - 1
		ranges[i] = {sym_idx, num}
		syms_used = syms_used + num
		sym_idx = sym_idx + num + space
		symlen = symlen + 2
	end

	if
		sym_idx >= 256 or
		syms_used >= num_symbols or
		sym_idx + num_symbols - syms_used > 256
	then
		fail("bad ranges")
	end

	ranges[num_ranges + 1] = {sym_idx, num_symbols - syms_used}
	local cp = 0

	for _, range in ipairs(ranges) do
		local sym = range[1]

		for _ = 1, range[2] do
			local len = code_len[cp]
			cp = cp + 1
			syms[code_prefix[len]] = sym
			code_prefix[len] = code_prefix[len] + 1
			sym = sym + 1
		end
	end

	return num_symbols
end

local function huffman_streams(src, a, mid, e, out, out_pos, out_end, rev_len, rev_sym)
	local a_acc, a_count = 0, 0
	local b_acc, b_count, b = 0, 0, e
	local c_acc, c_count, c = 0, 0, mid
	local dst = out_pos

	while dst < out_end do
		while a_count <= 24 do
			a_acc = a_acc + (a < mid and src[a] or 0) * POW2[a_count]
			a = a + 1
			a_count = a_count + 8
		end

		local k = a_acc % 2048
		local n = rev_len[k]
		out[dst] = rev_sym[k]
		dst = dst + 1
		a_acc = floor(a_acc / POW2[n])
		a_count = a_count - n

		if dst >= out_end then break end

		while b_count <= 24 do
			b = b - 1
			b_acc = b_acc + (b >= mid and src[b] or 0) * POW2[b_count]
			b_count = b_count + 8
		end

		k = b_acc % 2048
		n = rev_len[k]
		out[dst] = rev_sym[k]
		dst = dst + 1
		b_acc = floor(b_acc / POW2[n])
		b_count = b_count - n

		if dst >= out_end then break end

		while c_count <= 24 do
			c_acc = c_acc + (c < e and src[c] or 0) * POW2[c_count]
			c = c + 1
			c_count = c_count + 8
		end

		k = c_acc % 2048
		n = rev_len[k]
		out[dst] = rev_sym[k]
		dst = dst + 1
		c_acc = floor(c_acc / POW2[n])
		c_count = c_count - n
	end
end

local function decode_huffman(src, pos, size, out, out_pos, out_size, type)
	local src_end = pos + size
	local br = new_reader(src, pos, src_end)
	local syms = uint8_array_t(1280)
	local code_prefix = {}

	for i = 0, 11 do
		code_prefix[i] = CODE_PREFIX_ORG[i]
	end

	local num_symbols

	if br:ReadBitsNoRefill(1) == 0 then
		num_symbols = read_code_lengths_old(br, syms, code_prefix)
	elseif br:ReadBitsNoRefill(1) == 0 then
		num_symbols = read_code_lengths_new(br, syms, code_prefix)
	else
		fail("bad huffman header")
	end

	local p = br.p - floor((24 - br.bitpos) / 8)

	if num_symbols == 1 then
		ffi.fill(out + out_pos, out_size, syms[0])
		return
	end

	local rev_len, rev_sym = make_lut(code_prefix, syms)

	if type == 1 then
		local split_mid = src[p] + src[p + 1] * 256
		p = p + 2
		huffman_streams(
			src,
			p,
			p + split_mid,
			src_end,
			out,
			out_pos,
			out_pos + out_size,
			rev_len,
			rev_sym
		)
	else
		local half = rshift(out_size + 1, 1)
		local split = src[p] + src[p + 1] * 256 + src[p + 2] * 65536
		p = p + 3
		local mid = p + split
		local split_left = src[p] + src[p + 1] * 256
		p = p + 2
		local split_right = src[mid] + src[mid + 1] * 256
		huffman_streams(src, p, p + split_left, mid, out, out_pos, out_pos + half, rev_len, rev_sym)
		huffman_streams(
			src,
			mid + 2,
			mid + 2 + split_right,
			src_end,
			out,
			out_pos + half,
			out_pos + out_size,
			rev_len,
			rev_sym
		)
	end
end

local decode_bytes

local function decode_rle(src, pos, size, out, out_pos, out_size)
	if size <= 1 then
		if size ~= 1 then fail("bad rle") end

		ffi.fill(out + out_pos, out_size, src[pos])
		return
	end

	local cmd_buf, cmd, cmd_end = src, pos + 1, pos + size

	if src[pos] ~= 0 then
		local scratch = uint8_array_t(out_size + size + 16)
		local used, written = decode_bytes(src, pos, pos + size, scratch, 0, out_size + size)
		local rest = size - used
		ffi.copy(scratch + written, src + pos + used, rest)
		cmd_buf, cmd, cmd_end = scratch, 0, written + rest
	end

	local dst, dst_end = out_pos, out_pos + out_size
	local rle_byte = 0

	while cmd < cmd_end do
		local c = cmd_buf[cmd_end - 1]

		if c - 1 >= 0x2f or c == 0 then
			cmd_end = cmd_end - 1
			local copy = band(-1 - c, 0xF)
			local rle = rshift(c, 4)
			ffi.copy(out + dst, cmd_buf + cmd, copy)
			cmd = cmd + copy
			dst = dst + copy
			ffi.fill(out + dst, rle, rle_byte)
			dst = dst + rle
		elseif c >= 0x10 then
			local data = cmd_buf[cmd_end - 2] + cmd_buf[cmd_end - 1] * 256 - 4096
			cmd_end = cmd_end - 2
			local copy = band(data, 0x3F)
			local rle = rshift(data, 6)
			ffi.copy(out + dst, cmd_buf + cmd, copy)
			cmd = cmd + copy
			dst = dst + copy
			ffi.fill(out + dst, rle, rle_byte)
			dst = dst + rle
		elseif c == 1 then
			rle_byte = cmd_buf[cmd]
			cmd = cmd + 1
			cmd_end = cmd_end - 1
		elseif c >= 9 then
			local rle = (cmd_buf[cmd_end - 2] + cmd_buf[cmd_end - 1] * 256 - 0x8ff) * 128
			cmd_end = cmd_end - 2
			ffi.fill(out + dst, rle, rle_byte)
			dst = dst + rle
		else
			local copy = (cmd_buf[cmd_end - 2] + cmd_buf[cmd_end - 1] * 256 - 511) * 64
			cmd_end = cmd_end - 2
			ffi.copy(out + dst, cmd_buf + cmd, copy)
			dst = dst + copy
			cmd = cmd + copy
		end

		if dst > dst_end then fail("rle overrun") end
	end

	if cmd ~= cmd_end or dst ~= dst_end then fail("bad rle stream") end
end

local function decode_recursive(src, pos, size, out, out_pos, out_size)
	if size < 6 then fail("bad recursive block") end

	local n = band(src[pos], 0x7f)

	if n < 2 then fail("bad recursive block") end

	if band(src[pos], 0x80) ~= 0 then
		fail("multi array blocks are not supported")
	end

	local p, src_end = pos + 1, pos + size
	local dst, dst_end = out_pos, out_pos + out_size

	for _ = 1, n do
		local used, written = decode_bytes(src, p, src_end, out, dst, dst_end - dst)
		dst = dst + written
		p = p + used
	end

	if dst ~= dst_end then fail("bad recursive size") end

	return p - pos
end

-- decodes one entropy coded byte array, returns the source bytes used and the bytes written
function decode_bytes(src, pos, src_end, out, out_pos, max_out)
	if src_end - pos < 2 then fail("truncated byte array") end

	local b0 = src[pos]
	local chunk_type = band(rshift(b0, 4), 7)

	if chunk_type == 0 then
		local size, header

		if b0 >= 0x80 then
			size = band(b0 * 256 + src[pos + 1], 0xFFF)
			header = 2
		else
			size = b0 * 65536 + src[pos + 1] * 256 + src[pos + 2]

			if size > 0x3ffff then fail("bad raw size") end

			header = 3
		end

		if size > max_out or src_end - pos - header < size then
			fail("raw block overrun")
		end

		ffi.copy(out + out_pos, src + pos + header, size)
		return header + size, size
	end

	local src_size, dst_size, header

	if b0 >= 0x80 then
		local bits = b0 * 65536 + src[pos + 1] * 256 + src[pos + 2]
		src_size = band(bits, 0x3ff)
		dst_size = src_size + band(rshift(bits, 10), 0x3ff) + 1
		header = 3
	else
		local bits = src[pos + 1] * 16777216 + src[pos + 2] * 65536 + src[pos + 3] * 256 + src[pos + 4]
		src_size = bits % 262144
		dst_size = (floor(bits / 262144) + b0 * 16384) % 262144 + 1

		if src_size >= dst_size then fail("bad entropy sizes") end

		header = 5
	end

	local p = pos + header

	if src_end - p < src_size or dst_size > max_out then
		fail("entropy block overrun")
	end

	if chunk_type == 2 or chunk_type == 4 then
		decode_huffman(src, p, src_size, out, out_pos, dst_size, rshift(chunk_type, 1))
	elseif chunk_type == 5 then
		local used = decode_recursive(src, p, src_size, out, out_pos, dst_size)

		if used ~= src_size then fail("bad recursive block size") end
	elseif chunk_type == 3 then
		decode_rle(src, p, src_size, out, out_pos, dst_size)
	else
		fail("unsupported entropy type " .. chunk_type)
	end

	return header + src_size, dst_size
end

oodle.DecodeBytes = decode_bytes

local function decode_array(src, pos, src_end, max_out)
	local out = uint8_array_t(math.max(max_out, 1))
	local used, written = decode_bytes(src, pos, src_end, out, 0, max_out)
	return out, written, used
end

local function unpack_offsets(
	src,
	pos,
	src_end,
	offs_packed,
	offs_count,
	offs_extra,
	scaling,
	len_packed,
	len_count
)
	local a = new_reader(src, pos, src_end)
	local b = new_reader(src, src_end, pos, true)

	if b.bits < 0x2000 then fail("bad length stream") end

	local n = clz32(b.bits)
	b.bitpos = b.bitpos + n
	b.bits = (b.bits * POW2[n]) % TWO32
	b:Refill()
	n = n + 1
	local u32_len_count = floor(b.bits / POW2[32 - n]) - 1
	b.bitpos = b.bitpos + n
	b.bits = (b.bits * POW2[n]) % TWO32
	b:Refill()
	local offsets = int32_array_t(math.max(offs_count, 1))

	if scaling == 0 then
		local i = 0

		while i < offs_count do
			offsets[i] = -a:ReadDistance(offs_packed[i])
			i = i + 1

			if i >= offs_count then break end

			offsets[i] = -b:ReadDistance(offs_packed[i])
			i = i + 1
		end
	else
		local i = 0

		while i < offs_count do
			local cmd = offs_packed[i]

			if rshift(cmd, 3) > 26 then fail("bad offset") end

			offsets[i] = 8 - (
					(
						8 + band(cmd, 7)
					) * POW2[rshift(cmd, 3)] + a:ReadMoreThan24Bits(rshift(cmd, 3))
				)
			i = i + 1

			if i >= offs_count then break end

			cmd = offs_packed[i]

			if rshift(cmd, 3) > 26 then fail("bad offset") end

			offsets[i] = 8 - (
					(
						8 + band(cmd, 7)
					) * POW2[rshift(cmd, 3)] + b:ReadMoreThan24Bits(rshift(cmd, 3))
				)
			i = i + 1
		end

		if scaling ~= 1 then
			for j = 0, offs_count - 1 do
				offsets[j] = scaling * offsets[j] - offs_extra[j]
			end
		end
	end

	if u32_len_count > 512 then fail("too many long lengths") end

	local long_lengths = {}
	local i = 0

	while i + 1 < u32_len_count do
		long_lengths[i] = a:ReadLength()
		long_lengths[i + 1] = b:ReadLength()
		i = i + 2
	end

	if i < u32_len_count then long_lengths[i] = a:ReadLength() end

	local lengths = int32_array_t(math.max(len_count, 1))
	local long_index = 0

	for j = 0, len_count - 1 do
		local v = len_packed[j]

		if v == 255 then
			v = long_lengths[long_index] + 255
			long_index = long_index + 1
		end

		lengths[j] = v + 3
	end

	if long_index ~= u32_len_count then fail("long length count mismatch") end

	return offsets, lengths
end

local function decode_chunk_lz(src, pos, src_end, dst, dst_pos, dst_count, mode)
	if mode > 1 then fail("bad lz mode " .. mode) end

	if src_end - pos < 13 then fail("lz chunk too small") end

	local start = dst_pos

	if dst_pos == 0 then
		ffi.copy(dst, src + pos, 8)
		pos = pos + 8
	end

	if band(src[pos], 0x80) ~= 0 then fail("excess bytes are not supported") end

	local lits, lit_count, used = decode_array(src, pos, src_end, dst_count)
	pos = pos + used
	local cmds, cmd_count
	cmds, cmd_count, used = decode_array(src, pos, src_end, dst_count)
	pos = pos + used

	if src_end - pos < 3 then fail("lz chunk truncated") end

	local scaling = 0
	local offs_packed, offs_count, offs_extra

	if band(src[pos], 0x80) ~= 0 then
		scaling = src[pos] - 127
		pos = pos + 1
		offs_packed, offs_count, used = decode_array(src, pos, src_end, cmd_count)
		pos = pos + used

		if scaling ~= 1 then
			local extra_count
			offs_extra, extra_count, used = decode_array(src, pos, src_end, offs_count)
			pos = pos + used

			if extra_count ~= offs_count then fail("bad offset extra count") end
		end
	else
		offs_packed, offs_count, used = decode_array(src, pos, src_end, cmd_count)
		pos = pos + used
	end

	local len_packed, len_count
	len_packed, len_count, used = decode_array(src, pos, src_end, rshift(dst_count, 2))
	pos = pos + used
	local offsets, lengths = unpack_offsets(
		src,
		pos,
		src_end,
		offs_packed,
		offs_count,
		offs_extra,
		scaling,
		len_packed,
		len_count
	)
	local d = dst_pos + (dst_pos == 0 and 8 or 0)
	local dst_end = dst_pos + dst_count
	local lit, len_i, offs_i = 0, 0, 0
	local recent = {[3] = -8, [4] = -8, [5] = -8, [6] = 0}
	local last_offset = -8
	local delta = mode == 0

	for ci = 0, cmd_count - 1 do
		local f = cmds[ci]
		local litlen = band(f, 3)
		local offs_index = rshift(f, 6)
		local matchlen = band(rshift(f, 2), 0xF)

		if litlen == 3 then
			litlen = lengths[len_i]
			len_i = len_i + 1
		end

		recent[6] = offsets[offs_i]

		if delta then
			for i = 0, litlen - 1 do
				dst[d + i] = lits[lit + i] + dst[d + i + last_offset]
			end
		else
			ffi.copy(dst + d, lits + lit, litlen)
		end

		d = d + litlen
		lit = lit + litlen
		local offset = recent[offs_index + 3]
		recent[offs_index + 3] = recent[offs_index + 2]
		recent[offs_index + 2] = recent[offs_index + 1]
		recent[offs_index + 1] = recent[offs_index]
		recent[3] = offset
		last_offset = offset

		if offs_index == 3 then offs_i = offs_i + 1 end

		if -offset > d then fail("offset out of bounds") end

		if matchlen ~= 15 then
			matchlen = matchlen + 2
		else
			matchlen = 14 + lengths[len_i]
			len_i = len_i + 1
		end

		if d + matchlen > dst_end then fail("match out of bounds") end

		local from = d + offset

		for i = 0, matchlen - 1 do
			dst[d + i] = dst[from + i]
		end

		d = d + matchlen
	end

	if offs_i ~= offs_count or len_i ~= len_count then fail("unused lz streams") end

	local final = dst_end - d

	if final ~= lit_count - lit then fail("literal count mismatch") end

	if delta then
		for i = 0, final - 1 do
			dst[d + i] = lits[lit + i] + dst[d + i + last_offset]
		end
	else
		ffi.copy(dst + d, lits + lit, final)
	end
end

local function decode_quantum(src, pos, src_end, dst, dst_pos, dst_end)
	local start = pos

	while dst_pos < dst_end do
		local dst_count = math.min(dst_end - dst_pos, 0x20000)

		if src_end - pos < 4 then fail("truncated quantum") end

		local header = src[pos] * 65536 + src[pos + 1] * 256 + src[pos + 2]

		if band(header, 0x800000) == 0 then
			local used, written = decode_bytes(src, pos, src_end, dst, dst_pos, dst_count)

			if written ~= dst_count then fail("bad entropy only chunk") end

			pos = pos + used
		else
			pos = pos + 3
			local used = band(header, 0x7FFFF)
			local mode = band(rshift(header, 19), 0xF)

			if src_end - pos < used then fail("truncated chunk") end

			if used < dst_count then
				decode_chunk_lz(src, pos, pos + used, dst, dst_pos, dst_count, mode)
			elseif used > dst_count or mode ~= 0 then
				fail("bad stored chunk")
			else
				ffi.copy(dst + dst_pos, src + pos, dst_count)
			end

			pos = pos + used
		end

		dst_pos = dst_pos + dst_count
	end

	return pos - start
end

-- decompresses a whole oodle kraken stream of raw_size bytes
function oodle.Decompress(src, src_size, raw_size, out)
	out = out or uint8_array_t(raw_size)
	local pos, dst_pos = 0, 0
	local uncompressed, use_checksums

	while dst_pos < raw_size do
		local block_left = math.min(raw_size - dst_pos, 0x40000)

		if band(dst_pos, 0x3FFFF) == 0 then
			local b0 = src[pos]

			if band(b0, 0xF) ~= 0xC or band(rshift(b0, 4), 3) ~= 0 then
				fail("bad block header")
			end

			uncompressed = band(rshift(b0, 6), 1) == 1
			local decoder = band(src[pos + 1], 0x7F)
			use_checksums = rshift(src[pos + 1], 7) == 1

			if decoder ~= 6 then
				fail("only kraken streams are supported (decoder " .. decoder .. ")")
			end

			pos = pos + 2
		end

		if uncompressed then
			ffi.copy(out + dst_pos, src + pos, block_left)
			pos = pos + block_left
		else
			local v = src[pos] * 65536 + src[pos + 1] * 256 + src[pos + 2]
			local size = band(v, 0x3FFFF)

			if size ~= 0x3ffff then
				local compressed_size = size + 1
				pos = pos + (use_checksums and 6 or 3)

				if compressed_size > block_left then fail("bad quantum size") end

				if compressed_size == block_left then
					ffi.copy(out + dst_pos, src + pos, block_left)
				else
					local used = decode_quantum(src, pos, pos + compressed_size, out, dst_pos, dst_pos + block_left)

					if used ~= compressed_size then fail("quantum size mismatch") end
				end

				pos = pos + compressed_size
			elseif rshift(v, 18) == 1 then
				ffi.fill(out + dst_pos, block_left, src[pos + 3])
				pos = pos + 4
			else
				fail("bad quantum header")
			end
		end

		dst_pos = dst_pos + block_left
	end

	if pos > src_size then fail("read past the end") end

	return out
end

return oodle
