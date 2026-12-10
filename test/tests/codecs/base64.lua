local T = import("test/environment.lua")
local base64 = import("goluwa/codecs/base64.lua")

T.Test("base64 round trips every padding length and binary bytes", function()
	for _, s in ipairs{"", "a", "ab", "abc", "hello world!", "\0\255\128binary\1"} do
		T(base64.Decode(base64.Encode(s)))["=="](s)
	end
end)

T.Test("base64 decode skips whitespace and line breaks", function()
	T(base64.Decode("aGVs\r\nbG8g\n d29y bGQ="))["=="]("hello world")
end)
