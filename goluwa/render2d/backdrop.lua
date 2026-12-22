-- shapes that show what is behind them, blurred. the target cannot be read while it is drawn to, so its pass is paused,
-- a part of it is copied into a pyramid of half its size and blurred, and the pass goes on. every shape reads the same
-- pyramid, a part of it is only made again for a shape that is over something drawn after that part was made
local render2d = import("goluwa/render2d/render2d.lua")
local render = import("goluwa/render/render.lua")
local blur = import("goluwa/render/blur.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
-- for each time the target is drawn, over this a shape does not get a new blur
local MAX_CAPTURES = 8
local MIN_SIZE = 128
-- the main target is recorded while other ones are drawn, so they have their own pyramids
local pyramids = {}
local current = {captures = {}, drawn = {}}

function render2d.BeginBackdrops(cmd, target)
	local saved = current
	current = {cmd = cmd, target = target, captures = {}, drawn = {}, time = 0}
	return saved
end

function render2d.EndBackdrops(saved)
	current = saved
end

-- how many times the pass was paused since the target began to be drawn
function render2d.GetBackdropCaptureCount()
	return #current.captures
end

local function get_target_size(target)
	local extent = target:GetExtent()
	return tonumber(extent.width), tonumber(extent.height)
end

local function intersects(a, b)
	return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

local function contains(a, b)
	return b.x >= a.x and b.y >= a.y and b.x + b.w <= a.x + a.w and b.y + b.h <= a.y + a.h
end

-- the pixels of the target under a rectangle of the current 2d space
local function get_pixel_rect(x, y, w, h, max_w, max_h)
	local world = render2d.GetWorldMatrix()
	local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge

	for i = 0, 3 do
		local px, py = world:TransformVectorUnpacked(x + w * (i % 2), y + h * math.floor(i / 2), 0)
		x1, y1 = math.min(x1, px), math.min(y1, py)
		x2, y2 = math.max(x2, px), math.max(y2, py)
	end

	x1, y1 = math.max(math.floor(x1), 0), math.max(math.floor(y1), 0)
	x2, y2 = math.min(math.ceil(x2), max_w), math.min(math.ceil(y2), max_h)
	return {x = x1, y = y1, w = x2 - x1, h = y2 - y1}
end

local function is_fresh(rect)
	for i = #current.captures, 1, -1 do
		local capture = current.captures[i]

		if contains(capture, rect) then
			for _, drawn in ipairs(current.drawn) do
				if drawn.time > capture.time and intersects(drawn, rect) then return false end
			end

			return true
		end
	end

	return false
end

local function capture(rect, sigma, width, height)
	local cmd, target = current.cmd, current.target
	render2d.FlushBatches("backdrop")
	local image = target:PauseRendering(cmd)

	if not image then
		current.target = nil
		return false
	end

	gpu_timing.BeginScope(cmd, "render2d_backdrop")
	local half_w, half_h = math.ceil(width / 2), math.ceil(height / 2)
	local kind = target == render.target and "main" or "texture"
	local pyramid = pyramids[kind]

	if not pyramid then
		pyramid = blur.Pyramid{
			name = "render2d backdrop " .. kind,
			include_source = true,
			edge = "clamp",
			min_size = 8,
			levels = 5,
		}
		pyramids[kind] = pyramid
	end

	pyramid:Resize(half_w, half_h)

	-- the first one is for every shape that is not over another one
	if not current.captures[1] then
		rect = {x = 0, y = 0, w = width, h = height}
	else
		local pad = math.ceil(sigma * 3)
		local x1, y1 = math.max(rect.x - pad, 0), math.max(rect.y - pad, 0)
		-- on whole texels of the pyramid
		x1, y1 = x1 - x1 % 2, y1 - y1 % 2
		rect = {
			x = x1,
			y = y1,
			w = math.min(rect.x + rect.w + pad, width) - x1,
			h = math.min(rect.y + rect.h + pad, height) - y1,
		}
	end

	local region = {
		x = rect.x / 2,
		y = rect.y / 2,
		w = math.ceil(rect.w / 2),
		h = math.ceil(rect.h / 2),
	}
	render.TransitionResourceToTransferSrc(image, {cmd = cmd})
	cmd:PipelineBarrier{srcStage = {"fragment", "compute"}, dstStage = "transfer", memoryBarrier = true}
	cmd:BlitImage{
		src_image = image,
		src_x = rect.x,
		src_y = rect.y,
		src_width = rect.w,
		src_height = rect.h,
		dst_image = pyramid:GetTexture():GetImage(),
		dst_layout = "general",
		dst_x = region.x,
		dst_y = region.y,
		dst_width = region.w,
		dst_height = region.h,
	}
	cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
	pyramid:Downsample(cmd, 0, region)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "fragment", memoryBarrier = true}
	render.TransitionResourceToColorAttachment(image, {cmd = cmd, load_op = "load"})
	gpu_timing.EndScope(cmd, "render2d_backdrop")
	target:ResumeRendering(cmd)
	render2d.BindPipeline(true)
	current.time = current.time + 1
	rect.time = current.time
	current.captures[#current.captures + 1] = rect
	current.texture = pyramid:GetTexture()
	local format = target.GetColorFormat and
		target:GetColorFormat() or
		target:GetColorTexture().format
	current.srgb = format:find("_srgb", 1, true) ~= nil
	return true
end

-- called before anything of a panel is drawn, x, y, w and h are where it will be. makes what is behind it ready for
-- DrawBackdrop when it has to, and remembers the panel as something that others can be over. false when there is
-- nothing to show, the panel has to be opaque then. with reuse it never makes a new blur
function render2d.PrepareBackdrop(x, y, w, h, sigma, reuse)
	local target = current.target

	if not target or render.GetCommandBuffer() ~= current.cmd then return false end

	local width, height = get_target_size(target)

	if math.min(width, height) < MIN_SIZE then return false end

	local rect = get_pixel_rect(x, y, w, h, width, height)

	if rect.w <= 0 or rect.h <= 0 then return false end

	local ready = is_fresh(rect)

	if not ready and not reuse and sigma > 0 and #current.captures < MAX_CAPTURES then
		ready = capture(rect, sigma, width, height)
	end

	current.time = current.time + 1
	rect.time = current.time
	current.drawn[#current.drawn + 1] = rect
	return ready
end

-- a DrawShape filled with what PrepareBackdrop made ready. bend is how far what is behind moves at the border, like
-- behind thick glass, and bend_width how far in from the border it does. coating is 0 to 1, how much the glass
-- colors what is seen through it, between cyan and violet by where it is on the screen and where the light is
function render2d.DrawBackdrop(sigma, shape, bend, bend_width, coating)
	if not current.texture then return end

	render2d.PushTexture(current.texture)
	render2d.SetFlagBits("LINEAR_TEXTURE", current.srgb)
	render2d.PushBackdropMode(true)
	render2d.PushBackdropSigma(sigma)
	render2d.PushLightStrength(bend or 0)
	render2d.PushBevelWidth(bend and bend_width or 0)
	render2d.PushLightShininess(coating or 0)
	render2d.DrawShape(shape)
	render2d.PopLightShininess()
	render2d.PopBevelWidth()
	render2d.PopLightStrength()
	render2d.PopBackdropSigma()
	render2d.PopBackdropMode()
	render2d.PopTexture()
end
