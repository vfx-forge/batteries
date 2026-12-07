const fs = require("@lune/fs")
const luau = require("@lune/luau")
const roblox = require("@lune/roblox")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

const Vector2 = roblox.Vector2

-- the codec reads vectors back with the engine's Vector2, which lune keeps in @lune/roblox rather than as a global
const codec = luau.load(fs.readFile("viewport_stencil/codec.luau"), {
  debugName = "codec",
  environment = { Vector2 = Vector2 },
})()

const function v(x: number, y: number)
  return Vector2.new(x, y)
end

const NET = {
  maxT = 17.25,
  extent = 15.5,
  paths = {
    { kind = "main", points = { v(0, 0), v(3.5, -1.25), v(9, 2) }, widths = { 2.6, 1.9, 0.3 }, t = { 0, 3.6, 9.4 } },
    { kind = "hair", points = { v(1, 1), v(2, 2) }, widths = { 0.1, 0.05 }, t = { 4, 5 } },
    { kind = "main", points = { v(-0.5, 0.25), v(-7, -7.75) }, widths = { 2.4, 0.3 }, t = { 0.5, 11 } },
  },
}

const SHAPES = {
  loops = {
    {
      rim = { v(1, 0), v(0, 1), v(-1, 0) },
      c = { v(0.5, 0), v(0, 0.5), v(-0.5, 0) },
      w = { 1, 1.5, 2 },
      t = { 0.25, 0.5, 0.75 },
      hole = false,
    },
    {
      rim = { v(4, 4), v(5, 4), v(5, 5), v(4, 5) },
      c = { v(4.5, 4.5), v(4.5, 4.5), v(4.5, 4.5), v(4.5, 4.5) },
      w = { 0.4, 0.4, 0.4, 0.4 },
      t = { 2, 2.5, 3, 3.5 },
      hole = true,
    },
  },
  strips = {
    {
      c = { v(6, 0), v(7, 0.5) },
      w = { 0.2, 0.1 },
      t = { 8, 9 },
      nrm = { v(0, 1), v(-0.4472, 0.8944) },
      free = { false, true },
    },
    { c = { v(1, 1), v(2, 1) }, w = { 0.1, 0.05 }, t = { 3, 4 }, nrm = { v(0, 1), v(0, 1) }, free = { true, false } },
  },
  mask = { xs = { -20, 20, 20, -20, 0.125 }, ys = { -20, -20, 20, 20, 0.5 }, tris = { 1, 2, 5, 2, 3, 5, 3, 4, 5 } },
}

describe("codec shapes", function()
  test("reads back the main cracks, loops, strips and mask it wrote", function()
    const net, shapes = codec.readShapes(codec.writeShapes(NET, SHAPES))

    expect(net.maxT).toBe(NET.maxT)
    expect(#net.paths).toBe(2)
    expect(net.paths[1]).toEqual(NET.paths[1])
    expect(net.paths[2]).toEqual(NET.paths[3])
    expect(shapes.loops).toEqual(SHAPES.loops)
    expect(shapes.strips).toEqual(SHAPES.strips)
    expect(shapes.mask).toEqual(SHAPES.mask)
  end)

  test("reads back a crack with no slit and no main crack", function()
    const empty = { loops = {}, strips = {}, mask = { xs = {}, ys = {}, tris = {} } }
    const net, shapes = codec.readShapes(codec.writeShapes({ maxT = 0, paths = {} }, empty))

    expect(net).toEqual({ maxT = 0, paths = {} })
    expect(shapes).toEqual(empty)
  end)

  test("fills the buffer it sizes exactly", function()
    const written = codec.writeShapes(NET, SHAPES)
    const net, shapes = codec.readShapes(written)

    expect(buffer.len(codec.writeShapes(net, shapes))).toBe(buffer.len(written))
  end)
end)

describe("codec field", function()
  test("reads back each named buffer whole", function()
    const side = 3
    const names = { "core", "t", "alpha" }
    const f = { side = side, half = 4.75 }

    for i, name in names do
      const b = buffer.create(side * side * 4)

      for p = 0, side * side - 1 do
        buffer.writef32(b, p * 4, i * 100 + p + 0.5)
      end

      f[name] = b
    end

    const back = codec.readField(codec.writeField(f, names), names)

    expect(back.side).toBe(side)
    expect(back.half).toBe(4.75)

    for _, name in names do
      expect(buffer.tostring(back[name])).toBe(buffer.tostring(f[name]))
    end
  end)
end)
