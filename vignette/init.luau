local _ = [[
VFX Forge battery: Vignette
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
const hold = require(script.hold)
const shade = require(script.shade)

-- under a game's own screens, so its HUD stays readable over the shade
const DISPLAY_ORDER = -1

const effect = {}

-- the one vignette each instance plays, which every emit and loop that reaches it keeps up. module state against the
-- sdk's rule, since nothing else outlives a single emit
const records: { [Instance]: hold.Record } = {}
-- what each vignette playing now shows, and the one screen they share, made by the first and taken away by the last
-- to end. a live reload's new version makes a screen of its own, so the two stack until the old one's end
const looks: { [any]: shade.Look } = {}

type Screen = {
  gui: ScreenGui,
  frame: Frame,
  gradient: UIGradient,
  shown: shade.Shown,
  -- the size and softness the gradient's keypoints were built for
  size: number,
  soft: number,
}

local screen: Screen? = nil
local serial = 0
-- why the engine refused the elliptical gradient, once it has: it will not gain one while the game runs, so every later
-- emit and tick plays nothing rather than fail again
local refused: string? = nil

effect.sdk_version = 1
effect.id = "vignette"
effect.display = { name = "Vignette", icon = "regular/circle-dot", category = "camera" }
-- plays on the screen, so where the instance sits does not matter: in the workspace, or anywhere an emit reaches it
effect.classifier = "RayValue.ForgeVignette"
effect.constant = true

const function always(): boolean
  return true
end

effect.layout = {
  { title = "Emit", entries = { "Enabled", "EmitDelay", "EmitDuration" } },
  { title = "Fade", entries = { "FadeIn", "FadeOut" } },
  { title = "Shade", entries = { "Color", "Strength", "Size", "Softness" } },
}

function effect.params(sdk: SDK.V1): SDK.Params
  return {
    attributes = {
      Enabled = sdk
        .knob(false)
        :label("Enabled")
        :hint("On, the vignette stays until switched off, then fades out. Off, an emit holds it for Duration."),
      EmitDelay = sdk.knob(0):min(0):unit("seconds"):label("Delay"):hint("Seconds before it comes in."),
      EmitDuration = sdk.knob(1):min(0):unit("seconds"):label("Duration"):hint(
        "Seconds an emit holds the vignette, as if Enabled were on for that long. 0 comes in and goes at once."
      ),
      FadeIn = sdk
        .knob(0.25)
        :min(0)
        :unit("seconds")
        :label("In")
        :hint("Seconds the vignette takes to come in. 0 snaps in."),
      FadeOut = sdk.knob(0.5):min(0):unit("seconds"):label("Out"):hint("Seconds the vignette takes to go."),

      Color = sdk.knob(Color3.new(0, 0, 0)):mod():label("Color"):hint("The color of the shade. Black darkens."),
      Strength = sdk
        .knob(0.63)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :label("Strength")
        :hint("How opaque the shade is where it is darkest: 0.3 a hint, 0.6 a mood, 1 the corners gone."),
      Size = sdk.knob(0.96):min(0):max(2):slider(0, 1.5):mod():label("Size"):hint(
        "How far out the clear middle reaches: at 1 the shade is half way in at the screen's sides. Lower closes it in."
      ),
      Softness = sdk
        .knob(0.69)
        :min(0)
        :max(2)
        :slider(0, 1.5)
        :mod()
        :label("Soft")
        :hint("How gradually the middle darkens toward the edges: 0 is a hard ring, 0.7 a lens's falloff."),

      -- how often an Enabled loop ticks: a tick only checks that the vignette is still held, so once a second is plenty
      Rate = sdk.knob(1):min(0.1):unit("perSecond"):hidden(always),
    },
  }
end

function effect.duration(_: SDK.V1, attrs: any)
  return attrs.EmitDelay + math.max(attrs.FadeIn, attrs.EmitDuration) + attrs.FadeOut
end

function effect.template(_: SDK.V1)
  const value = Instance.new("RayValue")

  value.Name = "Vignette"
  value:AddTag("ForgeVignette")

  return value
end

const function build(sdk: SDK.V1, ctx: SDK.Ctx): Screen?
  const gradient = Instance.new("UIGradient")
  -- Type Elliptical and Scale came to UIGradient as a beta, on for every platform's client by 2026-12-07. a client
  -- without them is refused here, once, rather than on every tick of a loop
  const made, problem = pcall(function()
    gradient.Type = Enum.GradientType.Elliptical
    gradient.Scale = shade.SPAN
  end)

  if not made then
    gradient:Destroy()
    refused = tostring(problem)

    return nil
  end

  const gui = Instance.new("ScreenGui")

  gui.Name = "Vignette"
  gui.Archivable = false
  gui.ResetOnSpawn = false
  gui.IgnoreGuiInset = true
  gui.ScreenInsets = Enum.ScreenInsets.None
  gui.DisplayOrder = DISPLAY_ORDER

  const frame = Instance.new("Frame")

  frame.BorderSizePixel = 0
  frame.AnchorPoint = Vector2.new(0.5, 0.5)
  frame.Position = UDim2.fromScale(0.5, 0.5)
  frame.Size = UDim2.fromScale(1, 1)
  frame.BackgroundTransparency = 1
  frame.Visible = false
  gradient.Parent = frame
  frame.Parent = gui
  gui.Parent = sdk.guiRoot(ctx)

  return {
    gui = gui,
    frame = frame,
    gradient = gradient,
    shown = shade.shown(Color3.new(0, 0, 0)),
    size = -1,
    soft = -1,
  }
end

const function refusal(sdk: SDK.V1, ctx: SDK.Ctx)
  sdk.warn(
    ctx,
    `Vignette needs UIGradient's Elliptical type, which this build of Roblox lacks ({refused}), so it plays nothing here`
  )
end

-- the screen shows the strongest vignette playing, eased into as it takes over: its color and opacity on the frame,
-- its size and softness in the gradient's keypoints, built again only when they moved. `by` is the look whose step
-- paints, `dt` that step's
const function paint(by: shade.Look?, dt: number)
  const at = screen

  if not at then
    return
  end

  const shown = at.shown

  shade.follow(shown, looks, by, dt)

  if not shown.top then
    at.frame.Visible = false

    return
  end

  if shown.size ~= at.size or shown.soft ~= at.soft then
    const keypoints = {}

    for _, point in shade.keypoints(shown.size, shown.soft) do
      table.insert(keypoints, NumberSequenceKeypoint.new(point[1], point[2]))
    end

    at.size, at.soft = shown.size, shown.soft
    at.gradient.Transparency = NumberSequence.new(keypoints)
  end

  at.frame.BackgroundColor3 = shown.color
  at.frame.BackgroundTransparency = 1 - shown.opacity
  at.frame.Visible = true
end

function effect.emit(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any)
  if sdk.context() == "server" then
    if not ctx.constant then
      sdk.warn(ctx, "Vignette draws on clients and in Studio only, so an emit on the server plays nothing")
    end

    return
  end

  if refused then
    refusal(sdk, ctx)

    return
  end

  -- every emit and loop of one instance keeps up one vignette: this emit plays it, or hands its part to the one
  -- playing
  const record = hold.enter(sdk, ctx, records, attrs)

  if not record then
    return
  end

  -- the screen was taken away under it (the gui root cleared): a new one stands in
  if screen and screen.gui.Parent == nil then
    screen.gui:Destroy()
    screen = nil
  end

  if not screen then
    screen = build(sdk, ctx)

    -- refused: this emit's record ends with it, and every emit from here on stops above before it takes one
    if not screen then
      refusal(sdk, ctx)

      return
    end
  end

  serial += 1

  const look: shade.Look = { opacity = 0, color = attrs.Color.value, size = 1, soft = 1, serial = serial }

  looks[record] = look
  sdk.hold(ctx, function()
    looks[record] = nil

    if next(looks) ~= nil then
      paint(nil, 0)

      return
    end

    const gone = screen

    screen = nil

    if gone then
      gone.gui:Destroy()
    end
  end)

  -- the seconds into this emit the rows' modifiers count from, moved on when a later emit's rows take over
  local origin = 0
  local latest: any = nil

  sdk.step(ctx, function(dt: number, elapsed: number)
    if record.fresh then
      attrs = record.fresh
      record.fresh = nil
      origin = elapsed
    end

    const level = hold.step(record, dt, attrs.FadeIn, attrs.FadeOut)
    const t = elapsed - origin

    look.opacity = math.clamp(attrs.Strength:at(t), 0, 1) * level
    look.color = attrs.Color:at(t)
    look.size = shade.quantize(math.clamp(attrs.Size:at(t), 0, 2))
    look.soft = shade.quantize(math.clamp(attrs.Softness:at(t), 0, 2))
    paint(look, dt)
  end)

  while not hold.done(record) do
    sdk.wait(ctx, 1e-3)

    -- a loop holding the vignette follows edits made while it plays
    if hold.looped(record) then
      const fresh = sdk.refresh(ctx)

      if fresh ~= latest then
        latest = fresh
        attrs = fresh
        origin = 0
      end
    end
  end

  hold.finish(records, ctx.ref, record)
end

return effect
