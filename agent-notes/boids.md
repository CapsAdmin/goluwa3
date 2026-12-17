# Boids (Crysis animals)

The `boids` addon (depends on `game` and `crysis_loader`) registers the small ambient animals of Crysis as npc kinds: walking (chicken, turtle, crab, plover), hopping (frog), flying (bird: terns, finches, butterflies) and swimming (fish). They are ordinary kinematic npcs (see [navigation-and-npcs.md](navigation-and-npcs.md), Kinematic npcs); this addon only holds their definitions, their Crysis sounds and the mapping from Crysis level entities. The movement started as ports of CryEngine's boids (`local_stuff/CRYENGINE/Code/GameSDK/GameDll/Boids/`: `ChickenBoids.cpp`, `BoidBird.cpp`, `BoidFish.cpp`, `FrogBoids.cpp`, `BoidObject.cpp`); the Crysis Lua scripts and `Libs/EntityArchetypes/Animals.xml` hold the parameters.

## Pieces

- `lua/boids.lua`: `boids.Register(name, info)` (a `npcs.Register` with a `Motor`, feeling caps, Crysis model, speeds, flocking factors, hitbox, and `Sounds` naming Crysis FMOD events for `Idle`, `Scared`, `Die`), `boids.Spawn(kind, position, count, radius, settings)` (an entity with an `npc_spawner`) and the console command `boids_spawn <kind>[,count]` (spawns where the camera looks). `npc_spawn <kind>` spawns single animals.
- Crysis levels: a definition's `CryClass` claims the level's flock entities through the `CryEntity` event (see [crysis.md](crysis.md)) and turns them into spawners. `Settings` comes from the flock archetype (`boids.SettingsFromCryProperties`), so one kind covers every Crysis variant (the bird kind is terns, finches and butterflies). Animals with the same model are one herd.
- Sounds: `boids.CrysisSounds` resolves the FMOD events into `npc_sounds` sets on first use (the first lookup parses the FMOD project, which needs the game mounted); level loading resolves them up front. Played at `SoundLevel` (dB SPL at 1 m) times the event's volume.
- Tests: `luajit glw test boids/`.

## Rules

- Ground kinds with a measured `ClipSpeed` (the walk clip's ground speed at rate 1, from the planted feet) match their feet; other kinds use CryEngine's rate, `((speed - min) / (max - min) * 0.6 + 0.4) * AnimSpeed`. Crysis animal clips have no root motion.
- Model forward is -Z (`orientation.FORWARD_VECTOR`).
- Crysis boids were client only; spawners only spawn where `RENDER_3D` is set and the animals have no `network` component.
- All animals have full fear; whether they react depends on what they sense and how far away it is. Birds scatter from gunshots far away, turtles freeze (`FearResponse = "freeze"`), the rest flee.
