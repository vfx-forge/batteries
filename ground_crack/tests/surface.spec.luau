const surface = require("@batteries/ground_crack/surface")
const harness = require("@tests/harness")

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
