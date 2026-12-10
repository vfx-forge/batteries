const fs = require("@lune/fs")
const luau = require("@lune/luau")
const roblox = require("@lune/roblox")
const fade = require("@batteries/distortion/fade")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

-- every method sdk 1 gives a knob: a row chained with any other is refused when the module loads in Studio
const KNOB = {
  "min",
  "max",
  "mod",
  "hint",
  "unit",
  "seed",
  "label",
  "curve",
  "places",
  "hidden",
  "slider",
  "aliases",
  "options",
  "recolor",
  "readonly",
  "instance",
}

-- an instance or a service standing in for the engine's: any child of it is another
const function anything()
  const made = {}

  return setmetatable(made, {
    __index = function()
      return made
    end,
  })
end

-- the effect module as Studio loads it, with its sibling modules stood in but for the fade math, which the rows
-- are checked against
const function load()
  const siblings = setmetatable({}, {
    __index = function(_, name: string)
      return name
    end,
  })

  return luau.load(fs.readFile("distortion/init.luau"), {
    debugName = "distortion",
    environment = {
      Color3 = roblox.Color3,
      script = siblings,
      game = {
        GetService = anything,
      },
      require = function(what: any)
        return if what == "fade" then fade else {}
      end,
    },
  })()
end

-- the rows as the effect declares them: each row's default and the methods chained on it
const function rowsOf(effect: any)
  const sdk = {}

  function sdk.knob(default: any)
    const row = { default = default, chained = {} }
    const methods = {}

    for _, name in KNOB do
      methods[name] = function(self: any, ...: any)
        self.chained[name] = { ... }

        return self
      end
    end

    return setmetatable(row, { __index = methods })
  end

  return effect.params(sdk).attributes
end

-- what a row rests at under a preset, before an artist sets it
const function rest(rows: any, name: string, preset: string): any
  const default = rows[name].default

  return if type(default) == "function" then default(nil, { Preset = preset }) else default
end

local loaded: { effect: any, rows: any }? = nil

-- read once, by the first test to ask, so a module that fails to load fails a test and not the run
const function distortion()
  if loaded == nil then
    const effect = load()

    loaded = { effect = effect, rows = rowsOf(effect) }
  end

  return (loaded :: any).effect, (loaded :: any).rows
end

describe("distortion rows", function()
  test("lay out only rows the effect declares, one level of groups deep", function()
    const effect, rows = distortion()

    for _, entry in effect.layout do
      if type(entry) == "string" then
        expect(`{entry} {rows[entry] ~= nil}`).toBe(`{entry} true`)

        continue
      end

      for _, name in entry.entries do
        expect(`{entry.title}.{tostring(name)} {rows[name] ~= nil}`).toBe(`{entry.title}.{tostring(name)} true`)
      end
    end
  end)

  test("leave the glass's Highlight off under every preset, as it was before it had rows", function()
    const _, rows = distortion()

    for _, preset in rows.Preset.chained.options[1] do
      for _, strength in { 0, 0.5, 1 } do
        expect(fade.cover(rest(rows, "FillOpacity", preset), strength)).toBe(1)
        expect(fade.cover(rest(rows, "OutlineOpacity", preset), strength)).toBe(1)
      end
    end
  end)

  test("let a modifier move the Highlight's colors and opacities", function()
    const _, rows = distortion()

    for _, name in { "FillColor", "FillOpacity", "OutlineColor", "OutlineOpacity" } do
      expect(`{name} {rows[name].chained.mod ~= nil}`).toBe(`{name} true`)
    end
  end)

  test("show the Highlight's Depth only once a fill or an outline is asked for", function()
    const _, rows = distortion()
    const hidden = rows.Depth.chained.hidden[1]
    const off = { value = 0, animated = false }

    expect(hidden(nil, { FillOpacity = off, OutlineOpacity = off })).toBe(true)
    expect(hidden(nil, { FillOpacity = { value = 0.3, animated = false }, OutlineOpacity = off })).toBe(false)
    expect(hidden(nil, { FillOpacity = off, OutlineOpacity = { value = 1, animated = false } })).toBe(false)
    -- a tween up from 0 shows it too
    expect(hidden(nil, { FillOpacity = { value = 0, animated = true }, OutlineOpacity = off })).toBe(false)

    -- and so does a modifier holding the row above 0, which reads as still at the row's own 0
    const function held(level: number)
      return {
        value = 0,
        animated = false,
        at = function()
          return level
        end,
      }
    end

    expect(hidden(nil, { FillOpacity = held(0.5), OutlineOpacity = off })).toBe(false)
    expect(hidden(nil, { FillOpacity = off, OutlineOpacity = held(1) })).toBe(false)
    expect(hidden(nil, { FillOpacity = held(0), OutlineOpacity = held(0) })).toBe(true)
  end)

  test("name every row of a group apart from the others in it", function()
    const effect, rows = distortion()

    for _, entry in effect.layout do
      if type(entry) == "string" then
        continue
      end

      const seen = {}

      for _, name in entry.entries do
        const label = rows[name].chained.label[1]

        expect(`{entry.title}: {label} for {seen[label] or name}`).toBe(`{entry.title}: {label} for {name}`)
        seen[label] = name
      end
    end
  end)
end)
