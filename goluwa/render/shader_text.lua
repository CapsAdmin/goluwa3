local shader_text = {}

-- a pattern is tried at every character of a source of hundreds of kilobytes, which takes milliseconds; these try it
-- only where the plain text it has to match is found
function shader_text.Find(code, text, pattern, from)
	pattern = "^" .. pattern
	from = code:find(text, from or 1, true)

	while from do
		local start, stop = code:find(pattern, from)

		if start then return start, stop end

		from = code:find(text, from + 1, true)
	end
end

function shader_text.Replace(code, text, pattern, replacement)
	local start, stop = shader_text.Find(code, text, pattern)

	if not start then return code end

	local anchored = "^" .. pattern
	local parts = {}
	local copied = 1

	while start do
		parts[#parts + 1] = code:sub(copied, start - 1)
		parts[#parts + 1] = type(replacement) == "string" and
			replacement or
			replacement(code:match(anchored, start))
		copied = stop + 1
		start, stop = shader_text.Find(code, text, pattern, copied)
	end

	parts[#parts + 1] = code:sub(copied)
	return table.concat(parts)
end

function shader_text.FindWord(code, word)
	return shader_text.Find(code, word, "%f[%w_]" .. word .. "%f[^%w_]")
end

function shader_text.ReplaceWord(code, word, replacement)
	return shader_text.Replace(code, word, "%f[%w_]" .. word .. "%f[^%w_]", replacement)
end

return shader_text
