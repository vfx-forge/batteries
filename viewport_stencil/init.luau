local _ = [[
VFX Forge battery: Viewport Stencil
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

const AssetService = game:GetService("AssetService")

const glow = require(script.glow)
const beams = require(script.beams)
const codec = require(script.codec)
const field = require(script.field)
const window = require(script.window)
const network = require(script.crack.network)
const crack_mesh = require(script.crack_mesh)

-- lifts the window off the real surface so it never fights it
const SURFACE_OFFSET = 0.075
-- overlapping stencils each take one of a few layers above it
const LAYER_STEP = 0.002
const LAYER_COUNT = 8
-- a crack's window reaches this far past its rim, in studs
const WINDOW_MARGIN = 1
-- built crack data (never instances) for fixed seeds, so the same crack emitted again skips the work; the oldest
-- goes once they hold more than this many bytes
const CACHE_BYTES = 8 * 1024 * 1024
-- past this the glow field's bake grows fast (42 to 81 ms at 10, about 175 at 30, measured in lune 2026-12-06)
const MAX_SPREAD = 10
-- how often a tick of the loop that could not open looks for an edit that might let it
const STALL_POLL = 0.25
-- snap casts from a little above the plate: a ray that starts on a surface misses it, and a plate a running snap
-- emit has carried down sits exactly on its surface (measured 2026-10-06)
const SNAP_LIFT = 0.5
-- a box collision skips the hull the engine works out for any other fidelity, which took 12 to 15 ms for the
-- crack's walls (measured 2026-11-29); nothing collides with these parts
const MESH_OPTIONS = { CollisionFidelity = Enum.CollisionFidelity.Box }

const LIGHTING = {
  -- shaded facets lit from inside, as the crack was tuned (2026-10-07): the window drawn brighter than the world so
  -- the slits read as glowing
  Crack = {
    ambient = Color3.fromRGB(190, 190, 190),
    lightColor = Color3.fromRGB(120, 120, 120),
    lightDirection = Vector3.new(-1, -0.6, -0.3),
    lightInfluence = 0,
    brightness = 1.8,
  },
  Glow = {
    ambient = Color3.fromRGB(255, 255, 255),
    lightColor = Color3.fromRGB(140, 140, 140),
    lightDirection = Vector3.new(-1, -1, -1),
    lightInfluence = 0,
    brightness = 1,
  },
  Realistic = {
    ambient = Color3.fromRGB(60, 60, 60),
    lightColor = Color3.fromRGB(200, 200, 200),
    lightDirection = Vector3.new(0, -1, 0),
    lightInfluence = 0,
    brightness = 1,
  },
  Blend = {
    ambient = Color3.fromRGB(120, 120, 120),
    lightColor = Color3.fromRGB(140, 140, 140),
    lightDirection = Vector3.new(-1, -1, -1),
    lightInfluence = 1,
    brightness = 1,
  },
}

const rng = Random.new()

const effect = {}

-- the plates an Enabled loop is holding a stencil on, so the loop's later ticks add none
const held: { [Instance]: {} } = {}
-- what a held stencil that let go for an edit leaves for the one its loop opens next: the crack it grew and where,
-- with the CFrame a snap held the plate at
const replaced: { [Instance]: { seed: number?, surface: CFrame, plate: CFrame?, attrs: any } } = {}
-- the layer the next stencil takes, round the few there are, so two that overlap rarely share one
local nextLayer = 0
-- built crack data by its rows, oldest first in the order, and the bytes they hold
const cache: { [string]: any } = {}
const cacheOrder: { string } = {}
local cacheBytes = 0

effect.sdk_version = 1
effect.id = "viewport_stencil"
effect.display = { name = "Viewport Stencil", icon = "regular/aperture", category = "meshes" }
effect.classifier = "BasePart.ForgeViewportStencil"
-- left Enabled, one stencil stays open until Enabled goes off
effect.constant = true
-- the content model is played by this effect, not by the built-in model effect, and the template Beam only lends
-- its look
effect.components = "Model, Beam"

const function notSnap(_: SDK.Ctx, attrs: any): boolean
  return attrs.Placement ~= "Snap"
end

const function notCustom(_: SDK.Ctx, attrs: any): boolean
  return attrs.LightingPreset ~= "Custom"
end

const function notCrack(_: SDK.Ctx, attrs: any): boolean
  return attrs.Content ~= "Crack"
end

const function noGlow(_: SDK.Ctx, attrs: any): boolean
  return attrs.Content ~= "Crack" or not attrs.Glow
end

const function noShade(_: SDK.Ctx, attrs: any): boolean
  return attrs.Content ~= "Crack" or not attrs.Shade
end

const function noBeams(_: SDK.Ctx, attrs: any): boolean
  return attrs.Content ~= "Crack" or not attrs.Beams
end

const function noSeparateBeams(ctx: SDK.Ctx, attrs: any): boolean
  return noBeams(ctx, attrs) or attrs.BeamStyle == "Connected"
end

effect.layout = {
  { title = "Emit", entries = { "Enabled", "EmitDelay", "OpenTime", "EmitDuration", "FadeOut" } },
  { title = "Placement", entries = { "Placement", "Reach", "RandomRotation" } },
  { title = "Look", entries = { "Opacity", "Scale" } },
  { title = "Content", entries = { "Content", "Seed", "Growth" } },
  {
    title = "Shape",
    entries = { "Radius", "Rays", "Forks", "Links", "Reachers", "Fray", "Wobble" },
    hidden = notCrack,
  },
  { title = "Crack", entries = { "CrackWidth", "CrackDepth", "CrackColor", "HotColor", "Core" }, hidden = notCrack },
  { title = "Glow", entries = { "Glow", "GlowSpread", "GlowIntensity" }, hidden = notCrack },
  { title = "Shade", entries = { "Shade", "Darkness" }, hidden = notCrack },
  {
    title = "Beams",
    entries = { "Beams", "BeamStyle", "BeamColor", "BeamHeight", "BeamWidth", "BeamOpacity", "BeamSpacing" },
    hidden = notCrack,
  },
  {
    title = "Lighting",
    entries = { "LightingPreset", "Brightness", "Ambient", "LightColor", "LightDirection", "LightInfluence" },
  },
}

function effect.params(sdk: SDK.V1): SDK.Params
  return {
    attributes = {
      EmitDelay = sdk.knob(0):min(0):unit("seconds"):label("Delay"):hint("Seconds before the stencil opens."),
      Placement = sdk.knob("AsPlaced"):options({ "AsPlaced", "Snap" }):label("Mode"):hint(
        "AsPlaced opens on the plate's top face. Snap casts down from the plate and opens on what it hits."
      ),
      Reach = sdk
        .knob(10)
        :min(0)
        :unit("studs")
        :hidden(notSnap)
        :label("Reach")
        :hint("How far below the plate Snap looks for a surface. Nothing hit, nothing shown."),
      RandomRotation = sdk.knob(true):label("Rotate"):hint(
        "Turns the stencil to a random angle around the surface on every emit, so repeats differ."
      ),
      Enabled = sdk.knob(false):label("Enabled"):hint(
        "On, it opens once and stays open until switched off, then fades. Off, an emit keeps it open for Duration."
      ),
      OpenTime = sdk
        .knob(0.6)
        :min(0)
        :unit("seconds")
        :label("Open")
        :hint("Seconds the crack takes to spread to its Growth, or a model to fade in. 0 opens at once."),
      EmitDuration = sdk.knob(2):min(0):unit("seconds"):label("Duration"):hint(
        "Seconds an emit keeps it open, its opening included, as if Enabled were on for that long. 0 opens it and fades it straight away."
      ),
      FadeOut = sdk
        .knob(0.5)
        :min(0)
        :unit("seconds")
        :label("Fade")
        :hint("Seconds it takes to fade away. 0 shuts at once."),
      Opacity = sdk
        .knob(1)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :label("Opacity")
        :hint("How solid the stencil looks, its glow and beams included, on top of its fades."),
      Scale = sdk
        .knob(1)
        :min(0)
        :mod()
        :label("Scale")
        :hint("Size of the opening and everything in it. Animate it from 0 for a burst open."),
      Content = sdk
        .knob("Crack")
        :options({ "Crack", "Model" })
        :label("Content")
        :hint("Crack builds a glowing crack network. Model shows the plate's child Model through the opening."),
      Seed = sdk
        .knob(0)
        :min(0)
        :seed()
        :hidden(notCrack)
        :label("Seed")
        :hint("0 makes a new crack on every emit. Any other number always makes the same crack."),
      Growth = sdk
        .knob(1)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :hidden(notCrack)
        :label("Growth")
        :hint("How far the crack spreads from its center once open: 0 shut, 1 fully open."),
      Radius = sdk
        .knob(NumberRange.new(14, 16))
        :min(1)
        :unit("studs")
        :label("Radius")
        :hint("How far the main cracks reach. Everything scales with it. Past about 60 the glow softens."),
      Rays = sdk.knob(NumberRange.new(5, 7)):min(3):max(9):label("Rays"):hint("How many main cracks leave the center."),
      Forks = sdk
        .knob(0.5)
        :min(0)
        :max(1)
        :slider(0, 1)
        :label("Forks")
        :hint("Share of the main cracks that fork in two, into the emptiest gaps."),
      Links = sdk
        .knob(NumberRange.new(1, 2))
        :min(0)
        :max(4)
        :label("Links")
        :hint("Short cracks joining main cracks near the center, each closing off a small plate."),
      Reachers = sdk
        .knob(0.85)
        :min(0)
        :max(1)
        :slider(0, 1)
        :label("Reachers")
        :hint("Chance that a main crack sends a thin crack toward its neighbor, stopping short of it."),
      Fray = sdk
        .knob(2)
        :min(0)
        :max(3)
        :slider(0, 3)
        :label("Fray")
        :hint("How many thin cracks a main crack's tip splits into. Each ends in a hairline."),
      Wobble = sdk
        .knob(1)
        :min(0)
        :max(2)
        :slider(0, 2)
        :places(1)
        :label("Wobble")
        :hint("How much the cracks bend between their corners. 0 keeps them straight."),
      CrackWidth = sdk
        .knob(1)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :label("Width")
        :hint("Narrows every slit: 1 opens them as wide as the crack grew them, 0 shuts them."),
      CrackDepth = sdk
        .knob(2.5)
        :min(0)
        :unit("studs")
        :mod()
        :label("Depth")
        :hint("How deep the slits go, thin ones included."),
      CrackColor = sdk
        .knob(Color3.fromRGB(145, 50, 255))
        :mod()
        :label("Color")
        :hint("Color of the slits and their glow."),
      HotColor = sdk
        .knob(Color3.fromRGB(215, 160, 255))
        :mod()
        :label("Hot")
        :hint("Color at the bottom of the slits and along the middle of the widest."),
      Core = sdk
        .knob(0.6)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :label("Core")
        :hint("How far the slits' bottoms and the glow's middle turn to the hot color. 0 leaves them plain."),
      Glow = sdk.knob(true):label("Glow"):hint("Glow on the surface around the slits."),
      GlowSpread = sdk
        .knob(3)
        :min(0)
        :max(MAX_SPREAD)
        :slider(0, MAX_SPREAD)
        :places(1)
        :hidden(noGlow)
        :label("Spread")
        :hint(
          "How far the glow reaches from the slits, 0 to 10; wider slits reach further. Set when the crack is made."
        ),
      GlowIntensity = sdk
        .knob(2)
        :min(0)
        :mod()
        :hidden(noGlow)
        :label("Intensity")
        :hint("How bright the glow is. Bloom in Lighting picks it up above 1."),
      Shade = sdk.knob(false):label("Shade"):hint("Darkens the surface along the crack edges."),
      Darkness = sdk
        .knob(0.3)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :hidden(noShade)
        :label("Darkness")
        :hint("How dark the edges get."),
      Beams = sdk.knob(false):label("Beams"):hint(
        "Light rising out of the crack. Turning it on adds a Beam named Beams to the plate: set its Texture, Color, Transparency, light, Segments and curve, and Width0 and Width1 as a scale, and every beam takes them."
      ),
      BeamStyle = sdk.knob("Separate"):options({ "Separate", "Connected" }):hidden(noBeams):label("Style"):hint(
        "Separate stands a beam at each spot along the main cracks. Connected runs one upright curtain along each, every beam ending where the next starts."
      ),
      BeamColor = sdk
        .knob(Color3.fromRGB(190, 110, 255))
        :mod()
        :hidden(noBeams)
        :label("Color")
        :hint("Color of the beams."),
      BeamHeight = sdk.knob(3):min(0):unit("studs"):mod():hidden(noBeams):label("Height"):hint(
        "How high the beams rise. A connected curtain is this high over the widest slit and lower toward the tips."
      ),
      BeamWidth = sdk
        .knob(0.6)
        :min(0)
        :unit("studs")
        :mod()
        :hidden(noSeparateBeams)
        :label("Width")
        :hint("Width of a beam where the slit is widest; narrower where the slit narrows."),
      BeamOpacity = sdk
        .knob(0.6)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :hidden(noBeams)
        :label("Opacity")
        :hint("How solid the beams are. A separate beam fades out toward its top."),
      BeamSpacing = sdk
        .knob(1.5)
        :min(0.5)
        :unit("studs")
        :hidden(noBeams)
        :label("Spacing")
        :hint("Distance between beams along the main cracks, or between a curtain's bends."),
      LightingPreset = sdk
        .knob("Crack")
        :options({ "Crack", "Glow", "Realistic", "Blend", "Custom" })
        :label("Preset")
        :hint(
          "Crack: shaded facets, lit from inside. Glow: evenly lit. Realistic: dark, lit from above. Blend: shaded and tinted by lights nearby."
        ),
      Brightness = sdk
        .knob(1)
        :min(0)
        :slider(0, 5)
        :places(1)
        :mod()
        :label("Brightness")
        :hint("Multiplies the light inside the opening. Above 1 for glowing cracks."),
      Ambient = sdk
        .knob(Color3.fromRGB(255, 255, 255))
        :recolor(false)
        :hidden(notCustom)
        :label("Ambient")
        :hint("Light reaching every face inside the opening."),
      LightColor = sdk
        .knob(Color3.fromRGB(140, 140, 140))
        :recolor(false)
        :hidden(notCustom)
        :label("Light")
        :hint("Color of the one directional light inside the opening."),
      LightDirection = sdk
        .knob(Vector3.new(-1, -1, -1))
        :hidden(notCustom)
        :label("Direction")
        :hint("The way that light travels, in world space. (0, -1, 0) shines straight down."),
      LightInfluence = sdk
        .knob(1)
        :min(0)
        :max(1)
        :slider(0, 1)
        :hidden(notCustom)
        :label("Influence")
        :hint("How much the lights near the stencil tint it. 0 ignores them."),
    },
  }
end

-- the delay is left out, as a built-in leaves it out: an end lane runs out at this length from the moment the
-- stencil opens
function effect.duration(_: SDK.V1, attrs: any)
  return math.max(attrs.OpenTime, attrs.EmitDuration) + attrs.FadeOut
end

-- how far open the stencil is at `t`, eased out so a crack bursts open and settles
const function opened(t: number, time: number): number
  if time <= 0 or t >= time then
    return 1
  end

  const x = 1 - t / time

  return 1 - x * x
end

-- how much of its opacity is left at `t`, once the fade out started at `release`
const function faded(t: number, fadeOut: number, release: number?): number
  if release == nil or t < release then
    return 1
  end

  if fadeOut <= 0 then
    return 0
  end

  return 1 - math.clamp((t - release) / fadeOut, 0, 1)
end

function effect.template(_: SDK.V1)
  const plate = Instance.new("Part")

  plate.Name = "ViewportStencil"
  plate.Size = Vector3.new(6, 0.2, 6)
  plate.Transparency = 1
  plate.Anchored = true
  plate.CanCollide = false
  plate.CanQuery = false
  plate.CanTouch = false
  plate.CastShadow = false
  plate:AddTag("ForgeViewportStencil")

  return plate
end

-- the offset from the stencil cframe to the model pivot that puts the model's top flush with the surface
const function modelOffset(model: Model): CFrame
  const primary = model.PrimaryPart

  if primary then
    return (primary.CFrame * CFrame.new(0, primary.Size.Y / 2, 0)):ToObjectSpace(model:GetPivot())
  end

  const boxCFrame, boxSize = model:GetBoundingBox()

  return (boxCFrame * CFrame.new(0, boxSize.Y / 2, 0)):ToObjectSpace(model:GetPivot())
end

-- a surface point with its up vector along normal, turned to keep the plate's own heading where it can
const function alongNormal(position: Vector3, normal: Vector3, heading: CFrame): CFrame
  const up = normal.Unit
  local look = heading.LookVector - up * heading.LookVector:Dot(up)

  if look.Magnitude < 1e-3 then
    look = heading.RightVector - up * heading.RightVector:Dot(up)
  end

  const back = -look.Unit

  return CFrame.fromMatrix(position, up:Cross(back), up, back)
end

-- the stencil cframe on the surface, or nil when snap finds nothing; snap carries the plate (and what it holds)
-- onto the surface through a writer, and answers the CFrame it wrote second
const function placement(sdk: SDK.V1, ctx: SDK.Ctx, plate: BasePart, attrs: any): (CFrame?, CFrame?)
  const top = plate.CFrame * CFrame.new(0, plate.Size.Y / 2, 0)
  local cframe = top
  local carried = nil

  if attrs.Placement == "Snap" then
    const exclude: { Instance } = { plate }
    -- the editor's sandbox answers nil for players (measured 2026-10-06); there are no characters there anyway
    const players = game:GetService("Players")

    if players then
      for _, player in players:GetPlayers() do
        if player.Character then
          table.insert(exclude, player.Character)
        end
      end
    end

    const params = RaycastParams.new()

    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = exclude

    const origin = top.Position + top.UpVector * SNAP_LIFT
    const hit = workspace:Raycast(origin, -top.UpVector * (attrs.Reach + SNAP_LIFT), params)

    if not hit then
      return nil, nil
    end

    cframe = alongNormal(hit.Position, hit.Normal, top)
    carried = cframe * CFrame.new(0, -plate.Size.Y / 2, 0)
    sdk.getWriter(ctx, plate, "CFrame"):set(carried)
  end

  if attrs.RandomRotation then
    cframe *= CFrame.Angles(0, rng:NextNumber(0, 2 * math.pi), 0)
  end

  return cframe, carried
end

const function crackFrame(attrs: any, k: number): crack_mesh.Frame
  -- the crack mesh is in base units and scaled by k, so the depth, given in studs, is divided by it
  return {
    growth = attrs.Growth.value,
    -- the mask is traced at width 1, so a wider slit would sit under it
    width = math.clamp(attrs.CrackWidth.value, 0, 1),
    depth = attrs.CrackDepth.value / k,
    color = attrs.CrackColor.value,
    hot = attrs.HotColor.value,
    core = attrs.Core.value,
  }
end

const function pick(r: Random, range: NumberRange): number
  return r:NextNumber(range.Min, range.Max)
end

-- an emit's crack data: its network's main cracks, its outline and mask, its glow field when Glow or Shade shows,
-- and k, the factor from base units to studs; nil when the seed grows no crack. the network draws from the seed's own
-- stream, the ranges from the next one, so a range never shifts the network. built off the main thread, so this
-- yields a frame or more unless the crack is cached
const function crackData(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any, kept: number?): any?
  local seed = math.round(attrs.Seed)

  -- a random seed's crack kept through an edit, so the edit reshapes that crack instead of growing another
  if seed <= 0 and kept then
    seed = kept
  end

  const fixed = seed > 0

  if not fixed then
    seed = rng:NextInteger(1, 2 ^ 31 - 2)
  end

  const pickRng = Random.new(seed + 1)
  const radius = pick(pickRng, attrs.Radius)
  const k = radius / network.R
  const lit = attrs.Glow or attrs.Shade
  const job = {
    kind = "shapes",
    seed = seed,
    rays = math.round(pick(pickRng, attrs.Rays)),
    forks = attrs.Forks,
    linksMin = attrs.Links.Min,
    linksMax = attrs.Links.Max,
    reachers = attrs.Reachers,
    fray = math.round(attrs.Fray),
    wobble = attrs.Wobble,
    margin = WINDOW_MARGIN / k,
    spread = math.clamp(attrs.GlowSpread, 0, MAX_SPREAD),
    k = k,
  }
  const key = if fixed
    then table.concat({
      seed,
      radius,
      job.rays,
      job.forks,
      job.linksMin,
      job.linksMax,
      job.reachers,
      job.fray,
      job.wobble,
      if lit then job.spread else "unlit",
    }, "|")
    else nil

  if key and cache[key] then
    return cache[key]
  end

  const jobs = { job }

  -- with Glow and Shade off nothing shows the field, so it is not baked
  if lit then
    const fieldJob = table.clone(job)

    fieldJob.kind = "field"
    table.insert(jobs, fieldJob)
  end

  const answers = sdk.parallel(ctx, script.kernel, jobs)
  const shaped = answers[1] :: buffer

  if buffer.len(shaped) == 0 then
    return nil
  end

  -- another emit of the same crack may have landed while this one waited
  if key and cache[key] then
    return cache[key]
  end

  const net, shapes = codec.readShapes(shaped)
  const data = {
    seed = seed,
    net = net,
    shapes = shapes,
    field = if lit then codec.readField(answers[2], field.BUFFERS) else nil,
    k = k,
    -- about what the decoded tables and buffers hold: a vector read back takes about three times its bytes
    bytes = 3 * buffer.len(shaped) + (if lit then buffer.len(answers[2]) else 0),
  }

  if key then
    cache[key] = data
    cacheBytes += data.bytes
    table.insert(cacheOrder, key)

    while cacheBytes > CACHE_BYTES and #cacheOrder > 1 do
      const oldest = table.remove(cacheOrder, 1) :: string

      cacheBytes -= cache[oldest].bytes
      cache[oldest] = nil
    end
  end

  return data
end

-- a mesh part showing an editable mesh, or nil with the reason it could not be made
const function meshPart(editable: EditableMesh, name: string): (MeshPart?, string?)
  const made, part = pcall(AssetService.CreateMeshPartAsync, AssetService, Content.fromObject(editable), MESH_OPTIONS)

  if not made then
    return nil, `could not make a mesh part of the crack ({part})`
  end

  part.Name = name
  part.Anchored = true
  part.CanCollide = false
  part.CanQuery = false
  part.CanTouch = false
  part.CastShadow = false
  -- a mesh part from an editable mesh draws its vertices relative to its CFrame, not around its bounds' center:
  -- set on the bounds' center, the crack sank half its depth and slid aside (measured 2026-10-07)
  part.CFrame = CFrame.identity

  return part, nil
end

-- a crack as a model for the window, held, with the mesh it shows, the window's side in studs and the crack's data;
-- nil and the reason when it cannot be built
const function buildCrack(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any, kept: number?): (Model?, any, number, any, string?)
  const data = crackData(sdk, ctx, attrs, kept)

  if not data then
    return nil, nil, 0, nil, "ViewportStencil could not grow a crack from this seed"
  end

  const shapes, k = data.shapes, data.k
  const empty = #shapes.loops == 0 and #shapes.strips == 0

  if empty then
    sdk.warn(ctx, "ViewportStencil's crack has no slit wide enough to show; playing the glow only")
  end

  -- built fully open, so the mesh parts take the crack's full bounds; the emit's growth is placed as it plays
  const frame = crackFrame(attrs, k)

  frame.growth = 1

  const crack, reason = crack_mesh.build(shapes, data.net.maxT, frame)

  if not crack then
    return nil, nil, 0, nil, `ViewportStencil's crack could not be built: {reason}`
  end

  -- held before anything else can fail, so neither is left behind
  sdk.hold(ctx, function()
    crack.editable:Destroy()
  end)

  sdk.hold(ctx, function()
    crack.mask:Destroy()
  end)

  -- the model pivots on an anchor at the crack's center, flush with the surface, where the mesh parts' origins are
  const model = sdk.hold(ctx, Instance.new("Model"))
  const anchor = Instance.new("Part")

  model.Name = "Crack"
  anchor.Name = "Center"
  anchor.Anchored = true
  anchor.CanCollide = false
  anchor.CanQuery = false
  anchor.CanTouch = false
  anchor.Transparency = 1
  anchor.Size = Vector3.new(0.05, 0.05, 0.05)
  anchor.CFrame = CFrame.new(0, -0.025, 0)
  anchor.Parent = model
  model.PrimaryPart = anchor

  if not empty then
    const walls, wallsReason = meshPart(crack.editable, "Crack")

    if not walls then
      return nil, nil, 0, nil, `ViewportStencil's crack could not be built: {wallsReason}`
    end

    -- the vertex colors alone, which a white part does not tint. not neon: in a viewport frame neon draws over the
    -- mask, and the plates stop hiding the walls behind them (measured 2026-10-07)
    walls.Color = Color3.new(1, 1, 1)
    walls.Material = Enum.Material.SmoothPlastic
    walls.Parent = model
  end

  const plane, planeReason = meshPart(crack.mask, "CrackMask")

  if not plane then
    return nil, nil, 0, nil, `ViewportStencil's crack could not be built: {planeReason}`
  end

  plane.Parent = model
  model:ScaleTo(k)

  return model, crack, 2 * (crack_mesh.extent(shapes) * k + WINDOW_MARGIN), data, nil
end

-- the plate's own model as the window's content, the plate's parts hidden while it plays; nil and the reason when
-- the plate holds none
const function contentModel(sdk: SDK.V1, ctx: SDK.Ctx, plate: BasePart): (Model?, string?)
  const content = plate:FindFirstChildWhichIsA("Model")

  if not content or not content:FindFirstChildWhichIsA("BasePart", true) then
    return nil, "ViewportStencil's Model content needs a child Model with at least one part"
  end

  -- cloned before any writer touches the content
  const clone = sdk.hold(ctx, content:Clone())

  -- the copy lives under the player's gui, where a LocalScript in it would run a second time beside the model's own
  for _, item in clone:GetDescendants() do
    if item:IsA("LuaSourceContainer") then
      item:Destroy()
    elseif item:IsA("BasePart") then
      item.Anchored = true
    end
  end

  for _, part in content:GetDescendants() do
    if part:IsA("BasePart") then
      sdk.getWriter(ctx, part, "LocalTransparencyModifier"):set(1)
    end
  end

  return clone, nil
end

const function invisiblePart(name: string): Part
  const part = Instance.new("Part")

  part.Name = name
  part.Archivable = false
  part.Locked = true
  part.Anchored = true
  part.CanCollide = false
  part.CanQuery = false
  part.CanTouch = false
  part.CastShadow = false
  part.Transparency = 1
  part.Size = Vector3.one * 0.05

  return part
end

-- the Beam on the plate every beam takes its look from, added the first time beams play and never taken away, so the
-- artist restyles the beams on it; nil when the plate cannot take a child here, and the beams play in the default look
const function beamTemplate(sdk: SDK.V1, ctx: SDK.Ctx, plate: BasePart): Beam?
  const found = plate:FindFirstChildWhichIsA("Beam")

  if found then
    return found
  end

  const made = beams.template()
  const placed, reason = pcall(function()
    made.Parent = plate
  end)

  if not placed then
    made:Destroy()
    sdk.warn(
      ctx,
      `ViewportStencil could not add its Beam template to the plate; add a Beam to restyle the beams ({reason})`
    )

    return nil
  end

  return made
end

-- the glow, the shade and the beams over the surface around a crack's window, following the crack's growth, its
-- width and colors, and the stencil's opacity and scale; reshaped at most once a frame, in the late step. `lift` is
-- the stencil's layer, in studs
const function playCrack(
  sdk: SDK.V1,
  ctx: SDK.Ctx,
  attrs: any,
  crack: any,
  data: any,
  surface: CFrame,
  look: any,
  lift: number
)
  const k = data.k
  const frame = crackFrame(attrs, k)
  local reshape, recolor, relight = false, false, false

  -- a row of the crack itself reshapes it and everything that follows its growth
  const function marks(row: any, write: (value: any) -> ())
    sdk.apply(ctx, row, function(value: any)
      write(value)
      reshape, relight = true, true
    end)
  end

  -- a color row of the crack, which moves no vertex
  const function paints(row: any, write: (value: any) -> ())
    sdk.apply(ctx, row, function(value: any)
      write(value)
      recolor, relight = true, true
    end)
  end

  -- a row of the glow or the beams alone
  const function lights(row: any, write: (value: any) -> ())
    sdk.apply(ctx, row, function(value: any)
      write(value)
      relight = true
    end)
  end

  local growth = attrs.Growth.value
  local open = -1

  marks(attrs.Growth, function(value: number)
    growth = value
  end)

  marks(attrs.CrackWidth, function(width: number)
    frame.width = math.clamp(width, 0, 1)
  end)

  marks(attrs.CrackDepth, function(depth: number)
    frame.depth = depth / k
  end)

  paints(attrs.CrackColor, function(color: Color3)
    frame.color = color
  end)

  paints(attrs.HotColor, function(hot: Color3)
    frame.hot = hot
  end)

  paints(attrs.Core, function(core: number)
    frame.core = core
  end)

  local lit, litFrame = nil, nil

  if attrs.Glow or attrs.Shade then
    const made, reason = glow.build(data.field, { glow = attrs.Glow, shade = attrs.Shade })

    -- the window plays on without its glow
    if not made then
      sdk.warn(ctx, `ViewportStencil's glow could not be made: {reason}`)
    end

    lit = made
  end

  if lit then
    for _, image in lit.images do
      sdk.hold(ctx, function()
        image:Destroy()
      end)
    end

    sdk.hold(ctx, lit.part)
    lit.part.Parent = sdk.container(ctx)
    litFrame = {
      growth = frame.growth,
      maxT = data.net.maxT,
      color = frame.color,
      hot = frame.hot,
      core = frame.core,
      intensity = attrs.GlowIntensity.value,
      darkness = attrs.Darkness.value,
      opacity = 1,
      scale = k,
      lift = lift,
    }

    lights(attrs.GlowIntensity, function(intensity: number)
      litFrame.intensity = intensity
    end)

    lights(attrs.Darkness, function(darkness: number)
      litFrame.darkness = darkness
    end)
  end

  local rays, rayFrame = nil, nil
  local template: Beam? = nil
  local relook = false

  if attrs.Beams then
    const holder = sdk.hold(ctx, invisiblePart("CrackBeams"))
    template = beamTemplate(sdk, ctx, ctx.ref :: BasePart)

    const style = beams.look(template or beams.template())

    holder.CFrame = surface
    -- spacing is in studs, the network in base units
    rays = beams.build(data.net, attrs.BeamSpacing / k, holder, style, attrs.BeamStyle == "Connected")
    holder.Parent = sdk.container(ctx)

    -- the template restyles the beams as it is edited, while the stencil plays
    if template then
      sdk.hold(
        ctx,
        template.Changed:Connect(function()
          relook, relight = true, true
        end)
      )
    end

    rayFrame = {
      growth = frame.growth,
      maxT = data.net.maxT,
      crackWidth = frame.width,
      height = attrs.BeamHeight.value,
      width = attrs.BeamWidth.value,
      opacity = attrs.BeamOpacity.value,
      ownOpacity = attrs.BeamOpacity.value,
      color = attrs.BeamColor.value,
      scale = k,
      stencilScale = 1,
    }

    lights(attrs.BeamHeight, function(height: number)
      rayFrame.height = height
    end)

    lights(attrs.BeamWidth, function(width: number)
      rayFrame.width = width
    end)

    lights(attrs.BeamOpacity, function(opacity: number)
      rayFrame.ownOpacity = opacity
    end)

    lights(attrs.BeamColor, function(color: Color3)
      rayFrame.color = color
    end)
  end

  local lastOpacity, lastScale = nil, nil

  const function place()
    -- the crack spreads to its Growth as the stencil opens
    if look.open ~= open then
      open = look.open
      reshape, relight = true, true
    end

    frame.growth = growth * open

    -- the stencil's own opacity and scale, which the window's rows write, move the glow and the beams too
    if look.opacity ~= lastOpacity or look.scale ~= lastScale then
      lastOpacity, lastScale = look.opacity, look.scale
      relight = true
    end

    if reshape then
      reshape = false
      crack_mesh.place(crack, frame)
    end

    if recolor then
      recolor = false
      crack_mesh.recolor(crack, frame)
    end

    if not relight then
      return
    end

    relight = false

    if lit then
      litFrame.growth = frame.growth
      litFrame.color, litFrame.hot, litFrame.core = frame.color, frame.hot, frame.core
      litFrame.opacity = look.opacity
      litFrame.scale = k * look.scale
      glow.place(lit, litFrame, surface)
    end

    if rays then
      if relook and template then
        relook = false
        beams.relook(rays, beams.look(template))
      end

      rayFrame.growth = frame.growth
      rayFrame.crackWidth = frame.width
      rayFrame.opacity = rayFrame.ownOpacity * look.opacity
      rayFrame.scale = k * look.scale
      rayFrame.stencilScale = look.scale
      beams.place(rays, rayFrame)
    end
  end

  place()
  sdk.step(ctx, place, "late")
end

-- rows a held stencil takes on as it plays; an edit to any other row in the layout lets it go for its loop to open
-- it anew, as the built-in lightning does
const LIVE = {
  Scale = true,
  Opacity = true,
  FadeOut = true,
  Ambient = true,
  Brightness = true,
  LightColor = true,
  LightDirection = true,
  LightInfluence = true,
  LightingPreset = true,
}
-- rows that only time an emit, which a held stencil has played past
const TIMING = { Enabled = true, EmitDelay = true, OpenTime = true, EmitDuration = true }
const PLACEMENT = { "Placement", "Reach", "RandomRotation" }

const function rowsOf(entries: { any }, into: { string })
  for _, entry in entries do
    if type(entry) == "string" then
      table.insert(into, entry)
    else
      rowsOf(entry.entries, into)
    end
  end

  return into
end

const ROWS = rowsOf(effect.layout, {})

-- a row read again is a new Track even when nothing about it moved
const function same(old: any, new: any): boolean
  if type(old) == "table" and type(new) == "table" then
    return old.value == new.value and old.animated == new.animated and old.duration == new.duration
  end

  return old == new
end

-- whether an edit changes how the stencil is built; a live row that modifiers move runs on its first track, so a
-- change to its modifiers rebuilds too
const function rebuilt(old: any, new: any): boolean
  for _, name in ROWS do
    const a, b = old[name], new[name]

    if TIMING[name] or same(a, b) then
      continue
    end

    if not LIVE[name] or (type(b) == "table" and (b.animated or a.animated)) then
      return true
    end
  end

  return false
end

const function valueOf(row: any): any
  return if type(row) == "table" then row.value else row
end

-- an emit that cannot open says why and ends; a tick of the loop instead holds the loop's slot until a row changes
-- or the loop stops, so the ticks after it do not pay for the same failure again
const function stalled(sdk: SDK.V1, ctx: SDK.Ctx, reason: string)
  if not ctx.constant then
    error(reason, 0)
  end

  sdk.warn(ctx, reason)

  const seen = sdk.refresh(ctx)

  while sdk.looping(ctx) and sdk.refresh(ctx) == seen do
    sdk.wait(ctx, STALL_POLL)
  end
end

function effect.emit(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any)
  if sdk.context() == "server" then
    return
  end

  const plate = ctx.ref :: BasePart

  -- an emit while the plate's Enabled loop holds a stencil open leaves the plate to it, as a built-in leaves one to
  -- its loop
  if not ctx.constant and held[plate] then
    return
  end

  const mark = {}
  -- what this stencil leaves its loop's next one after an edit that changes how it is built
  local handed = nil

  -- frees the slot for the loop's next tick to open a held stencil anew
  const function letGo()
    if held[plate] == mark then
      held[plate] = nil
    end
  end

  -- a handover no tick took, once the loop stopped, would leave a later loop the old crack and place
  const function forget()
    if handed and replaced[plate] == handed then
      replaced[plate] = nil
    end
  end

  -- left Enabled, the loop ticks on and on; the first tick opens one held stencil and the rest add nothing. Duration
  -- is no loop: each emit opens a stencil of its own, so emits that overlap stack
  if ctx.constant then
    if held[plate] then
      return
    end

    held[plate] = mark
    sdk.hold(ctx, letGo)
    sdk.hold(ctx, forget)
  end

  -- one that let go for an edit: this one takes its crack and its place and shows open at once
  const resumed = if ctx.constant then replaced[plate] else nil

  if resumed then
    replaced[plate] = nil
  end

  local moved = resumed == nil

  for _, name in PLACEMENT do
    if resumed and not same(resumed.attrs[name], attrs[name]) then
      moved = true
    end
  end

  -- placed first, since a snap that hits nothing (an ability striking the air) shows nothing and should cost no
  -- build, and before the delay, so the plate's other children play where the stencil opens
  local surface, carried = nil, nil

  if moved then
    surface, carried = placement(sdk, ctx, plate, attrs)
  else
    const kept = resumed :: any

    surface, carried = kept.surface, kept.plate

    -- the stencil it takes over held the plate where its snap put it, and lets go as it fades
    if carried then
      sdk.getWriter(ctx, plate, "CFrame"):set(carried)
    end
  end

  if not surface then
    return
  end

  local content: Model?, crack, side, data, reason = nil, nil, 0, nil, nil

  if attrs.Content == "Crack" then
    content, crack, side, data, reason = buildCrack(sdk, ctx, attrs, if resumed then resumed.seed else nil)
  else
    content, reason = contentModel(sdk, ctx, plate)
  end

  if not content then
    stalled(sdk, ctx, reason :: string)

    return
  end

  const inside: Model = content

  -- a stencil that takes over from an edit shows at once
  if attrs.EmitDelay > 0 and not resumed then
    sdk.wait(ctx, attrs.EmitDelay)
  end

  -- a crack sizes its own window; the plate only places it
  const size = if side > 0 then Vector2.new(side, side) else Vector2.new(plate.Size.X, plate.Size.Z)
  const layer = nextLayer * LAYER_STEP

  nextLayer = (nextLayer + 1) % LAYER_COUNT

  const view = window.new(sdk.container(ctx), sdk.guiRoot(ctx), SURFACE_OFFSET + layer)
  local boost, brightness = 1, 1

  const function light(rows: any)
    const preset = LIGHTING[rows.LightingPreset]

    boost = if preset then preset.brightness else 1
    view.viewport.Ambient = if preset then preset.ambient else rows.Ambient
    view.viewport.LightColor = if preset then preset.lightColor else rows.LightColor
    view.viewport.LightDirection = if preset then preset.lightDirection else rows.LightDirection
    view.surfaceGui.LightInfluence = if preset then preset.lightInfluence else rows.LightInfluence
    view.surfaceGui.Brightness = brightness * boost
  end

  sdk.hold(ctx, view.part)
  sdk.hold(ctx, view.surfaceGui)
  light(attrs)
  inside.Parent = view.viewport
  window.place(view, surface, size)

  const offset = modelOffset(inside)
  const baseScale = inside:GetScale()
  const openTime = if resumed then 0 else attrs.OpenTime
  local fadeOut = attrs.FadeOut
  -- a model has no growth to open, so it fades in instead
  const fadesIn = crack == nil
  -- an opacity no fade gives, so the first one writes the viewport
  const look = { opacity = -1, scale = 1, open = opened(0, openTime) }
  -- when the fade out starts: once the loop holding it stops ticking, or once an emit's Duration has run
  local release: number? = if ctx.constant then nil else math.max(attrs.EmitDuration, openTime)
  local opacity = 1
  local now = 0

  const function fade()
    const shown = opacity * faded(now, fadeOut, release) * (if fadesIn then look.open else 1)

    if shown ~= look.opacity then
      look.opacity = shown
      view.viewport.ImageTransparency = 1 - shown
    end
  end

  inside:PivotTo(surface * offset)

  local shown = 1

  const function scaleTo(scale: number)
    look.scale = scale
    -- ScaleTo refuses 0, so a closed stencil hides its window
    view.hidden = scale <= 1e-3
    view.dirty = true

    if view.hidden or scale == shown then
      return
    end

    shown = scale
    inside:ScaleTo(baseScale * scale)
    inside:PivotTo(surface * modelOffset(inside))
    window.place(view, surface, size * scale)
  end

  const function opacityTo(value: number)
    opacity = value
    fade()
  end

  const function brightnessTo(value: number)
    brightness = value
    view.surfaceGui.Brightness = brightness * boost
  end

  sdk.apply(ctx, attrs.Scale, scaleTo)
  sdk.apply(ctx, attrs.Opacity, opacityTo)

  fade()

  -- ahead of the crack's own step, so it places this frame's opening
  sdk.step(ctx, function(_, elapsed: number)
    now = elapsed

    if release == nil and not sdk.looping(ctx) then
      release = math.max(elapsed, openTime)
    end

    -- a held stencil follows an edit as it plays; one that changes how it is built lets it fade out while the loop
    -- opens the next in its place
    if ctx.constant and release == nil then
      const fresh = sdk.refresh(ctx)

      if fresh ~= attrs and rebuilt(attrs, fresh) then
        handed = { seed = if data then data.seed else nil, surface = surface, plate = carried, attrs = attrs }
        replaced[plate] = handed
        letGo()
        release = math.max(elapsed, openTime)
      elseif fresh ~= attrs then
        const old = attrs

        attrs = fresh
        fadeOut = attrs.FadeOut
        light(attrs)

        -- only what the edit changed: the first read always answers new tables, and a row its modifiers move is
        -- still written by its first track, so its own value written over that would show for a frame
        if not same(old.Scale, fresh.Scale) then
          scaleTo(valueOf(fresh.Scale))
        end

        if not same(old.Opacity, fresh.Opacity) then
          opacityTo(valueOf(fresh.Opacity))
        end

        if not same(old.Brightness, fresh.Brightness) then
          brightnessTo(valueOf(fresh.Brightness))
        end
      end
    end

    look.open = opened(elapsed, openTime)
    fade()
  end, "late")

  sdk.apply(ctx, attrs.Brightness, brightnessTo)

  if crack then
    playCrack(sdk, ctx, attrs, crack, data, surface, look, layer)
  end

  const function render()
    const camera = workspace.CurrentCamera

    if camera then
      window.render(view, camera)
    end
  end

  render()
  sdk.step(ctx, render, "late")

  -- held until the loop stops, then out over the fade, and on while a handover waits for the loop's next tick
  while
    release == nil
    or now < (release :: number) + fadeOut
    or (handed ~= nil and replaced[plate] == handed and sdk.looping(ctx))
  do
    sdk.wait(ctx, 0.05)
  end
end

return effect
