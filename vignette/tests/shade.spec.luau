const hold = require("@batteries/shared/hold")
const roblox = require("@lune/roblox")
const shade = require("@batteries/vignette/shade")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

const BLACK = roblox.Color3.new(0, 0, 0)

const function near(a: number, b: number, within: number): boolean
  return math.abs(a - b) <= within
end

const function look(opacity: number, serial: number): shade.Look
  return { opacity = opacity, color = BLACK, size = 0.96, soft = 0.69, serial = serial }
end

-- the gradient's opacity `d` from the middle as the engine draws its keypoints: a straight line between each two
const function drawn(points: { { number } }, d: number): number
  const time = math.clamp(d / shade.SPAN, 0, 1)

  for i = 2, #points do
    const a, b = points[i - 1], points[i]

    if time <= b[1] then
      return 1 - (a[2] + (b[2] - a[2]) * (time - a[1]) / (b[1] - a[1]))
    end
  end

  return 1 - points[#points][2]
end

describe("shade.alpha", function()
  test("is clear in the middle, half way at the size and full past size plus soft", function()
    expect(shade.alpha(0, 0.96, 0.69)).toBe(0)
    expect(shade.alpha(0.27, 0.96, 0.69)).toBe(0)
    expect(near(shade.alpha(0.96, 0.96, 0.69), 0.5, 1e-9)).toBe(true)
    expect(shade.alpha(1.65, 0.96, 0.69)).toBe(1)
    expect(shade.alpha(3, 0.96, 0.69)).toBe(1)
  end)

  test("never darkens toward the middle, so no ring shows", function()
    local last = -1

    for i = 0, 150 do
      const alpha = shade.alpha(i / 100, 0.6, 0.3)

      expect(alpha >= last).toBe(true)
      last = alpha
    end
  end)

  test("a softness of 0 is a hard edge rather than a division by zero", function()
    expect(shade.alpha(0.79, 0.8, 0)).toBe(0)
    expect(shade.alpha(0.81, 0.8, 0)).toBe(1)
  end)
end)

describe("shade.keypoints", function()
  test("at the defaults draws the place's vignette texture as measured on screen, within 0.03 of opacity", function()
    -- the texture's darkening against the distance from the middle, read off a capture at ImageTransparency 0
    -- (2026-12-07). the place shows it at ImageTransparency 0.37, the default Strength's 0.63
    const measured = {
      { 0.5, 0.091 },
      { 0.7, 0.199 },
      { 0.9, 0.449 },
      { 1, 0.575 },
      { 1.2, 0.75 },
      { 1.4, 0.903 },
    }
    const points = shade.keypoints(0.96, 0.69)

    for _, point in measured do
      expect(near(0.63 * drawn(points, point[1]), 0.63 * point[2], 0.03)).toBe(true)
    end
  end)

  test("draw the smoothstep to within 0.006 everywhere on screen, in at most 20 keypoints in order", function()
    for _, shape in { { 0.96, 0.69 }, { 0.5, 0.1 }, { 1.3, 0.3 }, { 0.2, 1.2 }, { 2, 2 }, { 0, 0.4 } } do
      const size, soft = shape[1], shape[2]
      const points = shade.keypoints(size, soft)

      expect(#points <= 20).toBe(true)
      expect(points[1][1]).toBe(0)
      expect(points[#points][1]).toBe(1)

      for i = 2, #points do
        expect(points[i][1] > points[i - 1][1]).toBe(true)
      end

      for i = 0, 142 do
        const d = i / 100

        expect(near(drawn(points, d), shade.alpha(d, size, soft), 0.006)).toBe(true)
      end
    end
  end)

  test("a softness of 0 is a hard edge at the size", function()
    const points = shade.keypoints(0.8, 0)

    expect(drawn(points, 0.79)).toBe(0)
    expect(drawn(points, 0.81)).toBe(1)
  end)
end)

describe("shade.strongest", function()
  test("shows the most opaque, never the two stacked", function()
    const top = shade.strongest({ a = look(0.4, 1), b = look(0.63, 2), c = look(0.2, 3) })

    expect(top and top.opacity).toBe(0.63)
  end)

  test("gives a tie to the newest", function()
    const top = shade.strongest({ a = look(0.5, 7), b = look(0.5, 9), c = look(0.5, 8) })

    expect(top and top.serial).toBe(9)
  end)

  test("shows nothing once every vignette is clear or gone", function()
    expect(shade.strongest({})).toBe(nil)
    expect(shade.strongest({ a = look(0, 1), b = look(0, 2) })).toBe(nil)
  end)

  test("keeps the one shown until another is stronger by more than 0.01", function()
    const held, other = look(0.5, 1), look(0.505, 2)

    expect(shade.strongest({ a = held, b = other }, held)).toBe(held)
    expect(shade.strongest({ a = held, b = other })).toBe(other)

    other.opacity = 0.515

    expect(shade.strongest({ a = held, b = other }, held)).toBe(other)
  end)

  test("lets the one shown go once it is clear or gone", function()
    const held, other = look(0, 1), look(0.2, 2)

    expect(shade.strongest({ a = held, b = other }, held)).toBe(other)
    expect(shade.strongest({ b = other }, look(0.3, 3))).toBe(other)
  end)

  test("two overlapping plays show the stronger at each moment and leave the screen clean", function()
    -- one at 0.63 held 1 second, and a stronger one at 0.9 emitted 0.4 seconds in and held 0.3, both fading in
    -- over 0.25 and out over 0.5, stepped at 60 frames a second
    const first, second = hold.new(), hold.new()
    const looks: { [any]: shade.Look } = {}
    const dt = 1 / 60
    const shown: { [number]: number } = {}
    local firstHeld, secondHeld = true, false

    hold.add(first, "duration", function()
      return firstHeld
    end)
    hold.add(second, "duration", function()
      return secondHeld
    end)

    for frame = 1, 120 do
      const t = frame * dt

      firstHeld = t <= 1
      secondHeld = t >= 0.4 and t <= 0.7

      looks.first = if hold.done(first) then nil else look(0.63 * hold.step(first, dt, 0.25, 0.5), 1)

      if t >= 0.4 then
        looks.second = if hold.done(second) then nil else look(0.9 * hold.step(second, dt, 0.25, 0.5), 2)
      end

      const top = shade.strongest(looks)

      shown[frame] = if top then top.opacity else 0
    end

    -- the first at its peak, before the second comes in
    expect(near(shown[30], 0.63, 1e-6)).toBe(true)
    -- the second climbing, still under the first: the first shows, not the two together
    expect(near(shown[30], shown[27], 1e-6)).toBe(true)
    expect(near(shown[33], 0.63, 1e-6)).toBe(true)
    -- the second at its peak
    expect(near(shown[40], 0.9, 1e-6)).toBe(true)
    -- the second faded back under the first, which still holds
    expect(near(shown[58], 0.63, 1e-6)).toBe(true)
    -- the first half way out
    expect(near(shown[75], 0.315, 0.02)).toBe(true)
    -- both gone
    expect(shown[100]).toBe(0)
    expect(next(looks)).toBe(nil)
  end)
end)

describe("shade.follow", function()
  const RED = roblox.Color3.new(1, 0, 0)

  const function tinted(opacity: number, serial: number, color: any, size: number, soft: number): shade.Look
    return { opacity = opacity, color = color, size = size, soft = soft, serial = serial }
  end

  test("shows the first look at once, as it fades in from clear", function()
    const shown = shade.shown(BLACK)
    const red = tinted(0.1, 1, RED, 0.5, 0.25)

    shade.follow(shown, { red = red }, red, 1 / 60)

    expect(shown.top).toBe(red)
    expect(shown.color).toBe(RED)
    expect(shown.size).toBe(0.5)
    expect(shown.soft).toBe(0.25)
    expect(shown.opacity).toBe(0.1)
  end)

  test("eases from a fading red into a weaker black over EASE, with no jump as it takes over", function()
    const dt = 1 / 60
    const shown = shade.shown(BLACK)
    const red = tinted(0.9, 1, RED, 0.5, 0.25)
    const black = tinted(0.4, 2, BLACK, shade.quantize(0.96), shade.quantize(0.69))
    const looks = { red = red, black = black }

    shade.follow(shown, looks, red, dt)
    shade.follow(shown, looks, black, dt)

    expect(shown.top).toBe(red)

    -- the red fades under the black: the frame it hands over shows what the screen showed, and the ease runs on the
    -- black's own steps
    red.opacity = 0.35
    shade.follow(shown, looks, red, dt)

    expect(shown.top).toBe(black)
    expect(shown.color).toBe(RED)
    expect(shown.size).toBe(0.5)
    expect(shown.opacity).toBe(0.4)

    local frames = 0
    local lastSize = shown.size

    while shown.eased < 1 do
      shade.follow(shown, looks, red, dt)
      shade.follow(shown, looks, black, dt)
      frames += 1

      -- each frame moves the size a little and only once, so the gradient is built again at most once a frame
      expect(shown.size >= lastSize).toBe(true)
      expect(shown.size - lastSize < 0.15).toBe(true)
      expect(shown.size * 256 % 1).toBe(0)
      lastSize = shown.size
    end

    expect(frames).toBe(math.ceil(shade.EASE / dt))
    expect(shown.color).toBe(BLACK)
    expect(shown.size).toBe(black.size)
    expect(shown.soft).toBe(black.soft)
  end)

  test("two vignettes near the same strength do not trade the screen every frame", function()
    const shown = shade.shown(BLACK)
    const a = tinted(0.5, 1, RED, 0.5, 0.25)
    const b = tinted(0.5, 2, BLACK, 0.96, 0.69)
    const looks = { a = a, b = b }
    local trades = 0
    local last = nil

    for frame = 1, 240 do
      -- each wavers a little around 0.5, out of step with the other
      a.opacity = 0.5 + 0.004 * math.sin(frame * 0.7)
      b.opacity = 0.5 + 0.004 * math.cos(frame * 1.3)
      shade.follow(shown, looks, a, 1 / 60)
      shade.follow(shown, looks, b, 1 / 60)

      if last and shown.top ~= last then
        trades += 1
      end

      last = shown.top
    end

    expect(trades).toBe(0)
  end)
end)
