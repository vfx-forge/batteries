--!native
const mask = {}

-- how far a simplified outline may stray from the traced one, in base units
const TOLERANCE = 0.03

export type Grid = { n: number, origin: number, cell: number, sd: { number } }

-- a flat mesh: vertex k at (xs[k], ys[k]), triangle t is tris[3t - 2], tris[3t - 1], tris[3t], each counterclockwise
export type Mesh = { xs: { number }, ys: { number }, tris: { number } }

-- the cells' crossings as segments between grid edges, by corner case; corners 0 (i, j), 1 (i + 1, j), 2 (i + 1, j + 1),
-- 3 (i, j + 1) and edges 0 bottom, 1 right, 2 top, 3 left
const CASES: { [number]: { number } } = {
  [1] = { 3, 0 },
  [2] = { 0, 1 },
  [3] = { 3, 1 },
  [4] = { 1, 2 },
  [6] = { 0, 2 },
  [7] = { 3, 2 },
  [8] = { 2, 3 },
  [9] = { 0, 2 },
  [11] = { 1, 2 },
  [12] = { 1, 3 },
  [13] = { 0, 1 },
  [14] = { 3, 0 },
}

const function area2(ax: number, ay: number, bx: number, by: number, cx: number, cy: number): number
  return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
end

-- bilinear signed distance; outside the grid everything is far from a slit
function mask.sample(grid: Grid, x: number, y: number): number
  const cell = grid.cell
  const u, v = (x - grid.origin) / cell, (y - grid.origin) / cell
  const i, j = math.floor(u), math.floor(v)

  if i < 0 or j < 0 or i >= grid.n or j >= grid.n then
    return 4 * cell
  end

  const fx, fy = u - i, v - j
  const row = grid.n + 1
  const k = j * row + i + 1
  const sd = grid.sd

  return (sd[k] * (1 - fx) + sd[k + 1] * fx) * (1 - fy) + (sd[k + row] * (1 - fx) + sd[k + row + 1] * fx) * fy
end

-- every outline where the distance crosses 0, as flat x, y lists; each crossing joins exactly two segments, so
-- walking them closes loops. a saddle cell takes its middle's sign
function mask.trace(grid: Grid): { { number } }
  const n, origin, cell, sd = grid.n, grid.origin, grid.cell, grid.sd
  const row = n + 1
  const px, py, linkA, linkB = {}, {}, {}, {}
  const order = {}

  const function edgeKey(i: number, j: number, e: number): number
    if e == 0 then
      return (j * row + i) * 2
    elseif e == 2 then
      return ((j + 1) * row + i) * 2
    elseif e == 3 then
      return (j * row + i) * 2 + 1
    end

    return (j * row + i + 1) * 2 + 1
  end

  const function point(key: number)
    if px[key] ~= nil then
      return
    end

    const node = key // 2
    const i, j = node % row, node // row
    const s0 = sd[node + 1]
    const s1 = if key % 2 == 0 then sd[node + 2] else sd[node + row + 1]
    const f = s0 / (s0 - s1)

    if key % 2 == 0 then
      px[key], py[key] = origin + (i + f) * cell, origin + j * cell
    else
      px[key], py[key] = origin + i * cell, origin + (j + f) * cell
    end

    table.insert(order, key)
  end

  const function link(a: number, b: number)
    if linkA[a] == nil then
      linkA[a] = b
    else
      linkB[a] = b
    end
  end

  const function join(i: number, j: number, e1: number, e2: number)
    const a, b = edgeKey(i, j, e1), edgeKey(i, j, e2)

    point(a)
    point(b)
    link(a, b)
    link(b, a)
  end

  for j = 0, n - 1 do
    for i = 0, n - 1 do
      const k = j * row + i + 1
      const v0, v1, v2, v3 = sd[k], sd[k + 1], sd[k + row + 1], sd[k + row]
      const case = (if v0 < 0 then 1 else 0)
        + (if v1 < 0 then 2 else 0)
        + (if v2 < 0 then 4 else 0)
        + (if v3 < 0 then 8 else 0)

      if case == 5 or case == 10 then
        const middleIn = v0 + v1 + v2 + v3 < 0

        if (case == 5) == middleIn then
          join(i, j, 0, 1)
          join(i, j, 2, 3)
        else
          join(i, j, 3, 0)
          join(i, j, 1, 2)
        end
      else
        const segment = CASES[case]

        if segment then
          join(i, j, segment[1], segment[2])
        end
      end
    end
  end

  const loops = {}
  const seen = {}

  for _, start in order do
    if seen[start] then
      continue
    end

    const loop = {}
    local prev, cur = nil, start

    while cur ~= nil and not seen[cur] do
      seen[cur] = true
      table.insert(loop, px[cur])
      table.insert(loop, py[cur])

      const nextKey = if linkA[cur] ~= prev and not seen[linkA[cur]] then linkA[cur] else linkB[cur]

      prev, cur = cur, nextKey
    end

    if #loop >= 6 then
      table.insert(loops, loop)
    end
  end

  return loops
end

function mask.area(loop: { number }): number
  const count = #loop
  local sum = 0

  for k = 1, count, 2 do
    const l = if k + 2 > count then 1 else k + 2

    sum += loop[k] * loop[l + 1] - loop[l] * loop[k + 1]
  end

  return sum / 2
end

-- the loop turned so the slit lies on its left (an outer rim runs counterclockwise, a plate the slits enclose
-- clockwise), voting over a few of its edges
function mask.orient(grid: Grid, loop: { number }): { number }
  const count = #loop // 2
  const stride = math.max(1, count // 9)
  const offset = grid.cell * 0.5
  local votes = 0

  for k = 1, count, stride do
    const l = k % count + 1
    const ax, ay = loop[2 * k - 1], loop[2 * k]
    const bx, by = loop[2 * l - 1], loop[2 * l]
    const dx, dy = bx - ax, by - ay
    const length = math.sqrt(dx * dx + dy * dy)

    if length > 1e-6 then
      const s = mask.sample(grid, (ax + bx) / 2 - dy / length * offset, (ay + by) / 2 + dx / length * offset)

      votes += if s < 0 then 1 else -1
    end
  end

  if votes >= 0 then
    return loop
  end

  return mask.reversed(loop)
end

function mask.reversed(loop: { number }): { number }
  const count = #loop // 2
  const out = table.create(2 * count)

  for k = count, 1, -1 do
    table.insert(out, loop[2 * k - 1])
    table.insert(out, loop[2 * k])
  end

  return out
end

-- douglas peucker on a closed loop
function mask.simplify(loop: { number }, tolerance: number): { number }
  const count = #loop // 2

  if count <= 4 then
    return loop
  end

  const keep = table.create(count, false)
  local far, farD = 1, -1

  for k = 2, count do
    const dx, dy = loop[2 * k - 1] - loop[1], loop[2 * k] - loop[2]
    const d = dx * dx + dy * dy

    if d > farD then
      far, farD = k, d
    end
  end

  keep[1], keep[far] = true, true

  const stack = { 1, far, far, count + 1 }

  while #stack > 0 do
    const i1 = table.remove(stack) :: number
    const i0 = table.remove(stack) :: number
    const a, b = (i0 - 1) % count + 1, (i1 - 1) % count + 1
    const ax, ay = loop[2 * a - 1], loop[2 * a]
    const abx, aby = loop[2 * b - 1] - ax, loop[2 * b] - ay
    const length = math.sqrt(abx * abx + aby * aby)
    local worst, worstD = nil, tolerance

    for i = i0 + 1, i1 - 1 do
      const p = (i - 1) % count + 1
      const qx, qy = loop[2 * p - 1] - ax, loop[2 * p] - ay
      const d = if length > 1e-9 then math.abs(abx * qy - aby * qx) / length else math.sqrt(qx * qx + qy * qy)

      if d > worstD then
        worst, worstD = i, d
      end
    end

    if worst then
      keep[(worst - 1) % count + 1] = true
      table.insert(stack, i0)
      table.insert(stack, worst)
      table.insert(stack, worst)
      table.insert(stack, i1)
    end
  end

  const out = {}

  for k = 1, count do
    if keep[k] then
      table.insert(out, loop[2 * k - 1])
      table.insert(out, loop[2 * k])
    end
  end

  return out
end

function mask.contains(loop: { number }, x: number, y: number): boolean
  const count = #loop // 2
  local inside = false
  local j = count

  for i = 1, count do
    const xi, yi = loop[2 * i - 1], loop[2 * i]
    const xj, yj = loop[2 * j - 1], loop[2 * j]

    if (yi > y) ~= (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi then
      inside = not inside
    end

    j = i
  end

  return inside
end

-- ear clipping of one counterclockwise outline with clockwise holes into mesh, the holes bridged in from their
-- leftmost points (eberly's construction); false when no ear is left to cut, which a self touching outline can cause
const function clip(outline: { number }, holes: { { number } }, mesh: Mesh): boolean
  const xs, ys, tris = mesh.xs, mesh.ys, mesh.tris
  const vid, nextOf, prevOf, removed = {}, {}, {}, {}
  local nodes = 0

  const function ring(loop: { number }): number
    const first = nodes + 1

    for k = 1, #loop, 2 do
      table.insert(xs, loop[k])
      table.insert(ys, loop[k + 1])
      nodes += 1
      vid[nodes] = #xs
      prevOf[nodes] = nodes - 1
      nextOf[nodes] = nodes + 1
    end

    prevOf[first] = nodes
    nextOf[nodes] = first

    return first
  end

  const function x(node: number): number
    return xs[vid[node]]
  end

  const function y(node: number): number
    return ys[vid[node]]
  end

  const function turn(a: number, b: number, c: number): number
    return area2(x(a), y(a), x(b), y(b), x(c), y(c))
  end

  const function locallyInside(a: number, b: number): boolean
    const p, n = prevOf[a], nextOf[a]

    if turn(p, a, n) >= 0 then
      return turn(a, n, b) >= 0 and turn(p, a, b) >= 0
    end

    return turn(a, n, b) >= 0 or turn(p, a, b) >= 0
  end

  const function inTriangle(
    ax: number,
    ay: number,
    bx: number,
    by: number,
    cx: number,
    cy: number,
    qx: number,
    qy: number
  ): boolean
    const d1 = area2(ax, ay, bx, by, qx, qy)
    const d2 = area2(bx, by, cx, cy, qx, qy)
    const d3 = area2(cx, cy, ax, ay, qx, qy)

    return not ((d1 < 0 or d2 < 0 or d3 < 0) and (d1 > 0 or d2 > 0 or d3 > 0))
  end

  const function split(a: number, b: number)
    const an, bp = nextOf[a], prevOf[b]

    nodes += 1
    const a2 = nodes
    nodes += 1
    const b2 = nodes

    vid[a2], vid[b2] = vid[a], vid[b]
    nextOf[a], prevOf[b] = b, a
    nextOf[a2], prevOf[an] = an, a2
    nextOf[b2], prevOf[a2] = a2, b2
    nextOf[bp], prevOf[b2] = b2, bp
  end

  const outer = ring(outline)
  const starts = {}

  for _, hole in holes do
    const first = ring(hole)
    local left = first
    local node = nextOf[first]

    while node ~= first do
      if x(node) < x(left) or (x(node) == x(left) and y(node) < y(left)) then
        left = node
      end

      node = nextOf[node]
    end

    table.insert(starts, left)
  end

  table.sort(starts, function(a: number, b: number)
    return x(a) < x(b)
  end)

  for _, h in starts do
    const hx, hy = x(h), y(h)
    local qx, m = -math.huge, nil
    local p = outer

    repeat
      const q = nextOf[p]
      const pyv, qyv = y(p), y(q)

      if hy <= pyv and hy >= qyv and pyv ~= qyv then
        const crossX = x(p) + (hy - pyv) * (x(q) - x(p)) / (qyv - pyv)

        if crossX <= hx and crossX > qx then
          qx = crossX
          m = if x(p) < x(q) then p else q
        end
      end

      p = q
    until p == outer

    if m == nil then
      return false
    end

    const mx, my = x(m), y(m)
    const stop = m
    local tanMin = math.huge

    p = m

    repeat
      const px, pyv = x(p), y(p)

      if hx >= px and px >= mx and hx ~= px then
        const ax = if hy < my then hx else qx
        const cx = if hy < my then qx else hx

        if inTriangle(ax, hy, mx, my, cx, hy, px, pyv) then
          const tan = math.abs(hy - pyv) / (hx - px)

          if locallyInside(p, h) and (tan < tanMin or (tan == tanMin and px > x(m))) then
            m, tanMin = p, tan
          end
        end
      end

      p = nextOf[p]
    until p == stop

    split(m, h)
  end

  local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge

  for node = 1, nodes do
    minX, maxX = math.min(minX, x(node)), math.max(maxX, x(node))
    minY, maxY = math.min(minY, y(node)), math.max(maxY, y(node))
  end

  -- a bucket grid of the nodes, so an ear only tests the nodes near it
  const side = math.max(1, math.ceil(math.sqrt(nodes) / 2))
  const sizeX, sizeY = math.max(maxX - minX, 1e-9) / side, math.max(maxY - minY, 1e-9) / side
  const buckets = table.create(side * side)

  for b = 1, side * side do
    buckets[b] = {}
  end

  const function bucketOf(px: number, py: number): (number, number)
    return math.clamp(math.floor((px - minX) / sizeX), 0, side - 1),
      math.clamp(math.floor((py - minY) / sizeY), 0, side - 1)
  end

  for node = 1, nodes do
    const bi, bj = bucketOf(x(node), y(node))

    table.insert(buckets[bj * side + bi + 1], node)
  end

  const function isEar(b: number): boolean
    const a, c = prevOf[b], nextOf[b]
    const ax, ay, bx, by, cx, cy = x(a), y(a), x(b), y(b), x(c), y(c)

    if area2(ax, ay, bx, by, cx, cy) <= 0 then
      return false
    end

    const i0, j0 = bucketOf(math.min(ax, bx, cx), math.min(ay, by, cy))
    const i1, j1 = bucketOf(math.max(ax, bx, cx), math.max(ay, by, cy))

    for bj = j0, j1 do
      for bi = i0, i1 do
        for _, p in buckets[bj * side + bi + 1] do
          if removed[p] or p == a or p == b or p == c then
            continue
          end

          const px, py = x(p), y(p)

          if (px == ax and py == ay) or (px == bx and py == by) or (px == cx and py == cy) then
            continue
          end

          if inTriangle(ax, ay, bx, by, cx, cy, px, py) and turn(prevOf[p], p, nextOf[p]) <= 0 then
            return false
          end
        end
      end
    end

    return true
  end

  const function cut(b: number)
    const a, c = prevOf[b], nextOf[b]

    table.insert(tris, vid[a])
    table.insert(tris, vid[b])
    table.insert(tris, vid[c])
    nextOf[a], prevOf[c] = c, a
    removed[b] = true
  end

  -- points a cut left in line with their neighbors, or on top of one, would stop every ear around them
  const function filter(start: number): number
    local node, stop = start, start
    local again = false

    repeat
      const a, c = prevOf[node], nextOf[node]

      again = false

      if a ~= c and (turn(a, node, c) == 0 or (x(node) == x(c) and y(node) == y(c))) then
        nextOf[a], prevOf[c] = c, a
        removed[node] = true
        node, stop = a, a

        if prevOf[a] == nextOf[a] then
          break
        end

        again = true
      else
        node = c
      end
    until not again and node == stop

    return node
  end

  local ear = outer
  local stop = ear
  local filtered = false

  while prevOf[ear] ~= nextOf[ear] do
    const c = nextOf[ear]

    if isEar(ear) then
      cut(ear)
      ear = nextOf[c]
      stop = ear
      filtered = false
    else
      ear = c

      if ear == stop then
        if filtered then
          return false
        end

        ear = filter(ear)
        stop = ear
        filtered = true
      end
    end
  end

  return true
end

-- the plane over the window outside every slit: the square of half width `half` with the slits' rims as holes, and
-- each plate the slits enclose, those smaller than `minPlate` left open; nil when the outlines cannot be clipped
function mask.polygons(grid: Grid, half: number, minPlate: number?): Mesh?
  const reach = math.max(half, -grid.origin, grid.origin + grid.n * grid.cell) + grid.cell
  const rims, plates = {}, {}

  for _, loop in mask.trace(grid) do
    const simple = mask.simplify(mask.orient(grid, loop), TOLERANCE)

    if #simple < 6 then
      continue
    end

    const area = mask.area(simple)

    if area > 0 then
      table.insert(rims, simple)
    elseif -area >= (minPlate or 0) and area < 0 then
      table.insert(plates, { loop = simple, area = -area, holes = {} })
    end
  end

  const frame = { -reach, -reach, reach, -reach, reach, reach, -reach, reach }
  const top = {}

  -- a rim belongs to the smallest plate around it, or to the frame
  for _, rim in rims do
    local owner, ownerArea = nil, math.huge

    for _, plate in plates do
      if plate.area < ownerArea and mask.contains(plate.loop, rim[1], rim[2]) then
        owner, ownerArea = plate, plate.area
      end
    end

    table.insert(if owner then owner.holes else top, mask.reversed(rim))
  end

  const mesh: Mesh = { xs = {}, ys = {}, tris = {} }

  if not clip(frame, top, mesh) then
    return nil
  end

  for _, plate in plates do
    if not clip(mask.reversed(plate.loop), plate.holes, mesh) then
      return nil
    end
  end

  return mesh
end

-- the same plane cell by cell: the plates' part of every grid cell, whole cells merged into rectangles, and the
-- frame out to `half`. slower and many times the triangles, but it cannot fail
function mask.cells(grid: Grid, half: number): Mesh
  const n, origin, cell, sd = grid.n, grid.origin, grid.cell, grid.sd
  const row = n + 1
  const mesh: Mesh = { xs = {}, ys = {}, tris = {} }
  const xs, ys, tris = mesh.xs, mesh.ys, mesh.tris
  const nodeIds, edgeIds = {}, {}

  const function vertex(px: number, py: number): number
    table.insert(xs, px)
    table.insert(ys, py)

    return #xs
  end

  const function node(i: number, j: number): number
    const key = j * row + i
    local id = nodeIds[key]

    if id == nil then
      id = vertex(origin + i * cell, origin + j * cell)
      nodeIds[key] = id
    end

    return id
  end

  -- the crossing on the grid edge from node (i, j) along x (along y when `up`)
  const function crossing(i: number, j: number, up: boolean): number
    const key = (j * row + i) * 2 + (if up then 1 else 0)
    local id = edgeIds[key]

    if id == nil then
      const s0 = sd[j * row + i + 1]
      const s1 = if up then sd[(j + 1) * row + i + 1] else sd[j * row + i + 2]
      const f = s0 / (s0 - s1)

      id = if up
        then vertex(origin + i * cell, origin + (j + f) * cell)
        else vertex(origin + (i + f) * cell, origin + j * cell)
      edgeIds[key] = id
    end

    return id
  end

  const function fan(points: { number })
    for k = 2, #points - 1 do
      table.insert(tris, points[1])
      table.insert(tris, points[k])
      table.insert(tris, points[k + 1])
    end
  end

  const function rect(x0: number, y0: number, x1: number, y1: number)
    fan({ vertex(x0, y0), vertex(x1, y0), vertex(x1, y1), vertex(x0, y1) })
  end

  const function value(i: number, j: number): number
    return sd[j * row + i + 1]
  end

  -- corners counterclockwise; edge k runs from corner k to corner k + 1
  const CORNERS = { { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 1 } }

  const function edgePoint(i: number, j: number, k: number): number
    if k == 1 then
      return crossing(i, j, false)
    elseif k == 2 then
      return crossing(i + 1, j, true)
    elseif k == 3 then
      return crossing(i, j + 1, false)
    end

    return crossing(i, j, true)
  end

  const function partial(i: number, j: number, outside: { boolean })
    const diagonal = outside[1] == outside[3] and outside[2] == outside[4] and outside[1] ~= outside[2]
    const middleIn = value(i, j) + value(i + 1, j) + value(i + 1, j + 1) + value(i, j + 1) < 0

    if diagonal and middleIn then
      for k = 1, 4 do
        if outside[k] then
          const c = CORNERS[k]

          fan({ node(i + c[1], j + c[2]), edgePoint(i, j, k), edgePoint(i, j, (k + 2) % 4 + 1) })
        end
      end

      return
    end

    const points = {}

    for k = 1, 4 do
      if outside[k] then
        const c = CORNERS[k]

        table.insert(points, node(i + c[1], j + c[2]))
      end

      if outside[k] ~= outside[k % 4 + 1] then
        table.insert(points, edgePoint(i, j, k))
      end
    end

    if #points >= 3 then
      fan(points)
    end
  end

  -- whole plate cells run along each row; a run repeated on the next row grows the same rectangle
  const open = {}

  for j = 0, n - 1 do
    const runs = {}
    local i = 0

    while i < n do
      const outside = { value(i, j) >= 0, value(i + 1, j) >= 0, value(i + 1, j + 1) >= 0, value(i, j + 1) >= 0 }

      if outside[1] and outside[2] and outside[3] and outside[4] then
        const start = i

        while
          i < n
          and value(i, j) >= 0
          and value(i + 1, j) >= 0
          and value(i + 1, j + 1) >= 0
          and value(i, j + 1) >= 0
        do
          i += 1
        end

        runs[start * 100000 + i] = true
      else
        if outside[1] or outside[2] or outside[3] or outside[4] then
          partial(i, j, outside)
        end

        i += 1
      end
    end

    for key, j0 in open do
      if not runs[key] then
        rect(origin + (key // 100000) * cell, origin + j0 * cell, origin + (key % 100000) * cell, origin + j * cell)
        open[key] = nil
      end
    end

    for key in runs do
      if not open[key] then
        open[key] = j
      end
    end
  end

  for key, j0 in open do
    rect(origin + (key // 100000) * cell, origin + j0 * cell, origin + (key % 100000) * cell, origin + n * cell)
  end

  const lo, hi = origin, origin + n * cell
  const far = math.max(half, -lo, hi)

  rect(-far, -far, lo, far)
  rect(hi, -far, far, far)
  rect(lo, -far, hi, lo)
  rect(lo, hi, hi, far)

  return mesh
end

function mask.build(grid: Grid, half: number, minPlate: number?): Mesh
  return mask.polygons(grid, half, minPlate) or mask.cells(grid, half)
end

return mask
