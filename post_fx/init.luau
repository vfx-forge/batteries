local _ = [[
VFX Forge battery: Post FX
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

const lut = require(script.lut)
const frame = require(script.frame)

const LOOKS = { "Ink", "Impact", "Invert", "Duotone", "Posterize", "Hue", "None" }
const FREEZE_LOOKS = { "Same", "Ink", "Impact", "Invert", "Duotone", "Posterize", "Hue", "None" }
-- which way red, green and blue move in a split
const FRINGES = {
  ["Red/Blue"] = { -1, 0, 1 },
  ["Red/Cyan"] = { -1, 1, 1 },
  ["Green/Magenta"] = { 1, -1, 1 },
}
-- the rows the live look is made from; an edit to any of them makes the image again
const SHAPED = { "Look", "Threshold", "Softness", "Ink", "Paper", "Levels", "Hue", "Saturation" }
-- the widest frozen picture drawn; an EditableImage is at most 1024 a side
const WIDTH = 1024
-- the most jobs one sdk.parallel call takes, one an Actor; a frozen frame's looks share them as row bands
const JOBS = 32
-- how long the live look waits on the frozen frame before it lets go without it: a capture lands in about 0.4
-- seconds, and one that never does, or Actors that never answer, would hold the look until the sdk gives up after 5
-- each (seconds)
const FREEZE_WAIT = 1
-- the ticks that reached a held look, newest last: every loop on the instance ticks once each 1 / Rate, so the last
-- few hold a tick of every loop still going
const RECENT = 16

const effect = {}

-- the look a loop or a Duration window holds on each instance, and the ticks of every loop that reached it since,
-- so the later ticks add none and the look holds until the last of those loops stops
const held: { [Instance]: { ticks: { SDK.Ctx } } } = {}
const random = Random.new()

effect.sdk_version = 1
effect.id = "post_fx"
effect.display = { name = "Post FX", icon = "regular/palette", category = "camera" }
-- plays on the camera, so it needs no instance of its own to draw; an Enabled loop ticks only in the workspace,
-- where a ColorCorrectionEffect draws nothing
effect.classifier = "RayValue.ForgePostFX"
effect.constant = true

const function unless(...: string)
  const looks = { ... }

  return function(_: SDK.Ctx, attrs: any): boolean
    return table.find(looks, attrs.Look) == nil and table.find(looks, attrs.FreezeLook) == nil
  end
end

const function noFreeze(_: SDK.Ctx, attrs: any): boolean
  return not attrs.Freeze
end

const function notRadial(_: SDK.Ctx, attrs: any): boolean
  return not attrs.Freeze or attrs.SplitMode ~= "Radial"
end

const function notFlat(_: SDK.Ctx, attrs: any): boolean
  return not attrs.Freeze or attrs.SplitMode ~= "Flat"
end

effect.layout = {
  { title = "Emit", entries = { "Enabled", "EmitDelay", "EmitDuration" } },
  { title = "Fade", entries = { "FadeIn", "FadeOut" } },
  { title = "Look", entries = { "Look", "Strength", "Ink", "Paper", "Threshold", "Softness", "Flicker" } },
  { title = "Posterize", entries = { "Levels" }, hidden = unless("Posterize") },
  { title = "Hue", entries = { "Hue", "Saturation" }, hidden = unless("Hue") },
  { title = "Freeze", entries = { "Freeze", "FreezeLook", "FreezeHold", "FreezeFade" } },
  { title = "Split", entries = { "Split", "SplitMode", "SplitAngle", "Clear", "Fringe" }, hidden = noFreeze },
  { title = "Punch", entries = { "Punch", "PunchTime", "Shake" }, hidden = noFreeze },
  { title = "Manga", entries = { "Lines", "Dots" }, hidden = noFreeze },
}

function effect.params(sdk: SDK.V1): SDK.Params
  return {
    attributes = {
      Enabled = sdk
        .knob(false)
        :label("Enabled")
        :hint("On, the look stays until switched off, then fades out. Off, an emit holds it for Duration."),
      EmitDelay = sdk.knob(0):min(0):unit("seconds"):label("Delay"):hint("Seconds before it comes in."),
      EmitDuration = sdk.knob(0.25):min(0):unit("seconds"):label("Duration"):hint(
        "Seconds an emit holds the look, as if Enabled were on for that long. 0 comes in and goes out at once. With Freeze on, the look holds at least until the frozen frame is up."
      ),
      FadeIn = sdk.knob(0):min(0):unit("seconds"):label("In"):hint("Seconds the look takes to come in. 0 snaps in."),
      FadeOut = sdk.knob(0.15):min(0):unit("seconds"):label("Out"):hint("Seconds the look takes to go."),

      Look = sdk.knob("Impact"):options(LOOKS):label("Look"):hint(
        "Ink: two colors split at a brightness. Impact: ink flickering with its negative. Invert: a negative. Duotone: the dark color in the shadows, the light one in the highlights. Posterize: color in steps. Hue: colors turned around the wheel. None: the picture as it is."
      ),
      Strength = sdk
        .knob(1)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :label("Strength")
        :hint("How far the picture is graded, on top of the fades."),
      Ink = sdk
        .knob(Color3.new(0, 0, 0))
        :hidden(unless("Ink", "Impact", "Duotone"))
        :label("Dark")
        :hint("The color of the shadows, and of a frozen frame's lines and dots."),
      Paper = sdk
        .knob(Color3.new(1, 1, 1))
        :hidden(unless("Ink", "Impact", "Duotone"))
        :label("Light")
        :hint("The color of the highlights."),
      Threshold = sdk
        .knob(0.45)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :hidden(unless("Ink", "Impact"))
        :label("Cut")
        :hint("The brightness where dark turns light. Lower makes more of the picture light."),
      Softness = sdk
        .knob(0.05)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :hidden(unless("Ink", "Impact"))
        :label("Soft")
        :hint("How gradually dark turns light: 0 is a hard cut, 0.3 keeps some gray."),
      Flicker = sdk
        .knob(12)
        :min(0)
        :unit("perSecond")
        :hidden(unless("Impact"))
        :label("Flicker")
        :hint("Flips a second between the picture and its negative. 0 holds the first."),
      Levels = sdk.knob(4):min(2):max(16):slider(2, 16):whole():mod():label("Levels"):hint("Steps per color."),
      Hue = sdk
        .knob(180)
        :min(-180)
        :max(180)
        :slider(-180, 180)
        :whole()
        :mod()
        :label("Turn")
        :hint("Degrees around the wheel."),
      Saturation = sdk.knob(1):min(0):max(3):slider(0, 3):mod():label("Saturation"):hint("0 is gray, 1 as it is."),

      Freeze = sdk.knob(false):label("Freeze"):hint(
        "Captures the screen as the look comes in and holds that frame over the screen once it lands, about 0.4 seconds later; the look covers the wait. Splits, punches and the manga passes work on the frozen frame."
      ),
      FreezeLook = sdk
        .knob("Same")
        :options(FREEZE_LOOKS)
        :hidden(noFreeze)
        :label("Look")
        :hint("The frozen frame's own look. Same takes the live one, so the swap does not show."),
      FreezeHold = sdk
        .knob(0.2)
        :min(0)
        :unit("seconds")
        :hidden(noFreeze)
        :label("Hold")
        :hint("Seconds the frozen frame stays."),
      FreezeFade = sdk
        .knob(0.1)
        :min(0)
        :unit("seconds")
        :hidden(noFreeze)
        :label("Fade")
        :hint("Seconds it takes the frozen frame to go."),
      Split = sdk
        .knob(0.01)
        :min(0)
        :max(0.05)
        :slider(0, 0.05)
        :mod()
        :label("Amount")
        :hint("How far the colors part, as a share of the screen's width. 0.01 is a clear fringe, 0 none."),
      SplitMode = sdk.knob("Radial"):options({ "Radial", "Flat" }):label("Shape"):hint(
        "Radial: outward from the middle, more toward the edges, like a lens. Flat: the same everywhere, like a misprint."
      ),
      SplitAngle = sdk
        .knob(0)
        :min(-180)
        :max(180)
        :slider(-180, 180)
        :whole()
        :mod()
        :hidden(notFlat)
        :label("Angle")
        :hint("Degrees the colors part along: 0 is sideways, 90 up and down."),
      Clear = sdk
        .knob(0.2)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :hidden(notRadial)
        :label("Clear")
        :hint("How much of the middle stays unsplit, as a share of half the screen's width."),
      Fringe = sdk
        .knob("Red/Blue")
        :options({ "Red/Blue", "Red/Cyan", "Green/Magenta" })
        :label("Fringe")
        :hint("The colors the edges part into."),
      Punch = sdk
        .knob(1.06)
        :min(1)
        :max(2)
        :slider(1, 1.5)
        :mod()
        :label("Zoom")
        :hint("How far the frozen frame jumps in as it lands, settling back. 1 is none."),
      PunchTime = sdk.knob(0.15):min(0):unit("seconds"):label("Settle"):hint("Seconds the jump takes to settle."),
      Shake = sdk
        .knob(8)
        :min(0)
        :mod()
        :label("Shake")
        :hint("Pixels the frozen frame shakes by as it lands, dying away over its hold."),
      Lines = sdk.knob(0):min(0):max(1):slider(0, 1):mod():label("Lines"):hint(
        "Inks the frozen frame's edges in the dark color: 0 none, 0.5 the strong ones, 1 nearly every one."
      ),
      Dots = sdk.knob(0):min(0):max(32):slider(0, 16):whole():mod():label("Dots"):hint(
        "Halftone dots in the dark color, this many pixels apart, bigger where the frame is darker. 0 none, 6 reads as print."
      ),
    },
  }
end

function effect.duration(_: SDK.V1, attrs: any)
  const live = attrs.EmitDelay + math.max(attrs.FadeIn, attrs.EmitDuration) + attrs.FadeOut

  if not attrs.Freeze then
    return live
  end

  -- a capture lands about 0.4 seconds in
  return math.max(live, attrs.EmitDelay + 0.5 + attrs.FreezeHold + attrs.FreezeFade)
end

function effect.template(_: SDK.V1)
  const value = Instance.new("RayValue")

  value.Name = "PostFX"
  value:AddTag("ForgePostFX")

  return value
end

-- how far in the look is at `t`: up over FadeIn, held, and down over FadeOut from `release`
const function envelope(t: number, fadeIn: number, fadeOut: number, release: number?): number
  if t < fadeIn then
    return t / fadeIn
  end

  if release == nil or t < release then
    return 1
  end

  if fadeOut <= 0 then
    return 0
  end

  return 1 - math.clamp((t - release) / fadeOut, 0, 1)
end

const function shapeChanged(old: any, new: any): boolean
  for _, name in SHAPED do
    const a, b = old[name], new[name]
    const va = if type(a) == "table" then a.value else a
    const vb = if type(b) == "table" then b.value else b

    if va ~= vb then
      return true
    end
  end

  return false
end

-- the look `name` the rows make at `t`, and for Impact its negative
const function lookAt(attrs: any, name: string, t: number): (lut.look, lut.look?)
  if name == "Ink" or name == "Impact" then
    const threshold, softness = attrs.Threshold:at(t), attrs.Softness:at(t)
    const ink = lut.ink(threshold, softness, attrs.Ink, attrs.Paper)

    return ink, if name == "Impact" then lut.ink(threshold, softness, attrs.Ink, attrs.Paper, true) else nil
  elseif name == "Invert" then
    return lut.invert
  elseif name == "Duotone" then
    return lut.duotone(attrs.Ink, attrs.Paper)
  elseif name == "Posterize" then
    return lut.posterize(attrs.Levels:at(t))
  elseif name == "Hue" then
    return lut.hue(attrs.Hue:at(t), attrs.Saturation:at(t))
  end

  return lut.identity
end

-- the values of the rows the live look reads at `t`, which make the image again when they move
const function shapedAt(attrs: any, t: number): (number?, number?)
  const name = attrs.Look

  if name == "Ink" or name == "Impact" then
    return attrs.Threshold:at(t), attrs.Softness:at(t)
  elseif name == "Posterize" then
    return attrs.Levels:at(t), nil
  elseif name == "Hue" then
    return attrs.Hue:at(t), attrs.Saturation:at(t)
  end

  return nil, nil
end

const function quickOut(t: number): number
  const u = 1 - math.clamp(t, 0, 1)

  return 1 - u * u * u
end

-- the screen captured as the emit comes in, drawn in its look, put up over the screen once it lands and played
-- through its hold; `state` says to the emit when it is up and when it is gone
const function freeze(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any, state: any, clock: () -> number)
  -- a frame that cannot be made, or lands after the look has let go of it, is dropped; the look goes on without it
  const function give(err: any)
    state.gone = true

    if type(err) == "string" then
      sdk.warn(ctx, `Post FX could not freeze the screen: {err}`)
    end
  end

  const shot, pixels, size = pcall(sdk.capture, ctx, WIDTH)

  if not shot or state.gone then
    give(if shot then nil else pixels)

    return
  end

  const sw, sh = size.X, size.Y
  const ow = math.min(WIDTH, sw)
  const oh = math.max(math.round(sh * ow / sw), 1)
  const at = clock()
  const name = if attrs.FreezeLook == "Same" then attrs.Look else attrs.FreezeLook
  const look, negative = lookAt(attrs, name, at)
  const opts: frame.opts = {
    grid = nil,
    reach = math.clamp(attrs.Split:at(0), 0, 0.05) * ow,
    radial = attrs.SplitMode == "Radial",
    angle = math.rad(attrs.SplitAngle:at(0)),
    clear = math.clamp(attrs.Clear:at(0), 0, 1),
    signs = FRINGES[attrs.Fringe] or FRINGES["Red/Blue"],
    lines = math.clamp(attrs.Lines:at(0), 0, 1),
    dots = math.max(math.round(attrs.Dots:at(0)), 0),
    ink = attrs.Ink,
  }
  const images: { EditableImage } = {}

  -- each look in row bands, every band to an Actor of its own: a 1024 wide frame with lines and dots took 22 ms on
  -- one thread, and 5 of the main thread's in 8 bands on the plugin's Actors, which answered within a frame (measured
  -- 2026-11-30)
  const looks = { look }

  if negative and attrs.Flicker > 0 then
    table.insert(looks, negative)
  end

  const margin = math.ceil(opts.reach) + 2
  const per = math.ceil(oh / (JOBS // #looks))
  const jobs, places = {}, {}

  for index, drawn in looks do
    local grid: buffer? = nil

    if drawn ~= lut.identity then
      grid = buffer.create(lut.BYTES)
      lut.fill(grid :: buffer, drawn)
    end

    const bandOpts = table.clone(opts)

    bandOpts.grid = grid

    for from = 0, oh - 1, per do
      const to = math.min(from + per - 1, oh - 1)
      const first, last = frame.sourceRows(sh, oh, from, to, margin)
      const slice = buffer.create((last - first + 1) * sw * 4)

      buffer.copy(slice, 0, pixels, first * sw * 4, buffer.len(slice))
      table.insert(jobs, {
        src = slice,
        sw = sw,
        sh = sh,
        srcFrom = first,
        ow = ow,
        oh = oh,
        from = from,
        to = to,
        margin = margin,
        opts = bandOpts,
      })
      table.insert(places, { index = index, from = from, rows = to - from + 1 })
    end
  end

  const drawn, bands = pcall(sdk.parallel, ctx, script.kernel, jobs)

  if not drawn or state.gone then
    give(if drawn then nil else bands)

    return
  end

  for _ in looks do
    -- past a device's budget for EditableImages the engine refuses one
    const made, picture = pcall(AssetService.CreateEditableImage, AssetService, { Size = Vector2.new(ow, oh) })

    if not made then
      give(picture)

      return
    end

    sdk.hold(ctx, function()
      picture:Destroy()
    end)
    table.insert(images, picture)
  end

  for i, place in places do
    images[place.index]:WritePixelsBuffer(Vector2.new(0, place.from), Vector2.new(ow, place.rows), bands[i])
  end

  const gui = Instance.new("ScreenGui")

  gui.Name = "PostFX"
  gui.IgnoreGuiInset = true
  gui.ResetOnSpawn = false
  gui.DisplayOrder = 100
  gui.Archivable = false

  -- what a shake or a zoom out shows past the frame's edges
  const back = Instance.new("Frame")

  back.BorderSizePixel = 0
  back.BackgroundColor3 = attrs.Ink
  back.Size = UDim2.fromScale(1, 1)
  back.Parent = gui

  const label = Instance.new("ImageLabel")

  label.BackgroundTransparency = 1
  label.AnchorPoint = Vector2.new(0.5, 0.5)
  label.Position = UDim2.fromScale(0.5, 0.5)
  label.Size = UDim2.fromScale(1, 1)
  label.ImageContent = Content.fromObject(images[1])
  label.Parent = gui
  sdk.hold(ctx, gui)
  gui.Parent = sdk.guiRoot(ctx)

  const hold, fade = attrs.FreezeHold, attrs.FreezeFade
  const settle = attrs.PunchTime
  const flicker = attrs.Flicker
  local shown = 1

  state.up = clock()

  sdk.step(ctx, function()
    const t = clock() - state.up
    const gone = if fade > 0 then math.clamp((t - hold) / fade, 0, 1) else (if t >= hold then 1 else 0)
    const zoom = attrs.Punch:at(t)
    const scale = 1 + (zoom - 1) * (1 - (if settle > 0 then quickOut(t / settle) else 1))
    const life = math.max(hold + fade, 1e-3)
    const shake = math.max(attrs.Shake:at(t), 0) * math.max(1 - t / life, 0)

    label.Size = UDim2.fromScale(scale, scale)
    label.Position = UDim2.new(0.5, random:NextNumber(-1, 1) * shake, 0.5, random:NextNumber(-1, 1) * shake)
    label.ImageTransparency = gone
    back.BackgroundTransparency = gone

    if #images > 1 then
      const index = 1 + math.floor(t * flicker) % 2

      if index ~= shown then
        shown = index
        label.ImageContent = Content.fromObject(images[index])
      end
    end
  end, "late")

  sdk.wait(ctx, hold + fade)
  state.gone = true
  gui.Parent = nil
end

function effect.emit(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any)
  if sdk.context() == "server" then
    return
  end

  const ref = ctx.ref

  -- Duration is Enabled switched on for that long: the loop's ticks through a window
  if not ctx.constant and attrs.EmitDuration > 0 then
    sdk.window(ctx, attrs.EmitDelay + attrs.EmitDuration)

    return
  end

  const looped = ctx.constant
  const mark = { ticks = {} }

  const function letGo()
    if held[ref] == mark then
      held[ref] = nil
    end
  end

  -- an Enabled loop ticks on and on, and so does each hit's Duration window; the first tick holds one look, and a
  -- later one, of its loop or another's, only notes itself so the look holds while its loop goes on
  if looped then
    const holding = held[ref]

    if holding then
      table.insert(holding.ticks, ctx)

      if #holding.ticks > RECENT then
        table.remove(holding.ticks, 1)
      end

      return
    end

    held[ref] = mark
    sdk.hold(ctx, letGo)
  end

  -- whether this loop, or any other that reached the look, still ticks
  const function going(): boolean
    if sdk.looping(ctx) then
      return true
    end

    for _, tick in mark.ticks do
      if sdk.looping(tick) then
        return true
      end
    end

    return false
  end

  if attrs.EmitDelay > 0 then
    sdk.wait(ctx, attrs.EmitDelay)
  end

  const frozen = { up = nil :: number?, gone = not attrs.Freeze }
  local now = 0

  const function clock(): number
    return now
  end

  sdk.step(ctx, function(_, elapsed: number)
    now = elapsed
  end)

  -- asked for first, so the frame is of the moment the look comes in
  if attrs.Freeze then
    sdk.spawn(sdk.join(ctx), freeze, sdk, ctx, attrs, frozen, clock)
  end

  -- a ColorCorrectionEffect draws from Lighting or the camera alone. its LUT is behind engine flags: where they
  -- hide it, the live look is left out and a frozen frame, graded in Luau, plays alone
  const grade = Instance.new("ColorCorrectionEffect")
  const function unlit()
    grade.ColorLutIntensity = 0
  end

  local image: EditableImage? = nil

  if pcall(unlit) then
    const made, editable = pcall(AssetService.CreateEditableImage, AssetService, { Size = lut.SIZE })

    if made then
      image = editable
    end
  end

  const graded = image ~= nil

  if graded then
    const editable = image :: EditableImage

    sdk.hold(ctx, grade)
    sdk.hold(ctx, function()
      editable:Destroy()
    end)
    grade.Name = "PostFX"
    grade.Archivable = false
    grade.Parent = workspace.CurrentCamera
  else
    grade:Destroy()
    sdk.warn(ctx, "Post FX's looks need a ColorCorrectionEffect LUT, which this client lacks; only Freeze plays")

    if not attrs.Freeze then
      return
    end
  end

  const pixels = buffer.create(lut.BYTES)

  -- a LUT drawn straight from the image (Content.fromObject) changes nothing on screen, but a DataModel snapshot of
  -- it does; the snapshot keeps the pixels as they were, so a changed look is snapshotted again, 1 to 4 ms against
  -- 0.03 to swap between finished ones (measured 2026-11-30)
  const function bake(look: lut.look): Content
    const editable = image :: EditableImage

    lut.fill(pixels, look)
    editable:WritePixelsBuffer(Vector2.zero, lut.SIZE, pixels)

    const result, content = AssetService:CreateDataModelContentAsync(Content.fromObject(editable))

    if result ~= Enum.CreateContentResult.Success then
      error(`the LUT could not be made ({result})`)
    end

    return content
  end

  local baked: { Content } = {}
  -- the rows' values the look was last made from
  local builtA: number?, builtB: number? = nil, nil

  -- the step swaps between the baked looks every frame, so both are made before either is shown
  const function build(t: number)
    const look, negative = lookAt(attrs, attrs.Look, t)
    const first = bake(look)
    const second = if negative then bake(negative) else nil

    baked = { first, second }
    builtA, builtB = shapedAt(attrs, t)
  end

  if graded then
    build(0)
  end

  const fadeIn, fadeOut = attrs.FadeIn, attrs.FadeOut
  local release: number? = nil
  local shown: Content? = nil

  -- the swap and the strength each frame; making a look again can yield, which a step may not, so the loop below
  -- does that
  sdk.step(ctx, function(_, elapsed: number)
    -- the look holds until the frozen frame is up, so the frame lands on the look and not on the bare picture, and
    -- lets go of a frame that keeps it waiting too long
    local waiting = not frozen.gone and frozen.up == nil

    if waiting and elapsed > FREEZE_WAIT then
      frozen.gone = true
      waiting = false
    end

    if release == nil and not waiting and (not looped or not going()) then
      release = math.max(elapsed, fadeIn)
    elseif release ~= nil and looped and going() then
      -- a hit's window reached the look as it faded: it comes back up and holds again
      release = nil
    end

    if not graded then
      return
    end

    -- Impact flips between the ink and its negative
    local index = 1

    if #baked > 1 and attrs.Flicker > 0 then
      index = 1 + math.floor(elapsed * attrs.Flicker) % 2
    end

    const pick = baked[index]

    if pick ~= shown then
      shown = pick
      grade.ColorLutContent = pick
    end

    grade.ColorLutIntensity = math.clamp(attrs.Strength:at(elapsed) * envelope(elapsed, fadeIn, fadeOut, release), 0, 1)
  end)

  while release == nil or now < (release :: number) + fadeOut or not frozen.gone do
    sdk.wait(ctx, 1e-3)

    if not graded then
      continue
    end

    local reshaped = false

    if looped and release == nil then
      const fresh = sdk.refresh(ctx)

      if fresh ~= attrs then
        reshaped = shapeChanged(attrs, fresh)
        attrs = fresh
      end
    end

    -- an animated row makes the look again while it moves, and stops once its modifiers have finished
    const a, b = shapedAt(attrs, now)

    if reshaped or a ~= builtA or b ~= builtB then
      build(now)
    end
  end
end

return effect
