--!native
const shapes = require(script.Parent.shapes)

const trail = {}

const TAU = 2 * math.pi
-- the length of the round cap closing each end, in widths
const CAP = 0.5

-- how far a capped end has opened at `x` caps' lengths in: a quarter circle, so the tube closes in a round end
const function dome(x: number): number
  const t = 1 - math.clamp(x, 0, 1)

  return math.sqrt(1 - t * t)
end

const function smoothstep(a: number, b: number, x: number): number
  const t = math.clamp((x - a) / (b - a), 0, 1)
  return t * t * (3 - 2 * t)
end

-- a ribbon along the target's recent path that faces the camera, with normals laid across it as a tube's visible
-- half has them, so it bends what is behind it as a tube would: sections spaced evenly along the path, both ends
-- rounded and faded out. a real tube running away from the camera covered itself on screen, and its glass drew the
-- overlap as a hole and a second band inside it (seen 2026-12-02); the ribbon is one layer wherever the path does
-- not cross itself on screen. positions are local to the path's middle in units of the trail's width, so a part as
-- wide as the trail draws them in studs
function trail.new(detail: string, inverted: boolean)
  const along, around = shapes.grid(detail, "tube")
  -- an odd count puts a column down the middle, where the bend is calmest
  const across = around + 1 - around % 2
  const shape = {
    positions = {},
    normals = {},
    edge = {},
    r = {},
    tris = {},
    twoSided = false,
    inverted = inverted or nil,
    -- the mesh is made from a unit tube, whose own size is one width on every axis, so Size = width draws it 1:1;
    -- a flat ribbon would have no depth for the part to measure
    extent = Vector3.one,
  }

  for k = 0, along do
    const x = -0.5 + k / along

    for j = 0, across - 1 do
      const phi = TAU * j / (across - 1)
      const dir = Vector3.new(0, math.cos(phi), -math.sin(phi))

      table.insert(shape.positions, Vector3.new(x, 0, 0) + dir * 0.5)
      table.insert(shape.normals, dir)
      table.insert(shape.edge, 0)
      table.insert(shape.r, k / along)
    end
  end

  -- section k runs from the head (0) to the tail, and column j from one side to the other along tangent x view, so
  -- a, c, b faces the camera whichever way the path runs
  for k = 0, along - 1 do
    for j = 0, across - 2 do
      const a, b = k * across + j + 1, k * across + j + 2
      const c, d = (k + 1) * across + j + 2, (k + 1) * across + j + 1

      table.insert(shape.tris, { a, c, b })
      table.insert(shape.tris, { a, d, c })
    end
  end

  return {
    shape = shape,
    along = along,
    across = across,
    inverted = inverted,
    samples = {},
    cframe = CFrame.identity,
    axis = Vector3.xAxis,
    side = Vector3.yAxis,
  }
end

-- forgets what fell out of the window starting at `from`, keeping one sample before it to cut at
const function forget(samples, from: number)
  local drop = 0

  while drop + 2 < #samples and samples[drop + 2].t < from do
    drop += 1
  end

  if drop > 0 then
    table.move(samples, drop + 1, #samples, 1)

    for i = #samples - drop + 1, #samples do
      samples[i] = nil
    end
  end
end

-- records where the target is now, `length` seconds of path kept; samples come in time order. trimmed here as well
-- as in update, which a hidden trail skips, or its samples grew every frame
function trail.push(self, position: Vector3, now: number, length: number)
  const samples = self.samples
  const last = samples[#samples]
  if last and now - last.t < 1e-4 then
    last.p = position
    return
  end

  table.insert(samples, { p = position, t = now })
  forget(samples, now - length)
end

-- the path inside the time window, head first, cut where the window ends
const function window(samples, from: number): { Vector3 }
  const path = {}
  for i = #samples, 1, -1 do
    const s = samples[i]
    if s.t >= from then
      table.insert(path, s.p)
    else
      const newer = samples[i + 1]
      if newer and newer.t > s.t then
        const a = (from - s.t) / (newer.t - s.t)
        table.insert(path, s.p:Lerp(newer.p, a))
      end

      break
    end
  end

  return path
end

-- the point `distance` along a polyline
const function pointAlong(path: { Vector3 }, lengths: { number }, distance: number): Vector3
  for i = 1, #path - 1 do
    const l = lengths[i]
    if distance <= l or i == #path - 1 then
      return path[i]:Lerp(path[i + 1], if l > 1e-9 then math.clamp(distance / l, 0, 1) else 0)
    end

    distance -= l
  end

  return path[1]
end

-- rewrites the ribbon for `now`, facing `settings.camera`; answers its Shape (the same table every time)
function trail.update(
  self,
  now: number,
  settings: { length: number, width: number, taper: number, camera: Vector3 }
): shapes.Shape
  const shape = self.shape
  const positions, normals, edges = shape.positions, shape.normals, shape.edge
  const samples = self.samples
  const from = now - settings.length
  forget(samples, from)

  const path = window(samples, from)
  local lengths, total = {}, 0
  for i = 1, #path - 1 do
    lengths[i] = (path[i + 1] - path[i]).Magnitude
    total += lengths[i]
  end

  const width = math.max(settings.width, 1e-3)
  const count, across = self.along, self.across

  if #path < 2 or total < 1e-3 then
    -- nothing travelled: the tube folds into its head, unseen
    const head = if #path > 0 then path[1] else self.cframe.Position
    self.cframe = CFrame.new(head)
    for i in positions do
      positions[i] = Vector3.zero
      edges[i] = 0
    end

    return shape
  end

  -- section centers evenly along the path, head first
  const centers = table.create(count + 1)
  local lo, hi = path[1], path[1]
  for k = 0, count do
    const c = pointAlong(path, lengths, total * k / count)
    centers[k + 1] = c
    lo, hi = lo:Min(c), hi:Max(c)
  end

  const middle = (lo + hi) / 2
  self.cframe = CFrame.new(middle)

  -- a short trail fades in as it grows to a width's length
  const grown = smoothstep(0, width, total)
  -- both ends close in a round cap half a width long. an inverted tube draws only its far wall from inside, and at
  -- an open end part of the outline has only the near wall behind it, which is culled: a crescent with no bend,
  -- longest when the trail runs away from the camera. a closed tube always has a far wall behind its outline
  const span = total / width
  const sign = if self.inverted then -1 else 1

  for k = 0, count do
    const c = centers[k + 1]
    const before = centers[math.max(k, 1)]
    const after = centers[math.min(k + 2, count + 1)]
    -- toward the head: the way the target moves
    local tangent = before - after
    tangent = if tangent.Magnitude > 1e-6 then tangent.Unit else self.axis
    if k == 0 then
      self.axis = tangent
    end

    const toCamera = settings.camera - c
    const view = if toCamera.Magnitude > 1e-6 then toCamera.Unit else Vector3.yAxis
    -- across the path as the camera sees it; a section seen end on keeps the way the last one had
    local side = tangent:Cross(view)
    side = if side.Magnitude > 1e-4 then side.Unit else (self.side or Vector3.yAxis)
    self.side = side

    const u = k / count
    const radius = 0.5 * (1 - settings.taper * u) * dome(u * span / CAP) * dome((1 - u) * span / CAP)
    const edge = grown * smoothstep(0, 0.15, u) * (1 - smoothstep(0.7, 1, u))
    const offset = (c - middle) / width
    for j = 0, across - 1 do
      -- the column's place across, and the normal a tube has there: facing the camera in the middle, turned out
      -- to the side at the rims, and in instead for an inverted trail
      const t = -1 + 2 * j / (across - 1)
      const phi = math.asin(t)
      const i = k * across + j + 1
      positions[i] = offset + side * (radius * t)
      normals[i] = view * math.cos(phi) + side * (math.sin(phi) * sign)
      edges[i] = edge
    end
  end

  return shape
end

return trail
