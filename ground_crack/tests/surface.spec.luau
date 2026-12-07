const fs = require("@lune/fs")
const luau = require("@lune/luau")
const roblox = require("@lune/roblox")
const harness = require("@tests/harness")

const Vector3 = roblox.Vector3

-- the faces' axes are the engine's Vector3, which lune keeps in @lune/roblox rather than as a global
const surface = luau.load(fs.readFile("ground_crack/surface.luau"), {
  debugName = "surface",
  environment = { Vector3 = Vector3 },
})()

const test, expect, describe = harness.test, harness.expect, harness.describe

describe("surface.inside", function()
  test("follows a turned floor", function()
    const s = math.sqrt(0.5)
    const turned = { cx = 5, cz = 0, rx = s, rz = s, hx = 2, hz = 1 }

    expect(surface.inside({ turned }, 5, 0)).toBe(true)
    expect(surface.inside({ turned }, 6.2, 1.2)).toBe(true)
    expect(surface.inside({ turned }, 7.5, 0)).toBe(false)
    expect(surface.inside({ turned }, 5.9, -0.9)).toBe(false)
  end)

  test("takes any of several floors and none of none", function()
    const left = { cx = -10, cz = 0, rx = 1, rz = 0, hx = 10, hz = 10 }
    const right = { cx = 10, cz = 0, rx = 1, rz = 0, hx = 10, hz = 10 }

    expect(surface.inside({ left, right }, -3, 4)).toBe(true)
    expect(surface.inside({ left, right }, 3, 4)).toBe(true)
    expect(surface.inside({ left, right }, 25, 0)).toBe(false)
    expect(surface.inside({}, 0, 0)).toBe(false)
  end)
end)

describe("surface.clip", function()
  const square = { cx = 0, cz = 0, rx = 1, rz = 0, hx = 1, hz = 1 }

  const function area(xs: { number }, zs: { number }): number
    local sum = 0

    for i = 1, #xs do
      const j = i % #xs + 1

      sum += xs[i] * zs[j] - xs[j] * zs[i]
    end

    return math.abs(sum) / 2
  end

  test("keeps a triangle inside the floor as it is", function()
    const xs, zs = surface.clip(square, { -0.5, 0.5, 0 }, { -0.5, -0.5, 0.5 })

    expect(xs).toEqual({ -0.5, 0.5, 0 })
    expect(zs).toEqual({ -0.5, -0.5, 0.5 })
  end)

  test("cuts a triangle at the floor's edge", function()
    const xs, zs = surface.clip(square, { 0, 3, 0 }, { 0, 0, 3 })

    expect(math.abs(area(xs, zs) - 1) < 1e-9).toBe(true)

    for i = 1, #xs do
      expect(math.abs(xs[i]) <= 1 + 1e-9 and math.abs(zs[i]) <= 1 + 1e-9).toBe(true)
    end
  end)

  test("leaves nothing of a triangle past the floor", function()
    const xs = surface.clip(square, { 2, 3, 2 }, { 0, 0, 1 })

    expect(#xs).toBe(0)
  end)

  test("follows a turned floor", function()
    const s = math.sqrt(0.5)
    const turned = { cx = 0, cz = 0, rx = s, rz = s, hx = 1, hz = 1 }
    const xs, zs = surface.clip(turned, { -3, 3, 0 }, { -3, -3, 3 })

    expect(math.abs(area(xs, zs) - 4) < 1e-6).toBe(true)
  end)
end)

describe("surface.draws", function()
  test("draws a texture on Plastic only and a knob on any material", function()
    expect(surface.draws("Studs", "Plastic")).toBe(true)
    expect(surface.draws("Glue", "Plastic")).toBe(true)
    expect(surface.draws("Studs", "SmoothPlastic")).toBe(false)
    expect(surface.draws("Inlet", "Concrete")).toBe(false)
    expect(surface.draws("Hinge", "SmoothPlastic")).toBe(true)
    expect(surface.draws("SteppingMotor", "Neon")).toBe(true)
  end)

  test("draws nothing for a smooth face", function()
    expect(surface.draws("Smooth", "Plastic")).toBe(false)
    expect(surface.draws("SmoothNoOutlines", "Plastic")).toBe(false)
  end)
end)

describe("surface.studs", function()
  test("repeats studs and inlets every stud and the rest every two, on Plastic only", function()
    expect(surface.studs("Studs", "Plastic")).toBe(1)
    expect(surface.studs("Inlet", "Plastic")).toBe(1)
    expect(surface.studs("Weld", "Plastic")).toBe(2)
    expect(surface.studs("Universal", "Plastic")).toBe(2)
    expect(surface.studs("Studs", "Concrete")).toBe(nil)
    expect(surface.studs("Hinge", "Plastic")).toBe(nil)
    expect(surface.studs("Smooth", "Plastic")).toBe(nil)
  end)
end)

describe("surface.common", function()
  test("takes the one there is", function()
    expect(surface.common(nil, 2)).toBe(2)
    expect(surface.common(25, nil)).toBe(25)
    expect(surface.common(nil, nil)).toBe(nil)
  end)

  test("finds a period both repeat over", function()
    expect(surface.common(25, 1)).toBe(25)
    expect(surface.common(25, 2)).toBe(50)
    expect(surface.common(12.5, 1)).toBe(25)
    expect(surface.common(math.pi, 1)).toBe(1)
  end)
end)

describe("surface.anchor", function()
  test("answers the measured corner of each face", function()
    const along, across = surface.anchor(Vector3.new(0, 1, 0))

    expect(along).toBe(Vector3.new(1, 0, 0))
    expect(across).toBe(Vector3.new(0, 0, 1))

    const downAlong, downAcross = surface.anchor(Vector3.new(0, -1, 0))

    expect(downAlong).toBe(Vector3.new(1, 0, 0))
    expect(downAcross).toBe(Vector3.new(0, 0, -1))

    const backAlong = surface.anchor(Vector3.new(0, 0, 1))

    expect(backAlong).toBe(Vector3.new(-1, 0, 0))
  end)

  test("lies along the face", function()
    for _, axis in { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis } do
      for _, sign in { 1, -1 } do
        const along, across = surface.anchor(axis * sign)

        expect(along:Dot(axis)).toBe(0)
        expect(across:Dot(axis)).toBe(0)
        expect(along:Dot(across)).toBe(0)
      end
    end
  end)
end)

describe("surface.span", function()
  -- whether a number of studs is a whole number of periods
  const function onPattern(studs: number, period: number): boolean
    const share = studs / period

    return math.abs(share - math.round(share)) < 1e-6
  end

  test("starts and ends on the pattern and puts its middle on it", function()
    const first, last, matched = surface.span(1024, 290, 410, 25)

    expect(first).toBe(274)
    expect(last).toBe(424)
    expect(matched).toBe(true)
    expect(onPattern(1024 - first, 25)).toBe(true)
    expect(onPattern(1024 - last, 25)).toBe(true)
    expect(onPattern(1024 - (first + last) / 2, 25)).toBe(true)
  end)

  test("holds the holes for any period", function()
    for _, period in { 1, 2, 4, 10, 25, 33.5, 100 } do
      for _, half in { 1024, 50, 37.25 } do
        for _, hole in { { -1000, -990 }, { -3, 3 }, { 600, 700 }, { 1000, 1020 }, { 20, 36.9 }, { -37, -30 } } do
          const first, last, matched = surface.span(half, hole[1], hole[2], period)
          const lo, hi = math.clamp(hole[1], -half, half), math.clamp(hole[2], -half, half)

          expect(first <= lo + 1e-9 and last >= hi - 1e-9).toBe(true)
          expect(first >= -half and last <= half).toBe(true)
          expect(first == -half or onPattern(half - first, period)).toBe(true)
          expect(last == half or onPattern(half - last, period)).toBe(true)

          if matched then
            expect(onPattern(half - (first + last) / 2, period)).toBe(true)
          end
        end
      end
    end
  end)

  test("holds only the holes when the period is unknown", function()
    local first, last, matched = surface.span(1024, 290, 410, nil)

    expect(first).toBe(290)
    expect(last).toBe(410)
    expect(matched).toBe(true)

    first, last = surface.span(50, -80, 80, nil)

    expect(first).toBe(-50)
    expect(last).toBe(50)
  end)

  test("takes the whole axis when no span fits", function()
    const first, last, matched = surface.span(100, -95, 95, 30)

    expect(first).toBe(-100)
    expect(last).toBe(100)
    expect(matched).toBe(false)
  end)

  test("starts at the far edge of a floor a whole number of periods wide", function()
    const first, last, matched = surface.span(50, -48, 10, 25)

    expect(first).toBe(-50)
    expect(matched).toBe(true)
    expect(onPattern(50 - (first + last) / 2, 25)).toBe(true)
  end)
end)

describe("surface.free", function()
  -- every free rect's area, and whether any two overlap
  const function measure(rects: { { number } }): (number, boolean)
    local area, overlap = 0, false

    for i, a in rects do
      area += (a[2] - a[1]) * (a[4] - a[3])

      for j = i + 1, #rects do
        const b = rects[j]

        if a[1] < b[2] - 1e-9 and b[1] < a[2] - 1e-9 and a[3] < b[4] - 1e-9 and b[3] < a[4] - 1e-9 then
          overlap = true
        end
      end
    end

    return area, overlap
  end

  test("leaves the whole piece free with no holes", function()
    const rects = surface.free(-4, 4, -4, 4, 1, 10, 10, {}, 0.2)
    const area, overlap = measure(rects)

    expect(area).toBe(64)
    expect(overlap).toBe(false)
  end)

  test("keeps the cells a hole comes near and frees the rest", function()
    -- a triangle well inside the cell 0..1, 0..1
    const rects = surface.free(-4, 4, -4, 4, 1, 10, 10, { 0.4, 0.4, 0.6, 0.4, 0.5, 0.6 }, 0.2)
    const area, overlap = measure(rects)

    expect(area).toBe(63)
    expect(overlap).toBe(false)

    for _, r in rects do
      expect(r[1] >= 1 or r[2] <= 0 or r[3] >= 1 or r[4] <= 0).toBe(true)
    end
  end)

  test("takes a cell the margin reaches into", function()
    const rects = surface.free(-4, 4, -4, 4, 1, 10, 10, { 0.4, 0.4, 0.9, 0.4, 0.5, 0.6 }, 0.2)
    const area = measure(rects)

    expect(area).toBe(62)
  end)

  test("lays its cells on the grid from the edges", function()
    const rects = surface.free(-4.5, 4.5, -4.5, 4.5, 2, 10, 10, {}, 0.2)

    for _, r in rects do
      for _, x in r do
        expect(math.abs((10 - x) / 2 - math.round((10 - x) / 2)) < 1e-9).toBe(true)
      end
    end

    const area = measure(rects)

    expect(area).toBe(64)
  end)

  test("keeps every cell a ring of holes passes over and frees the middle", function()
    const triangles = {}
    const n = 24

    for i = 1, n do
      const a, b = 2 * math.pi * i / n, 2 * math.pi * (i + 1) / n

      for _, t in
        {
          4 * math.cos(a),
          4 * math.sin(a),
          6 * math.cos(a),
          6 * math.sin(a),
          6 * math.cos(b),
          6 * math.sin(b),
        }
      do
        table.insert(triangles, t)
      end
    end

    const rects = surface.free(-8, 8, -8, 8, 1, 8, 8, triangles, 0.2)
    const _, overlap = measure(rects)

    expect(overlap).toBe(false)

    -- the middle is free and no rect crosses the ring
    local middle = false

    for _, r in rects do
      if r[1] <= 0 and r[2] >= 1 and r[3] <= 0 and r[4] >= 1 then
        middle = true
      end

      for _, corner in { { r[1], r[3] }, { r[2], r[3] }, { r[1], r[4] }, { r[2], r[4] } } do
        const d = math.sqrt(corner[1] ^ 2 + corner[2] ^ 2)

        expect(d <= 4 or d >= 5.9).toBe(true)
      end
    end

    expect(middle).toBe(true)
  end)
end)

describe("surface.covered", function()
  const road = { cx = 0, cz = 0, rx = 1, rz = 0, hx = 5, hz = 50 }
  const ground = { cx = 0, cz = 0, rx = 1, rz = 0, hx = 1000, hz = 1000 }

  test("hides a floor wholly under another within reach", function()
    const under = { cx = 0, cz = 0, rx = 1, rz = 0, hx = 3, hz = 3 }

    expect(surface.covered(under, { road }, 20, 8)).toBe(true)
  end)

  test("sees a floor that shows past the one over it", function()
    expect(surface.covered(ground, { road }, 20, 8)).toBe(false)
  end)

  test("hides one under a road wider than the reach", function()
    const wide = { cx = 0, cz = 0, rx = 1, rz = 0, hx = 30, hz = 30 }

    expect(surface.covered(ground, { wide }, 20, 8)).toBe(true)
  end)

  test("sees one nothing lies over", function()
    expect(surface.covered(road, {}, 20, 8)).toBe(false)
  end)

  test("sees a small tile off to the side that falls between the reach's samples", function()
    const tile = { cx = 7.5, cz = 4.5, rx = 1, rz = 0, hx = 1.5, hz = 1.5 }
    const elsewhere = { cx = -20, cz = -20, rx = 1, rz = 0, hx = 2, hz = 2 }

    expect(surface.covered(tile, {}, 24, 12)).toBe(false)
    expect(surface.covered(tile, { elsewhere }, 24, 12)).toBe(false)
  end)

  test("sees a narrow strip in a wide reach", function()
    const sidewalk = { cx = 33, cz = 0, rx = 1, rz = 0, hx = 5, hz = 100 }
    const street = { cx = 0, cz = 0, rx = 1, rz = 0, hx = 20, hz = 100 }

    expect(surface.covered(sidewalk, { street }, 140, 12)).toBe(false)
  end)

  test("follows a turned top", function()
    const c, s = math.cos(0.5), math.sin(0.5)
    const turned = { cx = 0, cz = 0, rx = c, rz = s, hx = 2, hz = 40 }
    const square = { cx = 0, cz = 0, rx = 1, rz = 0, hx = 10, hz = 10 }

    expect(surface.covered(turned, { square }, 6, 12)).toBe(true)
    expect(surface.covered(turned, { square }, 30, 12)).toBe(false)
  end)
end)

describe("surface.floors", function()
  const function rect(cx: number, cz: number, hx: number, hz: number)
    return { cx = cx, cz = cz, rx = 1, rz = 0, hx = hx, hz = hz }
  end

  const ground = rect(0, 0, 100, 100)

  test("keeps a sidewalk that runs on past the crack", function()
    expect(surface.floors({ rect(-10, 0, 20, 100), rect(15, 0, 5, 100) }, { 0, 0.5 }, 24, 0.05, 0.05)).toEqual({
      true,
      true,
    })
  end)

  test("leaves a crate and a bench that lie on the floor within the crack", function()
    const kept = surface.floors({ ground, rect(5, 5, 2, 2), rect(-8, 3, 3, 0.75) }, { 0, 2, 1.5 }, 24, 0.05, 0.05)

    expect(kept).toEqual({ true, false, false })
  end)

  test("leaves a prop standing alone within the crack", function()
    expect(surface.floors({ rect(0, 0, 3, 3), rect(10, 10, 1, 1) }, { 0, 1 }, 24, 0.05, 0.05)).toEqual({ true, false })
  end)

  test("keeps tiles that meet edge to edge, out to the last, and not a crate on them", function()
    const tiles, lifts = {}, {}

    for i = 0, 5 do
      table.insert(tiles, rect(i * 3, 0, 1.5, 1.5))
      table.insert(lifts, 0)
    end

    table.insert(tiles, rect(6, 0, 1, 1))
    table.insert(lifts, 2)

    expect(surface.floors(tiles, lifts, 24, 0.05, 0.05)).toEqual({ true, true, true, true, true, true, false })
  end)

  test("keeps tiles lying on a slab that runs on", function()
    const rects = { rect(0, 0, 1.5, 1.5), ground, rect(3, 0, 1.5, 1.5) }

    expect(surface.floors(rects, { 0, -0.2, 0 }, 24, 0.05, 0.05)).toEqual({ true, true, true })
  end)

  test("keeps a rug that runs out past the crack", function()
    expect(surface.floors({ ground, rect(13, 10, 15, 15) }, { 0, 0.2 }, 24, 0.05, 0.05)).toEqual({ true, true })
  end)
end)

describe("surface.tiles", function()
  -- the area the tiles cover, and whether any two overlap
  const function area(rects: { { number } }): (number, boolean)
    local sum, overlap = 0, false

    for i, a in rects do
      sum += (a[2] - a[1]) * (a[4] - a[3])

      for j = i + 1, #rects do
        const b = rects[j]

        if
          math.min(a[2], b[2]) - math.max(a[1], b[1]) > 1e-9 and math.min(a[4], b[4]) - math.max(a[3], b[3]) > 1e-9
        then
          overlap = true
        end
      end
    end

    return sum, overlap
  end

  test("leaves the four strips round one hole", function()
    const rects = surface.tiles(10, 10, { { -2, 4, -3, 5 } })
    const sum, overlap = area(rects)

    expect(#rects).toBe(4)
    expect(math.abs(sum - (400 - 48)) < 1e-9).toBe(true)
    expect(overlap).toBe(false)
  end)

  test("tiles round holes far apart without a piece between them", function()
    const taken = { { -900, -880, -900, -880 }, { 880, 900, 880, 900 } }
    const rects = surface.tiles(1000, 1000, taken)
    const sum, overlap = area(rects)

    expect(math.abs(sum - (4e6 - 800)) < 1e-6).toBe(true)
    expect(overlap).toBe(false)
    expect(#rects <= 8).toBe(true)
  end)

  test("ends every tile on the top's edges or a hole's", function()
    const taken = { { -5, 0, -5, 0 }, { 2, 6, 1, 3 } }
    const edges = { [-10] = true, [10] = true, [-5] = true, [0] = true, [2] = true, [6] = true, [1] = true, [3] = true }

    for _, rect in surface.tiles(10, 10, taken) do
      for _, v in rect do
        expect(edges[v]).toBe(true)
      end
    end
  end)

  test("takes a hole running off the top", function()
    const rects = surface.tiles(10, 10, { { 5, 20, -20, 20 } })
    const sum = area(rects)

    expect(#rects).toBe(1)
    expect(math.abs(sum - 300) < 1e-9).toBe(true)
  end)
end)
