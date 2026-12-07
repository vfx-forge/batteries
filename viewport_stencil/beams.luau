const crack_mesh = require(script.Parent.crack_mesh)

const beams = {}

-- a separate beam stands once the crack under it is this open
const SHOW_AT = 0.5
-- a main crack's width at its root, in base units
const ROOT_WIDTH = 2.6
-- past this many beams they space out instead, since every one is written on each frame the crack or its fade moves
const MAX_BEAMS = 96
-- the most keypoints a sequence takes
const MAX_KEYPOINTS = 20
-- times a separate beam's fade is sampled at besides the look's own keypoints, so the fade stays a straight ramp
const FADE_TIMES = { 0, 0.25, 0.5, 0.75, 1 }

-- what every beam copies from the plate's template Beam, the widths as a scale of the width the effect works out
export type Look = {
  color: ColorSequence,
  transparency: NumberSequence,
  width0: number,
  width1: number,
  brightness: number,
  lightEmission: number,
  lightInfluence: number,
  segments: number,
  faceCamera: boolean,
  curveSize0: number,
  curveSize1: number,
  texture: Content,
  textureMode: Enum.TextureMode,
  textureLength: number,
  textureSpeed: number,
}

export type Frame = {
  growth: number,
  maxT: number,
  crackWidth: number,
  height: number,
  width: number,
  opacity: number,
  color: Color3,
  -- base units to studs (the crack's size and the stencil's scale)
  scale: number,
  -- the stencil's own scale, for the sizes given in studs
  stencilScale: number,
}

type Spot = { at: Vector2, t: number, width: number }

-- a new template Beam as the effect adds it to the plate: the look separate beams had before there was one. no
-- attachments, so it never draws
function beams.template(): Beam
  const beam = Instance.new("Beam")

  beam.Name = "Beams"
  beam.Enabled = false
  beam.Color = ColorSequence.new(Color3.new(1, 1, 1))
  beam.Transparency = NumberSequence.new(0)
  beam.LightEmission = 1
  beam.LightInfluence = 0
  beam.Segments = 1
  beam.FaceCamera = true
  beam.Width0 = 1
  beam.Width1 = 1

  return beam
end

function beams.look(template: Beam): Look
  return {
    color = template.Color,
    transparency = template.Transparency,
    width0 = template.Width0,
    width1 = template.Width1,
    brightness = template.Brightness,
    lightEmission = template.LightEmission,
    lightInfluence = template.LightInfluence,
    segments = template.Segments,
    faceCamera = template.FaceCamera,
    curveSize0 = template.CurveSize0,
    curveSize1 = template.CurveSize1,
    texture = template.TextureContent,
    textureMode = template.TextureMode,
    textureLength = template.TextureLength,
    textureSpeed = template.TextureSpeed,
  }
end

-- the look's colors tinted by the Color row
const function tinted(sequence: ColorSequence, tint: Color3): ColorSequence
  const keypoints = {}

  for _, key in sequence.Keypoints do
    const c = key.Value

    table.insert(keypoints, ColorSequenceKeypoint.new(key.Time, Color3.new(c.R * tint.R, c.G * tint.G, c.B * tint.B)))
  end

  return ColorSequence.new(keypoints)
end

-- a sequence's value at `t`, from 0 to 1
const function sample(sequence: NumberSequence, t: number): number
  const keys = sequence.Keypoints

  for i = 1, #keys - 1 do
    const a, b = keys[i], keys[i + 1]

    if t <= b.Time then
      const span = b.Time - a.Time

      return if span > 0 then a.Value + (b.Value - a.Value) * (t - a.Time) / span else b.Value
    end
  end

  return keys[#keys].Value
end

-- the look's transparency under `opacity`, faded out along the beam when `fades` (a separate beam, toward its top)
const function faded(sequence: NumberSequence, opacity: number, fades: boolean): NumberSequence
  const times = {}

  for _, key in sequence.Keypoints do
    table.insert(times, key.Time)
  end

  if fades and #times + #FADE_TIMES <= MAX_KEYPOINTS then
    for _, t in FADE_TIMES do
      if not table.find(times, t) then
        table.insert(times, t)
      end
    end

    table.sort(times)
  end

  const keypoints = {}

  for _, t in times do
    const shown = (1 - sample(sequence, t)) * opacity * (if fades then 1 - t else 1)

    table.insert(keypoints, NumberSequenceKeypoint.new(t, 1 - shown))
  end

  return NumberSequence.new(keypoints)
end

-- the main cracks as chains of spots every `spacing` (base units) along them, interpolated between their samples and
-- spaced further apart when they would number more than MAX_BEAMS; `ends` adds each crack's first and last sample,
-- so a chain runs the whole crack
const function chains(net: any, spacing: number, ends: boolean): { { Spot } }
  const out = {}
  local total = 0

  for _, path in net.paths do
    if path.kind ~= "main" then
      continue
    end

    for i = 1, #path.points - 1 do
      total += (path.points[i + 1] - path.points[i]).Magnitude
    end
  end

  spacing = math.max(spacing, total / MAX_BEAMS)

  for _, path in net.paths do
    const points = path.points

    if path.kind ~= "main" or #points < 2 then
      continue
    end

    const chain = {}
    local travelled = spacing / 2

    if ends then
      table.insert(chain, { at = points[1], t = path.t[1], width = path.widths[1] })
    end

    for i = 1, #points - 1 do
      const a, b = points[i], points[i + 1]
      const length = (b - a).Magnitude

      while travelled <= length do
        const f = travelled / length

        table.insert(chain, {
          at = a:Lerp(b, f),
          t = path.t[i] + (path.t[i + 1] - path.t[i]) * f,
          width = path.widths[i] + (path.widths[i + 1] - path.widths[i]) * f,
        })
        travelled += spacing
      end

      travelled -= length
    end

    if ends then
      const n = #points

      table.insert(chain, { at = points[n], t = path.t[n], width = path.widths[n] })
    end

    table.insert(out, chain)
  end

  return out
end

-- what a beam keeps of the look whatever the crack does
const function dress(beam: Beam, look: Look, connected: boolean)
  beam.Brightness = look.brightness
  beam.LightEmission = look.lightEmission
  beam.LightInfluence = look.lightInfluence
  beam.Segments = look.segments
  -- a chain stands upright along the crack, its width the attachments' up (measured 2026-12-07): facing the camera it
  -- lay flat over the crack seen from above
  beam.FaceCamera = if connected then false else look.faceCamera
  beam.CurveSize0 = look.curveSize0
  beam.CurveSize1 = look.curveSize1
  beam.TextureContent = look.texture
  beam.TextureMode = look.textureMode
  beam.TextureLength = look.textureLength
  beam.TextureSpeed = look.textureSpeed
end

-- the beams, parented to `holder`, whose CFrame is the stencil surface: one standing at each spot, or with
-- `connected` a chain along each main crack, each beam ending on the attachment the next one starts from
function beams.build(net: any, spacing: number, holder: BasePart, look: Look, connected: boolean)
  const self = { connected = connected, look = look, beams = {}, nodes = {} }

  const function newBeam(a0: Attachment, a1: Attachment): Beam
    const beam = Instance.new("Beam")

    beam.Attachment0 = a0
    beam.Attachment1 = a1
    beam.Enabled = false
    dress(beam, look, connected)
    beam.Parent = holder

    return beam
  end

  for _, chain in chains(net, spacing, connected) do
    if not connected then
      for _, spot in chain do
        const base, top = Instance.new("Attachment"), Instance.new("Attachment")

        base.Parent = holder
        top.Parent = holder
        table.insert(self.beams, { spot = spot, base = base, top = top, beam = newBeam(base, top) })
      end

      continue
    end

    if #chain < 2 then
      continue
    end

    const first = #self.nodes + 1

    for _, spot in chain do
      const attachment = Instance.new("Attachment")

      attachment.Parent = holder
      table.insert(self.nodes, { spot = spot, attachment = attachment, height = 0 })
    end

    for i = first, #self.nodes - 1 do
      const a, b = self.nodes[i], self.nodes[i + 1]

      table.insert(self.beams, { from = a, to = b, beam = newBeam(a.attachment, b.attachment) })
    end
  end

  return self
end

-- a new look from the template, put on every beam; the colors and fade follow on the next place
function beams.relook(self: any, look: Look)
  self.look = look

  for _, entry in self.beams do
    dress(entry.beam, look, self.connected)
  end
end

function beams.place(self: any, frame: Frame)
  const s, own = frame.scale, frame.stencilScale
  const look = self.look
  const color = tinted(look.color, frame.color)
  const transparency = faded(look.transparency, frame.opacity, not self.connected)
  const shows = frame.height > 0 and frame.opacity > 0

  if self.connected then
    -- each crack's curtain is as high as BeamHeight over a main crack's root and lower toward its tip, rising as the
    -- crack opens under it, so a chain grows out from the center with the crack
    const centered = (look.width0 + look.width1) / 4

    for _, node in self.nodes do
      const spot = node.spot
      const open = crack_mesh.reveal(spot.t, frame.growth, frame.maxT)
      const taper = math.min(spot.width / ROOT_WIDTH, 1) * frame.crackWidth

      node.height = frame.height * open * taper * own
      node.attachment.Position = Vector3.new(spot.at.X * s, node.height * centered, spot.at.Y * s)
    end

    for _, entry in self.beams do
      const beam = entry.beam
      const a, b = entry.from.height, entry.to.height

      beam.Enabled = shows and a + b > 1e-3

      if not beam.Enabled then
        continue
      end

      beam.Width0 = a * look.width0
      beam.Width1 = b * look.width1
      beam.Transparency = transparency
      beam.Color = color
    end

    return
  end

  for _, entry in self.beams do
    const spot = entry.spot
    const beam = entry.beam
    const open = crack_mesh.reveal(spot.t, frame.growth, frame.maxT)

    beam.Enabled = shows and open > SHOW_AT

    if not beam.Enabled then
      continue
    end

    -- as wide as BeamWidth over a main crack's root, narrower toward its tip
    const width = frame.width * spot.width / ROOT_WIDTH * frame.crackWidth * own

    entry.base.Position = Vector3.new(spot.at.X * s, 0, spot.at.Y * s)
    entry.top.Position = Vector3.new(spot.at.X * s, frame.height * open * own, spot.at.Y * s)
    beam.Width0 = width * look.width0
    beam.Width1 = width * look.width1
    beam.Transparency = transparency
    beam.Color = color
  end
end

return beams
