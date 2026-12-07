-- the slice of the vfx-forge plugin's test harness the battery specs use: describe, test, expect and a runner,
-- with nothing the plugin's own tests need
local process = require("@lune/process")

local harness = {}

type Test = { name: string, body: () -> () }

local collected: { () -> () } = {}
local tests: { Test } = {}
local path: { string } = {}

local function deepEqual(a: any, b: any): boolean
  if type(a) ~= "table" or type(b) ~= "table" then
    return a == b
  end

  for key, value in a do
    if not deepEqual(value, b[key]) then
      return false
    end
  end

  for key in b do
    if a[key] == nil then
      return false
    end
  end

  return true
end

function harness.describe(name: string, body: () -> ())
  table.insert(path, name)
  body()
  table.remove(path)
end

function harness.test(name: string, body: () -> ())
  table.insert(tests, { name = `{table.concat(path, " > ")} > {name}`, body = body })
end

function harness.expect(actual: any)
  return {
    toBe = function(expected: any)
      assert(actual == expected, `expected {tostring(actual)} to be {tostring(expected)}`)
    end,
    toEqual = function(expected: any)
      assert(deepEqual(actual, expected), "values not deeply equal")
    end,
    never = {
      toBe = function(expected: any)
        assert(actual ~= expected, `expected {tostring(actual)} not to be {tostring(expected)}`)
      end,
    },
  }
end

-- register a spec's suite for the runner
function harness.suite(fn: () -> ())
  table.insert(collected, fn)
end

-- runs every registered test, prints each, and gives the exit code
function harness.run(): number
  for _, fn in collected do
    fn()
  end

  -- a test name given on the command line runs only the tests whose name holds it
  local only = process.args[1]
  local passed, failed = 0, 0
  local started = os.clock()

  for _, t in tests do
    if only and not string.find(t.name, only, 1, true) then
      continue
    end

    local at = os.clock()
    local ok, err = pcall(t.body)
    local ms = math.floor((os.clock() - at) * 1000 + 0.5)

    if ok then
      passed += 1
      print(`pass  {t.name} ({ms} ms)`)
    else
      failed += 1
      print(`FAIL  {t.name} ({ms} ms)\n      {err}`)
    end
  end

  print(`\n{passed} passed, {failed} failed in {string.format("%.2f", os.clock() - started)} s`)

  return if failed > 0 then 1 else 0
end

return harness
