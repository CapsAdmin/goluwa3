# LED screens

`addons/led_screen` draws animated LED matrix signs: anything drawn with render2d into a small framebuffer, one texel per LED, shown on an emissive panel whose dots are visible up close.

- The `led_screen` component builds the face (a plane facing +z, centred on the entity) and a case behind it. `Columns`, `Rows` and `Pitch` (metres) set the size; `ModuleColumns`/`ModuleRows` place the seams between modules.
- `screen:SetLayers{...}` sets the program, drawn bottom to top every tick (`UpdateRate` per second, staggered per screen). A layer is a function `(w, h, t, screen)` that draws with render2d, a table with `Draw(w, h, t, screen)`, or a table with `Paint(canvas, t, screen)`, which writes pixels into a CPU canvas (`lua/led_screen/canvas.lua`) that is uploaded and drawn for it. Per pixel effects belong in `Paint`; thousands of render2d rects per tick cost far more.
- `lua/led_screen/layers.lua` has ready layers: backgrounds (`Plasma`, `Rainbow`, `Stars`, `Snow`, `MatrixRain`, `Fireworks`, `Hearts`, `Ripples`), `Border` (patterns walked around the edge: chase, blink, alternate), `Text` (scrolling left, right or up, static, per letter rainbow, outline) and `Sprite` (pixel art frames from strings and a palette).
- Each tick a compute pass (`Texture:Shade`) expands the source into the display texture, `DotsPerLed` texels per LED: it quantizes the drive value (`ColorMode` `full` with `ColorDepth` bits, `rgb7` on/off per channel, `mono` in `MonoColor`), decodes it with the sRGB curve and multiplies a round dot mask normalized so the face averages `Brightness` nits at full white. Its mips are what distance sees, so far screens do not moiré, and what the emitter tree reads, so the floor in front lights up with the content.
- `screen:SetMask(function(x, y) return present end)` says which grid positions have an LED; the rest of the face is plain black and never lights. Round lamps, arrow lamps and seven segment digits are masks: unlit segments show their dark LEDs against the black face.
- `lua/led_screen/segments.lua` lays out seven segment digits (`Layout`, `Mask`, and a `Counter` paint layer); `lua/led_screen/traffic_light.lua` builds signal heads from lamp, arrow and countdown slots (`Head{slots = ...}`, then `head:Set(color)` and `head:SetCountdown(value, color)` from whatever drives them). The example scene cycles a pole of them from an `Update` listener.
- The face material sets `Reactive`, so TAA does not accumulate the changing content (see render3d-pipeline.md).
- Example: `addons/led_screen/lua/examples/led_screens.lua` (dawn, several signs on a glossy ground). Test: `luajit glw test led_screen`.

## Pitfalls

- Drawing offscreen with render2d during a frame goes through `render2d.DrawToFramebuffer(cmd, fb, draw)` before any render pass begins (`PreRenderPass`); it records into the frame's command buffer. `render2d.DrawToTexture` submits and waits, for one-off textures only.
- render2d's per frame instance buffer slots are reset only when a frame begins. Resetting them mid frame makes every offscreen draw in that frame overwrite the previous one.
- Pixel text needs an aliased SDF font (`fonts.New{Path = ..., Size = n, Aliased = true}`); raster fonts have no aliased mode.
- `Brightness` is in nits over the whole face; a lit dot is about three times brighter. Full white fields clip to white at dusk exposures, like a camera would show them.
