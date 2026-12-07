const fs = require("@lune/fs")
const luau = require("@lune/luau")
const roblox = require("@lune/roblox")
const mask = require("@batteries/shared/crack/mask")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

const Vector2 = roblox.Vector2

-- a small seeded generator standing in for Random, which lune lacks
const Random = {}
Random.__index = Random

function Random.new(seed: number)
  return setmetatable({ state = seed % 2147483648 }, Random)
end

function Random:NextNumber(lo: number?, hi: number?): number
  self.state = (self.state * 1103515245 + 12345) % 2147483648

  const a, b = lo or 0, hi or 1

  return a + (b - a) * self.state / 2147483648
end

function Random:NextInteger(lo: number, hi: number): number
  return math.min(hi, lo + math.floor(self:NextNumber() * (hi - lo + 1)))
end

-- the crack modules read Vector2 and Random as engine globals, and contour finds mask beside it
const function load(path: string): any
  return luau.load(fs.readFile(path), {
    debugName = path,
    environment = {
      Vector2 = Vector2,
      Random = Random,
      script = { Parent = { mask = mask } },
      require = function(module: any)
        return module
      end,
    },
  })()
end

const network = load("shared/crack/network.luau")
const contour = load("shared/crack/contour.luau")

const MESH_MIN_WIDTH = 0.3
const STRIP_TOLERANCE = 0.03

const function v(x: number, y: number)
  return Vector2.new(x, y)
end

-- a network of the given paths, each sampled at the points it lists
const function netOf(paths: { any }): any
  const capsules = {}
  local extent = 0

  for _, path in paths do
    for i = 1, #path.points - 1 do
      table.insert(capsules, {
        a = path.points[i],
        b = path.points[i + 1],
        wa = path.widths[i],
        wb = path.widths[i + 1],
        ta = path.t[i],
        tb = path.t[i + 1],
        kind = path.kind,
      })
    end

    for _, p in path.points do
      extent = math.max(extent, math.abs(p.X), math.abs(p.Y))
    end
  end

  return { capsules = capsules, paths = paths, maxT = 10, extent = extent }
end

const function segmentDistance(p: any, a: any, b: any): number
  const ab = b - a
  const ll = ab:Dot(ab)
  const f = if ll > 1e-12 then math.clamp((p - a):Dot(ab) / ll, 0, 1) else 0

  return (p - (a + ab * f)).Magnitude
end

-- how far p lies outside the crack's wide stretches, the slits the walls' outline is traced around: each capsule
-- cut where it narrows past MESH_MIN_WIDTH
const function outsideWide(net: any, p: any): number
  local best = math.huge

  for _, c in net.capsules do
    if c.wa < MESH_MIN_WIDTH and c.wb < MESH_MIN_WIDTH then
      continue
    end

    local f0, f1 = 0, 1

    if c.wa < MESH_MIN_WIDTH then
      f0 = (MESH_MIN_WIDTH - c.wa) / (c.wb - c.wa)
    elseif c.wb < MESH_MIN_WIDTH then
      f1 = (MESH_MIN_WIDTH - c.wa) / (c.wb - c.wa)
    end

    const a, b = c.a:Lerp(c.b, f0), c.a:Lerp(c.b, f1)
    const wa, wb = c.wa + (c.wb - c.wa) * f0, c.wa + (c.wb - c.wa) * f1
    const ab = b - a
    const ll = ab:Dot(ab)
    const f = if ll > 1e-12 then math.clamp((p - a):Dot(ab) / ll, 0, 1) else 0

    best = math.min(best, (p - (a + ab * f)).Magnitude - (wa + (wb - wa) * f) / 2)
  end

  return best
end

const function nearestStrip(shapes: any, p: any): number
  local best = math.huge

  for _, strip in shapes.strips do
    for i = 1, #strip.c - 1 do
      best = math.min(best, segmentDistance(p, strip.c[i], strip.c[i + 1]))
    end
  end

  return best
end

-- the farthest any stretch of a thin crack lies from both its strip and the wide slits: a bare gap the mask leaves
-- open over the ground, or a strip straying from the opening the mask leaves it
const function worstBare(net: any, shapes: any): number
  local worst = 0

  for _, path in net.paths do
    for i = 1, #path.points - 1 do
      if path.widths[i] >= MESH_MIN_WIDTH or path.widths[i + 1] >= MESH_MIN_WIDTH then
        continue
      end

      for step = 0, 8 do
        const p = path.points[i]:Lerp(path.points[i + 1], step / 8)
        const bare = math.min(nearestStrip(shapes, p), math.max(outsideWide(net, p), 0))

        worst = math.max(worst, bare)
      end
    end
  end

  return worst
end

-- a main crack narrowing to its tip, a tail running on from the tip and a hairline from the tail's end
const function frayed(): any
  return netOf({
    { kind = "main", points = { v(0, 0), v(2, 0), v(4, 0) }, widths = { 1.2, 0.8, 0.31 }, t = { 0, 2, 4 } },
    {
      kind = "tail",
      points = { v(4, 0), v(4.5, 0.1), v(5, 0.2), v(5.5, 0.3), v(6, 0.4) },
      widths = { 0.24, 0.2, 0.16, 0.12, 0.09 },
      t = { 4, 4.5, 5, 5.5, 6 },
    },
    {
      kind = "hair",
      points = { v(6, 0.4), v(6.4, 0.8), v(6.8, 1.2) },
      widths = { 0.09, 0.06, 0.03 },
      t = { 6, 6.5, 7 },
    },
  })
end

describe("contour.build strips", function()
  test("runs a tail on from its slit and a hairline on from its tail, with no bare gap", function()
    const net = frayed()
    const shapes = contour.build(net, net.extent + 2)

    expect(#shapes.strips).toBe(2)

    const tail, hair = shapes.strips[1], shapes.strips[2]

    -- the tail starts on the slit's rim, the hairline on the tail's last point
    expect(math.abs(outsideWide(net, tail.c[1])) < 0.02).toBe(true)
    expect((hair.c[1] - tail.c[#tail.c]).Magnitude < 1e-6).toBe(true)
    expect(worstBare(net, shapes) < 0.02).toBe(true)
  end)

  test("rounds off only the free tip, so no lid hides the start of what a strip runs on into", function()
    const shapes = contour.build(frayed(), 9)
    const tail, hair = shapes.strips[1], shapes.strips[2]

    expect(tail.free).toEqual({ false, false })
    expect(hair.free).toEqual({ false, true })
  end)

  test("leaves no thin crack bare and keeps every strip inside the mask's opening, over many networks", function()
    local worst = 0

    for seed = 1, 4 do
      const net = network.generate(Random.new(seed * 7919), {
        rays = 4 + seed % 5,
        forks = 0.5,
        links = { Min = 1, Max = 2 },
        reachers = 0.85,
        fray = 1 + seed % 3,
        wobble = if seed % 2 == 0 then 1 else 2,
      })
      const shapes = contour.build(net, net.extent + 2)

      worst = math.max(worst, worstBare(net, shapes))
    end

    -- the strips may stray from the path by their tolerance, and the slits' rims are traced on a grid
    expect(worst <= STRIP_TOLERANCE + 0.01).toBe(true)
  end)
end)

describe("contour.build plates", function()
  test("keeps a small plate the slits close off, with its walls and in the mask", function()
    -- three slits 1.2 wide along a triangle of side 3 close off a plate of about 0.37 between them
    const a, b, c = v(0, 0), v(3, 0), v(1.5, 3 * math.sqrt(3) / 2)
    const function side(from: any, to: any, t: number): any
      return { kind = "main", points = { from, to }, widths = { 1.2, 1.2 }, t = { t, t + 3 } }
    end

    const net = netOf({ side(a, b, 0), side(b, c, 3), side(c, a, 6) })
    const shapes = contour.build(net, net.extent + 2)
    local holes = 0

    for _, loop in shapes.loops do
      if loop.hole then
        holes += 1
      end
    end

    expect(holes).toBe(1)

    -- the plate's middle lies under one of the mask's triangles
    const middle = (a + b + c) / 3
    const xs, ys, tris = shapes.mask.xs, shapes.mask.ys, shapes.mask.tris
    local covered = false

    for t = 1, #tris, 3 do
      const p1, p2, p3 = tris[t], tris[t + 1], tris[t + 2]
      const d1 = (xs[p2] - xs[p1]) * (middle.Y - ys[p1]) - (ys[p2] - ys[p1]) * (middle.X - xs[p1])
      const d2 = (xs[p3] - xs[p2]) * (middle.Y - ys[p2]) - (ys[p3] - ys[p2]) * (middle.X - xs[p2])
      const d3 = (xs[p1] - xs[p3]) * (middle.Y - ys[p3]) - (ys[p1] - ys[p3]) * (middle.X - xs[p3])

      if (d1 >= 0 and d2 >= 0 and d3 >= 0) or (d1 <= 0 and d2 <= 0 and d3 <= 0) then
        covered = true
      end
    end

    expect(covered).toBe(true)
  end)
end)
