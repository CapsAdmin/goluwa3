local objects = import("goluwa/objects/objects.lua")
local Entity = objects.CreateTemplate("entity")
Entity.Base = import("goluwa/entities/base.lua")
local vfs = import("goluwa/vfs.lua")
local valid_components = setmetatable(
	{},
	{
		__index = function(self, name)
			local module = vfs.GetAddonModules("components")[name]

			if module then
				local meta = import(module)
				rawset(self, name, meta)
				return meta
			end

			-- an entity can have several components of a type that says Multiple: the first is under the type's
			-- name and the others under "type:label", which is their name everywhere a component is named (on
			-- the entity, in its component_map, in records)
			local type_name = type(name) == "string" and name:match("^([^:]+):.")
			local meta = type_name and self[type_name]

			if meta and meta.Multiple then return meta end
		end,
	}
)

function Entity.RegisterComponent(name, meta)
	valid_components[name] = meta
end

function Entity.GetValidComponents()
	if not valid_components.transform then
		valid_components.transform = import("goluwa/entities/components/transform.lua")
		valid_components.network = import("goluwa/entities/components/network.lua")
		valid_components.model = import("goluwa/entities/components/model.lua")
		valid_components.prefab = import("goluwa/entities/components/prefab.lua")
		valid_components.script = import("goluwa/entities/components/script.lua")
		valid_components.light_sun = import("goluwa/entities/components/light_sun.lua")
		valid_components.light_directional = import("goluwa/entities/components/light_directional.lua")
		valid_components.light_point = import("goluwa/entities/components/light_point.lua")
		valid_components.light_spot = import("goluwa/entities/components/light_spot.lua")
		valid_components.water_volume = import("goluwa/entities/components/water_volume.lua")
		valid_components.spawn_point = import("goluwa/entities/components/spawn_point.lua")
		valid_components.visibility = import("goluwa/entities/components/visibility.lua")
		valid_components.map_constraint = import("goluwa/entities/components/map_constraint.lua")
		valid_components.rigid_body = import("goluwa/entities/components/rigid_body.lua")

		if RENDER_3D then
			valid_components.visual = import("goluwa/entities/components/visual.lua")
			valid_components.visual_primitive = import("goluwa/entities/components/visual_primitive.lua")
			valid_components.animator = import("goluwa/entities/components/animator.lua")
			valid_components.cloth = import("goluwa/entities/components/cloth.lua")
			valid_components.armature = import("goluwa/entities/components/armature.lua")
			valid_components.flex = import("goluwa/entities/components/flex.lua")
			valid_components.eyes = import("goluwa/entities/components/eyes.lua")
			valid_components.face_skin = import("goluwa/entities/components/face_skin.lua")
			valid_components.bone_pose = import("goluwa/entities/components/bone_pose.lua")
			valid_components.bone_merge = import("goluwa/entities/components/bone_merge.lua")
			valid_components.bone_follow = import("goluwa/entities/components/bone_follow.lua")
			valid_components.shadow_map_sun = import("goluwa/entities/components/shadow_map_sun.lua")
			valid_components.shadow_map_directional = import("goluwa/entities/components/shadow_map_directional.lua")
			valid_components.shadow_map_point = import("goluwa/entities/components/shadow_map_point.lua")
			valid_components.visibility_group = import("goluwa/entities/components/visibility_group.lua")
			valid_components.atmosphere_controller = import("goluwa/entities/components/atmosphere_controller.lua")
			valid_components.particle_emitter_gpu = import("goluwa/entities/components/particle_emitter_gpu.lua")
			valid_components.particle_emitter_cpu = import("goluwa/entities/components/particle_emitter_cpu.lua")
			valid_components.scatter_placements = import("goluwa/entities/components/scatter_placements.lua")
			valid_components.surface_exposure = import("goluwa/entities/components/surface_exposure.lua")
			valid_components.fluid_volume = import("goluwa/entities/components/fluid_volume.lua")
			valid_components.fluid_emitter = import("goluwa/entities/components/fluid_emitter.lua")
			valid_components.ui_surface = import("goluwa/entities/components/ui_surface.lua")
			valid_components.sprite = import("goluwa/entities/components/sprite.lua")
			valid_components.look_at = import("goluwa/entities/components/look_at.lua")
			valid_components.beam = import("goluwa/entities/components/beam.lua")
			valid_components.spring_follow = import("goluwa/entities/components/spring_follow.lua")
		end

		valid_components.sound_emitter = import("goluwa/entities/components/sound_emitter.lua")
		valid_components.static_world = import("goluwa/entities/components/static_world.lua")
		valid_components.brush = import("goluwa/entities/components/brush.lua")
		valid_components.displacement = import("goluwa/entities/components/displacement.lua")
		valid_components.static_mesh = import("goluwa/entities/components/static_mesh.lua")
		valid_components.decal = import("goluwa/entities/components/decal.lua")
		valid_components.terrain = import("goluwa/entities/components/terrain.lua")
	end

	return valid_components
end

function Entity:OnConstruct(config)
	self.World = Entity.World
	Entity.BaseClass.OnConstruct(self, config)
end

Entity.FieldLayout = {
	"__gc_proxy",
	"sub_objects",
	"local_events",
	"local_event_removers",
	"call_on_remove",
	"Children",
	"ChildrenMap",
	"children_list",
	"children_traversal_cache",
	"_child_insert_order",
	"_child_insert_serial",
	"parent_list",
	"component_map",
	"component_list",
	"World",
	"transform",
	"visual",
	"visual_primitive",
	"VisualOwner",
	"model",
	"rigid_body",
	"prefab_node",
	"prefab_owner",
	"visibility_hidden",
	"visibility_alone",
}
Entity:Register()
Entity.World = Entity.New()
Entity.World:SetName("3d world")
return Entity
