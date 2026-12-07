-- run through the roblox studio mcp's execute_luau after `lune run sync <battery> <ModuleName> <dir>/<battery>.json`
-- with <dir> served on 127.0.0.1:8977; http is turned on for the one request and put back
local HttpService = game:GetService("HttpService")
local BATTERY = "viewport_stencil"

local was = HttpService.HttpEnabled

HttpService.HttpEnabled = true

local ok, body = pcall(function()
  return HttpService:GetAsync(`http://127.0.0.1:8977/{BATTERY}.json?{os.clock()}`)
end)

HttpService.HttpEnabled = was

if not ok then
  error(body)
end

local data = HttpService:JSONDecode(body)
local root = game:GetService("ReplicatedStorage").VFXForge.Effects:FindFirstChild(data.module)

if root == nil then
  error(`no module {data.module} in VFXForge.Effects`)
end

for _, child in root:GetChildren() do
  if child:IsA("ModuleScript") and data.children[child.Name] == nil then
    child:Destroy()
  end
end

for name, source in data.children do
  local child = root:FindFirstChild(name) or Instance.new("ModuleScript")

  child.Name = name
  child.Source = source
  child.Parent = root
end

if data.crack then
  local folder = root:FindFirstChild("crack") or Instance.new("Folder")

  folder.Name = "crack"
  folder.Parent = root

  for name, source in data.crack do
    local child = folder:FindFirstChild(name) or Instance.new("ModuleScript")

    child.Name = name
    child.Source = source
    child.Parent = folder
  end
end

root.Source = data.init

return `synced {data.module}`
