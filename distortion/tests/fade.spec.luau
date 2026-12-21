const fade = require("@batteries/distortion/fade")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

const function near(a: number, b: number): boolean
  return math.abs(a - b) <= 1e-9
end

describe("fade.envelope", function()
  test("comes in over the fade in and holds while nothing lets it go", function()
    expect(fade.envelope(0, 0.25, 0.5, nil)).toBe(0)
    expect(fade.envelope(0.125, 0.25, 0.5, nil)).toBe(0.5)
    expect(fade.envelope(0.25, 0.25, 0.5, nil)).toBe(1)
    expect(fade.envelope(60, 0.25, 0.5, nil)).toBe(1)
  end)

  test("holds most of its strength at the start of the fade out and is gone at its end", function()
    expect(fade.envelope(1, 0.25, 0.5, 1)).toBe(1)
    expect(fade.envelope(1.25, 0.25, 0.5, 1)).toBe(0.75)
    expect(fade.envelope(1.5, 0.25, 0.5, 1)).toBe(0)
    expect(fade.envelope(9, 0.25, 0.5, 1)).toBe(0)
  end)

  test("snaps at 0 seconds of fade", function()
    expect(fade.envelope(0, 0, 0, 0)).toBe(0)
    expect(fade.envelope(0, 0, 0.5, 0)).toBe(1)
    expect(fade.envelope(1, 0, 0, 2)).toBe(1)
    expect(fade.envelope(2, 0, 0, 2)).toBe(0)
  end)
end)

describe("a piece's size", function()
  test("grows from its share to full size over the grow time", function()
    expect(fade.grown(0, 0.2, 0.5)).toBe(0.2)
    expect(near(fade.grown(0.25, 0.2, 0.5), 0.8)).toBe(true)
    expect(fade.grown(0.5, 0.2, 0.5)).toBe(1)
    expect(fade.grown(0, 0.2, 0)).toBe(1)
  end)

  test("reaches the fade size as the fade out ends, and only from the release", function()
    expect(fade.shrunk(5, 0.5, nil, 0.5)).toBe(1)
    expect(fade.shrunk(1, 0.5, 1, 0.5)).toBe(1)
    expect(fade.shrunk(1.25, 0.5, 1, 0.5)).toBe(0.75)
    expect(fade.shrunk(1.5, 0.5, 1, 0.5)).toBe(0.5)
    expect(fade.shrunk(1.5, 0.5, 1, 1.5)).toBe(1.5)
  end)

  test("grows from nothing over the first of a fade in and shrinks to nothing over the last of a fade out", function()
    expect(fade.tail(1)).toBe(1)
    expect(fade.tail(0.3)).toBe(1)
    expect(fade.tail(0)).toBe(0)
    expect(fade.tail(-1)).toBe(0)

    local was = 1

    for step = 1, 30 do
      const now = fade.tail(0.3 - step * 0.01)

      expect(now < was).toBe(true)
      was = now
    end
  end)

  test("is whole while a distortion is held, whatever its strength row says", function()
    expect(fade.tail(fade.envelope(30, 0.2, 0.4, nil))).toBe(1)
    expect(fade.tail(fade.envelope(0.5, 0.2, 0.4, 1))).toBe(1)
  end)
end)

describe("fade.lanes", function()
  test("leaves a single emit's timeline as it is", function()
    -- in over 0.2, then out: the hold and the release are both the end of the fade in
    for step = 0, 12 do
      const elapsed = step * 0.05

      expect(near(fade.lanes(elapsed, 0.2, 0.2), elapsed)).toBe(true)
    end
  end)

  test("waits at the hold while a distortion is kept on, and plays the end from its release", function()
    expect(fade.lanes(0.5, 1.5, nil)).toBe(0.5)
    expect(fade.lanes(30, 1.5, nil)).toBe(1.5)
    expect(fade.lanes(30, 1.5, 31)).toBe(1.5)
    expect(fade.lanes(31, 1.5, 31)).toBe(1.5)
    expect(near(fade.lanes(31.25, 1.5, 31), 1.75)).toBe(true)
  end)

  test("plays the end from the release of one let go before its hold", function()
    expect(near(fade.lanes(0.75, 1.5, 0.5), 1.75)).toBe(true)
  end)
end)

describe("fade.cover", function()
  test("shows nothing at an opacity of 0, however far in the glass is", function()
    for step = 0, 10 do
      expect(fade.cover(0, step / 10)).toBe(1)
    end

    expect(fade.cover(-3, 1)).toBe(1)
  end)

  test("is the opacity asked for while the glass is all the way in", function()
    expect(near(fade.cover(0.4, 1), 0.6)).toBe(true)
    expect(fade.cover(1, 1)).toBe(0)
  end)

  test("stops at solid past an opacity of 1, where the engine would take the backdrop away from the color", function()
    expect(fade.cover(2, 1)).toBe(0)
    expect(fade.cover(7, 1)).toBe(0)
    expect(fade.cover(2, 0.5)).toBe(0.5)
  end)

  test("is scaled by the glass's strength, so a fill goes with a Strength tweened to 0", function()
    expect(fade.cover(1, 0.5)).toBe(0.5)
    expect(near(fade.cover(0.4, 0.5), 0.8)).toBe(true)
    expect(fade.cover(1, 0)).toBe(1)
  end)

  test("never takes a strength outside 0 to 1", function()
    expect(near(fade.cover(0.4, 5), 0.6)).toBe(true)
    expect(fade.cover(0.4, -1)).toBe(1)
  end)

  test("goes with the glass over its fade out and is gone when the glass is", function()
    const fadeIn, fadeOut, release = 0.25, 0.5, 1

    expect(near(fade.cover(0.4, fade.envelope(0.125, fadeIn, fadeOut, release)), 0.8)).toBe(true)
    expect(near(fade.cover(0.4, fade.envelope(0.6, fadeIn, fadeOut, release)), 0.6)).toBe(true)
    expect(near(fade.cover(0.4, fade.envelope(1.25, fadeIn, fadeOut, release)), 0.7)).toBe(true)
    expect(fade.cover(0.4, fade.envelope(1.5, fadeIn, fadeOut, release))).toBe(1)

    local was = fade.cover(2, 1)

    for step = 1, 40 do
      const t = release + step / 80
      const now = fade.cover(2, fade.envelope(t, fadeIn, fadeOut, release))

      expect(now >= was).toBe(true)
      was = now
    end

    expect(was).toBe(1)
  end)
end)
