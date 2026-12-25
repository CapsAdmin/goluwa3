# Characters: pose, skeleton and attachments

Players and npcs share one character, built from components in `addons/game/lua/components/` and modules in `addons/game/lua/`. `character_movement` consumes a `usercmd` from a controller (`player_controller`, `ai_controller`; `character_movement.RegisterController` adds more). Looks follow the same split.

```
usercmd -> character_movement (body yaw, velocity, grounded, crouch)
        -> character_pose     (replicated aim, crouch, actions, counters; derived pitch, speeds)
        -> a driver writes the biped armature (source_pose or procedural_pose)
        -> attachment_points  (named sockets on the armature)
        -> weapons attach to a socket, never to a raw bone
```

Tests live in `addons/game/tests/entities/` (`character_pose.lua`, `aim_pose.lua`, `leg_pose.lua`, `ragdoll.lua`, `keyframes.lua`, `grab.lua`, `character_scale.lua`, `pose_variation.lua`, `rig_profiles.lua`, ...), run with `luajit glw test addons/game/tests/entities/<file>.lua`. The physics debug (`N`) draws every ragdoll part, joint and movement capsule and picks bodies the way weapons do (`damage.Sweep`), see [physics.md](physics.md).

## Module map

- `character_movement` (component): Source style movement on a capsule, ground check, steps, crouch, scale, impact damage, and the drive APIs moves use. See the character section of [physics.md](physics.md).
- `character_pose` (component): state only, on every character, so drivers and `weapon_holder` never look at a controller. Replicates view/aim, crouch, holding, blocking, the current actions and the `Shots`/`Hits` counters; derives pitch, crouch alpha and speeds every frame.
- `lua/character_state.lua` `Get(character, out)`: what a character is doing in plain terms (speed in m/s, on_ground, crouching, swimming, flying, health, the prefab of the drawn right-hand weapon, the Source model's sequence), for code that reacts to a character without reading its components; pac3's events use it.
- `lua/animations.lua` + `lua/animations/*.lua`: animation definitions (actions, states, impulses) with optional layers (aim, torso, bone keys, body transform, view).
- `lua/keyframes.lua`, `lua/movesets.lua`, `move_runner` (component): keyed moves and the runner that plays them; data format and editor in [jrpg.md](jrpg.md).
- Drivers: `source_pose` (plays Source sequences on the entity's `animator`, applies aim, leg ik and ragdoll) and `procedural_pose` (the eye body of the default outfit, `lua/eye_pose.lua`, computed headless). A driver sets `pose.driver` so only one writes the armature.
- `lua/aim_pose.lua`: aim and arm ik as pure functions over bone matrices, tested without a rig.
- `lua/leg_pose.lua`: foot ik onto the ground for Source rigs and multi-legged rigs (`LegRig`, see [navigation-and-npcs.md](navigation-and-npcs.md)).
- `lua/biped.lua`, `lua/rig_profiles.lua`: the in-engine biped skeleton, socket profiles, ragdoll profiles and the mapping from Source 1 / Source 2 rigs.
- `attachment_points` (component): sockets on the armature.
- `lua/pose_variation.lua`: per character rate, sway, lean and gait phase.
- `lua/faces.lua`: flex expressions on Source rigs.
- `ragdoll`, `ragdoll_part` (components), `lua/knockout_pose.lua`, `lua/getup_pose.lua`, `lua/model_profile.lua`: body parts, limpness, death and knockouts.
- `player_avatar` (component): the player's outfit, first person hiding and the head camera.
- Outfits (`addons/game/lua/outfit.lua`) are the prefabs under `outfits/`: `outfits/default` (the eye), `outfits/source/<model>` and `outfits/alyx/<model>` (one built in per Source player model, `outfit_source.lua`, marked `info.Source` so it is sized with the character and the view can follow its eyes), `outfits/pac3/...` (converted pac3 outfits) and `outfits/custom/<name>` (the player's own, saved, `local_only`). Built in ones are read only: `outfit.Copy(name)` makes a custom copy, `outfit.Wear(name)` puts one on, `outfit.Delete(name)` removes a custom one. The Outfit window is the asset browser opened on `prefabs/outfits/` with Wear, Edit, Copy and edit and Delete; the Outfit editor is the editor opened on the worn outfit (`addons/game/lua/autorun/render_3d/outfit_program.lua`).
- `lua/character_scale.lua`: `Get(entity)` reads a character's scale where its movement may be missing (clients have no movement for npcs or remote players).

## Commands, view and aim

A `usercmd` carries `view` (the head: camera rotation, body yaw, walking direction, pose pitch) and `aim` (where the character points: weapons, use, tools, crosshair). With aim slack (`cl_aim_slack`) first person aim is a cursor inside a circle and only movement past it turns the view; elsewhere `aim` equals `view`. A controller that writes `cmd.view` must write `cmd.aim` too. `pose.pitch` is the head relative to the body, `pose.aim` the aim relative to the body: torso and head follow the pitch, arms and weapon follow the aim.

`character_movement:SetBodyYaw` snaps the body yaw without physics interpolation; `player_input` applies it every frame so things attached to the body do not jitter against the camera.

## Replication rule for pose state

Pose state that must match between server and clients is either a pure function of state every machine has, or the server replicates the one input that is not. The per character seed is hashed from the network owner or id; noise and rate drift are functions of the seed and `system.GetGameTime()`; leans are computed where the character is simulated and replicated; the gait phase comes from a replicated odometer (`character_movement.distance` -> `character_pose.Distance`) that `source_pose` feeds to `animator:SyncCycle`. Fire and hit reactions start from the replicated counters, so they need no extra packets. Add new pose inputs by the same rule, never from `math.random` or local frame time.

## Animations

- Kinds: `action` (timed one-shot, `pose:PlayAction(name, duration)`, replicated), `state` (held, `pose:SetState(name, arg)`, replicated), `impulse` (set by a counter, decays). States and impulses that every client can derive itself are started every frame with `pose:EnableState` / `pose:Trigger` and do not replicate. Query with `pose:IsPlaying`, `GetWeight`, `GetActiveAction` (skips `Passive` actions).
- A definition can make itself the Source base sequence (`Sequence`) and add layers that `source_pose` runs after the aim: `AimKeys`/`Aim`, `Torso`, `BoneKeys` (data, `lua/bone_keys.lua`) / `Bones` (code), `Body` (transform override), `View` (first person camera). Layer functions live at module level, never create closures in them.
- Keys (`animations.SampleKeys`) are `{t, values..., ease = ...}` rows; `AimKeys`, `TorsoKeys`, `HandKeys`, `PelvisKeys`, `HeadKeys` and `BoneKeys` all sample this way. Pelvis keys move everything above the feet and leg ik re-plants the feet, so do not set `Locomotion = false` on an action that moves the body. An action with a `Group` replaces the running action of that group instead of stacking.
- An action with a `Layer` (`{Clip, Keys}`) plays a Source clip on the upper body only, or adds a delta clip such as a gmod gesture (`animator:SetLayer`), the weapon hold fades out by its weight and the weapon follows the hand. In first person the layer starts at the upper back instead of the waist, or a body that bends over puts its collar in the view. Bodies without the clip use the action's `HandKeys`/`OffhandKeys`. `Repeat` is about how many seconds one round takes in an action that repeats until it ends (shotgun shells).
- Gait clips come from the right hand weapon's `Stance`. `source_pose` picks walk/run/sprint from the measured ground speed (so remote clients agree without extra state) and sets the playback rate from the speed the clip itself reports (`clip:GetGroundSpeed`), so clips need no per clip tuning.
- Swimming: `character_pose.swimming` mirrors `character_movement:IsSwimming()` and makes the pose neither airborne (no air state, no landing) nor grounded (no foot ik, no ground lean). `source_pose` then plays `swim_idle_<stance>` / `swimming_<stance>` (falling back to `_all`), phase locked to the odometer like the ground gaits; `character_movement` advances `distance` by the full 3D speed while swimming, so swimming straight up still strokes. One-shot actions still play over it.
- `lua/body_pose.lua` `Apply(bones, frame, weight, pose)` poses a whole body over what the rig is in from a few numbers: pelvis, spine, head, arms and where the feet go (offsets, or places over the ground with `absolute`). It is for rigs with human legs and is used by the stumbles, the landing and `lua/animations/footwork.lua` (skid, slide, take-off, the legs in the air). Move the body with its feet attached and solve them last: the leg solver measures the bones, so a foot that was moved away before tears off.
- Footwork: `character_movement` decides, `character_pose` replicates it as states and the poses read the local ground speeds. `skid` is a sharp turn at speed, where the feet brake along the old way before the character runs off. `slide` is crouch without a direction at speed, pressed or held out of a jump, and ends crouched. With a direction the same is a `roll`, which turns once. Their speeds are multiples of `RollSpeed`, which follows the size of a character but not its pace, so npcs that stroll never skid.
- `character_movement:StartStep(x, z)` is a quick upright step (state `step`), `CanStep` says whether the feet are ready. Nothing in the base game starts one, the jrpg does.
- Wall jumps (`autorun/bhop.lua`): a wall that would be reached within the tick is moved up to and left in the next tick, so the gap it turns around at depends neither on speed nor on tick rate. `character_pose.Footing` is the normal of the surface landed on next, predicted a short time ahead. `lua/footing_pose.lua` turns the body so its feet meet it, and the air tilt and the look are taken relative to that. `character_pose:Bounce` replicates the contact, plays the landing and the take-off, and fires the `land` and `foot` impacts on the wall. Off something that can move it is an exchange of momentum by the two masses (`get_share`): a character is pushed, a prop gets an impulse, both by the authority only. What is much lighter than the character is left to the solver.
- Shoves: a character that gains speed from something movable that touched it (`character_movement:OnCollisionEnter`), or gets one from `Shove`, goes to `TakeShove`: it brakes with its feet in the `skid` state, or is knocked down when it leaves faster than `SHOVE_KNOCKDOWN`. `Push` alone changes the velocity without a reaction (melee has its own).
- A jump leaves the ground at once. The squat and the push are shown by the pose while the body already rises (`takeoff`): the hips are held back and the pushing foot stays where it was.
- Hit reactions: damage plays the `flinch` action with the hit part, direction and strength (`lua/animations/stagger.lua`), which kicks the hit limb. `stagger` is the stunning version: `lua/stumble_pose.lua` poses one of four fixed stumbles (`back`, `forward`, `left`, `right`, by the largest part of the push in the space of the character) over whatever the rig stands in. Its keys are in seconds, meters and radians, `left` is mirrored from `right`, and the feet are steps that stay planted while the body travels, so whoever plays it has to move the character by the length of the action direction along `stumble_pose.GetTravel`. It runs on rigs with human legs (`Mirror` or `LegIK`), other creatures play one of `CreatureSequences`. `Stun = true` makes `pose:IsStunned()` true: no movement, no melee, npcs neither move nor fight.

## Moves

A moveset is plain data registered with `movesets.Register(name, def, path)`. `move_runner` plays one move at a time: `Begin` focuses the target and plays the pose action, `Step` samples the move's `motion` into `character_movement:Drive` and calls `listener:OnMoveEvent` for each event on the authority. What an event does, queueing and chaining belong to the listener (`weapon_melee`, `ai_controller`). Moves with `Clips` play Source sequences (creatures take their whole animation from them). Canceling, rewinding and grabbing are described in [weapons.md](weapons.md).

Movement hooks moves use, all on `character_movement`:

- `Drive(position, vertical)` (call every tick) sets the velocity that reaches a body centre in one tick, overriding input.
- `Push(velocity)` knocks the body (waits out a freeze), `Hang(seconds)` holds a juggle at its apex, `Lunge(direction, distance, delay, duration)` overrides movement over a speed curve.
- `IgnoreImpacts()` suspends fall and impact damage until the body is back on the ground undriven; drives, melee hits and throws set it. Impact damage measures what physics took from the commanded velocity, so a drive stopping against a wall is not a collision.
- Rest pose: `character_pose:SetRestPose(true)` (local, not replicated; the editor's `OPTIONS > T-pose` sets it on the local player) stops the drivers: `source_pose` puts its animator at rest (`animator:SetRest`, the bind pose, no sequence, bone overrides cleared) and copies the rig to the armature, `procedural_pose` holds the pose it is in. A limp or knocked out ragdoll is not held.
- Hitstop: `character_pose:Freeze(seconds, clock)` holds the drawing at the render level (`transform:SetFrozen`, `Rig:SetHeld`) and, with `clock`, the animation time (`pose:GetTimeScale()`, use it instead of `animation_speed`). Npc bodies are held still; a player's body never is, since the owner learns of a freeze a round trip late and would mispredict.
- `character_pose:PredictAction` starts an action locally and adopts the server's matching one when it arrives, so the owner sees its own swings without the round trip.

## Aim, arms and legs

- The pose pitch is shared over the spine joints, neck and head (`aim_pose.Shares`). With a posed weapon the arms get two bone ik to the weapon grip (`ArmReach` along the aim plus the weapon's `HoldOffset`), the left arm to `SupportGrip` for two handed weapons; `HoldFromHead` holds from the head bone instead. `PoseArms = false` leaves the arms to the animation. `weapon_holder:GetPosedWeapon(place)` is what pose code reads.
- Running with a weapon that has a `Carry` (`lua/carry_pose.lua`, the jrpg ones are in `lua/jrpg/carries.lua`) takes it from the guard to where it is carried: the pose state `carry`, wanted by `source_pose:UpdateCarry` from run speed on when moving forward, through jumps, not while crouching, rolling, blocking or in an action, and in first person only at a sprint. The gait clips are then those of free arms, the torso twists through `body_pose`, a spring has the end of the weapon stay behind, and a weapon in the left hand mirrors it. `animator:SetGrip` closes the fingers with those of another clip, since the free arms have open hands.
- A weapon's origin is the centre of the gripping hand. The ik puts the palm centre (`aim_pose.PalmOffset`) on the target and turns the hand to the aim, so the armature's grip socket points where the character aims.
- `Holster` weapons are held lowered until fired (`ready` state, `aim_pose.GetHoldAim`). Switching weapons blends the old arm solve into the new one.
- `source_pose` writes the aimed bones back into the animator rig as model space overrides and clears its own overrides before reading the bones each frame, otherwise rotations accumulate.
- `Quat:Lerp` mutates its receiver; use `GetLerped` for a new value.
- Leg ik (`source_pose:UpdateLegs`, `leg_pose.Apply`): a ray per foot, ground height smoothed in world space (not relative to the capsule, which steps up ledges), pelvis moved to the feet's ground, two bone ik per leg with the knee kept near forward, feet tilted to the surface. Horizontal foot planting is not locked. `source_pose:UpdateGroundSink` sinks the rig by the gap between the capsule and the ground.

## Skeleton, rigs and sockets

- The biped (`lua/biped.lua`, `armature` skeleton `biped`) only exists where something drives it (client side, rendering) and for humanoids; creatures just animate their model.
- Pose code works in canonical Source 1 bone frames. `rig_profiles` maps other rigs (Source 2 / Alyx) by bone names and `biped.ReadBones`/`GetBone`/`WriteBone` convert frames; never read a rig with `rig:GetBone(name)` using a Source name. Models can lack biped bones: go through `biped.HasBone` and `biped.ReadBones`, which substitute the parent's matrix.
- Source 2 humanoids have no gmod sequences, so `source_pose:AddDonorClips` retargets a gmod player model's clips onto them (`animation_retarget`) relative to a neutral reference stance of the rig rather than bind to bind (the two skeletons' shoulder rests differ).
- `transform.Attachment` first names a bone or Source attachment of the direct parent's animated model (`animator:GetBoneMatrix`), and only when that has none of that name a bone or socket of the armature up the parents: a part on `ValveBiped.Bip01_Head1` of a player's model works under the avatar's armature; when neither has it, a bone of the nearest animated model further up the parents is used, in that model's space, so a node can be under plain grouping entities and still sit on the model's bone; the MDL loader reads attachments into `skeleton.Attachments` (lowercased name -> bone and bone-space matrix).
- A model added from the editor's Add menu goes on the `head` socket. One that is made to be worn there is fitted (`part_presets.Fit`): the `GetModelWornFit` event gives what a model is worn on and how it is turned and moved on a head that faces forward with y up, and the editor turns that into the head's frame by the `mouth` socket's rotation (`armature:GetSocketRotation`). The source loader answers for a model with a `bip_head` or `ValveBiped.Bip01_Head1` bone (`autorun/worn_fit.lua`), from the bone as the model is drawn (`mdl.GetSingleBone`, `mdl.LoadDrawnSkeleton`); an item on another bone (`prp_helmet`, a soldier's) is left at the head's origin.
- Sockets (`armature:SetSocket(name, bone, offset, rotation)`) work like bones for `transform.Attachment`. `attachment_points` applies a profile from `biped.SocketProfiles` when the armature is built (`SocketProfile` on the driver). Per-model offsets go into a profile. Facing sockets (`chest`, `mouth`) look along -z with y up.
- `source_pose` profiles: `creature` and `gmod_player`. `OwnsArmature` puts the armature on the component's own entity (npcs), otherwise it belongs to an ancestor (the player).

## First person and the head camera

- In first person the outfit stays shown and only its head is `ViewHidden` (still in reflections and shadows). Source outfits hide the primitives weighted to the head bone (`player_avatar:ApplyFirstPerson`). `HidesPlayer` weapons (the camera) hide the whole outfit while held in first person.
- Head camera (`cl_outfit_head_camera` and related pvars, set in the Pvars window): with a Source outfit that has eyeballs, `player_avatar` measures the rig's eye position against the capsule eye point and writes it into the command's `head`. Gameplay (weapon origins, use, teleport, npc sight) reads `character_movement:GetViewOffset()` (eye offset plus the clamped command head); placing the capsule from an eye position uses `GetEyeOffset()`. The camera itself runs `player_avatar:UpdateHeadOffset` in `OnLateUpdate`, after the rig is posed, so the first person view sits on the current frame's eyes. Dead or limp characters have no head camera.

## Scale

`character_movement:SetScale(s)` multiplies every stored length, speed and the character's gravity (so a jump is as high relative to the body and lasts as long), the mass by `s^3`, and rebuilds the capsule and ragdoll parts. Players get `sv_player_scale` times the level scale (`autorun/level_player_scale.lua`); server and clients must agree or prediction drifts. Npcs get it from `npcs.Spawn`. The rig stays in unscaled model space: whatever reads rig bones as owner space multiplies translations by the scale and whatever writes them back divides. `character_pose` divides speeds by it so animation thresholds stay in Source terms.

## Ragdoll and body parts

- Every character with a `ragdoll` component has one capsule body per part of its profile (`biped.Profiles`: `humanoid`, `eye`; `model` for creatures, built from the model's `physics.ragdoll` by `lua/model_profile.lua`). Parts have a `Role` (`head`, `torso`, `limb`); use `ragdoll:FindPart(role)` instead of asking whether a character is a biped or a creature.
- Alive, parts are kinematic, follow the animated rig every physics tick and never push anything; they exist for traces. `damage.Sweep` skips the movement capsule of characters with parts, `damage.GetVictim` returns the character and the part's damage multiplier, and `TraceOwner` keeps a character's own traces off its parts.
- A part is fixed to its bone by a frame computed once from the rig (`BuildFrames`): alive the part is `frame * bone`, limp the bone is written back as `part * frame^-1` (`DriveRig`). Nothing is sampled at the moment of death. Drive kinematic parts through their entity's `transform` and pass copies (`transform:SetPosition` keeps the reference).
- Limpness: each part has a limpness 0..1 from its sources (hits, physgun hold, death, knockdown) and is dynamic and jointed to its parent while it has any; a child is never less limp than its parent. A dynamic part is steered toward the pose only through angular velocity; translation is left to physics. When the root is limp the whole body is: movement and weapons ignore the command, the capsule follows the root, and after settling the character blends back up.
- Muscle tone is a property of the joints (`joint:SetSpring` toward the built pose, see [physics.md](physics.md)), not a drive on the bodies, so it injects no momentum. Joint limits are measured from the pose the joint was built in.
- `ragdoll:Knockdown(velocity, source)` throws the whole body; flung limbs are posed to trail the travel. `ragdoll:Grab`/`Ungrab` are the physgun's.
- Box ragdoll (`BoxRagdoll`, npcs), for a knockout, a death or a physgun grab, needs no animations and works the same for every skeleton:
  - Flight: one sphere at the body's middle carries the character and tumbles, head going with the push, at the rate that has it come down lying (`GetTumble`); `knockout_pose.lua` springs the limbs from the motion, starting from the pose the rig was drawn in.
  - Landing (`HasBoxLanded`, `LandBox`): as soon as any part would touch the ground or a wall it becomes the part ragdoll (`landed`) in that exact pose and with that motion, dead or alive. Another knockdown throws those parts (`ThrowParts`).
  - Getting up (`StandUp`): once it lies still the character stands where the body lies, turned the shortest way, and `getup_pose.lua` takes the rig from how it was last drawn to its animated pose with a hop. The `getup` action keeps it from acting meanwhile. The pose is worked out from what was drawn, so clients do it on their own when `Limp` turns off.
  - A box shaped body has no friction unless given some: set `Friction` on the floor of a scratch scene, or bodies slide as on ice.
- Corpses: jointed limbs keep a slow residual motion below any sleep threshold, so the ragdoll puts all its parts to sleep itself once they have stopped drifting (`UpdateRest`). The cost of a corpse is its awake time in the solver.
- Parts are authority only until they go dynamic; then they get a `network` component and `ragdoll_part` replicates which character and group they belong to, so a client's `ragdoll:HasLimp()` and `IsPartLimp(name)` work.
- Limitations: players always use the humanoid hitbox profile (the server does not know the outfit), and there is no lag compensation.

## Seats

The replicated `character_pose.Seat` puts a character on a `seat` component; see [vehicles.md](vehicles.md).
