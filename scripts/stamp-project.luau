-- writes `out`, release.project.json with its root folder's Version set to
-- `version`, which VFX Forge's Install button reads when the release it came
-- through names no tag
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local process = require("@lune/process")

local version, out = process.args[1], process.args[2]

if not string.match(version, "^%d+%.%d+%.%d+$") then
  error(`{version} is not an X.Y.Z version`)
end

local project = serde.decode("json", fs.readFile("release.project.json"))

project.tree["$attributes"] = { Version = version }

fs.writeFile(out, serde.encode("json", project, true))
