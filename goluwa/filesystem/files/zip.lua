local startup = import("goluwa/startup.lua")
local ffi = require("ffi")
local Buffer = import("goluwa/structs/buffer.lua")
local bit = require("bit")
local deflate = import("goluwa/codecs/deflate.lua")
local event = import("goluwa/event.lua")
local Buffer = import("goluwa/structs/buffer.lua")
local vfs = import("goluwa/filesystem/vfs.lua")
local Tree = import("goluwa/structs/tree.lua")
local objects = import("goluwa/objects/objects.lua")
local CONTEXT = objects.CreateTemplate("file_system_zip")
CONTEXT.Base = import("goluwa/filesystem/files/generic_archive.lua")
CONTEXT.Name = "zip archive"
CONTEXT.Extension = {"zip", "love", "cry"}
CONTEXT.ArchiveReadPrefix = "os:"

function CONTEXT:OnParseArchive(file, archive_path)
	if VERBOSE then print("ZIP: Parsing archive:", archive_path) end

	file:SetPosition(0)
	return self:ParseZipData(file:ReadBytes(file:GetSize()), archive_path, 0)
end

function CONTEXT:ParseZipData(file_data, archive_path, base_offset)
	local LOCAL_FILE_HEADER_SIG = 0x04034b50
	local CENTRAL_DIR_HEADER_SIG = 0x02014b50
	local END_CENTRAL_DIR_SIG = 0x06054b50
	local buffer = Buffer.New(file_data, #file_data)
	local size = buffer:GetSize()
	local searchStart = math.max(0, size - 65557)
	local found = false
	local offset = size - 22

	while offset >= searchStart do
		local savedPos = buffer:GetPosition()
		buffer:SetPosition(offset)
		local sig = buffer:ReadU32LE()
		buffer:SetPosition(savedPos)

		if sig == END_CENTRAL_DIR_SIG then
			found = true

			break
		end

		offset = offset - 1
	end

	if not found then
		return false, "End of Central Directory signature not found"
	end

	buffer:SetPosition(offset)
	local eocd = {
		signature = buffer:ReadU32LE(),
		diskNumber = buffer:ReadU16LE(),
		diskWithCentralDir = buffer:ReadU16LE(),
		numEntriesThisDisk = buffer:ReadU16LE(),
		numEntriesTotal = buffer:ReadU16LE(),
		centralDirSize = buffer:ReadU32LE(),
		centralDirOffset = buffer:ReadU32LE(),
		commentLength = buffer:ReadU16LE(),
	}
	buffer:SetPosition(eocd.centralDirOffset)

	if VERBOSE then
		print("ZIP: Found", eocd.numEntriesTotal, "entries in central directory")
	end

	for i = 1, eocd.numEntriesTotal do
		local signature = buffer:ReadU32LE()

		if signature ~= CENTRAL_DIR_HEADER_SIG then break end

		local entry = {
			signature = signature,
			versionMadeBy = buffer:ReadU16LE(),
			versionNeeded = buffer:ReadU16LE(),
			flags = buffer:ReadU16LE(),
			compressionMethod = buffer:ReadU16LE(),
			lastModTime = buffer:ReadU16LE(),
			lastModDate = buffer:ReadU16LE(),
			crc32 = buffer:ReadU32LE(),
			compressedSize = buffer:ReadU32LE(),
			uncompressedSize = buffer:ReadU32LE(),
			fileNameLength = buffer:ReadU16LE(),
			extraFieldLength = buffer:ReadU16LE(),
			fileCommentLength = buffer:ReadU16LE(),
			diskNumberStart = buffer:ReadU16LE(),
			internalFileAttributes = buffer:ReadU16LE(),
			externalFileAttributes = buffer:ReadU32LE(),
			localHeaderOffset = buffer:ReadU32LE(),
		}
		entry.fileName = buffer:ReadBytes(entry.fileNameLength)
		buffer:ReadBytes(entry.extraFieldLength)
		buffer:ReadBytes(entry.fileCommentLength)
		local isDirectory = entry.fileName:sub(-1) == "/"

		if not isDirectory then
			local savedPos = buffer:GetPosition()
			buffer:SetPosition(entry.localHeaderOffset)
			local localSig = buffer:ReadU32LE()

			if localSig == LOCAL_FILE_HEADER_SIG then
				buffer:ReadU16LE()
				buffer:ReadU16LE()
				buffer:ReadU16LE()
				buffer:ReadU16LE()
				buffer:ReadU16LE()
				buffer:ReadU32LE()
				buffer:ReadU32LE()
				buffer:ReadU32LE()
				local localFileNameLength = buffer:ReadU16LE()
				local localExtraFieldLength = buffer:ReadU16LE()
				buffer:ReadBytes(localFileNameLength)
				buffer:ReadBytes(localExtraFieldLength)
				entry.offset = buffer:GetPosition()
			else
				entry.offset = entry.localHeaderOffset + 30 + entry.fileNameLength
			end

			buffer:SetPosition(savedPos)
			entry.full_path = entry.fileName
			entry.size = entry.compressionMethod == 0 and entry.compressedSize or entry.uncompressedSize
			entry.offset = entry.offset + base_offset
			entry.archive_path = self.ArchiveReadPrefix .. archive_path

			if VERBOSE and i <= 3 then
				print("ZIP: Adding entry:", entry.full_path, "size:", entry.size)
			end

			self:AddEntry(entry)
		end
	end

	if VERBOSE then print("ZIP: Parse complete") end

	return true
end

local inflate_job_source = [=[
	local input = ...
	local ffi = require("ffi")
	local deflate = import("goluwa/codecs/deflate.lua")
	local Buffer = import("goluwa/structs/buffer.lua")
	local file = assert(io.open(input.path, "rb"))
	file:seek("set", input.offset)
	local compressed = assert(file:read(input.compressed_size))
	file:close()
	local out = deflate.Decode(
		compressed,
		"raw",
		Buffer.New(ffi.new("uint8_t[?]", input.size), input.size):MakeWritable()
	)
	return {}, out:ReadBytes(input.size)
]=]

function CONTEXT:Prefetch(path_info, callback)
	if self:GetMode() ~= "read" then return callback() end

	local tree, relative, archive_path = self:GetFileTree(path_info)

	if not tree then return callback() end

	local file_info = tree:GetEntry(relative)

	if
		not file_info or
		not Tree.IsLeaf(file_info)
		or
		file_info.inflated or
		file_info.compressionMethod ~= 8
	then
		return callback()
	end

	local os_path = self:TranslateArchivePath(file_info, archive_path)

	if os_path:sub(1, 3) ~= "os:" then return callback() end

	import("goluwa/thread_pool.lua").Run(
		inflate_job_source,
		{
			path = os_path:sub(4),
			offset = file_info.offset,
			compressed_size = file_info.compressedSize,
			size = file_info.size,
		},
		file_info.size
	):OnDone(function(job)
		if not job.err then
			file_info.inflated = ffi.string(job.blob.ptr, job.blob.len)
		end

		callback()
	end)
end

function CONTEXT:TranslateArchivePath(file_info, archive_path)
	return file_info.archive_path or (self.ArchiveReadPrefix .. archive_path)
end

function CONTEXT:Open(path_info, mode, ...)
	if self:GetMode() == "read" then
		local tree, relative, archive_path = self:GetFileTree(path_info)

		if not tree then return false, relative end

		local file_info = tree:GetEntry(relative)

		if not file_info then return false, "file not found in archive" end

		if not Tree.IsLeaf(file_info) then return false, "file is a directory" end

		self.position = 0
		self.file_info = file_info

		if file_info.inflated then
			self.data = file_info.inflated
			file_info.inflated = nil
			return true
		end

		local method = file_info.compressionMethod

		if method ~= 0 and method ~= 6 and method ~= 8 then
			return false, "Unsupported compression method: " .. method
		end

		-- the entry is read on the first read, so opening a file for its size does not inflate it
		self.data = nil
		self.entry_archive_path = self:TranslateArchivePath(file_info, archive_path)
		return true
	end

	return false, "mode " .. self:GetMode() .. " not supported"
end

local function load_data(self)
	local file_info = self.file_info
	local file = assert(vfs.Open(self.entry_archive_path))
	file:SetPosition(file_info.offset)
	local compressed_data = file:ReadBytes(file_info.compressedSize)
	file:Close()

	if file_info.compressionMethod == 6 then
		compressed_data = assert(
			event.Call("ZipDecrypt", file_info.compressionMethod, compressed_data, file_info.crc32),
			"no addon decrypts zip compression method 6"
		)
	end

	if file_info.compressionMethod == 8 or file_info.compressionMethod == 6 then
		local started = startup.Start()
		local decompressed = deflate.Decode(
			compressed_data,
			"raw",
			Buffer.New(ffi.new("uint8_t[?]", file_info.size), file_info.size):MakeWritable()
		)
		self.data = decompressed:ReadBytes(file_info.size)
		startup.Add("pak inflate (zip)", started)
	else
		self.data = compressed_data
	end
end

function CONTEXT:ReadByte()
	if not self.data then load_data(self) end

	if self.data then
		local char = self.data:sub(self.position + 1, self.position + 1)
		self.position = math.clamp(self.position + 1, 0, self.file_info.size)

		if char == "" then return nil end

		return char:byte()
	end
end

function CONTEXT:ReadBytes(bytes)
	if bytes == math.huge then bytes = self:GetSize() end

	if not self.data then load_data(self) end

	if self.data then
		local remaining = self.file_info.size - self.position
		bytes = math.min(bytes, remaining)

		if bytes <= 0 then return nil end

		local str = self.data:sub(self.position + 1, self.position + bytes)
		self.position = self.position + #str

		if str == "" then return nil end

		return str
	end
end

function CONTEXT:SetPosition(pos)
	self.position = math.clamp(pos, 0, self.file_info.size)
end

function CONTEXT:GetPosition()
	return self.position
end

function CONTEXT:OnRemove()
	self.data = nil
end

function CONTEXT:GetSize()
	return self.file_info.size
end

return CONTEXT:Register()
