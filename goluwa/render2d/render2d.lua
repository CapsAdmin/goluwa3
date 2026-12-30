local ffi = require("ffi")
local utility = import("goluwa/utility.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Rect = import("goluwa/structs/rect.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local render = import("goluwa/render/render.lua")
local render_stats = import("goluwa/render/stats.lua")
local blur = import("goluwa/render/blur.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local event = import("goluwa/event.lua")
local VertexBuffer = import("goluwa/render/vertex_buffer.lua")
local Mesh = import("goluwa/render/mesh.lua")
local Texture = import("goluwa/render/texture.lua")
local EasyPipelineGraphics = import("goluwa/render/easy_pipeline_graphics.lua")
local glsl_meta = import("goluwa/render/glsl_metadata.lua")
local Hash = import("goluwa/hash.lua")
local pvars = import("goluwa/cli/pvars.lua")
local render2d = {}

local function concat_constant_fields(...)
	local out = {}

	for _, fields in ipairs({...}) do
		for _, field in ipairs(fields) do
			out[#out + 1] = {field[1], field[2], field[3], field[4]}
		end
	end

	return out
end

local vertex_push_constant_fields = {
	{"projection_view_world", "mat4"},
}
local fragment_draw_constant_fields = {
	{"global_color", "vec4"},
	{"texture_index", "int"},
	{"sdf_texture_index", "int"},
	{"sdf_uv_offset", "vec2"},
	{"sdf_uv_scale", "vec2"},
	{"sdf_uv_bounds", "vec4"},
	{"flags", "int"},
	{"color_uv_offset", "vec2"},
	{"color_uv_scale", "vec2"},
	{"color_uv_rotation", "float"},
	{"light_color", "vec3"},
	{"ambient_color", "vec3"},
	-- x, y in pixels of the target and how far the point light reaches, 0 when there is none
	{"light_position", "vec3"},
	{"backdrop_sigma", "float"},
}
local fragment_shape_constant_fields = {
	{"border_radius", "vec4"},
	{"outline_width", "float"},
	{"rect_size", "vec2"},
	{"sdf_threshold", "float"},
	{"sdf_texel_range", "float"},
	{"sdf_rect_size", "vec2"},
	{"sdf_bias", "float"},
	{"sdf_gamma", "float"},
	{"sdf_softness", "float"},
	{"subpixel_strength", "float"},
	{"bevel_width", "float"},
	{"bevel_height", "float"},
	{"light_angle", "float"},
	{"light_shininess", "float"},
}
local fragment_patch_constant_fields = {
	{"nine_patch_x_count", "int"},
	{"nine_patch_y_count", "int"},
	{"nine_patch_x_stretch", "float", 6},
	{"nine_patch_y_stretch", "float", 6},
}
local rect_draw_state_tail_fields = {
	{"depth_mode_id", "int"},
	{"depth_write", "int"},
	{"stencil_mode_id", "int"},
	{"stencil_ref", "int"},
	{"scissor", "int", 4},
}
local fragment_constant_fields = concat_constant_fields(
	fragment_draw_constant_fields,
	fragment_shape_constant_fields,
	fragment_patch_constant_fields
)
local RectDrawState = glsl_meta.build_ffi_type(
	"scalar",
	"Render2DRectDrawState",
	concat_constant_fields(fragment_constant_fields, rect_draw_state_tail_fields)
)
local constants_size = ffi.sizeof(RectDrawState)
local DEFAULT_BLEND_MODE = "alpha"
local DEFAULT_COLOR_WRITE_MASK = "rgba"
local DEFAULT_DEPTH_MODE = "none"
local depth_mode_ids, depth_mode_names, depth_mode_to_compare_op = {}, {}, {}

do
	local modes = {
		{"none"},
		{"less", "less"},
		{"lequal", "less_or_equal"},
		{"equal", "equal"},
		{"gequal", "greater_or_equal"},
		{"greater", "greater"},
		{"notequal", "not_equal"},
		{"always", "always"},
	}

	for id, mode in ipairs(modes) do
		depth_mode_ids[mode[1]] = id
		depth_mode_names[id] = mode[1]

		if mode[2] then depth_mode_to_compare_op[mode[1]] = mode[2] end
	end
end

local stencil_mode_names = {
	"none",
	"write",
	"mask_write",
	"mask_test",
	"mask_decrement",
	"test",
	"test_inverse",
	"greater",
}
local stencil_mode_ids = {}

for id, name in ipairs(stencil_mode_names) do
	stencil_mode_ids[name] = id
end

local function blend_preset(blend, src_color, dst_color, color_op, src_alpha, dst_alpha, alpha_op)
	return {
		blend = blend,
		src_color_blend_factor = src_color,
		dst_color_blend_factor = dst_color,
		color_blend_op = color_op,
		src_alpha_blend_factor = src_alpha,
		dst_alpha_blend_factor = dst_alpha,
		alpha_blend_op = alpha_op,
		color_write_mask = DEFAULT_COLOR_WRITE_MASK,
	}
end

render2d.blend_modes = {
	alpha = blend_preset(
		true,
		"src_alpha",
		"one_minus_src_alpha",
		"add",
		"one",
		"one_minus_src_alpha",
		"add"
	),
	additive = blend_preset(true, "src_alpha", "one", "add", "zero", "one", "add"),
	multiply = blend_preset(true, "dst_color", "zero", "add", "dst_alpha", "zero", "add"),
	premultiplied = blend_preset(true, "one", "one_minus_src_alpha", "add", "one", "one_minus_src_alpha", "add"),
	screen = blend_preset(true, "one", "one_minus_src_color", "add", "one", "one_minus_src_alpha", "add"),
	subtract = blend_preset(true, "src_alpha", "one", "reverse_subtract", "one", "one", "reverse_subtract"),
	none = blend_preset(false, "one", "zero", "add", "one", "zero", "add"),
	subpixel = blend_preset(
		true,
		"src1_color",
		"one_minus_src1_color",
		"add",
		"one",
		"one_minus_src_alpha",
		"add"
	),
}

local function stencil_mode(stencil_test, pass_op, compare_op, color_write_mask)
	return {
		stencil_test = stencil_test,
		front = {
			fail_op = "keep",
			pass_op = pass_op,
			depth_fail_op = "keep",
			compare_op = compare_op,
		},
		color_write_mask = color_write_mask or "",
	}
end

render2d.stencil_modes = {
	none = stencil_mode(false, "keep", "always", DEFAULT_COLOR_WRITE_MASK),
	write = stencil_mode(true, "replace", "always"),
	mask_write = stencil_mode(true, "increment_and_clamp", "equal"),
	mask_test = stencil_mode(true, "keep", "equal", DEFAULT_COLOR_WRITE_MASK),
	mask_decrement = stencil_mode(true, "decrement_and_clamp", "equal"),
	test = stencil_mode(true, "keep", "equal", DEFAULT_COLOR_WRITE_MASK),
	greater = stencil_mode(true, "keep", "greater", DEFAULT_COLOR_WRITE_MASK),
	test_inverse = stencil_mode(true, "keep", "not_equal", DEFAULT_COLOR_WRITE_MASK),
}
render2d.state = {
	render = {
		fragment = {
			constants = RectDrawState(),
			rect_size = {w = 0, h = 0, lw = 0, lh = 0},
			color_uv = ffi.new("struct { double x, y, w, h, r; }", 0, 0, 1, 1, 0),
			sdf_uv = ffi.new("struct { double x, y, w, h; }", 0, 0, 1, 1),
			alpha_multiplier = 1,
		},
		textures = {
			texture = nil,
			sdf_texture = nil,
		},
		pipeline = {
			blend = nil,
			depth = {mode = DEFAULT_DEPTH_MODE, write = false},
			stencil = {mode = "none", ref = 0},
			scissor = {x = 0, y = 0, w = 0, h = 0},
		},
		options = {
			batched_rect_draws_enabled = true,
			rect_batch_mode = "instanced",
			computed_margin = 0,
			computed_margin_dirty = true,
			margin_override = nil,
		},
	},
	runtime = {
		batch = {
			state = {
				pending_draws = 0,
				is_flushing = false,
				segments = {},
			},
			mode_ids = {
				immediate = 1,
				replay = 2,
				instanced = 3,
			},
			next_entry_slot = 1,
			next_world_matrix_slot = 1,
			next_rect_draw_state_snapshot_slot = 1,
			next_rect_draw_state_slot = 1,
			first_entry_slot = 1,
			first_world_matrix_slot = 1,
			first_rect_draw_state_snapshot_slot = 1,
			first_rect_draw_state_slot = 1,
			rect_state_version = 0,
		},
		pipeline_state = {
			dirty = true,
			synced_pipeline = nil,
			applied_pipeline = nil,
			applied_blend = nil,
			applied_depth_mode = nil,
			applied_depth_write = nil,
			applied_stencil_mode = nil,
			applied_stencil_ref = nil,
		},
		frame = {
			next_rect_batch_instance_buffer_slot = 1,
		},
		camera = {
			projection = Matrix44(),
			view = Matrix44(),
			viewport = Rect(0, 0, 512, 512),
			view_pos = Vec2(0, 0),
			view_zoom = Vec2(1, 1),
			view_angle = 0,
			world_matrix_stack = {Matrix44()},
			world_matrix_stack_pos = 1,
			projection_view = Matrix44(),
			projection_view_world = Matrix44(),
		},
		mesh = {
			last_bound = nil,
			last_cmd = nil,
		},
	},
}
-- These tables are never replaced, so compiled code has them as constants instead of looking them up. A pointer
-- because a struct this large would be loaded every time
local frag_constants = ffi.cast(ffi.typeof("$ *", RectDrawState), render2d.state.render.fragment.constants)
local fragment_state = render2d.state.render.fragment
local texture_state = render2d.state.render.textures
local pipeline_settings = render2d.state.render.pipeline
local draw_options = render2d.state.render.options
local batch_runtime = render2d.state.runtime.batch
local batch_state = render2d.state.runtime.batch.state
local pipeline_sync = render2d.state.runtime.pipeline_state
local frame_runtime = render2d.state.runtime.frame
local camera_state = render2d.state.runtime.camera
local mesh_runtime = render2d.state.runtime.mesh
render2d.rect_batch_world_matrices = {}
render2d.rect_batch_entries = {}
render2d.rect_batch_state_snapshots = {}
render2d.rect_batch_draw_states = {}
render2d.rect_batch_instance_buffers = {}
local blend_key_interner = Hash.New()
-- numbers that every rect needs are in structs: compiled code has to check the type of each value it reads from a
-- table, and with too many checks in a loop that draws it is not compiled at all
local clip = ffi.new([[
	struct {
		// where the clip rect ends, infinite where the target ends as well
		double left, top, right, bottom;
		// from clip space to pixels
		double half_w, half_h;
	}
]])
local SegmentNumbers = ffi.typeof([[
	struct {
		double version;
		int32_t first, count;
		// something in it is cut off by a clip rect that is not cut on the cpu. All of it has to be inside of that then,
		// otherwise the clip rects do not matter and the scissor is all of them together
		bool is_clipped;
		double limit_x1, limit_y1, limit_x2, limit_y2;
		double scissor_x1, scissor_y1, scissor_x2, scissor_y2;
		double x1, y1, x2, y2;
	}
]])

local function update_clip()
	local scissor = pipeline_settings.scissor
	local viewport = camera_state.viewport
	local x1, y1 = scissor.x, scissor.y
	local x2, y2 = x1 + scissor.w, y1 + scissor.h
	-- one that ends with the target does not cut off anything the target does not
	clip.left = x1 <= 0 and -math.huge or x1
	clip.top = y1 <= 0 and -math.huge or y1
	clip.right = x2 >= viewport.w and math.huge or x2
	clip.bottom = y2 >= viewport.h and math.huge or y2
	clip.half_w = viewport.w * 0.5
	clip.half_h = viewport.h * 0.5
end

-- the instances of what is queued, written as it is drawn and copied to the gpu once per flush
local instances = {vertices = nil, data = nil, capacity = 0, count = 0, first = 0}

local function reset_rect_batch_instance_frame_state()
	frame_runtime.next_rect_batch_instance_buffer_slot = 1
end

local function reset_rect_batch_matrix_pool_state()
	-- what is before these belongs to a batch that was put aside with SaveBatchState
	batch_runtime.next_entry_slot = batch_runtime.first_entry_slot
	batch_runtime.next_world_matrix_slot = batch_runtime.first_world_matrix_slot
	batch_runtime.next_rect_draw_state_snapshot_slot = batch_runtime.first_rect_draw_state_snapshot_slot
	batch_runtime.next_rect_draw_state_slot = batch_runtime.first_rect_draw_state_slot
	instances.count = instances.first
end

local function next_batch_rect_version()
	batch_runtime.rect_state_version = batch_runtime.rect_state_version + 1
end

function render2d.SetRectBatchMode(mode)
	assert(batch_runtime.mode_ids[mode])
	draw_options.rect_batch_mode = mode
end

function render2d.GetRectBatchMode()
	return draw_options.rect_batch_mode
end

utility.MakePushPopFunction(render2d, "RectBatchMode", 1)
local bind_mesh_immediate
local draw_rect_immediate
local apply_scissor_to_command_buffer
local float_size = ffi.sizeof("float")
local float_pointer = ffi.typeof("float *")
local vec_spec_by_component_count = {
	[1] = {type = "float", format = "r32_sfloat"},
	[3] = {type = "vec3", format = "r32g32b32_sfloat"},
	[4] = {type = "vec4", format = "r32g32b32a32_sfloat"},
}

local function snapshot_passthrough(name, component_count, fragment_values)
	local spec = vec_spec_by_component_count[component_count]
	return {
		name = name,
		type = spec.type,
		format = spec.format,
		fragment_values = fragment_values,
	}
end

local rect_batch_fragment_passthrough_fields = {
	snapshot_passthrough(
		"batch_global_color",
		4,
		{{"draw.global_color", "batch_global_color", "in_batch_global_color"}}
	),
	{
		name = "batch_uv_transform",
		type = "vec4",
		format = "r32g32b32a32_sfloat",
		fragment_values = {
			{"draw.sdf_uv_offset", "batch_uv_offset", "in_batch_uv_transform.xy"},
			{"draw.sdf_uv_scale", "batch_uv_scale", "in_batch_uv_transform.zw"},
		},
	},
	{
		name = "batch_shape_state",
		type = "vec4",
		format = "r32g32b32a32_sfloat",
		fragment_values = {
			{"shape.bevel_width", "batch_bevel_width", "in_batch_shape_state.x"},
			{"shape.light_angle", "batch_light_angle", "in_batch_shape_state.y"},
			{"draw.flags", {"int", "batch_flags"}, "int(round(in_batch_shape_state.z))"},
			{"shape.light_shininess", "batch_light_shininess", "in_batch_shape_state.w"},
		},
	},
	snapshot_passthrough(
		"batch_border_radius",
		4,
		{{"shape.border_radius", "batch_border_radius", "in_batch_border_radius"}}
	),
	{
		name = "batch_rect_geometry",
		type = "vec4",
		format = "r32g32b32a32_sfloat",
		fragment_values = {
			{"shape.rect_size", "batch_rect_size", "in_batch_rect_geometry.xy"},
			{"shape.sdf_rect_size", "batch_sdf_rect_size", "in_batch_rect_geometry.zw"},
		},
	},
	{
		name = "batch_material_state",
		type = "vec3",
		format = "r32g32b32_sfloat",
		fragment_values = {
			{"shape.sdf_threshold", "batch_sdf_threshold", "in_batch_material_state.x"},
			{"shape.sdf_texel_range", "batch_sdf_texel_range", "in_batch_material_state.y"},
			{
				"draw.texture_index",
				{"int", "batch_texture_index"},
				"int(round(in_batch_material_state.z))",
			},
		},
	},
	{
		name = "batch_sdf_texture_index",
		type = "float",
		format = "r32_sfloat",
		fragment_values = {
			{
				"draw.sdf_texture_index",
				{"int", "batch_sdf_texture_index"},
				"int(round(in_batch_sdf_texture_index))",
			},
		},
	},
	{
		name = "batch_color_uv_transform",
		type = "vec4",
		format = "r32g32b32a32_sfloat",
		fragment_values = {
			{
				"draw.color_uv_offset",
				"batch_color_uv_transform",
				"in_batch_color_uv_transform.xy",
			},
			{"draw.color_uv_scale", "batch_color_uv_scale", "in_batch_color_uv_transform.zw"},
		},
	},
	snapshot_passthrough(
		"batch_color_uv_rotation",
		1,
		{
			{
				"draw.color_uv_rotation",
				"batch_color_uv_rotation",
				"in_batch_color_uv_rotation",
			},
		}
	),
	snapshot_passthrough(
		"batch_outline_width",
		1,
		{{"shape.outline_width", "batch_outline_width", "in_batch_outline_width"}}
	),
	{
		name = "batch_sdf_tuning",
		type = "vec4",
		format = "r32g32b32a32_sfloat",
		fragment_values = {
			{"shape.sdf_bias", "batch_sdf_bias", "in_batch_sdf_tuning.x"},
			{"shape.sdf_gamma", "batch_sdf_gamma", "in_batch_sdf_tuning.y"},
			{"shape.sdf_softness", "batch_sdf_softness", "in_batch_sdf_tuning.z"},
			{"shape.subpixel_strength", "batch_subpixel_strength", "in_batch_sdf_tuning.w"},
		},
	},
	snapshot_passthrough(
		"batch_sdf_uv_bounds",
		4,
		{{"draw.sdf_uv_bounds", "batch_sdf_uv_bounds", "in_batch_sdf_uv_bounds"}}
	),
}

function render2d.GetBatchState()
	return batch_state
end

function render2d.HasPendingBatches()
	return batch_state.pending_draws > 0
end

function render2d.MarkBatchesPending(count)
	batch_state.pending_draws = batch_state.pending_draws + (count or 1)
	return batch_state.pending_draws
end

function render2d.ClearPendingBatches()
	render2d.ClearPending()
	reset_rect_batch_matrix_pool_state()
end

function render2d.ClearPending()
	batch_state.pending_draws = 0
	table.clear(batch_state.segments)
end

local slot_names = {
	"entry_slot",
	"world_matrix_slot",
	"rect_draw_state_snapshot_slot",
	"rect_draw_state_slot",
}

-- puts what is queued aside, so that something else can be drawn and flushed until RestoreBatchState
function render2d.SaveBatchState()
	local state = batch_state
	local saved = {
		pending_draws = state.pending_draws,
		segments = list.copy(state.segments),
		first_instance = instances.first,
		instance_count = instances.count,
		slots = {},
	}
	instances.first = instances.count

	for _, name in ipairs(slot_names) do
		saved.slots[name] = {batch_runtime["first_" .. name], batch_runtime["next_" .. name]}
		batch_runtime["first_" .. name] = batch_runtime["next_" .. name]
	end

	return saved
end

function render2d.RestoreBatchState(saved)
	local state = batch_state
	state.pending_draws = saved.pending_draws
	state.segments = saved.segments
	instances.first = saved.first_instance
	instances.count = saved.instance_count

	for _, name in ipairs(slot_names) do
		batch_runtime["first_" .. name] = saved.slots[name][1]
		batch_runtime["next_" .. name] = saved.slots[name][2]
	end
end

function render2d.MarkPipelineStateDirty()
	pipeline_sync.dirty = true
	next_batch_rect_version()
end

-- the ones made here are never changed, so they can be handed out and set again as they are
local canonical_blend_modes = setmetatable({}, {__mode = "k"})

local function canonicalize_blend_mode_state(state)
	if canonical_blend_modes[state] then return state end

	local blend = state.blend

	if blend == nil then
		blend = false

		for _, key in ipairs{
			"src_color_blend_factor",
			"dst_color_blend_factor",
			"color_blend_op",
			"src_alpha_blend_factor",
			"dst_alpha_blend_factor",
			"alpha_blend_op",
		} do
			if state[key] ~= nil then
				blend = true

				break
			end
		end
	end

	local result = {
		blend = blend,
		src_color_blend_factor = state.src_color_blend_factor or "one",
		dst_color_blend_factor = state.dst_color_blend_factor or "zero",
		color_blend_op = state.color_blend_op or "add",
		src_alpha_blend_factor = state.src_alpha_blend_factor or "one",
		dst_alpha_blend_factor = state.dst_alpha_blend_factor or "zero",
		alpha_blend_op = state.alpha_blend_op or "add",
		color_write_mask = state.color_write_mask or DEFAULT_COLOR_WRITE_MASK,
	}
	result.batch_key = blend_key_interner:intern_scalars(
		{
			result.blend,
			result.src_color_blend_factor,
			result.dst_color_blend_factor,
			result.color_blend_op,
			result.src_alpha_blend_factor,
			result.dst_alpha_blend_factor,
			result.alpha_blend_op,
			result.color_write_mask,
		},
		8
	)
	canonical_blend_modes[result] = true
	return result
end

local blend_preset_states = {}

local function get_blend_preset_state(mode_name)
	mode_name = mode_name or DEFAULT_BLEND_MODE

	if blend_preset_states[mode_name] then return blend_preset_states[mode_name] end

	local preset = render2d.blend_modes[mode_name]

	if not preset then
		local valid_modes = {}

		for mode in pairs(render2d.blend_modes) do
			table.insert(valid_modes, mode)
		end

		table.sort(valid_modes)
		error(
			"Invalid blend mode: " .. tostring(mode_name) .. ". Valid modes: " .. table.concat(valid_modes, ", "),
			2
		)
	end

	blend_preset_states[mode_name] = canonicalize_blend_mode_state(preset)
	return blend_preset_states[mode_name]
end

local function sync_pipeline_state(force)
	local pipeline = render2d.GetActivePipeline()

	if
		not force and
		not pipeline_sync.dirty and
		pipeline_sync.synced_pipeline == pipeline
	then
		return
	end

	local blend_mode = pipeline_settings.blend or get_blend_preset_state(DEFAULT_BLEND_MODE)
	local depth_state = pipeline_settings.depth
	local stencil_state = pipeline_settings.stencil
	local stencil_mode_def = render2d.stencil_modes[stencil_state.mode or "none"]
	local depth_mode_name = depth_state.mode or DEFAULT_DEPTH_MODE
	local stencil_ref = stencil_state.ref ~= nil and stencil_state.ref or 1
	local cmd = assert(render.GetCommandBuffer())
	local applied = pipeline_sync

	if
		applied.applied_pipeline ~= pipeline or
		applied.applied_blend ~= blend_mode or
		applied.applied_depth_mode ~= depth_mode_name or
		applied.applied_depth_write ~= depth_state.write or
		applied.applied_stencil_mode ~= stencil_state.mode or
		applied.applied_stencil_ref ~= stencil_ref
	then
		pipeline:SetBlend(blend_mode.blend)
		pipeline:SetSrcColorBlendFactor(blend_mode.src_color_blend_factor)
		pipeline:SetDstColorBlendFactor(blend_mode.dst_color_blend_factor)
		pipeline:SetColorBlendOp(blend_mode.color_blend_op)
		pipeline:SetSrcAlphaBlendFactor(blend_mode.src_alpha_blend_factor)
		pipeline:SetDstAlphaBlendFactor(blend_mode.dst_alpha_blend_factor)
		pipeline:SetAlphaBlendOp(blend_mode.alpha_blend_op)
		pipeline:SetColorWriteMask(stencil_mode_def.color_write_mask or blend_mode.color_write_mask)
		pipeline:SetDepthTest(depth_mode_name ~= DEFAULT_DEPTH_MODE)
		pipeline:SetDepthWrite(depth_state.write == true)
		pipeline:SetDepthCompareOp(depth_mode_to_compare_op[depth_mode_name] or "always")
		pipeline:SetStencilTest(stencil_mode_def.stencil_test)

		do
			pipeline:SetFrontStencilFailOp(stencil_mode_def.front.fail_op)
			pipeline:SetFrontStencilPassOp(stencil_mode_def.front.pass_op)
			pipeline:SetFrontStencilDepthFailOp(stencil_mode_def.front.depth_fail_op)
			pipeline:SetFrontStencilCompareOp(stencil_mode_def.front.compare_op)
			pipeline:SetFrontStencilReference(stencil_ref)
			pipeline:SetFrontStencilCompareMask(0xFF)
			pipeline:SetFrontStencilWriteMask(0xFF)
			pipeline:SetBackStencilFailOp(stencil_mode_def.front.fail_op)
			pipeline:SetBackStencilPassOp(stencil_mode_def.front.pass_op)
			pipeline:SetBackStencilDepthFailOp(stencil_mode_def.front.depth_fail_op)
			pipeline:SetBackStencilCompareOp(stencil_mode_def.front.compare_op)
			pipeline:SetBackStencilReference(stencil_ref)
			pipeline:SetBackStencilCompareMask(0xFF)
			pipeline:SetBackStencilWriteMask(0xFF)
		end

		applied.applied_pipeline = pipeline
		applied.applied_blend = blend_mode
		applied.applied_depth_mode = depth_mode_name
		applied.applied_depth_write = depth_state.write
		applied.applied_stencil_mode = stencil_state.mode
		applied.applied_stencil_ref = stencil_ref
	end

	pipeline:Bind(cmd, render.GetCurrentFrame())
	pipeline_sync.dirty = false
	pipeline_sync.synced_pipeline = pipeline
end

local function get_render2d_fragment_constants_source()
	return frag_constants
end

local batch_counter_fields = {
	"flushes",
	"queued_draws",
	"queued_segments",
	"gpu_draw_calls",
	"instanced_draws",
	"instanced_segments",
	"replay_draws",
	"max_segment_size",
}

local function new_batch_counters()
	local counters = {}

	for _, key in ipairs(batch_counter_fields) do
		counters[key] = 0
	end

	return counters
end

local function reset_batch_counters(target)
	target = target or new_batch_counters()

	for _, key in ipairs(batch_counter_fields) do
		target[key] = 0
	end

	return target
end

local function copy_batch_counters(dst, src)
	reset_batch_counters(dst)

	for _, key in ipairs(batch_counter_fields) do
		dst[key] = src[key]
	end

	return dst
end

function render2d.ResetBatchCounters()
	render2d.batch_counters = reset_batch_counters(render2d.batch_counters)
	render2d.last_batch_counters = reset_batch_counters(render2d.last_batch_counters)
	return render2d.last_batch_counters
end

function render2d.GetBatchCounters()
	render2d.last_batch_counters = render2d.last_batch_counters or new_batch_counters()
	return render2d.last_batch_counters
end

function render2d.GetLiveBatchCounters()
	render2d.batch_counters = render2d.batch_counters or new_batch_counters()
	return render2d.batch_counters
end

render2d.batch_counters = new_batch_counters()
render2d.last_batch_counters = new_batch_counters()

-- the light values that are not in the instance data: every lit rect of a segment has the same ones
local function is_same_light(a, b)
	return a == b or
		(
			a.bevel_height == b.bevel_height and
			a.light_position[0] == b.light_position[0] and
			a.light_position[1] == b.light_position[1] and
			a.light_position[2] == b.light_position[2] and
			a.light_color[0] == b.light_color[0] and
			a.light_color[1] == b.light_color[1] and
			a.light_color[2] == b.light_color[2] and
			a.ambient_color[0] == b.ambient_color[0] and
			a.ambient_color[1] == b.ambient_color[1] and
			a.ambient_color[2] == b.ambient_color[2]
		)
end

local function apply_segment_light(light)
	local constants = frag_constants
	constants.bevel_height = light.bevel_height

	for i = 0, 2 do
		constants.light_color[i] = light.light_color[i]
		constants.ambient_color[i] = light.ambient_color[i]
		constants.light_position[i] = light.light_position[i]
	end
end

-- makes sure there is space for that many more, which can move the ones there are
local function reserve_instances(amount)
	local needed = instances.count + amount

	if needed <= instances.capacity then return end

	local capacity = math.max(instances.capacity * 2, 1024)

	while capacity < needed do
		capacity = capacity * 2
	end

	local buffer = VertexBuffer.New(
		capacity,
		render2d.rect_batch_instance_buffer_attributes,
		"render2d queued rects",
		"host"
	)

	if instances.count > 0 then
		ffi.copy(buffer.data, instances.buffer.data, buffer.stride * instances.count)
	end

	instances.buffer = buffer
	instances.vertices = buffer:GetVertices()
	instances.stride = buffer.stride
	instances.capacity = capacity
end

-- most of what is drawn after something else has the same textures. Only kept until the next flush, a texture can get
-- another view and with it another index
local last_texture, last_texture_index
local last_sdf_texture, last_sdf_texture_index

local function forget_texture_indices()
	last_texture, last_sdf_texture = nil, nil
end

local function write_instance(vertex, matrix, w, h, qw, qh, margin)
	local texture = texture_state.texture
	local sdf_texture = texture_state.sdf_texture

	if texture and texture ~= last_texture then
		last_texture_index = render2d.rect_batch_pipeline:GetTextureIndex(texture)
		last_texture = texture
	end

	if sdf_texture and sdf_texture ~= last_sdf_texture then
		last_sdf_texture_index = render2d.rect_batch_pipeline:GetTextureIndex(sdf_texture)
		last_sdf_texture = sdf_texture
	end

	local uv_offset = frag_constants.sdf_uv_offset
	local uv_scale = frag_constants.sdf_uv_scale
	local off_x = uv_offset[0]
	local off_y = uv_offset[1]
	local scale_x = uv_scale[0]
	local scale_y = uv_scale[1]
	local out = vertex.batch_sdf_uv_bounds
	out[0] = off_x
	out[1] = off_y
	out[2] = off_x + scale_x
	out[3] = off_y + scale_y

	if margin > 0 and w > 0 and h > 0 then
		off_x = off_x - (margin / w) * scale_x
		off_y = off_y - (margin / h) * scale_y
		scale_x = scale_x * (qw / w)
		scale_y = scale_y * (qh / h)
	end

	matrix:CopyToFloatPointer(vertex.pvw)
	local global_color = frag_constants.global_color
	out = vertex.batch_global_color
	out[0] = global_color[0]
	out[1] = global_color[1]
	out[2] = global_color[2]
	out[3] = global_color[3] * fragment_state.alpha_multiplier
	out = vertex.batch_uv_transform
	out[0] = off_x
	out[1] = off_y
	out[2] = scale_x
	out[3] = scale_y
	out = vertex.batch_shape_state
	out[0] = frag_constants.bevel_width
	out[1] = frag_constants.light_angle
	out[2] = frag_constants.flags
	out[3] = frag_constants.light_shininess
	local border_radius = frag_constants.border_radius
	out = vertex.batch_border_radius
	out[0] = border_radius[0]
	out[1] = border_radius[1]
	out[2] = border_radius[2]
	out[3] = border_radius[3]
	out = vertex.batch_rect_geometry
	out[0] = qw
	out[1] = qh
	out[2] = w
	out[3] = h
	out = vertex.batch_material_state
	out[0] = frag_constants.sdf_threshold
	out[1] = frag_constants.sdf_texel_range
	out[2] = texture and last_texture_index or -1
	vertex.batch_sdf_texture_index = sdf_texture and last_sdf_texture_index or -1
	local color_uv_offset = frag_constants.color_uv_offset
	local color_uv_scale = frag_constants.color_uv_scale
	out = vertex.batch_color_uv_transform
	out[0] = color_uv_offset[0]
	out[1] = color_uv_offset[1]
	out[2] = color_uv_scale[0]
	out[3] = color_uv_scale[1]
	vertex.batch_color_uv_rotation = frag_constants.color_uv_rotation
	vertex.batch_outline_width = frag_constants.outline_width
	out = vertex.batch_sdf_tuning
	out[0] = frag_constants.sdf_bias
	out[1] = frag_constants.sdf_gamma
	out[2] = frag_constants.sdf_softness
	out[3] = frag_constants.subpixel_strength
end

-- one buffer for all the instances of a flush, each frame in flight has its own
local function upload_instances()
	local count = instances.count - instances.first
	local slot = frame_runtime.next_rect_batch_instance_buffer_slot
	local frame_index = render.GetCurrentFrame() or 1
	local frame_buffers = render2d.rect_batch_instance_buffers[frame_index]

	if not frame_buffers then
		frame_buffers = {}
		render2d.rect_batch_instance_buffers[frame_index] = frame_buffers
	end

	local buffer = frame_buffers[slot]

	if not buffer or buffer:GetVertexCount() < count then
		buffer = VertexBuffer.New(
			math.max(64, 2 ^ math.ceil(math.log(count) / math.log(2))),
			render2d.rect_batch_instance_buffer_attributes,
			string.format("render2d rect batch instance frame=%d slot=%d", frame_index, slot)
		)
		frame_buffers[slot] = buffer
	end

	buffer:GetBuffer():CopyData(instances.buffer.data + instances.first * buffer.stride, count * buffer.stride)
	frame_runtime.next_rect_batch_instance_buffer_slot = slot + 1
	return buffer
end

function render2d.FlushBatches(reason)
	do
		if batch_state.is_flushing then return false end

		if batch_state.pending_draws == 0 then return false end

		batch_state.is_flushing = true
	end

	local saved_state = render2d.CaptureRectDrawState()
	local saved_batched_rect_draws_enabled = draw_options.batched_rect_draws_enabled
	local saved_shader_override = render2d.shader_override
	local batch_counters = (
			render.stats or
			render2d.enable_batch_recording
		)
		and
		render2d.GetLiveBatchCounters()
	draw_options.batched_rect_draws_enabled = false
	local instance_buffer
	local is_bound = false

	for _, segment in ipairs(batch_state.segments) do
		if batch_counters then
			batch_counters.max_segment_size = math.max(batch_counters.max_segment_size, segment.numbers.count)
		end

		if segment.kind == "instanced" then
			instance_buffer = instance_buffer or upload_instances()
			local scissor = segment.state.rect_state_snapshot.scissor
			local numbers = segment.numbers
			local count = numbers.count
			scissor[0], scissor[1] = numbers.scissor_x1, numbers.scissor_y1
			scissor[2], scissor[3] = numbers.scissor_x2 - numbers.scissor_x1, numbers.scissor_y2 - numbers.scissor_y1
			render2d.RestoreRectDrawState(segment.state)

			if segment.light then apply_segment_light(segment.light) end

			render2d.shader_override = render2d.rect_batch_pipeline
			sync_pipeline_state(true)

			if not is_bound then
				render2d.rect_mesh:BindInstanced(render.GetCommandBuffer(), {instance_buffer}, 0)
				is_bound = true
			end

			render2d.UploadConstants(1, 1, 1, 1)
			render2d.rect_mesh:DrawIndexed(render.GetCommandBuffer(), 6, count, 0, 0, numbers.first - instances.first)
			render2d.shader_override = saved_shader_override
			mesh_runtime.last_bound = nil

			if batch_counters then
				batch_counters.gpu_draw_calls = batch_counters.gpu_draw_calls + 1
				batch_counters.queued_draws = batch_counters.queued_draws + count
				batch_counters.instanced_segments = batch_counters.instanced_segments + 1
				batch_counters.instanced_draws = batch_counters.instanced_draws + count
			end
		else
			is_bound = false

			for _, entry in ipairs(segment.entries) do
				render2d.RestoreRectDrawState(entry.state)
				draw_rect_immediate(
					entry.x,
					entry.y,
					entry.w,
					entry.h,
					entry.a,
					entry.ox,
					entry.oy,
					entry.margin,
					entry.use_float
				)

				if batch_counters then
					batch_counters.replay_draws = batch_counters.replay_draws + 1
					batch_counters.gpu_draw_calls = batch_counters.gpu_draw_calls + 1
					batch_counters.queued_draws = batch_counters.queued_draws + 1
				end
			end
		end
	end

	render2d.RestoreRectDrawState(saved_state)
	render2d.shader_override = saved_shader_override
	draw_options.batched_rect_draws_enabled = saved_batched_rect_draws_enabled

	if batch_counters then
		batch_counters.flushes = batch_counters.flushes + 1
		batch_counters.queued_segments = batch_counters.queued_segments + #batch_state.segments
		render2d.last_batch_counters = copy_batch_counters(render2d.last_batch_counters, batch_counters)
	end

	forget_texture_indices()
	batch_state.is_flushing = false
	batch_state.pending_draws = 0
	table.clear(batch_state.segments)
	reset_rect_batch_matrix_pool_state()
	return true
end

pvars.StartGroup("Engine", "Text", {prefix = "text_"})
pvars.Setup2{
	key = "r_text_subpixel_strength",
	default = 1,
	type = "number",
	min = 0,
	max = 1,
	help = "how far subpixel text moves away from grayscale antialiasing, 0 is grayscale and 1 is the full per colour result",
}
pvars.Setup2{
	key = "r_text_subpixel",
	default = "off",
	enums = {"off", "rgb", "bgr", "vrgb", "vbgr", "rwbg", "bwrg"},
	help = "subpixel text layout of the display: rgb and bgr are horizontal stripes, vrgb and vbgr are the same on a display rotated to portrait, rwbg is LG WOLED TVs and monitors before 2025 (C1, C2, C3, G3), bwrg is LG WOLED from 2025 (G5)",
}
pvars.EndGroup()

function render2d.SupportsSubpixelText()
	return render.GetPhysicalDevice():GetFeatures().dualSrcBlend == 1
end

do
	function render2d.PushSubpixelText(has_msdf)
		local layout = pvars.Get("r_text_subpixel")

		if
			layout == "off" or
			not has_msdf or
			not render2d.pipeline_dual_source or
			render.target.config.offscreen or
			frag_constants.outline_width ~= 0 or
			frag_constants.sdf_softness > 0.75
		then
			return false
		end

		local blend = pipeline_settings.blend

		if
			blend and
			(
				blend.src_color_blend_factor ~= "src_alpha" or
				blend.dst_color_blend_factor ~= "one_minus_src_alpha"
			)
		then
			return false
		end

		render2d.PushBlendPreset("subpixel")
		render2d.PushSubpixelMode(layout)
		render2d.PushSubpixelStrength(pvars.Get("r_text_subpixel_strength"))
		return true
	end

	function render2d.PopSubpixelText()
		render2d.PopSubpixelStrength()
		render2d.PopSubpixelMode()
		render2d.PopBlendMode()
	end
end

function render2d.Initialize()
	if render2d.pipeline then return end

	render2d.pipeline_dual_source = render2d.SupportsSubpixelText()
	local config = {
		Name = "render2d",
		DontCreateFramebuffers = true,
		ConstantPlacement = {
			mode = "auto",
			fallback = "uniform_buffer",
		},
		RasterizationSamples = render.target:GetSamples(),
		ColorFormat = render.target:GetColorFormat(),
		DualSourceBlend = render2d.SupportsSubpixelText(),
		Vertex = {
			Constants = {
				{
					Name = "camera",
					Storage = "push",
					Block = vertex_push_constant_fields,
					Write = function(self, block)
						render2d.GetMatrix():CopyToFloatPointer(block.projection_view_world)
					end,
				},
			},
			Attributes = {
				{"pos", "vec3", "r32g32b32_sfloat"},
				{"uv", "vec2", "r32g32_sfloat"},
				{"sample_uv", "vec2", "r32g32_sfloat"},
				{"color", "vec4", "r32g32b32a32_sfloat"},
			},
			Shader = [[
				void main() {
					clip_position = mul(float4(in_pos, 1.0), camera.projection_view_world);
					out_uv = in_uv;
					out_sample_uv = in_sample_uv;
					out_color = in_color;
				}
			]],
		},
		Fragment = {
			Constants = {
				{
					Name = "draw",
					Storage = "auto",
					Prefer = "push",
					Priority = 100,
					Source = {
						get = get_render2d_fragment_constants_source,
						ctype = RectDrawState,
						field = "global_color",
					},
					Block = fragment_draw_constant_fields,
					Write = function(self, block)
						block.global_color[3] = block.global_color[3] * fragment_state.alpha_multiplier
						block.texture_index = texture_state.texture and
							self:GetTextureIndex(texture_state.texture) or
							-1
						block.sdf_texture_index = texture_state.sdf_texture and
							self:GetTextureIndex(texture_state.sdf_texture) or
							-1
						return block
					end,
				},
				{
					Name = "shape",
					Storage = "auto",
					Prefer = "push",
					Priority = 50,
					Source = {
						get = get_render2d_fragment_constants_source,
						ctype = RectDrawState,
						field = "border_radius",
					},
					Block = fragment_shape_constant_fields,
					Write = function(self, block)
						block.rect_size[0] = fragment_state.rect_size.w
						block.rect_size[1] = fragment_state.rect_size.h
						block.sdf_rect_size[0] = fragment_state.rect_size.lw
						block.sdf_rect_size[1] = fragment_state.rect_size.lh
						return block
					end,
				},
				{
					Name = "nine_patch",
					Storage = "auto",
					Prefer = "uniform_buffer",
					Priority = 0,
					Source = {
						get = get_render2d_fragment_constants_source,
						ctype = RectDrawState,
						field = "nine_patch_x_count",
					},
					Block = fragment_patch_constant_fields,
				},
			},
			Shader = render2d.BuildShaderFlags("draw.flags") .. "\n#define DUAL_SOURCE " .. (
					render2d.SupportsSubpixelText() and
					1 or
					0
				) .. "\n#define GAMMA_BLEND " .. (
					render.target:RequiresManualGamma() and
					1 or
					0
				) .. "\n" .. blur.GLSL .. [[
				// what is behind the shape, from a pyramid of half the size of the target
				float3 read_backdrop(float2 pixel, float sigma) {
					float2 size = float2(texture_size(TEXTURE(draw.texture_index), 0));
					return blur_sample_sigma(TEXTURE(draw.texture_index), pixel * 0.5 / size, sigma * 0.5, size).rgb;
				}

				// towards the middle of the shape in pixels, and how close to the border it is, 0 to 1
				static float3 backdrop_bend = float3(0.0);

				// what a thin coating lets through, about as bright as without it. the glass gets thinner at the border, so
				// the colors are closer together there
				float3 get_backdrop_coating() {
					if (shape.light_shininess <= 0.0) return float3(1.0);

					float2 p = (frag_position.xy - draw.light_position.xy * 0.45) / 900.0;
					float t = p.x + p.y * 0.8 + 0.09 * sin(6.2831853 * (p.x * 1.7 - p.y)) + backdrop_bend.z * backdrop_bend.z * 0.7;
					float violet = 0.5 - 0.5 * cos(6.2831853 * t);
					float3 color = lerp(float3(0.45, 1.10, 1.35), float3(1.25, 0.70, 1.60), violet);
					return lerp(float3(1.0), color, shape.light_shininess);
				}

				float4 sample_backdrop() {
					float2 pixel = frag_position.xy;

					if (backdrop_bend.z <= 0.0) return float4(read_backdrop(pixel, draw.backdrop_sigma) * get_backdrop_coating(), 1.0);

					// like the rounded border of thick glass: less blurred, and every color is bent a little differently
					float sigma = lerp(draw.backdrop_sigma, draw.backdrop_sigma * 0.25, backdrop_bend.z);
					// the border gathers light, so it is seen through a tint too
					float gather = 1.0 + 1.6 * backdrop_bend.z * backdrop_bend.z;
					return float4(gather * get_backdrop_coating(), 1.0) * float4(
						read_backdrop(pixel + backdrop_bend.xy * 0.8, sigma).r,
						read_backdrop(pixel + backdrop_bend.xy, sigma).g,
						read_backdrop(pixel + backdrop_bend.xy * 1.2, sigma).b,
						1.0
					);
				}

				float sd_rect(float2 coords) {

					float2 quad_size = shape.rect_size;
					float2 logical_size = shape.sdf_rect_size;
					float4 radius = shape.border_radius;

					float min_dim = min(logical_size.x, logical_size.y);
					if (FLAGS_CLAMP_BORDER_RADIUS != 0) {
						radius = clamp(radius, 0.0, min_dim * 0.5);
					}
					float2 p = (coords - 0.5) * quad_size;
					float2 b = logical_size * 0.5;

					float rad;
					if (p.x < 0.0 && p.y > 0.0) rad = radius.x;
					else if (p.x > 0.0 && p.y > 0.0) rad = radius.y;
					else if (p.x > 0.0 && p.y < 0.0) rad = radius.z;
					else rad = radius.w;

					float2 sharp_q = abs(p) - b;
					float sharp_rect = min(max(sharp_q.x, sharp_q.y), 0.0) + length(max(sharp_q, float2(0.0)));
					float half_dim = min_dim * 0.5;
					float full_dim = min_dim;

					if (rad < 0.0) {
						float concave = -rad;
						float2 corner_sign = float2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
						float2 edge_local = max(float2(0.0), b - p * corner_sign);
						float span = max(concave, 0.0001);
						float sag = concave * 0.5;
						float edge_t_x = clamp(edge_local.x / span, 0.0, 1.0);
						float edge_t_y = clamp(edge_local.y / span, 0.0, 1.0);
						float edge_curve_x = 2.0 * sag * edge_t_x * (1.0 - edge_t_x);
						float edge_curve_y = 2.0 * sag * edge_t_y * (1.0 - edge_t_y);
						float horizontal_notch = max(
							max(-edge_local.x, edge_local.x - span),
							edge_local.y - edge_curve_x
						);
						float vertical_notch = max(
							max(-edge_local.y, edge_local.y - span),
							edge_local.x - edge_curve_y
						);
						return max(sharp_rect, max(-horizontal_notch, -vertical_notch));
					}

					float inset = min(rad, half_dim);
					float2 q = abs(p) - b + inset;

					if (rad > full_dim && half_dim > 0.001) {
						float mirror_rad = max(0.0, full_dim * 2.0 - rad);
						float norm_rad = mirror_rad / max(half_dim, 0.0001);
						float exp_p = clamp(2.0 / max(norm_rad, 0.0001), 0.1, 200.0);
						float2 corner = clamp(b - abs(p), float2(0.0), float2(half_dim));
						float2 np = corner / max(half_dim, 0.0001);
						float lp = pow(pow(np.x, exp_p) + pow(np.y, exp_p), 1.0 / exp_p);
						float notch = (1.0 - lp) * half_dim-min(2, exp_p);
						return max(sharp_rect, notch);
					}

					if (q.x <= 0.0 || q.y <= 0.0) {
						return max(q.x, q.y) - inset;
					} else {
						if (inset < 0.001) return length(q);
						float norm_rad = rad / max(half_dim, 0.0001);
						float exp_p = clamp(2.0 / max(norm_rad, 0.0001), 0.1, 200.0);
						float2 np = q / inset;
						float lp = pow(pow(np.x, exp_p) + pow(np.y, exp_p), 1.0 / exp_p);
						return (lp - 1.0) * inset;
					}
				}

				float sd_circle(float2 p, float r) {
					return length(p) - r;
				}

				float sd_ellipse( in float2 p, in float2 r )
				{
					p = abs(p);
					p = max(p,(p-r).yx);
					float m = dot(r,r);
					float d = p.y-p.x;
					return p.x - (r.y*sqrt(m-d*d)-r.x*d)*r.x/m;
				}

				float sd_box( in float2 p, in float2 b )
				{
					float2 d = abs(p)-b;
					return length(max(d,0.0)) + min(max(d.x,d.y),0.0);
				}

				float sd_rounded_box(float2 p, float2 b, float4 r) {
					r.xy = (p.x > 0.0) ? r.xy : r.zw;
					r.x = (p.y > 0.0) ? r.x : r.y;
					float2 q = abs(p) - b + r.x;
					return min(max(q.x, q.y), 0.0) + length(max(q, float2(0.0))) - r.x;
				}

				float sd_chamfered_box(float2 p, float2 b, float4 r) {
					float2 ap = abs(p);
					float2 q = ap - b;
					float sx = step(0.0, p.x);
					float sy = step(0.0, p.y);
					float rad = lerp(lerp(r.w, r.y, sx), lerp(r.z, r.x, sx), sy);
					float e = q.x + q.y + rad;
					float h = clamp(0.5 * (q.y - q.x + rad), 0.0, rad);
					float seg = length(float2(q.x + h, q.y + rad - h)) * sign(e);
					float2 m = max(q, float2(0.0));
					float outd = length(m);
					float ind = min(max(q.x, q.y), 0.0);
					return max(ind + outd, min(max(e, 0.0), seg));
				}

				float sd_line( in float2 p, float2 a, float2 b )
				{
					float2 pa = p-a, ba = b-a;
					float s = (ba.x*ba.y>0.0)?1.0:-1.0;
					float h = clamp( (pa.y+s*pa.x)/(ba.y+s*ba.x), 0.0, 1.0 );
					float2 q = abs(pa-h*ba);
					return max(q.x,q.y);
				}

				float map_nine_patch(float x, float tw, float sw, float stretch[6], int count) 
				{
					if (count == 0 || tw <= 0.0 || sw <= 0.0) return x / sw;
					
					float fixed_total = sw;
					float stretch_total_src = 0.0;
					for (int i = 0; i < 3; i++) {
						if (i >= count) break;
						float s = stretch[i*2];
						float e = stretch[i*2+1];
						stretch_total_src += (e - s);
					}
					fixed_total -= stretch_total_src;
					
					float stretch_total_tgt = max(0.0, tw - fixed_total);
					float k = (stretch_total_src > 0.0) ? (stretch_total_tgt / stretch_total_src) : 0.0;
					
					float curr_src = 0.0;
					float curr_tgt = 0.0;
					
					for (int i = 0; i < 3; i++) {
						if (i >= count) break;
						float s = stretch[i*2];
						float e = stretch[i*2+1];
						
						float fixed_size = s - curr_src;
						if (x < curr_tgt + fixed_size) {
							return (curr_src + (x - curr_tgt)) / sw;
						}
						curr_src += fixed_size;
						curr_tgt += fixed_size;
						
						float stretch_size_src = e - s;
						float stretch_size_tgt = stretch_size_src * k;
						if (x < curr_tgt + stretch_size_tgt) {
							float ratio = (k > 0.0) ? ((x - curr_tgt) / k) : 0.0;
							return (curr_src + ratio) / sw;
						}
						curr_src += stretch_size_src;
						curr_tgt += stretch_size_tgt;
					}
					
					return (curr_src + (x - curr_tgt)) / sw;
				}

				float2 get_uv_color(float2 coords) {
					float2 uv = coords;

					if (draw.texture_index >= 0 && (nine_patch.nine_patch_x_count > 0 || nine_patch.nine_patch_y_count > 0)) {
						float2 tex_size = float2(texture_size(TEXTURE(draw.texture_index), 0));
						float2 p_logical = (coords - 0.5) * shape.rect_size + shape.sdf_rect_size * 0.5;

						if (nine_patch.nine_patch_x_count > 0) {
							uv.x = map_nine_patch(p_logical.x, shape.sdf_rect_size.x, tex_size.x, nine_patch.nine_patch_x_stretch, nine_patch.nine_patch_x_count);
						}

						if (nine_patch.nine_patch_y_count > 0) {
							uv.y = map_nine_patch(p_logical.y, shape.sdf_rect_size.y, tex_size.y, nine_patch.nine_patch_y_stretch, nine_patch.nine_patch_y_count);
						}
					}

					float2 color_uv = uv;
					float2 centered = color_uv - 0.5;
					float c = cos(draw.color_uv_rotation);
					float s = sin(draw.color_uv_rotation);
					float2x2 rot = float2x2(c, -s, s, c);
					color_uv = mul(centered, rot) + 0.5;
					color_uv = color_uv * draw.color_uv_scale + draw.color_uv_offset;

					return color_uv;
				}

				float2 get_uv_sdf(float2 coords) {
					float2 uv = coords;
					if (draw.sdf_texture_index != -1) {
						uv = FLAGS_SDF_SAMPLE_UV_MODE_DIRECT ? in_sample_uv : (in_sample_uv * draw.sdf_uv_scale + draw.sdf_uv_offset);
					}

					float bounds_left = min(draw.sdf_uv_bounds.x, draw.sdf_uv_bounds.z);
					float bounds_right = max(draw.sdf_uv_bounds.x, draw.sdf_uv_bounds.z);
					float bounds_top = min(draw.sdf_uv_bounds.y, draw.sdf_uv_bounds.w);
					float bounds_bottom = max(draw.sdf_uv_bounds.y, draw.sdf_uv_bounds.w);
					
					uv = clamp(uv, float2(bounds_left, bounds_top), float2(bounds_right, bounds_bottom));

					return uv;
				}

				float get_sdf_screen_scale() {
					if (shape.rect_size.x <= 0.0 || shape.rect_size.y <= 0.0) return 1.0;
					float2 fw = fwidth(in_uv) * shape.rect_size;
					return max(1.0 / max(fw.x, 1e-6), 1.0 / max(fw.y, 1e-6));
				}

				float get_sdf_texels_per_screen_pixel() {
					float2 tex_size = float2(texture_size(TEXTURE(draw.sdf_texture_index), 0));
					float2 rate = fwidth(in_sample_uv) * tex_size;
					if (!FLAGS_SDF_SAMPLE_UV_MODE_DIRECT) {
						rate *= abs(draw.sdf_uv_scale);
					}
					return max(rate.x, rate.y);
				}

				float edge(float x) {
					float softness = shape.sdf_softness;
					if (softness <= 0.0) return x >= 0.0 ? 1.0 : 0.0;
					return clamp(x / (2.0 * softness) + 0.5, 0.0, 1.0);
				}
					
				float compute_sdf_alpha(float d, float d_far) {
					float glow = clamp((shape.sdf_softness - 0.75) * 2.0, 0.0, 1.0);
					float alpha = edge(lerp(d, d_far, glow));

					float outline = shape.outline_width * get_sdf_screen_scale();

					if (outline != 0) 
						alpha = abs(alpha - edge(d_far + outline));

					return pow(max(alpha, 0.0), shape.sdf_gamma);
				}
				
				float median_of_three(float3 s) {
					return max(min(s.r, s.g), min(max(s.r, s.g), s.b));
				}

				float2 read_raw_sdf(float2 coords) {
					float2 d;
					if (FLAGS_MSDF != 0) {
						float4 texel = sample_texture(TEXTURE(draw.sdf_texture_index), coords);
						d = float2(median_of_three(texel.rgb), texel.a);
					} else {
						d = sample_texture(TEXTURE(draw.sdf_texture_index), coords).rr;
					}

					float bounds_left = min(draw.sdf_uv_bounds.x, draw.sdf_uv_bounds.z);
					float bounds_right = max(draw.sdf_uv_bounds.x, draw.sdf_uv_bounds.z);
					float bounds_top = min(draw.sdf_uv_bounds.y, draw.sdf_uv_bounds.w);
					float bounds_bottom = max(draw.sdf_uv_bounds.y, draw.sdf_uv_bounds.w);
					float x_fade = min(coords.x - bounds_left, bounds_right - coords.x)*5000;
					float y_fade = min(coords.y - bounds_top, bounds_bottom - coords.y)*5000;

					d *= clamp(x_fade*y_fade, 0, 1);
					return d;
				}
					
				float2 get_sdf_distances(float2 coords) {
					if (draw.sdf_texture_index != -1) {
						float range = shape.sdf_texel_range;
						float2 d = read_raw_sdf(coords);
						d *= range;
						d -= shape.sdf_threshold * range;
						d += shape.sdf_bias * range;
						d /= max(get_sdf_texels_per_screen_pixel(), 1e-6);
						return d;
					} else if (FLAGS_SHAPE != 0) {
						float2 p = (coords - 0.5) * shape.rect_size;
						float2 b = shape.sdf_rect_size * 0.5;
						float d;
						if (FLAGS_SHAPE_RECT) {
							d = sd_box(p, b);
						} else if (FLAGS_SHAPE_CIRCLE) {
							d = sd_circle(p, b.x);
						} else if (FLAGS_SHAPE_ROUNDED) {
							d = sd_rounded_box(p, b, shape.border_radius.yzxw);
						} else if (FLAGS_SHAPE_CHAMFERED) {
							d = sd_chamfered_box(p, b, shape.border_radius.yzxw);
						} else if (FLAGS_SHAPE_ELLIPSE) {
							d = sd_ellipse(p, b);
						}
						return float2((-d) * get_sdf_screen_scale());
					} else if (shape.sdf_rect_size.x > 0.0 && shape.sdf_rect_size.y > 0.0) {
						float d = sd_rect(coords);
						return float2((-d) * get_sdf_screen_scale());
					}
					return float2(1.0);
				}

				float get_sdf_distance(float2 coords) {
					return get_sdf_distances(coords).x;
				}

				float4 apply_swizzle(float4 tex) {
					if (FLAGS_SWIZZLE_RRR) return float4(tex.rrr, 1.0);
					if (FLAGS_SWIZZLE_GGG) return float4(tex.ggg, 1.0);
					if (FLAGS_SWIZZLE_BBB) return float4(tex.bbb, 1.0);
					if (FLAGS_SWIZZLE_AAA) return float4(tex.aaa, 1.0);
					if (FLAGS_SWIZZLE_RGB) return float4(tex.rgb, 1.0);
					return tex;
				}

				float3 srgb_to_linear(float3 c) {
					float3 low = c / 12.92;
					float3 high = pow(max((c + 0.055) / 1.055, float3(0.0)), float3(2.4));
					return lerp(low, high, step(float3(0.04045), c));
				}

				float3 linear_to_srgb(float3 c) {
					float3 low = c * 12.92;
					float3 high = 1.055 * pow(max(c, float3(0.0)), float3(1.0 / 2.4)) - 0.055;
					return lerp(low, high, step(float3(0.0031308), c));
				}

				float3 srgb_to_working(float3 c) {
					#if GAMMA_BLEND
					return c;
					#else
					return srgb_to_linear(c);
					#endif
				}

				float4 sample_fragment_color(float2 uv) {
					float4 color = in_color * draw.global_color;

					if (draw.texture_index >= 0) {
						float4 tex = FLAGS_BACKDROP != 0 ? sample_backdrop() : apply_swizzle(sample_texture(TEXTURE(draw.texture_index), uv));

						if (FLAGS_LINEAR_TEXTURE != 0) {
							#if GAMMA_BLEND
							tex.rgb = linear_to_srgb(tex.rgb);
							#else
							return float4(srgb_to_linear(color.rgb) * tex.rgb, color.a * tex.a);
							#endif
						}

						color *= tex;
					}

					color.rgb = srgb_to_working(color.rgb);

					return color;
				}
				
				void main()
				{
					float2 sdf_uv = get_uv_sdf(in_uv);
					float2 distances = get_sdf_distances(sdf_uv);
					float d = distances.x;

					// a backdrop has no bevel to light, its width and strength are how it bends
					if (FLAGS_BACKDROP != 0 && shape.bevel_width > 0.0) {
						float2 inward = float2(ddx(d), ddy(d));
						float near = clamp(1.0 - d / (shape.bevel_width * get_sdf_screen_scale()), 0.0, 1.0);
						backdrop_bend = float3(inward / max(length(inward), 1e-5) * near * near * shape.light_angle * get_sdf_screen_scale(), near);
					}

					out_color = sample_fragment_color(get_uv_color(in_uv));
					float base_alpha = out_color.a;
					float plain_alpha = compute_sdf_alpha(d, distances.y);
					float3 subpixel_alpha = float3(0.0);

					if (FLAGS_SUBPIXEL != 0 && draw.sdf_texture_index != -1) {
						float2 axis = float2(1.0, 0.0);
						float3 offsets = float3(-1.0 / 3.0, 0.0, 1.0 / 3.0);
						if (FLAGS_SUBPIXEL_BGR) offsets = offsets.bgr;
						if (FLAGS_SUBPIXEL_VRGB) axis = float2(0.0, 1.0);
						if (FLAGS_SUBPIXEL_VBGR) { axis = float2(0.0, 1.0); offsets = offsets.bgr; }
						if (FLAGS_SUBPIXEL_RWBG) offsets = float3(-0.375, 0.375, 0.125);
						if (FLAGS_SUBPIXEL_BWRG) offsets = float3(0.125, 0.375, -0.375);

						float2 gradient = float2(ddx(d), ddy(d));
						float gradient_length = length(gradient);
						float2 edge_normal = gradient_length > 1e-5 ? gradient / gradient_length : axis;
						float along = abs(dot(edge_normal, axis));
						float tap_width = max(shape.sdf_softness * 2.0 * (along / 3.0 + sqrt(max(1.0 - along * along, 0.0))), 1e-4);
						float2 uv_axis = ddx(sdf_uv) * axis.x + ddy(sdf_uv) * axis.y;

						for (int c = 0; c < 3; c++) {
							float sum = 0.0;

							for (int k = -2; k <= 2; k++) {
								float tap_d = get_sdf_distance(sdf_uv + uv_axis * (offsets[c] + float(k) / 3.0));
								sum += (3.0 - abs(float(k))) * clamp(tap_d / tap_width + 0.5, 0.0, 1.0);
							}

							subpixel_alpha[c] = sum / 9.0;
						}

						subpixel_alpha -= float3(dot(subpixel_alpha, float3(1.0 / 3.0)));
						subpixel_alpha = clamp(float3(plain_alpha) + subpixel_alpha * shape.subpixel_strength, 0.0, 1.0);
					}

					out_color.a *= plain_alpha;

					if (FLAGS_LIGHTING != 0) {
						if (shape.outline_width > 0)
							d = -d;

						float t = clamp(d / max(shape.bevel_width * get_sdf_screen_scale(), 1e-5), 0.0, 1.0);
						float tilt_t  =  lerp(smoothstep(1, 0.0, t), t, shape.bevel_height);

						float eps = 0.0005*2;
						float dx = get_sdf_distance(sdf_uv + float2(eps, 0.0)) - get_sdf_distance(sdf_uv - float2(eps, 0.0));
						float dy = get_sdf_distance(sdf_uv + float2(0.0, eps)) - get_sdf_distance(sdf_uv - float2(0.0, eps));
						float3 normal = normalize(float3(normalize(float2(dx, dy)) * tilt_t, 1.0));

						float3 light_color = srgb_to_working(draw.light_color);
						float3 lit_color = srgb_to_working(draw.ambient_color);

						float3 light_dir = normalize(float3(
							-cos(shape.light_angle),
							-sin(shape.light_angle),
							1.0
						));

						float diff = max(dot(normal, light_dir), 0.0);
						lit_color *= light_color * diff;

						float3 view_dir = float3(0.0, 0.0, 1.0);
						float3 reflect_dir = reflect(-light_dir, normal);
						float spec = pow(max(dot(view_dir, reflect_dir), 0.0), shape.light_shininess);
						lit_color += light_color * spec;

						out_color.rgb *= lit_color;
					}

					// light from a point over the ui, added to what is there so that dark surfaces catch it. the slope is
					// only at the edge, a pixel further in than the bevel has the light on its flat surface left
					if (FLAGS_POINT_LIGHT != 0) {
						float2 inward = float2(ddx(d), ddy(d));
						float2 to_light = draw.light_position.xy - frag_position.xy;
						float light_distance = length(to_light);
						float reach = clamp(1.0 - light_distance / max(draw.light_position.z, 1e-3), 0.0, 1.0);

						if (reach > 0.0) {
							float slope = 1.0 - smoothstep(0.0, max(shape.bevel_width * get_sdf_screen_scale(), 1e-3), max(d, 0.0));
							float facing = max(dot(inward, -to_light) / max(length(inward) * light_distance, 1e-3), 0.0);
							float amount = slope * (0.25 + 0.75 * facing) + 0.05;
							// for a point light this is its strength
							amount *= reach * reach * shape.light_angle;
							out_color.rgb += srgb_to_working(draw.light_color) * amount;
						}
					}

					#if DUAL_SOURCE
					out_color_dual = FLAGS_SUBPIXEL != 0 && draw.sdf_texture_index != -1 ? float4(subpixel_alpha * base_alpha, out_color.a) : float4(out_color.a);
					#endif

					if (out_color.a <= 0.0) discard;
				}
			]],
		},
		CullMode = "none",
		Blend = true,
		SrcColorBlendFactor = "src_alpha",
		DstColorBlendFactor = "one_minus_src_alpha",
		ColorBlendOp = "add",
		SrcAlphaBlendFactor = "one",
		DstAlphaBlendFactor = "zero",
		AlphaBlendOp = "add",
		ColorWriteMask = "rgba",
		DepthTest = false,
		DepthWrite = true,
		StencilTest = false,
		FrontStencilFailOp = "keep",
		FrontStencilPassOp = "keep",
		FrontStencilDepthFailOp = "keep",
		FrontStencilCompareOp = "always",
		BackStencilFailOp = "keep",
		BackStencilPassOp = "keep",
		BackStencilDepthFailOp = "keep",
		BackStencilCompareOp = "always",
	}
	render2d.pipeline = EasyPipelineGraphics.New(config)

	do
		local batch_instance_attributes = {
			{"pvw", "mat4"},
			-- the part of the quad that is inside of its clip rect, 0 0 1 1 is all of it
			{"batch_trim", "vec4", "r32g32b32a32_sfloat"},
		}
		local batch_vertex_outputs = {
			{"uv", "vec2"},
			{"sample_uv", "vec2"},
			{"color", "vec4"},
		}
		local batch_fragment_adapters = {}

		for _, field in ipairs(rect_batch_fragment_passthrough_fields) do
			batch_instance_attributes[#batch_instance_attributes + 1] = {field.name, field.type, field.format}
			batch_vertex_outputs[#batch_vertex_outputs + 1] = {field.name, field.type}

			for _, field_value in ipairs(field.fragment_values) do
				batch_fragment_adapters[#batch_fragment_adapters + 1] = field_value
			end
		end

		local batch_config = {}

		for key, value in pairs(config) do
			batch_config[key] = value
		end

		batch_config.Name = "render2d_rect_batch"
		batch_config.Vertex = {
			Bindings = {
				{
					binding = 0,
					input_rate = "vertex",
					attributes = config.Vertex.Attributes,
				},
				{
					binding = 1,
					input_rate = "instance",
					attributes = batch_instance_attributes,
				},
			},
			Outputs = batch_vertex_outputs,
			Passthrough = {
				position = "mul(float4(lerp(in_batch_trim.xy, in_batch_trim.zw, in_pos.xy), in_pos.z, 1.0), in_pvw)",
				values = {
					uv = "lerp(float2(in_batch_trim.x, 1.0 - in_batch_trim.y), float2(in_batch_trim.z, 1.0 - in_batch_trim.w), in_pos.xy)",
					sample_uv = "lerp(float2(in_batch_trim.x, 1.0 - in_batch_trim.y), float2(in_batch_trim.z, 1.0 - in_batch_trim.w), in_pos.xy)",
				},
			},
		}
		batch_config.Fragment = {
			Constants = config.Fragment.Constants,
			Adapters = batch_fragment_adapters,
			Shader = config.Fragment.Shader,
		}
		render2d.rect_batch_pipeline = EasyPipelineGraphics.New(batch_config)
	end

	do
		render2d.rect_batch_instance_buffer_attributes = {}

		for _, attribute in ipairs(render2d.rect_batch_pipeline.vertex_attributes) do
			if attribute.binding == 1 then
				render2d.rect_batch_instance_buffer_attributes[#render2d.rect_batch_instance_buffer_attributes + 1] = attribute
			end
		end
	end

	render2d.ResetState()
	render2d.rect_mesh = render2d.CreateMesh(
		{
			{
				pos = Vec3(0, 1, 0),
				uv = Vec2(0, 0),
				sample_uv = Vec2(0, 0),
				color = Color(1, 1, 1, 1),
			},
			{
				pos = Vec3(0, 0, 0),
				uv = Vec2(0, 1),
				sample_uv = Vec2(0, 1),
				color = Color(1, 1, 1, 1),
			},
			{
				pos = Vec3(1, 1, 0),
				uv = Vec2(1, 0),
				sample_uv = Vec2(1, 0),
				color = Color(1, 1, 1, 1),
			},
			{
				pos = Vec3(1, 0, 0),
				uv = Vec2(1, 1),
				sample_uv = Vec2(1, 1),
				color = Color(1, 1, 1, 1),
			},
		},
		{0, 1, 2, 2, 1, 3}
	)

	do
		local function get_last_batch_counters()
			return render2d.GetBatchCounters()
		end

		render_stats.RegisterGroup{
			id = "render2d_batch",
			label = "RENDER2D BATCH",
		}
		render_stats.RegisterField{
			id = "r2d_batch_queued",
			label = "R2D Q DRAWS",
			group = "render2d_batch",
			getter = function()
				return get_last_batch_counters().queued_draws
			end,
		}
		render_stats.RegisterField{
			id = "r2d_batch_segs",
			label = "R2D Q SEGS",
			group = "render2d_batch",
			getter = function()
				return get_last_batch_counters().queued_segments
			end,
		}
		render_stats.RegisterField{
			id = "r2d_batch_gpu",
			label = "R2D GPU CALLS",
			group = "render2d_batch",
			getter = function()
				return get_last_batch_counters().gpu_draw_calls
			end,
		}
		render_stats.RegisterField{
			id = "r2d_batch_inst",
			label = "R2D INST DRAWS",
			group = "render2d_batch",
			getter = function()
				return get_last_batch_counters().instanced_draws
			end,
		}
		render_stats.RegisterField{
			id = "r2d_batch_inst_segs",
			label = "R2D INST SEGS",
			group = "render2d_batch",
			getter = function()
				return get_last_batch_counters().instanced_segments
			end,
		}
		render_stats.RegisterField{
			id = "r2d_batch_replay",
			label = "R2D REPLAY",
			group = "render2d_batch",
			getter = function()
				return get_last_batch_counters().replay_draws
			end,
		}
		render_stats.RegisterField{
			id = "r2d_batch_maxseg",
			label = "R2D MAX SEG",
			group = "render2d_batch",
			getter = function()
				return get_last_batch_counters().max_segment_size
			end,
		}
		render_stats.RegisterField{
			id = "r2d_batch_flushes",
			label = "R2D FLUSHES",
			group = "render2d_batch",
			getter = function()
				return get_last_batch_counters().flushes
			end,
		}
		render_stats.RegisterField{
			id = "r2d_batch_pending",
			label = "R2D PENDING",
			group = "render2d_batch",
			getter = function()
				return render2d.GetBatchState().pending_draws
			end,
		}
	end

	pipeline_sync.dirty = true
	import("goluwa/render2d/render2d_extensions.lua")
	import("goluwa/render2d/backdrop.lua")
end

function render2d.ResetState()
	render2d.FlushBatches("reset_state")
	render2d.ClearPendingBatches()
	render2d.stencil_level = 0
	render2d.SetRectBatchMode("instanced")
	render2d.SetTexture()
	render2d.SetSDFTexture()
	render2d.SetColor(1, 1, 1, 1)
	render2d.SetAlphaMultiplier(1)
	render2d.SetSDFUV()
	render2d.SetColorUV()
	render2d.SetSwizzleMode("none")
	render2d.SetBorderRadius(0, 0, 0, 0)
	render2d.SetOutlineWidth(0)
	frag_constants.flags = 0
	render2d.SetClampBorderRadius(true)
	frag_constants.sdf_texel_range = 1
	frag_constants.sdf_threshold = 0.5
	frag_constants.sdf_bias = 0.0025
	frag_constants.sdf_gamma = 1
	frag_constants.subpixel_strength = 1
	frag_constants.sdf_softness = 0.45
	frag_constants.sdf_texture_index = -1
	frag_constants.sdf_uv_bounds[0] = 0
	frag_constants.sdf_uv_bounds[1] = 0
	frag_constants.sdf_uv_bounds[2] = 1
	frag_constants.sdf_uv_bounds[3] = 1
	render2d.ClearNinePatch()
	render2d.SetScreenSize(render.GetRenderImageSize():Unpack())
	render2d.SetScissor(0, 0, render2d.GetSize())
	render2d.SetBlendPreset("alpha")
	render2d.SetDepthMode(DEFAULT_DEPTH_MODE, false)
	render2d.SetStencilMode("none")
	render2d.SetBevelWidth(0.0)
	render2d.SetBevelHeight(0)
	render2d.SetLightAngle(0.785)
	render2d.SetLightShininess(32.0)
	render2d.SetLightColor(1.0, 1.0, 1.0)
	render2d.SetAmbientColor(0.3, 0.3, 0.3)
	render2d.SetLighting(false)
	render2d.SetPointLight(false)
	render2d.SetBackdropMode(false)
	render2d.SetBackdropSigma(0)
	render2d.SetLightPosition(0, 0, 0)
end

do
	local function mark_margin_dirty()
		draw_options.computed_margin_dirty = true
	end

	local function define_scalar_property(name, field, on_set)
		render2d["Set" .. name] = function(value)
			frag_constants[field] = value

			if on_set then on_set() end
		end
		render2d["Get" .. name] = function()
			return frag_constants[field]
		end
		utility.MakePushPopFunction(render2d, name, 1)
	end

	local function define_flag_property(name, flag_key, value_filter, on_set)
		local get, set = render2d.GetFlagAccess(flag_key)
		render2d["Set" .. name] = function(value)
			if value_filter then value = value_filter(value) end

			if value == nil then return end

			frag_constants.flags = set(frag_constants.flags, value)

			if on_set then on_set() end
		end
		render2d["Get" .. name] = function()
			return get(frag_constants.flags)
		end
		utility.MakePushPopFunction(render2d, name, 1)
	end

	local function define_color3_property(name, field)
		render2d["Set" .. name] = function(r, g, b)
			local c = frag_constants[field]
			c[0], c[1], c[2] = r, g, b
		end
		render2d["Get" .. name] = function()
			local c = frag_constants[field]
			return c[0], c[1], c[2]
		end
		utility.MakePushPopFunction(render2d, name, 3)
	end

	function render2d.SetColor(r, g, b, a)
		frag_constants.global_color[0] = r
		frag_constants.global_color[1] = g
		frag_constants.global_color[2] = b

		if a then frag_constants.global_color[3] = a end
	end

	function render2d.GetColor()
		return frag_constants.global_color[0],
		frag_constants.global_color[1],
		frag_constants.global_color[2],
		frag_constants.global_color[3]
	end

	utility.MakePushPopFunction(render2d, "Color", 4)

	do
		local flag_builder = utility.MakeFlags{
			{
				name = "SWIZZLE",
				enums = {
					"none",
					"rrr",
					"ggg",
					"bbb",
					"aaa",
					"rgb",
				},
			},
			{
				name = "SDF_SAMPLE_UV_MODE",
				enums = {
					"transformed",
					"direct",
				},
			},
			{name = "CLAMP_BORDER_RADIUS"},
			{name = "LINEAR_TEXTURE"},
			{name = "MSDF"},
			{
				name = "SUBPIXEL",
				enums = {
					"none",
					"rgb",
					"bgr",
					"vrgb",
					"vbgr",
					"rwbg",
					"bwrg",
				},
			},
			{name = "LIGHTING"},
			{name = "POINT_LIGHT"},
			{name = "BACKDROP"},
			{
				name = "SHAPE",
				label = "shape mode",
				enums = {
					"none",
					"rect",
					"circle",
					"rounded",
					"chamfered",
					"ellipse",
				},
			},
		}

		function render2d.SetFlagBits(key, val)
			frag_constants.flags = flag_builder:set(frag_constants.flags, key, val)
		end

		function render2d.GetFlagBits(key)
			return flag_builder:get(frag_constants.flags, key)
		end

		-- functions that read and change one of them, for what is done often
		function render2d.GetFlagAccess(key)
			return flag_builder:access(key)
		end

		function render2d.GetFlagMask(key)
			return flag_builder:mask(key)
		end

		function render2d.BuildShaderFlags(var_name)
			local lines = {}

			for _, def in ipairs(flag_builder.fields) do
				if def.shift == 0 then
					lines[#lines + 1] = "#define FLAGS_" .. def.name .. " (" .. var_name .. " & " .. def.mask .. ")"
				else
					lines[#lines + 1] = "#define FLAGS_" .. def.name .. " ((" .. var_name .. " & " .. def.shifted_mask .. ") >> " .. def.shift .. ")"
				end

				if def.map then
					local keys = {}

					for key in pairs(def.map) do
						keys[#keys + 1] = key
					end

					table.sort(keys)

					for _, key in ipairs(keys) do
						lines[#lines + 1] = "#define FLAGS_" .. def.name .. "_" .. key:upper() .. " (FLAGS_" .. def.name .. " == " .. def.map[key] .. ")"
					end
				end
			end

			return table.concat(lines, "\n")
		end
	end

	local bool_value_filter = function(value)
		return not not value
	end

	define_flag_property(
		"SwizzleMode",
		"SWIZZLE",
		function(value)
			return type(value) == "string" and value or nil
		end,
		mark_margin_dirty
	)

	define_flag_property("SDFSampleUVMode", "SDF_SAMPLE_UV_MODE", function(value)
		return value or "transformed"
	end)

	define_flag_property("Lighting", "LIGHTING", bool_value_filter)
	define_flag_property("PointLight", "POINT_LIGHT", bool_value_filter)
	define_flag_property("BackdropMode", "BACKDROP", bool_value_filter)

	define_flag_property("ShapeMode", "SHAPE", function(value)
		if type(value) == "string" then return value end

		error("SetShapeMode expects a shape mode name, got " .. type(value), 2)
	end)

	define_flag_property("ClampBorderRadius", "CLAMP_BORDER_RADIUS", bool_value_filter)
	define_flag_property("MSDF", "MSDF", bool_value_filter)

	define_flag_property("SubpixelMode", "SUBPIXEL", function(value)
		return value or "none"
	end)

	define_scalar_property("SDFSoftness", "sdf_softness", mark_margin_dirty)
	define_scalar_property("SDFTexelRange", "sdf_texel_range")
	define_scalar_property("SDFThreshold", "sdf_threshold")
	define_scalar_property("SDFBias", "sdf_bias")
	define_scalar_property("SDFGamma", "sdf_gamma")
	define_scalar_property("SubpixelStrength", "subpixel_strength")
	define_scalar_property("BevelWidth", "bevel_width")
	define_scalar_property("BevelHeight", "bevel_height")
	define_scalar_property("LightAngle", "light_angle")
	-- a shape is lit from an angle or by the point light, both values are in the same field
	define_scalar_property("LightStrength", "light_angle")
	define_scalar_property("LightShininess", "light_shininess")
	define_scalar_property("BackdropSigma", "backdrop_sigma", next_batch_rect_version)
	define_color3_property("LightColor", "light_color")
	define_color3_property("AmbientColor", "ambient_color")

	-- where the light of SetPointLight is, in the current 2d space. once for a whole target, not per shape
	function render2d.SetLightPosition(x, y, reach)
		local position = frag_constants.light_position
		position[0], position[1] = render2d.GetWorldMatrix():TransformVectorUnpacked(x, y, 0)
		position[2] = reach or 0
	end

	function render2d.SetOutlineWidth(width)
		frag_constants.outline_width = width or 0
		mark_margin_dirty()
	end

	function render2d.GetOutlineWidth()
		return frag_constants.outline_width
	end

	utility.MakePushPopFunction(render2d, "OutlineWidth", 1)

	function render2d.SetBorderRadius(tl, tr, br, bl)
		if type(tl) == "table" then
			tr = tl[2]
			br = tl[3]
			bl = tl[4]
			tl = tl[1]
		end

		frag_constants.border_radius[0] = tl or 0
		frag_constants.border_radius[1] = tr or tl or 0
		frag_constants.border_radius[2] = br or tl or 0
		frag_constants.border_radius[3] = bl or tl or 0
	end

	function render2d.GetBorderRadius()
		return frag_constants.border_radius[0],
		frag_constants.border_radius[1],
		frag_constants.border_radius[2],
		frag_constants.border_radius[3]
	end

	utility.MakePushPopFunction(render2d, "BorderRadius", 4)

	function render2d.ClearNinePatch()
		frag_constants.nine_patch_x_count = 0
		frag_constants.nine_patch_y_count = 0

		for i = 0, 5 do
			frag_constants.nine_patch_x_stretch[i] = 0
			frag_constants.nine_patch_y_stretch[i] = 0
		end

		next_batch_rect_version()
	end

	function render2d.SetNinePatchTable(tbl)
		render2d.ClearNinePatch()

		if tbl.x_stretch then
			local count = math.max(#tbl.x_stretch, #tbl.y_stretch)
			count = math.min(count, 3)

			for i = 1, count do
				local x = tbl.x_stretch[i] or {0, 0}
				local y = tbl.y_stretch[i] or {0, 0}
				render2d.SetNinePatch(x[1], x[2], y[1], y[2], i - 1)
			end
		elseif tbl.stretch or tbl[1] then
			local s = tbl.stretch or tbl
			render2d.SetNinePatch(s[1] or 0, s[2] or 0, s[3] or 0, s[4] or 0, 0)
		end
	end

	function render2d.SetNinePatch(x1, y1, x2, y2, index)
		if type(x1) == "table" then
			render2d.SetNinePatchTable(x1.nine_patch or x1)
			return
		end

		if not x1 or not y1 or not x2 or not y2 then
			render2d.ClearNinePatch()
			return
		end

		index = index or 0
		frag_constants.nine_patch_x_stretch[index * 2] = x1
		frag_constants.nine_patch_x_stretch[index * 2 + 1] = y1
		frag_constants.nine_patch_x_count = math.max(frag_constants.nine_patch_x_count, index + 1)
		frag_constants.nine_patch_y_stretch[index * 2] = x2
		frag_constants.nine_patch_y_stretch[index * 2 + 1] = y2
		frag_constants.nine_patch_y_count = math.max(frag_constants.nine_patch_y_count, index + 1)
		next_batch_rect_version()
	end

	function render2d.GetNinePatch()
		return frag_constants.nine_patch_x_stretch[0],
		frag_constants.nine_patch_x_stretch[1],
		frag_constants.nine_patch_y_stretch[0],
		frag_constants.nine_patch_y_stretch[1]
	end

	function render2d.SetAlphaMultiplier(a)
		fragment_state.alpha_multiplier = a
	end

	function render2d.GetAlphaMultiplier()
		return fragment_state.alpha_multiplier
	end

	utility.MakePushPopFunction(render2d, "AlphaMultiplier", 1)

	do
		local push = render2d.PushAlphaMultiplier

		-- nests, so what a faded panel draws faded itself is not brought back to full
		function render2d.PushAlphaMultiplier(a)
			push(a * fragment_state.alpha_multiplier)
		end
	end

	local _, set_linear_texture = render2d.GetFlagAccess("LINEAR_TEXTURE")

	function render2d.SetTexture(tex)
		texture_state.texture = tex

		if tex then
			frag_constants.flags = set_linear_texture(frag_constants.flags, tex:IsSRGB())
		end
	end

	function render2d.GetTexture()
		return texture_state.texture
	end

	utility.MakePushPopFunction(render2d, "Texture", 1)

	function render2d.SetSDFTexture(tex)
		texture_state.sdf_texture = tex
		draw_options.computed_margin_dirty = true
	end

	function render2d.GetSDFTexture()
		return texture_state.sdf_texture
	end

	utility.MakePushPopFunction(render2d, "SDFTexture", 1)
end

function render2d.SetBlendMode(mode_name, force, ...)
	local next_state

	if type(mode_name) == "table" then
		next_state = canonicalize_blend_mode_state(mode_name)
	else
		if select("#", ...) == 0 then
			error(
				"SetBlendMode expects a canonical blend state table or explicit blend factors; use SetBlendPreset for presets",
				2
			)
		end

		local dst_rgb, color_op, src_alpha, dst_alpha, alpha_op = force, ...
		next_state = canonicalize_blend_mode_state{
			blend = true,
			src_color_blend_factor = mode_name,
			dst_color_blend_factor = dst_rgb,
			color_blend_op = color_op,
			src_alpha_blend_factor = src_alpha or mode_name,
			dst_alpha_blend_factor = dst_alpha or dst_rgb,
			alpha_blend_op = alpha_op or color_op,
		}
	end

	pipeline_settings.blend = next_state
	render2d.MarkPipelineStateDirty()
end

function render2d.SetBlendPreset(mode_name)
	local next_state = get_blend_preset_state(mode_name)
	pipeline_settings.blend = next_state
	render2d.MarkPipelineStateDirty()
end

function render2d.GetBlendMode()
	return canonicalize_blend_mode_state(pipeline_settings.blend)
end

do
	local stack = {}
	local i = 1

	function render2d.PushBlendMode(...)
		stack[i] = render2d.GetBlendMode()
		render2d.SetBlendMode(...)
		i = i + 1
	end

	function render2d.PushBlendPreset(mode_name)
		stack[i] = render2d.GetBlendMode()
		render2d.SetBlendPreset(mode_name)
		i = i + 1
	end

	function render2d.PopBlendMode()
		i = i - 1

		if i < 1 then error("stack underflow", 2) end

		render2d.SetBlendMode(stack[i])
	end
end

function render2d.SetDepthMode(mode_name, write)
	mode_name = mode_name or DEFAULT_DEPTH_MODE
	write = not not write

	if mode_name ~= DEFAULT_DEPTH_MODE and not depth_mode_to_compare_op[mode_name] then
		error("Invalid depth mode: " .. tostring(mode_name))
	end

	pipeline_settings.depth.mode = mode_name
	pipeline_settings.depth.write = write
	frag_constants.depth_mode_id = depth_mode_ids[mode_name]
	frag_constants.depth_write = write and 1 or 0
	render2d.MarkPipelineStateDirty()
end

function render2d.GetDepthMode()
	local state = pipeline_settings.depth
	return state.mode, state.write
end

do
	render2d.stencil_level = 0
	render2d._stencil_mask_stack = {}

	function render2d.SetStencilMode(mode_name, ref)
		if ref == nil then ref = pipeline_settings.stencil.ref end

		if ref == 0 and mode_name == "greater" then mode_name = "test_inverse" end

		local mode = render2d.stencil_modes[mode_name]

		if not mode then error("Invalid stencil mode: " .. tostring(mode_name)) end

		pipeline_settings.stencil.mode = mode_name
		pipeline_settings.stencil.ref = ref
		frag_constants.stencil_mode_id = stencil_mode_ids[mode_name]
		frag_constants.stencil_ref = ref
		render2d.MarkPipelineStateDirty()
	end

	function render2d.GetStencilMode()
		local state = pipeline_settings.stencil
		return state.mode, state.ref
	end

	function render2d.GetStencilReference()
		return pipeline_settings.stencil.ref
	end

	function render2d.ClearStencil(val)
		if not render.GetCommandBuffer() then return end

		render2d.FlushBatches("clear_stencil")
		local old_mode, old_ref = render2d.GetStencilMode()
		local old_rect_batch_mode = render2d.GetRectBatchMode()
		local old_batched_rect_draws_enabled = draw_options.batched_rect_draws_enabled
		draw_options.batched_rect_draws_enabled = false
		render2d.SetRectBatchMode("immediate")
		render2d.stencil_level = 0
		render2d.SetStencilMode("write", val or 0)
		local sw, sh = render2d.GetSize()
		render2d.PushWorldMatrix(true)
		render2d.DrawRect(0, 0, sw, sh)
		render2d.PopMatrix()
		render2d.SetRectBatchMode(old_rect_batch_mode)
		draw_options.batched_rect_draws_enabled = old_batched_rect_draws_enabled
		render2d.SetStencilMode(old_mode, old_ref)
	end

	function render2d.PushStencilMask()
		local old_mode, old_ref = render2d.GetStencilMode()
		table.insert(render2d._stencil_mask_stack, {mode = old_mode, ref = old_ref})
		render2d.SetStencilMode("mask_write", render2d.stencil_level)
		render2d.stencil_level = render2d.stencil_level + 1
	end

	function render2d.BeginStencilTest()
		render2d.SetStencilMode("mask_test", render2d.stencil_level)
	end

	function render2d.PopStencilMask()
		render2d.stencil_level = render2d.stencil_level - 1
		local saved = table.remove(render2d._stencil_mask_stack)

		if saved then render2d.SetStencilMode(saved.mode, saved.ref) end
	end

	utility.MakePushPopFunction(render2d, "StencilMode", 1)
end

function render2d.SetBlendConstants(r, g, b, a)
	render2d.FlushBatches("set_blend_constants")
	render.GetCommandBuffer():SetBlendConstants(r, g, b, a)
end

apply_scissor_to_command_buffer = function(x, y, w, h)
	local cmd = render.GetCommandBuffer()

	if not cmd then return end

	if w == 0 or h == 0 then
		local screen_w, screen_h = render2d.GetSize()
		c = math.max(screen_w or 0, 0)
		u = math.max(screen_h or 0, 0)
		w = 1
		h = 1
	end

	cmd:SetScissor(x, y, w, h)
end

function render2d.SetScissor(x, y, w, h)
	x = x or 0
	y = y or 0
	w = w or 0
	h = h or 0

	if x < 0 then
		w = w + x
		x = 0
	end

	if y < 0 then
		h = h + y
		y = 0
	end

	w = math.max(w, 0)
	h = math.max(h, 0)
	local scissor = pipeline_settings.scissor
	scissor.x, scissor.y, scissor.w, scissor.h = x, y, w, h
	local constants_scissor = frag_constants.scissor
	constants_scissor[0], constants_scissor[1], constants_scissor[2], constants_scissor[3] = x, y, w, h
	update_clip()
	apply_scissor_to_command_buffer(x, y, w, h)
end

do
	local stack = {}
	local clip_stack = {}
	local clip_axis_alignment_epsilon = 0.001
	local clip_projection_matrix = Matrix44()
	local use_scissor_clip_rect_fast_path = jit.os ~= "OSX"

	local function clip_point_to_screen(clip_matrix, screen_w, screen_h, px, py)
		local clip_x, clip_y = clip_matrix:TransformVectorUnpacked(px, py, 0)
		return (clip_x * 0.5 + 0.5) * screen_w, (clip_y * 0.5 + 0.5) * screen_h
	end

	local function project_clip_rect_to_screen(world_matrix, x, y, w, h)
		local screen_w, screen_h = render2d.GetSize()
		world_matrix:GetMultiplied(render2d.GetProjectionViewMatrix(), clip_projection_matrix)
		local tl_x, tl_y = clip_point_to_screen(clip_projection_matrix, screen_w, screen_h, x, y)
		local tr_x, tr_y = clip_point_to_screen(clip_projection_matrix, screen_w, screen_h, x + w, y)
		local br_x, br_y = clip_point_to_screen(clip_projection_matrix, screen_w, screen_h, x + w, y + h)
		local bl_x, bl_y = clip_point_to_screen(clip_projection_matrix, screen_w, screen_h, x, y + h)
		local axis_aligned = math.abs(tl_y - tr_y) <= clip_axis_alignment_epsilon and
			math.abs(bl_y - br_y) <= clip_axis_alignment_epsilon and
			math.abs(tl_x - bl_x) <= clip_axis_alignment_epsilon and
			math.abs(tr_x - br_x) <= clip_axis_alignment_epsilon
		local min_x = math.min(tl_x, tr_x, br_x, bl_x)
		local max_x = math.max(tl_x, tr_x, br_x, bl_x)
		local min_y = math.min(tl_y, tr_y, br_y, bl_y)
		local max_y = math.max(tl_y, tr_y, br_y, bl_y)
		return axis_aligned,
		math.floor(min_x),
		math.floor(min_y),
		math.ceil(max_x) - math.floor(min_x),
		math.ceil(max_y) - math.floor(min_y)
	end

	local function draw_clip_mask(entry)
		local saved_state = render2d.CaptureRectDrawState()
		render2d.SetWorldMatrix(entry.world_matrix)
		render2d.SetTexture()
		render2d.SetColor(1, 1, 1, 1)
		render2d.SetAlphaMultiplier(1)
		render2d.SetColorUV()
		render2d.SetSDFSampleUVMode("transformed")
		render2d.SetSwizzleMode("none")
		render2d.SetBorderRadius(0, 0, 0, 0)
		render2d.SetOutlineWidth(0)
		render2d.ClearNinePatch()

		if entry.kind == "stencil_rect" then
			render2d.DrawRectf(entry.x, entry.y, entry.w, entry.h)
		elseif entry.kind == "stencil_rounded_rect" then
			render2d.PushBorderRadius(entry.tl, entry.tr, entry.br, entry.bl)
			render2d.DrawRectf(entry.x, entry.y, entry.w, entry.h)
			render2d.PopBorderRadius()
		elseif entry.kind == "stencil_shape" then
			entry.draw_callback()
		else
			render2d.RestoreRectDrawState(saved_state)
			error("unknown clip kind: " .. tostring(entry.kind), 2)
		end

		render2d.RestoreRectDrawState(saved_state)
	end

	local function push_stencil_clip(entry)
		render2d.PushStencilMask()
		draw_clip_mask(entry)
		render2d.BeginStencilTest()
		table.insert(clip_stack, entry)
	end

	function render2d.PushScissor(x, y, w, h)
		local current = stack[#stack]

		if current then
			local x2 = math.max(x, current.x)
			local y2 = math.max(y, current.y)
			local w2 = math.min(x + w, current.x + current.w) - x2
			local h2 = math.min(y + h, current.y + current.h) - y2
			x, y, w, h = x2, y2, math.max(0, w2), math.max(0, h2)
		end

		local data = {x = x, y = y, w = w, h = h}
		table.insert(stack, data)
		render2d.SetScissor(x, y, w, h)
	end

	function render2d.PopScissor()
		table.remove(stack)
		local current = stack[#stack]

		if current then
			render2d.SetScissor(current.x, current.y, current.w, current.h)
		else
			local sw, sh = render2d.GetSize()
			render2d.SetScissor(0, 0, sw or 0, sh or 0)
		end
	end

	function render2d.PushClipRect(x, y, w, h)
		local axis_aligned, scissor_x, scissor_y, scissor_w, scissor_h = project_clip_rect_to_screen(render2d.GetWorldMatrix(), x, y, w, h)

		if use_scissor_clip_rect_fast_path and axis_aligned then
			render2d.PushScissor(scissor_x, scissor_y, scissor_w, scissor_h)
			table.insert(clip_stack, {kind = "scissor"})
			return
		end

		push_stencil_clip{
			kind = "stencil_rect",
			world_matrix = render2d.GetWorldMatrix():Copy(),
			x = x,
			y = y,
			w = w,
			h = h,
		}
	end

	function render2d.PushClipRoundedRect(x, y, w, h, tl, tr, br, bl)
		if type(tl) == "table" then
			tr = tl[2]
			br = tl[3]
			bl = tl[4]
			tl = tl[1]
		end

		push_stencil_clip{
			kind = "stencil_rounded_rect",
			world_matrix = render2d.GetWorldMatrix():Copy(),
			x = x,
			y = y,
			w = w,
			h = h,
			tl = tl or 0,
			tr = tr or tl or 0,
			br = br or tl or 0,
			bl = bl or tl or 0,
		}
	end

	function render2d.PushClipShape(draw_callback)
		if type(draw_callback) ~= "function" then
			error("PushClipShape expects a draw callback", 2)
		end

		push_stencil_clip{
			kind = "stencil_shape",
			world_matrix = render2d.GetWorldMatrix():Copy(),
			draw_callback = draw_callback,
		}
	end

	function render2d.PopClip()
		local entry = table.remove(clip_stack)

		if not entry then error("Clip stack underflow", 2) end

		if entry.kind == "scissor" then
			render2d.PopScissor()
			return
		end

		render2d.SetStencilMode("mask_decrement", render2d.stencil_level)
		draw_clip_mask(entry)
		render2d.PopStencilMask()
	end
end

function render2d.UploadConstants(w, h, lw, lh)
	local rect_size = fragment_state.rect_size
	rect_size.w = w or 0
	rect_size.h = h or 0
	rect_size.lw = lw or w or 0
	rect_size.lh = lh or h or 0
	local pipeline = render2d.GetActivePipeline()

	if pipeline then pipeline:UploadConstants() end
end

do
	function render2d.CreateMesh(vertices, indices)
		return Mesh.New(
			render2d.pipeline:GetVertexAttributes(),
			vertices,
			indices,
			nil,
			nil,
			"render2d mesh"
		)
	end

	local function ensure_draw_command_immediate()
		local cmd = render.GetCommandBuffer()
		sync_pipeline_state()
		return cmd
	end

	bind_mesh_immediate = function(mesh)
		local cmd = ensure_draw_command_immediate()

		if not cmd then return false end

		if mesh_runtime.last_cmd ~= cmd or mesh_runtime.last_bound ~= mesh then
			mesh:Bind(cmd, 0)
			mesh_runtime.last_bound = mesh
			mesh_runtime.last_cmd = cmd
		end

		return true
	end

	function render2d.BindMesh(mesh)
		render2d.FlushBatches("bind_mesh")
		return bind_mesh_immediate(mesh)
	end
end

do
	function render2d.SetSDFUV(x, y, w, h)
		x = x or 0
		y = y or 0
		w = w or 1
		h = h or 1
		local offset = frag_constants.sdf_uv_offset
		local scale = frag_constants.sdf_uv_scale
		offset[0] = x
		offset[1] = y
		scale[0] = w - x
		scale[1] = h - y
		local s = fragment_state.sdf_uv
		s.x, s.y, s.w, s.h = x, y, w, h
	end

	function render2d.GetSDFUV()
		local s = fragment_state.sdf_uv
		return s.x, s.y, s.w, s.h
	end

	function render2d.GetSDFUVTransformed()
		return frag_constants.sdf_uv_offset[0],
		frag_constants.sdf_uv_offset[1],
		frag_constants.sdf_uv_scale[0],
		frag_constants.sdf_uv_scale[1]
	end

	utility.MakePushPopFunction(render2d, "SDFUV", 4)

	function render2d.SetColorUV(x, y, w, h, rot)
		x = x or 0
		y = y or 0
		w = w or 1
		h = h or 1
		rot = rot or 0
		local offset = frag_constants.color_uv_offset
		local scale = frag_constants.color_uv_scale
		offset[0] = x
		offset[1] = y
		scale[0] = w - x
		scale[1] = h - y
		frag_constants.color_uv_rotation = rot
		local s = fragment_state.color_uv
		s.x, s.y, s.w, s.h, s.r = x, y, w, h, rot
	end

	function render2d.GetColorUV()
		local s = fragment_state.color_uv
		return s.x, s.y, s.w, s.h, s.r
	end

	function render2d.GetColorUVTransformed()
		return frag_constants.color_uv_offset[0],
		frag_constants.color_uv_offset[1],
		frag_constants.color_uv_scale[0],
		frag_constants.color_uv_scale[1],
		frag_constants.color_uv_rotation
	end

	utility.MakePushPopFunction(render2d, "ColorUV", 5)
end

do
	local ShapeState = ffi.typeof([[
		struct {
			int32_t flags;
			float border_radius[4];
			float outline_width, sdf_softness;
			float color_uv_offset[2], color_uv_scale[2], color_uv_rotation;
			double x, y, w, h, r;
		}
	]])

	function render2d.CreateShapeState()
		return ShapeState()
	end

	-- the flags, border radius, outline, softness and color uv, for what changes many of them: one copy instead of a
	-- push and pop of each
	function render2d.SaveShapeState(out)
		out.flags = frag_constants.flags
		ffi.copy(out.border_radius, frag_constants.border_radius, 16)
		out.outline_width = frag_constants.outline_width
		out.sdf_softness = frag_constants.sdf_softness
		ffi.copy(out.color_uv_offset, frag_constants.color_uv_offset, 8)
		ffi.copy(out.color_uv_scale, frag_constants.color_uv_scale, 8)
		out.color_uv_rotation = frag_constants.color_uv_rotation
		local uv = fragment_state.color_uv
		out.x, out.y, out.w, out.h, out.r = uv.x, uv.y, uv.w, uv.h, uv.r
	end

	function render2d.RestoreShapeState(saved)
		frag_constants.flags = saved.flags
		ffi.copy(frag_constants.border_radius, saved.border_radius, 16)
		frag_constants.outline_width = saved.outline_width
		frag_constants.sdf_softness = saved.sdf_softness
		ffi.copy(frag_constants.color_uv_offset, saved.color_uv_offset, 8)
		ffi.copy(frag_constants.color_uv_scale, saved.color_uv_scale, 8)
		frag_constants.color_uv_rotation = saved.color_uv_rotation
		local uv = fragment_state.color_uv
		uv.x, uv.y, uv.w, uv.h, uv.r = saved.x, saved.y, saved.w, saved.h, saved.r
		draw_options.computed_margin_dirty = true
	end
end

do
	function render2d.SetScreenSize(w, h)
		camera_state.viewport.w = w
		camera_state.viewport.h = h
		camera_state.projection:Identity()
		camera_state.projection:Ortho(
			camera_state.viewport.x,
			camera_state.viewport.w,
			camera_state.viewport.y,
			camera_state.viewport.h,
			-16000,
			16000
		)
		camera_state.view:Identity()
		local x, y = camera_state.viewport.w / 2, camera_state.viewport.h / 2
		camera_state.view:Translate(x, y, 0)
		camera_state.view:Rotate(camera_state.view_angle, 0, 0, 1)
		camera_state.view:Translate(-x, -y, 0)
		camera_state.view:Translate(camera_state.view_pos.x, camera_state.view_pos.y, 0)
		camera_state.view:Translate(x, y, 0)
		camera_state.view:Scale(camera_state.view_zoom.x, camera_state.view_zoom.y, 1)
		camera_state.view:Translate(-x, -y, 0)
		camera_state.projection_view = camera_state.view * camera_state.projection
		update_clip()
	end

	function render2d.GetScreenSize()
		return camera_state.viewport.w, camera_state.viewport.h
	end

	utility.MakePushPopFunction(render2d, "ScreenSize", 2)

	function render2d.LoadIdentity()
		camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos]:Identity()
	end

	function render2d.GetMatrix()
		camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos]:GetMultiplied(camera_state.projection_view, camera_state.projection_view_world)
		return camera_state.projection_view_world
	end

	function render2d.GetProjectionViewMatrix()
		return camera_state.projection_view
	end

	function render2d.PushWorldMatrix(dont_multiply)
		camera_state.world_matrix_stack_pos = camera_state.world_matrix_stack_pos + 1
		local mat = camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos]

		if not mat then
			mat = Matrix44()
			camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos] = mat
		end

		if dont_multiply then
			mat:Identity()
		else
			Matrix44.CopyFrom(mat, camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos - 1])
		end
	end

	-- mat instead of what there is now
	function render2d.PushWorldMatrixTo(mat)
		local pos = camera_state.world_matrix_stack_pos + 1
		camera_state.world_matrix_stack_pos = pos
		local out = camera_state.world_matrix_stack[pos]

		if not out then
			out = Matrix44()
			camera_state.world_matrix_stack[pos] = out
		end

		Matrix44.CopyFrom(out, mat)
	end

	function render2d.PopWorldMatrix()
		if camera_state.world_matrix_stack_pos > 1 then
			camera_state.world_matrix_stack_pos = camera_state.world_matrix_stack_pos - 1
		else
			error("Matrix stack underflow")
		end
	end

	function render2d.SetWorldMatrix(mat)
		Matrix44.CopyFrom(camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos], mat)
	end

	function render2d.GetWorldMatrix()
		return camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos]
	end

	function render2d.GetSize()
		return camera_state.viewport.w, camera_state.viewport.h
	end

	do
		local ceil = math.ceil

		function render2d.Translate(x, y, z)
			camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos]:Translate(ceil(x), ceil(y or x), z or 0)
		end

		function render2d.Scale(w, h, z)
			camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos]:Scale(ceil(w), ceil(h or w), z or 1)
		end
	end

	function render2d.Translatef(x, y, z)
		camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos]:Translate(x, y or x, z or 0)
	end

	function render2d.Rotate(a)
		camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos]:Rotate(a, 0, 0, 1)
	end

	function render2d.Scalef(w, h, z)
		camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos]:Scale(w, h or w, z or 1)
	end

	function render2d.Shear(x, y)
		camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos]:Shear(x, y, 0)
	end

	function render2d.PushMatrix(x, y, w, h, a, dont_multiply)
		render2d.PushWorldMatrix(dont_multiply)

		if x and y then render2d.Translate(x, y) end

		if a and h then
			render2d.Translate(w / 2, h / 2)
			render2d.Rotate(a)
			render2d.Translate(-w / 2, -h / 2)
		end

		if w then render2d.Scale(w, h) end
	end

	function render2d.PushMatrixf(x, y, w, h, a, dont_multiply)
		render2d.PushWorldMatrix(dont_multiply)

		if x and y then render2d.Translatef(x, y) end

		if a and h then
			render2d.Translatef(w / 2, h / 2)
			render2d.Rotate(a)
			render2d.Translatef(-w / 2, -h / 2)
		end

		if w then render2d.Scalef(w, h) end
	end

	render2d.PopMatrix = render2d.PopWorldMatrix
	render2d.PopMatrixf = render2d.PopWorldMatrix
end

local function next_pooled_item(pool, slot_field, factory)
	local slot = batch_runtime[slot_field]
	batch_runtime[slot_field] = slot + 1
	local item = pool[slot]

	if not item then
		item = factory()
		pool[slot] = item
	end

	return item
end

local function new_table()
	return {}
end

function render2d.CaptureRectDrawState(world_matrix)
	local rect_state_snapshot = next_pooled_item(
		render2d.rect_batch_state_snapshots,
		"next_rect_draw_state_snapshot_slot",
		RectDrawState
	)
	ffi.copy(rect_state_snapshot, frag_constants, constants_size)
	local resolved_world_matrix = world_matrix or Matrix44()
	local blend_mode = pipeline_settings.blend

	if not blend_mode then
		blend_mode = get_blend_preset_state(DEFAULT_BLEND_MODE)
		pipeline_settings.blend = blend_mode
	end

	Matrix44.CopyFrom(resolved_world_matrix, render2d.GetWorldMatrix())
	local state = next_pooled_item(render2d.rect_batch_draw_states, "next_rect_draw_state_slot", new_table)
	state.rect_state_snapshot = rect_state_snapshot
	state.world_matrix = resolved_world_matrix
	state.texture = texture_state.texture
	state.sdf_texture = texture_state.sdf_texture
	state.blend_mode = blend_mode
	state.alpha_multiplier = fragment_state.alpha_multiplier
	return state
end

function render2d.RestoreRectDrawState(state)
	ffi.copy(frag_constants, state.rect_state_snapshot, constants_size)
	fragment_state.alpha_multiplier = state.alpha_multiplier
	texture_state.texture = state.texture
	texture_state.sdf_texture = state.sdf_texture
	local pipeline = render2d.GetActivePipeline()

	if pipeline then
		if state.texture then pipeline:GetTextureIndex(state.texture) end

		if state.sdf_texture then pipeline:GetTextureIndex(state.sdf_texture) end
	end

	local snapshot = state.rect_state_snapshot
	local scissor = pipeline_settings.scissor
	pipeline_settings.blend = state.blend_mode
	pipeline_settings.depth.mode = depth_mode_names[snapshot.depth_mode_id]
	pipeline_settings.depth.write = snapshot.depth_write == 1
	pipeline_settings.stencil.mode = stencil_mode_names[snapshot.stencil_mode_id]
	pipeline_settings.stencil.ref = snapshot.stencil_ref
	scissor.x, scissor.y, scissor.w, scissor.h = snapshot.scissor[0], snapshot.scissor[1], snapshot.scissor[2], snapshot.scissor[3]
	update_clip()
	render2d.MarkPipelineStateDirty()
	apply_scissor_to_command_buffer(snapshot.scissor[0], snapshot.scissor[1], snapshot.scissor[2], snapshot.scissor[3])
	Matrix44.CopyFrom(render2d.GetWorldMatrix(), state.world_matrix)
end

do
	function render2d.SetMargin(new_m)
		draw_options.margin_override = new_m
		draw_options.computed_margin_dirty = true
	end

	function render2d.GetMargin()
		if draw_options.margin_override then return draw_options.margin_override end

		if not draw_options.computed_margin_dirty then
			return draw_options.computed_margin
		end

		local content_m = math.abs(frag_constants.outline_width)

		if texture_state.sdf_texture ~= nil or render2d.GetFlagBits("SWIZZLE") == "rrr" then
			content_m = content_m + frag_constants.sdf_softness
		end

		if frag_constants.sdf_softness > 0 or content_m > 0 then
			content_m = math.max(content_m, frag_constants.sdf_softness)
		end

		local m = content_m

		if m > 0 then m = m + 1 end

		draw_options.computed_margin = math.ceil(m)
		draw_options.computed_margin_dirty = false
		return draw_options.computed_margin
	end

	-- not MakePushPopFunction, GetMargin is never nil and popping it would leave every later shape with that margin
	local margin_stack = {}
	local margin_depth = 0

	function render2d.PushMargin(margin)
		margin_depth = margin_depth + 1
		margin_stack[margin_depth] = draw_options.margin_override or false
		render2d.SetMargin(margin)
	end

	function render2d.PopMargin()
		if margin_depth < 1 then error("stack underflow", 2) end

		render2d.SetMargin(margin_stack[margin_depth] or nil)
		margin_depth = margin_depth - 1
	end
end

-- whether what is drawn now can be in the same draw call, apart from its light and scissor
local function is_same_segment_state(segment)
	local version = batch_runtime.rect_state_version

	if segment.numbers.version == version then return true end

	local snapshot = segment.state.rect_state_snapshot

	if
		segment.state.blend_mode.batch_key ~= pipeline_settings.blend.batch_key or
		snapshot.depth_mode_id ~= frag_constants.depth_mode_id or
		snapshot.depth_write ~= frag_constants.depth_write or
		snapshot.stencil_mode_id ~= frag_constants.stencil_mode_id or
		snapshot.stencil_ref ~= frag_constants.stencil_ref or
		snapshot.backdrop_sigma ~= frag_constants.backdrop_sigma or
		snapshot.nine_patch_x_count ~= frag_constants.nine_patch_x_count or
		snapshot.nine_patch_y_count ~= frag_constants.nine_patch_y_count
	then
		return false
	end

	if frag_constants.nine_patch_x_count > 0 or frag_constants.nine_patch_y_count > 0 then
		for i = 0, 5 do
			if
				snapshot.nine_patch_x_stretch[i] ~= frag_constants.nine_patch_x_stretch[i] or
				snapshot.nine_patch_y_stretch[i] ~= frag_constants.nine_patch_y_stretch[i]
			then
				return false
			end
		end
	end

	segment.numbers.version = version
	return true
end

local function transform_draw_matrix(matrix, use_float, x, y, w, h, a, ox, oy, margin)
	local ceil = math.ceil

	if x and y then
		if a then
			if use_float then
				matrix:Translate(x, y, 0)
			else
				matrix:Translate(ceil(x), ceil(y), 0)
			end
		elseif use_float then
			matrix:Translate(x - margin, y - margin, 0)
		else
			matrix:Translate(ceil(x - margin), ceil(y - margin), 0)
		end
	end

	if a then
		matrix:Rotate(a, 0, 0, 1)

		if use_float then
			matrix:Translate(-(ox or 0) - margin, -(oy or 0) - margin, 0)
		else
			matrix:Translate(ceil(-(ox or 0) - margin), ceil(-(oy or 0) - margin), 0)
		end
	elseif ox then
		if use_float then
			matrix:Translate(-ox, -oy, 0)
		else
			matrix:Translate(ceil(-ox), ceil(-oy), 0)
		end
	end

	if use_float then
		matrix:Scale(w + margin * 2, h + margin * 2, 1)
	else
		matrix:Scale(ceil(w + margin * 2), ceil(h + margin * 2), 1)
	end

	matrix:GetMultiplied(camera_state.projection_view, matrix)
end

local CLIP_TOLERANCE = 0.01
local LIGHT_FLAGS = bit.bor(render2d.GetFlagMask("LIGHTING"), render2d.GetFlagMask("POINT_LIGHT"))
local queued_matrix = Matrix44()

local function capture_state()
	return render2d.CaptureRectDrawState(
		next_pooled_item(render2d.rect_batch_world_matrices, "next_world_matrix_slot", Matrix44)
	)
end

local function new_instanced_segment()
	local numbers = SegmentNumbers()
	local scissor = pipeline_settings.scissor
	numbers.version = batch_runtime.rect_state_version
	numbers.first = instances.count
	numbers.scissor_x1 = scissor.x
	numbers.scissor_y1 = scissor.y
	numbers.scissor_x2 = scissor.x + scissor.w
	numbers.scissor_y2 = scissor.y + scissor.h
	numbers.x1, numbers.y1 = math.huge, math.huge
	numbers.x2, numbers.y2 = -math.huge, -math.huge
	local segment = {kind = "instanced", state = capture_state(), light = nil, numbers = numbers}
	batch_state.segments[#batch_state.segments + 1] = segment
	return segment
end

local function is_inside(ax1, ay1, ax2, ay2, bx1, by1, bx2, by2)
	return ax1 >= bx1 - CLIP_TOLERANCE and
		ay1 >= by1 - CLIP_TOLERANCE and
		ax2 <= bx2 + CLIP_TOLERANCE and
		ay2 <= by2 + CLIP_TOLERANCE
end

-- the draw call that something with these bounds in pixels goes in
local function get_segment(x1, y1, x2, y2, is_clipped)
	local segment = batch_state.segments[#batch_state.segments]
	local light = bit.band(frag_constants.flags, LIGHT_FLAGS) ~= 0

	if
		not segment or
		segment.kind ~= "instanced" or
		not is_same_segment_state(segment)
		or
		(
			light and
			segment.light and
			not is_same_light(segment.light, frag_constants)
		)
	then
		segment = new_instanced_segment()
	end

	local n = segment.numbers

	if n.is_clipped then
		local fits

		if is_clipped then
			fits = clip.left == n.limit_x1 and
				clip.top == n.limit_y1 and
				clip.right == n.limit_x2 and
				clip.bottom == n.limit_y2
		else
			fits = is_inside(x1, y1, x2, y2, n.limit_x1, n.limit_y1, n.limit_x2, n.limit_y2)
		end

		if not fits then
			segment = new_instanced_segment()
			n = segment.numbers
		end
	elseif
		is_clipped and
		not is_inside(n.x1, n.y1, n.x2, n.y2, clip.left, clip.top, clip.right, clip.bottom)
	then
		segment = new_instanced_segment()
		n = segment.numbers
	end

	if light and not segment.light then
		segment.light = capture_state().rect_state_snapshot
	end

	if not n.is_clipped then
		local min, max = math.min, math.max
		local scissor = pipeline_settings.scissor

		if is_clipped then
			n.is_clipped = true
			n.limit_x1, n.limit_y1, n.limit_x2, n.limit_y2 = clip.left, clip.top, clip.right, clip.bottom
			n.scissor_x1, n.scissor_y1 = scissor.x, scissor.y
			n.scissor_x2, n.scissor_y2 = scissor.x + scissor.w, scissor.y + scissor.h
		else
			n.scissor_x1 = min(n.scissor_x1, scissor.x)
			n.scissor_y1 = min(n.scissor_y1, scissor.y)
			n.scissor_x2 = max(n.scissor_x2, scissor.x + scissor.w)
			n.scissor_y2 = max(n.scissor_y2, scissor.y + scissor.h)
			n.x1, n.y1 = min(n.x1, x1), min(n.y1, y1)
			n.x2, n.y2 = max(n.x2, x2), max(n.y2, y2)
		end
	end

	return n
end

local function queue_rect_instance(use_float, x, y, w, h, a, ox, oy, margin)
	local min, max = math.min, math.max
	local matrix = queued_matrix
	Matrix44.CopyFrom(matrix, camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos])
	transform_draw_matrix(matrix, use_float, x, y, w, h, a, ox, oy, margin)
	local left, top, right, bottom = clip.left, clip.top, clip.right, clip.bottom
	local x1, y1, x2, y2 = -math.huge, -math.huge, math.huge, math.huge
	local is_clipped = true
	local trim_x1, trim_y1, trim_x2, trim_y2 = 0, 0, 1, 1

	if matrix.m03 == 0 and matrix.m13 == 0 and matrix.m33 == 1 then
		-- the pixels it covers
		local px, py = (matrix.m30 + 1) * clip.half_w, (matrix.m31 + 1) * clip.half_h
		local ax, ay = matrix.m00 * clip.half_w, matrix.m01 * clip.half_h
		local bx, by = matrix.m10 * clip.half_w, matrix.m11 * clip.half_h
		x1, y1 = px + min(ax, 0) + min(bx, 0), py + min(ay, 0) + min(by, 0)
		x2, y2 = px + max(ax, 0) + max(bx, 0), py + max(ay, 0) + max(by, 0)

		if x2 <= left or y2 <= top or x1 >= right or y1 >= bottom then return true end

		is_clipped = not is_inside(x1, y1, x2, y2, left, top, right, bottom)

		-- cut to the clip rect here, so that it does not need a scissor and draw call of its own. Only what is rotated does
		if is_clipped and ay == 0 and bx == 0 then
			local from, to = (left - px) / ax, (right - px) / ax
			trim_x1, trim_x2 = max(min(from, to), 0), min(max(from, to), 1)
			from, to = (top - py) / by, (bottom - py) / by
			trim_y1, trim_y2 = max(min(from, to), 0), min(max(from, to), 1)
			x1, y1, x2, y2 = max(x1, left), max(y1, top), min(x2, right), min(y2, bottom)
			is_clipped = false
		end
	end

	local segment = get_segment(x1, y1, x2, y2, is_clipped)
	reserve_instances(1)
	local vertex = instances.vertices + instances.count
	write_instance(vertex, matrix, w, h, w + margin * 2, h + margin * 2, margin)
	local trim = vertex.batch_trim
	trim[0], trim[1], trim[2], trim[3] = trim_x1, trim_y1, trim_x2, trim_y2
	instances.count = instances.count + 1
	segment.count = segment.count + 1
	batch_state.pending_draws = batch_state.pending_draws + 1
	return true
end

-- draws everything one by one at the flush, to compare with
local function queue_rect_replay(use_float, x, y, w, h, a, ox, oy, margin)
	local entry = next_pooled_item(render2d.rect_batch_entries, "next_entry_slot", new_table)
	entry.use_float = use_float
	entry.x = x
	entry.y = y
	entry.w = w
	entry.h = h
	entry.a = a
	entry.ox = ox
	entry.oy = oy
	entry.margin = margin
	entry.state = render2d.CaptureRectDrawState(
		next_pooled_item(render2d.rect_batch_world_matrices, "next_world_matrix_slot", Matrix44)
	)
	local segments = batch_state.segments
	local segment = segments[#segments]

	if not segment or segment.kind ~= "replay" then
		segment = {kind = "replay", entries = {}, numbers = SegmentNumbers()}
		segments[#segments + 1] = segment
	end

	segment.numbers.count = segment.numbers.count + 1
	segment.entries[segment.numbers.count] = entry
	batch_state.pending_draws = batch_state.pending_draws + 1
	return true
end

local function queue_rect_draw(use_float, x, y, w, h, a, ox, oy, max_m)
	local margin = render2d.GetMargin(w, h)

	if max_m then margin = math.min(margin, max_m) end

	if draw_options.rect_batch_mode == "instanced" then
		return queue_rect_instance(use_float, x, y, w, h, a, ox, oy, margin)
	end

	return queue_rect_replay(use_float, x, y, w, h, a, ox, oy, margin)
end

draw_rect_immediate = function(x, y, w, h, a, ox, oy, margin, use_float)
	local resolved_margin = margin or render2d.GetMargin(w, h)

	if not bind_mesh_immediate(render2d.rect_mesh) then return false end

	local old_off_x, old_off_y = frag_constants.sdf_uv_offset[0], frag_constants.sdf_uv_offset[1]
	local old_scale_x, old_scale_y = frag_constants.sdf_uv_scale[0], frag_constants.sdf_uv_scale[1]
	render2d.PushWorldMatrix()

	if x and y then
		if a then
			if use_float then
				render2d.Translatef(x, y)
			else
				render2d.Translate(x, y)
			end
		elseif use_float then
			render2d.Translatef(x - resolved_margin, y - resolved_margin)
		else
			render2d.Translate(x - resolved_margin, y - resolved_margin)
		end
	end

	if a then
		render2d.Rotate(a)

		if use_float then
			render2d.Translatef(-(ox or 0) - resolved_margin, -(oy or 0) - resolved_margin)
		else
			render2d.Translate(math.ceil(-(ox or 0) - resolved_margin), math.ceil(-(oy or 0) - resolved_margin))
		end
	elseif ox then
		if use_float then
			render2d.Translatef(-ox, -oy)
		else
			render2d.Translate(-ox, -oy)
		end
	end

	local qw, qh = w + resolved_margin * 2, h + resolved_margin * 2

	if w and h then
		if use_float then
			render2d.Scalef(qw, qh)
		else
			render2d.Scale(qw, qh)
		end
	end

	if resolved_margin > 0 and w > 0 and h > 0 then
		frag_constants.sdf_uv_scale[0] = old_scale_x * (qw / w)
		frag_constants.sdf_uv_scale[1] = old_scale_y * (qh / h)
		frag_constants.sdf_uv_offset[0] = old_off_x - (resolved_margin / w) * old_scale_x
		frag_constants.sdf_uv_offset[1] = old_off_y - (resolved_margin / h) * old_scale_y
	end

	frag_constants.sdf_uv_bounds[0] = old_off_x
	frag_constants.sdf_uv_bounds[1] = old_off_y
	frag_constants.sdf_uv_bounds[2] = old_off_x + old_scale_x
	frag_constants.sdf_uv_bounds[3] = old_off_y + old_scale_y
	render2d.UploadConstants(qw, qh, w, h)
	render2d.rect_mesh:DrawIndexed(render.GetCommandBuffer(), 6)
	frag_constants.sdf_uv_offset[0], frag_constants.sdf_uv_offset[1] = old_off_x, old_off_y
	frag_constants.sdf_uv_scale[0], frag_constants.sdf_uv_scale[1] = old_scale_x, old_scale_y
	render2d.PopMatrix()
	return true
end

local function draw_rect(use_float, x, y, w, h, a, ox, oy, max_m)
	if
		draw_options.batched_rect_draws_enabled and
		not batch_state.is_flushing and
		render.GetCommandBuffer() ~= nil and
		render2d.GetRectBatchMode() ~= "immediate" and
		not render2d.shader_override
	then
		return queue_rect_draw(use_float, x, y, w, h, a, ox, oy, max_m)
	end

	return draw_rect_immediate(x, y, w, h, a, ox, oy, nil, use_float)
end

-- many quads that only differ in where they are and what part of the sdf texture they show, like the glyphs of a line
local RectRun = ffi.typeof("struct { double x, y, w, h, u, v, u_size, v_size; }[?]")

function render2d.CreateRectRun(count)
	return RectRun(count)
end

-- snap: to whole pixels
function render2d.DrawRectRun(run, count, x, y, snap)
	local world = camera_state.world_matrix_stack[camera_state.world_matrix_stack_pos]
	local matrix = world:GetMultiplied(camera_state.projection_view, queued_matrix)

	if
		not draw_options.batched_rect_draws_enabled or
		batch_state.is_flushing or
		render.GetCommandBuffer() == nil or
		draw_options.rect_batch_mode ~= "instanced" or
		render2d.shader_override or
		matrix.m01 ~= 0 or
		matrix.m10 ~= 0 or
		matrix.m03 ~= 0 or
		matrix.m13 ~= 0 or
		matrix.m33 ~= 1
	then
		for i = 0, count - 1 do
			local quad = run[i]
			local qx, qy = x + quad.x, y + quad.y

			if snap then qx, qy = math.floor(qx + 0.5), math.floor(qy + 0.5) end

			render2d.SetSDFUV(quad.u, quad.v, quad.u + quad.u_size, quad.v + quad.v_size)
			render2d.DrawRectf(qx, qy, quad.w, quad.h)
		end

		return
	end

	if count == 0 then return end

	local min, max, floor = math.min, math.max, math.floor
	local margin = render2d.GetMargin()
	local left, top, right, bottom = clip.left, clip.top, clip.right, clip.bottom
	local scale_x, scale_y = matrix.m00, matrix.m11
	local pixel_x, pixel_y = scale_x * clip.half_w, scale_y * clip.half_h
	local origin_x, origin_y = (matrix.m30 + 1) * clip.half_w, (matrix.m31 + 1) * clip.half_h
	reserve_instances(count)
	local first = instances.vertices + instances.count
	local size = instances.stride
	-- what is the same for all of them
	write_instance(first, matrix, 1, 1, 1, 1, 0)
	local drawn = 0
	local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge

	for i = 0, count - 1 do
		local quad = run[i]
		local w, h = quad.w, quad.h
		local qx, qy = x + quad.x, y + quad.y

		if snap then qx, qy = floor(qx + 0.5), floor(qy + 0.5) end

		qx, qy = qx - margin, qy - margin
		local qw, qh = w + margin * 2, h + margin * 2
		local px, py = origin_x + qx * pixel_x, origin_y + qy * pixel_y
		local pw, ph = qw * pixel_x, qh * pixel_y
		local from_x, to_x = (left - px) / pw, (right - px) / pw
		local from_y, to_y = (top - py) / ph, (bottom - py) / ph
		local trim_x1, trim_x2 = max(min(from_x, to_x), 0), min(max(from_x, to_x), 1)
		local trim_y1, trim_y2 = max(min(from_y, to_y), 0), min(max(from_y, to_y), 1)

		if trim_x1 < trim_x2 and trim_y1 < trim_y2 then
			local vertex = first + drawn

			if drawn > 0 then ffi.copy(vertex, first, size) end

			drawn = drawn + 1
			local pvw = ffi.cast(float_pointer, vertex.pvw)
			pvw[0] = scale_x * qw
			pvw[5] = scale_y * qh
			pvw[12] = matrix.m30 + qx * scale_x
			pvw[13] = matrix.m31 + qy * scale_y
			local u, v, u_size, v_size = quad.u, quad.v, quad.u_size, quad.v_size
			local out = vertex.batch_sdf_uv_bounds
			out[0], out[1], out[2], out[3] = u, v, u + u_size, v + v_size
			out = vertex.batch_uv_transform
			out[0], out[1] = u - margin / w * u_size, v - margin / h * v_size
			out[2], out[3] = u_size * (qw / w), v_size * (qh / h)
			out = vertex.batch_rect_geometry
			out[0], out[1], out[2], out[3] = qw, qh, w, h
			out = vertex.batch_trim
			out[0], out[1], out[2], out[3] = trim_x1, trim_y1, trim_x2, trim_y2
			x1 = min(x1, px, px + pw)
			y1 = min(y1, py, py + ph)
			x2 = max(x2, px, px + pw)
			y2 = max(y2, py, py + ph)
		end
	end

	if drawn == 0 then return end

	local segment = get_segment(max(x1, left), max(y1, top), min(x2, right), min(y2, bottom), false)
	instances.count = instances.count + drawn
	segment.count = segment.count + drawn
	batch_state.pending_draws = batch_state.pending_draws + drawn
end

function render2d.DrawRect(x, y, w, h, a, ox, oy, max_m)
	return draw_rect(false, x, y, w, h, a, ox, oy, max_m)
end

function render2d.DrawRectf(x, y, w, h, a, ox, oy, max_m)
	return draw_rect(true, x, y, w, h, a, ox, oy, max_m)
end

function render2d.BindPipeline(force)
	sync_pipeline_state(force)
	mesh_runtime.last_bound = nil
end

function render2d.GetActivePipeline()
	return render2d.shader_override or render2d.pipeline
end

render.RegisterFlushCallback("render2d", function(reason)
	if reason == "begin_frame" then
		reset_rect_batch_instance_frame_state()
		render2d.batch_counters = reset_batch_counters(render2d.batch_counters)
	end

	if reason == "pop_command_buffer" and not render.GetCommandBuffer() then
		return false
	end

	local cmd = render.GetCommandBuffer()

	if cmd and not cmd.is_rendering then return false end

	return render2d.FlushBatches(reason)
end)

local hud_hiders = {}

function render2d.SetHudHidden(reason, hidden)
	hud_hiders[reason] = hidden or nil
end

function render2d.IsHudHidden()
	return next(hud_hiders) ~= nil
end

event.AddListener("PostDraw", "render2d", function(dt)
	if not render2d.pipeline then return end

	local cmd = render.GetCommandBuffer()
	gpu_timing.BeginScope(cmd, "render2d")
	render2d.BindPipeline()
	render2d.BeginBackdrops(cmd, render.target)
	event.Call("PreDraw2D", dt)
	-- what is drawn in 2D about the 3D world (debug shapes and labels, the handles of the editor's gizmo): over
	-- the scene and under the hud and every window
	event.Call("DrawDebug2D", dt)

	if not next(hud_hiders) then event.Call("DrawHUD", dt) end

	event.Call("Draw2D", dt)
	render2d.FlushBatches("PostDraw")
	gpu_timing.EndScope(cmd, "render2d")
end)

event.AddListener("WindowFramebufferResized", "render2d", function(wnd, size)
	if render.target:IsValid() and render.target.config.offscreen then return end

	render2d.SetScreenSize(size.x, size.y)
	render2d.SetScissor(0, 0, size.x, size.y)
end)

if HOTRELOAD then
	HOTRELOAD = nil
	render2d.pipeline = nil
	render2d.Initialize()
end

function render2d.CreateFramebuffer(width, height, config)
	config = config or {}
	config.width = width
	config.height = height
	config.format = render.target:GetColorFormat()
	config.clear_color = config.clear_color or {0, 0, 0, 0}
	config.wrap_s = config.wrap_s or "clamp_to_edge"
	config.wrap_t = config.wrap_t or "clamp_to_edge"
	config.name = config.name or "render2d framebuffer"
	local fb = render.CreateFrameBuffer(nil, config)
	fb.color_texture.gamma_encoded = true
	return fb
end

do
	local saved_constants = RectDrawState()

	-- backdrop: shapes can show what is drawn behind them blurred, for a target that is opaque
	function render2d.DrawToFramebuffer(cmd, fb, draw, backdrop)
		local width, height = fb.width, fb.height
		local state = render2d.state.render
		local scissor = state.pipeline.scissor
		local saved_batch = render2d.SaveBatchState()
		ffi.copy(saved_constants, state.fragment.constants, constants_size)
		local alpha_multiplier = state.fragment.alpha_multiplier
		local texture, sdf_texture = state.textures.texture, state.textures.sdf_texture
		local blend_mode = render2d.GetBlendMode()
		local depth_mode, depth_write = state.pipeline.depth.mode, state.pipeline.depth.write
		local stencil_mode, stencil_ref = state.pipeline.stencil.mode, state.pipeline.stencil.ref
		local stencil_level = render2d.stencil_level
		local batch_mode = render2d.GetRectBatchMode()
		local x, y, w, h = scissor.x, scissor.y, scissor.w, scissor.h
		render2d.ClearPending()
		render.PushCommandBuffer(cmd)
		fb:Begin(cmd)
		render2d.ResetState()
		render2d.SetColor(1, 1, 1, 1)
		render2d.SetBlendPreset("alpha")
		render2d.PushSwizzleMode(render2d.GetSwizzleMode())
		render2d.PushScreenSize(width, height)
		render2d.SetScissor(0, 0, width, height)
		render2d.BindPipeline()
		render2d.SetSwizzleMode("none")
		render2d.PushMatrix()
		render2d.LoadIdentity()
		local saved_backdrop = render2d.BeginBackdrops(cmd, backdrop and fb or nil)
		draw()
		render2d.FlushBatches("draw_to_texture")
		render2d.EndBackdrops(saved_backdrop)
		render2d.PopMatrix()
		render2d.PopSwizzleMode()
		render2d.RestoreBatchState(saved_batch)
		fb:End(cmd)
		render.PopCommandBuffer()
		render2d.PopScreenSize()
		ffi.copy(state.fragment.constants, saved_constants, constants_size)
		state.fragment.alpha_multiplier = alpha_multiplier
		state.textures.texture, state.textures.sdf_texture = texture, sdf_texture
		render2d.SetBlendMode(blend_mode, true)
		state.pipeline.depth.mode, state.pipeline.depth.write = depth_mode, depth_write
		state.pipeline.stencil.mode, state.pipeline.stencil.ref = stencil_mode, stencil_ref
		render2d.stencil_level = stencil_level
		render2d.SetRectBatchMode(batch_mode)
		scissor.x, scissor.y, scissor.w, scissor.h = x, y, w, h
		update_clip()
		state.options.computed_margin_dirty = true
		render2d.MarkPipelineStateDirty()
		mesh_runtime.last_bound = nil
	end
end

function render2d.DrawToTexture(width, height, draw)
	local fb = render2d.CreateFramebuffer(width, height, {name = "render2d draw to texture"})
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	local slot = frame_runtime.next_rect_batch_instance_buffer_slot
	cmd:Begin()
	render2d.DrawToFramebuffer(cmd, fb, draw, true)
	cmd:End()
	render.SubmitAndWait(cmd)
	cmd:Remove()
	frame_runtime.next_rect_batch_instance_buffer_slot = slot
	return fb.color_texture
end

return render2d
