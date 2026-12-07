const layout = require("@batteries/ground_crack/layout")
const surface = require("@batteries/ground_crack/surface")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

-- a small seeded generator standing in for Random, which lune lacks
const function generator(seed: number): (lo: number, hi: number) -> number
  local state = seed

  return function(lo: number, hi: number): number
    state = (state * 1103515245 + 12345) % 2147483648

    return lo + (hi - lo) * state / 2147483648
  end
end

const function shape(crater: boolean, radius: number): layout.Shape
  return { crater = crater, radius = radius, lumpSize = 5, lumpHeight = 1.6, nx = 3.7, nz = 11.2 }
end

describe("layout.seeds", function()
  test("lays out the same seeds for the same generator", function()
    expect(layout.seeds(generator(7), 15, 1)).toEqual(layout.seeds(generator(7), 15, 1))
  end)

  test("keeps every seed apart and inside the sampled square", function()
    for _, radius in { 4, 15, 40 } do
      const seeds = layout.seeds(generator(3), radius, 1)
      const half = 1.6 * radius

      expect(#seeds > 10).toBe(true)

      for i, a in seeds do
        expect(math.abs(a.x) < half and math.abs(a.z) < half).toBe(true)

        for j = i + 1, #seeds do
          const b = seeds[j]

          expect(math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) >= 0.35).toBe(true)
        end
      end
    end
  end)
end)

describe("layout.fissureSeeds", function()
  const function trench(wobble: number, dx: number, dz: number): layout.Shape
    return {
      crater = true,
      radius = 15,
      lumpSize = 5,
      lumpHeight = 1.6,
      nx = 3.7,
      nz = 11.2,
      fissure = {
        length = 30,
        startWidth = 8,
        endWidth = 3,
        dx = dx,
        dz = dz,
        wobble = wobble,
        wave = 10,
        phase = 0.37,
      },
    }
  end

  test("lays out the same seeds for the same generator", function()
    const s = trench(2.4, 0.6, 0.8)

    expect(layout.fissureSeeds(generator(7), s, 1)).toEqual(layout.fissureSeeds(generator(7), s, 1))
  end)

  test("keeps every seed apart and inside the crack's square", function()
    for _, chunk in { 0.5, 1, 2 } do
      const s = trench(2.4, 0.6, -0.8)
      const seeds = layout.fissureSeeds(generator(3), s, chunk)
      const half = layout.reach(s)

      expect(#seeds > 10).toBe(true)

      for i, a in seeds do
        expect(math.abs(a.x) < half and math.abs(a.z) < half).toBe(true)

        for j = i + 1, #seeds do
          const b = seeds[j]

          expect(math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) >= 0.35).toBe(true)
        end
      end
    end
  end)

  test("stretches the spacing along the line", function()
    -- a straight line along x, so a seed's across is its z
    for _, chunk in { 0.5, 1, 2 } do
      const seeds = layout.fissureSeeds(generator(9), trench(0, 1, 0), chunk)
      const unit = 0.2 * chunk * 0.9

      for i = 4, #seeds do
        const p = seeds[i]
        const spacing = unit * (layout.FISSURE_LIFT + math.abs(p.z))

        for j = 1, i - 1 do
          const q = seeds[j]
          const along = (p.x - q.x) / layout.ALONG
          const across = p.z - q.z

          expect(along * along + across * across >= spacing * spacing - 1e-9).toBe(true)
        end
      end
    end
  end)

  const function sized(length: number, startWidth: number, endWidth: number): layout.Shape
    const s = trench(0.08 * length, 0.6, 0.8)
    const f = s.fissure :: layout.Fissure

    f.length, f.startWidth, f.endWidth, f.wave = length, startWidth, endWidth, math.max(length / 3, 4)

    return s
  end

  const function moved(s: layout.Shape, chunk: number, seed: number): ({ layout.Cell }, { boolean }, number)
    const half = layout.reach(s)
    const cells = layout.cells(layout.fissureSeeds(generator(seed), s, chunk), half)
    const moving = {}
    local count = 0

    for i, cell in cells do
      moving[i] = layout.moving(cell, s, half, function()
        return true
      end, 0.3)

      if moving[i] then
        count += 1
      end
    end

    return cells, moving, count
  end

  test("breaks every cell inside a long narrow fissure, out to its tip", function()
    for _, size in { { 120, 1, 1 }, { 120, 1, 0.5 }, { 120, 4, 2 }, { 60, 1, 0.5 }, { 4, 40, 3 } } do
      const s = sized(size[1], size[2], size[3])
      const cells, moving = moved(s, 1, 2)

      for i, cell in cells do
        if select(2, layout.measure(s, cell.sx, cell.sz)) < 1 then
          expect(moving[i]).toBe(true)
        end
      end
    end
  end)

  test("splits down the middle line at any width and chunk size", function()
    for _, width in { 1, 2, 4, 8 } do
      for _, chunk in { 0.5, 1, 2 } do
        const s = sized(30, width, width / 2)
        const f = s.fissure :: layout.Fissure
        const cells, moving, count = moved(s, chunk, 4)
        local crossing = 0

        for i, cell in cells do
          if not moving[i] then
            continue
          end

          -- how far the cell reaches either side of the middle line: a sliver past it is the bend's, not a crossing
          local left, right = 0, 0

          for j, x in cell.xs do
            const along, q, ox, oz = layout.measure(s, x, cell.zs[j])
            const n = q * (f.startWidth + (f.endWidth - f.startWidth) * along) / 2

            if ox * -f.dz + oz * f.dx < 0 then
              left = math.max(left, n)
            else
              right = math.max(right, n)
            end
          end

          if math.min(left, right) > 0.15 * (left + right) then
            crossing += 1
          end
        end

        expect(crossing <= 0.2 * count + 2).toBe(true)
      end
    end
  end)

  test("keeps the chunk count in bounds however long or narrow", function()
    for _, case in { { 120, 8, 3, 0.5 }, { 120, 1, 40, 1 }, { 120, 1, 40, 0.5 }, { 120, 1, 1, 0.5 } } do
      const _, _, count = moved(sized(case[1], case[2], case[3]), case[4], 1)

      expect(count <= 250).toBe(true)
    end
  end)

  test("breaks about as many cells as a Radius 15 crater", function()
    const s = trench(2.4, 1, 0)
    const half = layout.reach(s)

    for seed = 1, 5 do
      const cells = layout.cells(layout.fissureSeeds(generator(seed), s, 1), half)
      local count = 0

      for _, cell in cells do
        if layout.moving(cell, s, half, function()
          return true
        end, 0.3) then
          count += 1
        end
      end

      expect(count >= 35 and count <= 90).toBe(true)
    end
  end)
end)

describe("layout.cells", function()
  -- whether `x`, `z` lies in a convex outline
  const function within(cell: layout.Cell, x: number, z: number): boolean
    for i = 1, #cell.xs do
      const j = i % #cell.xs + 1
      const ex, ez = cell.xs[j] - cell.xs[i], cell.zs[j] - cell.zs[i]

      if ex * (z - cell.zs[i]) - ez * (x - cell.xs[i]) < -1e-6 then
        return false
      end
    end

    return true
  end

  test("gives every point of the square to the cell of the seed nearest it", function()
    for _, chunk in { 1, 0.5 } do
      const seeds = layout.seeds(generator(11), 15, chunk)
      const cells = layout.cells(seeds, 24)
      const next = generator(4)

      for _ = 1, 400 do
        const x, z = next(-23.9, 23.9), next(-23.9, 23.9)
        local best, nearest = math.huge, 0

        for i, q in seeds do
          const d = (q.x - x) ^ 2 + (q.z - z) ^ 2

          if d < best then
            best, nearest = d, i
          end
        end

        expect(within(cells[nearest], x, z)).toBe(true)
      end
    end
  end)
end)

describe("layout.seeds spacing", function()
  test("keeps every seed after the middle ones its spacing from each one before it", function()
    for _, chunk in { 0.5, 1, 3 } do
      for _, radius in { 2, 15, 60 } do
        const seeds = layout.seeds(generator(9), radius, chunk)
        const k = radius / 15

        for i = 4, #seeds do
          const p = seeds[i]
          const r = math.sqrt(p.x * p.x + p.z * p.z)
          const a = math.atan2(p.z, p.x)
          const spacing = (0.8 * k + 0.2 * r) * chunk * 0.9

          for j = 1, i - 1 do
            const q = seeds[j]
            const qr = math.sqrt(q.x * q.x + q.z * q.z)
            local turn = math.abs(a - math.atan2(q.z, q.x))

            if turn > math.pi then
              turn = 2 * math.pi - turn
            end

            const around = turn * (r + qr) / 2
            const out = (r - qr) / 1.9

            expect(around * around + out * out >= spacing * spacing - 1e-9).toBe(true)
          end
        end
      end
    end
  end)
end)

describe("layout.outline", function()
  -- a grid of unit squares, `n` across, each a cell with its seed at its middle
  const function grid(n: number): { layout.Cell }
    const cells = {}

    for i = 0, n - 1 do
      for j = 0, n - 1 do
        table.insert(cells, { xs = { i, i + 1, i + 1, i }, zs = { j, j, j + 1, j + 1 }, sx = i + 0.5, sz = j + 0.5 })
      end
    end

    return cells
  end

  const function area(xs: { number }, zs: { number }): number
    local sum = 0

    for i = 1, #xs do
      const j = i % #xs + 1

      sum += xs[i] * zs[j] - xs[j] * zs[i]
    end

    return sum / 2
  end

  test("rings the moving cells with one loop and leaves out the edges they share", function()
    const cells = grid(3)
    const moving = {}

    for i in cells do
      moving[i] = true
    end

    const loops = layout.outline(cells, moving) :: { { xs: { number }, zs: { number } } }

    expect(#loops).toBe(1)
    expect(#loops[1].xs).toBe(12)
    expect(math.abs(area(loops[1].xs, loops[1].zs) - 9) < 1e-9).toBe(true)
  end)

  test("gives a still cell the moving ones surround as a loop turning the other way", function()
    const cells = grid(3)
    const moving = {}

    for i in cells do
      moving[i] = i ~= 5
    end

    const loops = layout.outline(cells, moving) :: { { xs: { number }, zs: { number } } }
    local total = 0

    for _, loop in loops do
      total += area(loop.xs, loop.zs)
    end

    expect(#loops).toBe(2)
    expect(math.abs(total - 8) < 1e-9).toBe(true)
  end)

  test("matches the corners two cells work out apart, a hair off", function()
    const cells = {
      { xs = { 0, 1, 1, 0 }, zs = { 0, 0, 1, 1 }, sx = 0.5, sz = 0.5 },
      { xs = { 1 + 1e-9, 2, 2, 1 - 1e-9 }, zs = { 0, 0, 1, 1 + 1e-9 }, sx = 1.5, sz = 0.5 },
    }
    const loops = layout.outline(cells, { true, true }) :: { { xs: { number }, zs: { number } } }

    expect(#loops).toBe(1)
  end)
end)

describe("layout.triangles", function()
  test("splits a polygon, hollows and all, into triangles that cover it once", function()
    -- an L, turning the way the cells do
    const xs = { 0, 2, 2, 1, 1, 0 }
    const zs = { 0, 0, 1, 1, 2, 2 }
    const corners = layout.triangles(xs, zs) :: { number }
    local total = 0

    expect(#corners).toBe(12)

    for i = 1, #corners, 3 do
      const a, b, c = corners[i], corners[i + 1], corners[i + 2]
      const cross = (xs[b] - xs[a]) * (zs[c] - zs[a]) - (xs[c] - xs[a]) * (zs[b] - zs[a])

      expect(cross > 0).toBe(true)
      total += cross / 2
    end

    expect(math.abs(total - 3) < 1e-9).toBe(true)
  end)

  test("bridges a hollow into the loop around it", function()
    -- a 3 by 3 square with the middle cell still: the outline gives the hollow as its own loop
    const cells = {}
    const moving = {}

    for i = 0, 2 do
      for j = 0, 2 do
        table.insert(cells, { xs = { i, i + 1, i + 1, i }, zs = { j, j, j + 1, j + 1 }, sx = i + 0.5, sz = j + 0.5 })
        table.insert(moving, not (i == 1 and j == 1))
      end
    end

    const polygons = layout.bridge(layout.outline(cells, moving) :: { { xs: { number }, zs: { number } } })
    local total = 0

    expect(#polygons).toBe(1)

    for _, polygon in polygons do
      const xs, zs = polygon.xs, polygon.zs
      const corners = layout.triangles(xs, zs) :: { number }

      for i = 1, #corners, 3 do
        const a, b, c = corners[i], corners[i + 1], corners[i + 2]
        const cross = (xs[b] - xs[a]) * (zs[c] - zs[a]) - (xs[c] - xs[a]) * (zs[b] - zs[a])

        expect(cross > 0).toBe(true)
        total += cross / 2

        -- no triangle covers the hollow's middle
        const function side(p: number, q: number): number
          return (xs[q] - xs[p]) * (1.5 - zs[p]) - (1.5 - xs[p]) * (zs[q] - zs[p])
        end

        expect(side(a, b) > 0 and side(b, c) > 0 and side(c, a) > 0).toBe(false)
      end
    end

    expect(math.abs(total - 8) < 1e-9).toBe(true)
  end)

  test("covers exactly the moving cells of a real crack, still cells inside and all", function()
    for seed = 1, 20 do
      const next = generator(seed)
      const cells = layout.cells(layout.seeds(next, 15, if seed % 2 == 0 then 0.5 else 1), 24)
      const moving = {}
      local want = 0

      for i, cell in cells do
        moving[i] = cell.sx * cell.sx + cell.sz * cell.sz < 225 and next(0, 1) > 0.15

        if moving[i] then
          for k = 1, #cell.xs do
            const l = k % #cell.xs + 1

            want += (cell.xs[k] * cell.zs[l] - cell.xs[l] * cell.zs[k]) / 2
          end
        end
      end

      local got = 0

      for _, polygon in layout.bridge(layout.outline(cells, moving) :: { { xs: { number }, zs: { number } } }) do
        const xs, zs = polygon.xs, polygon.zs
        const corners = layout.triangles(xs, zs) :: { number }

        for i = 1, #corners, 3 do
          const a, b, c = corners[i], corners[i + 1], corners[i + 2]

          got += ((xs[b] - xs[a]) * (zs[c] - zs[a]) - (xs[c] - xs[a]) * (zs[b] - zs[a])) / 2
        end
      end

      expect(math.abs(got - want) < 1e-3).toBe(true)
    end
  end)

  test("leaves loops with no hollow as they are", function()
    const loops = { { xs = { 0, 1, 1, 0 }, zs = { 0, 0, 1, 1 } }, { xs = { 5, 6, 6, 5 }, zs = { 0, 0, 1, 1 } } }

    expect(#layout.bridge(loops)).toBe(2)
  end)

  test("drops a corner on a straight line with no triangle", function()
    const corners = layout.triangles({ 0, 1, 2, 2, 0 }, { 0, 0, 0, 1, 1 }) :: { number }

    expect(#corners).toBe(6)
  end)

  test("cuts mostly well shaped triangles from a crack's outline", function()
    -- a fan from one corner, which a cut by leaves ridges of floor along, makes about two in three thin
    local thin, total = 0, 0

    for seed = 1, 10 do
      const cells = layout.cells(layout.seeds(generator(seed), 15, if seed % 2 == 0 then 0.5 else 1), 24)
      const moving = {}

      for i, cell in cells do
        moving[i] = cell.sx * cell.sx + cell.sz * cell.sz < 225
      end

      for _, polygon in layout.bridge(layout.outline(cells, moving) :: { { xs: { number }, zs: { number } } }) do
        const xs, zs = polygon.xs, polygon.zs
        const corners = layout.triangles(xs, zs) :: { number }

        for i = 1, #corners, 3 do
          const a, b, c = corners[i], corners[i + 1], corners[i + 2]
          const cross = (xs[b] - xs[a]) * (zs[c] - zs[a]) - (xs[c] - xs[a]) * (zs[b] - zs[a])
          local longest = 0

          for _, pair in { { a, b }, { b, c }, { c, a } } do
            longest = math.max(longest, (xs[pair[1]] - xs[pair[2]]) ^ 2 + (zs[pair[1]] - zs[pair[2]]) ^ 2)
          end

          total += 1

          -- the height over the longest side under a tenth of that side
          if cross / longest < 0.1 then
            thin += 1
          end
        end
      end
    end

    expect(thin / total < 0.4).toBe(true)
  end)
end)

describe("layout.parts", function()
  test("is the whole depth at the hit, sunk for a crater and raised for a rise", function()
    const b = layout.parts(shape(true, 15), 0, 0)
    const up = layout.parts(shape(false, 15), 0, 0)

    expect(b).toBe(-1)
    expect(up).toBe(1)
  end)

  test("is nothing at the reach and past it", function()
    for _, at in { { 15, 0 }, { 0, -15 }, { 20, 7 }, { -30, 30 } } do
      expect({ layout.parts(shape(true, 15), at[1], at[2]) }).toEqual({ 0, 0, 0, 0, 0, 0 })
    end
  end)

  test("meets the floor flat just inside the reach for any depth and roughness", function()
    for _, crater in { true, false } do
      for _, radius in { 3, 15, 60 } do
        const s = shape(crater, radius)

        for _, a in { 0, 1.3, 2.9, 4.4 } do
          const x, z = math.cos(a) * (radius - 0.001), math.sin(a) * (radius - 0.001)
          const b, bx, bz, l, lx, lz = layout.parts(s, x, z)

          for _, depth in { 0, 3, 8 } do
            for _, rough in { 0, 0.5, 1 } do
              const h = depth * b + rough * l
              const gx, gz = depth * bx + rough * lx, depth * bz + rough * lz

              expect(math.abs(h) < 1e-3).toBe(true)
              expect(math.sqrt(gx * gx + gz * gz) < 0.01).toBe(true)
            end
          end
        end
      end
    end
  end)
end)

describe("layout.measure", function()
  const function fissure(wobble: number): layout.Shape
    return {
      crater = true,
      radius = 15,
      lumpSize = 5,
      lumpHeight = 1.6,
      nx = 3.7,
      nz = 11.2,
      fissure = {
        length = 30,
        startWidth = 8,
        endWidth = 3,
        dx = 1,
        dz = 0,
        wobble = wobble,
        wave = 10,
        phase = 0.37,
      },
    }
  end

  test("keeps a fissure's lumps as gentle at its narrow end as at its wide one", function()
    for _, widths in { { 8, 3 }, { 1, 40 }, { 40, 1 }, { 1, 1 } } do
      const s = fissure(0)
      const f = s.fissure :: layout.Fissure
      const widest = math.max(widths[1], widths[2])

      f.startWidth, f.endWidth = widths[1], widths[2]
      -- as the effect sizes them, by the wider end
      s.lumpSize, s.lumpHeight = 5 * widest / 8, 1.6 * widest / 8

      local steepest = 0

      for step = 0, 60 do
        const along = step / 2
        const half = (f.startWidth + (f.endWidth - f.startWidth) * along / 30) / 2

        for across = -4, 4 do
          const _, _, _, _, lx, lz = layout.parts(s, along, half * across / 5)

          steepest = math.max(steepest, math.sqrt(lx * lx + lz * lz))
        end
      end

      expect(steepest < 0.8).toBe(true)
    end
  end)

  test("never sinks a fissure deeper than Depth, however its widths run", function()
    for _, widths in { { 8, 3 }, { 1, 40 }, { 40, 1 }, { 1, 1 } } do
      const s = fissure(0)
      const f = s.fissure :: layout.Fissure

      f.startWidth, f.endWidth = widths[1], widths[2]

      for step = 0, 30 do
        const depth = layout.parts(s, step, 0)

        expect(depth >= -1 - 1e-9).toBe(true)
      end
    end
  end)

  const function near(a: number, b: number): boolean
    return math.abs(a - b) < 1e-6
  end

  test("measures a round crack by its distance from the middle", function()
    const along, q, ox, oz, scale = layout.measure(shape(true, 15), 3, 4)

    expect(near(along, 1 / 3) and near(q, 1 / 3)).toBe(true)
    expect(near(ox, 0.6) and near(oz, 0.8) and scale == 1).toBe(true)
  end)

  test("starts a fissure's line under the attachment, bent or not", function()
    const along, q, _, _, scale = layout.measure(fissure(2.4), 0, 0)

    expect(along == 0 and q < 1e-9 and near(scale, 1)).toBe(true)
  end)

  test("bends the line", function()
    const _, straight = layout.measure(fissure(0), 15, 0)
    const _, bent = layout.measure(fissure(2.4), 15, 0)

    expect(math.abs(straight - bent) > 1e-3).toBe(true)
  end)

  test("narrows a fissure from Start Width to End Width", function()
    const along, q, _, _, scale = layout.measure(fissure(0), 15, 1)

    expect(near(along, 0.5) and near(q, 1 / 2.75) and near(scale, 2.75 / 4)).toBe(true)
  end)

  test("rounds both ends", function()
    const s = fissure(0)

    expect(near(select(2, layout.measure(s, -4, 0)), 1)).toBe(true)
    expect(near(select(2, layout.measure(s, 31.5, 0)), 1)).toBe(true)
    expect(select(2, layout.measure(s, -4.1, 0)) > 1).toBe(true)
    expect(near(select(2, layout.measure(s, -4 * math.cos(0.5), 4 * math.sin(0.5))), 1)).toBe(true)
  end)

  test("points out away from the line", function()
    const s = fissure(0)

    for _, case in { { 15, 1, 0, 1 }, { 15, -1, 0, -1 }, { -2, 0, -1, 0 } } do
      const _, _, ox, oz = layout.measure(s, case[1], case[2])

      expect(near(ox, case[3]) and near(oz, case[4])).toBe(true)
    end
  end)

  test("fades a fissure to flat at its rim", function()
    const s = fissure(2.4)

    for _, along in { 5, 15, 25 } do
      for _, side in { 1, -1 } do
        -- across the line from where q is 0 to past the rim, to where q is a hair under 1
        local lo, hi = 0, 10

        for _ = 1, 60 do
          const mid = (lo + hi) / 2

          if select(2, layout.measure(s, along, side * mid)) < 1 - 1e-4 then
            lo = mid
          else
            hi = mid
          end
        end

        const b, bx, bz, l, lx, lz = layout.parts(s, along, side * lo)

        for _, depth in { 0, 3, 8 } do
          for _, rough in { 0, 0.5, 1 } do
            const gx, gz = depth * bx + rough * lx, depth * bz + rough * lz

            expect(math.abs(depth * b + rough * l) < 1e-3).toBe(true)
            expect(math.sqrt(gx * gx + gz * gz) < 0.01).toBe(true)
          end
        end
      end
    end
  end)
end)

describe("layout.moving", function()
  const square = { cx = 0, cz = 0, rx = 1, rz = 0, hx = 10, hz = 10 }
  const beyond = { cx = 20, cz = 0, rx = 1, rz = 0, hx = 10, hz = 10 }
  const function on(rects: { surface.Rect }): (number, number) -> boolean
    return function(x: number, z: number): boolean
      return surface.inside(rects, x, z)
    end
  end

  -- a cell across the square's +x edge, at x = 10
  const across = { xs = { 9, 11, 11, 9 }, zs = { -1, -1, 1, 1 }, sx = 10, sz = 0 }

  test("keeps still a cell over a floor's edge with nothing beyond it", function()
    expect(layout.moving(across, shape(true, 15), 24, on({ square }), 0.3)).toBe(false)
  end)

  test("moves a cell over the edge between two floors", function()
    expect(layout.moving(across, shape(true, 15), 24, on({ square, beyond }), 0.3)).toBe(true)
  end)

  test("keeps still a cell a lip short of an open edge", function()
    const near = { xs = { 8, 9.9, 9.9, 8 }, zs = { -1, -1, 1, 1 }, sx = 9, sz = 0 }

    expect(layout.moving(near, shape(true, 15), 24, on({ square }), 0.3)).toBe(false)
  end)

  test("keeps still a cell whose seed lies past the reach", function()
    const far = { xs = { 15, 17, 17, 15 }, zs = { -1, -1, 1, 1 }, sx = 16, sz = 0 }

    expect(layout.moving(far, shape(true, 15), 24, on({ square, beyond }), 0.3)).toBe(false)
  end)
end)

describe("layout.hold", function()
  -- a chunk held by `s`, over its whole spring from rest past the peak: its top's lowest corner, its bottom's highest
  -- and its bottom's lowest
  const function corners(s: number, height: number, angle: number, reach: number, jolt: number, thick: number)
    local low, high, under = math.huge, -math.huge, math.huge

    for i = 0, 130 do
      const p = i / 100
      const shift = p * s * height
      const lean = reach * math.sin(math.min(angle * s * p, math.pi / 2))

      low = math.min(low, shift - lean)
      high = math.max(high, -thick + shift + lean + jolt * s)
      under = math.min(under, -thick + shift - lean)
    end

    return low, high, under
  end

  test("puts the spring's peak where it is", function()
    local peak = 0

    for i = 0, 1000 do
      const u = i / 1000

      peak = math.max(peak, 1 - math.exp(-7 * u) * math.cos(17 * u))
    end

    expect(layout.OVERSHOOT >= peak).toBe(true)
  end)

  test("lets a rise tip on a floor a few studs thick", function()
    for _, floor in { 4, 6, 8 } do
      const thick = layout.thickness(floor, 9.5, false)

      expect(layout.hold(1.5, 0.2, 2, 0.3, thick, floor) > 0.9).toBe(true)
    end
  end)

  test("lets a motion that fits play whole", function()
    expect(layout.hold(-1, 0.1, 1, 0.2, 5, 16)).toBe(1)
  end)

  test("never lets a chunk's top sink under the cut, its bottom rise out of it or drop out under the floor", function()
    for _, floor in { 0.3, 1, 6, 16 } do
      for _, share in { 0.5, 0.9 } do
        const thick = math.min(floor * share, floor - 0.1)

        for _, height in { -8, -3, -0.5, 0, 0.5, 3, 8 } do
          for _, angle in { 0, 0.2, 0.6 } do
            for _, reach in { 0.5, 2, 6 } do
              for _, jolt in { 0, 0.6 } do
                const s = layout.hold(height, angle, reach, jolt, thick, floor)
                const low, high, under = corners(s, height, angle, reach, jolt, thick)

                expect(s >= 0 and s <= 1).toBe(true)
                expect(low >= -thick + 0.05 - 1e-6).toBe(true)
                expect(high <= -0.05 + 1e-6).toBe(true)
                expect(under >= -floor + 0.05 - 1e-6).toBe(true)
              end
            end
          end
        end
      end
    end
  end)

  test("holds a chunk with no room still", function()
    expect(layout.hold(-2, 0.3, 1, 0.2, 0, 1)).toBe(0)
  end)
end)

describe("layout.thickness", function()
  test("is what a rise needs, leaving a quarter of the floor under it to tip into", function()
    expect(layout.thickness(1, 5, false)).toBe(0.75)
    expect(layout.thickness(8, 9.5, false)).toBe(6)
    expect(layout.thickness(20, 5, false)).toBe(5)
  end)

  test("leaves a crater's chunks as much room to sink under them as they are thick", function()
    expect(layout.thickness(16, 5, true)).toBe(5)
    expect(layout.thickness(6, 5, true)).toBe(3)
    expect(layout.thickness(1, 5, true)).toBe(0.5)
  end)
end)

describe("layout.covered", function()
  -- a 4 by 4 square split down a diagonal, as the cutters' triangles come
  const square = { { 0, 0, 4, 0, 4, 4 }, { 0, 0, 4, 4, 0, 4 } }

  test("covers a cell lying on the triangles' own edges and corners", function()
    expect(layout.covered(square, { 0, 4, 4, 0 }, { 0, 0, 4, 4 })).toBe(true)
    expect(layout.covered(square, { 1, 3, 2 }, { 1, 1, 3 })).toBe(true)
  end)

  test("leaves a cell any part of which lies past them", function()
    expect(layout.covered(square, { 3, 5, 4 }, { 1, 1, 3 })).toBe(false)
    expect(layout.covered(square, { 0, 4.3, 4, 0 }, { 0, 0, 4, 4 })).toBe(false)
  end)

  test("leaves a cell whose corners lie in two triangles with a gap between", function()
    const apart = { { 0, 0, 2, 0, 0, 2 }, { 6, 0, 8, 0, 8, 2 } }

    expect(layout.covered(apart, { 0.5, 7.5, 7.5, 0.5 }, { 0.5, 0.5, 1, 1 })).toBe(false)
  end)

  -- a newer crack's still cell inside an older chunk: hidden, the chunk left a bare pit where that cell stood
  test("leaves a cell round a hollow the triangles leave inside it", function()
    const outer = { { 0, 0 }, { 4, 0 }, { 4, 4 }, { 0, 4 } }
    const inner = { { 1.5, 1.5 }, { 2.5, 1.5 }, { 2.5, 2.5 }, { 1.5, 2.5 } }
    const ring = {}

    for i = 1, 4 do
      const j = i % 4 + 1
      const a, b, c, d = outer[i], outer[j], inner[j], inner[i]

      table.insert(ring, { a[1], a[2], b[1], b[2], c[1], c[2] })
      table.insert(ring, { a[1], a[2], c[1], c[2], d[1], d[2] })
    end

    expect(layout.covered(ring, { 0, 4, 4, 0 }, { 0, 0, 4, 4 })).toBe(false)

    table.insert(ring, { 1.5, 1.5, 2.5, 1.5, 2.5, 2.5 })
    table.insert(ring, { 1.5, 1.5, 2.5, 2.5, 1.5, 2.5 })

    expect(layout.covered(ring, { 0, 4, 4, 0 }, { 0, 0, 4, 4 })).toBe(true)
  end)
end)

describe("layout.lean", function()
  test("turns a chunk only as far as brings its far corner up to the cap", function()
    for _, case in { { -1, 0.8, 7, 1 }, { 0, 1.2, 4, 0.5 }, { -2, 0.3, 10, 1 }, { 0.4, 0.6, 3, 1 } } do
      const height, angle, reach, cap = case[1], case[2], case[3], case[4]
      const share = layout.lean(height, angle, reach, cap)

      expect(share >= 0 and share <= 1).toBe(true)
      expect(height + reach * math.sin(angle * share) <= cap + 1e-6).toBe(true)
    end
  end)

  test("leaves a chunk whose far corner stays under the cap", function()
    expect(layout.lean(-1, 0.3, 2, 1)).toBe(1)
    expect(layout.lean(-3, 1.2, 1, 1)).toBe(1)
  end)

  test("keeps a chunk already over the cap flat", function()
    expect(layout.lean(1.5, 0.4, 3, 1)).toBe(0)
  end)
end)

describe("layout.wedges", function()
  -- a grid of unit squares, `n` across, each a cell with its seed at its middle
  const function grid(n: number): { layout.Cell }
    const cells = {}

    for i = 0, n - 1 do
      for j = 0, n - 1 do
        table.insert(cells, { xs = { i, i + 1, i + 1, i }, zs = { j, j, j + 1, j + 1 }, sx = i + 0.5, sz = j + 0.5 })
      end
    end

    return cells
  end

  -- twice the signed area of a, b, p
  const function side(ax: number, az: number, bx: number, bz: number, px: number, pz: number): number
    return (bx - ax) * (pz - az) - (bz - az) * (px - ax)
  end

  const function inside(t: { number }, x: number, z: number): boolean
    const turn = if side(t[1], t[2], t[3], t[4], t[5], t[6]) < 0 then -1 else 1

    return turn * side(t[1], t[2], t[3], t[4], x, z) >= 0
      and turn * side(t[3], t[4], t[5], t[6], x, z) >= 0
      and turn * side(t[5], t[6], t[1], t[2], x, z) >= 0
  end

  const function held(wedges: { { number } }, x: number, z: number): boolean
    for _, w in wedges do
      if inside(w, x, z) then
        return true
      end
    end

    return false
  end

  -- points of the triangle near each of its sides and through its middle that its wedges leave out
  const function uncovered(t: { number }): number
    const wedges = layout.wedges(t[1], t[2], t[3], t[4], t[5], t[6])
    const cx, cz = (t[1] + t[3] + t[5]) / 3, (t[2] + t[4] + t[6]) / 3
    local missed = 0

    for k = 1, 5, 2 do
      const px, pz = t[k], t[k + 1]
      const qx, qz = t[(k + 1) % 6 + 1], t[(k + 2) % 6 + 1]

      for s = 0, 50 do
        const ex, ez = px + (qx - px) * s / 50, pz + (qz - pz) * s / 50

        for _, toward in { 0.001, 0.01, 0.05, 0.3, 0.9 } do
          const x, z = ex + (cx - ex) * toward, ez + (cz - ez) * toward

          if not held(wedges, x, z) then
            missed += 1
          end
        end
      end
    end

    return missed
  end

  -- how far the wedges' corners lie outside the triangle (studs)
  const function poke(t: { number }): number
    local most = 0

    for _, w in layout.wedges(t[1], t[2], t[3], t[4], t[5], t[6]) do
      for k = 1, 5, 2 do
        const x, z = w[k], w[k + 1]

        if inside(t, x, z) then
          continue
        end

        local near = math.huge

        for e = 1, 5, 2 do
          const ax, az = t[e], t[e + 1]
          const bx, bz = t[(e + 1) % 6 + 1], t[(e + 2) % 6 + 1]
          const dx, dz = bx - ax, bz - az
          const u = math.clamp(((x - ax) * dx + (z - az) * dz) / (dx * dx + dz * dz), 0, 1)

          near = math.min(near, math.sqrt((x - ax - dx * u) ^ 2 + (z - az - dz * u) ^ 2))
        end

        most = math.max(most, near)
      end
    end

    return most
  end

  const function crack(cells: { layout.Cell }, s: layout.Shape, half: number): { { number } }
    const moving = {}

    for i, cell in cells do
      moving[i] = layout.moving(cell, s, half, function()
        return true
      end, 0.3)
    end

    return (layout.flats(cells, moving))
  end

  -- a wedge's sloped face runs through its box's middle, so wedges grown about it fell short of half their slope and
  -- left blades of floor standing in the hole
  test("cover every triangle of a crater and a fissure, sides and all", function()
    const cases = {}

    for seed = 1, 3 do
      const s = shape(true, 15)
      const half = layout.reach(s)

      table.insert(cases, crack(layout.cells(layout.seeds(generator(seed), 15, 1), half), s, half))
    end

    const fissure: layout.Fissure = {
      length = 30,
      startWidth = 8,
      endWidth = 3,
      dx = 1,
      dz = 0,
      wobble = 2.4,
      wave = 10,
      phase = 3.37,
    }
    const long: layout.Shape =
      { crater = true, radius = 15, lumpSize = 5, lumpHeight = 1.6, nx = 1, nz = 2, fissure = fissure }
    const half = layout.reach(long)

    table.insert(cases, crack(layout.cells(layout.fissureSeeds(generator(2), long, 1), half), long, half))

    for _, flats in cases do
      expect(#flats > 20).toBe(true)

      for _, t in flats do
        expect(uncovered(t)).toBe(0)
        expect(poke(t) <= 0.2).toBe(true)
      end
    end
  end)

  test("cover a right triangle, a needle and a flat one without reaching far past them", function()
    for _, t in { { 0, 0, 4, 0, 0, 3 }, { 0, 0, 10, 0.2, 10.1, 0 }, { 0, 0, 12, 0, 6, 0.4 } } do
      expect(uncovered(t)).toBe(0)
      expect(poke(t) <= 0.2).toBe(true)
    end
  end)

  -- a wedge standing out past the rim cut the floor that stays, and the chunks put back left that much of the
  -- hole's dark walls showing round them
  test("stand out past no side on the rim, and still past the sides two triangles share", function()
    const cells = grid(3)
    const moving = {}

    for i in cells do
      moving[i] = true
    end

    const flats, rims = layout.flats(cells, moving)
    local rim, shared = 0, 0

    for i, t in flats do
      const wedges = layout.wedges(t[1], t[2], t[3], t[4], t[5], t[6], rims[i])
      const cx, cz = (t[1] + t[3] + t[5]) / 3, (t[2] + t[4] + t[6]) / 3

      for e = 0, 2 do
        const ax, az = t[2 * e + 1], t[2 * e + 2]
        const bx, bz = t[(2 * e + 2) % 6 + 1], t[(2 * e + 3) % 6 + 1]
        const mx, mz = (ax + bx) / 2, (az + bz) / 2
        const dx, dz = bx - ax, bz - az
        const length = math.sqrt(dx * dx + dz * dz)
        local nx, nz = -dz / length, dx / length

        if (cx - mx) * nx + (cz - mz) * nz > 0 then
          nx, nz = -nx, -nz
        end

        const onRim = mx <= 1e-9 or mz <= 1e-9 or mx >= 3 - 1e-9 or mz >= 3 - 1e-9

        expect(rims[i][e + 1]).toBe(onRim)
        expect(held(wedges, mx + nx * 0.03, mz + nz * 0.03)).toBe(not onRim)

        if onRim then
          rim += length
        else
          shared += 1
        end
      end
    end

    expect(math.abs(rim - 12) < 1e-9).toBe(true)
    expect(shared > 0).toBe(true)
  end)

  test("overlap across a side two triangles share", function()
    const one = layout.wedges(0, 0, 4, 0, 4, 4)
    const two = layout.wedges(0, 0, 4, 4, 0, 4)

    for s = 1, 19 do
      const x = 4 * s / 20

      expect(held(one, x - 0.03, x + 0.03)).toBe(true)
      expect(held(two, x + 0.03, x - 0.03)).toBe(true)
    end
  end)
end)
