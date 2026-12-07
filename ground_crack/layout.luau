const layout = {}

-- the radius the spacing below was tuned at (studs)
const TUNED = 15
-- a step outward counts this many times less than a step around: cells come out long along the radius
const STRETCH = 1.9
const FILL = 0.9
const TRIES = 6000
const CORE = 3
-- seeds closer than this are one (studs)
const APART = 0.35
-- the spring `1 - exp(-7u) cos(17u)`'s peak, a hair over its 1.298
layout.OVERSHOOT = 1.3
-- how many points along the spring the hold checks a chunk at
const SAMPLES = 26
-- how far a chunk's top stays over the cut's bottom, and its bottom under the floor's top (studs)
const CLEAR = 0.05
-- how far either side of a point the lumps' slope is read (studs)
const STEP = 0.25

export type Point = { x: number, z: number }
export type Cell = { xs: { number }, zs: { number }, sx: number, sz: number }
-- a trench along a line from the hit: `dx, dz` its heading in the plane's space, its middle line bent sideways by up to
-- about `wobble` studs over `wave`, its width running from `startWidth` to `endWidth` over `length`
export type Fissure = {
  length: number,
  startWidth: number,
  endWidth: number,
  dx: number,
  dz: number,
  wobble: number,
  wave: number,
  phase: number,
}
export type Shape = {
  crater: boolean,
  radius: number,
  lumpSize: number,
  lumpHeight: number,
  nx: number,
  nz: number,
  fissure: Fissure?,
}

-- how far a fissure's middle line sits off its straight heading `s` studs along, none at the hit
const function off(fissure: Fissure, s: number): number
  const p = fissure.phase

  return fissure.wobble * (math.noise(s / fissure.wave + p, p) - math.noise(p, p))
end

-- the points with any closer than APART to one before it left out
const function apart(points: { Point }): { Point }
  const kept: { Point } = {}

  for _, p in points do
    local near = false

    for _, q in kept do
      if (p.x - q.x) ^ 2 + (p.z - q.z) ^ 2 < APART * APART then
        near = true

        break
      end
    end

    if not near then
      table.insert(kept, p)
    end
  end

  return kept
end

-- the crack's seeds in its plane, the hit at 0, 0: a few at the middle, then points kept apart by a spacing that
-- grows outward, finer at the middle. `next` draws a uniform number between its two
function layout.seeds(next: (lo: number, hi: number) -> number, radius: number, chunk: number): { Point }
  const k = radius / TUNED
  const half = 1.6 * radius
  const points: { Point } = {}
  const polar: { { r: number, a: number } } = {}
  -- the spacing is `unit * (lift + r)`, even in `log(lift + r)` and around: the seeds sit in bins of those, so a try
  -- is checked only against the seeds that could lie within its spacing
  const unit = 0.2 * chunk * FILL
  const lift = 4 * k
  const binL = math.log(1 + STRETCH * unit)
  const turns = math.max(math.floor(2 * math.pi / math.min(unit * (lift + radius) / radius, math.pi)), 1)
  const bins: { [number]: { number } } = {}

  const function bin(r: number, a: number): (number, number)
    return math.floor(math.log(lift + r) / binL), math.floor((a + math.pi) / (2 * math.pi) * turns) % turns
  end

  const function add(r: number, a: number)
    const li, ai = bin(r, a)
    const key = li * turns + ai

    table.insert(polar, { r = r, a = a })
    bins[key] = bins[key] or {}
    table.insert(bins[key], #polar)
  end

  const function inside(x: number, z: number): boolean
    return math.abs(x) < half - 0.1 and math.abs(z) < half - 0.1
  end

  for _ = 1, CORE do
    const a = next(0, 2 * math.pi)
    const r = next(0.4, 1.2) * k

    table.insert(points, { x = math.cos(a) * r, z = math.sin(a) * r })
    add(r, a)
  end

  for _ = 1, TRIES do
    const x, z = next(-half, half), next(-half, half)
    const r = math.sqrt(x * x + z * z)

    if r < 1.6 * k or not inside(x, z) then
      continue
    end

    const a = math.atan2(z, x)
    const spacing = unit * (lift + r)
    -- a seed within the spacing lies less than STRETCH spacings out or in, and turned less than this
    const inner = math.max(r - STRETCH * spacing, 0)
    const most = 2 * spacing / (r + inner)
    const lo = math.floor(math.log(lift + inner) / binL)
    const hi = math.floor(math.log(lift + r + STRETCH * spacing) / binL)
    local first, last = 0, turns - 1

    if most < math.pi then
      first = math.floor((a - most + math.pi) / (2 * math.pi) * turns)
      last = math.floor((a + most + math.pi) / (2 * math.pi) * turns)

      if last - first + 1 >= turns then
        first, last = 0, turns - 1
      end
    end

    local ok = true

    for li = lo, hi do
      for step = first, last do
        for _, index in bins[li * turns + step % turns] or {} do
          const q = polar[index]
          local turn = math.abs(a - q.a)

          if turn > math.pi then
            turn = 2 * math.pi - turn
          end

          const around = turn * (r + q.r) / 2
          const out = (r - q.r) / STRETCH

          if around * around + out * out < spacing * spacing then
            ok = false

            break
          end
        end

        if not ok then
          break
        end
      end

      if not ok then
        break
      end
    end

    if ok then
      table.insert(points, { x = x, z = z })
      add(r, a)
    end
  end

  return apart(points)
end

-- a fissure's seeds are spaced `unit * (lift + n)`, `n` how far across from its middle line, `lift` this at a Start
-- Width of 8 and in step with it; a step along the line counts ALONG times less than one across, so the slabs come
-- out long along it
layout.FISSURE_LIFT = 4
layout.ALONG = 3.5
-- how far either side of the middle line its mirrored seeds sit, in spacings at the line
const SPINE = 0.65
-- how many tries a fissure's seeds take for each slab the size of one at its middle line that its band holds: the
-- band's slabs only grow outward from there, so this is enough to fill it, and a wide band of large slabs takes no
-- more tries than a narrow one of small
const TRIES_PER_SLAB = 6

-- a fissure's spacing at the middle line (`lift`, keyed to its wider end) and its spacing's scale (`unit`) at a Chunk
-- Size of 1. the scale grows past its plain one when the trench would break into more than CAP cells at Chunk Size 1,
-- so a long or narrow fissure, like a wide crater, breaks into larger chunks rather than ever more of them
const CAP = 80
const function spacing(fissure: Fissure): (number, number)
  const lift = layout.FISSURE_LIFT * math.max(fissure.startWidth, fissure.endWidth) / 8
  const plain = 0.2 * FILL
  const wide = fissure.startWidth + fissure.endWidth
  const area = fissure.length * wide / 2 + math.pi * (fissure.startWidth ^ 2 + fissure.endWidth ^ 2) / 8
  const cell = layout.ALONG * (plain * (lift + wide / 8)) ^ 2

  return lift, plain * math.max(1, math.sqrt(area / cell / CAP))
end

-- how far out past a fissure's rim its seeds lie, so the cells at the rim are closed by others beyond them: two
-- spacings at the rim at the largest Chunk Size
const function margin(fissure: Fissure): number
  const lift, unit = spacing(fissure)

  return 2 * 2 * unit * (lift + math.max(fissure.startWidth, fissure.endWidth) / 2)
end

-- the half size of the square about the hit a crack's cells are laid out in: a fissure's reaches its far end
-- whichever way it points, with its bend and the seeds past its rim
function layout.reach(shape: Shape): number
  const fissure = shape.fissure

  if fissure == nil then
    return 1.6 * shape.radius
  end

  -- past either end by the margin and a slab's length along the line, which runs ALONG times its spacing; and
  -- over by the share `layout.moving` keeps clear of the square's edge
  const m = margin(fissure)
  const along = math.max(fissure.startWidth / 2, fissure.length + fissure.endWidth / 2) + m * layout.ALONG
  const across = math.max(fissure.startWidth, fissure.endWidth) / 2 + m + 2 * fissure.wobble

  return (math.sqrt(along * along + across * across) + 1) / 0.95
end

-- a fissure's seeds in the plane: laid in its own frame, along its line and across from its middle, then turned to
-- the plane's. `next` draws a uniform number between its two
function layout.fissureSeeds(next: (lo: number, hi: number) -> number, shape: Shape, chunk: number): { Point }
  const fissure = shape.fissure :: Fissure
  const dx, dz = fissure.dx, fissure.dz
  const lift, scale = spacing(fissure)
  const unit = scale * chunk
  const m = margin(fissure)
  -- past the ends by as many slab lengths as the margin is spacings across
  const s0, s1 = -fissure.startWidth / 2 - m * layout.ALONG, fissure.length + fissure.endWidth / 2 + m * layout.ALONG
  const band = math.max(fissure.startWidth, fissure.endWidth) / 2 + m
  -- the seeds sit in bins as wide as the widest spacing, along and across, so a try is checked only against the
  -- seeds in the bins about it
  const widest = unit * (lift + band)
  const binS, binN = layout.ALONG * widest, widest
  const bins: { [string]: { { s: number, n: number } } } = {}
  const points: { Point } = {}

  -- `n` out from the middle line square to the line where it bends, not to its heading, so a pair mirrored across it
  -- is split by the line itself
  const function add(s: number, n: number)
    const key = `{math.floor(s / binS)},{math.floor(n / binN)}`
    const t = off(fissure, s)
    const slope = (off(fissure, s + 1e-3) - off(fissure, s - 1e-3)) / 2e-3
    const length = math.sqrt(1 + slope * slope)
    -- the line's normal in its heading's frame: along `-slope`, across 1
    const ns, nt = -slope / length, 1 / length
    const ps, pt = s + n * ns, t + n * nt

    bins[key] = bins[key] or {}
    table.insert(bins[key], { s = s, n = n })
    table.insert(points, { x = ps * dx - pt * dz, z = ps * dz + pt * dx })
  end

  -- pairs mirrored across the middle line first, so a seam runs down it and the two sides part there: never so close
  -- that APART takes one of a pair, and the middle line left to them alone
  const pair = math.max(SPINE * unit * lift, 0.6 * APART)
  local at = s0 + next(0, 1) * layout.ALONG * unit * (lift + pair)

  while at < s1 do
    add(at, pair)
    add(at, -pair)
    at += layout.ALONG * unit * (lift + pair) * next(1, 1.3)
  end

  -- a row along either edge of the band, so no cell inside it reaches out past the band through a gap in the seeds
  const guard = layout.ALONG * unit * (lift + band)
  local along = s0 + next(0, 1) * guard

  while along < s1 do
    add(along, band)
    add(along, -band)
    along += guard
  end

  -- whether a seed at `s`, `n` keeps its spacing from every one so far
  const function free(s: number, n: number): boolean
    const spacing = unit * (lift + math.abs(n))
    const bs, bn = math.floor(s / binS), math.floor(n / binN)

    for i = bs - 1, bs + 1 do
      for j = bn - 1, bn + 1 do
        for _, q in bins[`{i},{j}`] or {} do
          const along = (s - q.s) / layout.ALONG
          const across = n - q.n

          if along * along + across * across < spacing * spacing then
            return false
          end
        end
      end
    end

    return true
  end

  -- the cells next to the middle line come in mirrored pairs too: a lone seed beside it would have a cell reaching
  -- across it, where the two sides should part
  const mirrored = 2 * unit * (lift + pair)

  const slab = layout.ALONG * (unit * lift) ^ 2

  for _ = 1, math.ceil((s1 - s0) * 2 * band / slab * TRIES_PER_SLAB) do
    const s, n = next(s0, s1), next(-band, band)

    if math.abs(n) < pair or not free(s, n) then
      continue
    end

    if math.abs(n) >= mirrored then
      add(s, n)

      continue
    end

    if free(s, -n) then
      add(s, n)
      add(s, -n)
    end
  end

  return apart(points)
end

-- an outline cut by the line halfway between seed `s` and seed `q`, keeping `s`'s side
const function cut(xs: { number }, zs: { number }, s: Point, q: Point): ({ number }, { number })
  const nx, nz = q.x - s.x, q.z - s.z
  const mx, mz = (q.x + s.x) / 2, (q.z + s.z) / 2
  const nextXs, nextZs = {}, {}

  for k = 1, #xs do
    const l = k % #xs + 1
    const d1 = (xs[k] - mx) * nx + (zs[k] - mz) * nz
    const d2 = (xs[l] - mx) * nx + (zs[l] - mz) * nz

    if d1 <= 0 then
      table.insert(nextXs, xs[k])
      table.insert(nextZs, zs[k])
    end

    if (d1 < 0 and d2 > 0) or (d1 > 0 and d2 < 0) then
      const t = d1 / (d1 - d2)

      table.insert(nextXs, xs[k] + (xs[l] - xs[k]) * t)
      table.insert(nextZs, zs[k] + (zs[l] - zs[k]) * t)
    end
  end

  return nextXs, nextZs
end

-- each seed's Voronoi cell inside the square of half size `half` at the hit: the square cut by the line halfway to
-- every other seed. the seeds sit in a grid and each cell is cut by the nearest first, until the rest lie farther
-- than twice its farthest corner and cannot reach it
function layout.cells(seeds: { Point }, half: number): { Cell }
  const cells = table.create(#seeds)
  const across = math.max(math.floor(math.sqrt(#seeds)), 1)
  const size = 2 * half / across
  const grid: { [number]: { number } } = {}

  const function slot(v: number): number
    return math.clamp(math.floor((v + half) / size), 0, across - 1)
  end

  for i, s in seeds do
    const key = slot(s.x) + slot(s.z) * across

    grid[key] = grid[key] or {}
    table.insert(grid[key], i)
  end

  for i, s in seeds do
    local xs, zs = { -half, half, half, -half }, { -half, -half, half, half }
    const gx, gz = slot(s.x), slot(s.z)

    const function far(): number
      local most = 0

      for k, x in xs do
        most = math.max(most, (x - s.x) ^ 2 + (zs[k] - s.z) ^ 2)
      end

      return math.sqrt(most)
    end

    local reach = far()

    for ring = 0, across do
      -- every seed in this ring of slots lies at least `ring - 1` slots away
      if (ring - 1) * size >= 2 * reach or #xs < 3 then
        break
      end

      for bx = gx - ring, gx + ring do
        for bz = gz - ring, gz + ring do
          if math.max(math.abs(bx - gx), math.abs(bz - gz)) ~= ring then
            continue
          end

          if bx < 0 or bz < 0 or bx >= across or bz >= across then
            continue
          end

          for _, j in grid[bx + bz * across] or {} do
            if j == i or #xs < 3 then
              continue
            end

            xs, zs = cut(xs, zs, s, seeds[j])
          end
        end
      end

      reach = far()
    end

    cells[i] = { xs = xs, zs = zs, sx = s.x, sz = s.z }
  end

  return cells
end

-- whether a cell breaks loose: its seed within the reach, its outline clear of the sampled square's edge, and every
-- corner on the floors' tops (`onFloor`) at least `lip` from an edge with no floor beyond it, so no floor's side is
-- opened
function layout.moving(
  cell: Cell,
  shape: Shape,
  half: number,
  onFloor: (x: number, z: number) -> boolean,
  lip: number
): boolean
  if select(2, layout.measure(shape, cell.sx, cell.sz)) >= 1 then
    return false
  end

  for i, x in cell.xs do
    const z = cell.zs[i]

    if x * x + z * z >= (0.95 * half) ^ 2 then
      return false
    end

    if
      not onFloor(x, z)
      or not onFloor(x + lip, z)
      or not onFloor(x - lip, z)
      or not onFloor(x, z + lip)
      or not onFloor(x, z - lip)
    then
      return false
    end
  end

  return true
end

-- the outline of the moving cells taken together, as loops turning the way the cells do; a still cell the moving
-- ones surround comes as a loop turning the other way. a corner two cells work out on their own lands a hair apart,
-- so corners are matched to a thousandth of a stud. nil when the edges do not close into loops
function layout.outline(cells: { Cell }, moving: { boolean }): { { xs: { number }, zs: { number } } }?
  const function key(x: number, z: number): string
    return `{math.floor(x * 1000 + 0.5)},{math.floor(z * 1000 + 0.5)}`
  end

  -- each edge of a moving cell, from its start corner, until the neighbor that shares it takes it back
  const out: { [string]: { { to: string, x: number, z: number } } } = {}

  const function drop(from: string, to: string): boolean
    for i, edge in out[from] or {} do
      if edge.to == to then
        table.remove(out[from], i)

        return true
      end
    end

    return false
  end

  for i, cell in cells do
    if not moving[i] then
      continue
    end

    for k = 1, #cell.xs do
      const l = k % #cell.xs + 1
      const from, to = key(cell.xs[k], cell.zs[k]), key(cell.xs[l], cell.zs[l])

      if from == to or drop(to, from) then
        continue
      end

      out[from] = out[from] or {}
      table.insert(out[from], { to = to, x = cell.xs[k], z = cell.zs[k] })
    end
  end

  const loops = {}

  for start, edges in out do
    while #edges > 0 do
      const xs, zs = {}, {}
      local at = start

      repeat
        const edge = table.remove(out[at] or {})

        if edge == nil then
          return nil
        end

        table.insert(xs, edge.x)
        table.insert(zs, edge.z)
        at = edge.to
      until at == start

      table.insert(loops, { xs = xs, zs = zs })
    end
  end

  return loops
end

-- twice the area a loop holds, above zero when it turns the way the cells do
const function area(xs: { number }, zs: { number }): number
  local sum = 0

  for i = 1, #xs do
    const j = i % #xs + 1

    sum += xs[i] * zs[j] - xs[j] * zs[i]
  end

  return sum
end

-- whether the point lies inside a loop
const function inside(xs: { number }, zs: { number }, x: number, z: number): boolean
  local odd = false

  for i = 1, #xs do
    const j = i % #xs + 1

    if (zs[i] > z) ~= (zs[j] > z) and x < xs[i] + (z - zs[i]) / (zs[j] - zs[i]) * (xs[j] - xs[i]) then
      odd = not odd
    end
  end

  return odd
end

-- the loops `layout.outline` gives, with each hollow joined into the loop around it by a cut running out to its
-- right, so every one can be split into triangles on its own. a hollow with no loop around it is left out
function layout.bridge(loops: { { xs: { number }, zs: { number } } }): { { xs: { number }, zs: { number } } }
  const outer, hollows = {}, {}

  for _, loop in loops do
    table.insert(
      if area(loop.xs, loop.zs) > 0 then outer else hollows,
      { xs = table.clone(loop.xs), zs = table.clone(loop.zs) }
    )
  end

  -- each hollow at the corner furthest right, the furthest right hollow first, so a cut never crosses a hollow
  -- still to be joined
  const starts = {}

  for _, hollow in hollows do
    local best = 1

    for i, x in hollow.xs do
      if x > hollow.xs[best] then
        best = i
      end
    end

    starts[hollow] = best
  end

  table.sort(hollows, function(a, b)
    return a.xs[starts[a]] > b.xs[starts[b]]
  end)

  for _, hollow in hollows do
    const m = starts[hollow]
    const mx, mz = hollow.xs[m], hollow.zs[m]
    local around = nil

    for _, loop in outer do
      if
        inside(loop.xs, loop.zs, mx, mz) and (around == nil or area(loop.xs, loop.zs) < area(around.xs, around.zs))
      then
        around = loop
      end
    end

    if around == nil then
      continue
    end

    const xs, zs = around.xs, around.zs
    const n = #xs
    -- the nearest edge a ray to the right meets, and the corner of it furthest right
    local hit, hx = nil, math.huge

    for i = 1, n do
      const j = i % n + 1

      if (zs[i] > mz) ~= (zs[j] > mz) then
        const x = xs[i] + (mz - zs[i]) / (zs[j] - zs[i]) * (xs[j] - xs[i])

        if x >= mx and x < hx then
          hx = x
          hit = if xs[i] > xs[j] then i else j
        end
      end
    end

    if hit == nil then
      continue
    end

    -- a corner turning back inside the triangle the ray and that corner make would block the cut: take the one
    -- nearest the ray's direction instead
    local to = hit
    local best = math.huge

    for i = 1, n do
      const px, pz = xs[i], zs[i]

      if i == hit or px < mx then
        continue
      end

      const prev, next = (i - 2) % n + 1, i % n + 1
      const turn = (xs[i] - xs[prev]) * (zs[next] - zs[prev]) - (xs[next] - xs[prev]) * (zs[i] - zs[prev])

      if turn > 0 then
        continue
      end

      const ax, az, bx, bz, cx, cz = mx, mz, hx, mz, xs[hit], zs[hit]
      const d1 = (bx - ax) * (pz - az) - (px - ax) * (bz - az)
      const d2 = (cx - bx) * (pz - bz) - (px - bx) * (cz - bz)
      const d3 = (ax - cx) * (pz - cz) - (px - cx) * (az - cz)

      if not ((d1 >= 0 and d2 >= 0 and d3 >= 0) or (d1 <= 0 and d2 <= 0 and d3 <= 0)) then
        continue
      end

      const angle = math.abs(pz - mz) / math.max(px - mx, 1e-12)

      if angle < best then
        best = angle
        to = i
      end
    end

    -- a corner an earlier bridge repeats has a copy for each side of that bridge: the cut joins the copy whose
    -- angle it runs inside
    const dx, dz = mx - xs[to], mz - zs[to]

    for i = 1, n do
      if xs[i] ~= xs[to] or zs[i] ~= zs[to] then
        continue
      end

      const prev, next = (i - 2) % n + 1, i % n + 1
      const ox, oz = xs[next] - xs[i], zs[next] - zs[i]
      const ix, iz = xs[prev] - xs[i], zs[prev] - zs[i]
      const fromOut, toIn = ox * dz - oz * dx, dx * iz - dz * ix
      const within = if ox * iz - oz * ix >= 0 then fromOut >= 0 and toIn >= 0 else fromOut >= 0 or toIn >= 0

      if within then
        to = i

        break
      end
    end

    const joinedX, joinedZ = {}, {}

    for i = 1, to do
      table.insert(joinedX, xs[i])
      table.insert(joinedZ, zs[i])
    end

    for k = 0, #hollow.xs do
      const i = (m - 1 + k) % #hollow.xs + 1

      table.insert(joinedX, hollow.xs[i])
      table.insert(joinedZ, hollow.zs[i])
    end

    for i = to, n do
      table.insert(joinedX, xs[i])
      table.insert(joinedZ, zs[i])
    end

    around.xs, around.zs = joinedX, joinedZ
  end

  return outer
end

-- the corner of triangle `t` (its first index in `corners`) at slot `k`, 0 to 2
const function at(corners: { number }, t: number, k: number): number
  return corners[t + k % 3]
end

-- the angle at corner p of the triangle p, q, r
const function angle(xs: { number }, zs: { number }, p: number, q: number, r: number): number
  const ux, uz, vx, vz = xs[q] - xs[p], zs[q] - zs[p], xs[r] - xs[p], zs[r] - zs[p]
  const lengths = math.sqrt((ux * ux + uz * uz) * (vx * vx + vz * vz))

  if lengths < 1e-18 then
    return 0
  end

  return math.acos(math.clamp((ux * vx + uz * vz) / lengths, -1, 1))
end

-- turns each side two triangles share to the other diagonal of their four corners wherever the two corners across
-- it would open wider than a half turn together, until none does: ear clipping leaves needles a hair wide, and a
-- cutter as thin as one cuts its seams with no room to spare (a constrained Delaunay triangulation, by flips)
const function flip(xs: { number }, zs: { number }, corners: { number })
  const count = #corners

  for _ = 1, 8 * count do
    -- each side, as its two corners in either order, to the triangle holding it and the slot it starts at
    const sides: { [string]: { number } } = {}
    local flipped = false

    for t = 1, count, 3 do
      for k = 0, 2 do
        sides[`{at(corners, t, k)},{at(corners, t, k + 1)}`] = { t, k }
      end
    end

    for t = 1, count, 3 do
      for k = 0, 2 do
        const a, b = at(corners, t, k), at(corners, t, k + 1)
        const other = sides[`{b},{a}`]

        if other == nil or other[1] == t then
          continue
        end

        const c = at(corners, t, k + 2)
        const d = at(corners, other[1], other[2] + 2)
        -- the four corners in turn are a, d, b, c; the new diagonal c to d must cross a to b inside them
        const function turn(p: number, q: number, r: number): number
          return (xs[q] - xs[p]) * (zs[r] - zs[p]) - (zs[q] - zs[p]) * (xs[r] - xs[p])
        end

        if turn(c, d, a) * turn(c, d, b) >= 0 or turn(a, b, c) * turn(a, b, d) >= 0 then
          continue
        end

        if angle(xs, zs, c, a, b) + angle(xs, zs, d, b, a) <= math.pi + 1e-9 then
          continue
        end

        const u = other[1]

        corners[t], corners[t + 1], corners[t + 2] = c, a, d
        corners[u], corners[u + 1], corners[u + 2] = d, b, c
        flipped = true

        break
      end

      if flipped then
        break
      end
    end

    if not flipped then
      return
    end
  end
end

-- a loop turning the way the cells do, split into triangles turning the same way: three corner indices each, one
-- after another. nil when no corner can be cut off, which a loop crossing itself would leave
function layout.triangles(xs: { number }, zs: { number }): { number }?
  -- each corner's neighbors still left, as two linked lists
  const before, after = {}, {}
  local count = #xs

  for i in xs do
    before[i] = (i - 2) % count + 1
    after[i] = i % count + 1
  end

  const function cross(a: number, b: number, c: number): number
    return (xs[b] - xs[a]) * (zs[c] - zs[a]) - (xs[c] - xs[a]) * (zs[b] - zs[a])
  end

  const function same(a: number, b: number): boolean
    return xs[a] == xs[b] and zs[a] == zs[b]
  end

  const function key(i: number): string
    return `{xs[i]},{zs[i]}`
  end

  const twice, seen = {}, {}

  for i in xs do
    twice[key(i)] = seen[key(i)]
    seen[key(i)] = true
  end

  -- how well shaped the ear at `b` is, 0 for none: its area against its sides, so the long slivers a fan makes,
  -- which a cut by them leaves ridges of floor along, come last. a straight corner, and the spike a bridge leaves once
  -- the corners either side of it are cut away, holds nothing and goes first
  const function ear(b: number, start: number): number
    const a, c = before[b], after[b]
    const turn = cross(a, b, c)

    if math.abs(turn) <= 1e-12 then
      return math.huge
    end

    if turn < 0 then
      return 0
    end

    local p = start

    repeat
      const q = after[p]

      -- in a plain loop only a corner turning back can stand inside an ear, but either copy of a corner a bridge
      -- repeats can
      if
        not (same(p, a) or same(p, b) or same(p, c))
        and (twice[key(p)] or cross(before[p], p, q) <= 1e-12)
        and cross(a, b, p) >= 0
        and cross(b, c, p) >= 0
        and cross(c, a, p) >= 0
      then
        return 0
      end

      -- the other copy of a repeated corner can stand at an ear's tip with an edge running out across the ear's
      -- new side, which no corner inside it shows
      if
        not (same(p, a) or same(p, c) or same(q, a) or same(q, c))
        and cross(a, c, p) * cross(a, c, q) < 0
        and cross(p, q, a) * cross(p, q, c) < 0
      then
        return 0
      end

      p = q
    until p == start

    const ab = (xs[b] - xs[a]) ^ 2 + (zs[b] - zs[a]) ^ 2
    const bc = (xs[c] - xs[b]) ^ 2 + (zs[c] - zs[b]) ^ 2
    const ca = (xs[a] - xs[c]) ^ 2 + (zs[a] - zs[c]) ^ 2

    return turn / (ab + bc + ca)
  end

  const shape: { [number]: number? } = {}
  const corners = {}
  local first = 1

  while count > 3 do
    -- an ear stays one as others are cut, so only the corners beside a cut are weighed again, and every corner
    -- when none is left: a corner that stopped turning back can free an ear it stood in
    local cut = false

    for pass = 1, 2 do
      local best, most = nil, 0
      local p = first

      repeat
        if shape[p] == nil or pass == 2 then
          shape[p] = ear(p, p)
        end

        if (shape[p] :: number) > most then
          best, most = p, shape[p] :: number
        end

        p = after[p]
      until p == first

      if best == nil then
        continue
      end

      const a, c = before[best], after[best]

      if most ~= math.huge then
        table.insert(corners, a)
        table.insert(corners, best)
        table.insert(corners, c)
      end

      after[a], before[c] = c, a
      shape[a], shape[c] = nil, nil
      first = a
      count -= 1
      cut = true

      break
    end

    if not cut then
      return nil
    end
  end

  table.insert(corners, before[first])
  table.insert(corners, first)
  table.insert(corners, after[first])
  flip(xs, zs, corners)

  return corners
end

-- the moving cells taken together as triangles, x and z of each corner in turn, and for each whether its sides ab,
-- bc and ca lie on the rim, where a moving cell meets a still one. a still cell the moving ones surround stays out
-- of them; should the outline not split, every moving cell is its own fan
function layout.flats(cells: { Cell }, moving: { boolean }): ({ { number } }, { { boolean } })
  const flats, rims = {}, {}

  const function key(x: number, z: number): string
    return `{math.floor(x * 1000 + 0.5)},{math.floor(z * 1000 + 0.5)}`
  end

  -- how many moving cells have each edge, either way round
  const count: { [string]: number } = {}

  const function edge(cell: Cell, k: number): (string, string)
    const l = k % #cell.xs + 1
    const from, to = key(cell.xs[k], cell.zs[k]), key(cell.xs[l], cell.zs[l])

    return if from < to then from else to, if from < to then to else from
  end

  for i, cell in cells do
    if moving[i] then
      for k = 1, #cell.xs do
        const lo, hi = edge(cell, k)

        count[`{lo}|{hi}`] = (count[`{lo}|{hi}`] or 0) + 1
      end
    end
  end

  -- the rim's edges by each corner they leave, as the way they run from it
  const leaving: { [string]: { { number } } } = {}

  for i, cell in cells do
    if not moving[i] then
      continue
    end

    for k = 1, #cell.xs do
      const lo, hi = edge(cell, k)

      if lo == hi or count[`{lo}|{hi}`] > 1 then
        continue
      end

      const l = k % #cell.xs + 1
      const from, to = key(cell.xs[k], cell.zs[k]), key(cell.xs[l], cell.zs[l])
      const dx, dz = cell.xs[l] - cell.xs[k], cell.zs[l] - cell.zs[k]

      leaving[from] = leaving[from] or {}
      leaving[to] = leaving[to] or {}
      table.insert(leaving[from], { dx, dz })
      table.insert(leaving[to], { -dx, -dz })
    end
  end

  -- a side lies on the rim when it leaves its corner the way a rim edge does: the triangles drop corners on a
  -- straight line, so one side may run along several
  const function rim(px: number, pz: number, qx: number, qz: number): boolean
    const dx, dz = qx - px, qz - pz
    const length = math.sqrt(dx * dx + dz * dz)

    for _, way in leaving[key(px, pz)] or {} do
      const along = math.sqrt(way[1] * way[1] + way[2] * way[2])

      if math.abs(dx * way[2] - dz * way[1]) < 1e-3 * length * along and dx * way[1] + dz * way[2] > 0 then
        return true
      end
    end

    return false
  end

  const function add(xs: { number }, zs: { number }, a: number, b: number, c: number)
    -- a sliver no wider than this holds no floor worth cutting, and its wedges would have no direction
    if math.abs((xs[b] - xs[a]) * (zs[c] - zs[a]) - (xs[c] - xs[a]) * (zs[b] - zs[a])) < 1e-4 then
      return
    end

    table.insert(flats, { xs[a], zs[a], xs[b], zs[b], xs[c], zs[c] })
    table.insert(rims, {
      rim(xs[a], zs[a], xs[b], zs[b]),
      rim(xs[b], zs[b], xs[c], zs[c]),
      rim(xs[c], zs[c], xs[a], zs[a]),
    })
  end

  const loops = layout.outline(cells, moving)

  if loops then
    for _, polygon in layout.bridge(loops) do
      const corners = layout.triangles(polygon.xs, polygon.zs)

      if corners == nil then
        table.clear(flats)
        table.clear(rims)

        break
      end

      for i = 1, #corners, 3 do
        add(polygon.xs, polygon.zs, corners[i], corners[i + 1], corners[i + 2])
      end
    end

    if #flats > 0 then
      return flats, rims
    end
  end

  for i, cell in cells do
    if moving[i] then
      for k = 2, #cell.xs - 1 do
        add(cell.xs, cell.zs, 1, k, k + 1)
      end
    end
  end

  return flats, rims
end

-- how far a cutter wedge stands out past its triangle's sides, and how far the longer wedge of a triangle reaches past
-- the other along the height between them: wedges meeting face to face leave ridges of floor along their seams in the
-- cut, where ones a tenth of a stud into each other cut clean (measured 2026-12-03)
const OVERLAP = 0.1
-- the most a wedge may reach past its triangle's corners: moving a thin wedge's sides out pushes its sharp corner out
-- by that over the sine of its angle there, into the floor that stays (studs)
const POKE = 0.15

-- the triangle a, b, c split along its height onto its longest side into two right triangles, each grown so its
-- sides stand out past the triangle's and the two overlap along the height: for each, its right-angle corner, its
-- corner up the height (the apex) and its corner along the long side (the tip), x and z of each in turn. a wedge's
-- sloped face runs through its box's middle, so it is grown from its right-angle corner: grown about its middle, the
-- slope only turned, standing out on one half and falling short of the triangle on the other, which left blades of
-- floor standing in the hole. `rim` says which of the sides ab, bc and ca lie on the crack's rim: no wedge meets
-- another there, so none stands out past it, and the chunks cut from the cutters keep close to their cells
function layout.wedges(
  ax: number,
  az: number,
  bx: number,
  bz: number,
  cx: number,
  cz: number,
  rim: { boolean }?
): { { number } }
  const ab = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
  const ac = math.sqrt((cx - ax) ^ 2 + (cz - az) ^ 2)
  const bc = math.sqrt((cx - bx) ^ 2 + (cz - bz) ^ 2)
  -- which corner as given each of a, b and c is
  local ia, ib, ic = 1, 2, 3

  -- a is the corner across from the longest side, so the foot of the height from it splits that side
  if ab > ac and ab > bc then
    ax, az, cx, cz = cx, cz, ax, az
    ia, ic = ic, ia
  elseif ac > bc and ac > ab then
    ax, az, bx, bz = bx, bz, ax, az
    ia, ib = ib, ia
  end

  -- whether the side between two corners as given lies on the rim: 1 and 2 are ab, 2 and 3 bc, 3 and 1 ca
  const function onRim(i: number, j: number): boolean
    if rim == nil then
      return false
    end

    return rim[if i + j == 3 then 1 elseif i + j == 5 then 2 else 3]
  end

  const rimB, rimC = onRim(ia, ib), onRim(ia, ic)

  const long = math.sqrt((cx - bx) ^ 2 + (cz - bz) ^ 2)
  const ux, uz = (cx - bx) / long, (cz - bz) / long
  const along = (ax - bx) * ux + (az - bz) * uz
  const fx, fz = bx + ux * along, bz + uz * along
  const h = math.sqrt((ax - fx) ^ 2 + (az - fz) ^ 2)
  const out = {}

  if h < 1e-6 then
    return out
  end

  const hx, hz = (ax - fx) / h, (az - fz) / h
  const lb, lc = along, long - along
  const half = OVERLAP / 2
  -- the wedge that reaches back past the foot lifts its apex over the other's slope, out past the side ac for b's
  -- and ab for c's: the longer reaches, unless that side lies on the rim and the other does not
  const reachB = if rimB ~= rimC then not rimC else lb >= lc
  const rimLong = onRim(ib, ic)

  -- toward b and toward c from the foot, how far, whether this one reaches and whether its slope lies on the rim
  for _, side in { { -ux, -uz, lb, reachB, rimB }, { ux, uz, lc, not reachB, rimC } } do
    const sx, sz, l = side[1], side[2], side[3]

    if l < 1e-6 then
      continue
    end

    -- with p up the height and q along the long side from the foot, the grown wedge's slope is p / h + q / l = k,
    -- half the overlap out from the triangle's; its long side is half the overlap under the triangle's, and only one
    -- of the two reaches back past the foot, so the apex it lifts by reach * h / l rises about the overlap at most.
    -- the apex and the tip poke out past the triangle's corners by what these add up to there, held to POKE: the
    -- slope takes at most half of it, and the reach and the side under it what is left
    const want = half * math.sqrt(h * h + l * l) / (h * l)
    const grow = if side[5] then 0 else math.min(want, POKE / (2 * h), POKE / (2 * l))
    const reach = if side[4] then math.min(OVERLAP, (POKE - h * grow) * l / h) else 0
    const under = if rimLong then 0 else math.min(half, (POKE - l * grow) * h / l)
    const k = 1 + grow
    -- from the grown right-angle corner, up the height and along the long side
    const apex = h * (k + reach / l) + under
    const tip = l * (k + under / h) + reach
    const ox, oz = fx - sx * reach - hx * under, fz - sz * reach - hz * under

    table.insert(out, { ox, oz, ox + hx * apex, oz + hz * apex, ox + sx * tip, oz + sz * tip })
  end

  return out
end

-- the middle of a cell's outline
function layout.middle(cell: Cell): (number, number)
  local x, z = 0, 0

  for i, cx in cell.xs do
    x += cx
    z += cell.zs[i]
  end

  return x / #cell.xs, z / #cell.xs
end

-- whether triangles, each its three corners' x and z in turn, cover a cell: every corner and a point on each edge
-- every COVER_STEP studs, and a point every COVER_STEP studs across its inside, lies in one of them or within
-- COVER_SLACK of one, so a cell whose corners sit on their own edges is covered, and one reaching across a gap
-- between two, or round a hollow the triangles leave inside it, is not
const COVER_STEP = 0.25
const COVER_SLACK = 0.05

function layout.covered(triangles: { { number } }, xs: { number }, zs: { number }): boolean
  local x0, x1, z0, z1 = math.huge, -math.huge, math.huge, -math.huge

  for i, x in xs do
    x0, x1 = math.min(x0, x), math.max(x1, x)
    z0, z1 = math.min(z0, zs[i]), math.max(z1, zs[i])
  end

  -- each triangle near the cell as its three sides, each a corner, a unit direction and the turn its inside lies on
  const sides: { { number } } = {}

  for _, t in triangles do
    if
      math.max(t[1], t[3], t[5]) < x0 - COVER_SLACK
      or math.min(t[1], t[3], t[5]) > x1 + COVER_SLACK
      or math.max(t[2], t[4], t[6]) < z0 - COVER_SLACK
      or math.min(t[2], t[4], t[6]) > z1 + COVER_SLACK
    then
      continue
    end

    const turn = if (t[3] - t[1]) * (t[6] - t[2]) - (t[4] - t[2]) * (t[5] - t[1]) < 0 then -1 else 1
    const row = {}

    for k = 1, 5, 2 do
      const ax, az = t[k], t[k + 1]
      const ex, ez = t[(k + 1) % 6 + 1] - ax, t[(k + 2) % 6 + 1] - az
      const length = math.sqrt(ex * ex + ez * ez)

      if length < 1e-9 then
        table.clear(row)

        break
      end

      table.insert(row, ax)
      table.insert(row, az)
      table.insert(row, turn * ex / length)
      table.insert(row, turn * ez / length)
    end

    if #row == 12 then
      table.insert(sides, row)
    end
  end

  const function held(x: number, z: number): boolean
    for _, row in sides do
      if
        row[3] * (z - row[2]) - row[4] * (x - row[1]) >= -COVER_SLACK
        and row[7] * (z - row[6]) - row[8] * (x - row[5]) >= -COVER_SLACK
        and row[11] * (z - row[10]) - row[12] * (x - row[9]) >= -COVER_SLACK
      then
        return true
      end
    end

    return false
  end

  for i, x in xs do
    const z = zs[i]
    const nx, nz = xs[i % #xs + 1], zs[i % #xs + 1]
    const steps = math.max(math.ceil(math.sqrt((nx - x) ^ 2 + (nz - z) ^ 2) / COVER_STEP), 1)

    for k = 0, steps - 1 do
      if not held(x + (nx - x) * k / steps, z + (nz - z) * k / steps) then
        return false
      end
    end
  end

  for x = x0 + COVER_STEP / 2, x1, COVER_STEP do
    for z = z0 + COVER_STEP / 2, z1, COVER_STEP do
      if inside(xs, zs, x, z) and not held(x, z) then
        return false
      end
    end
  end

  return true
end

-- where `x`, `z` lies in the crack: how far along it the break has to run to reach it (0 at the hit, 1 at the far
-- end or the rim), how far across from its middle against the edge (`q`, 1 at the edge), which way is out (`ox`,
-- `oz`, a unit), and the share of Depth the crack goes down there
function layout.measure(shape: Shape, x: number, z: number): (number, number, number, number, number)
  const fissure = shape.fissure

  if fissure == nil then
    const r = math.sqrt(x * x + z * z)
    const q = r / shape.radius

    if r < 1e-9 then
      return q, q, 1, 0, 1
    end

    return q, q, x / r, z / r, 1
  end

  const dx, dz = fissure.dx, fissure.dz
  const length = fissure.length
  const s = x * dx + z * dz
  const n = z * dx - x * dz - off(fissure, s)
  const along = math.clamp(s / length, 0, 1)
  const half = (fissure.startWidth + (fissure.endWidth - fissure.startWidth) * along) / 2
  -- Depth is the depth at the wider end, so an end many times wider than the other never sinks many times deeper
  const scale = half / (math.max(fissure.startWidth, fissure.endWidth) / 2)
  -- past either end the crack closes round, about the end of the line
  const ends = if s < 0 then s elseif s > length then s - length else 0

  if ends ~= 0 then
    const d = math.sqrt(ends * ends + n * n)
    const ux, uz = ends / d, n / d

    return along, d / half, ux * dx - uz * dz, ux * dz + uz * dx, scale
  end

  const side = if n < 0 then -1 else 1

  return along, math.abs(n) / half, -side * dz, side * dx, scale
end

const function lumps(shape: Shape, x: number, z: number): number
  const size = shape.lumpSize
  const fine = size * 0.45

  return math.noise(x / size + shape.nx, z / size + shape.nz)
    + 0.5 * math.noise(x / fine + shape.nz, z / fine + shape.nx)
end

-- a fissure's surface as `layout.parts` splits it: down the middle line by its share of Depth, fading to flat at the
-- edge, its slopes read close either side, since the bent line has no simple slope of its own
const function trench(shape: Shape, x: number, z: number): (number, number, number, number, number, number)
  -- how far down the trench is at a point, as a share of Depth before the sign, and the share of their height the
  -- lumps take there: steepest at the middle line and flat at the rim, so the two sides tip down into the split
  -- between them. both follow the width there, so lumps as tall as the wider end's never crowd a narrow part
  const function at(px: number, pz: number): (number, number)
    const _, q, _, _, scale = layout.measure(shape, px, pz)

    if q >= 1 then
      return 0, 0
    end

    const fade = scale * (1 - q) * (1 - q)

    return fade, fade
  end

  -- the trench's own slope is read close, so the rim reads flat. the lumps' noise is read over STEP, as a crater's
  -- is, since math.noise works in single precision and a thousandth of a stud is under its step at the lumps'
  -- offsets; the two slopes are put together as the crater's are
  const h = 1e-3
  const sign = if shape.crater then -1 else 1
  const d, fade = at(x, z)
  const dx1, fx1 = at(x + h, z)
  const dx0, fx0 = at(x - h, z)
  const dz1, fz1 = at(x, z + h)
  const dz0, fz0 = at(x, z - h)
  const n = lumps(shape, x, z)
  const nx = (lumps(shape, x + STEP, z) - lumps(shape, x - STEP, z)) / (2 * STEP)
  const nz = (lumps(shape, x, z + STEP) - lumps(shape, x, z - STEP)) / (2 * STEP)
  const height = shape.lumpHeight

  return sign * d,
    sign * (dx1 - dx0) / (2 * h),
    sign * (dz1 - dz0) / (2 * h),
    height * n * fade,
    height * (nx * fade + n * (fx1 - fx0) / (2 * h)),
    height * (nz * fade + n * (fz1 - fz0) / (2 * h))
end

-- the surface the chunks sit on at `x`, `z`, split so a frame can mix in Depth and Roughness: the height is
-- `depth * b + roughness * l` and its slope `(depth * bx + roughness * lx, depth * bz + roughness * lz)`. the whole
-- depth at the hit, down for a crater and up for a rise, and nothing with no slope at the radius and past it, so the
-- outer chunks meet the floor flush
function layout.parts(shape: Shape, x: number, z: number): (number, number, number, number, number, number)
  if shape.fissure then
    return trench(shape, x, z)
  end

  const r = math.sqrt(x * x + z * z)
  const q = r / shape.radius

  if q >= 1 then
    return 0, 0, 0, 0, 0, 0
  end

  const fade = 1 - q * q * (3 - 2 * q)
  -- the fade's slope along the radius, and that along x and z
  const slope = -6 * q * (1 - q) / shape.radius
  const ux, uz = if r > 1e-9 then x / r else 0, if r > 1e-9 then z / r else 0
  const sign = if shape.crater then -1 else 1
  const n = lumps(shape, x, z)
  const nx = (lumps(shape, x + STEP, z) - lumps(shape, x - STEP, z)) / (2 * STEP)
  const nz = (lumps(shape, x, z + STEP) - lumps(shape, x, z - STEP)) / (2 * STEP)
  const height = shape.lumpHeight

  return sign * fade,
    sign * slope * ux,
    sign * slope * uz,
    height * n * fade,
    height * (nx * fade + n * slope * ux),
    height * (nz * fade + n * slope * uz)
end

-- the share of its turn a chunk sinking into a crater may take so its far corner, `reach` from its middle at
-- `height`, comes no higher than `cap` over the floor: a long slab turned by the lumps would stand its far end up
-- out of the ground like a blade. `angle` is the whole turn, tilt and roll together
function layout.lean(height: number, angle: number, reach: number, cap: number): number
  if height + reach * math.sin(math.min(angle, math.pi / 2)) <= cap then
    return 1
  end

  if height >= cap then
    return 0
  end

  return math.asin((cap - height) / reach) / angle
end

-- the share of its motion a chunk may play so that, all along its spring, its top's lowest corner stays over the
-- cut's bottom `thick` studs down, its bottom's highest corner under the floor's top, and its bottom's lowest corner
-- over the floor's underside `floor` studs down: nothing under it ever shows, and nothing hangs out under a floor in
-- the air. `height` is where its middle goes, `angle` how far it turns (tilt and roll together), `reach` its
-- farthest corner from its middle, `jolt` how far it jumps up as the wave lands
function layout.hold(height: number, angle: number, reach: number, jolt: number, thick: number, floor: number): number
  if thick < 2 * CLEAR then
    return 0
  end

  -- the rise and the lean grow together with the spring, so a lean can outrun an early rise
  const function fits(s: number): boolean
    for i = 0, SAMPLES do
      const p = layout.OVERSHOOT * i / SAMPLES
      const shift = p * s * height
      const lean = reach * math.sin(math.min(angle * s * p, math.pi / 2))
      const low = shift - lean
      const high = -thick + shift + lean + jolt * s

      if low < -thick + CLEAR or high > -CLEAR or low - thick < -floor + CLEAR then
        return false
      end
    end

    return true
  end

  if fits(1) then
    return 1
  end

  local lo, hi = 0, 1

  for _ = 1, 20 do
    const mid = (lo + hi) / 2

    if fits(mid) then
      lo = mid
    else
      hi = mid
    end
  end

  return lo
end

-- how thick a floor's chunks are cut: what they need, but never through the floor. a crater's chunks sink, and
-- they may sink no further than they are thick nor out under the floor, so they take at most half of it. a rise's
-- lift, but a chunk tipping up drops its other edge, so it leaves a quarter of the floor under it for that
function layout.thickness(floorThick: number, need: number, crater: boolean): number
  const most = if crater then floorThick / 2 else floorThick * 0.75

  return math.max(math.min(need, most), 0)
end

return layout
