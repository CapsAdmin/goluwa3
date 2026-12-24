-- every element of the game hud on one screen, each drawn by the code the game runs, on a made up player and made up
-- enemies, without a 3d world. every cell plays a short loop, so bars drop, numbers land and prompts fade the way they do in a fight.
--
-- luajit glw --2d lua "import('lua/examples/hud_gallery.lua')"
--
-- HUD_GALLERY_OUT=path.png saves the sheet and quits
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local readiness = import("goluwa/readiness.lua")
local stage = import("lua/examples/hud_stage.lua")
local SHEET_W, SHEET_H = 2560, 1440
local OUT = os.getenv("HUD_GALLERY_OUT")
-- the moment of the loop that the saved picture shows
local OUT_TIME = tonumber(os.getenv("HUD_GALLERY_TIME") or 1.05)
local MARGIN = 24
local GAP = 16
local TITLE = 24
local gallery = {}

local function draw_backdrop(x, y, w, h)
	render2d.SetTexture(nil)
	local steps = 24

	for i = 0, steps - 1 do
		local t = i / (steps - 1)
		render2d.SetColor(0.2 + t * 0.22, 0.27 + t * 0.15, 0.38 + t * 0.04, 1)
		render2d.DrawRectf(x, y + h * i / steps, w, h / steps + 1)
	end
end

-- cells fill rows from left to right in the order they are listed
local function place(cells)
	local x, y, row = MARGIN, 64, 0

	for _, cell in ipairs(cells) do
		local w, h = cell.w, cell.h

		if x + w > SHEET_W - MARGIN then
			x, y, row = MARGIN, y + row + TITLE + GAP, 0
		end

		cell.sheet_x, cell.sheet_y = x, y + TITLE
		x = x + w + GAP
		row = math.max(row, h)
	end
end

local function draw_cell(cell, dt, scale)
	local x, y, w, h = cell.sheet_x, cell.sheet_y, cell.w, cell.h
	render2d.DrawText{
		text = cell.title,
		x = x,
		y = y - TITLE + 3,
		font = "Exo 2",
		weight = "Regular",
		size = 15,
		foreground_color = stage.LABEL,
	}
	render2d.SetScissor(x * scale, y * scale, w * scale, h * scale)
	draw_backdrop(x, y, w, h)
	render2d.PushMatrix()
	render2d.Translatef(x, y)
	render2d.Translatef(-cell.x, -cell.y)
	stage.Draw(cell, dt)
	render2d.PopMatrix()
	render2d.SetScissor(0, 0, render2d.GetSize())
end

function gallery.Show(title, cells)
	place(cells)

	local function draw(dt)
		local w, h = render2d.GetSize()
		local scale = math.min(w / SHEET_W, h / SHEET_H)
		render2d.SetTexture(nil)
		render2d.SetColor(0.03, 0.045, 0.075, 1)
		render2d.DrawRect(0, 0, w, h)
		render2d.PushMatrix()
		render2d.Scalef(scale, scale)
		render2d.DrawText{
			text = title,
			x = MARGIN,
			y = 18,
			font = "Orbitron",
			weight = "Bold",
			size = 24,
			foreground_color = stage.WHITE,
		}

		for _, cell in ipairs(cells) do
			draw_cell(cell, dt, scale)
		end

		render2d.PopMatrix()
	end

	render2d.SetHudHidden("hud_gallery", true)

	event.AddListener("Draw2D", "hud_gallery", function()
		draw(math.min(system.GetFrameTime(), 0.1))
	end)

	if not OUT then return end

	system.SetFixedFrameTime(1 / 60)

	-- fonts and icons are made when they are first drawn, so everything is seen once before the loops start over
	readiness.WhenReady(
		function()
			for _, cell in ipairs(cells) do
				stage.Restart(cell)
			end

			local time = 0

			event.AddListener("PostUpdate", "hud_gallery_capture", function()
				time = time + 1 / 60

				if time < OUT_TIME then return end

				event.RemoveListener("PostUpdate", "hud_gallery_capture")
				local texture = render2d.DrawToTexture(SHEET_W, SHEET_H, function()
					draw(0)
				end)
				texture:SaveWithoutAlpha(OUT)
				logf("[hud gallery] saved %s\n", OUT)
				system.ShutDown(0)
			end)
		end,
		40
	)
end

gallery.Show("GAME HUD", stage.CurrentCells())
return gallery
