local _ = [[
VFX Forge battery: Distortion
Copyright (c) 2026 Viewport SIA, registration number 40203769599, Latvia.

Licensed under the VFX Forge Effects License 1.0 (LicenseRef-VFX-EL-1.0).
Full text: https://viewport.lv/licenses/vfx-el-1.0.txt
Contact: licensing@viewport.lv
TDM-Reservation: 1 (Article 4(3) Directive (EU) 2019/790)

Changed versions of this effect, and code copied from it, stay under that
License. Use outside its permissions is not allowed.
This notice must stay in this file, unchanged in its words.
]]

const SDK = require(game:GetService("ReplicatedStorage").VFXForge.Effects.SDK)

const Lighting = game:GetService("Lighting")

const fade = require(script.fade)
const haze = require(script.haze)
const trail = require(script.trail)
const layers = require(script.layers)
const shapes = require(script.shapes)
const shading = require(script.shading)
const replicate = require(script.replicate)
const skin = require(script.skin)

const FORMS = { "Bubble", "Lens", "Ring", "Sheet", "Trail", "Replicate" }
const FACING = { Lens = true, Ring = true, Sheet = true }
const DEPTHS = { "Behind", "Through" }
-- no fill under a Highlight's own
const CLEAR = { 0, 0, 0 }

const effect = {}

-- the parts an Enabled loop is holding a distortion on, so the loop's later ticks add none
const held: { [Instance]: {} } = {}
-- the afterimage each looping part is laying down, which the loop's later ticks hand where the target is
const trains: { [Instance]: { open: boolean, queue: { any }, bound: any, now: number? } } = {}
-- the Duration windows on each part that are on now, past their delay and still starting ticks: a held distortion
-- or a train stays up while any is on, so two emits whose windows overlap play as one, as Enabled switched on for
-- both would
const windows: { [Instance]: { [{}]: true } } = {}

effect.sdk_version = 1
effect.id = "distortion"
effect.display = { name = "Distortion", icon = "regular/water", category = "shockwaves" }
effect.classifier = "BasePart.ForgeDistortion"
-- left Enabled, one distortion stays up until Enabled goes off
effect.constant = true

-- what each preset sets; a row a preset leaves out takes BASE, and a row the artist set keeps their value
const BASE = {
  Form = "Bubble",
  Invert = true,
  FaceCamera = true,
  RingThickness = 0.3,
  ReplicateMode = "Aura",
  Inflate = 0.3,
  TrailLength = 0.35,
  TrailWidth = 3,
  Taper = 1,
  FadeIn = 0.2,
  EmitDuration = 1.4,
  FadeOut = 0.4,
  FadeSize = 1,
  GrowFrom = 1,
  GrowTime = 0.3,
  Bend = 0.6,
  Bulge = 0.6,
  EdgeSoftness = 0.9,
  CenterFade = 0.35,
  Wobble = 0,
  WobbleDisplace = 0,
  WobbleScale = 2,
  WobbleSpeed = 1,
  Ripple = 0,
  RippleCount = 3,
  RippleSpeed = 2,
  Swirl = 0,
  EchoLayers = 1,
  EchoSpread = 0.1,
  EchoFalloff = 0.5,
}

-- stylua: ignore
const PRESETS: { [string]: { [string]: any } } = {
  Bubble = { Wobble = 0.25, GrowFrom = 0.85, GrowTime = 0.25 },
  Blast = {
    Bulge = 1, Ripple = 0.3, RippleCount = 2, RippleSpeed = 3, EchoLayers = 2, EchoSpread = 0.12, EchoFalloff = 0.4,
    FadeIn = 0.05, EmitDuration = 0.15, FadeOut = 0.3, GrowFrom = 0.2, GrowTime = 0.35,
  },
  Shockwave = {
    Form = "Ring", FaceCamera = false, RingThickness = 0.25, Bend = 0.7, Bulge = 1, EchoLayers = 2, EchoSpread = 0.08,
    FadeIn = 0, EmitDuration = 0, FadeOut = 0.6, GrowFrom = 0.1, GrowTime = 0.6,
  },
  Lens = { Form = "Lens", Bulge = 0.8, EmitDuration = 0.9 },
  Vortex = {
    Form = "Lens", Bend = 0.5, Bulge = -0.6, Swirl = 0.8, Wobble = 0.15, EmitDuration = 1.3, FadeOut = 0.5,
    GrowFrom = 0.6, GrowTime = 0.4,
  },
  HeatHaze = {
    Form = "Sheet", Bend = 0.3, Bulge = 0, Wobble = 0.35, WobbleScale = 3, WobbleSpeed = 2,
    FadeIn = 0.5, EmitDuration = 2.7, FadeOut = 0.8,
  },
  Trail = { Form = "Trail", Wobble = 0.2, WobbleSpeed = 2, FadeIn = 0.05, EmitDuration = 0.45, FadeOut = 0.3 },
  Afterimage = {
    Form = "Replicate", ReplicateMode = "Afterimage", Inflate = 0.2, Bend = 0.5, Bulge = 0.8, EdgeSoftness = 0.5,
    CenterFade = 0.15, FadeIn = 0, EmitDuration = 0, FadeOut = 0.6, FadeSize = 0.7, GrowFrom = 0.92, GrowTime = 0.6,
  },
  Aura = {
    Form = "Replicate", Inflate = 0.4, Bend = 0.5, Wobble = 0.35, WobbleSpeed = 1.5,
    FadeIn = 0.3, EmitDuration = 2.2, FadeOut = 0.5,
  },
}

const PRESET_NAMES = { "Bubble", "Blast", "Shockwave", "Lens", "Vortex", "HeatHaze", "Trail", "Afterimage", "Aura" }

-- a row's default as the chosen preset has it
const function preset(name: string)
  return function(_: SDK.Ctx, attrs: any): any
    const chosen = PRESETS[attrs.Preset] or PRESETS.Bubble
    const given = chosen[name]

    return if given == nil then BASE[name] else given
  end
end

-- whether a row moves or is above 0: a modifier can lift a row whose own value is 0
const function active(row: any): boolean
  if type(row) == "table" then
    return row.animated == true or (row.value or 0) > 0
  end

  return (row or 0) > 0
end

const function value(row: any): any
  return if type(row) == "table" then row.value else row
end

const function unless(...: string)
  const forms = { ... }

  return function(_: SDK.Ctx, attrs: any): boolean
    return table.find(forms, attrs.Form) == nil
  end
end

const function when(...: string)
  const forms = { ... }

  return function(_: SDK.Ctx, attrs: any): boolean
    return table.find(forms, attrs.Form) ~= nil
  end
end

const function still(_: SDK.Ctx, attrs: any): boolean
  return not active(attrs.Wobble)
end

const function calm(_: SDK.Ctx, attrs: any): boolean
  return not active(attrs.Ripple)
end

-- an afterimage that is on leaves a trail of ghosts, one a tick, instead of one held copy
const function trailing(attrs: any): boolean
  return attrs.Form == "Replicate" and attrs.ReplicateMode == "Afterimage"
end

const function notTrailing(_: SDK.Ctx, attrs: any): boolean
  return not trailing(attrs)
end

const function single(_: SDK.Ctx, attrs: any): boolean
  return attrs.Form == "Trail" or value(attrs.EchoLayers) <= 1
end

-- whether an opacity row shows anything. one a modifier holds at a level reads as still, at its own value, and
-- only what it plays says the level: a row resting at 0 is held above it by a tween from 0.5 to 0.5
const function raised(row: any): boolean
  if active(row) then
    return true
  end

  return type(row) == "table" and type(row.at) == "function" and row:at(0) > 0
end

-- the glass's Highlight draws nothing of its own until a fill or an outline is asked for
const function covered(attrs: any): boolean
  return raised(attrs.FillOpacity) or raised(attrs.OutlineOpacity)
end

const function uncovered(_: SDK.Ctx, attrs: any): boolean
  return not covered(attrs)
end

effect.layout = {
  "Preset",
  { title = "Emit", entries = { "Enabled", "Rate", "EmitDelay", "EmitDuration" } },
  { title = "Fade", entries = { "FadeIn", "FadeOut", "FadeSize" } },
  { title = "Shape", entries = { "Form", "Invert", "FaceCamera", "Detail", "RingThickness" } },
  {
    title = "Target",
    entries = {
      "Target",
      "CenterOnTarget",
      "Follow",
      "ReplicateMode",
      "Pose",
      "Inflate",
      "TrailLength",
      "TrailWidth",
      "Taper",
    },
  },
  { title = "Look", entries = { "Strength", "Scale", "Bend", "Bulge", "EdgeSoftness", "CenterFade" } },
  { title = "Grow", entries = { "GrowFrom", "GrowTime" } },
  { title = "Wobble", entries = { "Wobble", "WobbleDisplace", "WobbleScale", "WobbleSpeed" } },
  { title = "Ripple", entries = { "Ripple", "RippleCount", "RippleSpeed" } },
  { title = "Swirl", entries = { "Swirl" } },
  { title = "Echo", entries = { "EchoLayers", "EchoSpread", "EchoFalloff" }, hidden = when("Trail") },
  { title = "Highlight", entries = { "FillColor", "FillOpacity", "OutlineColor", "OutlineOpacity", "Depth" } },
}

function effect.params(sdk: SDK.V1): SDK.Params
  return {
    attributes = {
      Preset = sdk
        .knob("Bubble")
        :options(PRESET_NAMES)
        :label("Preset")
        :hint("Sets every row below to a look. A row you change keeps your value whichever preset is picked."),

      EmitDelay = sdk.knob(0):min(0):unit("seconds"):label("Delay"):hint("Seconds before the distortion appears."),
      Enabled = sdk.knob(false):label("Enabled"):hint(
        "On, it stays on until switched off, then fades out: a trail keeps following its target and an afterimage leaves a ghost at every tick of Rate. Off, an emit keeps it on for Duration."
      ),
      Rate = sdk.knob(8):min(0.5):max(30):unit("perSecond"):hidden(notTrailing):label("Rate"):hint(
        "Ghosts a second while it is on, through Enabled or Duration, each where the target was at its tick."
      ),
      FadeIn = sdk
        .knob(preset("FadeIn"))
        :min(0)
        :unit("seconds")
        :label("In")
        :hint("Seconds it takes to come in. 0 appears at once."),
      EmitDuration = sdk.knob(preset("EmitDuration")):min(0):unit("seconds"):label("Duration"):hint(
        "Seconds an emit keeps it on, as if Enabled were switched on for that long. 0 plays it once: in, then out."
      ),
      FadeOut = sdk
        .knob(preset("FadeOut"))
        :min(0)
        :unit("seconds")
        :label("Out")
        :hint("Seconds it takes to go. 0 vanishes at once."),

      FadeSize = sdk.knob(preset("FadeSize")):min(0):label("Size"):hint(
        "The size it shrinks or swells to as it fades out, as a share of its size. Glass glints in the sun until it is gone, so a shrink below 1 takes the glint out with the bend."
      ),

      Form = sdk.knob(preset("Form")):options(FORMS):label("Shape"):hint(
        "Bubble: a sphere. Lens: a dome. Ring: a shockwave band. Sheet: a flat haze. Trail: a tube behind the target. Replicate: the target's own shape."
      ),
      Invert = sdk.knob(preset("Invert")):hidden(when("Sheet", "Replicate")):label("Invert"):hint(
        "Draws only the far side, so particles inside the shape stay visible. Off hides whatever is inside."
      ),
      FaceCamera = sdk.knob(preset("FaceCamera")):hidden(unless("Lens", "Ring", "Sheet")):label("Billboard"):hint(
        "Turns the shape's top toward the camera every frame. Off keeps the part's rotation, like a ring lying on the ground."
      ),
      Detail = sdk
        .knob("Medium")
        :options({ "Low", "Medium", "High" })
        :label("Detail")
        :hint("Smoothness of the shape. High is smoother under strong bends and costs more each frame."),
      RingThickness = sdk
        .knob(preset("RingThickness"))
        :min(0.02)
        :max(1)
        :slider(0.02, 1)
        :hidden(unless("Ring"))
        :label("Thickness")
        :hint(
          "Width of the ring's band against its radius; its height is the part's height. 0.2 to 0.4 reads as a shockwave."
        ),

      Target = sdk.knob():instance({ "BasePart", "Model", "Attachment" }):label("Target"):hint(
        "What the distortion follows, trails or copies. Empty takes the model, part or attachment the effect sits in."
      ),
      CenterOnTarget = sdk.knob(true):hidden(when("Replicate")):label("Center"):hint(
        "Plays centered on the target, whatever this part's place; a trail runs from the target's middle. Off plays where this part sits against the target. The part's rotation is kept either way."
      ),
      Follow = sdk
        .knob(true)
        :hidden(when("Trail", "Replicate"))
        :label("Follow")
        :hint("Moves with the target as it plays. Off stays where it was emitted."),
      ReplicateMode = sdk
        .knob(preset("ReplicateMode"))
        :options({ "Aura", "Afterimage" })
        :hidden(unless("Replicate"))
        :label("Mode")
        :hint("Aura wraps the target and follows it as it moves and animates. Afterimage leaves ghosts of it behind."),
      Pose = sdk.knob("Once"):options({ "Once", "Live" }):hidden(notTrailing):label("Pose"):hint(
        "Once copies the target's shape as it turns on, and every ghost is that copy where the target is, so limbs keep that pose. Live bends the copy to the pose the target has at every ghost, so an animation shows in them, at about a millisecond a ghost."
      ),
      Inflate = sdk
        .knob(preset("Inflate"))
        :min(0)
        :unit("studs")
        :hidden(unless("Replicate"))
        :label("Inflate")
        :hint("How far the copy stands off the target's surface."),
      TrailLength = sdk
        .knob(preset("TrailLength"))
        :min(0.05)
        :unit("seconds")
        :hidden(unless("Trail"))
        :label("Length")
        :hint("How many seconds of the target's path the trail covers."),
      TrailWidth = sdk
        .knob(preset("TrailWidth"))
        :min(0.1)
        :unit("studs")
        :hidden(unless("Trail"))
        :label("Width")
        :hint("Thickness of the trail at its head."),
      Taper = sdk
        .knob(preset("Taper"))
        :min(0)
        :max(1)
        :slider(0, 1)
        :hidden(unless("Trail"))
        :label("Taper")
        :hint("0 keeps the trail even, 1 narrows it to a point at the tail."),

      Scale = sdk
        .knob(1)
        :min(0)
        :mod()
        :label("Scale")
        :hint("Multiplier on the part's size, or the trail's width, on top of its growth."),
      GrowFrom = sdk.knob(preset("GrowFrom")):min(0):label("From"):hint(
        "The size it starts at, as a share of its full size; it eases out to full over Time. 1 does not grow."
      ),
      GrowTime = sdk
        .knob(preset("GrowTime"))
        :min(0)
        :unit("seconds")
        :label("Time")
        :hint("Seconds it takes to grow to full size."),
      Strength = sdk
        .knob(1)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :label("Strength")
        :hint("How visible the distortion is, on top of its fades. Animate it for a pulse."),
      Bend = sdk
        .knob(preset("Bend"))
        :min(0)
        :max(1)
        :slider(0, 1)
        :label("Bend")
        :hint("How hard the background bends. 0.3 to 0.7 is clean; higher smears."),
      Bulge = sdk.knob(preset("Bulge")):min(-1):max(1):slider(-1, 1):hidden(when("Sheet")):label("Bulge"):hint(
        "Above 0 the background swells like through a lens, below 0 it pinches inward. 0 bends only with motion."
      ),
      EdgeSoftness = sdk
        .knob(preset("EdgeSoftness"))
        :min(0.05)
        :max(1)
        :slider(0.05, 1)
        :label("Edge")
        :hint("How far in from the outline the distortion fades. 0.8 to 1 hides the border."),
      CenterFade = sdk
        .knob(preset("CenterFade"))
        :min(0.01)
        :max(1)
        :slider(0.01, 1)
        :label("Center")
        :hint("Fades the middle, where the shape faces the camera and barely bends."),

      Wobble = sdk
        .knob(preset("Wobble"))
        :min(0)
        :slider(0, 1)
        :mod()
        :label("Amount")
        :hint("Shimmering noise, like heat haze. 0.2 to 0.6 is subtle."),
      WobbleDisplace = sdk
        .knob(preset("WobbleDisplace"))
        :min(0)
        :max(0.5)
        :slider(0, 0.5)
        :hidden(still)
        :label("Displace")
        :hint("Moves the outline with the noise too, as a share of the size. Keep it under 0.15."),
      WobbleScale = sdk
        .knob(preset("WobbleScale"))
        :min(0.1)
        :hidden(still)
        :label("Scale")
        :hint("Size of the noise: higher is finer."),
      WobbleSpeed = sdk.knob(preset("WobbleSpeed")):hidden(still):label("Speed"):hint("How fast the noise flows."),

      Ripple = sdk
        .knob(preset("Ripple"))
        :min(0)
        :slider(0, 1)
        :mod()
        :label("Amount")
        :hint("Rings running across the shape, like a pulse."),
      RippleCount = sdk
        .knob(preset("RippleCount"))
        :min(0.1)
        :hidden(calm)
        :label("Count")
        :hint("Number of rings across the shape."),
      RippleSpeed = sdk
        .knob(preset("RippleSpeed"))
        :hidden(calm)
        :label("Speed")
        :hint("Rings per second running outward; below 0 they run inward."),

      Swirl = sdk.knob(preset("Swirl")):min(-1):max(1):slider(-1, 1):mod():label("Amount"):hint(
        "Twists the background around the shape's axis, like a vortex or a portal. Below 0 turns the other way."
      ),

      EchoLayers = sdk
        .knob(preset("EchoLayers"))
        :min(1)
        :max(3)
        :slider(1, 3)
        :label("Layers")
        :hint("Copies of the shape, each a little bigger and fainter: a thicker, doubled wave."),
      EchoSpread = sdk
        .knob(preset("EchoSpread"))
        :min(0)
        :hidden(single)
        :label("Spread")
        :hint("How much bigger each copy is, as a share of the size."),
      EchoFalloff = sdk
        .knob(preset("EchoFalloff"))
        :min(0)
        :max(1)
        :slider(0, 1)
        :hidden(single)
        :label("Falloff")
        :hint("How much fainter each copy is."),

      FillColor = sdk.knob(Color3.new(1, 1, 1)):mod():label("Fill"):hint("The color laid over the glass, as a tint."),
      FillOpacity = sdk.knob(0):min(0):max(1):slider(0, 1):mod():label("Fill opacity"):hint(
        "How solid the fill is: 0 leaves the glass clear, 0.1 to 0.4 tints it, 1 hides what is behind it. It is scaled by Strength and fades in and out with the distortion, so a fill of 1 at a Strength of 0.5 is half solid."
      ),
      OutlineColor = sdk
        .knob(Color3.new(1, 1, 1))
        :mod()
        :recolor(false)
        :label("Outline")
        :hint("The color of the line around the glass."),
      OutlineOpacity = sdk.knob(0):min(0):max(1):slider(0, 1):mod():label("Outline opacity"):hint(
        "How solid the outline is: 0 draws none, 1 draws it whole. It is scaled by Strength and fades in and out with the distortion, as the fill is."
      ),
      -- Through is what a Highlight is made with, so what the glass's own had before it had rows
      Depth = sdk.knob("Through"):options(DEPTHS):hidden(uncovered):label("Depth"):hint(
        "Through: the fill and outline show through walls. Behind: they are hidden behind what stands in front of the glass, and under an Atmosphere the glass keeps the fill that takes the haze off it, which Through leaves off."
      ),
    },
  }
end

-- the delay is left out, as a built-in leaves it out, so an end lane runs out with the distortion. a held piece is
-- on for Duration, its fade in within it; an afterimage's last ghost is made as Duration ends. a trail is gone once
-- it has faded out, its tail with it
function effect.duration(_: SDK.V1, attrs: any)
  const on = if trailing(attrs) then attrs.EmitDuration + attrs.FadeIn else math.max(attrs.FadeIn, attrs.EmitDuration)

  return on + attrs.FadeOut
end

function effect.template(_: SDK.V1)
  const part = Instance.new("Part")

  part.Name = "Distortion"
  part.Size = Vector3.new(10, 10, 10)
  part.Transparency = 1
  part.Anchored = true
  part.CanCollide = false
  part.CanQuery = false
  part.CanTouch = false
  part.CastShadow = false
  -- in the group the runtime registers apart from Studio's selection, so clicking through the invisible box picks
  -- what is inside it; the part is still picked in the Explorer
  layers.unselectable(part)
  part:AddTag("ForgeDistortion")

  return part
end

type followed = PVInstance | Attachment

-- read again each step: a moving part carries the attachment on it
const function frameOf(target: followed): CFrame
  if target:IsA("Attachment") then
    return target.WorldCFrame
  end

  return (target :: PVInstance):GetPivot()
end

-- the middle of what the effect follows: the bounds of a model's visible parts, in its pivot's rotation. not its
-- pivot, which a character keeps at its root, nor GetBoundingBox, which takes in this part and any other
-- distortion inside the model
const function centerOf(target: followed): Vector3
  if not target:IsA("Model") then
    return frameOf(target).Position
  end

  const pivot = target:GetPivot()
  local lo: Vector3?, hi: Vector3? = nil, nil

  for _, part in replicate.partsOf(target) do
    const inPivot = pivot:ToObjectSpace(part.CFrame)
    const half = part.Size / 2
    const x, y, z = inPivot.XVector, inPivot.YVector, inPivot.ZVector
    const reach = Vector3.new(
      math.abs(x.X) * half.X + math.abs(y.X) * half.Y + math.abs(z.X) * half.Z,
      math.abs(x.Y) * half.X + math.abs(y.Y) * half.Y + math.abs(z.Y) * half.Z,
      math.abs(x.Z) * half.X + math.abs(y.Z) * half.Y + math.abs(z.Z) * half.Z
    )
    const at = inPivot.Position

    lo = if lo then lo:Min(at - reach) else at - reach
    hi = if hi then hi:Max(at + reach) else at + reach
  end

  if lo == nil or hi == nil then
    return (target:GetBoundingBox()).Position
  end

  return pivot:PointToWorldSpace((lo + hi) / 2)
end

-- what the effect follows: its Target, the model, part or attachment it sits in, or itself
const function targetOf(ref: BasePart, picked: Instance?): followed
  if picked then
    return picked :: followed
  end

  const parent = ref.Parent

  if parent and parent ~= workspace and (parent:IsA("BasePart") or parent:IsA("Model") or parent:IsA("Attachment")) then
    return parent :: followed
  end

  return ref
end

-- rows that change how a held distortion is built: an edit to one lets it go for its loop to build it anew, as the
-- built-in lightning does. every other row a held one reads again as it plays
const REBUILT = {
  "Form",
  "Detail",
  "Invert",
  "Inflate",
  "Target",
  "Follow",
  "FadeOut",
  "EchoLayers",
  "EchoSpread",
  "FaceCamera",
  "EchoFalloff",
  "TrailLength",
  "RingThickness",
  "ReplicateMode",
  "CenterOnTarget",
  "Pose",
}
-- the shortest time between two shadings of one ghost, and how far the camera may move off it (as a share of its
-- distance) or it may grow before a still one is shaded again. a dozen ghosts shaded every frame cost 4.3 ms of script
-- and 5.4 of uploads (measured 2026-11-30), and a rippling or wobbling one moves every frame, so a ghost's glass lags
-- by up to this long; each ghost keeps its own time, so they spread over the frames
const GHOST_PERIOD = 1 / 30
const GHOST_DRIFT = 0.01
-- the most ghosts one afterimage keeps parts for. each is a part an echo layer for every copied piece, and a mesh of
-- its own with Pose Live; a tick past them while every one is showing lays no ghost
const MAX_GHOSTS = 24
-- studs over which a point of a fused shell goes from following one part to following the next, where they meet
const BLEND = 0.35

-- a row read again is a new Track even when nothing about it moved
const function same(old: any, new: any): boolean
  if type(old) == "table" and type(new) == "table" then
    return old.value == new.value and old.animated == new.animated and old.duration == new.duration
  end

  return old == new
end

const function rebuilt(old: any, new: any): boolean
  for _, name in REBUILT do
    if not same(old[name], new[name]) then
      return true
    end
  end

  return false
end

-- the rows a held distortion takes on as it plays, other than the tracks it reads every frame
const function lookFrom(look: any, attrs: any, form: string)
  look.bend = attrs.Bend
  look.bulge = if form == "Sheet" then 0 else attrs.Bulge
  look.edgeSoftness = attrs.EdgeSoftness
  look.centerFade = attrs.CenterFade
  look.wobbleScale = attrs.WobbleScale
  look.wobbleSpeed = attrs.WobbleSpeed
  look.wobbleDisplace = attrs.WobbleDisplace
  look.rippleCount = attrs.RippleCount
  look.rippleSpeed = attrs.RippleSpeed
end

-- whether a piece's glass has to be shaded again this frame. what it shows hangs on where it sits, its size, the
-- camera, its look and, while it wobbles or ripples, the time; strength is its parts' Transparency and needs none
const function stale(out: any, look: any, view: any, version: number, ghost: boolean): boolean
  if out.version ~= version then
    return true
  end

  if ghost and view.t - out.t < GHOST_PERIOD then
    return false
  end

  -- a wobble or ripple that just came to rest is shaded once more, still, or the last moving frame stays up
  if look.wobble > 0 or look.ripple > 0 or out.moving or out.swirl ~= look.swirl then
    return true
  end

  if not ghost then
    return out.cframe ~= view.cframe or out.size ~= view.size or out.camera ~= view.camera or out.axis ~= view.axis
  end

  const distance = math.max((view.camera - view.cframe.Position).Magnitude, 1e-3)
  const drift = (view.camera - out.camera).Magnitude / distance
    + math.abs(view.size.Magnitude / math.max(out.size.Magnitude, 1e-6) - 1)

  return drift > GHOST_DRIFT or out.cframe ~= view.cframe
end

const function shaded(out: any, look: any, view: any, version: number)
  out.version = version
  out.moving = look.wobble > 0 or look.ripple > 0
  out.swirl = look.swirl
  out.cframe = view.cframe
  out.size = view.size
  out.camera = view.camera
  out.axis = view.axis
  out.t = view.t
end

-- why the glass could not be built, as the artist can act on it
const function failed(problem: any): string
  if problem == layers.NO_MEMORY then
    return "Distortion ran out of memory for its glass: play fewer at once or lower Detail"
  end

  return `Distortion could not build its glass ({problem}); a published game needs Allow Mesh / Image APIs on`
end

-- a backdrop past this many studs from the glass is taken for the sky, which the haze leaves as it is, and how many
-- unseen parts a ray steps past on its way to one
const BACKDROP_REACH = 5000
const BACKDROP_STEPS = 4

-- the luminance of the color a ray met, the part's own or a Terrain material's
const function albedo(hit: RaycastResult): number?
  const instance = hit.Instance
  local color: Color3? = nil

  if instance:IsA("Terrain") then
    const ok, found = pcall(instance.GetMaterialColor, instance, hit.Material)

    color = if ok then found else nil
  elseif instance:IsA("BasePart") then
    color = instance.Color
  end

  if color == nil then
    return nil
  end

  return 0.2126 * color.R + 0.7152 * color.G + 0.0722 * color.B
end

-- the fill that takes the Atmosphere's haze off glass around `center`, seen from `camera`, through what lies behind
-- it; an opacity of 0 with no Atmosphere. `params` leaves out the effect's own part, which may stand around the glass
const function unhazed(center: Vector3, camera: Vector3, params: RaycastParams): (haze.rgb, number)
  const atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")

  if atmosphere == nil or atmosphere.Density <= 0 then
    return CLEAR, 0
  end

  const away = center - camera
  const length = away.Magnitude

  if length < 1e-3 then
    return CLEAR, 0
  end

  -- an invisible part (another effect's host, a barrier, a trigger) is not what the glass shows: it goes into the
  -- filter as it is met, so a later frame's ray passes it at once
  const way = away.Unit
  local from = center
  local hit: RaycastResult? = nil

  for _ = 1, BACKDROP_STEPS do
    hit = workspace:Raycast(from, way * BACKDROP_REACH, params)

    const met = if hit then hit.Instance else nil

    if met == nil or not met:IsA("BasePart") or met.Transparency < 1 then
      break
    end

    params:AddToFilter(met)
    from = (hit :: RaycastResult).Position
    hit = nil
  end

  const distance = if hit then (hit.Position - camera).Magnitude else math.huge
  const tint = atmosphere.Color
  const kept, own = haze.through(atmosphere.Density, distance)
  const color = haze.color(atmosphere.Haze, { tint.R, tint.G, tint.B })

  return haze.counter(kept, own, color, if hit then albedo(hit) else nil)
end

-- the fill and the outline asked of the glass's Highlight at `t` of its rows, as far in as the glass is at `strength`,
-- over the fill `under` at `beneath` that takes the haze off it. the haze is there at full for as long as the glass is
-- in the scene, however faint its bend, so that fill is never scaled by strength; the rows are, as they say. a
-- Highlight has one depth, and rows drawn Through would carry the haze's fill over what stands in front of the glass,
-- so with them it is left off and the rows draw as they always have
const function cover(glass: any, attrs: any, t: number, strength: number, under: haze.rgb, beneath: number)
  const rows = covered(attrs)

  if rows and attrs.Depth ~= "Behind" then
    beneath = 0
  end

  if not rows and beneath <= 0 then
    layers.uncover(glass)

    return
  end

  local fill, opacity = under, beneath
  local outlineTransparency = 1
  -- on its own the fill shows only where the glass does: through walls it would take the haze off what hides the glass
  local depth = Enum.HighlightDepthMode.Occluded

  if rows then
    const color = attrs.FillColor:at(t)

    fill, opacity =
      haze.over(under, beneath, { color.R, color.G, color.B }, 1 - fade.cover(attrs.FillOpacity:at(t), strength))
    outlineTransparency = fade.cover(attrs.OutlineOpacity:at(t), strength)
    depth = if attrs.Depth == "Behind" then Enum.HighlightDepthMode.Occluded else Enum.HighlightDepthMode.AlwaysOnTop
  end

  layers.cover(
    glass,
    Color3.new(fill[1], fill[2], fill[3]),
    1 - opacity,
    attrs.OutlineColor:at(t),
    outlineTransparency,
    depth
  )
end

-- an afterimage whose shell is built once, as it turns on. built anew for every ghost, a shell took 15 ms of work, and
-- each ghost's own mesh was shaded and sent to the GPU (measured 2026-11-30). with Pose Once every ghost is another
-- set of parts drawing that one mesh, shaded against the newest; with Live every ghost has a mesh of its own, the
-- shell bent to the pose the target had at its tick, and is shaded on its own. a ghost that has faded hands its parts
-- and mesh on to the next
const function afterimage(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any, ref: BasePart)
  const target = targetOf(ref, attrs.Target)

  if attrs.EmitDelay > 0 then
    sdk.wait(ctx, attrs.EmitDelay)
  end

  -- each tick waits out the delay before it joins, so a train lays ghosts for Duration and not Delay + Duration; a
  -- tick that waited past the end of its loop lays none
  if ctx.constant and not sdk.looping(ctx) then
    return
  end

  const running = if ctx.constant then trains[ref] else nil

  if running and running.open then
    table.insert(running.queue, {
      pivot = frameOf(target),
      frames = if running.bound then skin.snapshot(running.bound) else nil,
      born = running.now,
    })

    return
  end

  -- the first ghost stands where the target is now, before the build's first pause
  const train = {
    open = true,
    queue = { { pivot = frameOf(target), frames = nil, born = nil :: number? } },
    bound = nil :: skin.Skin?,
    now = nil :: number?,
  }

  const function close()
    train.open = false

    if trains[ref] == train then
      trains[ref] = nil
    end
  end

  if ctx.constant then
    trains[ref] = train
  end

  sdk.hold(ctx, close)
  sdk.getWriter(ctx, ref, "Transparency"):set(1)

  const detail = attrs.Detail
  const opts = {
    budget = replicate.BUDGET[detail] or replicate.BUDGET.Medium,
    inflate = attrs.Inflate,
    detail = detail,
    pause = function()
      sdk.wait(ctx, 1e-3)
    end,
  }
  const pivot = train.queue[1].pivot

  local sources = replicate.fused(target, opts)

  if #sources == 0 then
    sources = replicate.collect(target, opts)
  end

  if #sources == 0 then
    close()
    sdk.warn(ctx, "Replicate found no visible part to copy: pick a Target or put the effect inside a model")

    return
  end

  opts.pause()

  const pieces, offsets = {}, {}

  for i, source in sources do
    pieces[i] = source.piece
    offsets[i] = pivot:ToObjectSpace(source.piece.cframe)
  end

  const built, glass = pcall(layers.new, pieces, {
    echo = attrs.EchoLayers,
    spread = attrs.EchoSpread,
    falloff = attrs.EchoFalloff,
    bare = true,
  }, sdk.container(ctx))

  if not built then
    close()
    error(failed(glass), 0)
  end

  const free = {}

  sdk.hold(ctx, function()
    for _, slot in free do
      for _, copy in slot.copies do
        layers.drop(copy)
      end
    end

    layers.destroy(glass)
  end)

  -- a fused shell can follow the parts it was built around; copies of single parts keep the pose
  const bones = sources[1].bones
  local bound: skin.Skin? = nil
  local rest: { CFrame }? = nil

  if attrs.Pose == "Live" and bones then
    opts.pause()
    bound = skin.bind(pieces[1].shape, pieces[1].cframe, pieces[1].size, bones, BLEND)
    rest = skin.snapshot(bound)
    train.bound = bound
  end

  const function newOut()
    return { normals = {}, alpha = {}, maxAlpha = 0, version = -1, t = 0 }
  end

  const outs = {}

  for i in pieces do
    outs[i] = newOut()
  end

  -- the parts of a ghost, made out of the scene until one is taken. CreateMeshPartAsync yields, so they are made on
  -- this thread and never in the step, where a yield would leave the runtime's frame pass open
  local slots = 0

  const function make()
    const made = { copies = {}, shape = nil :: any, out = nil :: any, posed = false }

    slots += 1

    if bound then
      const shape = table.clone(pieces[1].shape)

      shape.positions = table.clone(shape.positions)
      shape.normals = table.clone(shape.normals)
      made.shape, made.out = shape, newOut()
      made.copies[1] = layers.copy(glass, 1, layers.spare(glass, 1))
    else
      for i in pieces do
        made.copies[i] = layers.copy(glass, i)
      end
    end

    for _, copy in made.copies do
      layers.park(glass, copy, true)
    end

    table.insert(free, made)
  end

  const function take()
    const slot = table.remove(free)

    if slot then
      for _, copy in slot.copies do
        layers.park(glass, copy, false)
      end
    end

    return slot
  end

  make()

  const look = { strength = 1, wobble = 0, ripple = 0, swirl = 0 }
  const view =
    { cframe = pivot, size = Vector3.one, camera = Vector3.zero, t = 0, axis = Vector3.yAxis, sun = Vector3.yAxis }
  const ghosts: { { born: number, pivot: CFrame, places: { CFrame }, slot: any, strength: any, scale: any } } = {}
  local version = 0
  local now = 0
  -- every ghost is under the one Highlight, so its rows play over the train's length and not a ghost's: the start
  -- lanes from the first ghost, waiting at the hold while ghosts are still laid, and the end lanes from when the last
  -- one starts to go
  const hold = math.max((ctx.duration or effect.duration(sdk, attrs)) - attrs.FadeOut, 0)
  local release: number? = nil
  const backdrop = RaycastParams.new()
  const hazed = haze.eased()
  local last = 0

  backdrop.FilterDescendantsInstances = { ref }

  lookFrom(look, attrs, "Replicate")

  const function lookAt(age: number)
    look.wobble = math.max(attrs.Wobble:at(age), 0)
    look.ripple = math.max(attrs.Ripple:at(age), 0)
    look.swirl = math.clamp(attrs.Swirl:at(age), -1, 1)
  end

  sdk.step(ctx, function(_, elapsed: number)
    now = elapsed
    -- the time a tick that joins stamps its ghost with. one that joins during the build has none and shows at the
    -- first frame, as the first ghost does: a step's elapsed counts from when that step was added, so the build's
    -- frames are no part of a ghost's life
    train.now = elapsed

    if train.open and not sdk.looping(ctx) and not (ctx.constant and windows[ref]) then
      close()
    end

    -- an edit the ghosts can take on is taken; one that changes the shell ends this one for the loop to build anew
    if train.open then
      const fresh = sdk.refresh(ctx)

      if fresh ~= attrs and rebuilt(attrs, fresh) then
        close()
      elseif fresh ~= attrs then
        attrs = fresh
        lookFrom(look, attrs, "Replicate")
        version += 1
      end
    end

    const fadeIn, fadeOut = attrs.FadeIn, attrs.FadeOut

    if release == nil and not train.open then
      release = elapsed + fadeIn
    end

    if #train.queue > 0 then
      const queue = train.queue

      train.queue = {}

      for _, at in queue do
        const born = math.min(at.born or elapsed, elapsed)

        -- its parts came too late: it would already have faded
        if elapsed - born >= fadeIn + fadeOut then
          continue
        end

        const slot = take()

        if slot == nil then
          table.insert(train.queue, at)

          continue
        end

        const places = {}

        if bound and rest then
          -- a tick from before the shell could follow the parts keeps the pose it was built in
          const frames = at.frames or rest
          const frame = skin.frame(bound, frames, pieces[1].cframe)

          skin.pose(bound, frames, frame, pieces[1].size, slot.shape)
          slot.out.version = -1
          slot.posed = true
          places[1] = if at.frames then frame else at.pivot * offsets[1]
        else
          for i in pieces do
            places[i] = at.pivot * offsets[i]
          end
        end

        -- each ghost draws its own pick of a randomized Strength and Scale
        table.insert(ghosts, {
          born = born,
          pivot = at.pivot,
          places = places,
          slot = slot,
          strength = attrs.Strength:redraw(),
          scale = attrs.Scale:redraw(),
        })
      end
    end

    const camera = workspace.CurrentCamera

    if not camera then
      return
    end

    local newest, newestScale = nil, 1
    -- how far in the ghost furthest in is, which the Highlight they share takes
    local lead = 0

    view.camera = camera.CFrame.Position
    view.t = elapsed
    view.sun = Lighting:GetSunDirection()

    for g = #ghosts, 1, -1 do
      const ghost = ghosts[g]
      const slot = ghost.slot
      const age = elapsed - ghost.born

      if age >= fadeIn + fadeOut then
        for _, copy in slot.copies do
          layers.park(glass, copy, true)
        end

        table.insert(free, slot)
        table.remove(ghosts, g)

        continue
      end

      const eased = fade.envelope(age, fadeIn, fadeOut, fadeIn)
      const strength = math.clamp(ghost.strength:at(age) * eased, 0, 1)
      const scale = ghost.scale:at(age)
        * fade.grown(age, attrs.GrowFrom, attrs.GrowTime)
        * fade.shrunk(age, fadeOut, fadeIn, attrs.FadeSize)
        * fade.tail(eased)

      lead = math.max(lead, strength)

      for i, copy in slot.copies do
        layers.place(glass, copy, ghost.places[i], pieces[i].size * scale)
        layers.fade(glass, copy, strength)
      end

      if bound then
        const out = slot.out

        lookAt(age)
        view.cframe = ghost.places[1]
        view.size = pieces[1].size * scale
        view.axis = ghost.pivot.UpVector

        if stale(out, look, view, version, true) then
          shading.frame(slot.shape, look, view, out)
          layers.write(glass, slot.copies[1], out, if slot.posed then slot.shape.positions else nil)
          shaded(out, look, view, version)
          slot.posed = false
        end
      elseif newest == nil or ghost.born > newest.born then
        newest, newestScale = ghost, scale
      end
    end

    layers.setShown(glass, #ghosts > 0)

    local under, beneath = CLEAR, 0

    if #ghosts > 0 then
      under, beneath = haze.ease(hazed, elapsed - last, unhazed(frameOf(target).Position, view.camera, backdrop))
    end

    last = elapsed
    cover(glass, attrs, fade.lanes(elapsed, hold, release), lead, under, beneath)

    if newest == nil then
      return
    end

    lookAt(elapsed - newest.born)
    view.axis = newest.pivot.UpVector

    for i, piece in pieces do
      const out = outs[i]

      view.cframe = newest.places[i]
      view.size = piece.size * newestScale

      if stale(out, look, view, version, true) then
        shading.frame(piece.shape, look, view, out)
        layers.write(glass, i, out)
        shaded(out, look, view, version)
      end
    end
  end, "late")

  -- until the loop stops and the last ghost has faded, making the parts the ticks need a frame ahead: one spare while
  -- the train is open, so a tick's ghost shows on the frame after it
  while train.open or #ghosts > 0 or #train.queue > 0 or now == 0 do
    while #free < #train.queue + (if train.open then 1 else 0) and slots < MAX_GHOSTS do
      make()
    end

    sdk.wait(ctx, 1e-3)
  end
end

function effect.emit(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any)
  if sdk.context() == "server" then
    return
  end

  const ref = ctx.ref :: BasePart

  -- Duration is Enabled switched on for that long: the loop's ticks through a window, each waiting the delay
  if not ctx.constant and attrs.EmitDuration > 0 then
    const delay = attrs.EmitDelay
    const span = delay + attrs.EmitDuration
    const key = {}

    const function setOn(on: boolean)
      local open = windows[ref]

      if on and open == nil then
        open = {}
        windows[ref] = open
      end

      if open == nil then
        return
      end

      open[key] = if on then true else nil

      if next(open) == nil then
        windows[ref] = nil
      end
    end

    setOn(delay <= 0)
    sdk.hold(ctx, function()
      setOn(false)
    end)
    sdk.step(ctx, function(_, elapsed: number)
      setOn(elapsed >= delay and elapsed < span)
    end)
    sdk.window(ctx, span)

    return
  end

  if trailing(attrs) then
    afterimage(sdk, ctx, attrs, ref)

    return
  end

  const looped = ctx.constant

  const mark = {}

  -- frees the slot for the loop's next tick to play a held distortion anew
  const function letGo()
    if held[ref] == mark then
      held[ref] = nil
    end
  end

  if attrs.EmitDelay > 0 then
    sdk.wait(ctx, attrs.EmitDelay)
  end

  -- an Enabled loop or a window ticks on and on; the first tick past its delay plays one held distortion and the
  -- rest add nothing while it is held. a tick checks after its delay, so one emitted while another distortion is
  -- on but due to go before the delay ends still plays; a tick that waited past the end of its loop plays nothing
  if looped then
    if held[ref] or not sdk.looping(ctx) then
      return
    end

    held[ref] = mark
    sdk.hold(ctx, letGo)
  end

  const target = targetOf(ref, attrs.Target)
  -- a trail keeps this part's offset from its target, which a part left anywhere but on it throws far off
  const centered = attrs.CenterOnTarget and target ~= ref and attrs.Form ~= "Replicate"
  const start = if centered then CFrame.new(centerOf(target)) * ref.CFrame.Rotation else ref.CFrame
  const offset = frameOf(target):ToObjectSpace(start)
  const baseSize = ref.Size
  const form = attrs.Form
  const detail = attrs.Detail
  const invert = attrs.Invert and form ~= "Sheet"
  local tube, sources, shape = nil, nil, nil
  local pieces = nil
  -- an aura's shell tied to its parts, and where it was built
  local bound: skin.Skin? = nil
  local home = CFrame.identity

  sdk.getWriter(ctx, ref, "Transparency"):set(1)

  if form == "Trail" then
    tube = trail.new(detail, invert)
    shape = tube.shape
    pieces = { { shape = shape, cframe = start, size = Vector3.one * attrs.TrailWidth } }
  elseif form == "Replicate" then
    const replicateOpts = {
      budget = replicate.BUDGET[detail] or replicate.BUDGET.Medium,
      inflate = attrs.Inflate,
      detail = detail,
      -- a frame each, the shortest wait that is one
      pause = function()
        sdk.wait(ctx, 1e-3)
      end,
    }

    -- one shell around every part, bent to follow them as they move. a copy around each part, as the aura was, crossed
    -- the others at every joint and was a mesh to shade and send to the GPU for every part that moved
    sources = replicate.fused(target, replicateOpts)

    if #sources > 0 then
      -- the mesh in a frame of its own
      replicateOpts.pause()
    else
      sources = replicate.collect(target, replicateOpts)
    end

    if #sources == 0 then
      sdk.warn(ctx, "Replicate found no visible part to copy: pick a Target or put the effect inside a model")

      return
    end

    pieces = {}

    for i, source in sources do
      pieces[i] = source.piece
    end

    if sources[1].bones then
      replicateOpts.pause()
      bound = skin.bind(pieces[1].shape, pieces[1].cframe, pieces[1].size, sources[1].bones, BLEND)
      home = pieces[1].cframe
    end
  else
    shape = shapes.build(form, { detail = detail, invert = invert, ringThickness = attrs.RingThickness })
    pieces = { { shape = shape, cframe = start, size = baseSize } }
  end

  const built, glass = pcall(layers.new, pieces, {
    echo = if tube then 1 else attrs.EchoLayers,
    spread = attrs.EchoSpread,
    falloff = attrs.EchoFalloff,
  }, sdk.container(ctx))

  if not built then
    error(failed(glass), 0)
  end

  sdk.hold(ctx, function()
    layers.destroy(glass)
  end)

  const outs = {}

  for i in pieces do
    outs[i] = { normals = {}, alpha = {}, maxAlpha = 0, version = -1, t = 0 }
  end

  -- shaded at full strength: Strength fades the glass through its parts' Transparency
  const look = { strength = 1, wobble = 0, ripple = 0, swirl = 0 }

  lookFrom(look, attrs, form)
  const view =
    { cframe = start, size = baseSize, camera = Vector3.zero, t = 0, axis = Vector3.yAxis, sun = Vector3.yAxis }
  const faces = attrs.FaceCamera and FACING[form] == true
  const follow = attrs.Follow or tube ~= nil
  -- the aura's pose has changed, and its points are to be sent with its next shading
  local posed = false
  -- bumped by an edit the held distortion takes on, so every piece is shaded again
  local version = 0
  const fadeIn, fadeOut = attrs.FadeIn, attrs.FadeOut
  const growFrom, growTime = attrs.GrowFrom, attrs.GrowTime
  -- when the fade out starts: once the loop or window holding it stops ticking, or right after a single emit's fade in
  local release: number? = if looped then nil else fadeIn
  local now = 0
  local placed = start
  -- the rows' modifiers run over the effect's length, which a held piece outlasts: an end lane fading Strength out
  -- turned a trail still held on invisible once that length ran out. so the start lanes play from the top and wait
  -- at the hold, and the end lanes play from the release; a single emit keeps its timeline as it was
  const hold = math.max((ctx.duration or effect.duration(sdk, attrs)) - fadeOut, 0)
  const backdrop = RaycastParams.new()
  const hazed = haze.eased()
  local last = 0

  backdrop.FilterDescendantsInstances = { ref }

  sdk.step(ctx, function(_, elapsed: number)
    now = elapsed

    -- held while its loop ticks or another emit's window is on. letting go as the fade out starts frees the part
    -- for the next tick, so a hit soon after another plays again rather than waiting out the first one's fade
    if release == nil and not sdk.looping(ctx) and not windows[ref] then
      release = math.max(elapsed, fadeIn)
      letGo()
    end

    -- a held distortion follows an edit as it plays; one that changes how it is built lets it fade out while the loop
    -- builds the next
    if looped and release == nil then
      const fresh = sdk.refresh(ctx)

      if fresh ~= attrs and rebuilt(attrs, fresh) then
        letGo()
        release = math.max(elapsed, fadeIn)
      elseif fresh ~= attrs then
        attrs = fresh
        lookFrom(look, attrs, form)
        version += 1
      end
    end

    const camera = workspace.CurrentCamera

    if not camera then
      return
    end

    -- a trail always runs after its target, which may be gone by now
    if follow and target.Parent then
      placed = frameOf(target) * offset
    end

    const t = fade.lanes(elapsed, hold, release)
    const eased = fade.envelope(elapsed, fadeIn, fadeOut, release)
    const scale = attrs.Scale:at(t)
      * fade.grown(elapsed, growFrom, growTime)
      * fade.shrunk(elapsed, fadeOut, release, attrs.FadeSize)
      * fade.tail(eased)

    const strength = math.clamp(attrs.Strength:at(t) * eased, 0, 1)
    look.wobble = math.max(attrs.Wobble:at(t), 0)
    look.ripple = math.max(attrs.Ripple:at(t), 0)
    look.swirl = math.clamp(attrs.Swirl:at(t), -1, 1)
    view.camera = camera.CFrame.Position
    view.t = elapsed
    view.sun = Lighting:GetSunDirection()

    if tube and (release == nil or elapsed < release + fadeOut) then
      trail.push(tube, placed.Position, elapsed, attrs.TrailLength)
    end

    if strength <= 0 or scale <= 1e-3 then
      layers.setShown(glass, false)

      return
    end

    const under, beneath = haze.ease(hazed, elapsed - last, unhazed(placed.Position, view.camera, backdrop))

    last = elapsed

    cover(glass, attrs, t, strength, under, beneath)

    if sources then
      if bound then
        const frames = skin.snapshot(bound)
        const piece = sources[1].piece

        piece.cframe = skin.frame(bound, frames, home)

        -- a target that only moves carries the shell as it is
        if skin.moved(bound, frames) then
          skin.pose(bound, frames, piece.cframe, piece.size, piece.shape)
          outs[1].version = -1
          posed = true
        end
      else
        replicate.follow(sources)
      end

      local shown = 0

      view.axis = if target.Parent then frameOf(target).UpVector else Vector3.yAxis

      for i, source in sources do
        const piece = source.piece
        const out = outs[i]

        view.cframe = piece.cframe
        view.size = piece.size * scale
        layers.place(glass, i, view.cframe, view.size)
        layers.fade(glass, i, strength)

        if stale(out, look, view, version, false) then
          shading.frame(piece.shape, look, view, out)
          layers.write(glass, i, out, if posed then piece.shape.positions else nil)
          shaded(out, look, view, version)
          posed = false
        end

        shown = math.max(shown, out.maxAlpha)
      end

      layers.setShown(glass, shown > 0)

      return
    end

    if tube then
      -- Scale thickens the tube; the path keeps its length
      const width = attrs.TrailWidth * scale

      trail.update(
        tube,
        elapsed,
        { length = attrs.TrailLength, width = width, taper = attrs.Taper, camera = view.camera }
      )
      view.cframe, view.size, view.axis = tube.cframe, Vector3.one * width, tube.axis
    else
      const center = placed.Position
      const toCamera = view.camera - center

      view.cframe, view.size, view.axis = placed, baseSize * scale, placed.UpVector

      if toCamera.Magnitude > 1e-6 then
        if form == "Bubble" then
          view.axis = toCamera.Unit
        elseif faces then
          -- the shape's top toward the camera
          view.cframe = CFrame.lookAt(center, view.camera) * CFrame.Angles(-math.pi / 2, 0, 0)
          view.axis = toCamera.Unit
        end
      end
    end

    const out = outs[1]

    layers.place(glass, 1, view.cframe, view.size)
    layers.fade(glass, 1, strength)

    -- a trail's ribbon moves its own vertices every frame
    if tube or stale(out, look, view, version, false) then
      shading.frame(shape, look, view, out)
      layers.write(glass, 1, out, if tube then shape.positions else nil)
      shaded(out, look, view, version)
    end

    layers.setShown(glass, out.maxAlpha > 0)
  end, "late")

  -- held until the loop stops, then out over the fade
  while release == nil or now < (release :: number) + fadeOut do
    sdk.wait(ctx, 0.05)
  end
end

return effect
