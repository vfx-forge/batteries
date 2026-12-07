-- writes a place for the studio harness: forge-vfx as ReplicatedStorage.EmitModule, Ground Crack and a stand-in for
-- the sdk's types under ReplicatedStorage.VFXForge.Effects, and the harness's own modules under
-- ServerStorage.GroundCrackHarness. run from the repo's root:
--   lune run ground_crack/tests/studio/place <forge-vfx.rbxm> <out.rbxl>
-- forge-vfx.rbxm is the package built from vfx-forge's pkg/forge-vfx (see README.md beside this file)
const fs = require("@lune/fs")
const roblox = require("@lune/roblox")
const process = require("@lune/process")

const Instance = roblox.Instance

const runtime = process.args[1]
const out = process.args[2]

if runtime == nil or out == nil then
  error("usage: lune run ground_crack/tests/studio/place <forge-vfx.rbxm> <out.rbxl>")
end

const HARNESS = "ground_crack/tests/studio"

const function module(name: string, source: string, parent: Instance): Instance
  const script = Instance.new("ModuleScript")

  script.Name = name
  script.Source = source
  script.Parent = parent

  return script
end

const game = Instance.new("DataModel")
const storage = game:GetService("ReplicatedStorage")
const server = game:GetService("ServerStorage")

game:GetService("HttpService").HttpEnabled = true

const vfx = roblox.deserializeModel(fs.readFile(runtime))[1]

vfx.Name = "EmitModule"
vfx.Parent = storage

const root = Instance.new("Folder")

root.Name = "VFXForge"
root.Parent = storage

const effects = Instance.new("Folder")

effects.Name = "Effects"
effects.Parent = root

-- the plugin writes the real types; the effect only names them
module("SDK", "return {}", effects)

const crack = module("GroundCrack", fs.readFile("ground_crack/init.luau"), effects)

crack:AddTag("VFXForgeEffect")

for _, file in fs.readDir("ground_crack") do
  if string.sub(file, -5) == ".luau" and file ~= "init.luau" then
    module(string.sub(file, 1, -6), fs.readFile(`ground_crack/{file}`), crack)
  end
end

const harness = Instance.new("Folder")

harness.Name = "GroundCrackHarness"
harness.Parent = server

for _, file in fs.readDir(HARNESS) do
  if string.sub(file, -5) == ".luau" and file ~= "place.luau" then
    module(string.sub(file, 1, -6), fs.readFile(`{HARNESS}/{file}`), harness)
  end
end

fs.writeFile(out, roblox.serializePlace(game))
print(`wrote {out}`)
