const hold = require("@batteries/shared/hold")
const harness = require("@tests/harness")

const test, expect, describe = harness.test, harness.expect, harness.describe

const function always(): boolean
  return true
end

-- frames of `dt` seconds until the copy is done, at most `limit` of them
const function run(record: hold.Record, dt: number, fadeIn: number, fadeOut: number, limit: number): number
  local frames = 0

  while not hold.done(record) and frames < limit do
    hold.step(record, dt, fadeIn, fadeOut)
    frames += 1
  end

  return frames
end

describe("hold.step", function()
  test("climbs to its peak and falls back with nothing holding it, as a flash", function()
    const record = hold.new()

    expect(hold.step(record, 0.05, 0.1, 0.2)).toBe(0.5)
    expect(hold.step(record, 0.05, 0.1, 0.2)).toBe(1)
    expect(hold.step(record, 0.05, 0.1, 0.2)).toBe(0.75)
    expect(run(record, 0.05, 0.1, 0.2, 100)).toBe(3)
  end)

  test("snaps at 0 seconds of fade", function()
    const record = hold.new()

    expect(hold.step(record, 0.016, 0, 0)).toBe(1)
    expect(hold.step(record, 0.016, 0, 0)).toBe(0)
    expect(hold.done(record)).toBe(true)
  end)

  test("stays at its peak while anything holds it, and fades once the last lets go", function()
    const record = hold.new()
    local a, b = true, true

    hold.add(record, "a", function()
      return a
    end)
    hold.add(record, "b", function()
      return b
    end)

    for _ = 1, 10 do
      hold.step(record, 0.1, 0.1, 0.5)
    end

    a = false
    expect(hold.step(record, 0.1, 0.1, 0.5)).toBe(1)

    b = false
    expect(hold.step(record, 0.1, 0.1, 0.5) < 1).toBe(true)
  end)

  test("a second emit in a window's fade brings the same copy back up rather than blinking", function()
    const record = hold.new()

    hold.add(record, "first", always)
    hold.step(record, 0.1, 0.1, 0.4)
    hold.remove(record, "first")

    const falling = hold.step(record, 0.1, 0.1, 0.4)

    expect(falling).toBe(0.75)

    hold.add(record, "second", always)
    hold.kick(record)

    -- up from where it was, never through 0
    expect(hold.step(record, 0.05, 0.1, 0.4)).toBe(1)
    expect(hold.done(record)).toBe(false)
  end)

  test("a retrigger with no Duration climbs back to the peak before it falls again", function()
    const record = hold.new()

    hold.step(record, 0.1, 0.1, 1)
    hold.step(record, 0.5, 0.1, 1)
    hold.kick(record)

    expect(hold.step(record, 0.02, 0.1, 1)).toBe(0.7)
    expect(hold.step(record, 0.1, 0.1, 1)).toBe(1)
    expect(hold.step(record, 0.5, 0.1, 1)).toBe(0.5)
  end)

  test("is done only once faded out with nothing to bring it back", function()
    const record = hold.new()

    expect(hold.done(record)).toBe(false)

    hold.step(record, 1, 0.1, 0.1)
    hold.step(record, 1, 0.1, 0.1)
    expect(hold.done(record)).toBe(true)

    hold.kick(record)
    expect(hold.done(record)).toBe(false)
  end)
end)

describe("hold.drop", function()
  test("fades a held copy out and keeps it from coming back", function()
    const record = hold.new()

    hold.add(record, "loop", always)
    hold.step(record, 1, 0.1, 0.5)
    hold.drop(record)
    hold.kick(record)

    expect(hold.holding(record)).toBe(false)
    expect(hold.step(record, 0.25, 0.1, 0.5)).toBe(0.5)
    expect(run(record, 0.25, 0.1, 0.5, 100)).toBe(1)
  end)
end)

describe("hold.current", function()
  test("leaves out a copy that is going, so the next emit starts its own", function()
    const ref = {} :: any
    const records = {}
    const record = hold.new()

    records[ref] = record
    expect(hold.current(records, ref)).toBe(record)

    hold.drop(record)
    expect(hold.current(records, ref)).toBe(nil)
  end)

  test("finish takes off only the copy it is handed", function()
    const ref = {} :: any
    const records = {}
    const old, new = hold.new(), hold.new()

    records[ref] = new
    hold.finish(records, ref, old)
    expect(records[ref]).toBe(new)

    hold.finish(records, ref, new)
    expect(records[ref]).toBe(nil)
  end)
end)
