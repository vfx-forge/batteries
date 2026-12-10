const fs = require("@lune/fs")
const luau = require("@lune/luau")
const roblox = require("@lune/roblox")
const harness = require("@tests/harness")

const Instance = roblox.Instance
const Vector3 = roblox.Vector3

const cache = luau.load(fs.readFile("ground_crack/cache.luau"), { debugName = "cache" })()

const test, expect, describe = harness.test, harness.expect, harness.describe

const function block(x: number): any
  const part = Instance.new("Part")

  part.Size = Vector3.new(x, 1, 1)

  return part
end

describe("cache.key", function()
  test("answers the same numbers with the same key", function()
    expect(cache.key("hole", { 1, 2.5, -3 })).toBe(cache.key("hole", { 1, 2.5, -3 }))
  end)

  test("tells apart numbers a rounding would join", function()
    const near = 0.1 + 0.2

    expect(cache.key("hole", { 0.3 }) == cache.key("hole", { near })).toBe(false)
    expect(cache.key("hole", { 1, 2 }) == cache.key("hole", { 2, 1 })).toBe(false)
    expect(cache.key("hole", { 1 }) == cache.key("hole", { 1, 0 })).toBe(false)
  end)

  test("tells apart the words", function()
    expect(cache.key("hole", { 1 }) == cache.key("lid", { 1 })).toBe(false)
  end)
end)

describe("cache.sign", function()
  test("changes with the part's size and adds its numbers", function()
    const a, b = {}, {}

    expect(cache.sign(block(4), a)).toBe(cache.sign(block(5), b))
    expect(#a).toBe(20)
    expect(cache.key("", a) == cache.key("", b)).toBe(false)
  end)
end)

describe("cache.take", function()
  test("answers nothing for a key never kept", function()
    cache.close()

    expect(cache.take("none")).toBe(nil)
  end)

  test("answers copies, with the tags, and keeps its own", function()
    cache.close()

    const made = { block(2), block(3) }

    cache.keep("cut", made, { 7, 9 })
    made[1]:Destroy()

    const first, tags = cache.take("cut")

    expect(#first).toBe(2)
    expect(first[1].Size.X).toBe(2)
    expect(first[2].Size.X).toBe(3)
    expect(tags[1]).toBe(7)
    expect(tags[2]).toBe(9)

    first[1].Size = Vector3.new(50, 1, 1)
    first[2]:Destroy()

    const second = cache.take("cut")

    expect(second[1] == first[1]).toBe(false)
    expect(second[1].Size.X).toBe(2)
    expect(second[2].Size.X).toBe(3)
  end)

  test("keeps a cut that left nothing as one", function()
    cache.close()
    cache.keep("all", {})

    expect(#cache.take("all")).toBe(0)
  end)

  test("lets go of the cuts asked for longest ago first", function()
    cache.close()

    const function many(count: number): { any }
      const parts = {}

      for i = 1, count do
        parts[i] = block(1)
      end

      return parts
    end

    cache.keep("first", many(300))
    cache.keep("second", many(300))
    cache.take("first")
    cache.keep("third", many(300))

    expect(cache.take("second")).toBe(nil)
    expect(#cache.take("first")).toBe(300)
    expect(#cache.take("third")).toBe(300)
  end)

  test("counts each cut let go for room, and none for a key kept over", function()
    cache.close()

    const before = cache.lost()

    cache.keep("first", { block(1) })
    cache.keep("first", { block(2) })

    expect(cache.lost()).toBe(before)

    const many = {}

    for i = 1, 800 do
      many[i] = block(1)
    end

    cache.keep("second", many)

    expect(cache.take("first")).toBe(nil)
    expect(cache.lost()).toBe(before + 1)

    cache.close()

    expect(cache.lost()).toBe(before + 2)
  end)

  test("holds nothing once closed", function()
    cache.keep("cut", { block(1) })
    cache.close()

    expect(cache.take("cut")).toBe(nil)
  end)
end)
