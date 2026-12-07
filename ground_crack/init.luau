local _ = [[
VFX Forge battery: Ground Crack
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

const chunks = require(script.chunks)
const floors = require(script.floors)
const layout = require(script.layout)
const surface = require(script.surface)

const FILTERS = { "None", "Exclude Tag", "Include Tag" }
const STYLES = { "Crater", "Rise", "Fissure" }
-- how far short of a floor's edge with nothing beyond it the chunks stop, so the floor's side stays closed (studs)
const LIP = 0.3
-- how far over the attachment the look for ground starts (studs)
const LOOK_LIFT = 0.5
-- the lumps' size and height at a Radius of 15 or a fissure 8 studs across at its wider end; both scale with them
const LUMP_SIZE = 5
const LUMP_HEIGHT = 1.6
-- how far a fissure's middle line bends off its heading, in shares of its Length
const WOBBLE = 0.08
-- how long after Out the last chunk can take to get home, its start jittered (seconds)
const SETTLE = 0.1
-- how often a loop's tick that was refused a cut looks whether its loop has stopped (seconds)
const WATCH = 0.25

const effect = {}

-- the cracks an Enabled loop is holding open, so the loop's later ticks add none
const held: { [Instance]: {} } = {}
const rng = Random.new()

effect.sdk_version = 1
effect.id = "ground_crack"
effect.display = { name = "Ground Crack", icon = "regular/burst", category = "meshes" }
-- the crack lands under the attachment: loose in the workspace, or in a part it rides along with
effect.classifier = "Attachment.ForgeGroundCrack"
effect.constant = true

effect.layout = {
  { title = "Emit", entries = { "Enabled", "EmitDelay", "EmitDuration" } },
  { title = "Fade", entries = { "FadeIn", "FadeOut" } },
  {
    title = "Shape",
    entries = {
      "Seed",
      "Style",
      "Radius",
      "Length",
      "StartWidth",
      "EndWidth",
      "Direction",
      "ChunkSize",
      "Depth",
      "Roughness",
    },
  },
  { title = "Look", entries = { "Dark", "Seam" } },
  { title = "Place", entries = { "Range" } },
  { title = "Filter", entries = { "Filter", "FilterTag", "CollisionGroup", "RespectCanCollide" } },
}

const function noTag(_: SDK.Ctx, attrs: any): boolean
  return attrs.Filter == "None"
end

const function round(_: SDK.Ctx, attrs: any): boolean
  return attrs.Style ~= "Fissure"
end

const function line(_: SDK.Ctx, attrs: any): boolean
  return attrs.Style == "Fissure"
end

function effect.params(sdk: SDK.V1): SDK.Params
  return {
    attributes = {
      Enabled = sdk
        .knob(false)
        :label("Enabled")
        :hint("On, the crack stays open until switched off, then closes. Off, an emit holds it for Duration."),
      EmitDelay = sdk.knob(0):min(0):unit("seconds"):label("Delay"):hint("Seconds before the ground breaks."),
      EmitDuration = sdk.knob(2):min(0):unit("seconds"):label("Duration"):hint(
        "Seconds an emit holds the crack open, as if Enabled were on for that long. 0 closes it as soon as it opens."
      ),
      FadeIn = sdk.knob(0.3):min(0):unit("seconds"):label("In"):hint(
        "Seconds the break takes to run out from the center to the edge, or along a fissure. 0 breaks it all at once."
      ),
      FadeOut = sdk
        .knob(0.9)
        :min(0)
        :unit("seconds")
        :label("Out")
        :hint("Seconds the chunks take to settle back, the outer ones first, before the floor is whole again."),

      Seed = sdk
        .knob(0)
        :min(0)
        :seed()
        :label("Seed")
        :hint("0 breaks the floor differently on every emit. Any other number always breaks it the same way."),
      Radius = sdk
        .knob(15)
        :min(2)
        :max(60)
        :unit("studs")
        :hidden(line)
        :label("Radius")
        :hint("How far from the center the floor breaks. The chunks and the lumps scale with it."),
      Length = sdk
        .knob(30)
        :min(4)
        :max(120)
        :unit("studs")
        :hidden(round)
        :label("Length")
        :hint("How far the trench runs from the attachment along Direction."),
      StartWidth = sdk
        .knob(8)
        :min(1)
        :max(40)
        :unit("studs")
        :hidden(round)
        :label("Start Width")
        :hint("How wide the trench is at the attachment."),
      EndWidth = sdk.knob(3):min(0.5):max(40):unit("studs"):hidden(round):label("End Width"):hint(
        "How wide the trench is at its far end. It goes shallower as it narrows, or deeper as it widens."
      ),
      Direction = sdk
        .knob(Vector3.new(0, 0, -1))
        :hidden(round)
        :label("Direction")
        :hint("Which way the trench runs, in the attachment's space, laid flat on the floor."),
      ChunkSize = sdk
        .knob(1)
        :min(0.5)
        :max(2)
        :slider(0.5, 2)
        :label("Chunk Size")
        :hint("How big the chunks are: below 1 many small ones, above 1 a few large ones."),
      Style = sdk.knob("Crater"):options(STYLES):label("Style"):hint(
        "Crater drops the middle with the chunks around it tipping in. Rise heaves the middle up into a dome. Fissure tears a trench along Direction, its two sides tipping into the split down its middle."
      ),
      Depth = sdk.knob(3):min(0):unit("studs"):mod():label("Depth"):hint(
        "How far the middle sinks (Crater) or rises (Rise), or the trench at its wider end (Fissure). A floor thinner than that plays shallower."
      ),
      Roughness = sdk
        .knob(0.6)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :label("Roughness")
        :hint("0 a smooth bowl or dome. Up to 1 the ground turns lumpy and the chunks tip every which way."),

      Dark = sdk
        .knob(0.4)
        :min(0)
        :max(1)
        :slider(0, 1)
        :label("Dark")
        :hint("How dark the cracks between the chunks look: 0 the floor's own color, 1 black."),
      Seam = sdk
        .knob(0.07)
        :min(0)
        :max(0.5)
        :unit("studs")
        :mod()
        :label("Seam")
        :hint("How wide each crack between the chunks opens. 0 keeps them shut."),

      Range = sdk
        .knob(20)
        :min(0)
        :unit("studs")
        :label("Range")
        :hint("How far down from the attachment it looks for ground. Nothing within it, and no crack plays."),

      Filter = sdk
        .knob("None")
        :options(FILTERS)
        :label("Filter")
        :hint("Exclude Tag passes through parts with the tag; Include Tag cracks only parts with it."),
      FilterTag = sdk.knob(""):hidden(noTag):label("Tag"):hint("The tag Filter looks for."),
      CollisionGroup = sdk.knob("Default"):label("Group"):hint(
        "The collision group the ground is looked for as: parts that group passes through are skipped."
      ),
      RespectCanCollide = sdk.knob(true):label("Solid"):hint(
        "On, parts with CanCollide off are passed through, as a grate or a trigger, unless one lies on the ground."
      ),
    },
  }
end

function effect.duration(_: SDK.V1, attrs: any)
  return attrs.EmitDelay + math.max(attrs.FadeIn, attrs.EmitDuration) + attrs.FadeOut + SETTLE
end

function effect.template(_: SDK.V1)
  const attachment = Instance.new("Attachment")

  attachment.Name = "GroundCrack"
  attachment:AddTag("ForgeGroundCrack")

  return attachment
end

function effect.emit(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any)
  if sdk.context() == "server" then
    return
  end

  const ref = ctx.ref

  const looped = ctx.constant
  const mark = {}

  -- an Enabled loop ticks on and on; the first tick holds one crack and the rest add nothing
  if looped then
    if held[ref] then
      return
    end

    held[ref] = mark
    sdk.hold(ctx, function()
      if held[ref] == mark then
        held[ref] = nil
      end
    end)
  end

  if not ref:IsDescendantOf(workspace) then
    error("GroundCrack has no ground to land on outside the workspace: put it in the workspace or in a part there")
  end

  -- the clock runs from the emit, so the floors' cut overlaps Delay
  local now = 0
  local begin: number? = nil
  local release: number? = nil
  local tick: ((elapsed: number) -> ())? = nil

  sdk.step(ctx, function(_, elapsed: number)
    now = elapsed

    if tick then
      tick(elapsed)
    end
  end)

  local seed = math.round(attrs.Seed)

  if seed <= 0 then
    seed = rng:NextInteger(1, 2 ^ 31 - 2)
  end

  const pick = Random.new(seed)
  const function draw(lo: number, hi: number): number
    return pick:NextNumber(lo, hi)
  end

  const radius = math.clamp(attrs.Radius, 2, 60)
  const startWidth = math.clamp(attrs.StartWidth, 1, 40)
  const length = math.clamp(attrs.Length, 4, 120)
  -- its heading is filled in once the floor it lies on is found
  const fissure: layout.Fissure? = if attrs.Style == "Fissure"
    then {
      length = length,
      startWidth = startWidth,
      endWidth = math.clamp(attrs.EndWidth, 0.5, 40),
      dx = 1,
      dz = 0,
      wobble = WOBBLE * length,
      wave = math.max(length / 3, 4),
      phase = draw(0, 100) + 0.37,
    }
    else nil
  const scale = if fissure then math.max(startWidth, fissure.endWidth) / 8 else radius / 15
  const shape: layout.Shape = {
    crater = attrs.Style ~= "Rise",
    radius = radius,
    lumpSize = LUMP_SIZE * scale,
    lumpHeight = LUMP_HEIGHT * scale,
    nx = 0,
    nz = 0,
    fissure = fissure,
  }
  const half = layout.reach(shape)
  -- from a hair over the attachment, so one lying on the floor's top still finds it
  const origin = (ref :: Attachment).WorldPosition + Vector3.yAxis * LOOK_LIFT
  const container = sdk.container(ctx)
  const found, why = floors.find(origin, attrs.Range + LOOK_LIFT, half, {
    mode = attrs.Filter,
    tag = attrs.FilterTag,
    group = attrs.CollisionGroup,
    respectCanCollide = attrs.RespectCanCollide,
  }, { container })

  if not found then
    sdk.warn(ctx, `GroundCrack cannot play here: {why}`)

    return
  end

  const plane = found.plane

  -- past here a refusal has cost a layout and maybe a cut, so a loop's tick that gets one holds the loop until it
  -- stops rather than let the next tick, a fifth of a second on, pay for it all again. no ground is cheap to look
  -- for again, and the attachment may move over some
  const function refuse(why: string)
    sdk.warn(ctx, `GroundCrack cannot play here: {why}`)

    while looped and sdk.looping(ctx) do
      sdk.wait(ctx, WATCH)
    end
  end

  if fissure then
    -- Direction in the attachment's space, laid flat on the floor; one straight up or down, or none, runs along
    -- the floor
    const aim = (ref :: Attachment).WorldCFrame:VectorToWorldSpace(attrs.Direction)
    local flat = plane:VectorToObjectSpace(aim) * Vector3.new(1, 0, 1)

    if aim.Magnitude < 1e-6 or flat.Magnitude < 1e-3 * aim.Magnitude then
      flat = Vector3.xAxis
    end

    flat = flat.Unit
    fissure.dx, fissure.dz = flat.X, flat.Z
  end

  const chunk = math.clamp(attrs.ChunkSize, 0.5, 2)
  const seeds = if fissure then layout.fissureSeeds(draw, shape, chunk) else layout.seeds(draw, radius, chunk)
  const cells = layout.cells(seeds, half)
  const rects = {}

  for _, side in found.sides do
    table.insert(rects, side.rect)
  end

  const function onFloor(x: number, z: number): boolean
    return surface.inside(rects, x, z)
  end

  -- drawn after the seeds, so a seeded crater breaks as it always has
  shape.nx, shape.nz = draw(0, 1000), draw(0, 1000)

  const moving = {}

  for i, cell in cells do
    moving[i] = layout.moving(cell, shape, half, onFloor, LIP)
  end

  -- only the floors a moving chunk lies on are cut
  const kept: floors.Found = { plane = found.plane, parts = {}, sides = {} }

  for f, side in found.sides do
    local touched = false

    for i, cell in cells do
      if not moving[i] then
        continue
      end

      for j, x in cell.xs do
        if surface.inside({ side.rect }, x, cell.zs[j]) then
          touched = true

          break
        end
      end

      if touched then
        break
      end
    end

    if touched then
      table.insert(kept.parts, found.parts[f])
      table.insert(kept.sides, side)
    end
  end

  if #kept.parts == 0 then
    refuse("it landed too near the edge of the floor")

    return
  end

  const built, failed = chunks.build(kept, cells, moving, {
    shape = shape,
    -- the chunks are cut as thick as the most the rows ask now or as they start; a later edit past it is held
    depth = math.max(attrs.Depth.value, attrs.Depth:at(0), 0),
    rough = math.clamp(math.max(attrs.Roughness.value, attrs.Roughness:at(0)), 0, 1),
    dark = math.clamp(attrs.Dark, 0, 1),
    fadeIn = attrs.FadeIn,
    fadeOut = attrs.FadeOut,
    next = draw,
    container = container,
  })

  if not built then
    refuse(failed :: string)

    return
  end

  sdk.hold(ctx, function()
    chunks.clear(built)
  end)

  const holes = {}

  for f in kept.parts do
    holes[f] = {
      cutters = built.cutters[f],
      at = kept.plane.Position,
      reach = built.reach,
      flats = built.flats,
      seq = 0,
    }
  end

  const join = sdk.join(ctx)

  const function run(work: () -> ())
    sdk.spawn(join, work)
  end

  const ticket, refused = floors.join(sdk, ctx, kept, holes, built.pieces, function(index: number, newer)
    chunks.yield(built, index, newer, run)
  end)

  if not ticket then
    refuse(refused :: string)

    return
  end

  begin = math.max(now, attrs.EmitDelay)

  tick = function(elapsed: number)
    const t = elapsed - (begin :: number)

    if t < 0 then
      return
    end

    -- an emit plays one crack and holds it for Duration itself, never through a window's ticks: a tick that found
    -- no ground would leave the next to try again, and a moved attachment would crack where nobody emitted
    if release == nil and (if looped then not sdk.looping(ctx) else t >= attrs.EmitDuration) then
      release = math.max(t, attrs.FadeIn)
    end

    chunks.place(built, t, release, {
      depth = math.max(attrs.Depth:at(t), 0),
      rough = math.clamp(attrs.Roughness:at(t), 0, 1),
      seam = math.max(attrs.Seam:at(t), 0),
      fadeOut = attrs.FadeOut,
    })
  end

  while release == nil or now - (begin :: number) < (release :: number) + attrs.FadeOut + SETTLE do
    sdk.wait(ctx, 1e-3)

    -- its floor is gone or moved: the crack ends with it, and its copy and chunks go
    if not floors.keep(ticket) then
      return
    end

    if looped and release == nil then
      attrs = sdk.refresh(ctx)
    end
  end
end

return effect
