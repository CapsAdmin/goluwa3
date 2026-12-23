local vfs = import("goluwa/filesystem/vfs.lua")
local lip_sync = {}
-- a mouth shape fades in this long before its phoneme and out this long before its end, as in Source
local FILTER_TIME = 0.08
local sentences = {}
local visemes

-- what Valve's Faceposer stored in the VDAT chunk of a voice line: {Text, Duration, Phonemes = {{Code, Start, End}, ...}}
function lip_sync.Load(path)
	local sentence = sentences[path]

	if sentence then return sentence end

	local file = assert(vfs.Open(path))
	assert(file:ReadBytes(4) == "RIFF", path .. " is not a wav file")
	local size = file:GetSize()
	local position = 12
	local byte_rate, data_size, text

	while position + 8 <= size do
		file:SetPosition(position)
		local id = file:ReadBytes(4)
		local length = file:ReadU32LE()

		if id == "fmt " then
			file:SetPosition(position + 16)
			byte_rate = file:ReadU32LE()
		elseif id == "data" then
			data_size = length
		elseif id == "VDAT" then
			text = file:ReadBytes(length)
		end

		position = position + 8 + length + length % 2
	end

	file:Close()
	sentence = {Text = "", Duration = data_size / byte_rate, Phonemes = {}}

	if text then
		sentence.Text = text:match("PLAINTEXT%s*{%s*(.-)%s*}"):gsub("%s+", " ")

		for line in text:match("WORDS%s*(%b{})"):gmatch("[^\r\n]+") do
			local code, from, to = line:match("^%s*(%d+) %S+ ([%d%.]+) ([%d%.]+)")

			if code then
				sentence.Phonemes[#sentence.Phonemes + 1] = {Code = tonumber(code), Start = tonumber(from), End = tonumber(to)}
			end
		end
	end

	sentences[path] = sentence
	return sentence
end

-- mouth shapes by phoneme code, {controller = value}, and under "Controllers" every controller they use
function lip_sync.GetVisemes()
	if visemes then return visemes end

	local controllers = {}
	visemes = {Controllers = controllers}

	for line in assert(vfs.Read("expressions/phonemes.txt")):gmatch("[^\r\n]+") do
		local keys = line:match("^%$keys%s+(.+)")

		if keys then
			for name in keys:gmatch("%S+") do
				controllers[#controllers + 1] = name
			end
		else
			local code, values = line:match("^\"[^\"]*\"%s+\"([^\"]*)\"%s+([^\"]+)")

			if code then
				local shape = {}
				local i = 0

				for value in values:gmatch("%S+") do
					if i % 2 == 0 and tonumber(value) ~= 0 then
						shape[controllers[i / 2 + 1]] = tonumber(value)
					end

					i = i + 1
				end

				visemes[code:starts_with("0x") and tonumber(code) or code:byte()] = shape
			end
		end
	end

	return visemes
end

function lip_sync.Sample(sentence, time, out)
	local shapes = lip_sync.GetVisemes()

	for _, name in ipairs(shapes.Controllers) do
		out[name] = 0
	end

	for _, phoneme in ipairs(sentence.Phonemes) do
		local from = math.max((phoneme.Start - time) / FILTER_TIME, 0)
		local to = math.min((phoneme.End - time) / FILTER_TIME, 1)
		local shape = to > from and shapes[phoneme.Code]

		if shape then
			for name, value in pairs(shape) do
				out[name] = out[name] + value * (to - from)
			end
		end
	end

	for _, name in ipairs(shapes.Controllers) do
		out[name] = math.min(out[name], 1)
	end
end

return lip_sync
