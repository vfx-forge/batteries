const fog = require("@batteries/lighting/fog")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

describe("fog.range", function()
  test("leaves the place's fog as it is at 0", function()
    const start, finish = fog.range(0, 100000, 0)

    expect(start).toBe(0)
    expect(finish).toBe(100000)
  end)

  test("shows a haze at 0.3 on a place with the default fog", function()
    const _, finish = fog.range(0, 100000, 0.3)

    expect(finish > 500 and finish < 3000).toBe(true)
  end)

  test("ends at a wall a few dozen studs off at 1", function()
    const start, finish = fog.range(0, 100000, 1)

    expect(math.abs(finish - 30) < 1e-6).toBe(true)
    expect(start).toBe(0)
  end)

  test("comes in steadily as it thickens, with no jump off 0", function()
    local was = 100000

    for step = 1, 100 do
      const _, finish = fog.range(0, 100000, step / 100)

      expect(finish < was).toBe(true)
      was = finish
    end

    const _, first = fog.range(0, 100000, 1e-4)

    expect(first > 90000).toBe(true)
  end)

  test("keeps a place's own denser fog and its start before its end", function()
    const _, dense = fog.range(0, 20, 0.8)

    expect(dense).toBe(20)

    const start, finish = fog.range(5000, 8000, 0.6)

    expect(start <= finish).toBe(true)
  end)
end)

describe("fog.density", function()
  test("thickens an Atmosphere toward its full density and never thins one", function()
    expect(fog.density(0.3, 0)).toBe(0.3)
    expect(math.abs(fog.density(0.3, 1) - 0.9) < 1e-9).toBe(true)
    expect(fog.density(0.95, 0.5)).toBe(0.95)
  end)
end)
