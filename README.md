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
- VFX Forge with custom effects, and forge-vfx 3.3.0 or newer in your game.
- Viewport Stencil, Distortion and Post FX need **Allow Mesh / Image APIs** (Game Settings > Security) in a published game.
- Post FX's live look needs color correction LUTs, which Roblox has not yet turned on for clients. Without them, only its frozen frame plays.

## Usage

Each battery is driven by a tagged instance, tuned in VFX Forge's Properties window. Every battery takes **Enabled** (stay on until switched off) and **Duration** (how long an emit keeps it on).

**Viewport Stencil**: a Part tagged `ForgeViewportStencil` marks where the window opens. Content picks a **Crack**, which grows from a seed and can raise light beams, or a **Model**, which shows the part's child model through the opening. Seed 0 makes a different crack for every player; set a Seed for one they all share.

**Distortion**: a Part tagged `ForgeDistortion` sets the size. Preset picks a look (Bubble, Shockwave, Blast, Heat Haze, Lens, Vortex, Trail, Afterimage, Aura). Trail, Afterimage and Aura follow a Target or the model they sit in. Highlight lays a color over the glass and draws a line around it, each with its own opacity; both are off until raised, are scaled by Strength, and fade in and out with the distortion.

**Post FX**: a RayValue tagged `ForgePostFX`, anywhere in the workspace. Pick a look and its Strength. **Freeze** holds a captured frame over the screen, with optional color split, punch-in, inked edges and halftone dots.

**Light**: a RayValue tagged `ForgeLight` inside a part, attachment or model, or anywhere with a Target. Kind picks a point, spot or surface light, and Flicker adds noise.

**Highlight**: a RayValue tagged `ForgeHighlight` inside the model to light, or anywhere with a Target. Fill and Outline each take a color and opacity, and Pulse makes them throb.

**Lighting**: a RayValue tagged `ForgeLighting`, anywhere. Presets: Impact, Explosion, Darkness, Time Stop, Domain, Knockout. It can also change the time of day, swap or spin the sky, and add post effects. Overlapping emits blend, and the scene is put back when the last one ends.

**Vignette**: a RayValue tagged `ForgeVignette`, anywhere. Strength, Size, Soft and Color shape the shade. It shows in Studio, in the Timeline and in game, under your own UI.

**Ground Crack**: an Attachment tagged `ForgeGroundCrack`, loose in the workspace or inside a part it should ride with. It breaks the floor below it within Range. Style picks a Crater, a Rise or a Fissure along Direction. It plays on flat faces of anchored parts, tilted ones included, and on the floors beside them up to 2 studs higher or lower; Terrain, wedge slopes, round parts and uneven mesh tops are refused with a warning.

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
