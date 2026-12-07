local fs = require("@lune/fs")
local serde = require("@lune/serde")
local process = require("@lune/process")

local battery = process.args[1]
local moduleName = process.args[2]
local out = process.args[3]
local shared = process.args[4]

if battery == nil or moduleName == nil or out == nil then
  error(
    "usage: lune run sync <battery> <ModuleName> <out.json> [shared folder, written as the module's crack, or module]"
  )
end

local dir = battery
local children = {}
local names = {}

for _, file in fs.readDir(dir) do
  if string.sub(file, -5) == ".luau" and file ~= "init.luau" then
    local name = string.sub(file, 1, -6)

    table.insert(names, name)
    children[name] = fs.readFile(`{dir}/{file}`)
  end
end

table.sort(names)

local crack = nil

-- a shared module (shared/hold.luau) is written as a child of the battery's own; a shared folder as its crack
if shared ~= nil and string.sub(shared, -5) == ".luau" then
  local name = string.match(shared, "([%w_]+)%.luau$") :: string

  table.insert(names, name)
  children[name] = fs.readFile(shared)
elseif shared ~= nil then
  crack = {}

  for _, file in fs.readDir(shared) do
    if string.sub(file, -5) == ".luau" then
      crack[string.sub(file, 1, -6)] = fs.readFile(`{shared}/{file}`)
    end
  end
end

fs.writeFile(
  out,
  serde.encode("json", {
    module = moduleName,
    init = fs.readFile(`{dir}/init.luau`),
    children = children,
    crack = crack,
  })
)

print(`wrote {out}: init and {table.concat(names, ", ")}`)
