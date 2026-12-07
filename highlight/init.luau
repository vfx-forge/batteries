local _ = [[
VFX Forge battery: Highlight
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

const DEPTHS = { "Behind", "Through" }
-- past 1 the engine draws the fill or outline brighter than its color, the glow of a hit; a mid color has saturated
-- by about 4
const MAX_OPACITY = 10
-- the attribute counting the emits sharing one Highlight, kept on the Highlight so a live reload's new version
-- shares it too
const USERS = "Users"

const effect = {}

-- the one highlight each instance plays, which every emit and loop that reaches it keeps up. module state against
-- the sdk's rule, since nothing else outlives a single emit
const records: { [Instance]: hold.Record } = {}

effect.sdk_version = 1
effect.id = "highlight"
effect.display = { name = "Highlight", icon = "regular/sparkle", category = "meshes" }
-- the Highlight is made in the effect's container and adorns the target, so the instance can sit anywhere inside it
effect.classifier = "RayValue.ForgeHighlight"
effect.constant = true

const function always(): boolean
  return true
end

effect.layout = {
  { title = "Emit", entries = { "Enabled", "EmitDelay", "EmitDuration" } },
  { title = "Fade", entries = { "FadeIn", "FadeOut" } },
  { title = "Fill", entries = { "FillColor", "FillOpacity" } },
  { title = "Outline", entries = { "OutlineColor", "OutlineOpacity" } },
  { title = "Pulse", entries = { "Pulse", "PulseRate" } },
  { title = "Target", entries = { "Target", "Depth" } },
}

function effect.params(sdk: SDK.V1): SDK.Params
  return {
    attributes = {
      Enabled = sdk.knob(false):label("Enabled"):hint(
        "On, the highlight stays until switched off, then fades out. Off, an emit holds it for Duration."
      ),
      EmitDelay = sdk.knob(0):min(0):unit("seconds"):label("Delay"):hint("Seconds before it comes on."),
      EmitDuration = sdk.knob(0):min(0):unit("seconds"):label("Duration"):hint(
        "Seconds an emit holds the highlight, as if Enabled were on for that long. 0 is a flash, as a hit."
      ),
      FadeIn = sdk.knob(0):min(0):unit("seconds"):label("In"):hint("Seconds it takes to come on. 0 snaps on."),
      FadeOut = sdk.knob(0.25):min(0):unit("seconds"):label("Out"):hint("Seconds it takes to go."),

      FillColor = sdk.knob(Color3.new(1, 1, 1)):mod():label("Color"):hint("The color laid over the target."),
      FillOpacity = sdk.knob(0.7):min(0):max(MAX_OPACITY):slider(0, 2):mod():label("Opacity"):hint(
        "How solid the fill is at its peak: 1 hides the target under the color, 0 shows no fill, past 1 it glows brighter."
      ),
      OutlineColor = sdk
        .knob(Color3.new(1, 1, 1))
        :mod()
        :recolor(false)
        :label("Color")
        :hint("The color of the line around the target."),
      OutlineOpacity = sdk
        .knob(1)
        :min(0)
        :max(MAX_OPACITY)
        :slider(0, 2)
        :mod()
        :label("Opacity")
        :hint("How solid the outline is at its peak. 0 draws none, past 1 it glows brighter."),

      Pulse = sdk
        .knob(0)
        :min(0)
        :max(1)
        :slider(0, 1)
        :mod()
        :label("Amount")
        :hint("How far the highlight throbs below its peak: 0 steady, 0.5 a heartbeat, 1 on and off."),
      PulseRate = sdk.knob(2):min(0):unit("perSecond"):label("Rate"):hint("Throbs a second."),

      Target = sdk
        .knob()
        :instance({ "Model", "BasePart" })
        :label("Target")
        :hint("What lights up. Empty, the model the effect is in, or the part when no model holds it."),
      Depth = sdk.knob("Behind"):options(DEPTHS):label("Depth"):hint(
        "Behind: hidden behind what stands in front of it, as a hit. Through: seen through walls, as a marked enemy."
      ),

      -- how often an Enabled loop ticks: a tick only checks that the highlight is still held, so once a second is
      -- plenty
      Rate = sdk.knob(1):min(0.1):unit("perSecond"):hidden(always),
    },
  }
end

function effect.duration(_: SDK.V1, attrs: any)
  return attrs.EmitDelay + math.max(attrs.FadeIn, attrs.EmitDuration) + attrs.FadeOut
end

function effect.template(_: SDK.V1)
  const value = Instance.new("RayValue")

  value.Name = "Highlight"
  value:AddTag("ForgeHighlight")

  return value
end

-- what lights up: its Target, else the nearest model the instance is inside, else the nearest part, and only in
-- the workspace, where it shows
const function targetOf(ref: Instance, picked: Instance?): Instance?
  local found = picked

  if not found then
    local at = ref.Parent

    while at and at ~= workspace do
      if at:IsA("Model") then
        found = at

        break
      end

      if not found and at:IsA("BasePart") then
        found = at
      end

      at = at.Parent
    end
  end

  return if found and found:IsDescendantOf(workspace) then found else nil
end

-- the one Highlight on a target, which every emit lighting it up shares, so a run of hits keeps one against the
-- engine's budget of Highlights shown at once: each emit writes it through writers, the newest shows and the last
-- to end puts it back
const function highlightOn(sdk: SDK.V1, ctx: SDK.Ctx, target: Instance): Highlight
  const container = sdk.container(ctx)
  local found: Highlight? = nil

  for _, child in container:GetChildren() do
    if child:IsA("Highlight") and child.Adornee == target then
      found = child

      break
    end
  end

  if not found then
    const made = Instance.new("Highlight")

    made.Name = "Highlight"
    made.Archivable = false
    made.FillTransparency = 1
    made.OutlineTransparency = 1
    made.Adornee = target
    made.Parent = container
    found = made
  end

  const shared = found :: Highlight

  shared:SetAttribute(USERS, (shared:GetAttribute(USERS) or 0) + 1)
  sdk.hold(ctx, function()
    const users = (shared:GetAttribute(USERS) or 1) - 1

    if users > 0 then
      shared:SetAttribute(USERS, users)
    else
      shared:Destroy()
    end
  end)

  return shared
end

function effect.emit(sdk: SDK.V1, ctx: SDK.Ctx, attrs: any)
  if sdk.context() == "server" then
    if not ctx.constant then
      sdk.warn(ctx, "Highlight shows on clients and in Studio only, so an emit on the server plays nothing")
    end

    return
  end

  -- every emit and loop of one instance keeps up one highlight: this emit plays it, or hands its part to the one
  -- playing
  const record = hold.enter(sdk, ctx, records, attrs)

  if not record then
    return
  end

  const ref = ctx.ref

  -- a Target picked once reads nil when it is destroyed or has left the workspace: never stand in the effect's own
  -- model for it
  if attrs.Target == nil and ref:GetAttribute("Target") ~= nil then
    error(
      "Highlight's Target is gone or outside the workspace: pick another, or clear it to use the model the effect is in"
    )
  end

  const target = targetOf(ref, attrs.Target)

  if not target then
    error("Highlight has nothing to light up: put it in a model or part in the workspace, or pick a Target")
  end

  const highlight = highlightOn(sdk, ctx, target)
  const fillColor = sdk.getWriter(ctx, highlight, "FillColor")
  const outlineColor = sdk.getWriter(ctx, highlight, "OutlineColor")
  const fillTransparency = sdk.getWriter(ctx, highlight, "FillTransparency")
  const outlineTransparency = sdk.getWriter(ctx, highlight, "OutlineTransparency")
  const depthMode = sdk.getWriter(ctx, highlight, "DepthMode")
  -- the seconds into this emit the rows' modifiers count from, moved on when a later emit's rows take over
  local origin = 0
  local latest: any = nil

  sdk.step(ctx, function(dt: number, elapsed: number)
    if record.fresh then
      attrs = record.fresh
      record.fresh = nil
      origin = elapsed
    end

    -- the target was destroyed: nothing is left to light up
    if target.Parent == nil then
      hold.drop(record)
    end

    const t = elapsed - origin
    local strength = hold.step(record, dt, attrs.FadeIn, if record.gone then 0 else attrs.FadeOut)
    const pulse = math.clamp(attrs.Pulse:at(t), 0, 1)

    if pulse > 0 then
      -- a cosine from the peak, so a pulsing highlight still opens at full strength
      strength *= 1 - pulse * (0.5 - 0.5 * math.cos(elapsed * attrs.PulseRate * 2 * math.pi))
    end

    fillColor:set(attrs.FillColor:at(t))
    outlineColor:set(attrs.OutlineColor:at(t))
    fillTransparency:set(1 - math.clamp(attrs.FillOpacity:at(t), 0, MAX_OPACITY) * strength)
    outlineTransparency:set(1 - math.clamp(attrs.OutlineOpacity:at(t), 0, MAX_OPACITY) * strength)
    depthMode:set(
      if attrs.Depth == "Through" then Enum.HighlightDepthMode.AlwaysOnTop else Enum.HighlightDepthMode.Occluded
    )
  end)

  while not hold.done(record) do
    sdk.wait(ctx, 1e-3)

    -- a loop holding the highlight follows edits made while it plays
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
