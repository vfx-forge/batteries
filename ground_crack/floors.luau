const RunService = game:GetService("RunService")
const GeometryService = game:GetService("GeometryService")
const CollectionService = game:GetService("CollectionService")

const look = require(script.Parent.look)
const surface = require(script.Parent.surface)

const floors = {}

-- a face this far from the plane's up is not a top; a top this far off the plane, or a flatness ray's hit this far
-- off it, is not on it (studs)
const TOP_ANGLE = math.cos(math.rad(1))
const ON_PLANE = 0.05
-- the flatness rays: how many on each ring, and how far out each ring lies in shares of the reach
const FLAT_RAYS = 8
const FLAT_RINGS = { 0.6, 0.95 }
-- how many parts a ray steps past (invisible ones, characters) before it gives up
const STEPS = 16
const LOCAL_AXES = { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis }
-- seconds a crack waits for its copies before it gives up on them
const GIVE_UP = 2
-- a floor wider than this is cut as tiles about TILE across, so a cut never takes in a whole baseplate: only the
-- tiles a crack reaches are cut and the rest are plain parts
const TILE_OVER = 512
const TILE = 256

export type Filter = { mode: string, tag: string, group: string, respectCanCollide: boolean }
export type Found = { plane: CFrame, parts: { BasePart }, sides: { surface.Side } }

-- a crack's hole in one floor: the parts cut out of it, the crack's own (a cut uses them and leaves them), the crack's
-- middle and how far from it its chunks reach (studs), the triangles the cutters stand on (world space, three
-- corners to each), and `seq`, which orders the holes on a floor, oldest first; `join` sets it
export type Hole = { cutters: { BasePart }, at: Vector3, reach: number, flats: { Vector3 }, seq: number }
-- a part of a crack's on one floor, shown with the copy that holds its hole unless it is hidden. `spare` is a part
-- it stands in for, kept out of sight and gone with it
export type Piece = { part: BasePart, spare: BasePart?, hidden: boolean? }
-- one crack's hold on its floors, for `keep`, and where each floor was as it was cut
export type Ticket = { found: Found, container: Instance, who: {}, frames: { CFrame }, sizes: { Vector3 } }
-- what this module keeps for each floor any crack is cut into: the copy that shows in its place, the holes cut into
-- it, and whether a cut is due or running. kept across emits, as one floor's copy holds every crack on it
type Copy = {
  copy: Instance?,
  holes: { [Hole]: true },
  cutWith: { [Hole]: true },
  pieces: { [Hole]: { Piece } },
  yields: { [Hole]: (newer: { Hole }) -> () },
  again: boolean,
  cutting: any,
  failed: boolean,
}

const copies: { [BasePart]: Copy } = {}
-- counts the holes made, so a floor knows its newest
local sequence = 0

const function inCharacter(instance: Instance): boolean
  local at = instance.Parent

  while at and at ~= workspace do
    if at:IsA("Model") and at:FindFirstChildOfClass("Humanoid") then
      return true
    end

    at = at.Parent
  end

  return false
end

-- in edit mode nothing falls, so a loose part is let be there and refused only in a running game
const function fixed(part: BasePart): boolean
  if part.Anchored or not RunService:IsRunning() then
    return true
  end

  const root = part.AssemblyRootPart

  return root ~= nil and root.Anchored
end

const function tagged(filter: Filter): { Instance }
  if filter.mode == "None" or filter.tag == "" then
    return {}
  end

  return CollectionService:GetTagged(filter.tag)
end

const function rayParams(filter: Filter, exclude: { Instance }): RaycastParams
  const params = RaycastParams.new()

  params.CollisionGroup = filter.group
  params.RespectCanCollide = filter.respectCanCollide
  params.IgnoreWater = true

  if filter.mode == "Include Tag" then
    params.FilterType = Enum.RaycastFilterType.Include
    params.FilterDescendantsInstances = tagged(filter)
  else
    const list = table.clone(exclude)

    for _, instance in tagged(filter) do
      table.insert(list, instance)
    end

    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = list
  end

  return params
end

-- the first part down a ray a crack can land on, stepping past invisible parts and characters
const function cast(origin: Vector3, direction: Vector3, params: RaycastParams): RaycastResult?
  local from = origin
  local left = direction.Magnitude
  const way = direction.Unit

  for _ = 1, STEPS do
    const hit = workspace:Raycast(from, way * left, params)

    if hit == nil then
      return nil
    end

    const part = hit.Instance

    if part:IsA("Terrain") or (part.Transparency < 1 and not inCharacter(part)) then
      return hit
    end

    const moved = (hit.Position - from).Magnitude + 0.01

    from += way * moved
    left -= moved

    if left <= 0 then
      return nil
    end
  end

  return nil
end

-- a part's face whose normal is the plane's up, as the part's own axis, or nil when no face is
const function topAxis(part: BasePart, up: Vector3): Vector3?
  for _, axis in LOCAL_AXES do
    for _, sign in { 1, -1 } do
      const dir = part.CFrame:VectorToWorldSpace(axis * sign)

      if dir:Dot(up) >= TOP_ANGLE then
        return axis * sign
      end
    end
  end

  return nil
end

-- whether the part's top along `axis` is its whole box face, a rectangle: a ball's or a cylinder's is round, and a
-- wedge's is a triangle on two of its faces (a MeshPart's or a union's outline is left to the flatness rays)
const function rectangular(part: BasePart, axis: Vector3): boolean
  if part:IsA("Part") then
    return part.Shape == Enum.PartType.Block
  end

  if part:IsA("WedgePart") then
    return axis.Y < -0.5 or axis.Z > 0.5
  end

  return not part:IsA("CornerWedgePart")
end

-- the floor a crack lies on, seen from its plane: its top as a rect, and the way into its own space
const function sideOf(part: BasePart, plane: CFrame, axis: Vector3): surface.Side
  const half = part.Size / 2
  const center = part.CFrame * (axis * half)
  const local_ = plane:PointToObjectSpace(center)
  -- the top's two own axes, with the one nearer the plane's right as the rect's x
  local first, second = nil :: Vector3?, nil :: Vector3?

  for _, a in LOCAL_AXES do
    if math.abs(a:Dot(axis)) < 0.5 then
      if first == nil then
        first = a
      else
        second = a
      end
    end
  end

  local along, across = first :: Vector3, second :: Vector3
  const right = plane.RightVector

  if
    math.abs(part.CFrame:VectorToWorldSpace(across):Dot(right))
    > math.abs(part.CFrame:VectorToWorldSpace(along):Dot(right))
  then
    along, across = across, along
  end

  const dir = plane:VectorToObjectSpace(part.CFrame:VectorToWorldSpace(along))
  const flat = Vector3.new(dir.X, 0, dir.Z).Unit

  return {
    rect = {
      cx = local_.X,
      cz = local_.Z,
      rx = flat.X,
      rz = flat.Z,
      hx = math.abs(along:Dot(half)),
      hz = math.abs(across:Dot(half)),
    },
    toFloor = part.CFrame:Inverse() * plane,
    axis = axis,
    half = half,
  }
end

const FACES = {
  { Enum.NormalId.Top, "TopSurface" },
  { Enum.NormalId.Bottom, "BottomSurface" },
  { Enum.NormalId.Left, "LeftSurface" },
  { Enum.NormalId.Right, "RightSurface" },
  { Enum.NormalId.Front, "FrontSurface" },
  { Enum.NormalId.Back, "BackSurface" },
}

-- whether a face that can be seen has studs or another surface a cut drops: every face but the one under the top
const function surfaced(part: BasePart, axis: Vector3): boolean
  for _, face in FACES do
    if Vector3.FromNormalId(face[1]):Dot(axis) < -0.5 then
      continue
    end

    if (part :: any)[face[2]] ~= Enum.SurfaceType.Smooth then
      return true
    end
  end

  return false
end

-- the floors a crack `reach` studs in reach lands on, found down from `origin` for `range` studs: the part hit and
-- the parts beside it whose tops lie on its plane. answers nil and why when there is none, or it cannot be cut
function floors.find(
  origin: Vector3,
  range: number,
  reach: number,
  filter: Filter,
  exclude: { Instance }
): (Found?, string?)
  const params = rayParams(filter, exclude)
  const hit = cast(origin, Vector3.new(0, -range, 0), params)

  if hit == nil then
    return nil, "there is no ground under it within Range"
  end

  const part = hit.Instance :: BasePart

  if part:IsA("Terrain") then
    return nil, "it landed on Terrain, which cannot be cracked"
  end

  if not fixed(part) then
    return nil, `{part.Name} is not anchored, so it cannot be cracked`
  end

  const up = hit.Normal
  const axis = topAxis(part, up)

  -- the chunks are cut from a slab of the part's box under its top, so a slope or a curve is refused
  if axis == nil or not rectangular(part, axis) then
    return nil, `the face of {part.Name} under it is not flat`
  end

  -- the plane's right runs along the floor, so the hole's square follows its edges
  local right = part.CFrame:VectorToWorldSpace(if math.abs(axis.X) < 0.5 then Vector3.xAxis else Vector3.zAxis)

  right = (right - up * right:Dot(up)).Unit

  const plane = CFrame.fromMatrix(hit.Position, right, up)
  const parts = { part }
  const sides = { sideOf(part, plane, axis) }
  const overlap = OverlapParams.new()

  overlap.CollisionGroup = params.CollisionGroup
  overlap.RespectCanCollide = params.RespectCanCollide
  overlap.FilterType = params.FilterType
  overlap.FilterDescendantsInstances = params.FilterDescendantsInstances

  const near = workspace:GetPartBoundsInBox(
    plane * CFrame.new(0, -ON_PLANE * 2, 0),
    Vector3.new(2 * reach, ON_PLANE * 2, 2 * reach),
    overlap
  )

  for _, other in near do
    if other == part or other:IsA("Terrain") or other.Transparency >= 1 or not fixed(other) or inCharacter(other) then
      continue
    end

    const otherAxis = topAxis(other, up)

    if otherAxis == nil or not rectangular(other, otherAxis) then
      continue
    end

    const top = other.CFrame * (otherAxis * (other.Size / 2))

    if math.abs(plane:PointToObjectSpace(top).Y) <= ON_PLANE then
      table.insert(parts, other)
      table.insert(sides, sideOf(other, plane, otherAxis))
    end
  end

  -- a cut drops studs and other surfaces, and the chunks' outline is too jagged to draw round with plain parts
  for i, p in parts do
    if surfaced(p, sides[i].axis) then
      return nil, `{p.Name} has studs or another surface, which a cut would lose`
    end
  end

  -- only the floors themselves must be flat: a ray that lands on something else (a curb on the floor) is let be
  const isFloor = {}

  for _, p in parts do
    isFloor[p] = true
  end

  const rects = {}

  for _, side in sides do
    table.insert(rects, side.rect)
  end

  for _, ring in FLAT_RINGS do
    for i = 1, FLAT_RAYS do
      const angle = 2 * math.pi * (i + ring) / FLAT_RAYS
      const x, z = math.cos(angle) * reach * ring, math.sin(angle) * reach * ring
      -- from high enough over the plane that a top rising away from the hit is met from above, and down as far
      -- under it, so one falling away is met too
      const height = math.max(4, reach * ring)
      const ray = cast(plane * Vector3.new(x, height, z), -up * (2 * height), params)
      const off = if ray then plane:PointToObjectSpace(ray.Position).Y else -math.huge

      if ray and isFloor[ray.Instance] and math.abs(off) > ON_PLANE then
        return nil, `the top of {ray.Instance.Name} is not flat under the crack`
      end

      -- over a floor's box but nothing there at its top: a MeshPart's or a union's outline is not its box
      if off < -ON_PLANE and surface.inside(rects, x, z) then
        return nil, `the top of {part.Name} does not fill its box under the crack`
      end
    end
  end

  return { plane = plane, parts = parts, sides = sides }, nil
end

-- the floor's SurfaceAppearance and Textures onto its cut copy; a cut drops them. a union draws no Decals, so a top
-- Decal goes on as a Texture, its pattern started at `corner` in the floor's space (see `look.carry`). a side
-- face's Texture is copied as it is and a side Decal is lost: neither was measured on a union
const function dress(from: BasePart, to: BasePart, corner: Vector3)
  for _, child in from:GetChildren() do
    if child:IsA("SurfaceAppearance") or (child:IsA("Texture") and child.Face ~= Enum.NormalId.Top) then
      const was = child.Archivable

      child.Archivable = true

      const copy = child:Clone()

      child.Archivable = was

      if copy:IsA("Texture") then
        copy.LocalTransparencyModifier = 0
      end

      copy.Parent = to
    end
  end

  look.carry(from, to, corner)
end

const function shell(part: BasePart, container: Instance)
  part.Anchored = true
  part.CanCollide = false
  part.CanQuery = false
  part.CanTouch = false
  part.Archivable = false
  part.Locked = true
  part.LocalTransparencyModifier = 0
  part.Parent = container
end

-- what a clone carries that game code reads, gone: a copy of a floor tagged for a game's logic must not be found as
-- another such floor
const function bare(instance: Instance)
  for _, tag in instance:GetTags() do
    instance:RemoveTag(tag)
  end

  for name in instance:GetAttributes() do
    instance:SetAttribute(name, nil)
  end
end

-- a copy of the floor a cut can take: made here, so a client may cut it, with no children, tags or attributes
function floors.source(floor: BasePart): BasePart
  const was = floor.Archivable

  floor.Archivable = true

  const source = floor:Clone()

  floor.Archivable = was
  source.LocalTransparencyModifier = 0
  source:ClearAllChildren()
  bare(source)

  return source
end

-- `source` with `cutters` taken out of it, or nil when the cut failed and false when it took everything
const function subtract(source: BasePart, cutters: { BasePart }): (BasePart | false)?
  const ok, result = pcall(function()
    return GeometryService:SubtractAsync(source, cutters, {
      CollisionFidelity = Enum.CollisionFidelity.Box,
      SplitApart = false,
    })
  end)

  if not ok then
    return nil
  end

  if result[1] == nil then
    return false
  end

  for i = 2, #result do
    result[i]:Destroy()
  end

  const holed = result[1]

  -- a mesh floor's copy comes back a MeshPart carrying its color in its vertices, which Color multiplies; a part's
  -- comes back a union, its walls the cutters' color
  if holed:IsA("MeshPart") then
    holed.Color = Color3.new(1, 1, 1)
  end

  bare(holed)

  return holed
end

-- a wide block floor with every hole cut out, as a Folder of the tiles the cutters reach, each cut on its own, and
-- parts for the rest, a row's untouched tiles as one, every row with none as one. nil when a cut failed
const function tiled(floor: Part, cutters: { BasePart }): Folder?
  const size = floor.Size
  const across, down = math.max(math.ceil(size.X / TILE), 1), math.max(math.ceil(size.Z / TILE), 1)
  const w, d = size.X / across, size.Z / down
  -- each cutter's middle in the floor's space and how far it reaches
  const marks = {}

  for _, cutter in cutters do
    table.insert(marks, {
      at = floor.CFrame:PointToObjectSpace(cutter.ExtentsCFrame.Position),
      reach = cutter.ExtentsSize.Magnitude / 2 + 1,
      cutter = cutter,
    })
  end

  const folder = Instance.new("Folder")

  folder.Name = floor.Name
  folder.Archivable = false

  -- a part of the floor's own over local x0..x1 and z0..z1, its pattern going on from the floor's
  const function plain(x0: number, x1: number, z0: number, z1: number)
    const part = floors.source(floor)

    part.Size = Vector3.new(x1 - x0, size.Y, z1 - z0)
    part.CFrame = floor.CFrame * CFrame.new((x0 + x1) / 2, 0, (z0 + z1) / 2)
    dress(floor, part, Vector3.new(x1, 0, z1))
    shell(part, folder)
  end

  local clear = nil

  for row = 1, down do
    const z0, z1 = -size.Z / 2 + (row - 1) * d, -size.Z / 2 + row * d
    local run = nil
    local touched = false

    for col = 1, across do
      const x0, x1 = -size.X / 2 + (col - 1) * w, -size.X / 2 + col * w
      const near = {}

      for _, mark in marks do
        const dx = math.max(x0 - mark.at.X, 0, mark.at.X - x1)
        const dz = math.max(z0 - mark.at.Z, 0, mark.at.Z - z1)

        if dx * dx + dz * dz < mark.reach * mark.reach then
          table.insert(near, mark.cutter)
        end
      end

      if #near == 0 then
        run = run or x0

        continue
      end

      touched = true

      if run then
        plain(run, x0, z0, z1)
        run = nil
      end

      const tile = floors.source(floor)

      tile.Size = Vector3.new(w, size.Y, d)
      tile.CFrame = floor.CFrame * CFrame.new((x0 + x1) / 2, 0, (z0 + z1) / 2)

      const holed = subtract(tile, near)

      tile:Destroy()

      if holed == nil then
        folder:Destroy()

        return nil
      end

      if holed then
        dress(floor, holed, floor.CFrame:PointToObjectSpace(holed.ExtentsCFrame.Position))
        shell(holed, folder)
      end
    end

    if not touched then
      clear = clear or z0

      continue
    end

    if clear then
      plain(-size.X / 2, size.X / 2, clear, z0)
      clear = nil
    end

    if run then
      plain(run, size.X / 2, z0, z1)
    end
  end

  if clear then
    plain(-size.X / 2, size.X / 2, clear, size.Z / 2)
  end

  return folder
end

-- the floor with every hole cut out of it, or nil when the cut failed. a cut that takes the whole floor answers
-- an empty Folder, and a wide block floor answers a Folder of tiles
const function cut(floor: BasePart, holes: { Hole }): Instance?
  const cutters = {}

  for _, hole in holes do
    table.move(hole.cutters, 1, #hole.cutters, #cutters + 1, cutters)
  end

  if
    floor:IsA("Part")
    and floor.Shape == Enum.PartType.Block
    and math.abs(floor.CFrame.UpVector.Y) > 0.99
    and math.max(floor.Size.X, floor.Size.Z) > TILE_OVER
  then
    return tiled(floor, cutters)
  end

  const source = floors.source(floor)

  const holed = subtract(source, cutters)

  source:Destroy()

  if holed == nil then
    return nil
  end

  if not holed then
    const empty = Instance.new("Folder")

    empty.Name = floor.Name

    return empty
  end

  return holed
end

const function drop(list: { Piece })
  for _, piece in list do
    piece.part:Destroy()

    if piece.spare then
      piece.spare:Destroy()
    end
  end
end

-- cuts the floor again with every live hole, if a cut is due and none is running, and swaps the new copy in. the
-- pieces of the holes the new copy holds show in the same frame, and those of cracks that have ended go with it
const function service(floor: BasePart, container: Instance, who: any)
  const held = copies[floor]

  if held == nil or not held.again or held.cutting or held.failed then
    return
  end

  held.again = false

  const holes = {}
  const with = {}

  for hole in held.holes do
    table.insert(holes, hole)
    with[hole] = true
  end

  if #holes == 0 then
    return
  end

  held.cutting = who

  const made = cut(floor, holes)

  if made and made:IsA("BasePart") then
    dress(floor, made, Vector3.zero)
    shell(made, container)
  elseif made then
    made.Archivable = false
    made.Parent = container
  end

  if held.cutting ~= who then
    -- the crack that started this cut ended while it ran, and the floor has moved on without it
    if made then
      made:Destroy()
    end

    return
  end

  held.cutting = nil

  if copies[floor] ~= held or next(held.holes) == nil then
    if made then
      made:Destroy()
    end

    return
  end

  if made == nil then
    held.failed = true

    return
  end

  if held.copy then
    held.copy:Destroy()
  end

  held.copy = made
  held.cutWith = with

  for hole, list in held.pieces do
    if with[hole] then
      for _, piece in list do
        if not piece.hidden then
          piece.part.Parent = container
        end
      end
    elseif not held.holes[hole] then
      drop(list)
      held.pieces[hole] = nil
      held.yields[hole] = nil
    end
  end

  -- each crack's pieces shown give way to the newer ones shown with them
  for hole, yield in held.yields do
    if not with[hole] then
      continue
    end

    const newer = {}

    for other in with do
      if other.seq > hole.seq then
        table.insert(newer, other)
      end
    end

    yield(newer)
  end
end

-- cuts this crack's holes, one for each floor it found, into the floors and hides the real floors behind the
-- copies, yielding until each copy holding the hole shows. takes the crack's pieces, one list for each floor: they
-- show with the copy that holds their hole and go when a copy without their hole replaces it, so no frame shows a
-- hole without its pieces or pieces without their hole. `yield` hears, in the frame they show, the holes of newer
-- cracks shown on a floor, for that floor's pieces to give way to. answers nil and why when it cannot
function floors.join(
  sdk: any,
  ctx: any,
  found: Found,
  holes: { Hole },
  pieces: { { Piece } },
  yield: (index: number, newer: { Hole }) -> ()
): (Ticket?, string?)
  const container = sdk.container(ctx)
  const who = {}

  for _, floor in found.parts do
    const held = copies[floor]

    if held and held.failed then
      for _, list in pieces do
        drop(list)
      end

      return nil, `{floor.Name} could not be cut`
    end
  end

  sequence += 1

  for i, floor in found.parts do
    local held = copies[floor]

    if held == nil then
      held = {
        copy = nil,
        holes = {},
        cutWith = {},
        pieces = {},
        yields = {},
        again = false,
        cutting = nil,
        failed = false,
      }
      copies[floor] = held
    end

    const hole = holes[i]

    hole.seq = sequence
    held.holes[hole] = true
    held.pieces[hole] = pieces[i]
    held.yields[hole] = function(newer: { Hole })
      yield(i, newer)
    end
    held.again = true
  end

  local left = false

  -- this crack's holes leave the floors, as it ends or as its cut is refused
  const function leave()
    if left then
      return
    end

    left = true

    for i, floor in found.parts do
      const held = copies[floor]
      const hole = holes[i]

      if held == nil then
        drop(pieces[i])

        continue
      end

      held.holes[hole] = nil

      if held.cutting == who then
        held.cutting = nil
      end

      if next(held.holes) == nil then
        if held.copy then
          held.copy:Destroy()
        end

        for _, list in held.pieces do
          drop(list)
        end

        table.clear(held.yields)
        copies[floor] = nil
      else
        -- this crack's pieces stay until a copy without its hole shows
        held.again = true

        held.yields[hole] = nil

        if not held.cutWith[hole] then
          drop(pieces[i])
          held.pieces[hole] = nil
        end
      end
    end
  end

  sdk.hold(ctx, leave)

  -- until every floor shows a copy with this crack's hole, timed in seconds: a frame is 1/240 of one at 240 FPS
  local waited = 0
  const stop = sdk.step(ctx, function(dt: number)
    waited += dt
  end)

  while true do
    local ready = true

    for i, floor in found.parts do
      service(floor, container, who)

      const held = copies[floor]

      if held and held.failed then
        stop()
        leave()

        return nil, `{floor.Name} could not be cut`
      end

      if held == nil or held.copy == nil or not held.cutWith[holes[i]] then
        ready = false
      end
    end

    if ready then
      break
    end

    if waited > GIVE_UP then
      stop()
      leave()

      return nil, "the ground could not be cut in time"
    end

    sdk.wait(ctx, 1e-3)
  end

  stop()

  -- the real floors hide only once their copies show, through writers that bring them back as the last crack ends.
  -- a hidden part's Textures and Decals go on drawing, and fight the copy's for the same pixels (measured
  -- 2026-12-02), so each hides too
  for _, floor in found.parts do
    sdk.getWriter(ctx, floor, "LocalTransparencyModifier"):set(1)

    for _, child in floor:GetChildren() do
      if child:IsA("Decal") then
        sdk.getWriter(ctx, child, "LocalTransparencyModifier"):set(1)
      end
    end
  end

  const frames, sizes = {}, {}

  for i, floor in found.parts do
    frames[i], sizes[i] = floor.CFrame, floor.Size
  end

  return { found = found, container = container, who = who, frames = frames, sizes = sizes }, nil
end

-- runs a cut another crack left due on this crack's floors; call it from the crack's own loop while it plays.
-- false once a floor has gone, streamed out or been moved, which leaves the copy and the chunks where it was
function floors.keep(ticket: Ticket): boolean
  for i, floor in ticket.found.parts do
    if not floor:IsDescendantOf(workspace) or floor.CFrame ~= ticket.frames[i] or floor.Size ~= ticket.sizes[i] then
      return false
    end

    service(floor, ticket.container, ticket.who)
  end

  return true
end

return floors
