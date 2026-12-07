const mask = require("@batteries/shared/crack/mask")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

const CELL = 0.15

type Capsule = { ax: number, ay: number, bx: number, by: number, w: number }

const function distance(capsules: { Capsule }, x: number, y: number): number
  local best = math.huge

  for _, c in capsules do
    const abx, aby = c.bx - c.ax, c.by - c.ay
    const ll = abx * abx + aby * aby
    const f = if ll > 1e-12 then math.clamp(((x - c.ax) * abx + (y - c.ay) * aby) / ll, 0, 1) else 0
    const qx, qy = x - c.ax - abx * f, y - c.ay - aby * f

    best = math.min(best, math.sqrt(qx * qx + qy * qy) - c.w / 2)
  end

  return best
end

const function gridOf(capsules: { Capsule }, extent: number): mask.Grid
  const origin = -(extent + 2)
  const n = math.ceil(2 * (extent + 2) / CELL)
  const sd = table.create((n + 1) * (n + 1))

  for j = 0, n do
    for i = 0, n do
      sd[j * (n + 1) + i + 1] = distance(capsules, origin + i * CELL, origin + j * CELL)
    end
  end

  return { n = n, origin = origin, cell = CELL, sd = sd }
end

-- how many triangles cover each point of a lattice over [-half, half], offset off the grid's own nodes
const function coverage(mesh: mask.Mesh, half: number, step: number): ({ number }, number, number)
  const side = math.floor(2 * half / step)
  const offset = 0.0137
  const counts = table.create(side * side, 0)
  const xs, ys, tris = mesh.xs, mesh.ys, mesh.tris

  for t = 1, #tris, 3 do
    const a, b, c = tris[t], tris[t + 1], tris[t + 2]
    const ax, ay, bx, by, cx, cy = xs[a], ys[a], xs[b], ys[b], xs[c], ys[c]
    const i0 = math.max(0, math.ceil((math.min(ax, bx, cx) + half - offset) / step))
    const i1 = math.min(side - 1, math.floor((math.max(ax, bx, cx) + half - offset) / step))
    const j0 = math.max(0, math.ceil((math.min(ay, by, cy) + half - offset) / step))
    const j1 = math.min(side - 1, math.floor((math.max(ay, by, cy) + half - offset) / step))

    for j = j0, j1 do
      const py = -half + offset + j * step

      for i = i0, i1 do
        const px = -half + offset + i * step
        const d1 = (bx - ax) * (py - ay) - (by - ay) * (px - ax)
        const d2 = (cx - bx) * (py - by) - (cy - by) * (px - bx)
        const d3 = (ax - cx) * (py - cy) - (ay - cy) * (px - cx)

        if d1 >= 0 and d2 >= 0 and d3 >= 0 then
          counts[j * side + i + 1] += 1
        end
      end
    end
  end

  return counts, side, offset
end

-- lattice points clear of the slits that no triangle covers, points two triangles cover, and points inside a slit
-- that any triangle covers; points within `margin` of an outline may go either way, since it is traced and simplified
const function mistakes(
  capsules: { Capsule },
  mesh: mask.Mesh,
  half: number,
  step: number,
  margin: number
): (number, number, number)
  const counts, side, offset = coverage(mesh, half, step)
  local gaps, overlaps, covered = 0, 0, 0

  for j = 0, side - 1 do
    for i = 0, side - 1 do
      const d = distance(capsules, -half + offset + i * step, -half + offset + j * step)
      const count = counts[j * side + i + 1]

      if count > 1 then
        overlaps += 1
      end

      if d > margin and count == 0 then
        gaps += 1
      elseif d < -margin and count > 0 then
        covered += 1
      end
    end
  end

  return gaps, overlaps, covered
end

const function counterclockwise(mesh: mask.Mesh): boolean
  const xs, ys, tris = mesh.xs, mesh.ys, mesh.tris

  for t = 1, #tris, 3 do
    const a, b, c = tris[t], tris[t + 1], tris[t + 2]

    if (xs[b] - xs[a]) * (ys[c] - ys[a]) - (ys[b] - ys[a]) * (xs[c] - xs[a]) < 0 then
      return false
    end
  end

  return true
end

-- a hub with rays, a ring of links closing a plate, a crack inside that plate, and a crack on its own
const LAYOUT: { Capsule } = {
  { ax = 0, ay = 0, bx = 9, by = 1, w = 1.2 },
  { ax = 0, ay = 0, bx = -7, by = 6, w = 1 },
  { ax = 0, ay = 0, bx = -2, by = -9, w = 0.8 },
  { ax = 9, ay = 1, bx = 11, by = 4, w = 0.3 },
  { ax = 4, ay = 0.5, bx = 4, by = 6, w = 0.4 },
  { ax = 4, ay = 6, bx = -3, by = 6, w = 0.4 },
  { ax = -3, ay = 6, bx = -3.5, by = 3, w = 0.4 },
  { ax = 1, ay = 3, bx = 2, by = 4, w = 0.3 },
  { ax = 6, ay = -6, bx = 9, by = -8, w = 0.5 },
}

const function random(seed: number): () -> number
  local state = seed

  return function()
    state = (state * 1103515245 + 12345) % 2147483648

    return state / 2147483648
  end
end

const function network(seed: number): { Capsule }
  const next = random(seed)
  const capsules = {}

  for _ = 1, 6 do
    local x, y = 0, 0
    local angle = next() * 2 * math.pi
    local w = 1 + next()

    for _ = 1, 8 do
      angle += (next() - 0.5) * 1.2

      const nx, ny = x + math.cos(angle) * 1.6, y + math.sin(angle) * 1.6

      table.insert(capsules, { ax = x, ay = y, bx = nx, by = ny, w = w })
      x, y, w = nx, ny, math.max(0.3, w * 0.8)
    end
  end

  return capsules
end

describe("mask", function()
  test("covers the plane outside the slits once and leaves every slit open", function()
    const grid = gridOf(LAYOUT, 12)
    const mesh = mask.polygons(grid, 16)

    expect(mesh ~= nil).toBe(true)

    const gaps, overlaps, covered = mistakes(LAYOUT, mesh :: mask.Mesh, 16, 0.07, 0.08)

    expect(gaps).toBe(0)
    expect(overlaps).toBe(0)
    expect(covered).toBe(0)
    expect(counterclockwise(mesh :: mask.Mesh)).toBe(true)
  end)

  -- a saddle cell's fan can overlap itself there, which an invisible mask does not mind
  test("the cell by cell fallback covers the same plane", function()
    const grid = gridOf(LAYOUT, 12)
    const mesh = mask.cells(grid, 16)
    const gaps, _, covered = mistakes(LAYOUT, mesh, 16, 0.07, 0.08)

    expect(gaps).toBe(0)
    expect(covered).toBe(0)
    expect(counterclockwise(mesh)).toBe(true)
  end)

  test("random networks clip without falling back and leave no gap", function()
    for seed = 1, 12 do
      const capsules = network(seed)
      const grid = gridOf(capsules, 16)
      const mesh = mask.polygons(grid, 19)

      expect(mesh ~= nil).toBe(true)

      if mesh then
        const gaps, overlaps, covered = mistakes(capsules, mesh, 19, 0.11, 0.08)

        expect(gaps + overlaps + covered).toBe(0)
      end
    end
  end)
end)
