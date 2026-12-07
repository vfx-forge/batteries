const fs = require("@lune/fs")
const luau = require("@lune/luau")
const roblox = require("@lune/roblox")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

-- a row a look names but BASE lacks is read by nothing, so a typo in a preset plays as if it were left out
const presets = luau.load(fs.readFile("lighting/presets.luau"), {
  debugName = "presets",
  environment = { Color3 = roblox.Color3, Vector3 = roblox.Vector3 },
})()

describe("lighting presets", function()
  test("name only rows the effect reads, each of the type it rests at", function()
    for name, look in presets.LOOKS do
      for row, value in look do
        const base = presets.BASE[row]

        expect(`{name}.{row} {typeof(value)}`).toBe(`{name}.{row} {typeof(base)}`)
      end
    end
  end)

  test("offer every look and nothing else", function()
    const offered = {}

    for _, name in presets.NAMES do
      expect(presets.LOOKS[name] ~= nil).toBe(true)
      offered[name] = true
    end

    for name in presets.LOOKS do
      expect(offered[name]).toBe(true)
    end

    expect(presets.LOOKS[presets.DEFAULT] ~= nil).toBe(true)
  end)

  test("play an old name as the look that replaced it", function()
    for old, new in presets.RENAMED do
      expect(presets.LOOKS[new] ~= nil).toBe(true)
      expect(presets.look(old)).toBe(presets.LOOKS[new])
    end

    expect(presets.look("Gone")).toBe(presets.LOOKS[presets.DEFAULT])
  end)
end)
