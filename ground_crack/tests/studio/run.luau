const Lighting = game:GetService("Lighting")
const LogService = game:GetService("LogService")
const ContentProvider = game:GetService("ContentProvider")
const ReplicatedStorage = game:GetService("ReplicatedStorage")

const capture = require(script.Parent.capture)
const scenarios = require(script.Parent.scenarios)

const run = {}

-- seconds from the emit to the shot of the open crack, and to the shot after it has healed: the cut, In 0.3 and a
-- hold, then Duration 1.6, Out 0.9 and the settle
const MID = 1.2
const AFTER = 3.9
-- seconds from the first floor hidden to the shot of the open crack, and the most a crack may take to open
const OPEN = 0.9
const OPENING = 10
-- the gray-level change that counts a pixel as changed, and what a pass allows: a mean change and a share of pixels
-- changed, away from the crack while it plays and anywhere once it has healed; and the least mean change over the
-- crack that shows it played
const STEP = 6
const STILL_MEAN = 0.3
const STILL_SHARE = 0.002
const PLAYED = 0.1
-- how still the view must hold before the first shot, as materials and textures stream in
const SETTLED = 0.02
-- how far past its Radius a crack's chunks and lumps may reach, as a share and in studs, and how far up and down
const FOOTPRINT_SHARE = 1.5
const FOOTPRINT_EXTRA = 6
const FOOTPRINT_HEIGHT = 6
-- the samples along each side of a floor's top that look for gaps and overlaps in its cut copy
const TILE_SAMPLES = 48
const WARNING = "GroundCrack cannot play here"

-- the os.clock at which the cell's crack hid its first floor, waiting up to OPENING for it; `started` when the crack
-- is refused or never opens
const function open(cell: scenarios.Cell, mark: number, started: number): number
  while os.clock() - started < OPENING do
    for _, d in (cell.scope or cell.model):GetDescendants() do
      if d:IsA("BasePart") and d.LocalTransparencyModifier >= 1 and d.Name ~= "Holder" then
        return os.clock()
      end
    end

    for i, entry in LogService:GetLogHistory() do
      if i > mark and string.find(entry.message, WARNING, 1, true) then
        return started
      end
    end

    task.wait()
  end

  return started
end

export type Progress = { done: number, total: number, results: { Result }?, report: string? }

export type Result = {
  name: string,
  expect: string,
  pass: string,
  played: number,
  away: number,
  awayShare: number,
  heal: number,
  healShare: number,
  hidden: { string },
  tiling: string,
  -- the floors walked while the crack was open, and "left" when a part's CanCollide or CanQuery did not come back
  solid: string,
  warning: string,
  note: string,
}

const function vfx()
  const api = require(ReplicatedStorage:WaitForChild("EmitModule")) :: any

  api.init()

  return api
end

-- the screen box the crack can draw in, in shares of the frame, grown by a hair
const function footprint(cell: scenarios.Cell): (number, number, number, number)
  local l, t, r, b = math.huge, math.huge, -math.huge, -math.huge
  const reach = cell.radius * FOOTPRINT_SHARE + FOOTPRINT_EXTRA

  for i = 0, 31 do
    const angle = 2 * math.pi * i / 32

    for _, y in { -FOOTPRINT_HEIGHT, FOOTPRINT_HEIGHT } do
      const x, yy = capture.project(cell.focus + Vector3.new(math.cos(angle) * reach, y, math.sin(angle) * reach))

      l, r = math.min(l, x), math.max(r, x)
      t, b = math.min(t, yy), math.max(b, yy)
    end
  end

  return l - 0.02, t - 0.02, r + 0.02, b + 0.02
end

-- the up face of a block as its own axis
const function topOf(part: BasePart): Vector3
  local best, axis = -math.huge, Vector3.yAxis

  for _, a in { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis, -Vector3.xAxis, -Vector3.yAxis, -Vector3.zAxis } do
    const d = part.CFrame:VectorToWorldSpace(a).Y

    if d > best then
      best, axis = d, a
    end
  end

  return axis
end

-- whether a world point lies inside a part's bounds, a hair in from their faces: a union's are not about its CFrame
const function within(part: BasePart, point: Vector3): boolean
  const at = part.ExtentsCFrame:PointToObjectSpace(point)
  const half = part.ExtentsSize / 2 - Vector3.one * 1e-4

  return math.abs(at.X) < half.X and math.abs(at.Y) < half.Y and math.abs(at.Z) < half.Z
end

-- how the cut copy of a hidden block floor tiles its top, read from the copy's Folder: points no piece covers, and
-- points two plain parts both cover. "-" when the floor has no such copy
const function tiling(floor: BasePart): string
  local folder = nil :: Folder?

  for _, d in workspace:GetDescendants() do
    if d:IsA("Folder") and d.Name == floor.Name and d ~= floor.Parent and d:FindFirstChildWhichIsA("BasePart") then
      folder = d

      break
    end
  end

  if folder == nil then
    return "-"
  end

  const axis = topOf(floor)
  const others = {}

  for _, a in { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis } do
    if math.abs(a:Dot(axis)) < 0.5 then
      table.insert(others, a)
    end
  end

  const half = floor.Size / 2
  const ha, hb = math.abs(others[1]:Dot(half)), math.abs(others[2]:Dot(half))
  const depth = math.abs(axis:Dot(half)) - 0.01
  local gaps, overlaps = 0, 0

  for i = 0, TILE_SAMPLES - 1 do
    for j = 0, TILE_SAMPLES - 1 do
      const u = ((i + 0.5137) / TILE_SAMPLES * 2 - 1) * ha
      const v = ((j + 0.4861) / TILE_SAMPLES * 2 - 1) * hb
      const point = floor.CFrame * (others[1] * u + others[2] * v + axis * depth)
      local parts, any = 0, false

      for _, piece in folder:GetChildren() do
        if not piece:IsA("BasePart") or not within(piece, point) then
          continue
        end

        any = true

        if piece.ClassName == "Part" then
          parts += 1
        end
      end

      if not any then
        gaps += 1
      end

      if parts > 1 then
        overlaps += 1
      end
    end
  end

  if gaps == 0 and overlaps == 0 then
    return "ok"
  end

  return `{gaps} gaps, {overlaps} overlaps`
end

-- plays one cell from a fixed camera and measures it
const function play(api: any, cell: scenarios.Cell, post: string?): Result
  const result: Result = {
    name = cell.name,
    expect = cell.expect,
    pass = "skip",
    played = 0,
    away = 0,
    awayShare = 0,
    heal = 0,
    healShare = 0,
    hidden = {},
    tiling = "-",
    solid = "-",
    warning = "",
    note = cell.note or "",
  }

  if cell.model == nil then
    return result
  end

  const home = cell.model.Parent

  cell.model.Parent = workspace

  const camera = workspace.CurrentCamera
  const distance = math.max(40, cell.radius * 3.2)

  camera.CameraType = Enum.CameraType.Custom
  camera.FieldOfView = 50
  camera.CFrame = CFrame.lookAt(cell.focus + Vector3.new(0, distance * 0.85, distance), cell.focus)
  pcall(ContentProvider.PreloadAsync, ContentProvider, { cell.model })

  const before = capture.settled(SETTLED, 20)
  const mark = #LogService:GetLogHistory()
  -- what every part collides with and answers to before the crack, to hold against what it leaves behind
  const bodies: { [BasePart]: { boolean } } = {}

  for _, d in (cell.scope or cell.model):GetDescendants() do
    if d:IsA("BasePart") then
      bodies[d] = { d.CanCollide, d.CanQuery }
    end
  end
  const started = os.clock()

  api.emit(cell.attachment)

  -- a crack over many floors opens late, as each is cut on its own: the shots wait on the first floor hidden
  const opened = open(cell, mark, started)

  while os.clock() < math.max(started + MID, opened + OPEN) do
    task.wait()
  end

  const late = os.clock() - started - MID

  const during = capture.shot()
  const floors = {}

  for _, d in (cell.scope or cell.model):GetDescendants() do
    if d:IsA("BasePart") and d.LocalTransparencyModifier >= 1 and d.Name ~= "Holder" then
      if not table.find(result.hidden, d.Name) then
        table.insert(result.hidden, d.Name)
      end

      table.insert(floors, d)
    end
  end

  table.sort(result.hidden)

  local walked = 0

  for _, floor in floors do
    if bodies[floor] and bodies[floor][1] and not floor.CanCollide then
      walked += 1
    end
  end

  const tiles = {}

  for _, floor in floors do
    const read = tiling(floor)

    if read ~= "-" then
      table.insert(tiles, if #floors > 1 then `{floor.Name} {read}` else read)
    end
  end

  -- many floors read as one line: ok when every one is
  if #tiles > 4 then
    local bad = 0

    for _, read in tiles do
      if not string.find(read, " ok$") and read ~= "ok" then
        bad += 1
      end
    end

    result.tiling = if bad == 0 then `{#tiles} ok` else `{bad} of {#tiles} with gaps or overlaps`
  else
    result.tiling = if #tiles > 0 then table.concat(tiles, "; ") else "-"
  end

  while os.clock() - started < AFTER + late do
    task.wait()
  end

  const after = capture.shot()
  local left = 0

  for body, was in bodies do
    if body.CanCollide ~= was[1] or body.CanQuery ~= was[2] then
      left += 1
    end
  end

  result.solid = if left > 0 then `{left} left changed` else `{walked} walked`

  for i, entry in LogService:GetLogHistory() do
    if i > mark and string.find(entry.message, WARNING, 1, true) then
      result.warning = string.sub(entry.message, #WARNING + 3)
    end
  end

  const l, t, r, b = footprint(cell)
  const function inside(x: number, y: number): boolean
    return x >= l and x <= r and y >= t and y <= b
  end

  result.played = capture.diff(before, during, inside, STEP)
  result.away, result.awayShare = capture.diff(before, during, function(x: number, y: number)
    return not inside(x, y)
  end, STEP)
  result.heal, result.healShare = capture.diff(before, after, function()
    return true
  end, STEP)

  if post then
    capture.post(post, `{cell.name}_before`, before)
    capture.post(post, `{cell.name}_during`, during)
    capture.post(post, `{cell.name}_after`, after)
  end

  const limit = cell.still or { STILL_MEAN, STILL_SHARE }
  const still = result.away <= limit[1] and result.awayShare <= limit[2]
  const healed = result.heal <= STILL_MEAN and result.healShare <= STILL_SHARE

  if cell.expect == "crack" then
    const hides = table.clone(cell.hides or {})

    table.sort(hides)

    const ok = result.warning == ""
      and result.played >= PLAYED
      and still
      and healed
      and (if cell.hides then table.concat(hides, ",") == table.concat(result.hidden, ",") else #result.hidden > 0)
      and (result.tiling == "-" or not string.find(result.tiling, "gaps", 1, true))
      and left == 0

    result.pass = if ok then "pass" else "FAIL"
  elseif cell.expect == "refuse" then
    const ok = result.warning ~= ""
      and string.find(result.warning, cell.warns or "", 1, true) ~= nil
      and #result.hidden == 0
      and result.played < STILL_MEAN
      and healed
      and left == 0

    result.pass = if ok then "pass" else "FAIL"
  else
    result.pass = cell.expect
  end

  cell.model.Parent = home

  return result
end

-- the results as a table of plain text, a row to each cell
function run.report(results: { Result }): string
  const lines =
    { "cell | expect | result | played | away (share) | heal (share) | hidden | tiling | solid | warning | note" }

  for _, r in results do
    table.insert(
      lines,
      string.format(
        "%s | %s | %s | %.2f | %.3f (%.4f) | %.3f (%.4f) | %s | %s | %s | %s | %s",
        r.name,
        r.expect,
        r.pass,
        r.played,
        r.away,
        r.awayShare,
        r.heal,
        r.healShare,
        if #r.hidden > 4 then `{#r.hidden} floors` else table.concat(r.hidden, ","),
        r.tiling,
        r.solid,
        r.warning,
        r.note
      )
    )
  end

  return table.concat(lines, "\n")
end

-- plays `cells` one at a time, each alone in the workspace, with shadows off so a chunk's shadow is not read as the
-- floor changing; the shots go to `post` as PGMs when given. yields
function run.cells(cells: { scenarios.Cell }, post: string?, progress: { done: number }?): { Result }
  const api = vfx()
  const shadows = Lighting.GlobalShadows
  const camera = workspace.CurrentCamera
  const frame, fov = camera.CFrame, camera.FieldOfView
  const results = {}

  Lighting.GlobalShadows = false

  for _, cell in cells do
    const ok, result = pcall(play, api, cell, post)

    if ok then
      table.insert(results, result)
    else
      table.insert(results, {
        name = cell.name,
        expect = cell.expect,
        pass = "ERROR",
        played = 0,
        away = 0,
        awayShare = 0,
        heal = 0,
        healShare = 0,
        hidden = {},
        tiling = "-",
        solid = "-",
        warning = "",
        note = tostring(result),
      })
    end

    if progress then
      progress.done = #results
    end
  end

  Lighting.GlobalShadows = shadows
  camera.CFrame, camera.FieldOfView = frame, fov

  return results
end

-- builds the scenario grid (or only the cells named) in a folder of ServerStorage and plays it on its own thread,
-- answering at once with its progress, which holds the results and the report once the last cell has played
function run.grid(only: { string }?, post: string?)
  const storage = game:GetService("ServerStorage")
  const old = storage:FindFirstChild("GroundCrackCells")

  if old then
    old:Destroy()
  end

  const folder = Instance.new("Folder")

  folder.Name = "GroundCrackCells"
  folder.Parent = storage

  const cells = scenarios.build(folder, only)

  const progress: Progress = { done = 0, total = #cells, results = nil, report = nil }

  task.spawn(function()
    const results = run.cells(cells, post, progress)

    progress.results = results
    progress.report = run.report(results)
  end)

  return progress
end

-- plays a crack over each of `spots` ({ name, at, attrs? }) in the place as it is, for a place's own floors
function run.place(spots: { { name: string, at: Vector3, attrs: { [string]: any }? } }, post: string?)
  const old = workspace:FindFirstChild("GroundCrackSpots")

  if old then
    old:Destroy()
  end

  const folder = Instance.new("Folder")

  folder.Name = "GroundCrackSpots"
  folder.Parent = workspace

  const cells = {}

  for _, spot in spots do
    table.insert(cells, scenarios.spot(folder, spot.name, spot.at, spot.attrs))
  end

  const progress: Progress = { done = 0, total = #cells, results = nil, report = nil }

  task.spawn(function()
    const results = run.cells(cells, post, progress)

    folder:Destroy()
    progress.results = results
    progress.report = run.report(results)
  end)

  return progress
end

return run
