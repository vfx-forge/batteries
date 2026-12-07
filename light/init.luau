local _ = [[
VFX Forge battery: Light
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

const KINDS = { "Point", "Spot", "Surface" }
const FACES = { "Front", "Back", "Top", "Bottom", "Left", "Right" }
const CLASSES = { Point = "PointLight", Spot = "SpotLight", Surface = "SurfaceLight" }
-- the engine's own caps on a light
const MAX_RANGE = 60
const MAX_ANGLE = 180

const effect = {}

-- the one light each instance plays, which every emit and loop that reaches it keeps up. module state against the
-- sdk's rule, since nothing else outlives a single emit; a live reload starts the new version's lights afresh while
-- the old version's fade out
const records: { [Instance]: hold.Record } = {}
const random = Random.new()

effect.sdk_version = 1
effect.id = "light"
effect.display = { name = "Light", icon = "regular/lightbulb-on", category = "emitters" }
-- the light is made in the effect's container and follows the place the instance sits in, so the instance itself can
-- sit anywhere: in a part, an attachment, a model or a folder inside one
effect.classifier = "RayValue.ForgeLight"
effect.constant = true

const function aimless(_: SDK.Ctx, attrs: any): boolean
  return attrs.Kind == "Point"
end

const function always(): boolean
  return true
end

effect.layout = {
  { title = "Emit", entries = { "Enabled", "EmitDelay", "EmitDuration" } },
  { title = "Fade", entries = { "FadeIn", "FadeOut" } },
  { title = "Light", entries = { "Kind", "Color", "Brightness", "Range", "Shadows" } },
  { title = "Aim", entries = { "Face", "Angle" }, hidden = aimless },
  { title = "Flicker", entries = { "Flicker", "FlickerRate" } },
  { title = "Place", entries = { "Target", "Offset" } },
}

function effect.params(sdk: SDK.V1): SDK.Params
  return {
    attributes = {
      Enabled = sdk
        .knob(false)
        :label("Enabled")
        :hint("On, the light stays until switched off, then fades out. Off, an emit holds it for Duration."),
      EmitDelay = sdk.knob(0):min(0):unit("seconds"):label("Delay"):hint("Seconds before it comes on."),
      EmitDuration = sdk
        .knob(0)
        :min(0)
        :unit("seconds")
        :label("Duration")
        :hint("Seconds an emit holds the light, as if Enabled were on for that long. 0 is a flash."),
      FadeIn = sdk
        .knob(0.03)
        :min(0)
        :unit("seconds")
        :label("In")
        :hint("Seconds the light takes to come on. 0 snaps on."),
      FadeOut = sdk.knob(0.35):min(0):unit("seconds"):label("Out"):hint("Seconds the light takes to die."),

      Kind = sdk.knob("Point"):options(KINDS):label("Kind"):hint(
        "Point: every way from one spot, as a bulb or a blast. Spot: a cone, as a torch. Surface: out of a face, as a window or a screen."
      ),
      Color = sdk.knob(Color3.fromRGB(255, 190, 110)):mod():label("Color"):hint("The color of the light."),
      Brightness = sdk
        .knob(4)
        :min(0)
        :max(40)
        :slider(0, 20)
        :places(1)
        :mod()
        :label("Brightness")
        :hint("How bright at its peak. 1 is a lamp, 5 a muzzle flash, 15 or more a blast."),
      Range = sdk
        .knob(14)
        :min(0)
        :max(MAX_RANGE)
        :slider(0, MAX_RANGE)
        :places(1)
        :unit("studs")
        :mod()
        :label("Range")
        :hint("How far the light reaches, up to 60 studs."),
      Shadows = sdk
        .knob(false)
        :label("Shadows")
        :hint("Whether the light casts shadows. Costs more; keep it for big, slow lights."),

      Face = sdk
        .knob("Front")
        :options(FACES)
        :hidden(aimless)
        :label("Face")
        :hint("Which way the light points, along the place's own axes. Front is its look direction."),
      Angle = sdk
        .knob(90)
        :min(0)
        :max(MAX_ANGLE)
        :slider(0, MAX_ANGLE)
        :places(1)
        :mod()
        :hidden(aimless)
        :label("Angle")
        :hint("Degrees the light spreads over. 30 is a beam, 180 a whole side."),

      Flicker = sdk
        .knob(0)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :label("Amount")
        :hint("How much the brightness wavers: 0 steady, 0.3 a fire, 1 a failing bulb."),
      FlickerRate = sdk
        .knob(10)
        :min(0)
        :unit("perSecond")
        :label("Rate")
        :hint("How fast it wavers. 4 is a candle, 20 a spark."),

      Target = sdk.knob():instance({ "BasePart", "Attachment", "Model" }):label("Target"):hint(
        "What the light sits on and follows. Empty, it follows the part, attachment or model the effect is in."
      ),
      Offset = sdk
        .knob(Vector3.zero)
        :unit("studs")
        :mod()
        :label("Offset")
        :hint("Studs from that place, along its own axes."),

      -- how often an Enabled loop ticks: a tick only checks that the light is still held, so once a second is plenty
      Rate = sdk.knob(1):min(0.1):unit("perSecond"):hidden(always),
    },
  }
end

function effect.duration(_: SDK.V1, attrs: any)
  return attrs.EmitDelay + math.max(attrs.FadeIn, attrs.EmitDuration) + attrs.FadeOut
end

function effect.template(_: SDK.V1)
  const value = Instance.new("RayValue")

  value.Name = "Light"
  value:AddTag("ForgeLight")

  return value
end

-- where the light sits: its Target, else the nearest part, attachment or model the instance is inside, and only in
-- the workspace, where it shines
const function placeOf(ref: Instance, picked: Instance?): Instance?
  local at = picked

  if not at then
    at = ref.Parent

    while at and at ~= workspace do
      if at:IsA("Attachment") or at:IsA("BasePart") or at:IsA("Model") then
        break
      end

      at = at.Parent
    end
  end

  return if at and at ~= workspace and at:IsDescendantOf(workspace) then at else nil
end

const function frameOf(place: Instance): CFrame
  if place:IsA("Attachment") then
    return place.WorldCFrame
  end

  return (place :: PVInstance):GetPivot()
end

-- the light's own part, which carries it: a SurfaceLight shines only out of a part's face
const function host(sdk: SDK.V1, ctx: SDK.Ctx): Part
  const part = sdk.hold(ctx, Instance.new("Part"))

  part.Name = "Light"
  part.Archivable = false
  part.Locked = true
  part.Anchored = true
  part.CanCollide = false
  part.CanQuery = false
  part.CanTouch = false
  part.CastShadow = false
  part.Transparency = 1
  part.Size = Vector3.new(0.05, 0.05, 0.05)

  return part
end

function effect.emit(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any)
  if sdk.context() == "server" then
    if not ctx.constant then
      sdk.warn(ctx, "Light shines on clients and in Studio only, so an emit on the server plays nothing")
    end

    return
  end

  -- every emit and loop of one instance keeps up one light: this emit plays it, or hands its part to the one playing
  const record = hold.enter(sdk, ctx, records, attrs)

  if not record then
    return
  end

  const ref = ctx.ref

  -- a Target picked once reads nil when it is destroyed or has left the workspace: never stand in the effect's own
  -- model for it
  if attrs.Target == nil and ref:GetAttribute("Target") ~= nil then
    error(
      "Light's Target is gone or outside the workspace: pick another, or clear it to use the model the effect is in"
    )
  end

  const place = placeOf(ref, attrs.Target)

  if not place then
    error("Light has no place to shine from: put it in a part, attachment or model in the workspace, or pick a Target")
  end

  const part = host(sdk, ctx)
  const seed = random:NextNumber(0, 1000)
  local light: Light? = nil
  local kind = ""
  -- the seconds into this emit the rows' modifiers count from, moved on when a later emit's rows take over
  local origin = 0
  local latest: any = nil

  const function build()
    if light then
      light:Destroy()
    end

    kind = attrs.Kind

    const made = Instance.new(CLASSES[kind] or "PointLight") :: Light

    made.Brightness = 0
    made.Parent = part
    light = made
  end

  build()
  part.CFrame = frameOf(place)
  part.Parent = sdk.container(ctx)

  sdk.step(ctx, function(dt: number, elapsed: number)
    if record.fresh then
      attrs = record.fresh
      record.fresh = nil
      origin = elapsed

      if attrs.Kind ~= kind then
        build()
      end
    end

    -- the place was destroyed: the light fades out where it was last
    if place.Parent == nil then
      hold.drop(record)
    end

    const level = hold.step(record, dt, attrs.FadeIn, attrs.FadeOut)
    const t = elapsed - origin

    if place.Parent then
      const goal = frameOf(place) * CFrame.new(attrs.Offset:at(t))

      if part.CFrame ~= goal then
        part.CFrame = goal
      end
    end

    local brightness = math.max(attrs.Brightness:at(t), 0) * level
    const flicker = math.clamp(attrs.Flicker:at(t), 0, 1)

    if flicker > 0 then
      -- math.noise answers about -0.5 to 0.5 here, so the waver dips the light and never lifts it past its peak
      const wave = math.clamp(math.noise(elapsed * attrs.FlickerRate, seed) + 0.5, 0, 1)

      brightness *= 1 - flicker * wave
    end

    const shining = light :: Light

    shining.Brightness = brightness
    shining.Color = attrs.Color:at(t)
    shining.Shadows = attrs.Shadows

    if shining:IsA("PointLight") then
      shining.Range = math.clamp(attrs.Range:at(t), 0, MAX_RANGE)
    else
      const aimed = shining :: SpotLight

      aimed.Range = math.clamp(attrs.Range:at(t), 0, MAX_RANGE)
      aimed.Angle = math.clamp(attrs.Angle:at(t), 0, MAX_ANGLE)
      aimed.Face = Enum.NormalId[attrs.Face]
    end
  end)

  while not hold.done(record) do
    sdk.wait(ctx, 1e-3)

    -- a loop holding the light follows edits made while it plays
    if hold.looped(record) then
      const fresh = sdk.refresh(ctx)

      if fresh ~= latest then
        latest = fresh
        attrs = fresh
        origin = 0

        if attrs.Kind ~= kind then
          build()
        end
      end
    end
  end

  hold.finish(records, ref, record)
end

return effect
