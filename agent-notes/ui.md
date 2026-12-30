# UI widgets

Every widget under `goluwa/render2d/ui` (`elements/`, `widgets/`, `widgets/properties/`) is a `Panel:CreateTemplate("name")` class; start from `widgets/tree.lua` and `widgets/window.lua`. Instantiate with `Widget{Prop = value}{children}`. Every template ends with `return META:Register()`.

## Template rules

- Component defaults go in `META.CMP.transform = {...}`, `META.CMP.layout = {...}`; caller props merge on top and never mutate the shared defaults.
- Options are `META:GetSet` properties. Token or object valued options use a `nil` default because GetSet coerces string/number defaults. Do not name props after entity API (`State`, `Scroll`, `Size`, `Direction`), and declare `Font`/`FontSize` GetSets when forwarding text props, otherwise a `text` component is added.
- Construction is one pipeline in `goluwa/entities/base.lua` (`OnConstruct`) for every entity: flatten props (template `CMP` < `PropDefaults` chain < caller), add components, apply props in a deterministic order (GetSet declaration order, then alphabetical), `OnCreate()`, then `Ref`/`Parent`/`Key`. Never handle `Ref`, `Parent`, `Key`, `Tooltip*` in widgets. `OnCreate()` takes no props and must not mutate them: read `self.Foo`. Defaults depending on other props go in `META.PropDefaults(self, props)` (read-only `props`, returns a table).
- Custom `SetX` setters run while props are applied, before `OnCreate` and before internal children exist: guard them. A GetSet callback only fires when the value differs from the default, so a prop passed as its default never runs it; when a callback configures sub-panels, also apply the initial state explicitly at the end of `OnCreate`.
- Build internal children in `OnCreate` with `Parent = self, IsInternal = true`, kept in private `_fields`. Derived templates share one private-field namespace with their base: use distinct names.
- `META.Slot = "_content"` declares an inner panel for user children: `AddChild` of non-internal children goes there, `RemoveChildren()` clears only it, `RemoveAllChildren()` removes everything. Without a slot `RemoveChildren()` keeps `IsInternal` children, so a widget that rebuilds internal rows must call `RemoveAllChildren()`.
- Callbacks are default no-ops (`function META.OnChange() end`) assigned from props and called as `self.OnChange(value, self)`. Derived templates set `META.Base = Other` and call `META.BaseClass.OnCreate`.
- Theme tokens (`"M"`, `"primary"`, font names) in props like `Padding`, `Color`, `ChildGap`, `Size*`, `Font` are remembered and re-resolved on theme change (`Panel.RefreshTheme` -> `OnThemeChanged`). Never resolve a token in `OnCreate` and store the number. Theme-derived defaults use `theme.Dynamic(...)`; forward themed props to children with `self:GetPropertyToken("Padding")`. Widgets that bake theme values implement `META:OnThemeChanged()`.
- `theme.active:Draw(self)` dispatches on `pnl.ThemeName or pnl.Name`. HUD drawing (progress bars, reticles, HUD panels, keycaps, world text) goes through `theme.active:Draw*` methods so it follows the active theme; new HUD elements get a theme method and a gallery entry instead of fixed colors. Text drawn straight onto the game world uses `theme.active:GetWorldTextStyle()`, not the plain `text` token.
- `event.AddListener` is O(n) per add: never add a global listener per widget instance (use class-level `OnFirstCreated`/`OnLastRemoved` with one shared listener). Read layout component fields directly in hot paths instead of `:GetX()`.
- Escape is bound to `toggle_desktop` in `goluwa/main.lua`, so `event.Call("KeyInput", "escape")` is swallowed in tests; call the handler directly.
- Framebuffer color textures are sampled upside down by render2d, and image decoders differ in row order (`render2d.DrawTextureCover(..., flip_y)`). Check orientation with an asymmetric shape.
- `render2d.PushColor(r,g,b)` keeps the current alpha: pass alpha explicitly after a translucent fill.
- `render2d.DrawToTexture(w, h, draw)` runs `draw()` into a new texture of render2d's own format (the pipeline is built for the window target, so no other format or sample count) with blocking submit; the texture starts transparent and alpha blended fills leave premultiplied colour. It resets render2d state, so scissor and screen size are the target's. The format is half float with `--hdr` (still display encoded, marked `gamma_encoded`), so read it back with `Download():ToRGBA8()`, never by assuming 8 bit bgra.

## Notable widgets

Read the widget file for its props; the gallery page of the same name shows it in use.

- `elements/scrollable_panel.lua`: overlay scrollbars that never shift layout, keyboard scrolling, wheel pass-through at the extents, middle-button autoscroll.
- `widgets/tab_bar.lua`, `widgets/tabs.lua`: `SetValue` never fires `OnChange` (only a click does), so programmatic changes cannot loop.
- `widgets/timeline.lua`: rows of keys and clip blocks on one time axis. It holds no data state: every edit (scrub, select, move, trim, resize, scale a selection) is reported through `On*` callbacks and the caller updates `Rows`.
- `widgets/tree_table.lua` and `VirtualGrid`: draw rows or tiles instead of panels, so they scale to thousands of items; they implement `GetDrawnItems()` so the MCP UI driver can target them.
- Property editor (`widgets/properties/`): nodes by `Type` (`list`, `panel`, `curve`, `color_range`, `sound`, `code`, ...). Lists never mutate data themselves: every action calls back and the owner rebuilds the items. `RowButtons` and `ContextActions` on a node add buttons and menu entries. `PropertyEditor:SetFilter(text)` filters rows. Blocks (lists, groups) must not sit inside a flattened non group child. A property declared with `pick = "<what>"` gets a row button that calls the `PickObject` event with that name, a callback taking the picked value and `{target = object}`; `transform.Attachment` uses `"bone"`, handled by the editor picker's bone mode (`picker.Start{mode = "bone", transform = ..., on_pick = ...}`).
- pvars have a `category` (tab) and `group` (section), set with `pvars.StartGroup(...)` ... `pvars.EndGroup()`; `goluwa/render2d/ui/pvar_node.lua` turns a pvar into a property node.
- `Dropdown` menus beyond a size threshold are virtual and optionally searchable. `Window{Headerless = true}` is dragged by its content area. `elements/ghost.lua` draws a panel subtree again at another position (drag previews).

## Input history, autocomplete, undo

`goluwa/text_undo.lua`, `goluwa/input_history.lua`, `goluwa/autocomplete.lua` are plain logic; `TextEdit` consumes them through the `History` and `Autocomplete` props (`widgets/autocomplete_list.lua` is the floating list). `goluwa/cli/command_input.lua` completes `!` console commands/pvars for chat and the terminal repl (`goluwa/cli/repl.lua`).

- Tests that use a named `InputHistory` overwrite the user's real history file: use an unnamed one.
- `TextEdit:SetText` does not fire `OnTextChanged`, resets undo and ends a history search; `editor:SetText` is undoable. Type with `CharInput` events in tests.
- The panel's `OnKeyInput` prop runs before the editor; returning true for every key swallows modifier presses.

## Icons

All icons are defined in `goluwa/render2d/ui/themes/icons.lua` as stroked line drawings on a 24 unit grid, rendered as msdf from `render2d/svg.lua` via `math2d.StrokePolylines`, which needs a planar line graph: strokes must not cross except at shared vertices, keep enough spacing that the heaviest theme stroke weight does not merge lines, and stay half a stroke inside the viewBox. `addons/ui_gallery/lua/gallery/icons.lua` is the review page.

## Fonts

Every distinct (font, size, weight) is its own font object whose glyphs are rasterized and uploaded with a blocking GPU submit the first time a string needs them. Animate text size with `DrawText{scale = ...}` at a fixed `size`, never by changing `size` per frame. `fonts.DownloadGoogleFont{name, weight, subset}` resolves to a local ttf path; without `subset` Google serves only the latin subset, so text with Vietnamese (or other) letters needs `subset = "latin,vietnamese"`. Each resolved font is recorded in `storage/cache/google_fonts.txt` and later runs resolve from disk without a request, so a font changed upstream is only picked up after deleting that entry. Bitmap fonts: `glyphs.RegisterBitmapFont` plus a font path `"bitmap:name:scale"` (`render2d/fonts/bitmap.lua`).

## Desktop, HUD, menus

- `desktop.RegisterBackdrop` replaces the dimmed scene behind the desktop; `desktop.RegisterProgram{Content = Component}` registers a window-less react program.
- `event.Call("DrawDebug2D", dt)` is the first 2D pass: what is drawn in 2D about the 3D world (`debug_draw` text and 2D shapes, the editor gizmo's handles and labels) goes there, so it is over the scene and under the hud and every window.
- `event.Call("DrawHUD", dt)` draws before Draw2D and is skipped while `render2d.SetHudHidden(reason, hidden)` has any reason set.
- Load window (`goluwa/render2d/ui/load_window.lua`) only talks to `goluwa/loaders.lua` (see animation-and-source.md).
- Spawn menu: `addons/sandbox/lua/spawnmenu.lua` (hold `q`), model catalog in `model_catalog.lua` and `model_families.lua`. Tab hosts that fill a parent need `FitHeight = false` on every column/row between them and a `Splitter` or grid, otherwise they collapse.
- Asset browser and pickers live in `addons/editor` (`picker.lua`, built on the cached `assets.GetIndex(category)`), brush editing in `addons/editor/lua/brush_editor.lua`.

## Pointers and UI on 3D surfaces

Mouse input is driven by pointers (`components/mouse_input.lua`): each root panel tree has one. The window pointer drives `Panel.World` from the window mouse; a root made with `MouseInput.NewPointer(root)` gets its own position and button state. Widgets read the pointer of their own tree, `panel:GetPointer()` (`:GetPosition()`, `:IsButtonDown(button)`) or `mouse_input:GetGlobalMousePosition()` / `:IsGlobalMouseButtonDown()`, never `system.GetWindow():GetMousePosition()` or `input.IsMouseDown`, otherwise they only work on the window. `MouseInput.GetHoveredObject()` and `IsPressCapturedByUI()` are about the window pointer. `MouseInput.SetCapturePointer(pointer)` hands the window's mouse buttons, wheel and keyboard focus to another pointer wherever no window panel is under the mouse (its `Track` function moves it, `OnPressOutside` gets presses off its tree); `pointer:HasWindowInput()` is true for the window pointer and the capturing one, and decides keyboard focus, tooltips and menu focus.

- The `ui_surface` component (`goluwa/entities/components/ui_surface.lua`) owns a root panel (`surface:GetRoot()`, laid out in `Width` x `Height` ui units of `PixelSize` metres, drawn at `Resolution` pixels per unit; the pointer and `GetWorldBounds` are in pixels) drawn every frame into a texture on a plane facing +z through the entity origin, lit like a screen (`Brightness` in nits, 0 for a printed look). Compose into the root like any window, `react.Mount(tree, surface:GetRoot())` included. `Theme` (a theme name) resolves, animates and draws the surface's panels in that theme while the rest of the UI keeps the active one (`theme.For(entity)` gives a panel's theme, `theme.Get(name)` a shared theme object, `theme.Push`/`Pop` draws in one); panels resolve tokens before they have a parent, so a subtree attached to such a tree resolves them again (`Panel.RefreshTreeTheme`).
- Pointing: the game calls `use.Aim(user, origin, direction, hit, use_held)` every frame for the local player (from `usable.Find`). The surface the trace hits gets the pointer where the aim ray meets its plane, and holding use is `button_1`, so hover, click and drag work like a mouse. A press stays with its surface until release, even when the aim leaves it. A surface not aimed at for a frame releases and leaves.
- `Interaction = "engage"` makes use on the face engage the surface instead of clicking: a `View` eases to frame it (and stops the player, whose controls follow the camera), the OS cursor is freed and projected through the camera onto the face, and the surface captures the window pointer, so every mouse button, the wheel, keyboard focus, text input, menus and tooltips work as on a desktop. Game keybinds are off (`input.PushDisableFocus`). Escape (after a focused panel such as a menu had it), releasing a use key pressed while engaged, a press off the face or `surface:Release()` leave. Neither key leaves while an editable text has focus.
- With the cursor free over a pass through panel (holding C shows the desktop that way) the world shows through: the surface under the cursor (a visual ray from the camera, within 10 m) captures the window pointer directly, any `Interaction`, without engaging, and lets go when the cursor leaves it (a drag stays until release) or the panel goes. Presses off its face fall through to the window. Keyboard focus taken on it is dropped when it lets go.
- The authority's `use.Press` on a face is taken by the surface (`OnUse` returns true) on an engaging surface, otherwise only when a panel with `mouse_input` is under the hit, so a usable parent (a radio's power toggle) still gets presses on empty parts of the screen. Text that should not block that needs `IgnoreMouseInput`.
- An aimed surface never takes keyboard focus and shows no tooltips. `Panel.OpenContextMenu` opens in the tree of its `Anchor` (the window without one), so dropdowns and menu bars on a surface open their menus on it; `Panel.CloseContextMenu(root)` closes the menus of one tree. Code that sizes or places popups works in the local space of `panel:GetPointer():GetRoot()` (a surface root is scaled by `Resolution`), never with `Panel.World` sizes or world matrix translations.
- Panels exist only where `RENDER_3D` is, so UI callbacks run on clients: build surfaces from scripts on `RENDER_3D` only, and change shared state the usual way (prefab inputs, only where `network.HasAuthority()`). Example: the radio in `addons/sandbox/lua/interactives.lua` with `radio_screen.lua`. Tests: `luajit glw test entities/ui_surface.lua`.

# React style UI

`goluwa/render2d/ui/react.lua`: hooks and a keyed tree diff on top of the stateful widgets; tests `test/tests/panel/react.lua`, gallery page `react`. `react.Element(template)` makes a template return a description; `react.Component(fn)` makes a component; `react.Mount(tree, parent_entity)` returns a root with `Render`, `GetEntity`, `Unmount`. `import("goluwa/render2d/ui/react_ui.lua")` makes elements on first use (`ui.Button`, ...). Uses LuaJIT lambdas (`|x| -> expr`, `cond && Element{}`, `a ?? b`, `c ? a : b`). A nested ternary whose then-branch is an identifier parses as a method call: avoid it.

- Hooks are in `react.lua` (`UseState`, `UseRef`, `UseMemo`, `UseCallback`, `UseEffect`, `UseResource` for objects with a lifetime, `UseEvent`, ...). State changes batch and flush on the next `Update` (`react.Flush()` in tests).
- Props are diffed against the previous description, not the live widget, so widget-owned state (typed text) is never overwritten unless the app passes a different value. Props only read in `OnCreate` cannot update: change the `Key` to remount. Component tables like `layout = {}` diff per field and must be flat. A prop that disappears resets to its default.
- Widgets that keep their own state (slider, text edit, color picker) get a start value as a prop and report with `On*`; feeding the value back as `Value` can lose information. Imperative APIs go through `UseRef`.
- `react.Memo` skips renders on shallow-equal props: pass stable callbacks. `react.ErrorBoundary{Fallback}` tears a failing subtree down; per-frame callbacks (`Draw`, `Update`, ...) are never wrapped, since hot code must not run under `xpcall`.
- Editor pattern (`addons/editor/lua/editor_kit.lua`): per-frame and mouse state goes in one `UseResource`/`UseMemo` table nothing renders from; draw and mouse callbacks are `UseCallback(fn, {})`; per-frame work is `UseEvent("Update")`; what the user sees changing is state.
- Not supported: text children, hot reload of components (a reloaded component is a new type and remounts).

## Editors of data files

The effects, move and pose editors share `addons/editor/lua/document_editor.lua` (left window with menus, list over properties, `UseShortcuts`, history items, status) and `addons/editor/lua/editor_document.lua`. A session has a `Document` and the table being edited in `Data`; edits change it in place and call `Document:Commit(force)`, which finds what differs, names the step after it and merges quick changes of the same thing. `OnRestore(data)` fires once after any undo, redo or jump. `Saved` is what the file holds, `IsDirty` compares with it, `Adopt` makes foreign data (revert to file) an undoable step. The steps are in `goluwa/history.lua`, the object the scene editor uses with operations on live entities.

- Editor keys listen to `WindowKeyInput`, not `KeyInput`: key binds ignore ctrl (`y` opens the chat) and the sandbox has its own ctrl+z.

## Gallery and tests

The gallery (`luajit glw --2d --background --exit-on-error lua "import('addons/ui_gallery/lua/gallery_browser.lua')()"`) is the showcase: each file in `addons/ui_gallery/lua/gallery/` returns `{Name, Section, Order, View}`; build pages from `gallery_kit.lua` and spacing tokens only. `test/tests/panel/gallery.lua` builds every page in every theme; `test/tests/panel/construction.lua` covers the construction pipeline. To drive the UI like a user, see [mcp.md](mcp.md).

To compare a theme before and after a change, `addons/ui_gallery/lua/gallery_capture.lua` saves a picture of every gallery page, of windows, menus, dropdowns, tooltips, the dock and the desktop programs, and frame by frame films of what moves. The usage is at the top of the file; `Shard`/`Shards` run several processes at once (all of it in about 10 s with 12). The `states` page holds every control in every state without a mouse.

## Theme hooks and the jrpg theme

- `visual:SetOpacity(0..1)` fades a panel with everything in it. `DrawAlpha` is only the color the panel itself starts to draw with, most theme code replaces it. `render2d.PushAlphaMultiplier` nests (multiplies), `SetAlphaMultiplier` does not: use the push so that a faded panel stays faded.
- A theme starts animations with `self:Animate(pnl, config)`, so it can turn them off in one place. `OnWindowShown(window)` runs when a window is made or restored from the dock. `Draw` also gets the window itself, under its header and content, for shadows.
- `render2d.DrawShape{shape = "chamfered"}` cuts the corners by `border_radius`, in the same corner order as rounded ones. The jrpg theme makes everything from it with `DrawPlate`.
- jrpg `Fade(pnl, key, target, speed, from)` moves a value toward a target per panel, and `GetCycle(seconds)` is nil when nothing may move by itself. New effects go through these, `PushGlow` and `settings.decoration`, so they follow the `ui_jrpg_motion` (full, reduced, off), `ui_jrpg_glow` and `ui_jrpg_decoration` pvars.
- The lines of the jrpg property grid are drawn by each row (`DrawPropertyCells`), so they follow row heights and value columns.
- `Window{Ornament = "dial"}` swaps the dots of a jrpg window for a dial. It is for the odd window that should stand out, so the window asks for it and the theme never picks it.
- Size tokens `XXS`..`XXL` are spacing and can be a few pixels in a dense theme (jrpg, derma). An icon takes `icon`, `header_icon`, `small_icon` or `step_icon`. Button and window header padding are the theme's `GetButtonPadding` and `GetWindowHeaderPadding`.
- `Color(r, g, b)` has an alpha of 0. Pass the alpha.

## What a row of the entity tree shows

- An entity's row has the icon and colour of the component that says most about it (`ENTITY_ICON_ORDER` in `goluwa/render2d/ui/widgets/entity_tree.lua`). The icon and colour per component type are in `component_icons` there; a component template can say its own with `Icon` and `IconColor`. Colours are theme colour names by family: geometry blue, lights yellow, sound green, effects brown, behaviour purple, plain nodes `text_disabled`.
- An entity with nothing but a transform is a folder when it has children. An entity whose model is on a child sets the stored entity property `Kind = "model"` (any component type name) and gets that type's icon; the pac3 converter does this for model parts.
- A hidden entity's row is dimmed. The one that is hidden itself also has a crossed eye after its name; one hidden only by something above it does not. Hovering the row says why, from `visibility:GetReasonsHidden()`. All three are read at draw time, so the tree is not rebuilt when visibility changes.
- After the name are badges for what else the entity has, its scripts and behaviours: one per icon, none that repeats the row's own icon, none for `NO_BADGE` types (transform, visibility, animator…). A script's badge is the `Icon` and `IconColor` on the template it defines, a code icon without. Hovering lists each badged component with what its `Describe()` returns (on the component, or on the component a script defines), then why the row is hidden. The pac3 scripts have icons and `Describe()` (events: bolt, proxies: wave, bones, animation).
- A row whose icon is the model cube draws a small picture of the model instead, once there is one: the previews the asset browser makes and caches (`goluwa/render3d/tools/asset_preview.lua`), keyed by model file, so it is the model as it is in the file, not with the entity's materials or colours. An entity with `Kind = "model"` uses the model of the nearest entity under it (three levels). Models with no file (primitives, map brushes) keep the cube.
- The base tree takes these per node: `IsDimmed(node)`, `DrawIcon(node, size)` → true when it drew a picture in place of the icon, `Badges` (list of `{Icon, Color}`), `Mark(node)` → icon name and colour, `Tooltip` (text or `function(node)`).
- `FlattenSingleRoot` on a tree: with exactly one root, the root is a header row (strong font, no toggle, always open) and its children are drawn one level up, as roots. Rows keep their real level in `meta`; only what the guide lines are drawn from changes (`get_guide_meta`). The header's icon sits in the toggle column with a line down to the rows under it, which have a line up to it (`joined` in the guide meta, read by each theme's guide line drawing). The editor's entity tree has it on, so a prefab being edited is the header; the scene has two roots and is unaffected.
- A `ScrollablePanel` whose content is taken away and built again loses its place (the content is short for a layout or two and the scroll is clamped). `scrollable:HoldScroll()` before the rebuild keeps it: the panel goes back to where it was as the content grows, and lets go when it gets there, is scrolled by something else, or a second passes. The property editor does this in `rebuild_categories` for the scroll panel it sits in.

## Light and depth in 2d

- Shapes drawn between `render2d.PushPointLight(true)` and `PopPointLight` catch a light from the position given to `SetLightPosition(x, y, reach)` (current 2d space, once per target). It is added on top, so dark surfaces catch it; `SetLightStrength` is per shape, `SetBevelWidth` is how far in from the border it is lit, 0 lights the flat surface only (5% of the strength). `SetLighting` is the other one, a bevel lit from an angle and multiplied with the color.
- Bevel width, light angle or strength and shininess are per instance. Light color, ambient color, bevel height and the light position split a batch when lit shapes differ in them.
- `Theme:OnDrawTree(root)` is called before a tree of panels is drawn, for what is the same for every panel. The jrpg theme puts the light at the mouse there; its `GetWindowRank` counts the windows over one, once per drawn tree.
- A light somewhere else than the mouse is `SetLightPosition` in the space of the panel, `PushLight`, the shape, and `ResetLight` after it (the lights around a jrpg window that comes to the front). `UpdateLag` keeps how far the layers and the shadow of a dragged window are behind it, `GetLag` reads it.
- Effects when something happens: `Theme:OnRejected(pnl)` is called when a value field is given text it can't parse and when a disabled clickable is pressed (jrpg calls `Glitch`, also for a clicked negative button). `Theme:GetDrawnLine(pnl, line)` can change the characters a text is drawn with, not its layout (jrpg uses it for `Scramble`). `DrawChange` compares the value of a field with the last one it drew, so nothing has to tell it about a change.
- Window animations are the theme's: `OnWindowShown(window, restored)`, `OnWindowClosing(window, done)`, `OnWindowMinimized(window, done)` and `OnWindowMoved(window, old_position, old_size)`. `done` has to be called, now or later. The close button calls `window:RequestClose()`, which is animated, `window:OnClose()` from code closes at once. A minimized window can still be visible for a moment, ask `IsMinimized()`.
- `ui_jrpg_depth` (0 to 1) scales the shadows, the dimming of windows behind and the sliding layers. Each layer of dots is one textured rect.

## Blurred backdrops

- `goluwa/render2d/backdrop.lua`: `render2d.PrepareBackdrop(x, y, w, h, sigma, reuse)` before anything of a panel (its shadow too) is drawn, then `DrawBackdrop(sigma, shape)` draws a `DrawShape` filled with what is behind it. When the first returns false the panel has to be opaque.
- A blur pauses the pass of the target, blits a part of it into a half size `blur.Pyramid` and goes on. The first one in a frame is the whole target and shared; another is only made for a panel over something prepared after that, for the area under it. Only what went through `PrepareBackdrop` counts as drawn, so a panel drawn in between without it is missing behind later glass.
- `DrawBackdrop(sigma, shape, bend, bend_width)` bends what is behind near the border of the shape and splits its colors a little, like thick glass. Only the pixels within `bend_width` of the border pay for it.
- There is none (panels are opaque) with frame generation, a multisampled target, in `ui_surface` and in any `DrawToFramebuffer` that does not ask for it.
- The `coating` of `DrawBackdrop` multiplies what is seen through the glass with bands between cyan and violet, so it is only there where something bright is behind. A color laid over the whole window looked like an overlay and took contrast from weak text.
- The jrpg theme uses it through `PrepareGlass` and `DrawGlass`, `ui_jrpg_glass` 0 turns it off. The gpu timing scope is `render2d_backdrop`.

## Drawing cost

- Rects are written into one instance array and uploaded once per flush. What starts a new batch is a state a shader can not read per instance (blend, depth, stencil, a backdrop). A clip rect does not: quads are trimmed to it in the vertex shader, only a rotated quad that crosses it needs a scissor of its own. `render2d.CreateRectRun` with `DrawRectRun` draws many quads of one texture (the glyphs of a string) without going through the state for each.
- `visual.lua` caches which components of a panel have `OnPreDraw`, `OnDraw` and `OnPostDraw` in `draw_event_components`. It is thrown away when a component is added or removed, but not when a component gets such a function on its own later.
- `DrawShape` puts its state aside in one copy (`SaveShapeState`) instead of a push and pop of each setting, so it can not be nested in itself.
- `trace_break()` before the draw function of each panel was tried and was not worth it.
