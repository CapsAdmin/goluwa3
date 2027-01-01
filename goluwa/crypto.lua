local ffi = require("ffi")
local crypto = {}

do
	local CRC32 = {
		0x00000000,
		0x77073096,
		0xee0e612c,
		0x990951ba,
		0x076dc419,
		0x706af48f,
		0xe963a535,
		0x9e6495a3,
		0x0edb8832,
		0x79dcb8a4,
		0xe0d5e91e,
		0x97d2d988,
		0x09b64c2b,
		0x7eb17cbd,
		0xe7b82d07,
		0x90bf1d91,
		0x1db71064,
		0x6ab020f2,
		0xf3b97148,
		0x84be41de,
		0x1adad47d,
		0x6ddde4eb,
		0xf4d4b551,
		0x83d385c7,
		0x136c9856,
		0x646ba8c0,
		0xfd62f97a,
		0x8a65c9ec,
		0x14015c4f,
		0x63066cd9,
		0xfa0f3d63,
		0x8d080df5,
		0x3b6e20c8,
		0x4c69105e,
		0xd56041e4,
		0xa2677172,
		0x3c03e4d1,
		0x4b04d447,
		0xd20d85fd,
		0xa50ab56b,
		0x35b5a8fa,
		0x42b2986c,
		0xdbbbc9d6,
		0xacbcf940,
		0x32d86ce3,
		0x45df5c75,
		0xdcd60dcf,
		0xabd13d59,
		0x26d930ac,
		0x51de003a,
		0xc8d75180,
		0xbfd06116,
		0x21b4f4b5,
		0x56b3c423,
		0xcfba9599,
		0xb8bda50f,
		0x2802b89e,
		0x5f058808,
		0xc60cd9b2,
		0xb10be924,
		0x2f6f7c87,
		0x58684c11,
		0xc1611dab,
		0xb6662d3d,
		0x76dc4190,
		0x01db7106,
		0x98d220bc,
		0xefd5102a,
		0x71b18589,
		0x06b6b51f,
		0x9fbfe4a5,
		0xe8b8d433,
		0x7807c9a2,
		0x0f00f934,
		0x9609a88e,
		0xe10e9818,
		0x7f6a0dbb,
		0x086d3d2d,
		0x91646c97,
		0xe6635c01,
		0x6b6b51f4,
		0x1c6c6162,
		0x856530d8,
		0xf262004e,
		0x6c0695ed,
		0x1b01a57b,
		0x8208f4c1,
		0xf50fc457,
		0x65b0d9c6,
		0x12b7e950,
		0x8bbeb8ea,
		0xfcb9887c,
		0x62dd1ddf,
		0x15da2d49,
		0x8cd37cf3,
		0xfbd44c65,
		0x4db26158,
		0x3ab551ce,
		0xa3bc0074,
		0xd4bb30e2,
		0x4adfa541,
		0x3dd895d7,
		0xa4d1c46d,
		0xd3d6f4fb,
		0x4369e96a,
		0x346ed9fc,
		0xad678846,
		0xda60b8d0,
		0x44042d73,
		0x33031de5,
		0xaa0a4c5f,
		0xdd0d7cc9,
		0x5005713c,
		0x270241aa,
		0xbe0b1010,
		0xc90c2086,
		0x5768b525,
		0x206f85b3,
		0xb966d409,
		0xce61e49f,
		0x5edef90e,
		0x29d9c998,
		0xb0d09822,
		0xc7d7a8b4,
		0x59b33d17,
		0x2eb40d81,
		0xb7bd5c3b,
		0xc0ba6cad,
		0xedb88320,
		0x9abfb3b6,
		0x03b6e20c,
		0x74b1d29a,
		0xead54739,
		0x9dd277af,
		0x04db2615,
		0x73dc1683,
		0xe3630b12,
		0x94643b84,
		0x0d6d6a3e,
		0x7a6a5aa8,
		0xe40ecf0b,
		0x9309ff9d,
		0x0a00ae27,
		0x7d079eb1,
		0xf00f9344,
		0x8708a3d2,
		0x1e01f268,
		0x6906c2fe,
		0xf762575d,
		0x806567cb,
		0x196c3671,
		0x6e6b06e7,
		0xfed41b76,
		0x89d32be0,
		0x10da7a5a,
		0x67dd4acc,
		0xf9b9df6f,
		0x8ebeeff9,
		0x17b7be43,
		0x60b08ed5,
		0xd6d6a3e8,
		0xa1d1937e,
		0x38d8c2c4,
		0x4fdff252,
		0xd1bb67f1,
		0xa6bc5767,
		0x3fb506dd,
		0x48b2364b,
		0xd80d2bda,
		0xaf0a1b4c,
		0x36034af6,
		0x41047a60,
		0xdf60efc3,
		0xa867df55,
		0x316e8eef,
		0x4669be79,
		0xcb61b38c,
		0xbc66831a,
		0x256fd2a0,
		0x5268e236,
		0xcc0c7795,
		0xbb0b4703,
		0x220216b9,
		0x5505262f,
		0xc5ba3bbe,
		0xb2bd0b28,
		0x2bb45a92,
		0x5cb36a04,
		0xc2d7ffa7,
		0xb5d0cf31,
		0x2cd99e8b,
		0x5bdeae1d,
		0x9b64c2b0,
		0xec63f226,
		0x756aa39c,
		0x026d930a,
		0x9c0906a9,
		0xeb0e363f,
		0x72076785,
		0x05005713,
		0x95bf4a82,
		0xe2b87a14,
		0x7bb12bae,
		0x0cb61b38,
		0x92d28e9b,
		0xe5d5be0d,
		0x7cdcefb7,
		0x0bdbdf21,
		0x86d3d2d4,
		0xf1d4e242,
		0x68ddb3f8,
		0x1fda836e,
		0x81be16cd,
		0xf6b9265b,
		0x6fb077e1,
		0x18b74777,
		0x88085ae6,
		0xff0f6a70,
		0x66063bca,
		0x11010b5c,
		0x8f659eff,
		0xf862ae69,
		0x616bffd3,
		0x166ccf45,
		0xa00ae278,
		0xd70dd2ee,
		0x4e048354,
		0x3903b3c2,
		0xa7672661,
		0xd06016f7,
		0x4969474d,
		0x3e6e77db,
		0xaed16a4a,
		0xd9d65adc,
		0x40df0b66,
		0x37d83bf0,
		0xa9bcae53,
		0xdebb9ec5,
		0x47b2cf7f,
		0x30b5ffe9,
		0xbdbdf21c,
		0xcabac28a,
		0x53b39330,
		0x24b4a3a6,
		0xbad03605,
		0xcdd70693,
		0x54de5729,
		0x23d967bf,
		0xb3667a2e,
		0xc4614ab8,
		0x5d681b02,
		0x2a6f2b94,
		0xb40bbe37,
		0xc30c8ea1,
		0x5a05df1b,
		0x2d02ef8d,
	}
	local xor = bit.bxor
	local lshift = bit.lshift
	local rshift = bit.rshift
	local band = bit.band
	local cache = table.weak("kv")

	function crypto.CRC32(val)
		if cache[val] then return cache[val] end

		local str = tostring(val)
		cache[val] = tostring(crypto.CRC32Bytes(ffi.cast("const uint8_t *", str), #str))
		return cache[val]
	end

	-- entry [n][byte] is the crc of that byte followed by n zero bytes, which lets eight bytes be looked up at once
	local tables = ffi.new("uint32_t[8][256]")

	for byte = 0, 255 do
		tables[0][byte] = CRC32[byte + 1]
	end

	for n = 1, 7 do
		for byte = 0, 255 do
			local crc = tables[n - 1][byte]
			tables[n][byte] = xor(rshift(crc, 8), tables[0][band(crc, 0xFF)])
		end
	end

	-- previous is the checksum of what comes before these bytes
	function crypto.CRC32Bytes(ptr, len, previous)
		local crc = xor(previous or 0, 0xFFFFFFFF)
		local i = 0

		while i + 8 <= len do
			crc = xor(
				crc,
				ptr[i],
				lshift(ptr[i + 1], 8),
				lshift(ptr[i + 2], 16),
				lshift(ptr[i + 3], 24)
			)
			crc = xor(
				tables[7][band(crc, 0xFF)],
				tables[6][band(rshift(crc, 8), 0xFF)],
				tables[5][band(rshift(crc, 16), 0xFF)],
				tables[4][rshift(crc, 24)],
				tables[3][ptr[i + 4]],
				tables[2][ptr[i + 5]],
				tables[1][ptr[i + 6]],
				tables[0][ptr[i + 7]]
			)
			i = i + 8
		end

		for i = i, len - 1 do
			crc = xor(rshift(crc, 8), tables[0][band(xor(crc, ptr[i]), 0xFF)])
		end

		return xor(crc, 0xFFFFFFFF) % 4294967296
	end
end

do
	local ffi = require("ffi")
	local bit = require("bit")
	local band, bor, bxor, bnot, rol, lshift, rshift, tobit = bit.band, bit.bor, bit.bxor, bit.bnot, bit.rol, bit.lshift, bit.rshift, bit.tobit
	local words = ffi.new("int32_t[80]")
	local tail = ffi.new("uint8_t[128]")
	local digest = ffi.new("uint8_t[20]")
	local ByteArray = ffi.typeof("const uint8_t *")

	local function add_block(bytes, at, h0, h1, h2, h3, h4)
		for i = 0, 15 do
			local o = at + i * 4
			words[i] = bor(
				lshift(bytes[o], 24),
				lshift(bytes[o + 1], 16),
				lshift(bytes[o + 2], 8),
				bytes[o + 3]
			)
		end

		for i = 16, 79 do
			words[i] = rol(bxor(words[i - 3], words[i - 8], words[i - 14], words[i - 16]), 1)
		end

		local a, b, c, d, e = h0, h1, h2, h3, h4

		for i = 0, 19 do
			a, b, c, d, e = tobit(rol(a, 5) + bor(band(b, c), band(bnot(b), d)) + e + 0x5A827999 + words[i]),
			a,
			rol(b, 30),
			c,
			d
		end

		for i = 20, 39 do
			a, b, c, d, e = tobit(rol(a, 5) + bxor(b, c, d) + e + 0x6ED9EBA1 + words[i]), a, rol(b, 30), c, d
		end

		for i = 40, 59 do
			a, b, c, d, e = tobit(rol(a, 5) + bor(band(b, c), band(b, d), band(c, d)) + e + 0x8F1BBCDC + words[i]),
			a,
			rol(b, 30),
			c,
			d
		end

		for i = 60, 79 do
			a, b, c, d, e = tobit(rol(a, 5) + bxor(b, c, d) + e + 0xCA62C1D6 + words[i]), a, rol(b, 30), c, d
		end

		return tobit(h0 + a), tobit(h1 + b), tobit(h2 + c), tobit(h3 + d), tobit(h4 + e)
	end

	local function put_int32(to, at, value)
		to[at] = rshift(value, 24)
		to[at + 1] = band(rshift(value, 16), 0xFF)
		to[at + 2] = band(rshift(value, 8), 0xFF)
		to[at + 3] = band(value, 0xFF)
	end

	function crypto.SHA1(msg)
		local h0, h1, h2, h3, h4 = tobit(0x67452301),
		tobit(0xEFCDAB89),
		tobit(0x98BADCFE),
		tobit(0x10325476),
		tobit(0xC3D2E1F0)
		local bytes = ffi.cast(ByteArray, msg)
		local rest = #msg % 64
		local whole = #msg - rest

		for at = 0, whole - 64, 64 do
			h0, h1, h2, h3, h4 = add_block(bytes, at, h0, h1, h2, h3, h4)
		end

		local tail_size = rest < 56 and 64 or 128
		ffi.fill(tail, tail_size)
		ffi.copy(tail, bytes + whole, rest)
		tail[rest] = 0x80
		put_int32(tail, tail_size - 8, math.floor(#msg / 2 ^ 29))
		put_int32(tail, tail_size - 4, tobit(#msg * 8))

		for at = 0, tail_size - 64, 64 do
			h0, h1, h2, h3, h4 = add_block(tail, at, h0, h1, h2, h3, h4)
		end

		put_int32(digest, 0, h0)
		put_int32(digest, 4, h1)
		put_int32(digest, 8, h2)
		put_int32(digest, 12, h3)
		put_int32(digest, 16, h4)
		return ffi.string(digest, 20)
	end
end

function crypto.SHA1Hex(msg)
	return (crypto.SHA1(msg):gsub(".", function(c)
		return ("%02x"):format(c:byte())
	end))
end

do
	local ffi = require("ffi")
	local bit = require("bit")
	local band, bxor, bnot, ror, rshift, lshift, tobit = bit.band, bit.bxor, bit.bnot, bit.ror, bit.rshift, bit.lshift, bit.tobit
	local K = ffi.new(
		"uint32_t[64]",
		0x428a2f98,
		0x71374491,
		0xb5c0fbcf,
		0xe9b5dba5,
		0x3956c25b,
		0x59f111f1,
		0x923f82a4,
		0xab1c5ed5,
		0xd807aa98,
		0x12835b01,
		0x243185be,
		0x550c7dc3,
		0x72be5d74,
		0x80deb1fe,
		0x9bdc06a7,
		0xc19bf174,
		0xe49b69c1,
		0xefbe4786,
		0x0fc19dc6,
		0x240ca1cc,
		0x2de92c6f,
		0x4a7484aa,
		0x5cb0a9dc,
		0x76f988da,
		0x983e5152,
		0xa831c66d,
		0xb00327c8,
		0xbf597fc7,
		0xc6e00bf3,
		0xd5a79147,
		0x06ca6351,
		0x14292967,
		0x27b70a85,
		0x2e1b2138,
		0x4d2c6dfc,
		0x53380d13,
		0x650a7354,
		0x766a0abb,
		0x81c2c92e,
		0x92722c85,
		0xa2bfe8a1,
		0xa81a664b,
		0xc24b8b70,
		0xc76c51a3,
		0xd192e819,
		0xd6990624,
		0xf40e3585,
		0x106aa070,
		0x19a4c116,
		0x1e376c08,
		0x2748774c,
		0x34b0bcb5,
		0x391c0cb3,
		0x4ed8aa4a,
		0x5b9cca4f,
		0x682e6ff3,
		0x748f82ee,
		0x78a5636f,
		0x84c87814,
		0x8cc70208,
		0x90befffa,
		0xa4506ceb,
		0xbef9a3f7,
		0xc67178f2
	)
	local w = ffi.new("int32_t[64]")

	function crypto.SHA256(msg)
		local length = #msg
		local padding = (55 - length) % 64
		msg = msg .. "\128" .. string.rep("\0", padding) .. string.rep("\0", 4) .. string.char(
				band(rshift(length, 21), 0xFF),
				band(rshift(length, 13), 0xFF),
				band(rshift(length, 5), 0xFF),
				band(lshift(length, 3), 0xFF)
			)
		local bytes = ffi.cast("const uint8_t *", msg)
		local h0, h1, h2, h3, h4, h5, h6, h7 = 0x6a09e667,
		0xbb67ae85,
		0x3c6ef372,
		0xa54ff53a,
		0x510e527f,
		0x9b05688c,
		0x1f83d9ab,
		0x5be0cd19

		for block = 0, #msg - 64, 64 do
			for i = 0, 15 do
				local o = block + i * 4
				w[i] = bit.bor(
					lshift(bytes[o], 24),
					lshift(bytes[o + 1], 16),
					lshift(bytes[o + 2], 8),
					bytes[o + 3]
				)
			end

			for i = 16, 63 do
				local a, b = w[i - 15], w[i - 2]
				w[i] = w[i - 16] + bxor(ror(a, 7), ror(a, 18), rshift(a, 3)) + w[i - 7] + bxor(ror(b, 17), ror(b, 19), rshift(b, 10))
			end

			local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7

			for i = 0, 63 do
				local t1 = h + bxor(ror(e, 6), ror(e, 11), ror(e, 25)) + bxor(band(e, f), band(bnot(e), g)) + K[i] + w[i]
				local t2 = bxor(ror(a, 2), ror(a, 13), ror(a, 22)) + bxor(band(a, b), band(a, c), band(b, c))
				h, g, f, e, d, c, b, a = g, f, e, tobit(d + t1), c, b, a, tobit(t1 + t2)
			end

			h0, h1, h2, h3 = tobit(h0 + a), tobit(h1 + b), tobit(h2 + c), tobit(h3 + d)
			h4, h5, h6, h7 = tobit(h4 + e), tobit(h5 + f), tobit(h6 + g), tobit(h7 + h)
		end

		return string.format(
			"%08x%08x%08x%08x%08x%08x%08x%08x",
			h0 % 2 ^ 32,
			h1 % 2 ^ 32,
			h2 % 2 ^ 32,
			h3 % 2 ^ 32,
			h4 % 2 ^ 32,
			h5 % 2 ^ 32,
			h6 % 2 ^ 32,
			h7 % 2 ^ 32
		)
	end
end

return crypto
