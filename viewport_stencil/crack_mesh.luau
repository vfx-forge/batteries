--!native
const AssetService = game:GetService("AssetService")

const crack_mesh = {}

const GROWTH_SOFTNESS = 0.08
-- near the center, a floor jump at least this long between neighboring rim points (base units) leaves a patch the
-- walls do not reach, within this far of the center
const CAP_JUMP = 0.3
const CAP_REACH = 6
-- how far the backing lies under the deepest floor, in base units, so the two never fight
const BACKING_GAP = 0.02
const BACKING_SIDES = 16
-- how far past a rim's fully open place its lid reaches while the rim is shut, in base units: the mask is traced on a
-- grid of 0.15, so its outline can lie a cell outside the rim. it draws in as the rim opens: kept fully open, it hid
-- the start of every thin crack running on from a slit's end, a gap of bare ground (measured 2026-12-07)
const LID_PAD = 0.2
-- the mask opens a thin crack at least 0.3 wide whatever its walls' width, so a lid reaches at least half that
const LID_MIN_HALF = 0.15

export type Frame = {
  growth: number,
  width: number,
  depth: number,
  color: Color3,
  hot: Color3,
  core: number,
}

-- the rims a wall hangs from: a loop's rim points, a strip's two sides; each with the centerline point under it,
-- its offset from that point at width 1, and its reveal time
type Rim = { id: number, c: Vector2, off: Vector2, t: number }
type Floor = { id: number, c: Vector2, t: number }
-- a point of the lids over the slits' shut parts: a rim's, or a cap corner's (`cap`, with `c` the center and `off` the
-- corner); `inner` follows the rim as it opens and `outer` stays where it is fully open
type Lid = { c: Vector2, off: Vector2, t: number, cap: boolean, inner: number, outer: number }

-- how open the crack is at a reveal time: 0 shut, 1 open; growth 1 opens every point fully
function crack_mesh.reveal(t: number, growth: number, maxT: number): number
  const soft = GROWTH_SOFTNESS * math.max(maxT, 1e-3)
  const front = growth * (maxT + soft)
  const x = math.clamp((front - t) / soft, 0, 1)

  return x * x * (3 - 2 * x)
end

-- an EditableMesh, or nil with the reason it could not be made
const function editableMesh(): (EditableMesh?, string?)
  const made, editable = pcall(AssetService.CreateEditableMesh, AssetService)

  if not made then
    return nil, `EditableMesh is not allowed here, enable Allow Mesh / Image APIs ({editable})`
  end

  -- nil once the device's budget for editables is spent
  if editable == nil then
    return nil, "the device has no memory left for another EditableMesh"
  end

  return editable, nil
end

-- the walls: v shaped, from every rim point down to the centerline under it, the wide slits' loops and the thin
-- cracks' strips alike, with an opaque bottom at the full depth under the wide ones
const function walls(em: EditableMesh, shapes: any, maxT: number, frame: Frame)
  -- the walls run from the crack's color at the rim to the hot color at the floor (times Core), so the slits look
  -- lit from inside; their light on the surface is the glow decal's, since nothing glows in a viewport frame
  const rimColor, floorColor = em:AddColor(frame.color, 1), em:AddColor(frame.color, 1)
  const self = {
    editable = em,
    maxT = maxT,
    rims = {} :: { Rim },
    floors = {} :: { Floor },
    skirts = {} :: { Rim },
    caps = {} :: { Floor },
    center = nil :: number?,
    backing = {} :: { number },
    lids = {} :: { Lid },
    lidQuads = {} :: { { number } },
    reach = crack_mesh.extent(shapes) + 1,
    rimColor = rimColor,
    floorColor = floorColor,
    last = nil :: Frame?,
    -- every vertex place writes and where, in one batch a mesh
    ids = {} :: { number },
    points = {} :: { Vector3 },
    lidIds = {} :: { number },
    lidPoints = {} :: { Vector3 },
  }

  const function rim(c: Vector2, off: Vector2, t: number): number
    const id = em:AddVertex(Vector3.zero)

    table.insert(self.rims, { id = id, c = c, off = off, t = t })

    return id
  end

  const function floor(c: Vector2, t: number): number
    const id = em:AddVertex(Vector3.zero)

    table.insert(self.floors, { id = id, c = c, t = t })

    return id
  end

  const function cap(c: Vector2, t: number): number
    const id = em:AddVertex(Vector3.zero)

    table.insert(self.caps, { id = id, c = c, t = t })

    return id
  end

  -- the mask's vertices are made with the mask, so a lid is noted here by its points' places in `lids`
  const function lid(c: Vector2, off: Vector2, t: number, isCap: boolean): number
    table.insert(self.lids, { c = c, off = off, t = t, cap = isCap, inner = 0, outer = 0 })

    return #self.lids
  end

  const function lidQuad(a: number, b: number)
    table.insert(self.lidQuads, { a, b })
  end

  -- a quad of wall between two rim vertices and the floor vertices under them; both triangles share one normal the
  -- engine works out, so the walls shade as facets
  const quads = {}

  const function wall(r1: number, r2: number, f1: number, f2: number)
    const normal = em:AddNormal()

    table.insert(quads, { r1, r2, f2, normal = normal })

    if f1 ~= f2 then
      table.insert(quads, { r1, f2, f1, normal = normal })
    end
  end

  -- the walls of two sides of a wide slit hang from the centerline points nearest each, which differ where slits
  -- meet, so their bottoms do not always meet, and through the gap the glow behind the window read as white wedges
  -- (measured 2026-10-07). each wall's bottom carries on flat at the floor across to under the rim opposite (a
  -- skirt: a rim, mirrored): it closes the gap and never reaches past the slit. where the main cracks meet, their
  -- centerlines stop short of the center, and a bottom fanned from the center closes that patch
  const bottoms = {}

  for _, loop in shapes.loops do
    const n = #loop.rim
    const rimIds, floorIds, skirtIds, lidIds = table.create(n), table.create(n), table.create(n), table.create(n)

    for k = 1, n do
      const off = loop.rim[k] - loop.c[k]

      rimIds[k] = rim(loop.c[k], off, loop.t[k])
      lidIds[k] = lid(loop.c[k], off, loop.t[k], false)
      floorIds[k] = floor(loop.c[k], loop.t[k])
      skirtIds[k] = em:AddVertex(Vector3.zero)
      table.insert(self.skirts, { id = skirtIds[k], c = loop.c[k], off = -off, t = loop.t[k] })
    end

    for k = 1, n do
      const k2 = k % n + 1
      const normal = em:AddNormal()
      const a, b = loop.c[k], loop.c[k2]

      wall(rimIds[k], rimIds[k2], floorIds[k], floorIds[k2])
      lidQuad(lidIds[k], lidIds[k2])
      table.insert(bottoms, { floorIds[k], floorIds[k2], skirtIds[k2], normal = normal })
      table.insert(bottoms, { floorIds[k], skirtIds[k2], skirtIds[k], normal = normal })

      if not loop.hole and (a - b).Magnitude > CAP_JUMP and a.Magnitude < CAP_REACH and b.Magnitude < CAP_REACH then
        self.center = self.center or em:AddVertex(Vector3.zero)
        table.insert(bottoms, { self.center, cap(a, loop.t[k]), cap(b, loop.t[k2]), normal = em:AddNormal() })
        lidQuad(lid(Vector2.zero, a, loop.t[k], true), lid(Vector2.zero, b, loop.t[k2], true))
      end
    end
  end

  for _, strip in shapes.strips do
    const n = #strip.c
    const left, right, floors = table.create(n), table.create(n), table.create(n)
    const leftLids, rightLids = table.create(n), table.create(n)

    for k = 1, n do
      const off = strip.nrm[k] * strip.w[k] / 2

      left[k] = rim(strip.c[k], off, strip.t[k])
      right[k] = rim(strip.c[k], -off, strip.t[k])
      floors[k] = floor(strip.c[k], strip.t[k])
      leftLids[k] = lid(strip.c[k], off, strip.t[k], false)
      rightLids[k] = lid(strip.c[k], -off, strip.t[k], false)
    end

    for k = 1, n - 1 do
      wall(left[k], left[k + 1], floors[k], floors[k + 1])
      wall(right[k], right[k + 1], floors[k], floors[k + 1])
      lidQuad(leftLids[k], leftLids[k + 1])
      lidQuad(rightLids[k], rightLids[k + 1])
    end

    -- the mask rounds a strip's free ends past its last points, so each has a lid of its own reaching on along it.
    -- an end joined to a slit or a strip takes none: its lid hid the start of whatever it runs on into
    if n >= 2 then
      for e, ends in { { 1, 2 }, { n, n - 1 } } do
        const k, inside = ends[1], ends[2]
        const along = strip.c[k] - strip.c[inside]

        if strip.free[e] and along.Magnitude > 1e-6 then
          const tip = lid(strip.c[k], along.Unit * strip.w[k] / 2, strip.t[k], false)

          lidQuad(leftLids[k], tip)
          lidQuad(tip, rightLids[k])
        end
      end
    end
  end

  -- laid out fully open to decide each face's winding: the visible side looks up and into its own slit
  crack_mesh.place(self, {
    growth = 1,
    width = 1,
    depth = math.max(frame.depth, 1),
    color = frame.color,
    hot = frame.hot,
    core = frame.core,
  })

  const isFloor = {}

  for _, f in self.floors do
    isFloor[f.id] = true
  end

  const corners = table.create(3)

  for _, tri in quads do
    local rimSum, floorSum, rims, floors = Vector3.zero, Vector3.zero, 0, 0

    for i = 1, 3 do
      const p = em:GetPosition(tri[i])

      corners[i] = p

      if isFloor[tri[i]] then
        floorSum += p
        floors += 1
      else
        rimSum += p
        rims += 1
      end
    end

    const toward = floorSum / floors - rimSum / rims
    const level = Vector3.new(toward.X, 0, toward.Z)
    const normal = (corners[2] - corners[1]):Cross(corners[3] - corners[1])
    const facing = normal.Y + (if level.Magnitude > 1e-9 then normal:Dot(level.Unit) else 0)

    if facing < 0 then
      tri[2], tri[3] = tri[3], tri[2]
    end

    const face = em:AddTriangle(tri[1], tri[2], tri[3])

    em:SetFaceColors(face, {
      if isFloor[tri[1]] then floorColor else rimColor,
      if isFloor[tri[2]] then floorColor else rimColor,
      if isFloor[tri[3]] then floorColor else rimColor,
    })
    em:SetFaceNormals(face, { tri.normal, tri.normal, tri.normal })
  end

  const floorColors = { floorColor, floorColor, floorColor }

  -- an opaque plane just under the deepest floor: where the fanned caps meet the skirts, and along every slit's
  -- bottom where the walls of its two sides meet, their edges do not share vertices, and the seams let the world
  -- behind the window show through as a dotted line (measured 2026-11-29, and 2026-12-07 past the center, where the
  -- disc used to stop). a disc fanned from the center, as wide as the crack has opened (see place)
  const backing = self.backing
  const up = em:AddNormal(Vector3.yAxis)

  for k = 1, BACKING_SIDES + 1 do
    backing[k] = em:AddVertex(Vector3.zero)
  end

  for k = 2, BACKING_SIDES + 1 do
    const nextK = if k == BACKING_SIDES + 1 then 2 else k + 1
    const face = em:AddTriangle(backing[1], backing[nextK], backing[k])

    em:SetFaceColors(face, floorColors)
    em:SetFaceNormals(face, { up, up, up })
  end

  for _, tri in bottoms do
    const a, b, c = em:GetPosition(tri[1]), em:GetPosition(tri[2]), em:GetPosition(tri[3])

    if (b - a):Cross(c - a).Y < 0 then
      tri[2], tri[3] = tri[3], tri[2]
    end

    const face = em:AddTriangle(tri[1], tri[2], tri[3])

    em:SetFaceColors(face, floorColors)
    em:SetFaceNormals(face, { tri.normal, tri.normal, tri.normal })
  end

  return self
end

-- where a lid point lies: `open` 0 is shut, and `outer` the edge that stays fully open
const function lidAt(l: Lid, open: number, width: number, narrow: number, outer: boolean): Vector3
  local p

  if l.cap then
    p = l.off * (if outer then 1 else open * narrow)
  elseif outer then
    const length = l.off.Magnitude
    const reach = math.max(length * math.max(width, 1), LID_MIN_HALF) + LID_PAD * (1 - open * math.min(width, 1))

    p = l.c + (if length > 1e-6 then l.off / length else Vector2.zero) * reach
  else
    p = l.c + l.off * (width * open)
  end

  return Vector3.new(p.X, 0, p.Y)
end

-- the mask: an invisible plane over the window, open over the slits, that hides whatever lies under the plates
-- (it needs the window's background transparent, as the stencil keeps it). a mesh of its own: invisible twins of the
-- walls, in the walls' mesh or in one of their own, let the walls show under the plates (measured 2026-10-07 and
-- 2026-11-29), while a separate plane hides everything under it. it faces up only, since the window's camera is
-- always above it
-- with lids from each rim's place to where it is fully open: the mask is traced fully open, and while the crack grows
-- the slits' shut parts showed the backing under them as flat slits of the crack's color
const function plane(em: EditableMesh, shapes: any, self: any): EditableMesh
  const mesh = shapes.mask
  const hidden = em:AddColor(Color3.new(1, 1, 1), 0)
  const colors = { hidden, hidden, hidden }
  const xs, ys, tris = mesh.xs, mesh.ys, mesh.tris
  const ids = table.create(#xs)

  for k, x in xs do
    ids[k] = em:AddVertex(Vector3.new(x, 0, ys[k]))
  end

  -- counterclockwise in x and y looks down once y is z, so each triangle is wound back
  for t = 1, #tris, 3 do
    em:SetFaceColors(em:AddTriangle(ids[tris[t]], ids[tris[t + 2]], ids[tris[t + 1]]), colors)
  end

  -- laid out shut to decide each lid's winding, up like the plane's
  for _, l in self.lids do
    l.inner = em:AddVertex(lidAt(l, 0, 1, 1, false))
    l.outer = em:AddVertex(lidAt(l, 0, 1, 1, true))
  end

  for _, quad in self.lidQuads do
    const a, b = self.lids[quad[1]], self.lids[quad[2]]

    for _, tri in { { a.inner, b.inner, b.outer }, { a.inner, b.outer, a.outer } } do
      const p1, p2, p3 = em:GetPosition(tri[1]), em:GetPosition(tri[2]), em:GetPosition(tri[3])

      if (p2 - p1):Cross(p3 - p1).Y < 0 then
        tri[2], tri[3] = tri[3], tri[2]
      end

      em:SetFaceColors(em:AddTriangle(tri[1], tri[2], tri[3]), colors)
    end
  end

  return em
end

-- the walls and the mask laid out for `frame`, or nil with the reason they could not be made, with any mesh made
-- before that destroyed
function crack_mesh.build(shapes: any, maxT: number, frame: Frame): (any?, string?)
  const wallMesh, wallReason = editableMesh()

  if not wallMesh then
    return nil, wallReason
  end

  const maskMesh, maskReason = editableMesh()

  if not maskMesh then
    wallMesh:Destroy()

    return nil, maskReason
  end

  -- a mesh past the engine's limits throws partway, and neither mesh is held by anything yet
  const laid, self = pcall(function()
    const made = walls(wallMesh, shapes, maxT, frame)

    made.mask = plane(maskMesh, shapes, made)
    crack_mesh.place(made, frame)
    crack_mesh.recolor(made, frame)

    return made
  end)

  if not laid then
    wallMesh:Destroy()
    maskMesh:Destroy()

    return nil, `could not lay out the crack's mesh ({self})`
  end

  return self, nil
end

-- the frame's colors on the walls, written only when they change
function crack_mesh.recolor(self: any, frame: Frame)
  const last = self.last

  if last and last.color == frame.color and last.hot == frame.hot and last.core == frame.core then
    return
  end

  const em = self.editable

  em:SetColor(self.rimColor, frame.color)
  em:SetColor(self.floorColor, frame.color:Lerp(frame.hot, frame.core))
  self.last = table.clone(frame)
end

-- writes `count` points of a batch, dropping what an earlier, longer batch left past them
const function flush(em: EditableMesh, ids: { number }, points: { Vector3 }, count: number)
  for i = #ids, count + 1, -1 do
    ids[i] = nil
    points[i] = nil
  end

  if count > 0 then
    em:BatchSetValues(ids, points)
  end
end

-- moves the rims, floors and bottoms for a frame, in one batch a mesh
function crack_mesh.place(self: any, frame: Frame)
  const em = self.editable
  const maxT = self.maxT
  const growth = frame.growth
  const reveal = crack_mesh.reveal
  const ids, points = self.ids, self.points
  local count = 0

  for _, r in self.rims do
    const p = r.c + r.off * (frame.width * reveal(r.t, growth, maxT))

    count += 1
    ids[count], points[count] = r.id, Vector3.new(p.X, 0, p.Y)
  end

  -- width narrows the depth too: walls only narrowed would stand as fins under every centerline
  const narrow = math.min(frame.width, 1)
  const depth = frame.depth * narrow

  for _, f in self.floors do
    count += 1
    ids[count], points[count] = f.id, Vector3.new(f.c.X, -depth * reveal(f.t, growth, maxT), f.c.Y)
  end

  for _, s in self.skirts do
    const open = reveal(s.t, growth, maxT)
    const p = s.c + s.off * (frame.width * open)

    count += 1
    ids[count], points[count] = s.id, Vector3.new(p.X, -depth * open, p.Y)
  end

  if self.center then
    count += 1
    ids[count], points[count] = self.center, Vector3.new(0, -depth * reveal(0, growth, maxT), 0)
  end

  const backing = self.backing

  if backing[1] then
    -- no further than the crack has begun to open: a point's reveal time is at least its distance from the center
    -- along the cracks, so nothing past it is open yet. reaching further, the backing showed as flat shards through
    -- the gaps the lids leave where shut slits meet, even at Growth 0
    const soft = GROWTH_SOFTNESS * math.max(maxT, 1e-3)
    const r = math.min(growth * (maxT + soft), self.reach)
    const y = -depth - BACKING_GAP

    count += 1
    ids[count], points[count] = backing[1], Vector3.new(0, y, 0)

    for k = 1, BACKING_SIDES do
      const angle = 2 * math.pi * k / BACKING_SIDES

      count += 1
      ids[count], points[count] = backing[k + 1], Vector3.new(r * math.cos(angle), y, r * math.sin(angle))
    end
  end

  for _, c in self.caps do
    const open = reveal(c.t, growth, maxT)
    const p = c.c * (open * narrow)

    count += 1
    ids[count], points[count] = c.id, Vector3.new(p.X, -depth * open, p.Y)
  end

  flush(em, ids, points, count)

  const mask = self.mask

  if mask then
    const lidIds, lidPoints = self.lidIds, self.lidPoints
    local lidCount = 0

    for _, l in self.lids do
      const open = reveal(l.t, growth, maxT)

      lidIds[lidCount + 1], lidPoints[lidCount + 1] = l.inner, lidAt(l, open, frame.width, narrow, false)
      lidIds[lidCount + 2], lidPoints[lidCount + 2] = l.outer, lidAt(l, open, frame.width, narrow, true)
      lidCount += 2
    end

    flush(mask, lidIds, lidPoints, lidCount)
  end
end

-- the rims' reach from the center fully open at width 1, for sizing the window
function crack_mesh.extent(shapes: any): number
  local extent = 0

  for _, loop in shapes.loops do
    for _, p in loop.rim do
      extent = math.max(extent, math.abs(p.X), math.abs(p.Y))
    end
  end

  for _, strip in shapes.strips do
    for k, c in strip.c do
      const reach = strip.w[k] / 2

      extent = math.max(extent, math.abs(c.X) + reach, math.abs(c.Y) + reach)
    end
  end

  return extent
end

return crack_mesh
