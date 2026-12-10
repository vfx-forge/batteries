const fs = require("@lune/fs")
const luau = require("@lune/luau")
const ahead = require("@batteries/ground_crack/ahead")
const harness = require("@tests/harness")

const cache = luau.load(fs.readFile("ground_crack/cache.luau"), { debugName = "cache" })()

const test, expect, describe = harness.test, harness.expect, harness.describe

-- an attachment's WorldCFrame as its twelve numbers: a place, unturned
const function frame(x: number, y: number, z: number): { number }
  return { x, y, z, 1, 0, 0, 0, 1, 0, 0, 0, 1 }
end

const function rows(changed: { [string]: any }?): any
  const out: { [string]: any } = {
    Style = "Crater",
    Filter = "None",
    FilterTag = "",
    CollisionGroup = "Default",
    Radius = 15,
    Length = 30,
    StartWidth = 8,
    EndWidth = 3,
    ChunkSize = 1,
    Range = 20,
    Direction = { X = 0, Y = 0, Z = -1 },
    RespectCanCollide = true,
    -- rows that change no cut's place
    FadeIn = 0.3,
    EmitDelay = 0,
  }

  for name, value in changed or {} do
    out[name] = value
  end

  return out
end

-- the key an emit and a prepare both look a place up under
const function key(at: { number }, of: any): string
  return cache.key(ahead.spot(at, of))
end

describe("ahead.spot", function()
  test("a prepare and the emit after it, the instance where it stood, ask with one key", function()
    expect(key(frame(4, 0.5, -9), rows())).toBe(key(frame(4, 0.5, -9), rows()))
    expect(key(frame(4, 0.5, -9), rows({ FadeIn = 2, EmitDelay = 1 }))).toBe(key(frame(4, 0.5, -9), rows()))
  end)

  test("an attachment that moved or turned is another place, however little", function()
    const turned = frame(4, 0.5, -9)

    turned[4], turned[6] = math.cos(0.01), math.sin(0.01)

    expect(key(frame(4, 0.5, -9), rows()) == key(frame(4, 0.5 + 1e-9, -9), rows())).toBe(false)
    expect(key(frame(4, 0.5, -9), rows()) == key(turned, rows())).toBe(false)
  end)

  test("each row that changes where the crack lies or what it breaks is another place", function()
    const base = key(frame(0, 0, 0), rows())

    for name, value in
      {
        Style = "Fissure",
        Filter = "Include Tag",
        FilterTag = "Floor",
        CollisionGroup = "Ground",
        Radius = 16,
        Length = 31,
        StartWidth = 9,
        EndWidth = 4,
        ChunkSize = 1.5,
        Range = 21,
        Direction = { X = 1, Y = 0, Z = 0 },
        RespectCanCollide = false,
      } :: { [string]: any }
    do
      expect(`{name} {key(frame(0, 0, 0), rows({ [name] = value })) == base}`).toBe(`{name} false`)
    end
  end)
end)

describe("ahead.seed", function()
  test("a place nothing played at has none", function()
    ahead.close()

    expect(ahead.seed("here")).toBe(nil)
  end)

  test("the seed a prepare draws for a place is the one its next emit takes, and a prepare again", function()
    ahead.close()
    ahead.note("here", 4711)

    expect(ahead.seed("here")).toBe(4711)
    expect(ahead.seed("here")).toBe(4711)
    expect(ahead.seed("there")).toBe(nil)
  end)

  test("a place that played with nothing cut ahead says so", function()
    ahead.close()
    ahead.note("here", false)

    expect(ahead.seed("here")).toBe(false)
  end)

  test("only so many places are remembered", function()
    ahead.close()

    for i = 1, 32 do
      ahead.note(`place {i}`, i)
    end

    expect(ahead.seed("place 1")).toBe(1)

    ahead.note("one more", 33)

    expect(ahead.seed("place 1")).toBe(nil)
    expect(ahead.seed("one more")).toBe(33)
  end)
end)

describe("ahead's places past the limit", function()
  test("the place asked for longest ago goes, and the rest keep their seeds", function()
    ahead.close()

    for i = 1, 32 do
      ahead.note(`place {i}`, i)
    end

    -- asked for again, so the second is now the oldest
    ahead.note("place 1", 1)
    ahead.note("one more", 33)

    expect(ahead.seed("place 2")).toBe(nil)
    expect(ahead.seed("place 1")).toBe(1)
    expect(ahead.seed("place 3")).toBe(3)
    expect(ahead.seed("place 32")).toBe(32)
    expect(ahead.seed("one more")).toBe(33)
  end)

  test("a place whose cut still runs is never let go, nor its seed and barred floors", function()
    ahead.close()
    ahead.note("cutting", 7)
    ahead.bar("cutting", "a floor")

    const cut = ahead.begin("cutting", "seed 7", 0)

    for i = 1, 40 do
      ahead.note(`place {i}`, i)
    end

    expect(ahead.cutting("cutting")).toBe(true)
    expect(ahead.seed("cutting")).toBe(7)
    expect((ahead.barred("cutting") :: any)["a floor"]).toBe(true)
    expect(ahead.seed("place 1")).toBe(nil)
    expect(ahead.seed("place 40")).toBe(40)

    -- made, it is a place like any other
    ahead.finish(cut, 0)

    for i = 41, 80 do
      ahead.note(`place {i}`, i)
    end

    expect(ahead.seed("cutting")).toBe(nil)
  end)

  test("a seed noted since a crack started is told from the one it read", function()
    ahead.close()

    const before = ahead.noted("here")

    expect(before).toBe(0)
    ahead.note("here", 5)
    expect(ahead.noted("here")).toBe(before + 1)
    ahead.note("here", 5)
    expect(ahead.noted("here")).toBe(before + 2)
  end)
end)

describe("ahead.bar", function()
  test("a floor the engine would not cut is left out at its place alone", function()
    ahead.close()

    const floor = {}

    expect(ahead.barred("here")).toBe(nil)

    ahead.bar("here", floor)

    expect(ahead.barred("here")[floor]).toBe(true)
    expect(ahead.barred("there")).toBe(nil)
  end)

  test("a place keeps its seed and its cut as a floor is barred", function()
    ahead.close()
    ahead.note("here", 9)
    ahead.finish(ahead.begin("here", "seed 9", 0), 0)
    ahead.bar("here", {})

    expect(ahead.seed("here")).toBe(9)
    expect(ahead.begin("here", "seed 9", 0)).toBe(nil)
  end)
end)

describe("ahead.begin", function()
  test("the same cut is not started while it runs, nor once it is kept", function()
    ahead.close()

    const cut = ahead.begin("here", "seed 1", 0)

    expect(cut ~= nil).toBe(true)
    expect(ahead.cutting("here")).toBe(true)
    expect(ahead.begin("here", "seed 1", 0)).toBe(nil)

    ahead.finish(cut, 0)

    expect(ahead.cutting("here")).toBe(false)
    expect(ahead.begin("here", "seed 1", 0)).toBe(nil)
  end)

  test("a cut is made again once the cache has let something go", function()
    ahead.close()
    ahead.finish(ahead.begin("here", "seed 1", 0), 3)

    expect(ahead.begin("here", "seed 1", 3)).toBe(nil)
    expect(ahead.begin("here", "seed 1", 4) ~= nil).toBe(true)
  end)

  test("a row, a floor or a seed that changed is another cut", function()
    ahead.close()

    const first = ahead.begin("here", "seed 1", 0)
    const second = ahead.begin("here", "seed 2", 0)

    expect(second ~= nil).toBe(true)

    -- the older cut ending does not pass for the newer one's
    ahead.finish(first, 0)

    expect(ahead.cutting("here")).toBe(true)
    expect(ahead.begin("here", "seed 2", 0)).toBe(nil)
    expect(ahead.begin("here", "seed 1", 0) ~= nil).toBe(true)
  end)

  test("a cut that ended before it was made starts over", function()
    ahead.close()

    const cut = ahead.begin("here", "seed 1", 0)

    ahead.cancel("here", cut)

    expect(ahead.cutting("here")).toBe(false)
    expect(ahead.begin("here", "seed 1", 0) ~= nil).toBe(true)
  end)

  test("a cut that was made stays made when what held it lets go", function()
    ahead.close()

    const cut = ahead.begin("here", "seed 1", 0)

    ahead.finish(cut, 0)
    ahead.cancel("here", cut)

    expect(ahead.begin("here", "seed 1", 0)).toBe(nil)
  end)

  test("a place keeps its seed through its cuts", function()
    ahead.close()
    ahead.note("here", 9)
    ahead.finish(ahead.begin("here", "seed 9", 0), 0)

    expect(ahead.seed("here")).toBe(9)
  end)
end)
