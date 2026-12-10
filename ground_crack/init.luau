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

const ahead = require(script.ahead)
const cache = require(script.cache)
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
-- how many cracks' layouts are kept
const DESIGNS = 32
-- how many times a crack is laid out for a place, each time without a floor the engine would not cut
const TRIES = 3
-- how often a refused loop looks whether it has been switched off (seconds)
const WATCH = 0.25

const effect = {}

-- the cracks an Enabled loop is holding open, so the loop's later ticks add none
const held: { [Instance]: {} } = {}
const rng = Random.new()

-- a crack as it is laid out on its floors: its shape, its cells, which of them move, and its draws where the layout
-- left them
type Design = { pick: Random, shape: layout.Shape, cells: { layout.Cell }, moving: { boolean } }

-- the cracks laid out lately, by place, floors and seed: laying one out takes 5 ms and more, so a crack cut ahead,
-- or one with a Seed, is laid out once and not at every emit
const designs: { [string]: Design } = {}
local designed = 0

-- the ground a crack lands on: how far the crack reaches, the floors found under it, the place and those floors as
-- a key, where its parts go, the crack a seed breaks the floors into, and the floors a crack's moving chunks lie on
type Land = {
  half: number,
  found: floors.Found,
  site: string,
  container: Instance,
  design: (from: number) -> Design,
  touched: (over: { layout.Cell }, move: { boolean }) -> floors.Found,
}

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
  { title = "Place", entries = { "Range", "Collide" } },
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

      Seed = sdk.knob(0):min(0):seed():label("Seed"):hint(
        "0 breaks the floor differently on every emit, and on every player's screen. Any other number always breaks it the same way for everyone, which Collide needs for players to stand where others see them."
      ),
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
      Collide = sdk.knob(true):label("Collide"):hint(
        "On, the broken ground is walked as it looks: the chunks and the hole collide, and the floor's own collision is off while the crack shows. Off, the crack is only drawn and the floor stays as solid as it was."
      ),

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

function effect.unload()
  cache.close()
  ahead.close()
  table.clear(designs)
  designed = 0
end

-- where a crack plays and how it is laid out, as a key: the next crack with the same one breaks the same floors
const function spot(ref: Attachment, attrs: any): string
  return cache.key(ahead.spot({ ref.WorldCFrame:GetComponents() }, attrs))
end

function effect.template(_: SDK.V1)
  const attachment = Instance.new("Attachment")

  attachment.Name = "GroundCrack"
  attachment:AddTag("ForgeGroundCrack")

  return attachment
end

-- a crack's shape as far as it is known before its floor is, which `pick`'s first draw goes to
const function shaped(attrs: any, pick: Random): layout.Shape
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
      phase = pick:NextNumber(0, 100) + 0.37,
    }
    else nil
  const scale = if fissure then math.max(startWidth, fissure.endWidth) / 8 else radius / 15

  return {
    crater = attrs.Style ~= "Rise",
    radius = radius,
    lumpSize = LUMP_SIZE * scale,
    lumpHeight = LUMP_HEIGHT * scale,
    nx = 0,
    nz = 0,
    fissure = fissure,
  }
end

const function filterOf(attrs: any): floors.Filter
  return {
    mode = attrs.Filter,
    tag = attrs.FilterTag,
    group = attrs.CollisionGroup,
    respectCanCollide = attrs.RespectCanCollide,
  }
end

-- the floors under the attachment a crack of these rows can cut, nil and why when there are none. an emit and a
-- prepare both read the ground through this, so what one cuts is what the other looks up
const function survey(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any, where: string): (Land?, string?)
  const ref = ctx.ref :: Attachment
  -- how far the crack reaches is no matter of chance
  const half = layout.reach(shaped(attrs, Random.new(1)))
  -- from a hair over the attachment, so one lying on the floor's top still finds it
  const origin = ref.WorldPosition + Vector3.yAxis * LOOK_LIFT
  const container = sdk.container(ctx)
  const found, why = floors.find(origin, attrs.Range + LOOK_LIFT, half, filterOf(attrs), { container })

  if found == nil then
    return nil, why
  end

  -- a floor the engine would not cut here is left as it lies, as ground that cannot be cut is
  const barred = ahead.barred(where)

  if barred then
    for f = #found.parts, 1, -1 do
      if barred[found.parts[f]] then
        table.remove(found.parts, f)
        table.remove(found.sides, f)
      end
    end

    if #found.parts == 0 then
      return nil, "the engine could not cut the ground under it"
    end
  end

  const plane = found.plane
  const chunk = math.clamp(attrs.ChunkSize, 0.5, 2)
  const rects = {}
  -- the place and the floors found there, for the key a layout is kept under
  const lot = { plane:GetComponents() }

  for _, side in found.sides do
    const rect = side.rect

    table.insert(rects, rect)
    table.move({ rect.cx, rect.cz, rect.rx, rect.rz, rect.hx, rect.hz }, 1, 6, #lot + 1, lot)
  end

  const site = cache.key(where, lot)

  const function onFloor(x: number, z: number): boolean
    return surface.inside(rects, x, z)
  end

  -- the crack a seed breaks this ground into. every crack draws in one order, so a seed breaks the ground the same
  -- way whenever it is asked
  const function design(from: number): Design
    const name = `{from}|{site}`
    const known = designs[name]

    if known then
      return { pick = known.pick:Clone(), shape = known.shape, cells = known.cells, moving = known.moving }
    end

    const pick = Random.new(from)
    const form = shaped(attrs, pick)
    const fissure = form.fissure

    const function draw(lo: number, hi: number): number
      return pick:NextNumber(lo, hi)
    end

    if fissure then
      -- Direction in the attachment's space, laid flat on the floor; one straight up or down, or none, runs along
      -- the floor
      const aim = ref.WorldCFrame:VectorToWorldSpace(attrs.Direction)
      local flat = plane:VectorToObjectSpace(aim) * Vector3.new(1, 0, 1)

      if aim.Magnitude < 1e-6 or flat.Magnitude < 1e-3 * aim.Magnitude then
        flat = Vector3.xAxis
      end

      flat = flat.Unit
      fissure.dx, fissure.dz = flat.X, flat.Z
    end

    const seeds = if fissure then layout.fissureSeeds(draw, form, chunk) else layout.seeds(draw, form.radius, chunk)
    const cells = layout.cells(seeds, half)

    -- drawn after the seeds, so a seeded crater breaks as it always has
    form.nx, form.nz = draw(0, 1000), draw(0, 1000)

    const moving = {}

    for i, cell in cells do
      moving[i] = layout.moving(cell, form, half, onFloor, LIP)
    end

    designed += 1

    if designed > DESIGNS then
      table.clear(designs)
      designed = 1
    end

    designs[name] = { pick = pick:Clone(), shape = form, cells = cells, moving = moving }

    return { pick = pick, shape = form, cells = cells, moving = moving }
  end

  -- only the floors a crack's moving chunks lie on are cut
  const function touched(over: { layout.Cell }, move: { boolean }): floors.Found
    const kept: floors.Found = { plane = plane, parts = {}, sides = {} }

    for f, side in found.sides do
      local touches = false

      for i, cell in over do
        if not move[i] then
          continue
        end

        for j, x in cell.xs do
          if surface.inside({ side.rect }, x, cell.zs[j]) then
            touches = true

            break
          end
        end

        if touches then
          break
        end
      end

      if touches then
        table.insert(kept.parts, found.parts[f])
        table.insert(kept.sides, side)
      end
    end

    return kept
  end

  return { half = half, found = found, site = site, container = container, design = design, touched = touched }, nil
end

const function optionsOf(
  attrs: any,
  of: Design,
  container: Instance,
  run: (work: () -> ()) -> (),
  pause: () -> ()
): chunks.Options
  const pick = of.pick

  return {
    shape = of.shape,
    -- the chunks are cut as thick as the most the rows ask now or as they start; a later edit past it is held
    depth = math.max(attrs.Depth.value, attrs.Depth:at(0), 0),
    rough = math.clamp(math.max(attrs.Roughness.value, attrs.Roughness:at(0)), 0, 1),
    dark = math.clamp(attrs.Dark, 0, 1),
    fadeIn = attrs.FadeIn,
    fadeOut = attrs.FadeOut,
    solid = attrs.Collide == true,
    next = function(lo: number, hi: number): number
      return pick:NextNumber(lo, hi)
    end,
    container = container,
    run = run,
    wait = pause,
  }
end

const function holesOf(built: chunks.Built, on: floors.Found, solid: boolean): { floors.Hole }
  const holes = {}

  for f in on.parts do
    holes[f] = {
      cutter = built.cutters[f],
      key = built.keys[f],
      solid = solid,
      at = on.plane.Position,
      reach = built.reach,
      flats = built.flats,
      seq = 0,
    }
  end

  return holes
end

-- cuts the crack `seed` breaks this ground into and keeps the cuts (see `cache`), showing nothing: that crack then
-- shows whole on the frame of its emit. asked again for what it has cut, or is cutting, it does nothing. yields
-- until the cuts are kept. a floor the engine would not cut is barred from the place, and the answer is true: the
-- ground is then to be read again, and the crack cut without it
const function precut(
  sdk: SDK.V1,
  ctx: SDK.Ctx,
  attrs: any,
  where: string,
  land: Land,
  seed: number,
  run: (work: () -> ()) -> (),
  pause: () -> ()
): boolean
  const next = land.design(seed)
  const on = land.touched(next.cells, next.moving)

  if #on.parts == 0 then
    return false
  end

  local pending = 0

  const function start(work: () -> ())
    pending += 1

    run(function()
      work()
      pending -= 1
    end)
  end

  const options = optionsOf(attrs, next, land.container, start, pause)
  -- all a cut is made from: the place, its floors as they stand and look, the seed, and the rows the slabs take
  const about = { seed, options.depth, options.rough, options.dark, if options.solid then 1 else 0 }
  const signs = {}

  for f, floor in on.parts do
    signs[f] = cache.sign(floor, about)
  end

  const cut = ahead.begin(where, cache.key(`{land.site}|{table.concat(signs, "|")}`, about), cache.lost())

  if cut == nil then
    return false
  end

  -- an emit that ends, or a prepare cleared, before the cuts are kept
  sdk.hold(ctx, function()
    ahead.cancel(where, cut)
  end)

  const early, _, refusing = chunks.build(on, next.cells, next.moving, options)

  if early == nil then
    ahead.cancel(where, cut)

    if refusing then
      ahead.bar(where, refusing)
    end

    return refusing ~= nil
  end

  const open = holesOf(early, on, options.solid)

  chunks.drop(early)

  for _, part in floors.lids(on.plane, land.half, on.parts, { land.container }, filterOf(attrs)) do
    start(function()
      const copy = floors.lid(part, open[1], land.container, pause)

      if copy then
        copy:Destroy()
      end

      if copy ~= nil then
        for _, rider in early.layer(part, pause) or {} do
          rider.piece:Destroy()
        end
      end
    end)
  end

  local barred = false

  floors.precut(on, open, start, pause, function(floor: BasePart)
    ahead.bar(where, floor)
    barred = true
  end)

  while pending > 0 do
    pause()
  end

  if barred then
    ahead.cancel(where, cut)
  else
    ahead.finish(cut, cache.lost())
  end

  return barred
end

-- a crack that does not play says why in Studio's editor, once for an instance and a reason, so a crack that
-- shows nothing there can be told from a broken one; a running game hears nothing
const function refuse(sdk: SDK.V1, ctx: SDK.Ctx, why: string)
  if sdk.context() == "edit" then
    sdk.warn(ctx, `GroundCrack cannot play here: {why}`)
  end
end

-- a refusal past the look for ground has cost a layout and maybe cuts, so an Enabled loop's tick that gets one holds
-- the loop until it is switched off rather than let the next tick, a fifth of a second on, pay for it all again.
-- no ground at all is cheap to look for again, and the attachment may move over some
const function refuseHeld(sdk: SDK.V1, ctx: SDK.Ctx, why: string)
  refuse(sdk, ctx, why)

  while ctx.constant and sdk.looping(ctx) do
    sdk.wait(ctx, WATCH)
  end
end

-- cuts the crack the next emit of the instance plays where it stands, and keeps the cuts: the engine takes a tenth
-- of a second and more to cut a crack (measured 2026-12-10), so a host that knows a crack is coming asks ahead, and
-- the crack shows whole on the frame of its emit. with a Seed that is the crack the Seed breaks. by chance it is
-- the crack already cut ahead for the place, or one drawn here, which the place's next emit then plays
function effect.prepare(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any)
  const ref = ctx.ref

  if sdk.context() == "server" or not ref:IsDescendantOf(workspace) then
    return
  end

  const where = spot(ref :: Attachment, attrs)
  local seed = math.round(attrs.Seed)

  if seed <= 0 then
    seed = ahead.seed(where) or rng:NextInteger(1, 2 ^ 31 - 2)
    ahead.note(where, seed)
  end

  const join = sdk.join(ctx)

  const function run(work: () -> ())
    sdk.spawn(join, work)
  end

  const function pause()
    sdk.wait(ctx, 1e-3)
  end

  for _ = 1, TRIES do
    const land = survey(sdk, ctx, attrs, where)

    if land == nil or not precut(sdk, ctx, attrs, where, land, seed, run, pause) then
      return
    end
  end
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

  -- the crack breaks as its Seed says, or by chance: then as the crack cut ahead for this place does, if one was
  const chance = math.round(attrs.Seed) <= 0
  const where = spot(ref :: Attachment, attrs)
  const before = ahead.seed(where)
  const noted = ahead.noted(where)
  local seed = math.round(attrs.Seed)

  if chance then
    seed = before or rng:NextInteger(1, 2 ^ 31 - 2)
  end

  const join = sdk.join(ctx)

  const function run(work: () -> ())
    sdk.spawn(join, work)
  end

  -- a frame's wait on the engine
  const function pause()
    sdk.wait(ctx, 1e-3)
  end

  local land: Land, kept: floors.Found, built: chunks.Built

  for try = 1, TRIES do
    -- a cut being made ahead for this place is waited for: the engine cuts one thing at a time, so asking for the
    -- same cuts beside it would only take as long again. the ground is read after it, as that cut may have barred a
    -- floor the engine would not cut
    while ahead.cutting(where) do
      pause()
    end

    -- ground that cannot be cut (Terrain, a curved or uneven top, a loose part) is left as it lies: the floors
    -- beside it that can be cut break, and with none no crack plays
    const read, why = survey(sdk, ctx, attrs, where)

    if read == nil then
      refuse(sdk, ctx, why or "there is no ground under it that can be cut")

      return
    end

    const own = read.design(seed)
    const on = read.touched(own.cells, own.moving)

    if #on.parts == 0 then
      const left = read.found.left

      refuseHeld(
        sdk,
        ctx,
        if left
          then `{left}, and the ground beside it that can be cut is too far for any chunk to lie wholly on it`
          else "it lies too near the floor's edge for any of its chunks to lie wholly on a floor it can cut"
      )

      return
    end

    const made, failed, refusing =
      chunks.build(on, own.cells, own.moving, optionsOf(attrs, own, read.container, run, pause))

    if made then
      land, kept, built = read, on, made

      break
    end

    -- a floor the engine would not cut is left as it lies too, and the crack laid out again without it
    if refusing then
      ahead.bar(where, refusing)
    end

    if refusing == nil or try == TRIES then
      refuseHeld(sdk, ctx, `the ground could not be cut: {failed}`)

      return
    end
  end

  const container = land.container

  sdk.hold(ctx, function()
    chunks.clear(built)
  end)

  const holes = holesOf(built, kept, attrs.Collide == true)
  -- the thin layers lying over the floors, a painted patch or a path, take the hole too, or they would lie on over
  -- it, and what the hole takes of them is broken with the floor, so the chunks keep what lay on them. their cuts
  -- are asked for before the floors', so they are back by the time the floors' are
  const lids: { { part: BasePart, copy: BasePart?, riders: { chunks.Chunk } } } = {}
  local lidding = 0

  for _, part in floors.lids(kept.plane, land.half, kept.parts, { container }, filterOf(attrs)) do
    lidding += 1

    run(function()
      const copy = floors.lid(part, holes[1], container, pause)

      -- a cut that failed, or a hole that does not reach the lid, leaves it as it lies
      if copy ~= nil then
        table.insert(lids, { part = part, copy = copy or nil, riders = built.layer(part, pause) or {} })
      end

      lidding -= 1
    end)
  end

  sdk.hold(ctx, function()
    for _, lid in lids do
      if lid.copy then
        lid.copy:Destroy()
      end
    end
  end)

  const ticket, refused, refusing = floors.join(sdk, ctx, kept, holes, built.pieces, function(index: number, newer)
    chunks.yield(built, index, newer, run, pause)
  end, run, pause)

  if not ticket then
    -- the place's next crack plays without that floor
    if refusing then
      ahead.bar(where, refusing)
    end

    refuseHeld(sdk, ctx, `the ground could not be cut: {refused}`)

    return
  end

  while lidding > 0 do
    pause()
  end

  for _, lid in lids do
    -- on a crack that is walked the layer stops colliding too, or feet would rest on it over the hole, unseen. a
    -- layer thick enough to stand on collides as its copy, cut for that, and a coat of paint leaves the feet to
    -- the floor under it
    const walked = ticket.solid and lid.part.CanCollide

    if lid.copy then
      lid.copy.CanCollide = walked and floors.thick(lid.part)
      lid.copy.Parent = container
    end

    chunks.show(built, lid.riders)
    sdk.getWriter(ctx, lid.part, "LocalTransparencyModifier"):set(1)

    if walked then
      sdk.getWriter(ctx, lid.part, "CanQuery"):set(true)
      sdk.getWriter(ctx, lid.part, "CanCollide"):set(false)
    end

    for _, child in lid.part:GetChildren() do
      if child:IsA("Decal") then
        sdk.getWriter(ctx, child, "LocalTransparencyModifier"):set(1)
      end
    end
  end

  -- the cut floors show in this frame, with their chunks. nothing asked of the engine at the emit brings its cuts
  -- under a few frames (measured 2026-12-10), so the crack a place is likely to play next is cut while this one
  -- plays, and shows whole on the frame of its emit. in Studio that is every place a crack plays; in a game, where
  -- a hit seldom lands twice in one place, only a place that has played before or was prepared
  if chance then
    if before ~= nil or sdk.context() == "edit" then
      const coming = rng:NextInteger(1, 2 ^ 31 - 2)

      ahead.note(where, coming)

      run(function()
        -- a frame on, off the frame the chunks first show in
        sdk.wait(ctx, 1e-3)
        precut(sdk, ctx, attrs, where, land, coming, run, pause)
      end)
    elseif ahead.noted(where) == noted then
      -- a seed a prepare noted while this crack was cut is the next crack's, and stays
      ahead.note(where, false)
    end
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
    if not floors.keep(ticket, pause) then
      return
    end

    if looped and release == nil then
      attrs = sdk.refresh(ctx)
    end
  end
end

return effect
