--!native
const mask = require(script.Parent.mask)

const contour = {}

-- grid step in base units: the geometry is the same at any Radius, the mesh is scaled afterwards
const CELL = 0.15
-- cracks at least this wide are traced; thinner ones become strips
const MESH_MIN_WIDTH = 0.3
const MAX_VERTICES = 4000
const TOLERANCE = 0.03
const STRIP_STEP = 1
-- a strip starts this far outside the wide slits, so its invisible back faces never cut into a wide wall
const STRIP_CLEARANCE = 0.5 * CELL
-- holes smaller than this are slivers between main cracks converging on the hub, not plates: left out
const MIN_HOLE_AREA = 0.5

-- the rim around a wide slit (or around a plate the slits enclose, a hole) with, for every rim point, the
-- centerline point it hangs over, the width there and the time the crack reaches it
export type Loop = { rim: { Vector2 }, c: { Vector2 }, w: { number }, t: { number }, hole: boolean }
-- a thin crack along its centerline
export type Strip = { c: { Vector2 }, w: { number }, t: { number }, nrm: { Vector2 } }
export type Shapes = { loops: { Loop }, strips: { Strip }, mask: mask.Mesh, vertexCount: number }

type Piece = { a: Vector2, b: Vector2, wa: number, wb: number, ta: number, tb: number }
type Grid = mask.Grid & { owner: { number } }

-- the stretch of each capsule at least MESH_MIN_WIDTH wide
const function widePieces(net: any): { Piece }
  const out = {}

  for _, c in net.capsules do
    const wa, wb = c.wa, c.wb

    if wa < MESH_MIN_WIDTH and wb < MESH_MIN_WIDTH then
      continue
    end

    local f0, f1 = 0, 1

    if wa < MESH_MIN_WIDTH then
      f0 = (MESH_MIN_WIDTH - wa) / (wb - wa)
    elseif wb < MESH_MIN_WIDTH then
      f1 = (MESH_MIN_WIDTH - wa) / (wb - wa)
    end

    table.insert(out, {
      a = c.a:Lerp(c.b, f0),
      b = c.a:Lerp(c.b, f1),
      wa = wa + (wb - wa) * f0,
      wb = wa + (wb - wa) * f1,
      ta = c.ta + (c.tb - c.ta) * f0,
      tb = c.ta + (c.tb - c.ta) * f1,
    })
  end

  return out
end

-- every capsule, thin ones widened to MESH_MIN_WIDTH: what the mask leaves open
const function maskPieces(net: any): { Piece }
  const out = {}

  for _, c in net.capsules do
    table.insert(out, {
      a = c.a,
      b = c.b,
      wa = math.max(c.wa, MESH_MIN_WIDTH),
      wb = math.max(c.wb, MESH_MIN_WIDTH),
      ta = c.ta,
      tb = c.tb,
    })
  end

  return out
end

-- the point of a piece nearest p, with the width and time there, and p's signed distance to its edge
const function project(piece: Piece, p: Vector2): (Vector2, number, number, number)
  const ab = piece.b - piece.a
  const f = math.clamp((p - piece.a):Dot(ab) / math.max(ab:Dot(ab), 1e-12), 0, 1)
  const c = piece.a + ab * f
  const w = piece.wa + (piece.wb - piece.wa) * f

  return c, w, piece.ta + (piece.tb - piece.ta) * f, (p - c).Magnitude - w / 2
end

const function stamp(pieces: { Piece }, extent: number): Grid
  const origin = -(extent + 2)
  const n = math.ceil(2 * (extent + 2) / CELL)
  const nodes = (n + 1) * (n + 1)
  const far = 4 * CELL
  const sd, owner = table.create(nodes, far), table.create(nodes, 0)
  const sqrt, floor = math.sqrt, math.floor

  for index, piece in pieces do
    const ax, ay = piece.a.X, piece.a.Y
    const abx, aby = piece.b.X - ax, piece.b.Y - ay
    const ll = abx * abx + aby * aby
    const inv = if ll > 1e-12 then 1 / ll else 0
    const reach = math.max(piece.wa, piece.wb) / 2 + 2 * CELL
    const i0 = math.max(0, floor((math.min(ax, piece.b.X) - reach - origin) / CELL))
    const i1 = math.min(n, floor((math.max(ax, piece.b.X) + reach - origin) / CELL) + 1)
    const j0 = math.max(0, floor((math.min(ay, piece.b.Y) - reach - origin) / CELL))
    const j1 = math.min(n, floor((math.max(ay, piece.b.Y) + reach - origin) / CELL) + 1)

    for j = j0, j1 do
      const dy = origin + j * CELL - ay

      for i = i0, i1 do
        const dx = origin + i * CELL - ax
        const f = math.clamp((dx * abx + dy * aby) * inv, 0, 1)
        const qx, qy = dx - abx * f, dy - aby * f
        const d = sqrt(qx * qx + qy * qy) - (piece.wa + (piece.wb - piece.wa) * f) / 2
        const k = j * (n + 1) + i + 1

        if d < sd[k] then
          sd[k] = d
          owner[k] = index
        end
      end
    end
  end

  return { n = n, origin = origin, cell = CELL, sd = sd, owner = owner }
end

const function points(loop: { number }): { Vector2 }
  const out = table.create(#loop // 2)

  for k = 1, #loop, 2 do
    table.insert(out, Vector2.new(loop[k], loop[k + 1]))
  end

  return out
end

-- each rim point takes its centerline point, width and time from the nearest of the pieces owning the grid nodes
-- around it
const function dress(grid: Grid, pieces: { Piece }, rim: { Vector2 }, hole: boolean): Loop
  const loop: Loop = { rim = rim, c = {}, w = {}, t = {}, hole = hole }
  const row = grid.n + 1

  for i, p in rim do
    const x, y = (p.X - grid.origin) / CELL, (p.Y - grid.origin) / CELL
    const gi, gj = math.clamp(math.floor(x + 0.5), 0, grid.n), math.clamp(math.floor(y + 0.5), 0, grid.n)
    local best, bestErr, bc, bw, bt = nil, math.huge, p, 0, 0

    for dj = -1, 1 do
      for di = -1, 1 do
        const ci, cj = gi + di, gj + dj

        if ci < 0 or cj < 0 or ci > grid.n or cj > grid.n then
          continue
        end

        const owner = grid.owner[cj * row + ci + 1]

        if owner > 0 and owner ~= best then
          const c, w, t, d = project(pieces[owner], p)

          if math.abs(d) < bestErr then
            best, bestErr, bc, bw, bt = owner, math.abs(d), c, w, t
          end
        end
      end
    end

    loop.c[i], loop.w[i], loop.t[i] = bc, bw, bt
  end

  return loop
end

-- thin stretches of each path, every `step` along it, from where they leave the wide slits and the strips before them
const function strips(net: any, grid: Grid, step: number): { Strip }
  const out: { Strip } = {}

  const function insideStrip(p: Vector2): boolean
    for _, s in out do
      for i, c in s.c do
        if (p - c).Magnitude < s.w[i] / 2 + STRIP_CLEARANCE then
          return true
        end
      end
    end

    return false
  end

  for _, path in net.paths do
    local i = 1
    const count = #path.points

    while i <= count do
      if path.widths[i] >= MESH_MIN_WIDTH then
        i += 1
        continue
      end

      -- one run of thin samples
      local j = i

      while j < count and path.widths[j + 1] < MESH_MIN_WIDTH do
        j += 1
      end

      local s = i

      while s <= j do
        const p = path.points[s]

        if mask.sample(grid, p.X, p.Y) > STRIP_CLEARANCE and not insideStrip(p) then
          break
        end

        s += 1
      end

      const strip: Strip = { c = {}, w = {}, t = {}, nrm = {} }
      local travelled = math.huge

      for k = s, j do
        if k > s then
          travelled += (path.points[k] - path.points[k - 1]).Magnitude
        end

        if travelled >= step or k == j then
          table.insert(strip.c, path.points[k])
          table.insert(strip.w, path.widths[k])
          table.insert(strip.t, path.t[k])
          travelled = 0
        end
      end

      if #strip.c >= 2 then
        for k in strip.c do
          const d = strip.c[math.min(k + 1, #strip.c)] - strip.c[math.max(k - 1, 1)]

          strip.nrm[k] = if d.Magnitude > 1e-9 then Vector2.new(-d.Y, d.X).Unit else Vector2.new(0, 1)
        end

        table.insert(out, strip)
      end

      i = j + 1
    end
  end

  return out
end

-- the walls' outline and the mask over a window reaching `half` base units from the center
function contour.build(net: any, half: number): Shapes
  const pieces = widePieces(net)
  const grid = stamp(pieces, net.extent)
  const raw = {}

  for _, loop in mask.trace(grid) do
    const oriented = mask.orient(grid, loop)
    const area = mask.area(oriented)

    if area > -MIN_HOLE_AREA and area < 0 then
      continue
    end

    table.insert(raw, { loop = oriented, hole = area < 0 })
  end

  -- the slivers the walls leave out stay open in the mask too, or they would stand in the slit as specks of surface
  const plane = mask.build(stamp(maskPieces(net), net.extent), half, MIN_HOLE_AREA)

  -- over the vertex budget, coarser rims first, then sparser strips
  local tolerance, step = TOLERANCE, STRIP_STEP

  while true do
    const loops, thin = {}, strips(net, grid, step)
    local count = 0

    for _, r in raw do
      const rim = points(mask.simplify(r.loop, tolerance))

      if #rim >= 3 then
        table.insert(loops, dress(grid, pieces, rim, r.hole))
        count += 2 * #rim
      end
    end

    for _, s in thin do
      count += 3 * #s.c
    end

    if count <= MAX_VERTICES or tolerance > 4 then
      return { loops = loops, strips = thin, mask = plane, vertexCount = count }
    end

    if tolerance < 0.25 or step >= 2 then
      tolerance *= 2
    else
      step = 2
    end
  end
end

return contour
