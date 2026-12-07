local _ = [[
VFX Forge battery: Lighting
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
const fog = require(script.fog)
const hold = require(script.hold)
const presets = require(script.presets)

const Lighting = game:GetService("Lighting")

-- the name of the post effects and the sky it makes, which every emit shares
const MADE = "ForgeLighting"
-- the attribute counting the emits sharing one of them, kept on it so a live reload's new version shares it too
const USERS = "Users"
const WHITE = Color3.new(1, 1, 1)

const effect = {}

-- the one change each instance plays, which every emit and loop that reaches it keeps up. module state against the
-- sdk's rule, since nothing else outlives a single emit
const records: { [Instance]: hold.Record } = {}

-- what a swapped in sky takes from the picked one
const SKY_LOOK = {
  "SkyboxBk",
  "SkyboxDn",
  "SkyboxFt",
  "SkyboxLf",
  "SkyboxRt",
  "SkyboxUp",
  "SunTextureId",
  "MoonTextureId",
  "StarCount",
  "SunAngularSize",
  "MoonAngularSize",
  "CelestialBodiesShown",
}

-- a post effect as it is made: at rest, showing nothing until a row moves it
const NEUTRAL: { [string]: { [string]: any } } = {
  BlurEffect = { Size = 0 },
  BloomEffect = { Intensity = 0 },
  SunRaysEffect = { Intensity = 0 },
  DepthOfFieldEffect = { FarIntensity = 0, NearIntensity = 0 },
  ColorCorrectionEffect = { TintColor = WHITE, Saturation = 0, Contrast = 0, Brightness = 0 },
}

-- a row's default as the chosen preset has it
const function preset(name: string)
  return function(_: SDK.Ctx, attrs: any): any
    const given = presets.look(attrs.Preset)[name]

    return if given == nil then (presets.BASE :: any)[name] else given
  end
end

effect.sdk_version = 1
effect.id = "lighting"
effect.display = { name = "Lighting", icon = "regular/sun-bright", category = "camera" }
-- it changes the whole scene, so where the instance sits does not matter: in the workspace, or anywhere an emit
-- reaches it
effect.classifier = "RayValue.ForgeLighting"
effect.constant = true

-- a rule hiding a group's other rows while its amount row rests at 0
const function off(name: string)
  return function(_: SDK.Ctx, attrs: any): boolean
    const row = attrs[name]
    const value = if type(row) == "table" then row.value else row

    return value == 0
  end
end

const function unchanged(_: SDK.Ctx, attrs: any): boolean
  return not attrs.ChangeTime
end

const function always(): boolean
  return true
end

effect.layout = {
  "Preset",
  { title = "Emit", entries = { "Enabled", "EmitDelay", "EmitDuration" } },
  { title = "Fade", entries = { "FadeIn", "FadeOut" } },
  { title = "Scene", entries = { "Exposure", "Sun", "Ambient", "AmbientAmount" } },
  { title = "Fog", entries = { "Fog", "FogColor" } },
  { title = "Grade", entries = { "Tint", "Saturation", "Contrast", "Brighten" } },
  { title = "Blur", entries = { "Blur" } },
  { title = "Bloom", entries = { "Bloom", "BloomSize", "BloomThreshold" } },
  { title = "Rays", entries = { "Rays", "RaysSpread" } },
  { title = "Focus", entries = { "Focus", "FocusDistance", "FocusRadius" } },
  { title = "Time", entries = { "ChangeTime", "Time" } },
  { title = "Sky", entries = { "Sky", "SkySpin", "SkyTurn" } },
}

function effect.params(sdk: SDK.V1): SDK.Params
  return {
    attributes = {
      Preset = sdk
        .knob(presets.DEFAULT)
        :options(presets.NAMES)
        :label("Preset")
        :hint("Sets every row below to a look. A row you change keeps your value whichever preset is picked."),

      Enabled = sdk.knob(false):label("Enabled"):hint(
        "On, the scene stays changed until switched off, then eases back. Off, an emit holds it for Duration."
      ),
      EmitDelay = sdk.knob(0):min(0):unit("seconds"):label("Delay"):hint("Seconds before it comes in."),
      EmitDuration = sdk
        .knob(preset("EmitDuration"))
        :min(0)
        :unit("seconds")
        :label("Duration")
        :hint("Seconds an emit holds the change, as if Enabled were on for that long. 0 is a flash."),
      FadeIn = sdk
        .knob(preset("FadeIn"))
        :min(0)
        :unit("seconds")
        :label("In")
        :hint("Seconds the change takes to come in. 0 snaps."),
      FadeOut = sdk
        .knob(preset("FadeOut"))
        :min(0)
        :unit("seconds")
        :label("Out")
        :hint("Seconds the scene takes to go back."),

      Exposure = sdk
        .knob(preset("Exposure"))
        :min(-4)
        :max(4)
        :slider(-3, 3)
        :mod()
        :label("Exposure")
        :hint("Stops of light added to the whole picture: 1 a flash, 2 a blast, -2 a sudden dark."),
      Sun = sdk
        .knob(preset("Sun"))
        :min(0)
        :max(4)
        :slider(0, 2)
        :mod()
        :label("Sun")
        :hint("The sun and sky light times this: 0 puts the world in shadow, as a domain closing, 1 leaves it."),
      Ambient = sdk.knob(preset("Ambient")):mod():label("Ambient"):hint(
        "The color the light in shade turns toward: white brightens it, black darkens it, a hue tints it."
      ),
      AmbientAmount = sdk
        .knob(preset("AmbientAmount"))
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :label("Amount")
        :hint("How far the shade turns toward Ambient. 0 leaves it."),

      Tint = sdk
        .knob(preset("Tint"))
        :mod()
        :label("Tint")
        :hint("The whole picture multiplied by this color. White leaves it."),
      Saturation = sdk
        .knob(preset("Saturation"))
        :min(-1)
        :max(1)
        :slider(-1, 1)
        :mod()
        :label("Saturation")
        :hint("-1 is gray, 0 as it is, 1 vivid."),
      Contrast = sdk
        .knob(preset("Contrast"))
        :min(-1)
        :max(1)
        :slider(-1, 1)
        :mod()
        :label("Contrast")
        :hint("0 as it is, 0.5 punchy."),
      Brighten = sdk
        .knob(preset("Brighten"))
        :min(-1)
        :max(1)
        :slider(-1, 1)
        :mod()
        :label("Brightness")
        :hint("Lifts or drops every color by the same amount, unlike Exposure, which scales them."),

      Fog = sdk.knob(preset("Fog")):min(0):max(1):slider(0, 1):mod():label("Amount"):hint(
        "How thick the air turns: 0.3 a haze, 1 a wall a few dozen studs off. Uses the place's Atmosphere when it has one."
      ),
      FogColor = sdk
        .knob(preset("FogColor"))
        :mod()
        :hidden(off("Fog"))
        :label("Color")
        :hint("The color the far scene fades into."),

      Blur = sdk.knob(preset("Blur")):min(0):max(56):slider(0, 24):places(1):mod():label("Size"):hint(
        "How far the picture smears, in pixels. 4 softens, 12 dazes, 24 knocks out. A place's own blur shows under it, never on top."
      ),

      Bloom = sdk
        .knob(preset("Bloom"))
        :min(0)
        :max(4)
        :slider(0, 2)
        :mod()
        :label("Amount")
        :hint("Glow added around bright things, on top of the place's own: 0.5 a flare, 2 blinding."),
      BloomSize = sdk
        .knob(preset("BloomSize"))
        :min(0)
        :max(56)
        :slider(0, 56)
        :places(1)
        :mod()
        :hidden(off("Bloom"))
        :label("Size")
        :hint("How far the glow spreads, in pixels."),
      BloomThreshold = sdk
        .knob(preset("BloomThreshold"))
        :min(0)
        :max(4)
        :slider(0, 2)
        :mod()
        :hidden(off("Bloom"))
        :label("Cut")
        :hint("How bright a thing must be to glow: 0 makes everything glow, 2 only neon and lights."),

      Rays = sdk
        .knob(preset("Rays"))
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :label("Amount")
        :hint("Shafts of sunlight around the sun, seen when looking toward it."),
      RaysSpread = sdk
        .knob(preset("RaysSpread"))
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :hidden(off("Rays"))
        :label("Spread")
        :hint("How long the shafts reach across the screen."),

      Focus = sdk
        .knob(preset("Focus"))
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :label("Amount")
        :hint("How blurred everything out of focus turns, near and far: 0.5 a camera's depth, 1 a dream."),
      FocusDistance = sdk
        .knob(preset("FocusDistance"))
        :min(0)
        :max(200)
        :slider(0, 100)
        :places(1)
        :unit("studs")
        :mod()
        :hidden(off("Focus"))
        :label("Distance")
        :hint("Studs from the camera to what stays sharp."),
      FocusRadius = sdk
        .knob(preset("FocusRadius"))
        :min(0)
        :max(50)
        :slider(0, 50)
        :places(1)
        :unit("studs")
        :mod()
        :hidden(off("Focus"))
        :label("Depth")
        :hint("Studs around that distance that stay sharp."),

      ChangeTime = sdk
        .knob(preset("ChangeTime"))
        :label("Change")
        :hint("Turns the clock toward Hour while it plays, moving the sun and the sky's color with it."),
      Time = sdk
        .knob(preset("Time"))
        :min(0)
        :max(24)
        :slider(0, 24)
        :places(1)
        :mod()
        :hidden(unchanged)
        :label("Hour")
        :hint("The hour the clock turns to, the short way round: 0 midnight, 6 dawn, 18 dusk."),

      Sky = sdk.knob():instance({ "Sky" }):label("Sky"):hint(
        "A Sky to swap in while it plays, kept anywhere (inside the effect, say). It swaps in once the change is halfway in and back once it is halfway out, since a skybox cannot fade. Empty, the place's sky stays."
      ),
      SkySpin = sdk
        .knob(preset("SkySpin"))
        :min(-360)
        :max(360)
        :slider(-30, 30)
        :places(1)
        :mod()
        :label("Spin")
        :hint("Degrees a second the sky turns around the up axis: 2 drifts, 20 whirls."),
      SkyTurn = sdk
        .knob(preset("SkyTurn"))
        :mod()
        :label("Turn")
        :hint("Degrees the sky is turned by at the peak, about X, Y and Z: tilt it to set the horizon askew."),

      -- how often an Enabled loop ticks: a tick only checks that the change is still held, so once a second is plenty
      Rate = sdk.knob(1):min(0.1):unit("perSecond"):hidden(always),
    },
  }
end

function effect.duration(_: SDK.V1, attrs: any)
  return attrs.EmitDelay + math.max(attrs.FadeIn, attrs.EmitDuration) + attrs.FadeOut
end

function effect.template(_: SDK.V1)
  const value = Instance.new("RayValue")

  value.Name = "Lighting"
  value:AddTag("ForgeLighting")

  return value
end

type Claim = { writer: SDK.Writer, base: any }

-- a writer on one of the scene's properties, and the value the property held before the first of the emits playing
-- now changed it, so overlapping emits each blend from the scene as it was and the last to end puts that back. the
-- count of emits holding it is kept on the effect's container, which a live reload leaves standing, and the value on
-- the scene object itself, which a save stores (see heal)
const function claim(sdk: SDK.V1, ctx: SDK.Ctx, obj: Instance, property: string): Claim
  const container = sdk.container(ctx)
  const count = `Users{obj.ClassName}{property}`
  const kept = `{MADE}{property}`
  const users = container:GetAttribute(count) or 0

  if users == 0 then
    obj:SetAttribute(kept, (obj :: any)[property])
  end

  container:SetAttribute(count, users + 1)
  sdk.hold(ctx, function()
    const left = (container:GetAttribute(count) or 1) - 1

    container:SetAttribute(count, if left > 0 then left else nil)

    if left <= 0 then
      obj:SetAttribute(kept, nil)
    end
  end)

  return { writer = sdk.getWriter(ctx, obj, property), base = obj:GetAttribute(kept) }
end

-- in Studio's editor the Lighting it writes is the place's own, so a place saved while a change plays keeps the change,
-- and beside each property it changed the value that property had before. puts back every such value no emit playing
-- now holds, so a change never outlives the session it played in
const function heal(sdk: SDK.V1, ctx: SDK.Ctx, obj: Instance?)
  if not obj then
    return
  end

  const container = sdk.container(ctx)

  for name, value in obj:GetAttributes() do
    const property = string.match(name, `^{MADE}(.+)$`)

    if not property or container:GetAttribute(`Users{obj.ClassName}{property}`) then
      continue
    end

    pcall(function()
      (obj :: any)[property] = value
    end)
    obj:SetAttribute(name, nil)
  end
end

-- the one instance of a class named MADE under `parent`, which every emit shares: made by the first and destroyed by
-- the last to end
const function shared(sdk: SDK.V1, ctx: SDK.Ctx, parent: Instance, class: string): Instance
  local found: Instance? = nil

  for _, child in parent:GetChildren() do
    if child.Name == MADE and child.ClassName == class then
      found = child

      break
    end
  end

  if not found then
    const made = Instance.new(class)

    made.Name = MADE
    made.Archivable = false

    for property, value in NEUTRAL[class] or {} do
      (made :: any)[property] = value
    end

    made.Parent = parent
    found = made
  end

  const one = found :: Instance

  one:SetAttribute(USERS, (one:GetAttribute(USERS) or 0) + 1)
  sdk.hold(ctx, function()
    const left = (one:GetAttribute(USERS) or 1) - 1

    if left > 0 then
      one:SetAttribute(USERS, left)
    else
      one:Destroy()
    end
  end)

  return one
end

-- the sky the place shows, never the one made for an emit when it has none
const function placeSky(): Sky?
  for _, child in Lighting:GetChildren() do
    if child:IsA("Sky") and child.Name ~= MADE then
      return child
    end
  end

  return nil
end

-- whether a row moves anything: animated, or resting off its neutral value
const function used(track: any, neutral: any): boolean
  return track.animated or track.value ~= neutral
end

function effect.emit(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any)
  if sdk.context() == "server" then
    if not ctx.constant then
      sdk.warn(ctx, "Lighting changes the scene on clients and in Studio only, so an emit on the server plays nothing")
    end

    return
  end

  -- every emit and loop of one instance keeps up one change: this emit plays it, or hands its part to the one playing
  const record = hold.enter(sdk, ctx, records, attrs)

  if not record then
    return
  end

  const ref = ctx.ref
  const atmosphere = Lighting:FindFirstChildWhichIsA("Atmosphere")

  heal(sdk, ctx, Lighting)
  heal(sdk, ctx, atmosphere)
  heal(sdk, ctx, placeSky())

  -- what the emit writes, claimed once a row first moves it, so a place script stays free to change the rest; once
  -- claimed it is written every frame, at rest when its row goes back to neutral
  const claims: { [Instance]: { [string]: Claim } } = {}
  const writers: { [Instance]: { [string]: SDK.Writer } } = {}
  const posts: { [string]: Instance } = {}

  const function claimed(obj: Instance, property: string, wanted: boolean): Claim?
    const props = claims[obj] or {}
    local entry = props[property]

    claims[obj] = props

    if not entry and wanted then
      entry = claim(sdk, ctx, obj, property)
      props[property] = entry
    end

    return entry
  end

  const function set(obj: Instance, property: string, value: any)
    const props = writers[obj] or {}
    local writer = props[property]

    writers[obj] = props

    if not writer then
      writer = sdk.getWriter(ctx, obj, property)
      props[property] = writer
    end

    writer:set(value)
  end

  -- the post effect of a class under the camera, made once a row first asks for one and shared with every other emit,
  -- each writing it through writers: the newest shows and none stacks on another. a second BlurEffect of the same
  -- size blurs no more, the stronger one wins, while a second BloomEffect adds its intensity to the place's
  -- (measured 2026-12-02)
  const function post(class: string, wanted: boolean): any
    local made = posts[class]

    if not made and wanted then
      made = shared(sdk, ctx, workspace.CurrentCamera, class)
      posts[class] = made
    end

    return made
  end

  -- the sky it writes: the place's, or one made for every emit to share when it has none
  local sky: Sky? = nil
  local shown: Sky? = nil
  local orientation: Claim? = nil
  local spun = 0
  local last = 0

  const function skyOf(): Sky
    if not sky then
      sky = placeSky() or shared(sdk, ctx, Lighting, "Sky") :: Sky
    end

    return sky :: Sky
  end

  -- the seconds into this emit the rows' modifiers count from, moved on when a later emit's rows take over
  local origin = 0
  local latest: any = nil

  sdk.step(ctx, function(dt: number, elapsed: number)
    if record.fresh then
      attrs = record.fresh
      record.fresh = nil
      origin = elapsed
    end

    const k = hold.step(record, dt, attrs.FadeIn, attrs.FadeOut)
    const t = elapsed - origin

    const exposure = claimed(Lighting, "ExposureCompensation", used(attrs.Exposure, 0))

    if exposure then
      exposure.writer:set(exposure.base + math.clamp(attrs.Exposure:at(t), -4, 4) * k)
    end

    const sun = claimed(Lighting, "Brightness", used(attrs.Sun, 1))

    if sun then
      sun.writer:set(sun.base * (1 + (math.max(attrs.Sun:at(t), 0) - 1) * k))
    end

    const shaded = used(attrs.AmbientAmount, 0)
    const ambient = claimed(Lighting, "Ambient", shaded)
    const outdoor = claimed(Lighting, "OutdoorAmbient", shaded)

    if ambient and outdoor then
      const shade = math.clamp(attrs.AmbientAmount:at(t), 0, 1) * k
      const toward = attrs.Ambient:at(t)

      ambient.writer:set(ambient.base:Lerp(toward, shade))
      outdoor.writer:set(outdoor.base:Lerp(toward, shade))
    end

    const foggy = used(attrs.Fog, 0)

    -- an Atmosphere hides Lighting's own fog, so with one the fog is its density
    if atmosphere then
      const density = claimed(atmosphere, "Density", foggy)
      const color = claimed(atmosphere, "Color", foggy)
      const decay = claimed(atmosphere, "Decay", foggy)

      if density and color and decay then
        const thick = math.clamp(attrs.Fog:at(t), 0, 1) * k
        const tint = attrs.FogColor:at(t)

        density.writer:set(fog.density(density.base, thick))
        color.writer:set(color.base:Lerp(tint, thick))
        decay.writer:set(decay.base:Lerp(tint, thick))
      end
    else
      const near = claimed(Lighting, "FogStart", foggy)
      const far = claimed(Lighting, "FogEnd", foggy)
      const color = claimed(Lighting, "FogColor", foggy)

      if near and far and color then
        const thick = math.clamp(attrs.Fog:at(t), 0, 1) * k
        const start, finish = fog.range(near.base, far.base, thick)

        near.writer:set(start)
        far.writer:set(finish)
        color.writer:set(color.base:Lerp(attrs.FogColor:at(t), thick))
      end
    end

    const grade = post(
      "ColorCorrectionEffect",
      used(attrs.Tint, WHITE) or used(attrs.Saturation, 0) or used(attrs.Contrast, 0) or used(attrs.Brighten, 0)
    )

    if grade then
      set(grade, "TintColor", WHITE:Lerp(attrs.Tint:at(t), k))
      set(grade, "Saturation", math.clamp(attrs.Saturation:at(t), -1, 1) * k)
      set(grade, "Contrast", math.clamp(attrs.Contrast:at(t), -1, 1) * k)
      set(grade, "Brightness", math.clamp(attrs.Brighten:at(t), -1, 1) * k)
    end

    const blur = post("BlurEffect", used(attrs.Blur, 0))

    if blur then
      set(blur, "Size", math.clamp(attrs.Blur:at(t), 0, 56) * k)
    end

    const bloom = post("BloomEffect", used(attrs.Bloom, 0))

    if bloom then
      set(bloom, "Intensity", math.clamp(attrs.Bloom:at(t), 0, 4) * k)
      set(bloom, "Size", math.clamp(attrs.BloomSize:at(t), 0, 56))
      set(bloom, "Threshold", math.clamp(attrs.BloomThreshold:at(t), 0, 4))
    end

    const rays = post("SunRaysEffect", used(attrs.Rays, 0))

    if rays then
      set(rays, "Intensity", math.clamp(attrs.Rays:at(t), 0, 1) * k)
      set(rays, "Spread", math.clamp(attrs.RaysSpread:at(t), 0, 1))
    end

    const focus = post("DepthOfFieldEffect", used(attrs.Focus, 0))

    if focus then
      const amount = math.clamp(attrs.Focus:at(t), 0, 1) * k

      set(focus, "FarIntensity", amount)
      set(focus, "NearIntensity", amount)
      set(focus, "FocusDistance", math.clamp(attrs.FocusDistance:at(t), 0, 200))
      set(focus, "InFocusRadius", math.clamp(attrs.FocusRadius:at(t), 0, 50))
    end

    const clock = claimed(Lighting, "ClockTime", attrs.ChangeTime)

    if clock then
      const hour = math.clamp(attrs.Time:at(t), 0, 24)
      -- the short way round the clock
      const turn = (hour - clock.base + 12) % 24 - 12

      clock.writer:set((clock.base + turn * (if attrs.ChangeTime then k else 0)) % 24)
    end

    -- a skybox cannot fade, so the picked one is in while the change is past halfway
    const picked = attrs.Sky :: Sky?
    const showing = if picked and k >= 0.5 then picked else nil

    if showing ~= shown then
      const target = skyOf()

      shown = showing

      for _, property in SKY_LOOK do
        const look = claimed(target, property, true) :: Claim

        look.writer:set(if showing then (showing :: any)[property] else look.base)
      end
    end

    -- the sky turns while the change comes in or holds, and stands as it fades
    if k >= last then
      spun += attrs.SkySpin:at(t) * dt
    end

    last = k

    -- at the peak a whole turn round shows the same sky, so the turn is wrapped there and eases back the short way
    if k >= 1 then
      spun = (spun + 180) % 360 - 180
    end

    if not orientation and (spun ~= 0 or used(attrs.SkyTurn, Vector3.zero)) then
      orientation = claimed(skyOf(), "SkyboxOrientation", true)
    end

    if orientation then
      orientation.writer:set(orientation.base + (attrs.SkyTurn:at(t) + Vector3.new(0, spun, 0)) * k)
    end
  end)

  while not hold.done(record) do
    sdk.wait(ctx, 1e-3)

    -- a loop holding the change follows edits made while it plays
    if hold.looped(record) then
      const fresh = sdk.refresh(ctx)

      if fresh ~= latest then
        latest = fresh
        attrs = fresh
        origin = 0
      end
    end
  end

  hold.finish(records, ref, record)
end

return effect
