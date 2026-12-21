# Ground Crack studio harness

Plays Ground Crack over a grid of floors in Studio and measures each crack from a fixed camera, so a change to
`ground_crack/` can be checked in one run. Each cell is played alone in the workspace with shadows off, and three
shots are taken in gray: before the emit, while the crack is open, and after it has healed. A cell passes when:

- **played**: the crack's footprint changed by at least 0.1 gray levels on average while it was open (a refused
  crack measures 0);
- **away**: everything outside the footprint changed by at most 0.3 levels on average, with at most 0.2% of its pixels
  off by more than 6 levels (a floor's pattern, studs or Textures that jump show here);
- **heal**: the whole frame came back to within the same limits;
- **hidden**: exactly the floors the cell names were hidden while it played (which floors a crack landed on);
- **tiling**: the cut copy of each hidden block floor covers its top with no gaps and no two plain parts overlapping;
- **solid**: every part's CanCollide and CanQuery are, once the crack has healed, what they were before it (a crack
  with Collide on turns the floor's own collision off while it shows; the column also counts the floors it walked);
- no warning was logged, or, for a cell that expects a refusal, the warning names what it should.

A `known` cell is a limit the harness only reports.

## Files

- `place.luau` (lune) writes a place holding forge-vfx, Ground Crack from this checkout and the harness modules.
- `scenarios.luau` builds the cells: one floor setup each, with a tagged attachment over it and what it expects.
- `run.luau` plays them, measures them and makes the report. `capture.luau` takes and compares the shots.

## Run it

1. Build forge-vfx from the vfx-forge checkout, then the place, from this repo's root:

   ```sh
   (cd ../vfx-forge && mise exec -- rojo-build-noalias pkg/forge-vfx/default.project.json -o /tmp/forgevfx.rbxm)
   mise exec -- lune run ground_crack/tests/studio/place /tmp/forgevfx.rbxm /tmp/ground-crack-harness.rbxl
   ```

2. Open the place in Studio (signed in, so CaptureService works) and run in the command bar:

   ```luau
   _G.gc = require(game.ServerStorage.GroundCrackHarness.run).grid()
   ```

   The grid plays on its own thread, ten to twenty seconds a cell. When `_G.gc.report` is set, print it:

   ```luau
   print(_G.gc.report)
   ```

   `grid({ "studs", "street" })` plays only the cells named. A second argument, a URL such as
   `"http://127.0.0.1:8978"`, posts each shot there as a PGM (`<cell>_before.pgm`, `_during`, `_after`) for a look
   outside Studio; any server that saves a POST body will do.

3. To check a place's own floors (a user's file, a baseplate), open a copy of it beside the harness place and copy
   `ReplicatedStorage.EmitModule`, `ReplicatedStorage.VFXForge` and `ServerStorage.GroundCrackHarness` across, then
   play spots over its floors. Do not write the harness into it through lune: lune drops a place's Content
   properties, so its Textures and MaterialVariants would come back blank.

   ```luau
   _G.gc = require(game.ServerStorage.GroundCrackHarness.run).place({
     { name = "middle", at = Vector3.new(0, 0, 0) },
     { name = "edge", at = Vector3.new(1000, 0, 1000), attrs = { Radius = 10 } },
   })
   ```

   `at` is a point on the floor's top; the attachment goes 2 studs over it. A spot passes when it played, stayed
   still away from the crack, healed and hid some floor. Keep users' files out of this repo: copy them into a folder
   that is not tracked, or open them where they are.

The harness writes into the open place (the cells under `ServerStorage.GroundCrackCells`, Terrain for the Terrain
cells, a MaterialVariant), so run it in a throwaway copy, never in a place you keep.

## Limits the grid reports

`known` cells play and are measured, but do not fail the run:

- `flush_road_on_studs`: two tops in one plane fight for their pixels, and which one draws can flip once both are
  copied.
- `canquery_off`: no spatial query sees a part with CanQuery off, so the crack breaks the ground under it.
- `builtin_grain`: a copy of a part draws a built-in material's grain anew, even a clone in the same place (Slate,
  Grass and Brick change by 7 to 9 gray levels, Concrete by 3.5, Asphalt by 1.2, Plastic by 0.1; measured
  2026-12-07), so a cracked floor of one shows new grain until it heals. MaterialVariants with a Regular pattern
  and the surface textures (studs, weld and the like) are carried exactly. The floor cannot keep its own grain
  around a hole either: the part itself draws new grain once it is resized (6.4 levels for 16 studs more along one
  side) or cloned (8.3), and a part draws nothing it could leave a hole in. On a 400 stud Sandstone floor the whole
  view outside the crater changed by 5.4 levels on average (33% of its pixels by more than 6) while a crack showed,
  by 0.01 with a Regular MaterialVariant and 0.47 with an Organic one, and by 0 after the heal every time (measured
  2026-12-21).

`weld` passes with a looser limit: a plain part draws the far rows of a weld top a hair off the whole floor's, 0.4 to
0.7 levels where a part off the pattern is 9.
