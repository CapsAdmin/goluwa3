-- the icon of every status effect, solid enough to be told apart when it is only a few pixels large
local render2d = import("goluwa/render2d/render2d.lua")
local SVG = import("goluwa/render2d/svg.lua")
local status_icons = {}

local function solid(...)
	return "<svg viewBox=\"0 0 24 24\"><path fill=\"white\" stroke=\"none\" fill-rule=\"evenodd\" d=\"" .. table.concat{...} .. "\"/></svg>"
end

local function stroke(d)
	return "<svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"white\"><path d=\"" .. d .. "\"/></svg>"
end

local function point(command, x, y)
	return ("%s%.2f %.2f"):format(command, x, y)
end

-- a hole when it is inside of something solid
local function circle(x, y, radius)
	local out = {}

	for i = 0, 19 do
		local angle = i / 20 * math.pi * 2
		out[#out + 1] = point(i == 0 and "M" or "L", x + math.cos(angle) * radius, y + math.sin(angle) * radius)
	end

	return table.concat(out) .. "Z"
end

local function spiral(turns)
	local out = {}

	for i = 0, 44 do
		local t = i / 44
		local angle, radius = t * math.pi * 2 * turns - 0.6, 0.8 + t * 8.8
		out[#out + 1] = point(
			i == 0 and "M" or "L",
			12 + math.cos(angle) * radius,
			12 + math.sin(angle) * radius
		)
	end

	return table.concat(out)
end

local function snowflake()
	local out = {}

	for i = 0, 5 do
		local angle = i * math.pi / 3 + math.pi / 6
		local cos, sin = math.cos(angle), math.sin(angle)

		local function add(command, along, across)
			out[#out + 1] = point(command, 12 + cos * along - sin * across, 12 + sin * along + cos * across)
		end

		add("M", 0, 0)
		add("L", 10.6, 0)
		add("M", 9.6, 2.9)
		add("L", 6.9, 0)
		add("L", 9.6, -2.9)
	end

	return table.concat(out)
end

local sources = {
	fire = {
		solid(
			"M12.8 1.2C13.2 6 19 8.6 19 14.6C19 19.2 15.8 22.6 12 22.6C8.2 22.6 5 19.4 5 15C5 11.4 7.2 9.4 8.2 6.6C9.4 8.2 9.8 9.8 9.8 11.2C11.8 8.8 13 5.4 12.8 1.2Z",
			"M12 20.8C14 20.8 15.2 19.2 15.2 17.4C15.2 15.2 13.2 14 12.6 11.8C11.6 14.2 8.8 15 8.8 17.6C8.8 19.4 10.2 20.8 12 20.8Z"
		),
	},
	frozen = {stroke(snowflake()), 1.7},
	lightning = {solid("M14.5 1L4 13.6H10.8L9 23L20 9.6H12.8Z")},
	-- a drop with bubbles in it
	poison = {
		solid(
			"M12 1.2C12 1.2 4.6 10 4.6 15.2C4.6 19.4 7.9 22.6 12 22.6C16.1 22.6 19.4 19.4 19.4 15.2C19.4 10 12 1.2 12 1.2Z",
			circle(10, 16.8, 2.5),
			circle(14.6, 13, 1.7)
		),
	},
	-- a skull
	decay = {
		solid(
			"M12 1.6C6.6 1.6 3 5.4 3 10.2C3 13.2 4.4 15.4 6.8 16.8V22H9.6V19.4H10.9V22H13.1V19.4H14.4V22H17.2V16.8C19.6 15.4 21 13.2 21 10.2C21 5.4 17.4 1.6 12 1.6Z",
			circle(8.2, 10.8, 2.4),
			circle(15.8, 10.8, 2.4),
			"M12 13.2L10.7 16H13.3Z"
		),
	},
	confused = {stroke(spiral(2.3)), 2.3},
}
local cache = {}

-- x, y is the middle of it. false when the status has no icon
function status_icons.Draw(name, x, y, size, color, alpha)
	local source = sources[name]

	if not source then return false end

	local svg = cache[name]

	if not svg then
		svg = SVG.New(
			source[1],
			{
				Mode = "msdf",
				TextureSize = 64,
				StrokeWidth = source[2] or 1,
				LineCap = "round",
				LineJoin = "round",
			}
		)
		cache[name] = svg
	end

	if svg:GetStatus() ~= "loaded" then return true end

	render2d.PushMatrixf(x - size / 2, y - size / 2, size, size, 0)
	render2d.PushColor(color.r, color.g, color.b, alpha)
	svg:Draw()
	render2d.PopColor()
	render2d.PopMatrix()
	render2d.SetTexture(nil)
	return true
end

return status_icons
