local event = import("goluwa/event.lua")
local scene_loading = import("goluwa/render3d/core/scene_loading.lua")
local pvars = import("goluwa/cli/pvars.lua")
local objects = import("goluwa/objects/objects.lua")
local Visual = objects.CreateTemplate("visual")
import.loaded["goluwa/entities/components/visual.lua"] = Visual
Visual.Is3D = true
local BVH = import("goluwa/physics/bvh.lua")
local AABB = import("goluwa/structs/aabb.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Color = import("goluwa/structs/color.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gpu_culling = import("goluwa/render3d/gbuffer/gpu_culling.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local scene_bridge = import("goluwa/render3d/scene/bridge.lua")
local scene_draw = import("goluwa/render3d/scene/draw.lua")
local lod = import("goluwa/render3d/model/lod.lua")
local billboard = import("goluwa/render3d/vfx/billboard.lua")
local planar_card = import("goluwa/render3d/vfx/planar_card.lua")
local gbuffer_instancing = import("goluwa/render3d/gbuffer/instancing.lua")
local terrain_shadow = import("goluwa/render3d/shadows/terrain_shadow.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
local Entity = import("goluwa/entities/entity.lua")
local system = import("goluwa/system.lua")
local spatial = import("goluwa/entities/spatial.lua")
local vfs = import("goluwa/vfs.lua")
local ffi = require("ffi")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local memcmp = import("goluwa/bindings/memory.lua").memcmp
local visual = {}
visual.scene_dirty_components = {}
visual.material_users_version = 0

local function registry_insert(registry, index_field, component)
	if component[index_field] then return end

	registry[#registry + 1] = component
	component[index_field] = #registry
end

local function registry_remove(registry, index_field, component)
	local index = component[index_field]

	if not index then return end

	local last_index = #registry
	local last_component = registry[last_index]
	registry[index] = last_component
	registry[last_index] = nil
	component[index_field] = nil

	if last_component and last_component ~= component then
		last_component[index_field] = index
	end
end

local function refresh_shadow_registry(component)
	if component.CastShadows then
		registry_insert(visual.shadow_casters, "shadow_registry_index", component)
	else
		registry_remove(visual.shadow_casters, "shadow_registry_index", component)
	end
end

local function refresh_forward_overlay_registry(component)
	if
		not component.scene_removed and
		(
			component.HasIgnoreZRenderEntries or
			component.OverlayMaterial
		)
	then
		registry_insert(visual.forward_overlay_components, "forward_overlay_registry_index", component)
	else
		registry_remove(visual.forward_overlay_components, "forward_overlay_registry_index", component)
	end
end

local function refresh_translucent_registry(component)
	if component.HasTranslucentRenderEntries then
		registry_insert(visual.translucent_components, "translucent_registry_index", component)
	else
		registry_remove(visual.translucent_components, "translucent_registry_index", component)
	end
end

local function refresh_occlusion_registries(component)
	component.using_conditional_rendering = component.UseOcclusionCulling and
		visual.IsOcclusionCullingEnabled and
		visual.IsOcclusionCullingEnabled() or
		false
end

local function refresh_visual_registries(component)
	refresh_shadow_registry(component)
	refresh_forward_overlay_registry(component)
	refresh_occlusion_registries(component)
end

local get_cull_camera_position

local function create_empty_aabb()
	return AABB(math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge)
end

local function material_ignores_z(material)
	return material and material.GetIgnoreZ and material:GetIgnoreZ() or false
end

local function material_is_translucent(material)
	return material:IsTransparent() and not material_ignores_z(material)
end

local function material_draws_in_gbuffer(material)
	return not material_ignores_z(material) and
		(
			not material_is_translucent(material) or
			not render3d.pipelines.translucent_surface
		)
end

visual.MaterialDrawsInGBuffer = material_draws_in_gbuffer

function visual.MaterialDrawsTranslucent(material)
	return material_is_translucent(material) and
		render3d.pipelines.translucent_surface ~= nil
end

local function invalidate_scene_acceleration()
	visual.scene_full_rebuild = true
	visual.shadow_visible_list_version = (visual.shadow_visible_list_version or 0) + 1
end

local function mark_scene_component_dirty(component, structure)
	local dirty = visual.scene_dirty_components
	dirty[component] = structure or dirty[component] or false
	visual.shadow_visible_list_version = (visual.shadow_visible_list_version or 0) + 1
end

local function next_shadow_change_version()
	visual.shadow_change_version_counter = (visual.shadow_change_version_counter or 0) + 1
	return visual.shadow_change_version_counter
end

visual.shadow_changed_components = setmetatable({}, {__mode = "k"})

local function mark_shadow_change(component)
	if not component then return end

	visual.shadow_changed_components[component] = true
	component.shadow_change_version = next_shadow_change_version()
end

local function is_visual_dynamic(component)
	if component.keeps_moving then return true end

	local owner = component and component.Owner
	local body = owner and owner.rigid_body

	if body then return body:IsKinematic() or body:IsDynamic() end

	local parent = owner and owner:GetParent()

	while parent and parent:IsValid() do
		body = parent.rigid_body

		if parent.armature or (body and (body:IsKinematic() or body:IsDynamic())) then
			return true
		end

		parent = parent:GetParent()
	end

	local transform = owner and owner.transform
	return transform and transform.IsFrameDynamic and transform:IsFrameDynamic() or false
end

visual.IsVisualDynamic = is_visual_dynamic
-- rays find a dynamic visual that rests by its box in the grid of entities/spatial.lua, and look at every one that
-- does not (loose_components). it is taken out of the grid the moment it moves or its bounds change
local LOOSE_FRAMES = 2

local function loosen(component)
	component.loosened_frame = system.GetFrameNumber()
	local box = component.scene_box

	if not box then return end

	spatial.RemoveBox(box)
	component.scene_box = nil
	registry_insert(component.scene_acceleration_owner.loose_components, "scene_loose_index", component)
end

visual.Loosen = loosen

local function leave_ray_lists(acceleration, component)
	if component.scene_box then
		spatial.RemoveBox(component.scene_box)
		component.scene_box = nil
	end

	registry_remove(acceleration.loose_components, "scene_loose_index", component)
end

-- one that is interpolated between physics steps, held by a bone or frozen is somewhere else without a word
local function is_change_noticed(component)
	local owner = component.Owner
	local transform = owner.transform

	if not transform or transform:IsFrameDynamic() then return false end

	while transform do
		if transform.FrozenWorldMatrix then return false end

		owner = owner:GetParent()
		transform = owner and owner:IsValid() and owner.transform
	end

	return true
end

local function file_resting_components(acceleration)
	local frame = system.GetFrameNumber()

	if acceleration.filed_frame == frame then return end

	acceleration.filed_frame = frame
	local loose = acceleration.loose_components

	for i = #loose, 1, -1 do
		local component = loose[i]

		if
			frame - component.loosened_frame >= LOOSE_FRAMES and
			is_change_noticed(component)
		then
			local bounds = component:GetWorldAABB()
			local box = bounds and spatial.AddBox(component, bounds)

			if box then
				component.scene_box = box
				registry_remove(loose, "scene_loose_index", component)
			end
		end
	end
end

visual.WakeDynamic = scene_bridge.WakeDynamic
-- a visual that keeps moving (by a script, with no body under it: moved on MOVING_STREAK frames, each at most two after
-- the one before) is followed per frame like one on a moving body, and goes back to being static once it has stood
-- still for MOVING_FRAMES. one that is only put somewhere now and then stays static, so the gi hears of it at once
local MOVING_STREAK = 3
local MOVING_FRAMES = 30
visual.moving_components = visual.moving_components or setmetatable({}, {__mode = "k"})

local function note_motion(component)
	local frame = system.GetFrameNumber()
	local last = component.moved_frame

	if last == frame then return end

	component.moved_frame = frame
	local streak = last and frame - last <= 2 and (component.move_streak or 1) + 1 or 1
	component.move_streak = streak

	if streak >= MOVING_STREAK and not component.keeps_moving then
		component.keeps_moving = true
		visual.moving_components[component] = true
		mark_scene_component_dirty(component)
	end
end

local function settle_moving_components()
	local frame = system.GetFrameNumber()

	for component in pairs(visual.moving_components) do
		if frame - component.moved_frame >= MOVING_FRAMES then
			component.keeps_moving = nil
			visual.moving_components[component] = nil
			mark_scene_component_dirty(component)
		end
	end
end

-- moved by something above it: followed per frame if dynamic, and its bounds looked at again
function visual.NoteMoved(component)
	loosen(component)
	note_motion(component)
	scene_bridge.WakeDynamic(component)
	visual.aabb_scan_candidates[component] = true
end

local function add_scene_acceleration_item(items, component, bounds)
	if not bounds or bounds.min_x > bounds.max_x then return nil end

	local item = {
		component = component,
		world_aabb = bounds,
		cull_distance = component.CullDistance,
		shadow_change_version = component.shadow_change_version or 0,
		min_x = bounds.min_x,
		min_y = bounds.min_y,
		min_z = bounds.min_z,
		max_x = bounds.max_x,
		max_y = bounds.max_y,
		max_z = bounds.max_z,
		centroid_x = (bounds.min_x + bounds.max_x) * 0.5,
		centroid_y = (bounds.min_y + bounds.max_y) * 0.5,
		centroid_z = (bounds.min_z + bounds.max_z) * 0.5,
	}
	items[#items + 1] = item
	return item
end

local function get_scene_acceleration_item_bounds(item)
	return item
end

local function get_scene_acceleration_item_centroid(item)
	return item.centroid_x, item.centroid_y, item.centroid_z
end

local function annotate_tree_max_cull_distance(node, items)
	if not node then return 0 end

	if node.first then
		local max_cull_distance = 0

		for i = node.first, node.last do
			local cull_distance = items[i].cull_distance or 0

			if cull_distance > max_cull_distance then max_cull_distance = cull_distance end
		end

		node.max_cull_distance = max_cull_distance
		return max_cull_distance
	end

	local left_distance = annotate_tree_max_cull_distance(node.left, items)
	local right_distance = annotate_tree_max_cull_distance(node.right, items)
	node.max_cull_distance = math.max(left_distance, right_distance)
	return node.max_cull_distance
end

local function annotate_tree_max_shadow_change_version(node, items)
	if not node then return 0 end

	if node.first then
		local max_shadow_change_version = 0

		for i = node.first, node.last do
			local shadow_change_version = items[i].shadow_change_version or 0

			if shadow_change_version > max_shadow_change_version then
				max_shadow_change_version = shadow_change_version
			end
		end

		node.max_shadow_change_version = max_shadow_change_version
		return max_shadow_change_version
	end

	local left_version = annotate_tree_max_shadow_change_version(node.left, items)
	local right_version = annotate_tree_max_shadow_change_version(node.right, items)
	node.max_shadow_change_version = math.max(left_version, right_version)
	return node.max_shadow_change_version
end

local function is_aabb_intersecting(a, b)
	if not a or not b then return true end

	return not (
		a.min_x > b.max_x or
		b.min_x > a.max_x or
		a.min_y > b.max_y or
		b.min_y > a.max_y or
		a.min_z > b.max_z or
		b.min_z > a.max_z
	)
end

local function can_use_shadow_aabb_cull(component, render_entries)
	render_entries = render_entries or component:GetRenderEntries()

	for _, entry in ipairs(render_entries) do
		local material = component:GetResolvedMaterial(entry)

		if material and material:HasHeightMap() then return false end
	end

	return true
end

local function classify_scene_component(component)
	if component.scene_removed or not component.Visible or component.RaysOnly then
		return false, false
	end

	local render_entries = component:GetRenderEntries()

	if not render_entries[1] then return false, false end

	local shadow_aabb_cull = component.CastShadows and can_use_shadow_aabb_cull(component, render_entries)

	if is_visual_dynamic(component) then
		return "dynamic",
		component.CastShadows and (shadow_aabb_cull and "dynamic" or "non_aabb") or false
	end

	local bounds = component:GetWorldAABB()
	local has_bounds = bounds and bounds.min_x <= bounds.max_x or false
	local shadow_kind = false

	if component.CastShadows then
		if not shadow_aabb_cull then
			shadow_kind = "non_aabb"
		elseif has_bounds then
			shadow_kind = "static"
		end
	end

	return has_bounds and "static" or false, shadow_kind, bounds
end

local function remove_scene_item(acceleration, pending_field, dead_field, item)
	if item.pending_index then
		registry_remove(acceleration[pending_field], "pending_index", item)
	else
		item.dead = true
		acceleration[dead_field] = acceleration[dead_field] + 1
	end
end

local function add_pending_scene_item(pending, component, bounds)
	local item = add_scene_acceleration_item(pending, component, bounds)
	item.pending_index = #pending
	return item
end

local function set_component_scene_items(acceleration, component, main_kind, shadow_kind, bounds)
	if component.scene_acceleration_owner ~= acceleration then
		if component.scene_box then
			spatial.RemoveBox(component.scene_box)
			component.scene_box = nil
		end

		component.scene_loose_index = nil
		component.scene_acceleration_owner = acceleration
		component.scene_acceleration_item = nil
		component.scene_shadow_acceleration_item = nil
		component.scene_dynamic_index = nil
		component.scene_dynamic_shadow_index = nil
		component.scene_non_aabb_shadow_index = nil
	end

	if component.scene_acceleration_item then
		remove_scene_item(acceleration, "pending", "dead_count", component.scene_acceleration_item)
		component.scene_acceleration_item = nil
	end

	registry_remove(acceleration.dynamic_components, "scene_dynamic_index", component)
	leave_ray_lists(acceleration, component)

	if main_kind == "static" then
		component.scene_acceleration_item = add_pending_scene_item(acceleration.pending, component, bounds)
	elseif main_kind == "dynamic" then
		registry_insert(acceleration.dynamic_components, "scene_dynamic_index", component)
		component.loosened_frame = system.GetFrameNumber()
		registry_insert(acceleration.loose_components, "scene_loose_index", component)
	end

	if component.scene_shadow_acceleration_item then
		remove_scene_item(
			acceleration,
			"shadow_pending",
			"shadow_dead_count",
			component.scene_shadow_acceleration_item
		)
		component.scene_shadow_acceleration_item = nil
	end

	local previous_shadow_kind = component.scene_dynamic_shadow_index and
		"dynamic" or
		component.scene_non_aabb_shadow_index and
		"non_aabb" or
		false
	registry_remove(acceleration.dynamic_shadow_components, "scene_dynamic_shadow_index", component)
	registry_remove(acceleration.non_aabb_shadow_components, "scene_non_aabb_shadow_index", component)

	if shadow_kind == "static" then
		component.scene_shadow_acceleration_item = add_pending_scene_item(acceleration.shadow_pending, component, bounds)
	elseif shadow_kind == "dynamic" then
		registry_insert(acceleration.dynamic_shadow_components, "scene_dynamic_shadow_index", component)
	elseif shadow_kind == "non_aabb" then
		registry_insert(acceleration.non_aabb_shadow_components, "scene_non_aabb_shadow_index", component)
	end

	if shadow_kind and shadow_kind == previous_shadow_kind then
		visual.shadow_changed_components[component] = true
	else
		acceleration.shadow_caster_aabb = nil
	end
end

local function refresh_material_users(component, in_scene)
	local users = visual.material_users
	visual.material_users_version = visual.material_users_version + 1

	if component.scene_material_users == users then
		for _, material in ipairs(component.scene_materials) do
			local set = users[material]

			if set then
				set[component] = nil

				if next(set) == nil then users[material] = nil end
			end
		end
	end

	component.scene_material_users = nil
	component.scene_materials = nil

	if not in_scene then return end

	local materials = {}

	for _, entry in ipairs(component:GetRenderEntries()) do
		local material = component:GetResolvedMaterial(entry)
		local set = users[material]

		if not set then
			set = setmetatable({}, {__mode = "k"})
			users[material] = set
		end

		set[component] = true
		materials[#materials + 1] = material
	end

	component.scene_material_users = users
	component.scene_materials = materials
end

local function build_scene_tree(items, annotate_shadow_versions)
	for _, item in ipairs(items) do
		item.pending_index = nil
	end

	local tree = BVH.BuildFast(
		items,
		get_scene_acceleration_item_bounds,
		get_scene_acceleration_item_centroid,
		8
	)

	if not tree then return nil end

	tree.components = tree.items
	tree.items = nil
	annotate_tree_max_cull_distance(tree.root, tree.components)

	if annotate_shadow_versions then
		annotate_tree_max_shadow_change_version(tree.root, tree.components)
	end

	tree.traversal_context = {node_stack = {}}
	return tree
end

local function rebuild_scene_tree_if_stale(acceleration, tree_field, pending_field, dead_field, annotate_shadow_versions)
	local tree = acceleration[tree_field]
	local pending = acceleration[pending_field]
	local count = tree and #tree.components or 0

	if
		#pending <= math.max(32, count * 0.1) and
		acceleration[dead_field] <= math.max(256, count * 0.25)
	then
		return
	end

	local items = {}

	if tree then
		for _, item in ipairs(tree.components) do
			if not item.dead then items[#items + 1] = item end
		end
	end

	for _, item in ipairs(pending) do
		items[#items + 1] = item
	end

	acceleration[tree_field] = build_scene_tree(items, annotate_shadow_versions)
	acceleration[pending_field] = {}
	acceleration[dead_field] = 0
end

local function reset_visible_caches(acceleration)
	acceleration.visible_frame = nil
	acceleration.visible_camera = nil
	acceleration.visible_components = nil
	acceleration.visible_render_entries = nil
	acceleration.visible_render_entries_frame = nil
end

local function rebuild_scene_acceleration()
	if next(Material.scene_dirty_materials) then
		for _, component in ipairs(Visual.Instances) do
			if not component.RenderEntriesDirty then
				for _, entry in ipairs(component.RenderEntries) do
					if Material.scene_dirty_materials[component:GetResolvedMaterial(entry)] then
						component:InvalidateRenderEntries()

						break
					end
				end
			end
		end
	end

	visual.scene_full_rebuild = false
	visual.scene_publish_pending = false
	visual.scene_dirty_components = {}
	table.clear(Material.scene_dirty_materials)
	visual.material_users = setmetatable({}, {__mode = "k"})
	visual.material_users_version = visual.material_users_version + 1
	local acceleration = {
		pending = {},
		shadow_pending = {},
		dead_count = 0,
		shadow_dead_count = 0,
		dynamic_components = {},
		loose_components = {},
		dynamic_shadow_components = {},
		non_aabb_shadow_components = {},
	}

	for _, component in ipairs(Visual.Instances) do
		local main_kind, shadow_kind, bounds = classify_scene_component(component)
		set_component_scene_items(acceleration, component, main_kind, shadow_kind, bounds)
		refresh_material_users(component, main_kind or shadow_kind)
		scene_bridge.UpdateVisual(component, is_visual_dynamic(component))
	end

	acceleration.tree = build_scene_tree(acceleration.pending, false)
	acceleration.shadow_tree = build_scene_tree(acceleration.shadow_pending, true)
	acceleration.pending = {}
	acceleration.shadow_pending = {}
	visual.scene_acceleration = acceleration
	return acceleration
end

local function patch_scene_acceleration(acceleration)
	visual.scene_publish_pending = false

	for material in pairs(Material.scene_dirty_materials) do
		for component in pairs(visual.material_users[material] or {}) do
			component:InvalidateRenderEntries()
		end
	end

	table.clear(Material.scene_dirty_materials)
	local dirty = visual.scene_dirty_components
	visual.scene_dirty_components = {}

	for component, structure in pairs(dirty) do
		if component:IsValid() then
			local main_kind, shadow_kind, bounds = classify_scene_component(component)
			set_component_scene_items(acceleration, component, main_kind, shadow_kind, bounds)
			-- a component whose bounds arrive after its render entries (a streamed terrain tile) joins the scene
			-- without a structure change, and its materials would never know about it
			local in_scene = (main_kind or shadow_kind) and true or false

			if structure or in_scene ~= (component.scene_material_users ~= nil) then
				refresh_material_users(component, in_scene)
			end

			scene_bridge.UpdateVisual(component, is_visual_dynamic(component))
		end
	end

	rebuild_scene_tree_if_stale(acceleration, "tree", "pending", "dead_count", false)
	rebuild_scene_tree_if_stale(acceleration, "shadow_tree", "shadow_pending", "shadow_dead_count", true)
	reset_visible_caches(acceleration)
	return acceleration
end

local function ensure_scene_acceleration()
	if next(visual.moving_components) then settle_moving_components() end

	visual.ScanWorldAABBs()
	local acceleration = visual.scene_acceleration

	if not acceleration or visual.scene_full_rebuild then
		acceleration = rebuild_scene_acceleration()
	elseif
		visual.scene_publish_pending or
		next(visual.scene_dirty_components) or
		next(Material.scene_dirty_materials)
	then
		patch_scene_acceleration(acceleration)
	end

	local frame = system.GetFrameNumber()

	if visual.dynamic_refresh_frame ~= frame then
		visual.dynamic_refresh_frame = frame
		scene_bridge.RefreshDynamic()
	end

	return acceleration
end

local function expand_point(matrix, target, x, y, z)
	local transformed_x, transformed_y, transformed_z = matrix:TransformVectorUnpacked(x, y, z)

	if transformed_x < target.min_x then target.min_x = transformed_x end

	if transformed_y < target.min_y then target.min_y = transformed_y end

	if transformed_z < target.min_z then target.min_z = transformed_z end

	if transformed_x > target.max_x then target.max_x = transformed_x end

	if transformed_y > target.max_y then target.max_y = transformed_y end

	if transformed_z > target.max_z then target.max_z = transformed_z end
end

local expand_aabb_with_transformed

do
	local function affine_bounds(source, matrix)
		local center_x = (source.min_x + source.max_x) * 0.5
		local center_y = (source.min_y + source.max_y) * 0.5
		local center_z = (source.min_z + source.max_z) * 0.5
		local extent_x = (source.max_x - source.min_x) * 0.5
		local extent_y = (source.max_y - source.min_y) * 0.5
		local extent_z = (source.max_z - source.min_z) * 0.5
		local world_x, world_y, world_z = matrix:TransformVectorUnpacked(center_x, center_y, center_z)
		local world_extent_x = math.abs(matrix.m00) * extent_x + math.abs(matrix.m10) * extent_y + math.abs(matrix.m20) * extent_z
		local world_extent_y = math.abs(matrix.m01) * extent_x + math.abs(matrix.m11) * extent_y + math.abs(matrix.m21) * extent_z
		local world_extent_z = math.abs(matrix.m02) * extent_x + math.abs(matrix.m12) * extent_y + math.abs(matrix.m22) * extent_z
		return world_x - world_extent_x,
		world_y - world_extent_y,
		world_z - world_extent_z,
		world_x + world_extent_x,
		world_y + world_extent_y,
		world_z + world_extent_z
	end

	function expand_aabb_with_transformed(source, matrix, target)
		if not source then return end

		if matrix.m03 == 0 and matrix.m13 == 0 and matrix.m23 == 0 and matrix.m33 == 1 then
			local min_x, min_y, min_z, max_x, max_y, max_z = affine_bounds(source, matrix)

			if min_x < target.min_x then target.min_x = min_x end

			if min_y < target.min_y then target.min_y = min_y end

			if min_z < target.min_z then target.min_z = min_z end

			if max_x > target.max_x then target.max_x = max_x end

			if max_y > target.max_y then target.max_y = max_y end

			if max_z > target.max_z then target.max_z = max_z end

			return
		end

		expand_point(matrix, target, source.min_x, source.min_y, source.min_z)
		expand_point(matrix, target, source.min_x, source.min_y, source.max_z)
		expand_point(matrix, target, source.min_x, source.max_y, source.min_z)
		expand_point(matrix, target, source.min_x, source.max_y, source.max_z)
		expand_point(matrix, target, source.max_x, source.min_y, source.min_z)
		expand_point(matrix, target, source.max_x, source.min_y, source.max_z)
		expand_point(matrix, target, source.max_x, source.max_y, source.min_z)
		expand_point(matrix, target, source.max_x, source.max_y, source.max_z)
	end
end

local function build_transformed_aabb(source, matrix)
	if not source then return nil end

	if not matrix then return source end

	local out = create_empty_aabb()
	expand_aabb_with_transformed(source, matrix, out)
	return out
end

local function is_managed_visual_child(child)
	return child and (child.VisualOwner ~= nil or child.visual_primitive) or false
end

Visual:StartStorable()
Visual:GetSet("Visible", true)
Visual:GetSet("CastShadows", true)
-- Advanced: seldom changed, so whoever lists the properties can keep it out of the way while it is as it was made
Visual:GetSet("ReceivesDecals", true, {callback = "InvalidateRenderEntries", Advanced = true})
Visual:GetSet("RaysOnly", false, {Advanced = true})
Visual:GetSet("ViewHidden", false, {Advanced = true})
Visual:GetSet("InSceneBVH", true, {Advanced = true})
Visual:GetSet("Raycast", true, {Advanced = true})
Visual:GetSet("UseOcclusionCulling", true, {Advanced = true})
Visual:GetSet("CullDistance", 1000000, {Advanced = true})
Visual:GetSet("Billboard", false, {Advanced = true})
Visual:GetSet(
	"ClipBounds",
	nil,
	{
		type = "table",
		Advanced = true,
		shape = {
			fields = {
				{keys = {1, 2, 3}, text = "Min", type = "vec3", default = {-1, -1, -1}},
				{keys = {4, 5, 6}, text = "Max", type = "vec3", default = {1, 1, 1}},
			},
		},
	}
)
Visual:GetSet("ClipKeepInside", false, {Advanced = true})
-- {x, y, z, d} planes in the visual's local space, keeping the side the normal points to (pac3 clip parts)
Visual:GetSet(
	"ClipPlanes",
	nil,
	{
		type = "table",
		callback = "OnClipPlanesChanged",
		shape = {
			list = {
				fields = {
					{keys = {1, 2, 3}, text = "Normal", type = "vec3", default = {0, 1, 0}},
					{key = 4, text = "Distance", type = "number"},
					{key = "Bone", type = "string", optional = true},
					{key = "Scale", type = "vec3", default = {1, 1, 1}, optional = true},
				},
			},
			label = function(plane)
				return plane.Bone and "plane on " .. plane.Bone or "plane"
			end,
			item_buttons = function(visual, plane, index, edit)
				return {
					{
						Icon = "rotate",
						Tooltip = "keep the other side",
						OnClick = function()
							edit(function(item)
								for i = 1, 4 do
									item[i] = -(item[i] or 0)
								end
							end)

							return true
						end,
					},
					{
						Icon = "move",
						Tooltip = "move and turn this plane in the scene",
						OnClick = function()
							event.Call("EditObjectPart", "clip_plane", {target = visual, index = index, toggle = true})
							return true
						end,
					},
				}
			end,
		},
	}
)
-- the model's triangles face the other way: a model mirrored by a negative scale is drawn inside out without it
Visual:GetSet("FlipWinding", false, {callback = "OnClipPlanesChanged", Advanced = true})
Visual:GetSet(
	"Tint",
	nil,
	{
		type = "table",
		callback = "InvalidateRenderEntries",
		shape = {
			fields = {
				{keys = {1, 2, 3, 4}, text = "Color", type = "color"},
				{key = "DoubleSided", type = "boolean", optional = true},
				{key = "Unlit", type = "boolean", optional = true},
				-- the colour is paint: it takes the place of the colour of the materials that take paint
				-- (Paintable) and leaves the others as they are, where it otherwise multiplies every one
				{key = "Paint", type = "boolean", optional = true},
			},
		},
	}
)
-- how old the surface looks (0 new to 1 old) for materials with Grime; nil takes the model's own age
Visual:GetSet(
	"Weathering",
	nil,
	{type = "number", callback = "InvalidateRenderEntries", Advanced = true}
)
Visual:GetSet("ModelConfig", nil, {type = "table", Advanced = true})
Visual:GetSet("ModelPath", "", {asset = "models"})
Visual:GetSet("Skin", 0, {callback = "InvalidateRenderEntries"})
Visual:GetSet(
	"MaterialOverridePath",
	"",
	{callback = "LoadMaterialOverride", asset = "materials"}
)
-- what is changed of the material it is drawn with, as a material is made from (Material:ApplyConfig): the
-- material at MaterialOverridePath is left as it is and a copy with these set is drawn. Without a path this is
-- the whole of a plain material. It is edited as the rows GetDynamicProperties gives
Visual:GetSet(
	"MaterialConfig",
	nil,
	{type = "table", Hidden = true, callback = "LoadMaterialOverride"}
)
Visual:EndStorable()
Visual:GetSet("MaterialOverride", nil)
Visual:GetSet("DefaultMaterial", nil, {callback = "InvalidateRenderEntries"})
Visual:GetSet("OverlayMaterial", nil)
Visual:GetSet("MaterialSlotOverrides", nil)
Visual:GetSet("AABB", create_empty_aabb())
Visual:GetSet("ClipWorldAABB", nil)

function Visual:SetLoading(loading)
	loading = loading and true or false

	if self.Loading == loading then return end

	self.Loading = loading

	if loading then scene_loading.Begin() else scene_loading.End() end
end

Visual:IsSet("Loading", false)
Visual:GetSet("GroundHeight", nil, {type = "number", callback = "SnapToGround"})

function Visual:SnapToGround()
	if self.Loading or not self.GroundHeight then return end

	local min_y = self:GetWorldAABB().min_y

	if min_y == math.huge then return end

	local transform = self.Owner.transform
	transform:SetPosition(transform:GetPosition() - Vec3(0, min_y - self.GroundHeight, 0))
end

do
	local FROM_MODEL = {
		ModelPath = true,
		ModelConfig = true,
		Tint = true,
		MaterialOverridePath = true,
		MaterialConfig = true,
		Visible = true,
	}

	-- what the model component of its entity sets is edited there
	function Visual:IsPropertyHidden(name)
		return FROM_MODEL[name] and self.Owner.model ~= nil
	end
end

function Visual:Initialize()
	-- a visual added while its entity is being built is initialized once more when the build ends, which would drop its load
	if self.initialized then return end

	self.initialized = true
	self.RenderEntries = {}
	self.LODRenderEntries = self.RenderEntries
	self.RenderEntriesDirty = true
	self.LoadGeneration = self.LoadGeneration or 0
	refresh_forward_overlay_registry(self)
	refresh_translucent_registry(self)

	if self.Owner.visibility_hidden then self:RefreshVisible() end
end

function Visual:SetUseOcclusionCulling(enabled)
	if self.UseOcclusionCulling ~= enabled then mark_scene_component_dirty(self) end

	self.UseOcclusionCulling = enabled
	refresh_occlusion_registries(self)
end

function Visual:GetClipBounds()
	local box = self.ClipWorldAABB

	if not box then return nil end

	return {box.min_x, box.min_y, box.min_z, box.max_x, box.max_y, box.max_z}
end

function Visual:SetClipBounds(values)
	if values == nil then
		self:SetClipWorldAABB(nil)
	else
		self:SetClipWorldAABB(AABB(values[1], values[2], values[3], values[4], values[5], values[6]))
	end
end

-- a model that was loaded with clip planes keeps its meshes as they were before the cut (ClipSources), so new
-- planes cut them again where they are instead of loading the model anew
function Visual:OnClipPlanesChanged()
	if self.ModelPath == "" then return end

	if self.ClipPlanes and self.ClipSources and not self.Loading then
		self:RecutClips()
	else
		self:SetModelPath(self.ModelPath)
	end
end

do
	local function to_primitive_space(planes, data)
		if not (data.position or data.rotation or data.scale) then return planes end

		local out = {}
		local inverse = data.rotation and data.rotation:GetConjugated()

		for i, plane in ipairs(planes) do
			local normal = Vec3(plane[1], plane[2], plane[3])
			local d = plane[4]

			if data.position then d = d - normal:GetDot(data.position) end

			if inverse then normal = inverse:VecMul(normal) end

			if data.scale then normal = normal * data.scale end

			out[i] = {normal.x, normal.y, normal.z, d}
		end

		return out
	end

	local ATTACHMENT_BONE = Matrix44()

	-- where rig has the bone a clip plane is held against, in the model's space: a bone of the skeleton or one
	-- of its attachment points (Merasmus has a "head" point and no bone of that name). Nil without it
	function Visual:GetClipBoneMatrix(rig, name)
		local skeleton = rig.skeleton

		if skeleton:GetBoneIndex(name) then return rig:GetBone(name) end

		local attachment = skeleton.Attachments and skeleton.Attachments[name:lower()]

		if not attachment then return nil end

		return attachment.matrix:GetMultiplied(rig:GetBone(attachment.bone, ATTACHMENT_BONE))
	end

	-- the model's clip planes in the model's own space. A plane with a Bone is given in that bone's frame, as
	-- {x, y, z, d, Bone = name, Scale = {x, y, z}}: it goes where rig has the bone, turned like it but not
	-- sized with it, and Scale is the size of the node the model is on. Without a rig such planes are left out
	function Visual:ResolveClipPlanes(rig)
		local out = {}

		for _, plane in ipairs(self.ClipPlanes or {}) do
			if not plane.Bone then
				out[#out + 1] = plane
			elseif rig and self:GetClipBoneMatrix(rig, plane.Bone) then
				local w = self:GetClipBoneMatrix(rig, plane.Bone)
				local x = Vec3(w.m00, w.m01, w.m02):GetNormalized()
				local y = Vec3(w.m10, w.m11, w.m12):GetNormalized()
				local z = Vec3(w.m20, w.m21, w.m22):GetNormalized()
				local normal = x * plane[1] + y * plane[2] + z * plane[3]
				local scale = plane.Scale and
					Vec3(plane.Scale[1], plane.Scale[2], plane.Scale[3]) or
					Vec3(1, 1, 1)
				local sized = normal * scale
				out[#out + 1] = {sized.x, sized.y, sized.z, plane[4] + sized:GetDot(Vec3(w.m30, w.m31, w.m32))}
			end
		end

		return out
	end

	-- skin_matrices: see Polygon3D:ClipToPlanes. planes: from ResolveClipPlanes, when the model has a rig
	function Visual:ClipPrimitive(mesh, data, skin_matrices, planes)
		if self.ClipPlanes or self.FlipWinding then
			mesh = mesh:ClipToPlanes(
				to_primitive_space(planes or self:ResolveClipPlanes(), data),
				skin_matrices,
				self.FlipWinding
			)

			if not mesh then return end
		end

		if self.ClipWorldAABB then
			mesh = mesh:ClipToWorldAABB(self.Owner.transform:GetWorldMatrix(), self.ClipWorldAABB, self.ClipKeepInside)
		end

		return mesh
	end
end

-- the primitive of a mesh of the model, placed as the model's file has it
function Visual:AddModelPrimitive(mesh, data)
	local index = #self.ModelPrimitives + 1
	local primitive_entity = self:CreatePrimitiveEntity(
		mesh,
		data.material,
		((self.Owner and self.Owner.Name) or "visual") .. "_primitive_" .. index
	)
	self.ModelPrimitives[index] = primitive_entity.visual_primitive

	if data.position then primitive_entity.transform:SetPosition(data.position) end

	if data.rotation then primitive_entity.transform:SetRotation(data.rotation) end

	if data.scale then primitive_entity.transform:SetScale(data.scale) end

	return primitive_entity.visual_primitive
end

-- cuts a mesh of the model from what it was before any cut: its primitive gets the new mesh, goes away when
-- nothing of it is kept and is made when something is again
function Visual:CutClipSource(source, skin_matrices, planes)
	local clipped = self:ClipPrimitive(source.mesh, source.data, skin_matrices, planes)
	local primitive = source.primitive

	if primitive and not primitive:IsValid() then primitive = nil end

	if not clipped then
		if primitive then
			for i, other in ipairs(self.ModelPrimitives) do
				if other == primitive then
					table.remove(self.ModelPrimitives, i)

					break
				end
			end

			primitive.Owner:Remove()
		end

		source.primitive = nil
	elseif primitive then
		if primitive:GetPolygon3D() ~= clipped then primitive:SetPolygon3D(clipped) end
	else
		source.primitive = self:AddModelPrimitive(clipped, source.data)
	end
end

-- cuts the skinned meshes that were left whole while the model loaded, or that have new planes.
-- skin_matrices: see Polygon3D:ClipToPlanes
function Visual:CutPendingClips(skin_matrices, planes)
	local pending_clips = self.PendingClips
	self.PendingClips = nil

	for _, source in ipairs(pending_clips or {}) do
		self:CutClipSource(source, skin_matrices, planes)
	end
end

function Visual:ReleaseSkinnedClips()
	self.HoldSkinnedClips = nil
	self.PendingClips = self.HeldClips or self.PendingClips
	self.HeldClips = nil
end

-- cuts the model again with the planes it has now
function Visual:RecutClips()
	local skinned = {}

	for _, source in ipairs(self.ClipSources or {}) do
		if source.skinned then
			skinned[#skinned + 1] = source
		else
			self:CutClipSource(source)
		end
	end

	-- a skinned mesh is cut by the animator in its next update, where it has the bones, and skinned anew: too
	-- slow to do on every step of a drag, so while HoldSkinnedClips is set they wait for ReleaseSkinnedClips
	if skinned[1] then
		if not self.Owner.animator then
			self.PendingClips = skinned
			self:CutPendingClips()
		elseif self.HoldSkinnedClips then
			self.HeldClips = skinned
		else
			self.PendingClips = skinned
		end
	end

	self:BuildAABB()
	self:InvalidateRenderEntries()
end

-- the one material at MaterialOverridePath, nil without a path and for a path that is one material a slot
function Visual:GetMaterialBase()
	if self.MaterialOverridePath == "" or not render.IsInitialized() then
		return nil
	end

	local ok, slots, material = pcall(Material.GetOverrideFromPath, self.MaterialOverridePath)

	if ok and not slots then return material end

	return nil
end

-- whether the material can be changed here: there is one material to change, or changes that make one
function Visual:HasEditableMaterial()
	if self.MaterialConfig then return true end

	if self.MaterialOverridePath == "" then return false end

	return not render.IsInitialized() or self:GetMaterialBase() ~= nil
end

function Visual:LoadMaterialOverride()
	-- another material has other rows, and so has one that can or cannot be changed
	local rows = self.MaterialOverridePath .. (self:HasEditableMaterial() and "+" or "")

	if self.material_rows ~= rows then
		local had = self.material_rows
		self.material_rows = rows

		if had then
			objects.NotifyPropertyListeners(self, {var_name = "DynamicProperties"})
		end
	end

	-- without a renderer (headless tests) there is nothing to draw it with
	if not render.IsInitialized() then return end

	local config = self.MaterialConfig

	if self.MaterialOverridePath == "" then
		self:SetMaterialSlotOverrides(nil)

		if config then
			self.changed_material = Material.FromConfig(config)
			self:SetMaterialOverride(self.changed_material)
		else
			self.changed_material = nil
			self:SetMaterialOverride(nil)
		end

		return
	end

	local slots, material = Material.GetOverrideFromPath(self.MaterialOverridePath)

	if slots then
		self.changed_material = nil
		self:SetMaterialSlotOverrides(slots)
	elseif config then
		-- the material is shared with whatever else names it, so the changes are made to a copy
		self.changed_material = material:Copy()
		self.changed_material:ApplyConfig(config)
		self:SetMaterialOverride(self.changed_material)
	else
		self.changed_material = nil
		self:SetMaterialOverride(material)
	end
end

-- the row of its material, for a visual that is not a model's: a model has it itself. The material's own rows
-- are GetMaterialRows, which are shown when the row asks for them
function Visual:GetDynamicProperties()
	if self.Owner.model or not self:HasEditableMaterial() then return {} end

	return {
		import("goluwa/render3d/material/config_rows.lua").BuildSummary(self, "MaterialConfig", self.MaterialOverridePath),
	}
end

function Visual:GetMaterialRows()
	return import("goluwa/render3d/material/config_rows.lua").Build(self, "MaterialConfig", self.GetMaterialBase)
end

function Visual:SetMaterialOverride(material)
	objects.CommitProperty(self, "MaterialOverride", material)
	self:InvalidateRenderEntries()
end

function Visual:SetOverlayMaterial(material)
	objects.CommitProperty(self, "OverlayMaterial", material)
	refresh_forward_overlay_registry(self)
end

function Visual:SetMaterialSlotOverrides(slots)
	objects.CommitProperty(self, "MaterialSlotOverrides", slots)
	self:InvalidateRenderEntries()
end

function Visual:SetCastShadows(enabled)
	objects.CommitProperty(self, "CastShadows", enabled)
	mark_shadow_change(self)
	visual.ForgetWorldAABB(self)
	refresh_shadow_registry(self)
	mark_scene_component_dirty(self)
end

function Visual:SetInSceneBVH(enabled)
	if self.InSceneBVH == enabled then return end

	objects.CommitProperty(self, "InSceneBVH", enabled)
	mark_scene_component_dirty(self, true)
end

function Visual:SetViewHidden(enabled)
	if self.ViewHidden == enabled then return end

	objects.CommitProperty(self, "ViewHidden", enabled)
	mark_scene_component_dirty(self, true)
end

function Visual:SetRaysOnly(enabled)
	if self.RaysOnly == enabled then return end

	objects.CommitProperty(self, "RaysOnly", enabled)
	mark_shadow_change(self)
	mark_scene_component_dirty(self, true)
end

do
	local hide_list

	local function get_hide_list()
		if hide_list then return hide_list end

		hide_list = {}

		for word in tostring(visual.hide_pvar:Get()):lower():gmatch("[^,%s]+") do
			hide_list[#hide_list + 1] = word
		end

		return hide_list
	end

	visual.hide_pvar = pvars.Setup2{
		key = "visual_hide",
		category = "Debug",
		group = "Visual",
		store = false,
		default = "",
		help = "comma separated words, every visual whose entity name contains one is hidden everywhere (gbuffer, shadows, scene bvh so gi and reflections). for isolating what a debug view shows, try world (static decals and roads), cry_terrain, vegetation, rock",
		callback = function()
			hide_list = nil

			for _, component in ipairs(Visual.Instances) do
				component:RefreshVisible()
			end
		end,
	}

	function Visual:IsDebugHidden()
		local list = get_hide_list()

		if not list[1] then return false end

		local name = self.Owner:GetName():lower()

		for i = 1, #list do
			if name:find(list[i], 1, true) then return true end
		end

		return false
	end
end

function Visual:ApplyVisible(visible)
	if self.Visible == visible then return end

	objects.CommitProperty(self, "Visible", visible)
	mark_shadow_change(self)
	mark_scene_component_dirty(self)
end

function Visual:SetVisible(visible)
	self.OwnVisible = visible
	self:ApplyVisible(visible and not self.Owner.visibility_hidden and not self:IsDebugHidden())
end

function Visual:RefreshVisible()
	self:ApplyVisible(
		self.OwnVisible ~= false and
			not self.Owner.visibility_hidden and
			not self:IsDebugHidden()
	)
end

Visual.OnHide = Visual.RefreshVisible
Visual.OnShow = Visual.RefreshVisible
Visual.OnEntityConstructed = Visual.RefreshVisible

function Visual:SetCullDistance(distance)
	if self.CullDistance == distance then return end

	objects.CommitProperty(self, "CullDistance", distance)
	mark_scene_component_dirty(self)
end

function Visual:InvalidateRenderEntries()
	loosen(self)
	self.RenderEntriesDirty = true
	self.HasIgnoreZRenderEntries = false
	self.HasOpaqueRenderEntries = false
	self.HasTranslucentRenderEntries = false
	self.gpu_dataset_static_serialized = nil
	self.gpu_dataset_shadow_serialized = nil
	self.WorldAABBCache = nil
	self.WorldAABBCacheVersion = nil
	self.WorldAABBCacheSource = nil
	self.raycast_primitive_acceleration = nil
	mark_shadow_change(self)
	refresh_forward_overlay_registry(self)
	refresh_translucent_registry(self)
	mark_scene_component_dirty(self, true)
end

function Visual:NotifyGeometryChanged()
	mark_shadow_change(self)
end

function Visual:InvalidateHierarchyState()
	self:InvalidateRenderEntries()
	self:SetAABB(create_empty_aabb())
end

-- a primitive moved under it: the same render entries, placed and bounded again when next asked for
function Visual:InvalidatePrimitivePlacement()
	loosen(self)
	note_motion(self)
	self.PrimitivePlacementDirty = true
	self.WorldAABBCache = nil
	self.WorldAABBCacheVersion = nil
	self.WorldAABBCacheSource = nil
	self.raycast_primitive_acceleration = nil
	mark_shadow_change(self)

	-- a dynamic visual's rows follow their transforms every frame, a static one's are written when it is synced
	if
		self.scene_dynamic_index and
		self.scene_acceleration_owner == visual.scene_acceleration
	then
		visual.NoteMoved(self)
	else
		visual.aabb_scan_candidates[self] = true
		mark_scene_component_dirty(self)
	end
end

function Visual:CreatePrimitiveEntity(polygon3d, material, name, local_matrix)
	local primitive_entity = Entity.New{
		Name = name or ((self.Owner and self.Owner.Name) or "visual") .. "_primitive",
		Parent = self.Owner,
	}
	primitive_entity.VisualOwner = self
	local transform = primitive_entity:AddComponent("transform")

	if local_matrix then transform:SetFromMatrix(local_matrix) end

	local visual_primitive = primitive_entity:AddComponent("visual_primitive")
	visual_primitive:SetPolygon3D(polygon3d)
	visual_primitive:SetMaterial(material)
	return primitive_entity, visual_primitive
end

function Visual:RemovePrimitives()
	self.billboard_entity = nil
	self.billboard_pending = false
	self.planar_card_entity = nil
	self.planar_card_pending = false
	local to_remove = {}

	for _, child in ipairs(self.Owner:GetChildren()) do
		if is_managed_visual_child(child) then to_remove[#to_remove + 1] = child end
	end

	for i = 1, #to_remove do
		to_remove[i]:Remove()
	end

	self:InvalidateHierarchyState()
end

function Visual:MakeError()
	self:RemovePrimitives()
	self:SetLoading(false)

	if not render.CanCreateResources() then return end

	local poly = Polygon3D.New()
	shapes.BuildCube(poly, 0.5, 1.0)
	poly:BuildBoundingBox()
	poly:Upload()
	self:CreatePrimitiveEntity(
		poly,
		Material.New{
			AlbedoTexture = Texture.GetFallback(),
			DoubleSided = true,
		},
		((self.Owner and self.Owner.Name) or "visual") .. "_error"
	)
	self:BuildAABB()
end

function Visual:WantsBillboard()
	return not self.NoBillboard and
		(
			self.Billboard or
			lod.AreBillboardsForced() and
			not self.Skeleton
		)
end

function Visual:AddBillboard()
	if self.billboard_entity or self.billboard_pending or not render.IsInitialized() then
		return
	end

	local load_generation = self.LoadGeneration
	self.billboard_pending = true

	billboard.Request(self.ModelPath, self.ModelConfig, function(polygon, material)
		if not self:IsValid() or self.LoadGeneration ~= load_generation then return end

		self.billboard_pending = false

		if not self:WantsBillboard() then return end

		self.billboard_entity = self:CreatePrimitiveEntity(
			polygon,
			material,
			((self.Owner and self.Owner.Name) or "visual") .. "_billboard"
		)
	end)
end

function Visual:RemoveBillboard()
	if self.billboard_entity then
		self.billboard_entity:Remove()
		self.billboard_entity = nil
	end
end

function Visual:AddPlanarCard()
	if
		self.NoPlanarCard or
		self.planar_card_entity or
		self.planar_card_pending or
		not render.IsInitialized()
	then
		return
	end

	local load_generation = self.LoadGeneration
	self.planar_card_pending = true

	planar_card.Request(self.ModelPath, self.ModelConfig, function(polygon, material)
		if not self:IsValid() or self.LoadGeneration ~= load_generation then return end

		self.planar_card_pending = false
		self.planar_card_entity = self:CreatePrimitiveEntity(
			polygon,
			material,
			((self.Owner and self.Owner.Name) or "visual") .. "_planar_card"
		)
	end)
end

function Visual:SetBillboard(enabled)
	objects.CommitProperty(self, "Billboard", enabled)

	if enabled and self.ModelPath ~= "" and not self.Loading then
		self:AddBillboard()
	end
end

local failed_models = setmetatable({}, {__mode = "k"})
local retry_models = {}
local seen_mount_generation = vfs.mount_generation

event.AddListener("Update", "visual_retry_failed_models", function()
	if vfs.mount_generation == seen_mount_generation then return end

	seen_mount_generation = vfs.mount_generation

	for component in pairs(failed_models) do
		retry_models[#retry_models + 1] = component
	end

	for i = #retry_models, 1, -1 do
		local component = retry_models[i]
		retry_models[i] = nil
		failed_models[component] = nil

		if component:IsValid() then component:SetModelPath(component.ModelPath) end
	end
end)

function Visual:SetModelPath(path)
	self.LoadGeneration = (self.LoadGeneration or 0) + 1
	local load_generation = self.LoadGeneration

	if self.Owner.cloth then self.Owner.cloth:Unbind() end

	self:RemovePrimitives()
	self.Skeleton = nil
	self.ModelSkins = nil
	self.ModelPrimitives = {}
	objects.CommitProperty(self, "ModelPath", path)
	self:SetLoading(true)

	if path == "" then
		self:SetLoading(false)
		return
	end

	-- the skinned meshes of a model with clip planes: they are cut once the skeleton is there, as the model is
	-- drawn standing still with the bones its bone_pose sizes, moves and turns, not as it is bound
	local pending_clips = {}
	local clip_sources = self.ClipPlanes and {} or nil
	self.PendingClips = nil
	self.ClipSources = nil

	model_loader.LoadModel(
		path,
		function(data)
			if not self:IsValid() or self.LoadGeneration ~= load_generation then
				print("visual became invalid while loading")
				return
			end

			self.Skeleton = data.skeleton
			self.ClipSources = clip_sources

			-- with an animator they are cut once it has posed the model, without one as they are bound
			if pending_clips[1] then
				self.PendingClips = pending_clips

				if not self.Owner.animator then self:CutPendingClips() end
			end

			if data.skins then
				self.ModelSkins = data.skins
				self:InvalidateRenderEntries()
			end

			if data.cloth then
				local cloth = self.Owner.cloth or self.Owner:AddComponent("cloth")
				cloth:Bind(data.cloth, self.ModelPrimitives)
			end

			if self.ModelWeathering ~= data.weathering then
				self.ModelWeathering = data.weathering
				self:InvalidateRenderEntries()
			end

			self:SetLoading(false)
			self:BuildAABB()
			self:SnapToGround()

			if self:WantsBillboard() then self:AddBillboard() end

			if data.planar_card then self:AddPlanarCard() end
		end,
		function(data)
			if not self:IsValid() or self.LoadGeneration ~= load_generation then
				print("visual became invalid while loading")
				return
			end

			local mesh = data.mesh

			if mesh.mesh == NULL then return end

			if not mesh.mesh:IsValid() then
				logf("%s model %q has a removed mesh\n", self, path)
				self:MakeError()
				failed_models[self] = true
				return
			end

			local source = clip_sources and
				{mesh = mesh, data = data, skinned = mesh.Skin and true or false}

			if source then clip_sources[#clip_sources + 1] = source end

			if not (source and source.skinned) then
				mesh = self:ClipPrimitive(mesh, data)

				if not mesh then return end
			end

			local primitive = self:AddModelPrimitive(mesh, data)

			if source then
				source.primitive = primitive

				if source.skinned then pending_clips[#pending_clips + 1] = source end
			end
		end,
		function(err)
			if not self:IsValid() or self.LoadGeneration ~= load_generation then
				return
			end

			logf("%s failed to load model %q: %s\n", self, path, err)
			self:MakeError()
			failed_models[self] = true
		end,
		self.ModelConfig
	)
end

function Visual:SetModelConfig(config)
	objects.CommitProperty(self, "ModelConfig", config)

	if self.ModelPath ~= "" then self:SetModelPath(self.ModelPath) end
end

local scratch_placement = Matrix44()

-- where a primitive is relative to the visual, through any entities between them
local function get_primitive_placement(entry, owner)
	local matrix = entry.transform:GetLocalMatrix()
	local parent = entry.entity:GetParent()

	if parent == owner then return matrix end

	local out = entry.placement_matrix

	if not out then
		out = Matrix44()
		entry.placement_matrix = out
	end

	ffi.copy(out, matrix, ffi.sizeof(Matrix44))

	while parent ~= owner and parent.transform do
		out:GetMultiplied(parent.transform:GetLocalMatrix(), scratch_placement)
		ffi.copy(out, scratch_placement, ffi.sizeof(Matrix44))
		parent = parent:GetParent()
	end

	return out
end

local function place_primitives(self)
	self.PrimitivePlacementDirty = false
	local owner = self.Owner

	for _, entry in ipairs(self.LODRenderEntries) do
		if entry.transform then
			local matrix = get_primitive_placement(entry, owner)
			entry.local_matrix = matrix
			entry.local_matrix_inverse = matrix:GetInverse(entry.local_matrix_inverse or Matrix44())
			local aabb = entry.placed_aabb or create_empty_aabb()
			entry.placed_aabb = aabb

			if entry.source_aabb then
				aabb.min_x, aabb.min_y, aabb.min_z = math.huge, math.huge, math.huge
				aabb.max_x, aabb.max_y, aabb.max_z = -math.huge, -math.huge, -math.huge
				expand_aabb_with_transformed(entry.source_aabb, matrix, aabb)
				entry.aabb = aabb
			end
		end
	end

	local bounds = create_empty_aabb()

	for _, entry in ipairs(self.RenderEntries) do
		if entry.aabb then bounds:Expand(entry.aabb) end
	end

	self.AABB = bounds
end

function Visual:GetAABB()
	if self.PrimitivePlacementDirty and not self.RenderEntriesDirty then
		place_primitives(self)
	end

	return self.AABB
end

local function is_under_nested_visual(entity, owner)
	local current = entity:GetParent()

	while current and current:IsValid() and current ~= owner do
		if current.visual then return true end

		current = current:GetParent()
	end

	return false
end

function Visual:RebuildRenderEntries()
	local entries = {}
	local lod_entries = {}
	local bounds = create_empty_aabb()
	local has_ignore_z_entries = false
	local has_opaque_entries = false
	local has_translucent_entries = false
	local base_level = math.huge
	local skin_slots = self.Skin ~= 0 and self.ModelSkins and self.ModelSkins[self.Skin]

	for _, child in ipairs(self.Owner:GetChildrenList()) do
		local primitive = child.visual_primitive

		-- a primitive under a visual of its own further down belongs to that one, which draws it and follows it
		-- when it moves. Taking it here too would draw it twice, with this copy left behind
		if primitive and not is_under_nested_visual(child, self.Owner) then
			local polygon3d = primitive:GetPolygon3D()

			if polygon3d then
				local source_aabb = primitive:GetLocalAABB()
				local transform = child.transform
				local material = primitive:GetMaterial() or self.DefaultMaterial

				if skin_slots and not polygon3d.LODBillboard then
					material = skin_slots[polygon3d:GetMaterialSlot()] or material
				end

				if self.MaterialSlotOverrides and not polygon3d.LODBillboard then
					material = self.MaterialSlotOverrides[polygon3d:GetMaterialSlot()] or material
				end

				local entry_placement = transform and {transform = transform, entity = child}
				local local_matrix = transform and get_primitive_placement(entry_placement, self.Owner) or nil
				local local_matrix_inverse = local_matrix and local_matrix:GetInverse() or nil
				local local_aabb = build_transformed_aabb(source_aabb, local_matrix)
				local entry = {
					entity = child,
					primitive = primitive,
					acceleration_owner = primitive,
					polygon3d = polygon3d,
					transform = transform,
					local_matrix = local_matrix,
					local_matrix_inverse = local_matrix_inverse,
					placement_matrix = entry_placement and entry_placement.placement_matrix,
					material = material,
					aabb = local_aabb,
					source_aabb = source_aabb,
				}

				if self:GetResolvedMaterial(entry):GetNoDraw() then goto continue end

				local level = polygon3d.LODLevel

				if level < base_level then base_level = level end

				lod_entries[#lod_entries + 1] = entry
			end
		end

		::continue::
	end

	local levels = {}

	for _, entry in ipairs(lod_entries) do
		local level = entry.polygon3d.LODLevel
		local distance = entry.polygon3d.LODDistance

		if level == base_level then
			entries[#entries + 1] = entry
		elseif not levels[level] or distance < levels[level] then
			levels[level] = distance
		end
	end

	for _, entry in ipairs(entries) do
		local resolved_material = self:GetResolvedMaterial(entry)

		if material_ignores_z(resolved_material) then
			has_ignore_z_entries = true
		elseif material_is_translucent(resolved_material) then
			has_translucent_entries = true
		else
			has_opaque_entries = true
		end

		if entry.aabb then bounds:Expand(entry.aabb) end
	end

	if next(levels) then
		local sorted = {base_level}
		levels[base_level] = 0

		for level in pairs(levels) do
			if level ~= base_level then sorted[#sorted + 1] = level end
		end

		table.sort(sorted)
		local ranks = {}

		for rank, level in ipairs(sorted) do
			local previous = levels[sorted[rank - 1]]
			ranks[level] = rank

			if previous and levels[level] < previous then levels[level] = previous end
		end

		local has_billboard = false

		for _, entry in ipairs(lod_entries) do
			if entry.polygon3d.LODBillboard then has_billboard = true end
		end

		-- a decal on the most detailed level that has no counterpart on the next ones is not replaced by anything, so it
		-- stays when the rest of the model switches to a lower level
		local slot_has_lower_detail = {}

		for _, entry in ipairs(lod_entries) do
			if entry.polygon3d.LODLevel ~= base_level then
				slot_has_lower_detail[entry.polygon3d:GetMaterialSlot() or -1] = true
			end
		end

		for _, entry in ipairs(lod_entries) do
			local rank = ranks[entry.polygon3d.LODLevel]
			entry.lod_level = rank - 1
			entry.lod_near = levels[sorted[rank]]
			entry.lod_far = sorted[rank + 1] and levels[sorted[rank + 1]] or lod.NEVER
			entry.lod_last = #sorted - 1
			entry.lod_billboard = entry.polygon3d.LODBillboard
			entry.lod_before_billboard = has_billboard and rank == #sorted - 1
			entry.lod_keep = entry.polygon3d.LODKeep

			if entry.lod_keep then
				entry.lod_level = 0
				entry.lod_near = 0
				entry.lod_far = has_billboard and levels[sorted[#sorted]] or lod.NEVER
				entry.lod_last = has_billboard and #sorted - 1 or 0
				entry.lod_before_billboard = false
			end

			if
				rank == 1 and
				self:GetResolvedMaterial(entry):GetDecal() and
				not slot_has_lower_detail[entry.polygon3d:GetMaterialSlot() or
				-1]
			then
				entry.lod_far = lod.NEVER
			end
		end

		self.LODRenderEntries = lod_entries
	else
		self.LODRenderEntries = entries
	end

	self.RenderEntries = entries
	self.RenderEntriesDirty = false
	self.PrimitivePlacementDirty = false
	self.HasIgnoreZRenderEntries = has_ignore_z_entries
	self.HasOpaqueRenderEntries = has_opaque_entries
	self.HasTranslucentRenderEntries = has_translucent_entries
	self:SetAABB(bounds)
	refresh_forward_overlay_registry(self)
	refresh_translucent_registry(self)
	return entries
end

function Visual:GetRenderEntries()
	if self.RenderEntriesDirty then return self:RebuildRenderEntries() end

	return self.RenderEntries
end

function Visual:BuildAABB()
	if self.RenderEntriesDirty then
		self:RebuildRenderEntries()
		return self:GetAABB()
	end

	loosen(self)
	local bounds = create_empty_aabb()

	for _, entry in ipairs(self.RenderEntries) do
		local aabb = build_transformed_aabb(entry.source_aabb, entry.local_matrix)
		entry.aabb = aabb

		if aabb then bounds:Expand(aabb) end
	end

	self.WorldAABBCache = nil
	self.WorldAABBCacheVersion = nil
	self.WorldAABBCacheSource = nil
	self:SetAABB(bounds)
	scene_bridge.RefreshBounds(self)
	return bounds
end

function Visual:GetWorldMatrix()
	if self.Owner and self.Owner.transform then
		return self.Owner.transform:GetWorldMatrix()
	end

	return nil
end

function Visual:GetPreviousWorldMatrix()
	if self.Owner and self.Owner.transform then
		return self.Owner.transform:GetPreviousWorldMatrix()
	end

	return nil
end

function Visual:GetWorldMatrixInverse()
	if self.Owner and self.Owner.transform then
		return self.Owner.transform:GetWorldMatrixInverse()
	end

	return nil
end

function Visual:GetWorldAABB()
	if self.RenderEntriesDirty then self:RebuildRenderEntries() end

	local world_matrix = self:GetWorldMatrix()
	local local_aabb = self:GetAABB()

	if not local_aabb then return nil end

	if not world_matrix then return local_aabb end

	local version = self.Owner.transform:GetWorldMatrixVersion()

	if
		self.WorldAABBCache and
		self.WorldAABBCacheVersion == version and
		self.WorldAABBCacheSource == local_aabb
	then
		return self.WorldAABBCache
	end

	local world_aabb = create_empty_aabb()
	expand_aabb_with_transformed(local_aabb, world_matrix, world_aabb)
	self.WorldAABBCache = world_aabb
	self.WorldAABBCacheVersion = version
	self.WorldAABBCacheSource = local_aabb
	return world_aabb
end

-- Tint multiplies the material's ColorMultiplier, so a material with BlendTintByBaseAlpha is only tinted where its
-- base alpha says so. Its DoubleSided and Unlit make this visual's copy of the material that, whatever the
-- material itself is
function Visual:GetResolvedMaterial(entry)
	if entry.polygon3d.LODBillboard then return entry.material end

	local material = self.MaterialOverride or entry.material or render3d.GetDefaultMaterial()
	local tint = self.Tint

	if not tint then return material end

	if entry.tinted_source ~= material or entry.tinted_for ~= tint then
		entry.tinted_source = material
		entry.tinted_for = tint
		entry.tinted_material = material:GetTinted(tint)
	end

	return entry.tinted_material
end

function Visual:GetBVHRenderEntries()
	local level = lod.GetBVHLevel()
	local entries = self:GetLODRenderEntries()

	if level == 0 or entries == self.RenderEntries then return self.RenderEntries end

	local cache = self.bvh_entries

	if cache and cache.source == entries and cache.level == level then
		return cache.list
	end

	local last = 0

	for _, entry in ipairs(entries) do
		if not entry.lod_billboard and entry.lod_level > last then
			last = entry.lod_level
		end
	end

	local target = math.min(level, last)
	local list = {}

	for _, entry in ipairs(entries) do
		if not entry.lod_billboard and (entry.lod_keep or entry.lod_level == target) then
			list[#list + 1] = entry
		end
	end

	self.bvh_entries = {source = entries, level = level, list = list}
	return list
end

function Visual:GetLODEntriesAt(camera_position)
	local entries = self:GetLODRenderEntries()

	if entries == self.RenderEntries then return entries end

	local aabb = self:GetWorldAABB()
	local center_x, center_y, center_z = (aabb.min_x + aabb.max_x) * 0.5,
	(aabb.min_y + aabb.max_y) * 0.5,
	(aabb.min_z + aabb.max_z) * 0.5
	local dx, dy, dz = camera_position.x - center_x, camera_position.y - center_y, camera_position.z - center_z
	local extent_x, extent_y, extent_z = aabb.max_x - aabb.min_x, aabb.max_y - aabb.min_y, aabb.max_z - aabb.min_z
	local radius = math.sqrt(extent_x * extent_x + extent_y * extent_y + extent_z * extent_z) * 0.5
	local ratio = math.sqrt(dx * dx + dy * dy + dz * dz) / (
			math.max(radius, 0.001) * lod.GetScale()
		)
	local forced = lod.GetForcedLevel()
	local last = 0

	for _, entry in ipairs(entries) do
		if entry.lod_last > last then last = entry.lod_last end
	end

	local target = last

	if forced >= 0 then
		target = math.min(forced, last)
	else
		for _, entry in ipairs(entries) do
			if
				not entry.lod_keep and
				(
					entry.lod_level == 0 or
					ratio >= entry.lod_near
				)
				and
				(
					entry.lod_level == entry.lod_last or
					ratio < entry.lod_far
				)
			then
				target = entry.lod_level

				break
			end
		end
	end

	local cache = self.lod_entry_lists

	if not cache or cache.source ~= entries then
		cache = {source = entries}
		self.lod_entry_lists = cache
	end

	local list = cache[target]

	if not list then
		list = {}

		for _, entry in ipairs(entries) do
			if
				entry.lod_keep and
				(
					entry.lod_last == 0 or
					target < entry.lod_last
				)
				or
				not entry.lod_keep and
				entry.lod_level == target and
				not entry.lod_billboard or
				entry.lod_before_billboard and
				target > entry.lod_level
			then
				list[#list + 1] = entry
			end
		end

		cache[target] = list
	end

	return list
end

function Visual:GetLODRenderEntries()
	if self.RenderEntriesDirty then self:RebuildRenderEntries() end

	return self.LODRenderEntries
end

do
	visual.noculling = false
	visual.freeze_frustum_planes = false
	visual.occlusion_culling_enabled = true
	visual.AABB_TOLERANCE = 0.005
	visual.DIRTY_BOX_CAP = 4096
	visual.aabb_signatures = nil
	visual.aabb_scan_frame = -1
	visual.aabb_forgotten_boxes = {}
	visual.aabb_scan_candidates = {}
	visual.aabb_scan_changed = false
	visual.AABB_CHANGED_BOXES = nil
	visual.AABB_CHANGED_COMPONENTS = nil
	visual.AABB_CHANGED_ALL = false

	event.AddListener("CullingSettingsChanged", "visual_culling_settings", function()
		visual.shadow_visible_list_version = (visual.shadow_visible_list_version or 0) + 1
		table.clear(visual.shadow_prime_versions)
	end)

	event.AddListener("RigidBodyMotionTypeChanged", "visual_dynamic", function(body)
		local owner = body.Owner

		if owner.visual then mark_scene_component_dirty(owner.visual) end

		for _, child in ipairs(owner:GetChildrenList()) do
			if child.visual then mark_scene_component_dirty(child.visual) end
		end
	end)

	event.AddListener("LODSettingsChanged", "visual_lod_settings", function()
		visual.shadow_visible_list_version = (visual.shadow_visible_list_version or 0) + 1
		table.clear(visual.shadow_prime_versions)

		if visual.bvh_level ~= lod.GetBVHLevel() then
			visual.bvh_level = lod.GetBVHLevel()

			for _, component in ipairs(Visual.Instances) do
				mark_scene_component_dirty(component, true)
			end
		end

		for _, component in ipairs(Visual.Instances) do
			if component.ModelPath ~= "" and not component.Loading then
				if component:WantsBillboard() then
					component:AddBillboard()
				elseif not component.Billboard then
					component:RemoveBillboard()
				end
			end
		end
	end)

	-- the visuals under it are noted by the transform as it marks them dirty
	event.AddListener("OnTransformChanged", "visual_aabb_scan", function(transform)
		local owner_visual = transform.Owner.visual

		if owner_visual then visual.aabb_scan_candidates[owner_visual] = true end
	end)

	visual.shadow_prime_versions = setmetatable({}, {__mode = "k"})
	visual.shadow_visible_list_version = 0
	visual.shadow_change_version_counter = 0
	visual.shadow_casters = visual.shadow_casters or {}
	visual.forward_overlay_components = visual.forward_overlay_components or {}
	visual.translucent_components = visual.translucent_components or {}

	local function get_shadow_tree_volume_change_version(query_aabb)
		local acceleration = ensure_scene_acceleration()
		local max_version = 0
		local tree = acceleration.shadow_tree

		if tree then
			local node_stack = tree.traversal_context.node_stack
			node_stack[1] = tree.root
			local stack_size = 1

			while stack_size > 0 do
				local node = node_stack[stack_size]
				node_stack[stack_size] = nil
				stack_size = stack_size - 1

				if is_aabb_intersecting(node.aabb, query_aabb) then
					if (node.max_shadow_change_version or 0) > max_version then
						if node.first then
							for i = node.first, node.last do
								local item = tree.components[i]

								if not item.dead and is_aabb_intersecting(item.world_aabb, query_aabb) then
									max_version = math.max(max_version, item.shadow_change_version or 0)
								end
							end
						else
							if node.right then
								stack_size = stack_size + 1
								node_stack[stack_size] = node.right
							end

							if node.left then
								stack_size = stack_size + 1
								node_stack[stack_size] = node.left
							end
						end
					end
				end
			end
		end

		for _, item in ipairs(acceleration.shadow_pending) do
			if is_aabb_intersecting(item.world_aabb, query_aabb) then
				max_version = math.max(max_version, item.shadow_change_version or 0)
			end
		end

		return max_version
	end

	function visual.TouchShadowChange(component)
		mark_shadow_change(component)
	end

	local function get_cached_component_world_aabb(component, version)
		if component.shadow_volume_aabb_version ~= version then
			component.shadow_volume_aabb_version = version
			component.shadow_volume_aabb = component:GetWorldAABB() or false
		end

		return component.shadow_volume_aabb or nil
	end

	function visual.GetShadowVolumeChangeVersion(query_aabb)
		local acceleration = ensure_scene_acceleration()
		local max_version = get_shadow_tree_volume_change_version(query_aabb)

		for _, component in ipairs(acceleration.dynamic_shadow_components or {}) do
			local version = component.shadow_change_version or 0

			if
				is_aabb_intersecting(get_cached_component_world_aabb(component, version), query_aabb)
			then
				max_version = math.max(max_version, version)
			end
		end

		for _, component in ipairs(acceleration.non_aabb_shadow_components or {}) do
			local version = component.shadow_change_version or 0
			local world_aabb = get_cached_component_world_aabb(component, version)

			if not world_aabb or is_aabb_intersecting(world_aabb, query_aabb) then
				max_version = math.max(max_version, version)
			end
		end

		return max_version
	end

	local function extract_frustum_planes(proj_view_matrix, out_planes)
		local m = proj_view_matrix
		out_planes[0] = m.m03 + m.m00
		out_planes[1] = m.m13 + m.m10
		out_planes[2] = m.m23 + m.m20
		out_planes[3] = m.m33 + m.m30
		out_planes[4] = m.m03 - m.m00
		out_planes[5] = m.m13 - m.m10
		out_planes[6] = m.m23 - m.m20
		out_planes[7] = m.m33 - m.m30
		out_planes[8] = m.m03 + m.m01
		out_planes[9] = m.m13 + m.m11
		out_planes[10] = m.m23 + m.m21
		out_planes[11] = m.m33 + m.m31
		out_planes[12] = m.m03 - m.m01
		out_planes[13] = m.m13 - m.m11
		out_planes[14] = m.m23 - m.m21
		out_planes[15] = m.m33 - m.m31
		out_planes[16] = m.m02
		out_planes[17] = m.m12
		out_planes[18] = m.m22
		out_planes[19] = m.m32
		out_planes[20] = m.m03 - m.m02
		out_planes[21] = m.m13 - m.m12
		out_planes[22] = m.m23 - m.m22
		out_planes[23] = m.m33 - m.m32

		for i = 0, 20, 4 do
			local a, b, c = out_planes[i], out_planes[i + 1], out_planes[i + 2]
			local len = math.sqrt(a * a + b * b + c * c)

			if len > 0 then
				local inv_len = 1.0 / len
				out_planes[i] = a * inv_len
				out_planes[i + 1] = b * inv_len
				out_planes[i + 2] = c * inv_len
				out_planes[i + 3] = out_planes[i + 3] * inv_len
			end
		end
	end

	local function is_aabb_visible_frustum(aabb, frustum_planes)
		if not gpu_culling.culling_enabled then return true end

		for i = 0, 20, 4 do
			local a, b, c, d = frustum_planes[i], frustum_planes[i + 1], frustum_planes[i + 2], frustum_planes[i + 3]
			local px = a > 0 and aabb.max_x or aabb.min_x
			local py = b > 0 and aabb.max_y or aabb.min_y
			local pz = c > 0 and aabb.max_z or aabb.min_z
			local dist = a * px + b * py + c * pz + d

			if dist < 0 then return false end
		end

		return true
	end

	local cached_frustum_planes = ffi.new("float[24]")
	local cached_frustum_frame = -1
	local cached_frustum_view = nil
	local cached_frustum_proj = nil
	local cached_cull_camera_frame = -1
	local cached_cull_camera_position = nil

	local function matrix_equals(a, b)
		if not a or not b then return false end

		return a.m00 == b.m00 and
			a.m01 == b.m01 and
			a.m02 == b.m02 and
			a.m03 == b.m03 and
			a.m10 == b.m10 and
			a.m11 == b.m11 and
			a.m12 == b.m12 and
			a.m13 == b.m13 and
			a.m20 == b.m20 and
			a.m21 == b.m21 and
			a.m22 == b.m22 and
			a.m23 == b.m23 and
			a.m30 == b.m30 and
			a.m31 == b.m31 and
			a.m32 == b.m32 and
			a.m33 == b.m33
	end

	local function get_frustum_planes()
		if visual.freeze_frustum_planes and cached_frustum_frame >= 0 then
			print(cached_frustum_planes)
			return cached_frustum_planes
		end

		local current_frame = system.GetFrameNumber()
		local camera = render3d.GetCamera()
		local view = camera:BuildViewMatrix()
		local proj = camera:BuildUnjitteredProjectionMatrix()

		if
			cached_frustum_frame ~= current_frame or
			not matrix_equals(cached_frustum_view, view)
			or
			not matrix_equals(cached_frustum_proj, proj)
		then
			local vp = view * proj
			extract_frustum_planes(vp, cached_frustum_planes)
			cached_frustum_frame = current_frame
			cached_frustum_view = view:Copy()
			cached_frustum_proj = proj:Copy()
		end

		return cached_frustum_planes
	end

	get_cull_camera_position = function()
		local current_frame = system.GetFrameNumber and system.GetFrameNumber() or 0

		if cached_cull_camera_frame == current_frame and cached_cull_camera_position then
			return cached_cull_camera_position
		end

		local camera = render3d.GetCamera()
		cached_cull_camera_position = camera and camera.GetPosition and camera:GetPosition() or nil
		cached_cull_camera_frame = current_frame
		return cached_cull_camera_position
	end

	local function is_aabb_within_cull_distance(world_aabb, cull_distance, camera_position)
		if visual.noculling or not gpu_culling.culling_enabled then return true end

		if not world_aabb or not cull_distance or cull_distance <= 0 then return true end

		camera_position = camera_position or get_cull_camera_position()

		if not camera_position then return true end

		local nearest_x = math.clamp(camera_position.x, world_aabb.min_x, world_aabb.max_x)
		local nearest_y = math.clamp(camera_position.y, world_aabb.min_y, world_aabb.max_y)
		local nearest_z = math.clamp(camera_position.z, world_aabb.min_z, world_aabb.max_z)
		local dx = camera_position.x - nearest_x
		local dy = camera_position.y - nearest_y
		local dz = camera_position.z - nearest_z
		return dx * dx + dy * dy + dz * dz <= cull_distance * cull_distance
	end

	local function is_node_within_cull_distance(node, camera_position)
		return is_aabb_within_cull_distance(
			node and node.aabb or nil,
			node and node.max_cull_distance or nil,
			camera_position
		)
	end

	local function is_world_aabb_visible(component, world_aabb, frustum_planes)
		if visual.noculling or not gpu_culling.culling_enabled then return true end

		if not world_aabb then return true end

		if
			not is_aabb_within_cull_distance(world_aabb, component:GetCullDistance(), get_cull_camera_position())
		then
			return false
		end

		return is_aabb_visible_frustum(world_aabb, frustum_planes or get_frustum_planes())
	end

	local function is_static_item_visible(item, frustum_planes)
		if visual.noculling or not gpu_culling.culling_enabled then return true end

		local world_aabb = item.world_aabb

		if not world_aabb then return true end

		if
			not is_aabb_within_cull_distance(world_aabb, item.cull_distance, get_cull_camera_position())
		then
			return false
		end

		return is_aabb_visible_frustum(world_aabb, frustum_planes)
	end

	local function is_component_visible_in_current_cpu_list(component, frame, camera)
		local acceleration = ensure_scene_acceleration()

		if
			acceleration.visible_frame ~= frame or
			acceleration.visible_camera ~= camera or
			not acceleration.visible_components
		then
			return nil
		end

		return acceleration.visible_set[component] == true
	end

	local function scan_component(component, signatures, boxes, components, tolerance)
		local aabb = component:GetWorldAABB()
		local sig = signatures[component]

		if not aabb then
			if sig then
				signatures[component] = nil
				boxes[#boxes + 1] = sig
				components[#components + 1] = component
			end

			return
		end

		if not sig then
			signatures[component] = {aabb.min_x, aabb.min_y, aabb.min_z, aabb.max_x, aabb.max_y, aabb.max_z}
			boxes[#boxes + 1] = signatures[component]
			components[#components + 1] = component
			return
		end

		if
			math.abs(aabb.min_x - sig[1]) > tolerance or
			math.abs(aabb.min_y - sig[2]) > tolerance or
			math.abs(aabb.min_z - sig[3]) > tolerance or
			math.abs(aabb.max_x - sig[4]) > tolerance or
			math.abs(aabb.max_y - sig[5]) > tolerance or
			math.abs(aabb.max_z - sig[6]) > tolerance
		then
			boxes[#boxes + 1] = {
				math.min(sig[1], aabb.min_x),
				math.min(sig[2], aabb.min_y),
				math.min(sig[3], aabb.min_z),
				math.max(sig[4], aabb.max_x),
				math.max(sig[5], aabb.max_y),
				math.max(sig[6], aabb.max_z),
			}
			components[#components + 1] = component
			sig[1] = aabb.min_x
			sig[2] = aabb.min_y
			sig[3] = aabb.min_z
			sig[4] = aabb.max_x
			sig[5] = aabb.max_y
			sig[6] = aabb.max_z
		end
	end

	function visual.ScanWorldAABBs()
		local frame = system.GetFrameNumber()

		if visual.aabb_scan_frame == frame then return visual.aabb_scan_changed end

		visual.aabb_scan_frame = frame
		local signatures = visual.aabb_signatures
		local candidates = visual.aabb_scan_candidates

		if
			signatures and
			not next(candidates)
			and
			not visual.aabb_forgotten_boxes[1]
		then
			visual.aabb_scan_changed = false
			visual.AABB_CHANGED_BOXES = nil
			visual.AABB_CHANGED_COMPONENTS = nil
			visual.AABB_CHANGED_ALL = false
			return false
		end

		visual.aabb_scan_candidates = {}

		if not signatures then
			local fresh = {}

			for _, component in ipairs(Visual.Instances) do
				local aabb = component:GetWorldAABB()

				if aabb then
					fresh[component] = {aabb.min_x, aabb.min_y, aabb.min_z, aabb.max_x, aabb.max_y, aabb.max_z}
				end
			end

			visual.aabb_signatures = fresh
			visual.aabb_scan_changed = true
			visual.AABB_CHANGED_BOXES = nil
			visual.AABB_CHANGED_COMPONENTS = nil
			visual.AABB_CHANGED_ALL = true
			visual.scene_full_rebuild = true
			return true
		end

		local tolerance = visual.AABB_TOLERANCE
		local boxes = visual.aabb_forgotten_boxes
		visual.aabb_forgotten_boxes = {}
		local components = {}

		for component in pairs(candidates) do
			if component:IsValid() and not component.scene_removed then
				scan_component(component, signatures, boxes, components, tolerance)
			end
		end

		local changed = #boxes > 0
		visual.aabb_scan_changed = changed
		visual.AABB_CHANGED_BOXES = changed and boxes or nil
		visual.AABB_CHANGED_COMPONENTS = changed and components or nil
		visual.AABB_CHANGED_ALL = false

		if changed and #boxes > visual.DIRTY_BOX_CAP then
			visual.AABB_CHANGED_BOXES = nil
			visual.AABB_CHANGED_ALL = true
		end

		local acceleration = visual.scene_acceleration

		-- a dynamic visual is followed per frame and its scene items do not depend on its bounds
		for _, component in ipairs(components) do
			if
				component.scene_dynamic_index and
				component.scene_acceleration_owner == acceleration
			then
				visual.shadow_changed_components[component] = true
			else
				mark_scene_component_dirty(component)
			end
		end

		return changed
	end

	function visual.ForgetWorldAABB(component)
		local signatures = visual.aabb_signatures
		visual.aabb_scan_candidates[component] = true

		if not signatures or not signatures[component] then return end

		local list = visual.aabb_forgotten_boxes
		list[#list + 1] = signatures[component]
		signatures[component] = nil
	end

	local function is_component_frustum_culled(component)
		local frame = system.GetFrameNumber and system.GetFrameNumber() or 0
		local camera = render3d.GetCamera()
		local cpu_visible = is_component_visible_in_current_cpu_list(component, frame, camera)

		if cpu_visible ~= nil then return not cpu_visible end

		if not component.Visible then return true end

		if not component:GetRenderEntries()[1] then return false end

		return not is_world_aabb_visible(component, component:GetWorldAABB(), get_frustum_planes())
	end

	visual.IsComponentFrustumCulled = is_component_frustum_culled

	local function append_visible_component(out, component, frustum_planes)
		if not component.Visible then return out end

		local render_entries = component:GetRenderEntries()

		if not render_entries[1] then return out end

		local world_aabb = component:GetWorldAABB()
		local visible = is_world_aabb_visible(component, world_aabb, frustum_planes)

		if visible then out[#out + 1] = component end

		return out
	end

	local function append_component_render_entries(out, component, payloads)
		for _, entry in ipairs(component:GetRenderEntries() or {}) do
			local index = #out + 1
			local payload = payloads and payloads[index] or nil

			if not payload then
				payload = {
					component = component,
					entry = entry,
				}

				if payloads then payloads[index] = payload end
			else
				payload.component = component
				payload.entry = entry
			end

			out[index] = payload
		end

		return out
	end

	local function append_visible_static_item(out, item, frustum_planes)
		local component = item.component

		if not component.Visible then return out end

		local visible = is_static_item_visible(item, frustum_planes)

		if visible then out[#out + 1] = component end

		return out
	end

	local function append_volume_visible_component(out, component, query_aabb)
		if not component.Visible then return out end

		local render_entries = component:GetRenderEntries()

		if not render_entries[1] then return out end

		if not component:IsWithinCullDistance() then return out end

		local world_aabb = component:GetWorldAABB()

		if world_aabb and query_aabb and not is_aabb_intersecting(world_aabb, query_aabb) then
			return out
		end

		out[#out + 1] = component
		return out
	end

	local function append_volume_visible_static_item(out, item, query_aabb)
		local component = item.component

		if not component.Visible then return out end

		if
			not is_aabb_within_cull_distance(item.world_aabb, item.cull_distance, get_cull_camera_position())
		then
			return out
		end

		if query_aabb and not is_aabb_intersecting(item.world_aabb, query_aabb) then
			return out
		end

		out[#out + 1] = component
		return out
	end

	local function collect_visible_static_components(out, frustum_planes)
		local acceleration = ensure_scene_acceleration()
		local tree = acceleration.tree
		local camera_position = get_cull_camera_position()

		if tree then
			local node_stack = tree.traversal_context.node_stack
			node_stack[1] = tree.root
			local stack_size = 1

			while stack_size > 0 do
				local node = node_stack[stack_size]
				node_stack[stack_size] = nil
				stack_size = stack_size - 1

				if
					is_node_within_cull_distance(node, camera_position) and
					is_aabb_visible_frustum(node.aabb, frustum_planes)
				then
					if node.first then
						for i = node.first, node.last do
							local item = tree.components[i]

							if not item.dead then append_visible_static_item(out, item, frustum_planes) end
						end
					else
						if node.right then
							stack_size = stack_size + 1
							node_stack[stack_size] = node.right
						end

						if node.left then
							stack_size = stack_size + 1
							node_stack[stack_size] = node.left
						end
					end
				end
			end
		end

		for _, item in ipairs(acceleration.pending) do
			append_visible_static_item(out, item, frustum_planes)
		end

		return out
	end

	local function collect_volume_visible_static_components(out, query_aabb)
		local acceleration = ensure_scene_acceleration()
		local tree = acceleration.tree
		local camera_position = get_cull_camera_position()

		if tree then
			local node_stack = tree.traversal_context.node_stack
			node_stack[1] = tree.root
			local stack_size = 1

			while stack_size > 0 do
				local node = node_stack[stack_size]
				node_stack[stack_size] = nil
				stack_size = stack_size - 1

				if
					is_node_within_cull_distance(node, camera_position) and
					(
						not query_aabb or
						is_aabb_intersecting(node.aabb, query_aabb)
					)
				then
					if node.first then
						for i = node.first, node.last do
							local item = tree.components[i]

							if not item.dead then
								append_volume_visible_static_item(out, item, query_aabb)
							end
						end
					else
						if node.right then
							stack_size = stack_size + 1
							node_stack[stack_size] = node.right
						end

						if node.left then
							stack_size = stack_size + 1
							node_stack[stack_size] = node.left
						end
					end
				end
			end
		end

		for _, item in ipairs(acceleration.pending) do
			append_volume_visible_static_item(out, item, query_aabb)
		end

		return out
	end

	function visual.InvalidateSceneAcceleration(component)
		if component then
			loosen(component)
			note_motion(component)

			-- a visual without static scene items (dynamic, or outside the scene) is followed by the per frame dynamic walk
			if component.scene_acceleration_item or component.scene_shadow_acceleration_item then
				mark_scene_component_dirty(component)
			end

			scene_bridge.WakeDynamic(component)
		else
			invalidate_scene_acceleration()
		end
	end

	function visual.UpdateScene()
		ensure_scene_acceleration()
	end

	function visual.GetVisibleVisuals()
		local current_frame = system.GetFrameNumber and system.GetFrameNumber() or 0
		local acceleration = ensure_scene_acceleration()
		local camera = render3d.GetCamera()

		if
			acceleration.visible_frame == current_frame and
			acceleration.visible_camera == camera and
			acceleration.visible_components
		then
			return acceleration.visible_components
		end

		local frustum_planes = get_frustum_planes()
		local out = acceleration.visible_components or {}
		table.clear(out)
		collect_visible_static_components(out, frustum_planes)

		for _, component in ipairs(acceleration.dynamic_components or {}) do
			append_visible_component(out, component, frustum_planes)
		end

		local set = acceleration.visible_set or {}
		table.clear(set)

		for i = 1, #out do
			set[out[i]] = true
		end

		acceleration.visible_set = set
		acceleration.visible_frame = current_frame
		acceleration.visible_camera = camera
		acceleration.visible_components = out
		acceleration.visible_render_entries = nil
		acceleration.visible_render_entries_frame = nil
		return out
	end

	function visual.CollectCPUVisibleComponents(out)
		local acceleration = ensure_scene_acceleration()
		local frustum_planes = get_frustum_planes()
		table.clear(out)
		collect_visible_static_components(out, frustum_planes)

		for _, component in ipairs(acceleration.dynamic_components or {}) do
			append_visible_component(out, component, frustum_planes)
		end

		return out
	end

	function visual.GetVisibleRenderEntries()
		local current_frame = system.GetFrameNumber and system.GetFrameNumber() or 0
		local acceleration = ensure_scene_acceleration()

		if
			acceleration.visible_render_entries_frame == current_frame and
			acceleration.visible_render_entries
		then
			return acceleration.visible_render_entries
		end

		visual.GetVisibleVisuals()
		local out = acceleration.visible_render_entries or {}
		local payloads = acceleration.visible_render_entry_payloads or {}
		table.clear(out)
		acceleration.visible_render_entry_payloads = payloads

		for _, component in ipairs(acceleration.visible_components) do
			append_component_render_entries(out, component, payloads)
		end

		return out
	end

	function visual.GetVolumeVisibleVisuals(query_aabb)
		local acceleration = ensure_scene_acceleration()
		local out = {}
		collect_volume_visible_static_components(out, query_aabb)

		for _, component in ipairs(acceleration.dynamic_components or {}) do
			append_volume_visible_component(out, component, query_aabb)
		end

		return out
	end

	function visual.GetAABBVisibleVisuals(query_aabb)
		return visual.GetVolumeVisibleVisuals(query_aabb)
	end

	function visual.GetSceneAccelerationVersion()
		return visual.shadow_visible_list_version or 0
	end

	function visual.GetShadowCasterWorldAABB()
		local acceleration = ensure_scene_acceleration()
		local changed = visual.shadow_changed_components
		local out = acceleration.shadow_caster_aabb

		-- only bounds the shadow distance, so a caster moving inward may leave it larger until the scene changes
		if out then
			for component in pairs(changed) do
				if
					component.scene_acceleration_owner == acceleration and
					(
						component.scene_dynamic_shadow_index or
						component.scene_non_aabb_shadow_index
					)
				then
					local box = component:GetWorldAABB()

					if box then AABB.Expand(out, box) end
				end
			end

			table.clear(changed)
			return out.min_x <= out.max_x and out or nil
		end

		table.clear(changed)
		out = AABB(math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge)
		acceleration.shadow_caster_aabb = out
		local tree = acceleration.shadow_tree

		if tree then AABB.Expand(out, tree.root.aabb) end

		for _, item in ipairs(acceleration.shadow_pending) do
			AABB.Expand(out, item.world_aabb)
		end

		for _, component in ipairs(acceleration.dynamic_shadow_components) do
			local box = component:GetWorldAABB()

			if box then AABB.Expand(out, box) end
		end

		for _, component in ipairs(acceleration.non_aabb_shadow_components) do
			local box = component:GetWorldAABB()

			if box then AABB.Expand(out, box) end
		end

		return out.min_x <= out.max_x and out or nil
	end

	function visual.GetSceneAcceleration()
		return ensure_scene_acceleration()
	end

	-- the scene for rays: tree and pending hold what is static, spatial.WalkRay finds the dynamic visuals at rest and
	-- loose_components are the ones to look at one by one
	function visual.GetRayAcceleration()
		local acceleration = ensure_scene_acceleration()
		file_resting_components(acceleration)
		return acceleration
	end

	function visual.GetMaterialUsersVersion()
		ensure_scene_acceleration()
		return visual.material_users_version
	end

	function visual.GetSceneMaterialUsers()
		ensure_scene_acceleration()
		return visual.material_users
	end

	function visual.IsOcclusionCullingEnabled()
		return visual.occlusion_culling_enabled
	end

	function visual.SetOcclusionCulling(enabled)
		if visual.occlusion_culling_enabled == enabled then return end

		visual.occlusion_culling_enabled = enabled
		gpu_culling.SetOcclusionMode(enabled and "hiz" or "disabled")

		for _, component in ipairs(Visual.Instances or {}) do
			if component.UseOcclusionCulling then
				component:SetUseOcclusionCulling(true)
			else
				component.using_conditional_rendering = false
				refresh_occlusion_registries(component)
			end
		end
	end

	function visual.GetOcclusionStats()
		local total = 0
		local with_occlusion = 0
		local frustum_culled = 0
		local submitted_with_conditional = 0

		for _, component in ipairs(Visual.Instances) do
			if component.Visible then
				total = total + 1

				if is_component_frustum_culled(component) then
					frustum_culled = frustum_culled + 1
				end

				if component.UseOcclusionCulling then
					with_occlusion = with_occlusion + 1
				end

				if component.using_conditional_rendering then
					submitted_with_conditional = submitted_with_conditional + 1
				end
			end
		end

		return {
			total = total,
			with_occlusion = with_occlusion,
			frustum_culled = frustum_culled,
			submitted_with_conditional = submitted_with_conditional,
			potentially_occluded = submitted_with_conditional,
			occlusion_enabled = visual.IsOcclusionCullingEnabled(),
		}
	end

	function Visual:IsAABBVisibleLocal()
		if visual.noculling or not gpu_culling.culling_enabled then return true end

		local local_aabb = self:GetAABB()

		if not local_aabb or local_aabb.min_x > local_aabb.max_x then return true end

		local world_aabb = self:GetWorldAABB()

		if not world_aabb then return true end

		return is_world_aabb_visible(self, world_aabb)
	end

	function Visual:IsCulled()
		return is_component_frustum_culled(self)
	end

	function Visual:IsWithinCullDistance()
		if visual.noculling or not gpu_culling.culling_enabled then return true end

		local world_aabb = self:GetWorldAABB()

		if not world_aabb then return true end

		return is_aabb_within_cull_distance(world_aabb, self:GetCullDistance())
	end

	Visual.Library = visual
end

function Visual:HasRenderEntriesForPass(ignore_z, render_entries)
	render_entries = render_entries or self:GetRenderEntries()

	if not render_entries[1] then return false end

	if self.MaterialOverride then
		if ignore_z then return material_ignores_z(self.MaterialOverride) end

		return material_draws_in_gbuffer(self.MaterialOverride)
	end

	if ignore_z then return self.HasIgnoreZRenderEntries end

	return self.HasOpaqueRenderEntries or
		(
			self.HasTranslucentRenderEntries and
			not render3d.pipelines.translucent_surface
		)
end

function Visual:DrawEntriesForPass(ignore_z, upload_constants, render_entries)
	local drew_any = false
	render_entries = render_entries or self:GetRenderEntries()

	for _, entry in ipairs(render_entries) do
		local material = self:GetResolvedMaterial(entry)

		if
			ignore_z and
			material_ignores_z(material) or
			not ignore_z and
			material_draws_in_gbuffer(material)
		then
			local transform = entry.transform
			local world_matrix = transform and transform:GetWorldMatrix() or self:GetWorldMatrix()
			local prev_world_matrix = transform and
				transform:GetPreviousWorldMatrix() or
				self:GetPreviousWorldMatrix()

			if world_matrix then
				if
					not ignore_z and
					upload_constants == render3d.UploadGBufferConstants and
					not self.using_conditional_rendering and
					gbuffer_instancing.Queue(entry.polygon3d, material, world_matrix, prev_world_matrix)
				then
					drew_any = true
				else
					render3d.SetWorldMatrix(world_matrix, prev_world_matrix)
					render3d.SetCurrentPolygon3D(entry.polygon3d)
					render3d.SetMaterial(material)
					upload_constants()
					entry.polygon3d:Draw()
				end

				drew_any = true
			end
		end
	end

	return drew_any
end

local function draw_geometry_entry(component, entry)
	local material = component:GetResolvedMaterial(entry)

	if not material_draws_in_gbuffer(material) then return false end

	local transform = entry.transform
	local world_matrix = transform and transform:GetWorldMatrix() or component:GetWorldMatrix()
	local prev_world_matrix = transform and
		transform:GetPreviousWorldMatrix() or
		component:GetPreviousWorldMatrix()

	if not world_matrix then return false end

	if
		gbuffer_instancing.Queue(entry.polygon3d, material, world_matrix, prev_world_matrix)
	then
		return true
	end

	render3d.SetWorldMatrix(world_matrix, prev_world_matrix)
	render3d.SetCurrentPolygon3D(entry.polygon3d)
	render3d.SetMaterial(material)
	render3d.UploadGBufferConstants()
	entry.polygon3d:Draw()
	return true
end

function Visual:DrawGeometryPass(render_entries, skip_visibility)
	if not self.Visible then return end

	render_entries = render_entries or self:GetRenderEntries()

	if not render_entries[1] then return end

	if not self:HasRenderEntriesForPass(false, render_entries) then return end

	local cmd = render.GetCommandBuffer()

	if not skip_visibility and not self:IsAABBVisibleLocal() then return end

	self:DrawEntriesForPass(false, render3d.UploadGBufferConstants, render_entries)
end

function Visual:OnDraw3DGeometry()
	return self:DrawGeometryPass()
end

function Visual:DrawForwardOverlayPass(render_entries, skip_visibility)
	if not self.Visible then return end

	render_entries = render_entries or self:GetRenderEntries()

	if not render_entries[1] then return end

	local overlay = self.OverlayMaterial

	if not overlay and not self:HasRenderEntriesForPass(true, render_entries) then
		return
	end

	if not skip_visibility and not self:IsAABBVisibleLocal() then return end

	if self.HasIgnoreZRenderEntries or self.MaterialOverride then
		self:DrawEntriesForPass(true, render3d.UploadForwardOverlayConstants, render_entries)
	end

	if not overlay then return end

	for _, entry in ipairs(render_entries) do
		local transform = entry.transform
		local world_matrix = transform and transform:GetWorldMatrix() or self:GetWorldMatrix()

		if world_matrix then
			render3d.SetWorldMatrix(world_matrix, world_matrix)
			render3d.SetCurrentPolygon3D(entry.polygon3d)
			render3d.SetMaterial(overlay)
			render3d.UploadForwardOverlayConstants()
			entry.polygon3d:Draw()
		end
	end
end

function Visual:OnDraw3DForwardOverlay()
	return self:DrawForwardOverlayPass()
end

function Visual:OnChildAdd()
	self:InvalidateHierarchyState()
end

function Visual:OnChildRemove()
	self:InvalidateHierarchyState()
end

function Visual:OnAdd()
	self.scene_removed = false

	if self:IsDebugHidden() then self:RefreshVisible() end

	visual.aabb_scan_candidates[self] = true
	mark_shadow_change(self)
	mark_scene_component_dirty(self, true)
	refresh_visual_registries(self)
end

function Visual:OnRemove()
	self:SetLoading(false)
	registry_remove(visual.shadow_casters, "shadow_registry_index", self)
	registry_remove(visual.forward_overlay_components, "forward_overlay_registry_index", self)
	registry_remove(visual.translucent_components, "translucent_registry_index", self)
	self.scene_removed = true
	visual.moving_components[self] = nil
	scene_bridge.RemoveVisual(self)
	self.RenderEntries = {}
	self:InvalidateRenderEntries()
	visual.scene_dirty_components[self] = nil
	local acceleration = visual.scene_acceleration

	if acceleration then
		set_component_scene_items(acceleration, self, false, false)
		refresh_material_users(self, false)
		visual.scene_publish_pending = true
	end
end

function Visual:OnFirstCreated()
	local main_visible_components = {}
	local store_drawn = false

	event.AddListener("Draw3DGeometry", "visual_geometry_draw", function()
		local camera_position = render3d.GetCamera():GetPosition()
		store_drawn = not visual.noculling and
			render3d.HasPipelineVariants("gbuffer_multi_draw") and
			scene_draw.Draw(gbuffer_instancing, "gbuffer_multi_draw", false)

		if store_drawn then
			for component in pairs(scene_bridge.GetCPUDrawnVisuals()) do
				if component.Visible and not component:IsCulled() then
					for _, entry in ipairs(component:GetLODEntriesAt(camera_position)) do
						if not scene_bridge.IsRasterEntry(component, entry) then
							draw_geometry_entry(component, entry)
						end
					end
				end
			end

			return
		end

		for _, component in ipairs(visual.CollectCPUVisibleComponents(main_visible_components)) do
			for _, entry in ipairs(component:GetLODEntriesAt(camera_position)) do
				draw_geometry_entry(component, entry)
			end
		end
	end)

	event.AddListener("Draw3DDisplacedGeometry", "visual_geometry_draw", function()
		if store_drawn then
			scene_draw.Draw(gbuffer_instancing, "gbuffer_multi_draw", true)
		end
	end)

	event.AddListener("Draw3DForwardOverlay", "visual_forward_overlay_draw", function()
		for _, component in ipairs(visual.forward_overlay_components) do
			if not component:IsCulled() then
				component:DrawForwardOverlayPass(nil, true)
			end
		end
	end)

	do
		local draw_count = 0
		local draw_entries, draw_materials, draw_world_matrices, draw_prev_world_matrices, draw_thicknesses = {}, {}, {}, {}, {}
		local item_caches = setmetatable({}, {__mode = "k"})
		local MATRIX_SIZE = ffi.sizeof(Matrix44)

		local function get_refraction_thickness(material, entry, world_matrix)
			local thickness = material:GetRefractionThickness()

			if thickness >= 0 then return thickness end

			local aabb = entry.source_aabb

			if not aabb then return 0 end

			local m = world_matrix
			return math.min(
				(
						aabb.max_x - aabb.min_x
					) * math.sqrt(m.m00 * m.m00 + m.m01 * m.m01 + m.m02 * m.m02),
				(
						aabb.max_y - aabb.min_y
					) * math.sqrt(m.m10 * m.m10 + m.m11 * m.m11 + m.m12 * m.m12),
				(
						aabb.max_z - aabb.min_z
					) * math.sqrt(m.m20 * m.m20 + m.m21 * m.m21 + m.m22 * m.m22)
			)
		end

		local function get_items(component)
			local entries = component:GetRenderEntries()
			local cache = item_caches[component]

			if
				cache and
				cache.entries == entries and
				cache.material_override == component.MaterialOverride
			then
				local items = cache.items
				local valid = true

				for i = 1, #items do
					local item = items[i]

					if item.material.property_version ~= item.version then
						valid = false

						break
					end
				end

				if valid then return items end
			end

			local items = cache and cache.items or {}
			local count = 0

			for _, entry in ipairs(entries) do
				local material = component:GetResolvedMaterial(entry)
				count = count + 1
				local item = items[count]

				if not item then
					item = {matrix = Matrix44()}
					items[count] = item
				end

				local translucent = material_is_translucent(material)
				item.entry = entry
				item.material = material
				item.version = material.property_version
				item.translucent = translucent
				item.refractive = translucent and material:GetRefraction() > 0
				item.has_matrix = false
			end

			for i = count + 1, #items do
				items[i] = nil
			end

			if not cache then
				cache = {}
				item_caches[component] = cache
			end

			cache.entries = entries
			cache.material_override = component.MaterialOverride
			cache.items = items
			return items
		end

		local function get_item_matrix(component, item)
			local entry = item.entry
			local world_matrix = entry.transform and
				entry.transform:GetWorldMatrix() or
				component:GetWorldMatrix()

			if not world_matrix then return nil end

			local aabb = entry.source_aabb

			if
				item.has_matrix and
				memcmp(item.matrix, world_matrix, MATRIX_SIZE) == 0 and
				(
					not aabb or
					(
						item.min_x == aabb.min_x and
						item.min_y == aabb.min_y and
						item.min_z == aabb.min_z and
						item.max_x == aabb.max_x and
						item.max_y == aabb.max_y and
						item.max_z == aabb.max_z
					)
				)
			then
				return world_matrix
			end

			ffi.copy(item.matrix, world_matrix, MATRIX_SIZE)
			item.has_matrix = true
			local x, y, z = 0, 0, 0
			local radius = math.huge

			if aabb then
				item.min_x, item.min_y, item.min_z = aabb.min_x, aabb.min_y, aabb.min_z
				item.max_x, item.max_y, item.max_z = aabb.max_x, aabb.max_y, aabb.max_z
				x, y, z = (aabb.min_x + aabb.max_x) * 0.5,
				(aabb.min_y + aabb.max_y) * 0.5,
				(aabb.min_z + aabb.max_z) * 0.5
				local m = world_matrix
				local dx, dy, dz = aabb.max_x - aabb.min_x, aabb.max_y - aabb.min_y, aabb.max_z - aabb.min_z
				radius = 0.5 * math.sqrt(dx * dx + dy * dy + dz * dz) * math.sqrt(
						math.max(
							m.m00 * m.m00 + m.m01 * m.m01 + m.m02 * m.m02,
							m.m10 * m.m10 + m.m11 * m.m11 + m.m12 * m.m12,
							m.m20 * m.m20 + m.m21 * m.m21 + m.m22 * m.m22
						)
					)
			end

			item.center_x, item.center_y, item.center_z = world_matrix:TransformVectorUnpacked(x, y, z)
			item.radius = radius
			item.thickness = item.refractive and
				get_refraction_thickness(item.material, entry, world_matrix) or
				0
			return world_matrix
		end

		local function collect_component(component, in_store, camera_x, camera_y, camera_z)
			if not component.Visible or component:IsCulled() then return end

			local items = get_items(component)

			for i = 1, #items do
				local item = items[i]
				local entry = item.entry

				if
					item.translucent and
					not (
						component.ViewHidden or
						entry.primitive.ViewHidden
					)
					and
					not (
						in_store and
						scene_bridge.IsRasterEntry(component, entry)
					)
				then
					local world_matrix = get_item_matrix(component, item)

					if world_matrix then
						local x, y, z = item.center_x - camera_x, item.center_y - camera_y, item.center_z - camera_z
						local distance = math.sqrt(x * x + y * y + z * z)
						render3d.ExtendTranslucentDepthRange(distance - item.radius, distance + item.radius)

						if item.refractive then render3d.RequestRefractionSource() end

						draw_count = draw_count + 1
						draw_entries[draw_count] = entry
						draw_materials[draw_count] = item.material
						draw_world_matrices[draw_count] = world_matrix
						draw_prev_world_matrices[draw_count] = entry.transform and
							entry.transform:GetPreviousWorldMatrix() or
							component:GetPreviousWorldMatrix()
						draw_thicknesses[draw_count] = item.thickness
					end
				end
			end
		end

		-- what the scene store draws extends the translucent depth range on the gpu (scene_draw), only the rest is walked
		event.AddListener("PreDraw3DTranslucent", "visual_translucent_collect", function()
			local camera_position = render3d.GetCamera():GetPosition()
			local camera_x, camera_y, camera_z = camera_position.x, camera_position.y, camera_position.z
			local previous_count = draw_count
			local in_store = scene_draw.IsCulled()
			draw_count = 0

			if in_store then
				for component in pairs(scene_bridge.GetCPUDrawnVisuals()) do
					if component.translucent_registry_index then
						collect_component(component, true, camera_x, camera_y, camera_z)
					end
				end
			else
				for _, component in ipairs(visual.translucent_components) do
					collect_component(component, false, camera_x, camera_y, camera_z)
				end
			end

			for i = draw_count + 1, previous_count do
				draw_entries[i] = nil
				draw_materials[i] = nil
				draw_world_matrices[i] = nil
				draw_prev_world_matrices[i] = nil
			end
		end)

		event.AddListener("Draw3DTranslucent", "visual_translucent_draw", function()
			if render3d.HasPipelineVariants(render3d.translucent_variants) then
				scene_draw.DrawTranslucent(gbuffer_instancing, render3d.translucent_variants)
			end

			gpu_timing.SetInfo(render3d.translucent_scope, "cpu_draws", draw_count)
			gpu_timing.SetInfo(render3d.translucent_scope, "components", #visual.translucent_components)

			for i = 1, draw_count do
				local polygon3d = draw_entries[i].polygon3d
				render3d.SetWorldMatrix(draw_world_matrices[i], draw_prev_world_matrices[i])
				render3d.SetCurrentPolygon3D(polygon3d)
				render3d.SetMaterial(draw_materials[i])
				render3d.UploadTranslucentConstants(draw_thicknesses[i])
				polygon3d:Draw()
			end
		end)
	end

	event.AddListener("PrimeAllShadowMaterials", "visual_shadow_prime", function(shadow_map)
		ensure_scene_acceleration()
		local prime_versions = visual.shadow_prime_versions

		if prime_versions[shadow_map] == visual.material_users_version then return end

		for material, users in pairs(visual.material_users) do
			for component in pairs(users) do
				if component.CastShadows then
					shadow_map:PrimeMaterial(material)

					break
				end
			end
		end

		prime_versions[shadow_map] = visual.material_users_version
	end)

	event.AddListener("DrawAllShadows", "visual_shadow_draw", function(shadow_map, cascade_idx)
		shadow_map:DrawScene(cascade_idx)
	end)
end

function Visual:OnLastRemoved()
	event.RemoveListener("DrawAllShadows", "visual_shadow_draw")
	event.RemoveListener("PrimeAllShadowMaterials", "visual_shadow_prime")
end

Visual.FieldLayout = {
	"__gc_proxy",
	"Owner",
	"AABB",
	"initialized",
	"LoadGeneration",
	"Loading",
	"ModelPath",
	"ModelConfig",
	"ModelWeathering",
	"RenderEntries",
	"RenderEntriesDirty",
	"LODRenderEntries",
	"HasOpaqueRenderEntries",
	"HasTranslucentRenderEntries",
	"HasIgnoreZRenderEntries",
	"using_conditional_rendering",
	"WorldAABBCache",
	"WorldAABBCacheVersion",
	"WorldAABBCacheSource",
	"shadow_change_version",
	"shadow_volume_aabb",
	"shadow_volume_aabb_version",
	"shadow_registry_index",
	"scene_instances",
	"scene_removed",
	"scene_aabb",
	"scene_materials",
	"scene_material_users",
	"scene_acceleration_owner",
	"scene_acceleration_item",
	"scene_shadow_acceleration_item",
	"billboard_pending",
	"planar_card_pending",
	"planar_card_entity",
	"texture_streams",
	"PrimitivePlacementDirty",
	"moved_frame",
	"move_streak",
	"keeps_moving",
}
return Visual:Register()
