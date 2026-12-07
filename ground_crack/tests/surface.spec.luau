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

describe("surface.span", function()
  -- whether a number of studs is a whole number of periods
  const function onPattern(studs: number, period: number): boolean
    const share = studs / period

    return math.abs(share - math.round(share)) < 1e-6
  end

  test("starts on the pattern and puts its middle on it", function()
    const first, last = surface.span(1024, 290, 410, 25)

    expect(first).toBe(274)
    expect(last).toBe(424)
    expect(onPattern(1024 - first, 25)).toBe(true)
    expect(onPattern(1024 - (first + last) / 2, 25)).toBe(true)
  end)

  test("holds the holes for any period", function()
    for _, period in { 4, 10, 25, 33.5, 100 } do
      for _, hole in { { -1000, -990 }, { -3, 3 }, { 600, 700 }, { 1000, 1020 } } do
        const first, last = surface.span(1024, hole[1], hole[2], period)

        expect(first <= hole[1] and last >= hole[2]).toBe(true)
        expect(first >= -1024 and last <= 1024).toBe(true)
        expect(first == -1024 or onPattern(1024 - first, period)).toBe(true)
        expect(onPattern(1024 - (first + last) / 2, period) or (first == -1024 and last == 1024)).toBe(true)
      end
    end
  end)

  test("reaches the floor's edge when the period is unknown", function()
    local first, last = surface.span(1024, 290, 410, nil)

    expect(first).toBe(-1024)
    expect(last).toBe(410)

    first, last = surface.span(50, -80, 80, nil)

    expect(first).toBe(-50)
    expect(last).toBe(50)
  end)

  test("takes the whole axis when no span fits", function()
    const first, last = surface.span(100, -95, 95, 30)

    expect(first).toBe(-100)
    expect(last).toBe(100)
  end)
end)
