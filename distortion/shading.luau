--!native
const shapes = require(script.Parent.shapes)

const shading = {}

-- the least a normal faces the camera: one turned away cuts the refraction off sharply (measured 2026-10-05)
const FACING_MIN = 0.05
-- the longest the motion may bend a normal, in units of the normal; stronger tore the picture into shards
const MAX_PERTURB = 1.2
-- glints come from the normals, which alpha leaves as they are, so a normal is kept out of the cone around the half
-- vector between the view and the sun; a backlit lens glinted at its rim before (measured 2026-10-07) and 20 degrees
-- still left a spark
const SUN_AVOID = math.rad(25)
-- the share of the shape's size within which a ripple's or a swirl's way fades out toward its middle
const NEAR_SHARE = 0.08
-- c / sqrt(|d|^2 + c^2) >= FACING_MIN when c >= FACING_K * |d|
const FACING_K = FACING_MIN / math.sqrt(1 - FACING_MIN * FACING_MIN)

shading.FACING_MIN = FACING_MIN
shading.MAX_PERTURB = MAX_PERTURB
shading.SUN_AVOID = SUN_AVOID

export type Look = {
  strength: number,
  bend: number,
  bulge: number,
  edgeSoftness: number,
  centerFade: number,
  wobble: number,
  wobbleScale: number,
  wobbleSpeed: number,
  wobbleDisplace: number,
  ripple: number,
  rippleCount: number,
  rippleSpeed: number,
  swirl: number,
  debug: boolean?,
}

export type View = {
  cframe: CFrame,
  size: Vector3,
  camera: Vector3,
  t: number,
  axis: Vector3,
  sun: Vector3?,
}

export type Out = {
  normals: { Vector3 },
  alpha: { number },
  positions: { Vector3 }?,
  displaced: { Vector3 }?,
  maxAlpha: number,
  maxPerturb: number?,
}

const function smoothstep(a: number, b: number, x: number): number
  const t = (x - a) / (b - a)
  if t <= 0 then
    return 0
  elseif t >= 1 then
    return 1
  end

  return t * t * (3 - 2 * t)
end

-- object units to studs per axis: Size maps the shape's extent, and a flat axis scales by 1
const function scaleOf(shape, size: Vector3): Vector3
  const extent = shapes.extent(shape)
  return Vector3.new(
    if extent.X > 1e-6 then size.X / extent.X else 1,
    if extent.Y > 1e-6 then size.Y / extent.Y else 1,
    if extent.Z > 1e-6 then size.Z / extent.Z else 1
  )
end

-- `v` as a direction, shrinking to nothing as it nears zero length: a direction from a point to a middle has no way
-- to go at the middle, and a unit vector there picked a new way every frame
const function soft(v: Vector3, near: number): Vector3
  return v / math.max(v.Magnitude, near)
end

-- a unit vector across `h`, leaning toward `toward` when it can
const function across(h: Vector3, toward: Vector3): Vector3
  local w = toward - h * toward:Dot(h)
  if w.Magnitude > 1e-4 then
    return w.Unit
  end

  w = h:Cross(Vector3.xAxis)
  if w.Magnitude < 1e-4 then
    w = h:Cross(Vector3.zAxis)
  end

  return w.Unit
end

function shading.frame(shape, look: Look, view: View, out: Out): Out
  const noise, sin, acos, clamp = math.noise, math.sin, math.acos, math.clamp
  const positions, normals0, edges, rs = shape.positions, shape.normals, shape.edge, shape.r
  const twoSided = shape.twoSided
  const cframe = view.cframe
  const rotation = cframe.Rotation
  const center = cframe.Position
  const camera = view.camera
  const scale = scaleOf(shape, view.size)
  const axis = view.axis
  const axisObject = rotation:VectorToObjectSpace(axis)
  const sun = view.sun
  const cosA, sinA = math.cos(SUN_AVOID), math.sin(SUN_AVOID)
  -- how near the middle a direction starts fading out, in studs
  const near = math.max(view.size.Magnitude * NEAR_SHARE, 1e-3)

  const strength = look.strength
  const bend = 1 - look.bend
  const bulge = look.bulge
  const edgeSoftness = math.max(look.edgeSoftness, 1e-3)
  const centerFade = math.max(look.centerFade, 1e-3)
  const wobble, wobbleScale = look.wobble, look.wobbleScale
  const wobblePhase = view.t * look.wobbleSpeed
  const ripple, rippleCount = look.ripple, look.rippleCount
  const ripplePhase = view.t * look.rippleSpeed
  const swirl = look.swirl
  const displace = if wobble > 0 then look.wobbleDisplace * wobble else 0
  const inverted = shape.inverted

  const outNormals, outAlpha = out.normals, out.alpha
  local outPositions = nil
  if displace > 0 then
    outPositions = out.displaced or {}
    out.displaced = outPositions
    out.positions = outPositions
  else
    -- the mesh keeps the last outline written to it, so the frame displacement turns off sends the shape's own
    -- points once
    out.positions = if out.displaced then positions else nil
    out.displaced = nil
  end

  local maxAlpha, maxPerturb = 0, 0

  for i, p0 in positions do
    const nObject = normals0[i]
    local p = p0
    if outPositions then
      const q = p0 * wobbleScale
      p = p0 + nObject * (noise(q.X + wobblePhase, q.Y, q.Z) * displace)
      outPositions[i] = p
    end

    const world = cframe:PointToWorldSpace(p * scale)
    const toCamera = camera - world
    const distance = toCamera.Magnitude
    const V = if distance > 1e-6 then toCamera / distance else axis
    local n0 = rotation:VectorToWorldSpace(nObject / scale).Unit
    if twoSided and n0:Dot(V) < 0 then
      n0 = -n0
    end

    const f = n0:Dot(V)

    -- the motion's bend, across the original normal
    local pert = Vector3.zero
    const offset = world - center
    if wobble > 0 then
      const q = p0 * wobbleScale
      pert += Vector3.new(
        noise(q.X + wobblePhase, q.Y, q.Z),
        noise(q.X, q.Y + wobblePhase, q.Z + 17.3),
        noise(q.X + 31.7, q.Y, q.Z + wobblePhase)
      ) * wobble
    end

    if ripple > 0 then
      local r
      if rs then
        r = rs[i]
      else
        -- the pole the camera sees is 0: the near one, or the far one from inside out
        const d = p0.Unit:Dot(axisObject)
        r = acos(clamp(if inverted then -d else d, -1, 1)) / math.pi
      end

      -- across the rings: the offset along the surface, which a flat shape has, plus the way off the pole along
      -- it, which a sphere has; on a sphere the offset alone is the normal and left noise that the camera shuffled
      const outward = offset - n0 * offset:Dot(n0) - (axis - n0 * axis:Dot(n0)) * offset.Magnitude
      pert += soft(outward, near) * (sin(2 * math.pi * (r * rippleCount - ripplePhase)) * ripple)
    end

    if swirl ~= 0 then
      pert += axis:Cross(soft(offset - axis * offset:Dot(axis), near)) * swirl
    end

    pert -= n0 * pert:Dot(n0)
    local size = pert.Magnitude
    if size > MAX_PERTURB then
      pert *= MAX_PERTURB / size
      size = MAX_PERTURB
    end

    if size > maxPerturb then
      maxPerturb = size
    end

    -- bend and glint: the shape's slant and the motion, both across the view. the bend itself fades out toward
    -- every border with the alpha: glass at alpha ~0 still shifts the background, and a full bend there drew a
    -- thin ring along a bubble's outline (measured 2026-10-07)
    local d = (n0 - V * f) * bulge + (pert - V * pert:Dot(V))
    const dLength = d.Magnitude
    const fade = edges[i] * smoothstep(0, edgeSoftness, f)
    d *= fade
    local N = (d + V * (bend * math.max(f, 0) + FACING_K * dLength * fade + 1e-4)).Unit
    if sun then
      const H = (V + sun).Unit
      const nh = clamp(N:Dot(H), -1, 1)
      const theta = acos(nh)

      if theta < SUN_AVOID then
        -- onto the cone's edge, each the way it already leans, so a normal at the edge stays put and the shading is
        -- unbroken there. no push out of a cone can be smooth everywhere: with a fixed lean added inside it, the
        -- lean and a normal's own way cancelled along a line that drew as a hard edge, and so did the cone's edge
        -- itself, as a patch with no bend when the sun sat behind the camera (seen 2026-12-02). leaning on its own
        -- way alone leaves only the half vector itself unsettled, a point a normal hardly ever lands on
        N = H * cosA + across(H, N - H * nh) * sinA
      end

      const facing = N:Dot(V)

      if facing < FACING_MIN then
        -- turned toward the view only as far as it must, so the turn is 0 where the limit starts
        N = V * FACING_MIN + across(V, N) * math.sqrt(1 - FACING_MIN * FACING_MIN)
      end
    end

    const alpha = strength * fade * smoothstep(0, centerFade, dLength)
    if alpha > maxAlpha then
      maxAlpha = alpha
    end

    outAlpha[i] = alpha
    const written = rotation:VectorToObjectSpace(N) * scale
    outNormals[i] = if written.Magnitude > 1e-9 then written.Unit else nObject
  end

  out.maxAlpha = maxAlpha
  if look.debug then
    out.maxPerturb = maxPerturb
  end

  return out
end

return shading
