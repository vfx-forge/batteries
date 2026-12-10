const fs = require("@lune/fs")
const luau = require("@lune/luau")
const roblox = require("@lune/roblox")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

const THROUGH = roblox.Enum.HighlightDepthMode.AlwaysOnTop
const BEHIND = roblox.Enum.HighlightDepthMode.Occluded
const WHITE = roblox.Color3.new(1, 1, 1)

-- an instance or a service standing in for the engine's: any child of it is another
const function anything()
  const made = {}

  return setmetatable(made, {
    __index = function()
      return made
    end,
  })
end

-- the module as Studio loads it, with the engine stood in: only what it does to a Highlight is read here
const function load()
  return luau.load(fs.readFile("distortion/layers.luau"), {
    debugName = "layers",
    environment = {
      Enum = roblox.Enum,
      Color3 = roblox.Color3,
      script = anything(),
      game = { GetService = anything },
      require = function()
        return {}
      end,
    },
  })()
end

-- a glass as far as its Highlight goes, made as layers.new makes it, and every write the Highlight took
const function glass()
  const writes = {}
  const state = { Enabled = false, DepthMode = THROUGH }

  const highlight = setmetatable({}, {
    __index = state,
    __newindex = function(_, property: string, value: any)
      state[property] = value
      table.insert(writes, property)
    end,
  })

  return { cover = { highlight = highlight, shown = false, written = {} } }, state, writes
end

describe("the glass's Highlight", function()
  test("is off and as it was made once nothing is asked of it, a depth written for a fill gone with it", function()
    const layers = load()
    const self, state = glass()

    layers.cover(self, WHITE, 0.5, WHITE, 1, BEHIND)

    expect(state.Enabled).toBe(true)
    expect(state.DepthMode).toBe(BEHIND)

    layers.uncover(self)

    expect(state.Enabled).toBe(false)
    expect(state.DepthMode).toBe(THROUGH)

    -- asked for again, the depth is written again
    layers.cover(self, WHITE, 0.5, WHITE, 1, BEHIND)

    expect(state.Enabled).toBe(true)
    expect(state.DepthMode).toBe(BEHIND)
  end)

  test("a fill and an outline too faint to see switch it off, depth and all", function()
    const layers = load()
    const self, state = glass()

    layers.cover(self, WHITE, 0.5, WHITE, 1, BEHIND)
    layers.cover(self, WHITE, 1, WHITE, 1, BEHIND)

    expect(state.Enabled).toBe(false)
    expect(state.DepthMode).toBe(THROUGH)
  end)

  test("a glass never covered takes no write when it is uncovered every frame", function()
    const layers = load()
    const self, _, writes = glass()

    for _ = 1, 3 do
      layers.uncover(self)
    end

    expect(#writes).toBe(0)
  end)
end)
