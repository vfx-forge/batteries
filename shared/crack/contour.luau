--!native
const mask = require(script.Parent.mask)

const contour = {}

-- grid step in base units: the geometry is the same at any Radius, the mesh is scaled afterwards
const CELL = 0.15
-- cracks at least this wide are traced; thinner ones become strips
const MESH_MIN_WIDTH = 0.3
const MAX_VERTICES = 4000
const TOLERANCE = 0.03
-- a strip's straight runs stray no further than this from the path the mask is traced along, which is open only
-- MESH_MIN_WIDTH / 2 either side of it: kept a point every base unit, a wobbling thin crack strayed 0.48 and left
-- the mask open over bare ground in dashes
const STRIP_TOLERANCE = 0.03
-- the most it strays when a crack is over the vertex budget
const MAX_STRIP_TOLERANCE = 0.12
-- a strip starts this far outside the wide slits, so its invisible back faces never cut into a wide wall
const STRIP_CLEARANCE = 0.5 * CELL
-- holes smaller than this are the trace's noise, not plates: left out. a plate pinched off between two cracks
-- converging on the hub was left out too while this was 0.5, and both the walls and the mask left it open, a pit
-- down to the slits' bottoms with a straight cut where the plate was pinched off (measured 2026-12-07)
const MIN_HOLE_AREA = CELL * CELL

-- the rim around a wide slit (or around a plate the slits enclose, a hole) with, for every rim point, the
-- centerline point it hangs over, the width there and the time the crack reaches it
export type Loop = { rim: { Vector2 }, c: { Vector2 }, w: { number }, t: { number }, hole: boolean }
-- a thin crack along its centerline; `free` says whether its first and its last end are a tip the mask rounds off,
-- or where it runs on into a slit or the strip it grows from
export type Strip = { c: { Vector2 }, w: { number }, t: { number }, nrm: { Vector2 }, free: { boolean } }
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

-- how far along the segment from `a`, inside the wide slits, to `b` its centerline leaves them
const function exit(grid: Grid, a: Vector2, b: Vector2): number
  if mask.sample(grid, a.X, a.Y) > 0 then
    return 0
  end

  local inside, outside = 0, 1

  for _ = 1, 12 do
    const f = (inside + outside) / 2
    const p = a:Lerp(b, f)

    if mask.sample(grid, p.X, p.Y) > 0 then
      outside = f
    else
      inside = f
    end
  end

  return outside
end

-- which of `points` a polyline straying at most `tolerance` from them, and from their `widths`, keeps, its ends always
const function keep(points: { Vector2 }, widths: { number }, tolerance: number): { boolean }
  const count = #points
  const kept = table.create(count, false)
  const stack = { 1, count }

  kept[1], kept[count] = true, true

  while #stack > 0 do
    const last = table.remove(stack) :: number
    const first = table.remove(stack) :: number
    const a, b = points[first], points[last]
    const ab = b - a
    const ll = ab:Dot(ab)
    local worst, worstD = nil, tolerance

    for k = first + 1, last - 1 do
      const ap = points[k] - a
      const f = if ll > 1e-12 then math.clamp(ap:Dot(ab) / ll, 0, 1) else 0
      const d =
        math.max((ap - ab * f).Magnitude, math.abs(widths[k] - widths[first] - (widths[last] - widths[first]) * f))

      if d > worstD then
        worst, worstD = k, d
      end
    end

    if worst then
      kept[worst] = true
      table.insert(stack, first)
      table.insert(stack, worst)
      table.insert(stack, worst)
      table.insert(stack, last)
    end
  end

  return kept
end

-- thin stretches of each path, from where they leave the wide slits, joined to what they grow from: each started at
-- the first of the path's samples clear of the slits and of the strips before it, about 0.5 apart, and stood a gap of
-- bare ground short of the slit or the strip it grew from (measured 2026-12-07). where two thin cracks leave one
-- point, their strips overlap there, as their walls meet
const function strips(net: any, grid: Grid, tolerance: number): { Strip }
  const out: { Strip } = {}

  -- a wide slit lies under `p`, or another path runs through it, so a strip ending there runs on into it
  const function joined(p: Vector2, path: any): boolean
    if mask.sample(grid, p.X, p.Y) <= 0 then
      return true
    end

    for _, other in net.paths do
      if other == path then
        continue
      end

      for _, q in other.points do
        const dx, dy = q.X - p.X, q.Y - p.Y

        if dx * dx + dy * dy < 1e-10 then
          return true
        end
      end
    end

    return false
  end

  for _, path in net.paths do
    local i = 1
    const count = #path.points
    const points, widths, times = path.points, path.widths, path.t

    while i <= count do
      if widths[i] >= MESH_MIN_WIDTH then
        i += 1
        continue
      end

      -- one run of thin samples
      local j = i

      while j < count and widths[j + 1] < MESH_MIN_WIDTH do
        j += 1
      end

      local s = i

      while s <= j do
        const p = points[s]

        if mask.sample(grid, p.X, p.Y) > STRIP_CLEARANCE then
          break
        end

        s += 1
      end

      if s > j then
        i = j + 1
        continue
      end

      const c, w, t = {}, {}, {}

      const function add(from: number, to: number, f: number)
        const p = points[from]:Lerp(points[to], f)

        if #c > 0 and (p - c[#c]).Magnitude < 1e-4 then
          return
        end

        table.insert(c, p)
        table.insert(w, widths[from] + (widths[to] - widths[from]) * f)
        table.insert(t, times[from] + (times[to] - times[from]) * f)
      end

      -- the sample before lies in a slit: the strip starts where the path leaves it
      if s > 1 then
        add(s - 1, s, exit(grid, points[s - 1], points[s]))
      end

      for k = s, j do
        add(k, k, 0)
      end

      -- the run stops where the path widens into a slit again: it ends at that slit's rim
      const widens = j < count

      if widens then
        add(j + 1, j, exit(grid, points[j + 1], points[j]))
      end

      if #c >= 2 then
        const kept = keep(c, w, tolerance)
        const strip: Strip = {
          c = {},
          w = {},
          t = {},
          nrm = {},
          free = { s == 1 and not joined(c[1], path), not widens and not joined(c[#c], path) },
        }

        for k, p in c do
          if kept[k] then
            table.insert(strip.c, p)
            table.insert(strip.w, w[k])
            table.insert(strip.t, t[k])
          end
        end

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

  -- over the vertex budget, coarser rims first, then coarser strips
  local tolerance, stripTolerance = TOLERANCE, STRIP_TOLERANCE

  while true do
    const loops, thin = {}, strips(net, grid, stripTolerance)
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

    if tolerance < 0.25 or stripTolerance >= MAX_STRIP_TOLERANCE then
      tolerance *= 2
    else
      stripTolerance *= 2
    end
  end
end

return contour
