const field = require("@batteries/viewport_stencil/field")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

-- one crack 10 long from the center, as wide as a main crack's root there and thin at its tip
const ROOT = 2.6
const NET = {
  maxT = 10,
  extent = 10,
  capsules = {
    { a = { X = 0, Y = 0 }, b = { X = 10, Y = 0 }, wa = ROOT, wb = 0.3, ta = 0, tb = 10, kind = "main" },
  },
}

-- every pixel the glow lights, with its reveal time and its distance from the crack's start
const function litPixels(): { { t: number, distance: number } }
  const baked = field.bake(NET, 3, 1)
  const px = 2 * baked.half / baked.side
  const out = {}

  for v = 0, baked.side - 1 do
    for u = 0, baked.side - 1 do
      const o = (v * baked.side + u) * 4

      if buffer.readf32(baked.alpha, o) > 0 then
        const x, y = -baked.half + (u + 0.5) * px, -baked.half + (v + 0.5) * px

        table.insert(out, { t = buffer.readf32(baked.t, o), distance = math.sqrt(x * x + y * y), px = px })
      end
    end
  end

  return out
end

describe("glow field", function()
  test("lights nothing farther from the start than the crack has run", function()
    local farthest = 0

    for _, pixel in litPixels() do
      -- past the crack's end every pixel opens with it, at Growth 1
      if pixel.t < NET.maxT then
        farthest = math.max(farthest, pixel.distance - pixel.t - ROOT / 2 - pixel.px)
      end
    end

    expect(farthest <= 0).toBe(true)
  end)

  test("lights every pixel by the crack's end, so Growth 1 shows the whole glow", function()
    local latest = 0

    for _, pixel in litPixels() do
      latest = math.max(latest, pixel.t)
    end

    expect(latest <= NET.maxT).toBe(true)
  end)
end)
