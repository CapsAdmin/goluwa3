local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local prefab = import("goluwa/entities/prefab.lua")
local vfs = import("goluwa/vfs.lua")
local outfit = import("lua/outfit.lua")
local eye_pose = import("lua/eye_pose.lua")

T.Test("A copy of an outfit is a saved one of the player's own that stays local, and it can be deleted", function()
	local name = outfit.Copy(outfit.DefaultName, outfit.CustomFolder .. "test copy")
	local path = prefab.GetPath(name)
	T(outfit.IsCustom(name))["=="](true)
	T(outfit.IsCustom(outfit.DefaultName))["=="](false)
	T(vfs.IsFile(path))["=="](true)
	T(prefab.Get(name).local_only)["=="](true)
	T(prefab.Get(name).builtin)["=="](nil)
	T(outfit.GetFreeName(name))["=="](outfit.CustomFolder .. "test copy 2")
	local instance = Entity.New{prefab = {Path = name}}
	local eye = instance.prefab:GetNode("eye")
	T(eye:GetParent())["=="](instance)
	T(instance.prefab:GetNode("pupil"):GetParent())["=="](eye)
	T(instance.prefab:GetNode("rig").script ~= nil)["=="](true)
	instance:Remove()
	outfit.Delete(name)
	T(vfs.IsFile(path))["=="](false)
	T(outfit.Exists(name))["=="](false)
end)

T.Test("A change to a saved prefab waits to be saved and can be dropped", function()
	local name = outfit.Copy(outfit.DefaultName, outfit.CustomFolder .. "test unsaved")
	local instance = Entity.New{prefab = {Path = name}}
	local eye = instance.prefab:GetNode("eye")
	eye.transform:SetSize(2)
	prefab.MarkDirty(eye.transform, "Size")
	prefab.Flush()
	T(prefab.Get(name).unsaved)["=="](true)
	T(prefab.Decode(vfs.Read(prefab.GetPath(name))).entities[2].components.transform.Size)["=="](nil)
	prefab.Revert(name)
	T(prefab.Get(name).unsaved)["=="](nil)
	T(eye.transform:GetSize())["=="](1)
	eye.transform:SetSize(3)
	prefab.MarkDirty(eye.transform, "Size")
	prefab.Flush()
	prefab.Save(name)
	T(prefab.Get(name).unsaved)["=="](nil)
	T(prefab.Decode(vfs.Read(prefab.GetPath(name))).entities[2].components.transform.Size)["=="](3)
	instance:Remove()
	outfit.Delete(name)
end)

T.Test("An outfit that is not the player's own is edited as the one without a name until it is saved as one", function()
	local draft = outfit.GetEditable(outfit.DefaultName)
	T(draft)["=="](outfit.DraftName)
	T(outfit.IsDraft(draft))["=="](true)
	T(prefab.Get(draft).info.Base)["=="](outfit.DefaultName)
	-- it is gone on with, not copied again
	T(outfit.GetEditable(outfit.DefaultName))["=="](draft)
	local name = outfit.SaveAs(draft, outfit.GetCustomName("test named"))
	T(name)["=="](outfit.CustomFolder .. "test named")
	T(outfit.Exists(draft))["=="](false)
	T(vfs.IsFile(prefab.GetPath(name)))["=="](true)
	T(outfit.GetEditable(name))["=="](name)
	-- cleared, what is worn is the outfit without a name again and the one that has a name is as it was saved
	local saved = vfs.Read(prefab.GetPath(name))
	T(outfit.Clear(name))["=="](outfit.DraftName)
	T(outfit.GetLocalName())["=="](outfit.DraftName)
	T(prefab.Get(outfit.DraftName).info.Base)["=="](outfit.GetTemplateName())
	T(vfs.Read(prefab.GetPath(name)))["=="](saved)
	T(prefab.Get(name).unsaved)["=="](nil)
	outfit.Delete(outfit.DraftName)
	outfit.Delete(name)
	outfit.Wear(outfit.DefaultName)
end)

T.Test("Changes that are not saved are dropped with the outfit they are in and are left as its backup", function()
	local kept = outfit.GetLocalName()
	local a = outfit.Copy(outfit.DefaultName, outfit.CustomFolder .. "test switch a")
	local b = outfit.Copy(outfit.DefaultName, outfit.CustomFolder .. "test switch b")

	local function change(name, size)
		local changed = prefab.Snapshot(name)
		changed.entities[2].components.transform.Size = size
		prefab.Restore(name, changed)
	end

	outfit.Wear(a)
	local saved = vfs.Read(prefab.GetPath(a))
	change(a, 4)
	T(outfit.GetUnsaved()[1])["=="](a)
	-- what is changed elsewhere is not what is saved with the outfit
	change(b, 2)
	T(#outfit.GetUnsaved())["=="](1)
	outfit.Wear(b)
	T(outfit.GetUnsaved()[1])["=="](b)
	T(prefab.Get(a).unsaved)["=="](nil)
	T(prefab.Get(a).entities[2].components.transform.Size)["=="](nil)
	T(vfs.Read(prefab.GetPath(a)))["=="](saved)
	T(prefab.HasBackup(a))["=="](true)
	-- saved under another name, the changes are in that one and there is nothing to bring back
	local c = outfit.SaveAs(b, outfit.CustomFolder .. "test switch c")
	T(prefab.Get(c).entities[2].components.transform.Size)["=="](2)
	T(prefab.HasBackup(b))["=="](false)
	outfit.SetLocal(kept ~= outfit.AutoloadName and kept or nil)
	outfit.Delete(a)
	outfit.Delete(b)
	outfit.Delete(c)
end)

T.Test("An outfit is renamed, and changes that were never saved are brought back from its backup", function()
	local name = outfit.Copy(outfit.DefaultName, outfit.CustomFolder .. "test rename")
	local renamed = outfit.Rename(name, outfit.CustomFolder .. "test renamed")
	T(outfit.Exists(name))["=="](false)
	T(vfs.IsFile(prefab.GetPath(renamed)))["=="](true)
	T(prefab.HasBackup(renamed))["=="](false)
	-- what a run that ended with changes left behind
	local changed = prefab.Decode(vfs.Read(prefab.GetPath(renamed)))
	changed.entities[2].components.transform.Size = 4
	local backup = prefab.GetBackupPath(renamed)
	vfs.CreateDirectoriesFromPath("os:" .. backup)
	vfs.Write(backup, prefab.Encode(changed))
	T(prefab.HasBackup(renamed))["=="](true)
	prefab.RestoreBackup(renamed)
	T(prefab.Get(renamed).unsaved)["=="](true)
	T(prefab.Get(renamed).entities[2].components.transform.Size)["=="](4)
	-- they are the changes it has now, not ones to bring back
	T(prefab.HasBackup(renamed))["=="](false)
	outfit.Delete(renamed)
end)

T.Test("The game starts in the autoload outfit, which another outfit is saved over, and in the default one without it", function()
	local had = vfs.Read(prefab.GetPath(outfit.AutoloadName))
	local had_backup = vfs.Read(prefab.GetBackupPath(outfit.AutoloadName))
	local kept = outfit.GetLocalName()

	if had then outfit.Delete(outfit.AutoloadName) end

	outfit.SetLocal(nil)
	T(outfit.GetLocalName())["=="](outfit.DefaultName)
	local name = outfit.Copy(outfit.DefaultName, outfit.CustomFolder .. "test autoload")
	outfit.Wear(name)
	T(outfit.SaveAs(name, outfit.AutoloadName))["=="](outfit.AutoloadName)
	T(outfit.GetLocalName())["=="](outfit.AutoloadName)
	-- what is put on lasts until the game is closed
	outfit.Wear(name)
	T(outfit.GetLocalName())["=="](name)
	outfit.SetLocal(nil)
	T(outfit.GetLocalName())["=="](outfit.AutoloadName)
	outfit.Delete(name)
	outfit.Delete(outfit.AutoloadName)

	if had then
		vfs.Write(prefab.GetPath(outfit.AutoloadName), had)
		import("goluwa/assets.lua").InvalidateIndex("prefabs")
	end

	if had_backup then
		vfs.Write(prefab.GetBackupPath(outfit.AutoloadName), had_backup)
	end

	outfit.SetLocal(kept ~= outfit.AutoloadName and kept or nil)
end)

T.Test("Outfit names of other players are valid prefab names", function()
	T(outfit.GetName("127.0.0.1:5000"))["=="]("outfit_127.0.0.1_5000")
end)

T.Test("The default outfit places the eye and limbs where the pose bones are", function()
	local Matrix44 = import("goluwa/structs/matrix44.lua")
	local biped = import("lua/biped.lua")
	local bones = {}

	for _, entry in ipairs(biped.Bones) do
		bones[entry[1]] = Matrix44()
	end

	bones.neck:SetTranslation(0, 1, 0.1)
	bones.upperarm_l:SetTranslation(0.3, 1, 0)
	bones.forearm_l:SetTranslation(0.3, 0.6, 0)
	bones.foot_r:SetTranslation(-0.2, 0.05, 0)
	local player = Entity.New{transform = {}}
	player.procedural_pose = {
		GetBones = function()
			return bones
		end,
	}
	player.player_avatar = {
		first_person = false,
	}
	player.character_movement = {Scale = 1}
	prefab.Register("test_outfit_eye", outfit.GetDefault())
	local instance = Entity.New{Parent = player, prefab = {Path = "test_outfit_eye"}}
	local rig = instance.prefab:GetNode("rig")
	T(rig.script.Error)["=="](nil)
	rig.outfit_eye:OnUpdate(0.016)
	local eye = instance.prefab:GetNode("eye").transform:GetPosition()
	T(eye.y)["~"](1, 1e-5)
	T(eye.z)["~"](0.1, 1e-5)
	local upper = instance.prefab:GetNode("arm_upper_l").transform:GetPosition()
	T(upper.x)["~"](0.3, 1e-5)
	T(upper.y)["~"](0.8, 1e-5)
	T(instance.prefab:GetNode("foot_r").transform:GetPosition().x)["~"](-0.2, 1e-5)
	local pupil = instance.prefab:GetNode("pupil")
	T(pupil.visual.ViewHidden)["=="](false)
	player.player_avatar.first_person = true
	rig.outfit_eye:OnUpdate(0.016)
	T(pupil.visual.ViewHidden)["=="](true)
	T(instance.prefab:GetNode("eye").visual.ViewHidden)["=="](true)
	T(instance.prefab:GetNode("arm_upper_l").visual.ViewHidden)["=="](false)
	player.player_avatar.first_person = false
	rig.outfit_eye:OnUpdate(0.016)
	T(pupil.visual.ViewHidden)["=="](false)
	instance:Remove()
	player:Remove()
	prefab.definitions.test_outfit_eye = nil
end)

T.Test("a weapon that hides the player hides the whole outfit in first person and puts the head camera back at the eye", function()
	import("lua/components/player_avatar.lua")
	local holds = {value = false}
	local player = Entity.New{transform = {}, player_avatar = {}}
	player.weapon_holder = {
		GetWeapon = function()
			return {weapon = {
				IsHidesPlayer = function()
					return holds.value
				end,
			}}
		end,
		IsSeated = function()
			return false
		end,
	}
	local avatar = player.player_avatar
	avatar.outfit = Entity.New{Parent = player, visibility = {}}
	avatar.first_person = true
	avatar:UpdateWeaponHidden()
	T(avatar.outfit.visibility:HasHider("weapon"))["=="](false)
	T(avatar.outfit.visibility_hidden or false)["=="](false)
	holds.value = true
	avatar:UpdateWeaponHidden()
	T(avatar.outfit.visibility:HasHider("weapon"))["=="](true)
	T(avatar.outfit.visibility_hidden)["=="](true)
	T(avatar.player_hidden)["=="](true)
	avatar.first_person = false
	avatar:UpdateWeaponHidden()
	T(avatar.outfit.visibility:HasHider("weapon"))["=="](false)
	T(avatar.player_hidden)["=="](false)
	player.weapon_holder = nil
	avatar.outfit:Remove()
	avatar.outfit = nil
	player:Remove()
end)

T.Test("the camera weapon hides the player", function()
	import("lua/weapons.lua")
	local instance = Entity.New{prefab = {Path = "weapon_camera"}}
	T(instance.weapon:IsHidesPlayer())["=="](true)
	instance:Remove()
	local pistol = Entity.New{prefab = {Path = "weapon_pistol"}}
	T(pistol.weapon:IsHidesPlayer())["=="](false)
	pistol:Remove()
end)
