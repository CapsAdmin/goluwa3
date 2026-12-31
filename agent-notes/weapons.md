# Weapons and equipment

A weapon is a prefab whose root has the `weapon` component plus a `script` with its behaviour, registered with `weapons.Register` (`addons/game/lua/weapons.lua`; definitions in `lua/weapons/*.lua` of each addon). A held weapon is a child of an entity with `weapon_holder`; without a holder it is a dynamic prop that can be picked up with use.

## Places

- A held weapon is stowed (`Equipped == ""`, hidden) or equipped in a place: `right`, `left`, or a body mount named by its `Mount` (`chest`, the flashlight). `Equipped` replicates and decides the socket the model attaches to (`grip_r`, `grip_l`, `chest`, see [characters.md](characters.md)).
- `TwoHanded` weapons are equipped `right` and occupy the left hand too; `Offhand` ones only go `left`. `weapon:CanEquip(place)` is the rule, `GetDefaultPlace()` where a given or picked up weapon goes.
- `holder:Equip(weapon, place)` is the only way to change places; it stows, swaps or remembers what was displaced. `OnWeaponEquip` / `OnWeaponHolster` fire on the weapon whenever it enters or leaves a place.
- `Sheath` (a socket name) makes an equipped weapon rest there until it is `Drawn` (replicated, `weapon:SetDrawn`); it returns to the sheath after `SheathDelay`. A sheathed weapon does not pose the arms.
- `Stance` picks the Source gait clips the holder plays.

## Model replacements

`model_replacements.Register(key, {Game, Path, Position, Rotation, Scale})` (`addons/game/lua/model_replacements.lua`) lets mounted game content stand in for a built-in placeholder node (`replacement`) of a weapon with `Replacement = key`. The placeholder must match the real model's size and orientation, because markers (`blade_base`/`blade_tip`), hold offset and world size are shared: fit the real model with `Scale`/`Rotation`/`Position`, never by moving the markers. It is applied on construction and again on `SourceGameMounted`, so mount order does not matter.

Half-Life 2 weapons use `hl2.HeldModel(key, path, barrel)` (`addons/hl2/lua/hl2.lua`) instead of typed numbers: every `w_` model has a `ValveBiped.Bip01_R_Hand` bone, and the entry's `Fit` (run once when the game is mounted) places the model by it. With `barrel` (`hl2.FORWARD_Z`/`BACKWARD_Z`, which way the model's barrel points) the gun stays on the aim and the hand takes the turn that is left (`HandTurn`, read through `weapon:GetHandTurn()`); without it the model is turned to the hand (melee, thrown).

## Attributes, stats and rolls

`weapon.Attributes` (damage type names) and `weapon.Statuses` (status names from jrpg) extend a weapon's single base damage type. `weapon:GetDamageScale()` is the factor every damage dealer multiplies by. Rarity, bonuses and names come from a roll: `weapons.Spawn(name, pos, rot, roll)` / `holder:Give(name, roll)` take an explicit one, otherwise the authority fires `RollWeapon` for a `Rollable` weapon and jrpg answers it (`lua/jrpg/weapon_stats.lua`, see [jrpg.md](jrpg.md)).

## Buttons

The holder thinks every equipped weapon on the authority with the buttons `holder:GetButtons(weapon)` assigns (alone in the hands: primary and secondary mouse buttons; dual wielding: the left mouse button is the primary of the right hand and the right one that of the left; a `Shield` is always the right mouse button; a mount: `ATTACK3`, which is F). A weapon with `Tertiary` takes `ATTACK3` while it is in a hand, so the flashlight does not get it (`IsTertiaryDown`, `WasTertiaryPressed`). HUDs use the same function. Weapons that read buttons themselves use `weapon:IsPrimaryDown(cmd)`, `WasPrimaryPressed`, `IsSecondaryDown`, `WasSecondaryPressed`, never `BUTTON.ATTACK1/2`, so they work in either hand. Returning `false` from `OnWeaponPrimary`/`OnWeaponSecondary` means nothing fired (no shot counter, no recoil); a number is the delay before that button fires again. A weapon with `ScrollInput` gets the mouse wheel as `cmd.scroll` (like holding a prop) instead of it switching weapons.

## Ammo

`AmmoType` names a reserve on the holder (`holder:GetAmmo/GiveAmmo/TakeAmmo`); `ClipSize > 0` adds a clip that reloads from the reserve (`ReloadIncrement` for shotgun style). The `weapon` component gates firing and reloading; scripts spend ammo themselves with `TakePrimaryAmmo`/`TakeSecondaryAmmo` on the authority. `sv_infinite_ammo` makes reserves infinite (clips still empty).

`weapon:StartReload` plays the action `weapon:GetReloadAnimation()` names (`lua/animations/reload.lua`) for as long as the reload takes; stopping a reload or putting the weapon away rewinds it.

## Half-Life 2 melee

The crowbar and stunstick run the melee script of the jrpg weapons (`weapon_melee`, see [jrpg.md](jrpg.md)), which is why the `hl2` addon depends on `jrpg`. Their movesets are `addons/hl2/lua/hl2_movesets/*.lua`, registered as `hl2_crowbar` and `hl2_stunstick` so that the move editor finds `weapon_<moveset>`. `hl2_melee.Nodes` puts the real model into the nodes the script needs (`sword`, `grip_shift`, `blade_base`, `blade_tip`) and leans it so its tip points along the blade; `Tip` is the end of the model as `hl2.HeldModel` places it. There is no `blade_energy` part, so nothing glows. The stunstick always carries the `lightning` attribute, which gives it its arcs, trail and shock. `SwingSounds`, `HitSounds` and `FleshSounds` of the script are the Half-Life 2 ones, heard instead of the whoosh, the steel and the crackle of the element (a hit pitch of 0 silences those). The `Effects` of their moves are silent as well, only guards still sound like those of every blade.

They are `Automatic` with `Hold = "light"`: holding the button goes through the combo. A hold alone queues too late for swings under about 0.4 s. The `motion` of a move must not end closer than about 1.1 m: bodies touch at 0.96 m, and a move that wants to go closer takes the victim for a wall and rewinds before its hit.

## Bullets and effects

- `bullets.Fire{...}` (`lua/bullets.lua`) traces pellets, deals damage and pushes bodies on the authority and plays effects wherever it runs, so a predicting client calls it from `OnWeaponPredictPrimary` too. Without `Weapon` (turrets, creatures) it fires from `Origin` with no muzzle flash, damage unscaled, and the effects go out as the replicated `weapon_effects.Shot`.
- `weapon_effects` holds muzzle flashes (`RegisterMuzzle`, `MuzzleFlash`), tracers, impacts and bullet holes; impact sounds come from the sound profiles (see [audio.md](audio.md)).
- Explosions: `explosions.Blast{...}` for damage and impulse, `grenade_effects.Explode`/`ExplodeSmall` for the look.

## Selection and inventory

- A `usercmd` carries `select` / `select_left` (indices into `holder:GetWeapons()`, or `usercmd.SELECT_EMPTY`). Only the authority applies them and `Equipped` replicates back, so server and client cannot disagree about what is selected. `player_input` maps number keys, the wheel and left alt (left hand) onto them.
- A player's weapons are their saved inventory (`lua/player_inventory.lua`, `data/players/<id>.inventory.lua`: each weapon's name, roll and where it is equipped). `player_inventory.Restore(player)` builds them on joining, respawning, `revive` and the single player start, from the save or, with none, from `weapons.Loadout`; from then on the holder's `WeaponsChanged` (give, pickup, drop, equip) writes it once a frame on the authority. Death removes the weapons, not the save. `reset_inventory` deletes it and gives the loadout again. NPCs are never saved. A rolled weapon keeps its roll in `weapon.Roll` (set by the jrpg roller) so it is made the same again.
- `~` toggles the inventory menu: model in `lua/inventory_menu.lua`, panel in `lua/inventory_ui.lua`, camera in `autorun/render_3d/inventory_camera.lua`. The panel on the right is about the weapon of the chosen place: bars and combos from `weapons.Guide` if there is one, clicking a combo has the character do it while the camera steps aside. What is drawn where these panels are has to check `inventory_menu.IsOpen()`. The player equips through the command path, other party members through `holder:Equip` on the authority.

## Posing

Drivers pose `holder:GetPosedWeapon("right")` and `("left")` (equipped weapons with `PoseArms`). A left hand weapon mirrors the right hand hold, a two handed one puts the left hand on its `SupportGrip`. The aim and ik are described in [characters.md](characters.md).

A left hand weapon with `Shield` (and `PoseArms = false`) is carried by `aim_pose.SolveShield`: hand and rotation come from `ShieldLowered` and `ShieldRaised` in the space of the body, blended by the `block` state, so its tip points down whatever the animation does with the arm. While it is raised the body stands braced behind it, and a hit that any guard takes plays `guard_hit` (`pose:PlayGuardHit`), which pushes the body and the shield in; both are numbers in `lua/guard_pose.lua`. It lets go while the whole body is animated (rolls, seats, swimming) or an action needs the left hand.

## Grabbing

`lua/grab.lua` latches one character onto another: `grab.Latch(grabber, victim, opts)` and `grab.Release(victim, velocity)`. The victim becomes kinematic and collisionless (like a seat) and plays the `held` state. A move drives the hold from keyframe tracks (`carry`, `grip`, `impale`, `attach`; see `keyframes.lua` and [jrpg.md](jrpg.md)), solved from two snapshotted victim bones so any size of victim lands on the same hold. Only the authority latches.

Rules the latch relies on:

- The drawn victim is built on the grabber's drawn frame (`grab.GetBaseFrame(grabber, true)`), the physics placement (`LATCH:Step`) on the physics transform; never mix the two frames.
- The victim is kept out of world geometry by a sweep from the grabber (whose capsule is always clear) toward the victim (`LATCH:Constrain`); the physics step and the render frame each constrain their own wanted frame.
- A skewered victim (`impale` keys) takes only its place along the blade from the keys. Its rotation is its own (`LATCH.Skewer`, and `DrawnSkewer` for the drawn frame): the blade enters the chest along the direction the victim was stabbed from and stays locked to that axis of the body, which can only swing around the blade until the legs hang down. The `carry` rotation is for grips by hand.
- An npc hangs limp in a hold (`ragdoll:IsKnockoutPosed`), and `grab.Release` throws it from the drawn placement, tilt and pose it was held in. A victim that dies in a hold stays in it, its corpse is launched by the release (`ragdoll:IsLaunchDelayed`).
- Throw velocity comes from the keyed motion (`keyframes.EvaluateVictimVelocity`) plus `Throw`, never from measured motion, since the grabber's frame updates per rendered frame.
- `keyframes.EvaluateBody/EvaluateCarry/EvaluateVictim` are pure functions of (move, phase, victim bones), the base for previews.

## Canceling and interrupting a move

`move_runner:Rewind()` cancels the running move (no more events, body and action clock played back to where the move began; the listener gets `OnMoveCanceled`). The runner rewinds by itself when a driven move is blocked by a wall, and melee rewinds when every victim blocked or a swing struck only the world (the ground does not stop a move with a `slam` effect, a wall does). A new flinch or stun during a move interrupts it at once (`OnMoveInterrupted`). Guard results reach the attacker as `info.Block` (`parry`, `block`, `broken`).

## Previewing a move

`lua/jrpg/move_preview.lua`: `move_preview.Start(grabber, victim, move)`, `:SetPhase(f)`, `:Stop()` pose two real characters at phase `f` of a move without simulating it (the throw is not simulated). Call `SetPhase` every frame you want the pose held; a scrubbing harness then needs no waiting for clocks.

## Weapon cameras

A weapon in the right hand can take over the view through `lua/weapon_camera.lua`, a `camera_modes` mode below the seat camera (off with `cl_weapon_camera 0`). Its entity answers `HasWeaponCamera(holder)` with true, `OnWeaponCamera(view, holder, dt)` by editing the view in place (Position, Rotation, FOV, NearZ, FirstPerson false to draw the body) and `OnWeaponCameraDisabled` to drop its smoothing. The mouse keeps aiming as in first person (`AddMouse` returns false). The fishing rod's camera sits over the left shoulder; reeled in it leans towards the rod's screen, cast it turns a little towards the hook (a hint, the mouse still aims) and narrows with its distance, and whatever it looks at the holder's chest is kept inside the frame (`KeepHolderInView`) (tuning on `fishing_rod`: `CameraOffset`, `CameraFocus`, `CameraZoom`, ...).
