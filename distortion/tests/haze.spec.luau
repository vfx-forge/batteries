const haze = require("@batteries/distortion/haze")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

-- what a Highlight's fill does to a pixel: a blend, never a subtraction
const function blend(pixel: number, fill: number, opacity: number): number
  return pixel * (1 - opacity) + fill * opacity
end

describe("haze.through", function()
  test("lets everything through without density or a backdrop, and nothing of the sky", function()
    for _, pair in { { 0, 200 }, { 0.5, 0 } } do
      const kept, own = haze.through(pair[1], pair[2])

      expect(kept).toEqual({ 1, 1, 1 })
      expect(own).toEqual({ 1, 1, 1 })
    end

    const kept, own = haze.through(0.5, math.huge)

    expect(kept).toEqual({ 0, 0, 0 })
    expect(own).toEqual({ 0, 0, 0 })
  end)

  test("lets less through the further and the denser, blue least", function()
    local was = 1

    for distance = 10, 2000, 10 do
      const kept = haze.through(0.5, distance)

      expect(kept[1] < was).toBe(true)
      expect(kept[3] < kept[2] and kept[2] < kept[1]).toBe(true)
      was = kept[1]
    end

    expect((haze.through(0.6, 100))[1] < (haze.through(0.5, 100))[1]).toBe(true)
  end)
end)

describe("haze.counter", function()
  test("gives the backdrop it is laid for back as it shows without the glass", function()
    const color = haze.color(0, { 1, 1, 1 })

    for _, density in { 0.3, 0.4, 0.5, 0.6 } do
      for _, distance in { 20, 60, 171, 400 } do
        const kept, own = haze.through(density, distance)
        const fill, opacity = haze.counter(kept, own, color)

        for i = 1, 3 do
          -- the backdrop as the model has it, then through the glass and under the fill
          const ground = ({ 64 / 255, 66 / 255, 71 / 255 })[i]
          const want = color[i] + (ground - color[i]) * own[i]
          const seen = color[i] + (want - color[i]) * kept[i]

          -- to within a level: a haze too faint for a fill is left as it is
          expect(math.abs(blend(seen, fill[i], opacity) - want) < 1 / 255).toBe(true)
        end
      end
    end
  end)

  test("lays nothing where there is no haze, and nothing for the sky", function()
    const color = haze.color(0, { 1, 1, 1 })
    const _, none = haze.counter({ 1, 1, 1 }, { 1, 1, 1 }, color)
    const _, sky = haze.counter({ 0, 0, 0 }, { 0, 0, 0 }, color)

    expect(none).toBe(0)
    expect(sky).toBe(0)
  end)

  test("is a fill a Highlight can draw", function()
    for _, amount in { 0, 0.5, 1, 3 } do
      for _, density in { 0.3, 0.5, 0.7, 1 } do
        const kept, own = haze.through(density, 150)
        const fill, opacity = haze.counter(kept, own, haze.color(amount, { 1, 0.6, 0.3 }))

        expect(opacity >= 0 and opacity <= 1).toBe(true)

        for i = 1, 3 do
          expect(fill[i] >= 0 and fill[i] <= 1).toBe(true)
        end
      end
    end
  end)

  test("takes less off a backdrop brighter than the ground and none off one past the haze", function()
    const color = haze.color(0, { 1, 1, 1 })
    const kept, own = haze.through(0.5, 171)
    const _, full = haze.counter(kept, own, color, 0.2)
    const _, ground = haze.counter(kept, own, color, 0.357)
    const _, between = haze.counter(kept, own, color, 0.4)
    const _, bright = haze.counter(kept, own, color, 0.8)

    expect(full > 0).toBe(true)
    expect(full).toBe(ground)
    expect(between > 0 and between < ground).toBe(true)
    expect(bright).toBe(0)
  end)
end)

describe("haze.over", function()
  test("draws as the two fills laid one after the other", function()
    const under, beneath = { 0.1, 0.05, 0 }, 0.1
    const color, opacity = { 1, 0, 0 }, 0.4
    const fill, total = haze.over(under, beneath, color, opacity)

    for _, pixel in { 0, 0.3, 0.7, 1 } do
      for i = 1, 3 do
        const twice = blend(blend(pixel, under[i], beneath), color[i], opacity)

        expect(math.abs(blend(pixel, fill[i], total) - twice) < 1e-9).toBe(true)
      end
    end
  end)

  test("is the rows' own fill with no haze under it", function()
    const fill, total = haze.over({ 0, 0, 0 }, 0, { 0.2, 0.4, 0.6 }, 0.5)

    expect(total).toBe(0.5)
    expect(math.abs(fill[2] - 0.4) < 1e-9).toBe(true)
  end)
end)

describe("haze.ease", function()
  test("takes the first fill at once", function()
    const state = haze.eased()
    const fill, opacity = haze.ease(state, 5, { 0.2, 0.1, 0 }, 0.1)

    expect(opacity).toBe(0.1)
    expect(math.abs(fill[1] - 0.2) < 1e-9).toBe(true)
  end)

  test("follows a jump over a few frames, never past it", function()
    const state = haze.eased()

    haze.ease(state, 0, { 0, 0, 0 }, 0.1)

    local was = 0.1
    local frames = 0

    while was > 0.001 and frames < 600 do
      const _, opacity = haze.ease(state, 1 / 60, { 0, 0, 0 }, 0)

      expect(opacity <= was).toBe(true)
      was = opacity
      frames += 1
    end

    -- two thirds of the way in about EASE, all of it within half a second
    expect(frames > 4 and frames <= 30).toBe(true)
  end)

  test("draws the glass a straight line between the two blends", function()
    const state = haze.eased()

    haze.ease(state, 0, { 0, 0, 0 }, 0.1)

    const fill, opacity = haze.ease(state, 0.12, { 1, 1, 1 }, 0.2)
    const k = 1 - math.exp(-1)

    for _, pixel in { 0, 0.4, 1 } do
      const from = pixel * 0.9
      const to = pixel * 0.8 + 0.2
      const shown = pixel * (1 - opacity) + fill[1] * opacity

      expect(math.abs(shown - (from + (to - from) * k)) < 1e-9).toBe(true)
    end
  end)
end)

describe("haze.laid", function()
  test("lays none of the fill at full strength and all of it as the glass fades to nothing", function()
    expect(haze.laid(0.1, 1)).toBe(0)
    expect(haze.laid(0.1, 2)).toBe(0)
    expect(haze.laid(0.1, 0)).toBe(0.1)
    expect(haze.laid(0.1, -1)).toBe(0.1)

    local was = 0

    for step = 1, 10 do
      const now = haze.laid(0.1, 1 - step / 10)

      expect(now > was).toBe(true)
      was = now
    end
  end)
end)
