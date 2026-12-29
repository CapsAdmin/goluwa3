-- the closed captions of a Source game, by the name of a sound: captions.Get("vo.04_00202")
local ffi = require("ffi")
local bit = require("bit")
local vfs = import("goluwa/filesystem/vfs.lua")
local crypto = import("goluwa/crypto.lua")
local utf8 = import("goluwa/string/utf8.lua")
local captions = {}
local PATH = "resource/subtitles/closecaption_english.dat"
-- magic, version, blocks, size of a block, entries and where the text begins
local HEADER = 24
-- the hash of the name, in version 2 one of the text, the block, and the offset in it and the size as 16 bits
local ENTRY = {[1] = 12, [2] = 16}
local files = {}

local function read(path)
	local data = vfs.Read(path)

	if not data or data:sub(1, 4) ~= "VCCD" then return end

	local ptr = ffi.cast("const uint8_t *", data)
	local header = ffi.cast("const int32_t *", ptr)
	local size = ENTRY[header[1]]

	if not size then return end

	local file = {data = data, block = header[3], text = header[5], entries = {}}

	for i = 0, header[4] - 1 do
		local entry = ptr + HEADER + i * size
		file.entries[ffi.cast("const int32_t *", entry)[0]] = entry + size - 8
	end

	return file
end

-- without what says how it is shown, or nil
function captions.Get(name, path)
	path = path or PATH
	local file = files[path]

	if not file or file.generation ~= vfs.mount_generation then
		file = read(path) or {entries = {}}
		file.generation = vfs.mount_generation
		files[path] = file
	end

	name = name:lower()
	local entry = file.entries[bit.tobit(tonumber(crypto.CRC32Bytes(ffi.cast("const uint8_t *", name), #name)))]

	if not entry then return end

	local place = ffi.cast("const uint16_t *", entry + 4)
	local from = file.text + ffi.cast("const int32_t *", entry)[0] * file.block + place[0]
	local text = utf8.from_utf16le(file.data:sub(from + 1, from + place[1] - 2))
	return (text:gsub("<[cs][rb]>", " "):gsub("<[^>]*>", ""):gsub("%s+", " "):trim())
end

return captions
