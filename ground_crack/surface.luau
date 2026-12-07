const surface = {}

-- surface types that draw a texture over a face, on Plastic only, and the studs it repeats over; the rest but Smooth
-- and SmoothNoOutlines draw a knob on every material (measured 2026-12-07)
const TEXTURED = { Studs = 1, Inlet = 1, Universal = 2, Weld = 2, Glue = 2 }
const BARE = { Smooth = true, SmoothNoOutlines = true }
-- how near a whole number a share of a pattern's period counts as one
const EPSILON = 1e-6
-- how many of one period are tried for one that also holds another a whole number of times
const COMMON = 16
-- each face of a part's box: its axis, and the axes along it toward the corner its studs start from, as x, y and z
const ANCHORS = {
  { { 0, 1, 0 }, { 1, 0, 0 }, { 0, 0, 1 } },
  { { 0, -1, 0 }, { 1, 0, 0 }, { 0, 0, -1 } },
  { { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 } },
  { { -1, 0, 0 }, { 0, 1, 0 }, { 0, 0, -1 } },
  { { 0, 0, 1 }, { -1, 0, 0 }, { 0, 1, 0 } },
  { { 0, 0, -1 }, { 1, 0, 0 }, { 0, 1, 0 } },
}

-- a floor's top face in the crack's plane: its center, the unit way its X runs, and its half sizes
export type Rect = { cx: number, cz: number, rx: number, rz: number, hx: number, hz: number }

-- a floor a crack lies on: its top in the crack's plane, how far its top lies over the plane (studs), the transform
-- from the plane into the floor's own space (the floor's center at the origin), the floor's own axis its top faces
-- along, and its half size
export type Side = { rect: Rect, lift: number, toFloor: CFrame, axis: Vector3, half: Vector3 }

-- whether a point of the crack's plane lies on one of the floors' tops
function surface.inside(rects: { Rect }, x: number, z: number): boolean
  for _, rect in rects do
    const dx, dz = x - rect.cx, z - rect.cz
    const along = dx * rect.rx + dz * rect.rz
    const across = dz * rect.rx - dx * rect.rz

    if math.abs(along) <= rect.hx and math.abs(across) <= rect.hz then
      return true
    end
  end

  return false
end

-- the part of a polygon of the plane (`xs`, `zs`, in order) that lies on a floor's top, in the same order; a polygon
-- wholly on it comes back as it is, one wholly off it as nothing
function surface.clip(rect: Rect, xs: { number }, zs: { number }): ({ number }, { number })
  local us, vs = {}, {}
  local inside = true

  for i, x in xs do
    const dx, dz = x - rect.cx, zs[i] - rect.cz

    us[i] = dx * rect.rx + dz * rect.rz
    vs[i] = dz * rect.rx - dx * rect.rz

    if math.abs(us[i]) > rect.hx or math.abs(vs[i]) > rect.hz then
      inside = false
    end
  end

  if inside then
    return table.clone(xs), table.clone(zs)
  end

  -- the polygon kept on the near side of each of the rect's four edges in turn: `sign` * coordinate <= limit
  for _, edge in { { 1, 1 }, { 1, -1 }, { 2, 1 }, { 2, -1 } } do
    const axis, sign = edge[1], edge[2]
    const limit = if axis == 1 then rect.hx else rect.hz
    const nextUs, nextVs = {}, {}
    const n = #us

    for i = 1, n do
      const j = i % n + 1
      const a = sign * (if axis == 1 then us[i] else vs[i]) - limit
      const b = sign * (if axis == 1 then us[j] else vs[j]) - limit

      if a <= 0 then
        table.insert(nextUs, us[i])
        table.insert(nextVs, vs[i])
      end

      if (a <= 0) ~= (b <= 0) then
        const t = a / (a - b)

        table.insert(nextUs, us[i] + (us[j] - us[i]) * t)
        table.insert(nextVs, vs[i] + (vs[j] - vs[i]) * t)
      end
    end

    us, vs = nextUs, nextVs

    if #us == 0 then
      break
    end
  end

  const outXs, outZs = table.create(#us), table.create(#us)

  for i, u in us do
    outXs[i] = rect.cx + u * rect.rx - vs[i] * rect.rz
    outZs[i] = rect.cz + u * rect.rz + vs[i] * rect.rx
  end

  return outXs, outZs
end

-- whether a face with this surface type draws anything on a part of this material
function surface.draws(kind: string, material: string): boolean
  if BARE[kind] then
    return false
  end

  if TEXTURED[kind] then
    return material == "Plastic"
  end

  return true
end

-- how many studs a face's surface texture repeats over, or nil when it draws none: studs and inlets every stud, the
-- universal, weld and glue patterns every two (measured 2026-12-07)
function surface.studs(kind: string, material: string): number?
  if not TEXTURED[kind] or material ~= "Plastic" then
    return nil
  end

  return TEXTURED[kind]
end

-- a period both of two repeating patterns land on, the first a whole number of times over it, or the second when
-- none near does
function surface.common(a: number?, b: number?): number?
  if a == nil or b == nil then
    return a or b
  end

  for k = 1, COMMON do
    const share = k * a / b

    if math.abs(share - math.round(share)) < EPSILON then
      return k * a
    end
  end

  return b
end

-- a face of a part's box as its own axis out of it, and the two axes along the face, each toward the corner its
-- material pattern and its studs start from (measured 2026-12-07 for studs on all six faces, and for the pattern on
-- the top): along runs the face's first axis of x, y and z, across its other
function surface.anchor(axis: Vector3): (Vector3, Vector3)
  for _, face in ANCHORS do
    const out, along, across = face[1], face[2], face[3]

    if out[1] * axis.X + out[2] * axis.Y + out[3] * axis.Z > 0.5 then
      return Vector3.new(along[1], along[2], along[3]), Vector3.new(across[1], across[2], across[3])
    end
  end

  error(`{axis} is not an axis of a part's box`, 2)
end

-- the span along one of a floor's axes (the floor reaching -half..half) that a cut piece takes to hold the holes over
-- lo..hi, the plain parts that meet it edge to edge drawing the rest. a part's material pattern and its studs start
-- at its +X, +Z corner and a union's pattern at its middle (measured 2026-12-07): with the pattern's period known,
-- each end of the piece lands on the pattern or the floor's edge and its middle on the pattern, so the plain parts
-- that end on it and the piece draw as the floor does. unknown, the piece holds the holes and no more. answers too
-- whether the piece's middle lies on the pattern, which no piece's can on some floors
function surface.span(half: number, lo: number, hi: number, period: number?): (number, number, boolean)
  const from = math.clamp(lo, -half, half)
  const to = math.clamp(hi, from, half)

  if period == nil or period <= 0 then
    return from, to, true
  end

  -- each end as a whole number of periods in from the floor's +edge, the start's past the holes and the end's short
  -- of them
  local outer = math.ceil((half - from) / period - EPSILON)
  local inner = math.max(math.floor((half - to) / period + EPSILON), 0)

  -- the middle lies on the pattern when the two counts are both odd or both even
  if (outer + inner) % 2 == 1 then
    if inner > 0 then
      inner -= 1
    else
      outer += 1
    end
  end

  if half - outer * period >= -half - EPSILON * period then
    return math.max(half - outer * period, -half), half - inner * period, true
  end

  -- past the floor's far edge: the start is the edge, which lies on the pattern only when the floor is a whole
  -- number of periods wide
  const whole = 2 * half / period
  const count = math.round(whole)

  if math.abs(whole - count) > EPSILON then
    return -half, half, math.abs(half / period - math.round(half / period)) < EPSILON
  end

  if (count + inner) % 2 == 1 then
    if inner == 0 then
      return -half, half, false
    end

    inner -= 1
  end

  return -half, half - inner * period, true
end

-- whether a box and a triangle overlap, by the axes that could part them: the box's own and the triangle's sides'
const function touches(x0: number, x1: number, z0: number, z1: number, t: { number }, at: number): boolean
  const xs, zs = { t[at], t[at + 2], t[at + 4] }, { t[at + 1], t[at + 3], t[at + 5] }

  if math.max(xs[1], xs[2], xs[3]) < x0 or math.min(xs[1], xs[2], xs[3]) > x1 then
    return false
  end

  if math.max(zs[1], zs[2], zs[3]) < z0 or math.min(zs[1], zs[2], zs[3]) > z1 then
    return false
  end

  for i = 1, 3 do
    const j = i % 3 + 1
    const nx, nz = zs[j] - zs[i], xs[i] - xs[j]
    local lo, hi = math.huge, -math.huge

    for _, corner in { { x0, z0 }, { x1, z0 }, { x0, z1 }, { x1, z1 } } do
      const d = corner[1] * nx + corner[2] * nz

      lo, hi = math.min(lo, d), math.max(hi, d)
    end

    const k = 6 - i - j
    const own = xs[i] * nx + zs[i] * nz
    const third = xs[k] * nx + zs[k] * nz

    if hi < math.min(own, third) or lo > math.max(own, third) then
      return false
    end
  end

  return true
end

-- the part of a piece over x0..x1, z0..z1 that no hole comes within `margin` of, as whole cells of a grid `step` wide
-- whose lines lie a whole number of steps in from `edgeX` and `edgeZ`, joined into as few rects as rows allow: each
-- {x0, x1, z0, z1}. `triangles` holds the holes, three corners to each as x and z in turn
function surface.free(
  x0: number,
  x1: number,
  z0: number,
  z1: number,
  step: number,
  edgeX: number,
  edgeZ: number,
  triangles: { number },
  margin: number
): { { number } }
  -- the cells' first lines past the piece's low edges, and how many fit
  const ax = edgeX - step * math.floor((edgeX - x0) / step + EPSILON)
  const az = edgeZ - step * math.floor((edgeZ - z0) / step + EPSILON)
  const nx = math.floor((x1 - ax) / step + EPSILON)
  const nz = math.floor((z1 - az) / step + EPSILON)
  const taken = {}

  if nx <= 0 or nz <= 0 then
    return {}
  end

  -- each triangle marks the cells under its bounds that it touches
  for t = 1, #triangles, 6 do
    const lx = math.min(triangles[t], triangles[t + 2], triangles[t + 4]) - margin
    const hx = math.max(triangles[t], triangles[t + 2], triangles[t + 4]) + margin
    const lz = math.min(triangles[t + 1], triangles[t + 3], triangles[t + 5]) - margin
    const hz = math.max(triangles[t + 1], triangles[t + 3], triangles[t + 5]) + margin

    for i = math.max(math.floor((lx - ax) / step), 0), math.min(math.floor((hx - ax) / step), nx - 1) do
      for j = math.max(math.floor((lz - az) / step), 0), math.min(math.floor((hz - az) / step), nz - 1) do
        const key = j * nx + i

        if taken[key] then
          continue
        end

        const cx, cz = ax + i * step, az + j * step

        if touches(cx - margin, cx + step + margin, cz - margin, cz + step + margin, triangles, t) then
          taken[key] = true
        end
      end
    end
  end

  -- each row's runs of free cells, a run carried down while the next row has the same one
  const rects = {}
  local open: { [string]: { number } } = {}

  for j = 0, nz do
    const runs: { [string]: { number } } = {}

    if j < nz then
      local i = 0

      while i < nx do
        if taken[j * nx + i] then
          i += 1

          continue
        end

        const start = i

        while i < nx and not taken[j * nx + i] do
          i += 1
        end

        const key = `{start}:{i}`
        const run = open[key]

        if run then
          run[4] = az + (j + 1) * step
          runs[key] = run
        else
          runs[key] = { ax + start * step, ax + i * step, az + j * step, az + (j + 1) * step }
        end
      end
    end

    for key, run in open do
      if runs[key] ~= run then
        table.insert(rects, run)
      end
    end

    open = runs
  end

  return rects
end

-- whether a floor's top, as far as it lies within `reach` of the plane's origin, lies wholly under the tops in
-- `over`: samples on a grid of `count` along each side of the part of its top within the reach's square, its
-- corners among them, and any that lies on none of them leaves it seen
function surface.covered(rect: Rect, over: { Rect }, reach: number, count: number): boolean
  if #over == 0 then
    return false
  end

  -- the reach's square in the top's own axes: its middle there, and how far it spans along each
  const along = -rect.cx * rect.rx - rect.cz * rect.rz
  const across = -rect.cz * rect.rx + rect.cx * rect.rz
  const span = reach * (math.abs(rect.rx) + math.abs(rect.rz))
  const a0, a1 = math.max(-rect.hx, along - span), math.min(rect.hx, along + span)
  const b0, b1 = math.max(-rect.hz, across - span), math.min(rect.hz, across + span)

  if a0 > a1 or b0 > b1 then
    return true
  end

  for i = 0, count do
    for j = 0, count do
      const u = a0 + (a1 - a0) * i / count
      const v = b0 + (b1 - b0) * j / count
      const x = rect.cx + u * rect.rx - v * rect.rz
      const z = rect.cz + u * rect.rz + v * rect.rx

      if not surface.inside(over, x, z) then
        return false
      end
    end
  end

  return true
end

-- the part of a top over -hx..hx, -hz..hz that none of `taken` covers, each {x0, x1, z0, z1} as they are, as rects
-- that meet edge to edge and end only on the top's edges or on a taken rect's: rows between the edges' z, a row's
-- runs carried on while the next row has the same ones
function surface.tiles(hx: number, hz: number, taken: { { number } }): { { number } }
  const zs = { -hz, hz }

  for _, rect in taken do
    table.insert(zs, math.clamp(rect[3], -hz, hz))
    table.insert(zs, math.clamp(rect[4], -hz, hz))
  end

  table.sort(zs)

  const rects = {}
  local open: { { number } } = {}

  for j = 1, #zs do
    const bottom, top = zs[j], zs[j + 1]

    if top ~= nil and top - bottom <= EPSILON then
      continue
    end

    -- this row's free runs along x
    const runs = {}

    if top ~= nil then
      const middle = (bottom + top) / 2
      const cuts = {}

      for _, rect in taken do
        if rect[3] < middle and rect[4] > middle and rect[2] > -hx and rect[1] < hx then
          table.insert(cuts, { math.max(rect[1], -hx), math.min(rect[2], hx) })
        end
      end

      table.sort(cuts, function(a, b)
        return a[1] < b[1]
      end)

      local x = -hx

      for _, cut in cuts do
        if cut[1] > x + EPSILON then
          table.insert(runs, { x, cut[1] })
        end

        x = math.max(x, cut[2])
      end

      if hx > x + EPSILON then
        table.insert(runs, { x, hx })
      end
    end

    -- a rect open from an earlier row goes on while this row has the same run, and ends where it does not
    const next = {}

    for _, rect in open do
      local going = false

      for _, run in runs do
        if math.abs(run[1] - rect[1]) <= EPSILON and math.abs(run[2] - rect[2]) <= EPSILON then
          going = true
          run.taken = true
        end
      end

      if going then
        rect[4] = top
        table.insert(next, rect)
      else
        table.insert(rects, rect)
      end
    end

    for _, run in runs do
      if not run.taken then
        table.insert(next, { run[1], run[2], bottom, top })
      end
    end

    open = next
  end

  return rects
end

-- a top's corners and the middles of its sides, `grow` studs out past them
const function rim(rect: Rect, grow: number): { { number } }
  const points = {}

  for _, u in { -1, 0, 1 } do
    for _, v in { -1, 0, 1 } do
      if u ~= 0 or v ~= 0 then
        const a, b = u * (rect.hx + grow), v * (rect.hz + grow)

        table.insert(points, { rect.cx + a * rect.rx - b * rect.rz, rect.cz + a * rect.rz + b * rect.rx })
      end
    end
  end

  return points
end

-- whether two tops meet or overlap, `gap` studs apart at most
const function meets(a: Rect, b: Rect, gap: number): boolean
  const grown = { cx = b.cx, cz = b.cz, rx = b.rx, rz = b.rz, hx = b.hx + gap, hz = b.hz + gap }

  for _, point in rim(a, 0) do
    if surface.inside({ grown }, point[1], point[2]) then
      return true
    end
  end

  for _, point in rim(b, gap) do
    if surface.inside({ a }, point[1], point[2]) then
      return true
    end
  end

  return surface.inside({ a }, b.cx, b.cz) or surface.inside({ grown }, a.cx, a.cz)
end

-- which tops are floors to break with the first, the one a crack landed on, their heights over the plane in `lifts`:
-- one that reaches past the reach's square, a sidewalk or a lawn running on, and one that meets a floor kept at its
-- own height within `level`, a tile among tiles. the rest lie wholly within the crack, on a floor or alone, as a
-- crate, a bench or a rock does
function surface.floors(rects: { Rect }, lifts: { number }, reach: number, gap: number, level: number): { boolean }
  const kept = { true }

  for i = 2, #rects do
    kept[i] = false

    for _, point in rim(rects[i], 0) do
      if math.abs(point[1]) > reach or math.abs(point[2]) > reach then
        kept[i] = true

        break
      end
    end
  end

  local grew = true

  while grew do
    grew = false

    for i = 2, #rects do
      if kept[i] then
        continue
      end

      for j, other in rects do
        if kept[j] and math.abs(lifts[i] - lifts[j]) <= level and meets(rects[i], other, gap) then
          kept[i] = true
          grew = true

          break
        end
      end
    end
  end

  return kept
end

return surface
