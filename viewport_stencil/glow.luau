--!native
const AssetService = game:GetService("AssetService")

const glow = {}

-- the decal floats this far above the surface so it never fights it, under the stencil window: over a slit the
-- window shows the walls, so the glow only shows around the slits. a stencil's layer adds to it, so two glows that
-- overlap do not fight each other either
const LIFT = 0.02

export type Frame = {
  growth: number,
  maxT: number,
  color: Color3,
  hot: Color3,
  core: number,
  intensity: number,
  darkness: number,
  opacity: number,
  scale: number,
  -- studs above the glow's own lift, the stencil's layer
  lift: number,
}

-- an EditableImage, or nil with the reason it could not be made
const function image(side: number): (EditableImage?, string?)
  const made, editable = pcall(AssetService.CreateEditableImage, AssetService, { Size = Vector2.new(side, side) })

  if not made then
    return nil, `EditableImage is not allowed here, enable Allow Mesh / Image APIs ({editable})`
  end

  -- nil once the device's budget for editables is spent
  if editable == nil then
    return nil, "the device has no memory left for another EditableImage"
  end

  return editable, nil
end

-- the crack's glow on the surface around the window, a decal whose color and emissive mask are read off the field,
-- and an optional shade decal darkening the plates along the crack edges; unparented. nil with the reason when an
-- image cannot be made, with the images made before it destroyed
function glow.build(field: any, opts: { glow: boolean, shade: boolean }): (any?, string?)
  const side = field.side
  const count = side * side
  const images = {}

  for _, name in { "shade", "color", "mask" } do
    if (name == "shade" and not opts.shade) or (name ~= "shade" and not opts.glow) then
      continue
    end

    const editable, reason = image(side)

    if not editable then
      for _, made in images do
        made:Destroy()
      end

      return nil, reason
    end

    images[name] = editable
  end

  const self = {
    field = field,
    images = {},
    decal = nil :: Decal?,
    shadeDecal = nil :: Decal?,
    colorBuf = buffer.create(count * 4),
    maskBuf = buffer.create(count * 4),
    shadeBuf = buffer.create(count * 4),
    last = nil :: Frame?,
  }

  for _, made in images do
    table.insert(self.images, made)
  end

  const part = Instance.new("Part")
  part.Name = "CrackGlow"
  part.Anchored = true
  part.CanCollide = false
  part.CanQuery = false
  part.CanTouch = false
  part.CastShadow = false
  part.Archivable = false
  part.Locked = true
  part.Transparency = 1
  part.Size = Vector3.new(2 * field.half, 0.05, 2 * field.half)
  self.part = part

  if opts.shade then
    const shade = images.shade
    self.shadeImage = shade
    const decal = Instance.new("Decal")
    decal.Face = Enum.NormalId.Top
    decal.ZIndex = 0
    decal.ColorMapContent = Content.fromObject(shade)
    decal.Parent = part
    self.shadeDecal = decal
  end

  if opts.glow then
    const color, mask = images.color, images.mask
    self.colorImage, self.maskImage = color, mask
    const decal = Instance.new("Decal")
    decal.Face = Enum.NormalId.Top
    decal.ZIndex = 1
    decal.ColorMapContent = Content.fromObject(color)
    decal.EmissiveMaskContent = Content.fromObject(mask)
    decal.Parent = part
    self.decal = decal
  end

  return self
end

-- recolors, reopens and moves the glow for a frame; each buffer is rewritten only when what it shows changed
function glow.place(self: any, frame: Frame, surface: CFrame)
  const field = self.field
  const side = field.side
  const count = side * side
  const last = self.last
  -- opacity and darkness are the decals' own transparency, so a fade repaints nothing; only growth reopens pixels
  const reshape = not last or last.growth ~= frame.growth
  const recolor = not last or last.color ~= frame.color or last.hot ~= frame.hot or last.core ~= frame.core

  const size = 2 * field.half * frame.scale
  self.part.Size = Vector3.new(size, 0.05, size)
  -- a top-face decal lays its image's columns along -x and its rows along -z (measured 2026-10-07), the field's
  -- run along +x and +z: turned half round, the glow lies over the walls
  self.part.CFrame = surface * CFrame.new(0, LIFT + frame.lift, 0) * CFrame.Angles(0, math.pi, 0)
  if self.decal then
    self.decal.Transparency = 1 - frame.opacity
    self.decal.EmissiveStrength = frame.intensity * frame.opacity
    self.decal.EmissiveTint = frame.color
  end

  if self.shadeDecal then
    self.shadeDecal.Transparency = 1 - frame.darkness * frame.opacity
  end

  const readf32, writeu8 = buffer.readf32, buffer.writeu8
  -- crack_mesh.reveal inlined, so the glow opens exactly with the walls
  const soft = 0.08 * math.max(frame.maxT, 1e-3)
  const front = frame.growth * (frame.maxT + soft)
  const tBuf = field.t

  if self.decal and recolor then
    const base, hot = frame.color, frame.hot
    const core = frame.core
    const colorBuf = self.colorBuf
    for i = 0, count - 1 do
      const o = i * 4
      const k = core * readf32(field.core, o)
      writeu8(colorBuf, o, math.floor((base.R + (hot.R - base.R) * k) * 255))
      writeu8(colorBuf, o + 1, math.floor((base.G + (hot.G - base.G) * k) * 255))
      writeu8(colorBuf, o + 2, math.floor((base.B + (hot.B - base.B) * k) * 255))
    end
  end

  if self.decal and reshape then
    const colorBuf, maskBuf = self.colorBuf, self.maskBuf
    const baseAlpha, baseMask = field.alpha, field.mask
    for i = 0, count - 1 do
      const o = i * 4
      const a = readf32(baseAlpha, o)
      local alpha, mask = 0, 0
      if a > 0 then
        const x = math.clamp((front - readf32(tBuf, o)) / soft, 0, 1)
        const open = x * x * (3 - 2 * x)
        alpha = math.floor(a * open * 255)
        mask = math.floor(readf32(baseMask, o) * open * 255)
      end

      writeu8(colorBuf, o + 3, alpha)
      writeu8(maskBuf, o, mask)
      writeu8(maskBuf, o + 1, mask)
      writeu8(maskBuf, o + 2, mask)
      writeu8(maskBuf, o + 3, 255)
    end

    self.maskImage:WritePixelsBuffer(Vector2.zero, Vector2.new(side, side), maskBuf)
  end

  if self.decal and (reshape or recolor) then
    self.colorImage:WritePixelsBuffer(Vector2.zero, Vector2.new(side, side), self.colorBuf)
  end

  if self.shadeDecal and reshape then
    const shadeBuf, baseShade = self.shadeBuf, field.shade
    for i = 0, count - 1 do
      const o = i * 4
      const s = readf32(baseShade, o)
      local alpha = 0
      if s > 0 then
        const x = math.clamp((front - readf32(tBuf, o)) / soft, 0, 1)
        alpha = math.floor(s * x * x * (3 - 2 * x) * 255)
      end

      -- the rgb stays black
      writeu8(shadeBuf, o + 3, alpha)
    end

    self.shadeImage:WritePixelsBuffer(Vector2.zero, Vector2.new(side, side), shadeBuf)
  end

  self.last = table.clone(frame)
end

return glow
