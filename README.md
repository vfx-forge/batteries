# VFX Forge Batteries

Custom effects for [VFX Forge](https://devforum.roblox.com/t/3867553), built on its effect SDK (v1).

| Battery | What it does |
|---|---|
| Viewport Stencil | A window into a surface: a glowing crack that grows open, or a model of your own seen through the opening |
| Distortion | Refraction: a bubble, lens, shockwave, heat haze, a trail or afterimage behind a target, or an aura around a model |
| Post FX | A full-screen look (ink, impact flicker, negative, duotone, posterize, hue shift), with an optional frozen frame |
| Light | A point, spot or surface light that flashes, holds or flickers |
| Highlight | A Highlight on a model or part: a hit flash, a marked target, a pulsing glow |
| Lighting | A change to the whole scene: exposure flash, sun out, tinted shade, fog, blur, bloom, sun rays, depth of field and color grade |
| Vignette | The screen's edges shaded toward a color, for a cutscene, a mood or a hit |
| Ground Crack | The floor breaks into chunks around a hit, as a crater, a dome or a fissure, then heals |

## Install

1. Insert `VFXForgeBatteries.rbxm` from the releases (drag it into Studio, or Insert from File).
2. Move every module in its `Effects` folder into `ReplicatedStorage.VFXForge.Effects`, so a published game's clients can play them.
3. Optionally move `DistortionPresets` into `Workspace` for ready-made distortion setups.

Requirements:
- VFX Forge with custom effects, and forge-vfx 3.3.0 or newer in your game. Ground Crack needs VFX Forge 3.5.0 and forge-vfx 3.5.0: it has a `prepare`, which an older one refuses to load.
- Viewport Stencil, Distortion and Post FX need **Allow Mesh / Image APIs** (Game Settings > Security) in a published game.
- Post FX's live look needs color correction LUTs, which Roblox has not yet turned on for clients. Without them, only its frozen frame plays.

## Usage

Each battery is driven by a tagged instance, tuned in VFX Forge's Properties window. Every battery takes **Enabled** (stay on until switched off) and **Duration** (how long an emit keeps it on).

**Viewport Stencil**: a Part tagged `ForgeViewportStencil` marks where the window opens. Content picks a **Crack**, which grows from a seed and can raise light beams, or a **Model**, which shows the part's child model through the opening. Seed 0 makes a different crack for every player; set a Seed for one they all share.

**Distortion**: a Part tagged `ForgeDistortion` sets the size. Preset picks a look (Bubble, Shockwave, Blast, Heat Haze, Lens, Vortex, Trail, Afterimage, Aura). Trail, Afterimage and Aura follow a Target or the model they sit in. Highlight lays a color over the glass and draws a line around it, each with its own opacity; both are off until raised, are scaled by Strength, and fade in and out with the distortion. Under an Atmosphere, glass shows what is behind it hazed a second time, lighter and bluer over a dark backdrop and darker over a bright one, for as long as it is in the scene however faint its bend. So the glass's Highlight also carries a fill of its own that takes that haze off as the bend fades: none at full Strength, where the bend hides the haze, and all of it as the glass fades to nothing, so a fading distortion leaves no tinted disk behind. It is worked out from the Atmosphere's Density, Haze and Color and how far the backdrop behind the glass is, and eases over a few frames as that backdrop changes. A fill only blends, so it is exact on a mid gray backdrop such as a Baseplate and leaves a little of the haze on a much darker one; on a backdrop brighter than the haze it is left off. It draws only where the glass shows, but over particles and beams in front of the glass too, dimming them while the bend fades, by up to about a tenth as the glass goes. A Highlight has one depth, so with a Fill or Outline raised and Depth on Through the haze's fill is left off and the rows draw as they always have; set Depth to Behind to keep it. The glass grows from nothing and shrinks to nothing at the ends of its fades, so it comes and goes without a flash.

**Post FX**: a RayValue tagged `ForgePostFX`, anywhere in the workspace. Pick a look and its Strength. **Freeze** holds a captured frame over the screen, with optional color split, punch-in, inked edges and halftone dots.

**Light**: a RayValue tagged `ForgeLight` inside a part, attachment or model, or anywhere with a Target. Kind picks a point, spot or surface light, and Flicker adds noise.

**Highlight**: a RayValue tagged `ForgeHighlight` inside the model to light, or anywhere with a Target. Fill and Outline each take a color and opacity, and Pulse makes them throb.

**Lighting**: a RayValue tagged `ForgeLighting`, anywhere. Presets: Impact, Explosion, Darkness, Time Stop, Domain, Knockout. It can also change the time of day, swap or spin the sky, and add post effects. Overlapping emits blend, and the scene is put back when the last one ends.

**Vignette**: a RayValue tagged `ForgeVignette`, anywhere. Strength, Size, Soft and Color shape the shade. It shows in Studio, in the Timeline and in game, under your own UI.

**Ground Crack**: an Attachment tagged `ForgeGroundCrack`, loose in the workspace or inside a part it should ride with. It breaks the floor below it within Range. Style picks a Crater, a Rise or a Fissure along Direction. The chunks break loose as soon as the floor is cut, and nothing shows before that: about a tenth of a second after the emit the first time a place cracks, more over many floors at once. The cuts are kept, so a crack with a Seed breaks on the frame of the emit from its second emit in a place on; with Seed 0 the next crack is cut ahead while one plays, for every place in Studio and, in a game, for a place that has cracked or been prepared before. Where a game knows a hit is coming, call `vfx.prepare(attachment)` once the attachment stands where it will be emitted: the floor is cut then and the cuts are kept, so the emit breaks it on its own frame (with Seed 0 the prepare draws the crack that emit then plays). Prepare again after the attachment moves, or a row or a floor changes; asked twice for the same crack it does nothing. Or emit with a Delay as long as the windup: the floor is cut while it runs. VFX Forge prepares a crack as it is placed and each time it comes to rest, and a sequence prepares the cracks of its world clips ahead of their frames. It cuts flat faces of anchored parts, tilted ones included, the ends of a cylinder, and the floors beside them up to 2 studs higher or lower; a thin layer lying on such a floor, a painted patch or a path, takes the hole with it and breaks with the floor, so the chunks keep what lay on them. With **Collide** on (the default) the broken ground is walked as it looks: the chunks and the hole collide in their own shapes and the floor's own CanCollide is off while the crack shows, back on as the last crack on that floor ends; a colliding part is found by every raycast, so rays that hit the floor may hit a chunk standing over it instead. Collision is each player's own, as the crack is: set a Seed so every player stands on the chunks the others see, and expect the first cut of a place to take about half as long again. Off, the crack is only drawn. Ground that cannot be cut (Terrain, wedge slopes, round parts, uneven mesh and union tops, a loose part in a running game) is left as it lies. Where it meets a floor that can be cut within the crack's reach, only that floor breaks, up to 0.3 studs short of its edge; where there is none, no crack plays, and in Studio's editor the output says why. While a crack shows, a cut floor is drawn by copies of it: on a floor of a built-in material (Sandstone, Slate, Grass and the like) Roblox draws the material's grain anew for every part, the floor itself too once it is resized, so the grain across the whole floor changes while a crack is open and comes back as it was when it heals. For a crack that leaves the rest of the floor exactly as it was, give the floor a MaterialVariant with a Regular pattern: its copies draw it to the pixel.

## License

The batteries are under the VFX Forge Effects License 1.0 (VFX-EL). See [`LICENSE`](LICENSE), also at https://viewport.lv/licenses/vfx-el-1.0.txt. In short:

- **You may** use them in your Roblox games, paid or free, and in client work. You may share them for free, inside models, places and kits too, as long as the notice in each effect's `init.luau` stays and the license goes with them.
- **You may not** sell them or charge for them, bundle them in plugins or tools other people buy or get, or use them to train AI models.
- Changed copies stay under VFX-EL.

The full terms in `LICENSE` are what apply. `viewport_stencil/window.luau` adapts MIT-licensed code from [ViewportStencil](https://github.com/sebasvcx/ViewportStencil) and [rbx-viewport-window](https://github.com/EgoMoose/rbx-viewport-window); see `THIRD_PARTY_NOTICES`.

## Development

The toolchain is pinned in `mise.toml`.

```sh
mise install
selene generate-roblox-std   # once
lune run tests/run           # specs
stylua --check .
bash scripts/pack.sh         # builds VFXForgeBatteries.rbxm
```

`rojo serve` syncs every battery into `ReplicatedStorage.VFXForge.Effects` and the presets into `Workspace.DistortionPresets`.
