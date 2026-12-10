const RunService = game:GetService("RunService")
const GeometryService = game:GetService("GeometryService")
const MaterialService = game:GetService("MaterialService")
const CollectionService = game:GetService("CollectionService")

const look = require(script.Parent.look)
const cache = require(script.Parent.cache)
const surface = require(script.Parent.surface)

const floors = {}

-- a face this far from the plane's up is not a top; a top this far off the plane, or a flatness ray's hit this far
-- off it, is not on it (studs)
const TOP_ANGLE = math.cos(math.rad(1))
const ON_PLANE = 0.05
-- the flatness rays: how many on each ring, and how far out each ring lies in shares of the reach
const FLAT_RAYS = 8
const FLAT_RINGS = { 0.6, 0.95 }
-- how many parts with CanCollide off a ray steps past before it gives up, and how many it meets in all, invisible
-- ones and characters too
const STEPS = 64
const PASSES = 1024
-- how far from a non-solid part the ground under it may be for the part to lie on it (studs)
const LYING = 0.1
const LOCAL_AXES = { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis }
-- seconds a crack waits for its copies before it gives up on them
const GIVE_UP = 2
-- how thin a plain part of a split floor may be before it is left out: the engine's least size
const THIN = 0.001
-- how far over or under the plane a neighbor's top may lie and still break with it, as a curb or a step (studs)
const STEP = 2
-- how far over a floor's top a layer lying on it may reach and still be cut with it (the cutters stand a stud over
-- the top), how many layers deep the ground is looked for, the least top a lid has (square studs) and the most lids
-- a crack cuts
const LID = 0.9
const LAYERS = 3
const LID_AREA = 12
const LIDS = 4
-- how far over another floor's top one must lie to hide it where it covers it (studs)
const OVER = 1e-3
-- the samples along each side of the reach's square that find a floor covered by others
const COVER_SAMPLES = 12
-- how far from a hole a cell of a studded piece's grid keeps its studs: past the cutter's reach out of its cells
const STUD_CLEAR = 0.3
-- how far past a hole's cells the piece of floor cut for it reaches (studs)
const ROUND = 1.5
-- how thick a layer over the floor must be for its copy to collide: a thinner one is a coat of paint, and feet rest
-- on the floor under it (studs)
const LID_SOLID = 0.2

export type Filter = { mode: string, tag: string, group: string, respectCanCollide: boolean }
-- `left` says why the part hit was left as it lies, where the floors are the ones beside it
export type Found = { plane: CFrame, parts: { BasePart }, sides: { surface.Side }, left: string? }

-- a crack's hole in one floor: `cutter` answers the part cut out of it, the crack's own (a cut uses it and leaves
-- it), yielding the first time while the engine joins it, by the `wait` it is handed while another thread has it
-- joined, and nil when the engine would not; `key` names what that part is made from, so a cut by it can be kept
-- (see `cache`). the crack's middle and how far from it its chunks reach
-- (studs), the triangles the cutter stands on (world space, three corners to each), and `seq`, which orders the
-- holes on a floor, oldest first; `join` sets it. `solid` asks for the floor it is cut into to be walked as it is
-- broken (see `Copy`)
export type Hole = {
  cutter: (wait: () -> ()) -> BasePart?,
  key: string?,
  solid: boolean,
  at: Vector3,
  reach: number,
  flats: { Vector3 },
  seq: number,
}
-- a part of a crack's on one floor, shown with the copy that holds its hole unless it is hidden. `spare` is a part
-- it stands in for, kept out of sight and gone with it
export type Piece = { part: BasePart, spare: BasePart?, hidden: boolean? }
-- one crack's hold on its floors, for `keep`, and where each floor was as it was cut
-- `solid` says whether every one of them is walked as it is broken
export type Ticket = {
  found: Found,
  container: Instance,
  who: {},
  frames: { CFrame },
  sizes: { Vector3 },
  solid: boolean,
}
-- what this module keeps for each floor any crack is cut into: the copy that shows in its place, the holes cut into
-- it and those the running cut holds, and whether a cut is due or running. a floor's first copy waits out of sight
-- until the crack's other floors have theirs. kept across emits, as one floor's copy holds every crack on it. a
-- `solid` floor is walked as it is broken: its copy and every crack's pieces on it collide in their own shapes, and
-- each crack on it turns the floor's own CanCollide off for as long as it shows. the first crack on a floor decides
-- it for all that join it, so no crack's hole there is ever left with nothing to stand on
type Copy = {
  copy: Instance?,
  axis: Vector3,
  solid: boolean,
  holes: { [Hole]: true },
  cutWith: { [Hole]: true },
  cuttingWith: { [Hole]: true }?,
  waiting: boolean,
  pieces: { [Hole]: { Piece } },
  yields: { [Hole]: (newer: { Hole }) -> () },
  again: boolean,
  cutting: any,
  failed: boolean,
}

const copies: { [BasePart]: Copy } = {}
-- counts the holes made, so a floor knows its newest
local sequence = 0

-- whether a part is solid ground: one whose CanCollide a crack on it has turned off still is
const function collides(part: BasePart): boolean
  const held = copies[part]

  return part.CanCollide or (held ~= nil and held.solid)
end

-- whether a crack that asks for it, or any crack, would have `floor` walked as it is broken
const function solidOn(floor: BasePart, asked: boolean): boolean
  const held = copies[floor]

  if held then
    return held.solid
  end

  return asked and floor.CanCollide
end

-- a copy's collision, the one part or every part of a Folder of them
const function harden(copy: Instance, on: boolean)
  if copy:IsA("BasePart") then
    copy.CanCollide = on
  end

  for _, part in copy:GetDescendants() do
    if part:IsA("BasePart") then
      part.CanCollide = on
    end
  end
end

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
  -- `cast` passes through the parts with CanCollide off itself, as it cracks one that lies on the ground
  params.RespectCanCollide = false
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

-- whether the ground a ray met at `point` lies against a part it passed through: a road with CanCollide off laid on
-- a baseplate, not a grate or a trigger over the ground
const function lyingOn(part: BasePart, point: Vector3): boolean
  const at = part.CFrame:PointToObjectSpace(point)
  const half = part.Size / 2 + Vector3.one * LYING

  return math.abs(at.X) <= half.X and math.abs(at.Y) <= half.Y and math.abs(at.Z) <= half.Z
end

-- the parts down a ray a crack can land on, the one seen first: past invisible parts and characters, and with
-- `solid` past parts with CanCollide off, unless opaque ones lie on the ground under it, each on the next. then they
-- come top first, the ground they lie on last, for when one cannot be cracked; a grate over them is passed through.
-- an invisible part or a character goes into an Exclude filter as it is met, so it costs no step here or for a later
-- ray with the same `params`
const function cast(origin: Vector3, direction: Vector3, params: RaycastParams, solid: boolean): { RaycastResult }?
  local from = origin
  local left = direction.Magnitude
  local steps = 0
  const lying: { RaycastResult } = {}
  const way = direction.Unit
  const exclude = params.FilterType == Enum.RaycastFilterType.Exclude

  for _ = 1, PASSES do
    const hit = workspace:Raycast(from, way * left, params)

    if hit == nil then
      return nil
    end

    const part = hit.Instance
    const seen = part:IsA("Terrain") or (part.Transparency < 1 and not inCharacter(part))

    if not seen and exclude then
      params:AddToFilter(part)

      continue
    end

    if seen and not (solid and not collides(part :: BasePart)) then
      local top = #lying + 1
      local under = hit

      for i = #lying, 1, -1 do
        if not lyingOn(lying[i].Instance :: BasePart, under.Position) then
          break
        end

        top = i
        under = lying[i]
      end

      const chain = table.move(lying, top, #lying, 1, {})

      table.insert(chain, hit)

      return chain
    end

    if seen and part.Transparency == 0 then
      table.insert(lying, hit)
    end

    steps += 1

    if steps >= STEPS then
      return nil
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

-- whether the part's top along `axis` is a flat face of its box: a block's is, and a cylinder's two ends, which are
-- round, so the flatness rays leave out where the box runs on past the rim; a ball's is not, and a wedge's is a
-- triangle on two of its faces (a MeshPart's or a union's outline is left to the flatness rays too)
const function rectangular(part: BasePart, axis: Vector3): boolean
  if part:IsA("Part") then
    return part.Shape == Enum.PartType.Block or (part.Shape == Enum.PartType.Cylinder and math.abs(axis.X) > 0.5)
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
    lift = local_.Y,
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

-- whether the floor is cut as a block, its own pieces drawing its top as it does: a block part's is, whichever way
-- its top faces
const function blocky(part: BasePart): boolean
  return part:IsA("Part") and part.Shape == Enum.PartType.Block
end

-- why a face that can be seen draws something a cut would lose, or nil: a knob draws in the middle of each piece's
-- face, and a union draws no surfaces, so studs stay only on the top of a block, whose plain pieces keep them; every
-- face but the one under the top is seen
const function surfaced(part: BasePart, axis: Vector3): string?
  for _, face in FACES do
    const normal = Vector3.FromNormalId(face[1])

    if normal:Dot(axis) < -0.5 then
      continue
    end

    const kind = (part :: any)[face[2]].Name

    if not surface.draws(kind, part.Material.Name) then
      continue
    end

    if normal:Dot(axis) > 0.5 and blocky(part) and surface.studs(kind, part.Material.Name) then
      continue
    end

    return `{part.Name} shows {kind} on its {face[1].Name} face, which a cut would lose`
  end

  -- a top's Decals and Textures are carried onto its copies only on a part's own Top, the one face measured
  if axis.Y < 0.5 then
    for _, child in part:GetChildren() do
      if child:IsA("Decal") and Vector3.FromNormalId(child.Face):Dot(axis) > 0.5 then
        return `{part.Name} has {child.Name} on its {child.Face.Name} face, which faces up here: only a Top's are kept`
      end
    end
  end

  return nil
end

-- the floor a hit landed on, and the floors beside it that break with it: their tops face the same way within STEP
-- over or under it, under `origin`, they show from over it within the crack's reach, and they run on past it or meet
-- one that does at their own height (see `surface.floors`). a prop on the floor, a crate or a rock, is let be. nil
-- and why when the floor hit cannot be cracked
-- the floors beside the one a crack landed on, as `land` takes them in: each part with a flat top facing the
-- plane's way near its height, and that top as the plane sees it
const function beside(
  part: BasePart,
  plane: CFrame,
  height: number,
  reach: number,
  params: RaycastParams,
  solid: boolean
): ({ BasePart }, { surface.Side })
  const up = plane.UpVector
  const parts, sides = {}, {}
  const overlap = OverlapParams.new()

  overlap.CollisionGroup = params.CollisionGroup
  -- read below, as a floor a crack has turned CanCollide off on is solid ground still
  overlap.RespectCanCollide = false
  overlap.FilterType = params.FilterType
  overlap.FilterDescendantsInstances = params.FilterDescendantsInstances

  const near = workspace:GetPartBoundsInBox(
    plane * CFrame.new(0, -ON_PLANE, 0),
    Vector3.new(2 * reach, 2 * STEP + 2 * ON_PLANE, 2 * reach),
    overlap
  )

  for _, other in near do
    if other == part or other:IsA("Terrain") or other.Transparency >= 1 or not fixed(other) or inCharacter(other) then
      continue
    end

    if solid and not collides(other) then
      continue
    end

    const otherAxis = topAxis(other, up)

    if otherAxis == nil or not rectangular(other, otherAxis) or surfaced(other, otherAxis) then
      continue
    end

    const side = sideOf(other, plane, otherAxis)

    -- a tabletop over the attachment is not a floor under it
    if math.abs(side.lift) <= STEP and side.lift < height then
      table.insert(parts, other)
      table.insert(sides, side)
    end
  end

  return parts, sides
end

-- with `spare`, a hit that cannot be cut itself (Terrain, a curve, an uneven top, a loose part) is no reason to
-- refuse: it is left as it lies, and the floors beside it that can be cut are the crack's
const function land(
  hit: RaycastResult,
  origin: Vector3,
  reach: number,
  params: RaycastParams,
  filter: Filter,
  spare: boolean?
): (Found?, string?)
  const part = hit.Instance :: BasePart
  local axis: Vector3? = nil
  local why: string? = nil

  if part:IsA("Terrain") then
    why = "it landed on Terrain, which cannot be broken: only parts can"
  elseif not fixed(part) then
    why = `{part.Name} is not anchored, so it cannot be cracked`
  else
    axis = topAxis(part, hit.Normal)

    -- the chunks are cut from a slab of the part's box under its top, so a curve is refused
    if axis == nil or not rectangular(part, axis) then
      why = `the face of {part.Name} under it is not flat`
    else
      why = surfaced(part, axis)
    end
  end

  if why and not spare then
    return nil, why
  end

  -- a hit left as it lies keeps the first place among the floors, so those beside it are judged as beside a floor
  const spared = why ~= nil
  const left = why
  -- its box's own top way where it has one, since a mesh's uneven top faces any way; else straight up
  const up = if not spared then hit.Normal elseif axis then part.CFrame:VectorToWorldSpace(axis) else Vector3.yAxis

  -- the plane's right runs along the floor, so the hole's square follows its edges
  local right = if axis
    then part.CFrame:VectorToWorldSpace(if math.abs(axis.X) < 0.5 then Vector3.xAxis else Vector3.zAxis)
    else Vector3.xAxis

  right = (right - up * right:Dot(up)).Unit

  local plane = CFrame.fromMatrix(hit.Position, right, up)
  local height = (origin - hit.Position):Dot(up)
  -- a crack on a part with CanCollide off takes in its like beside it
  const solid = filter.respectCanCollide and collides(part)

  if spared then
    -- the crack lies on the floors it cuts: the plane settles on the top nearest the hit's height
    local nearest: number? = nil

    for _, side in select(2, beside(part, plane, height, reach, params, solid)) do
      if nearest == nil or math.abs(side.lift) < math.abs(nearest) then
        nearest = side.lift
      end
    end

    if nearest == nil then
      return nil, why
    end

    plane *= CFrame.new(0, nearest, 0)
    height -= nearest
  end

  const parts, sides = beside(part, plane, height, reach, params, solid)

  table.insert(parts, 1, part)
  table.insert(
    sides,
    1,
    if axis
      then sideOf(part, plane, axis)
      else {
        rect = { cx = 0, cz = 0, rx = 1, rz = 0, hx = 0, hz = 0 },
        lift = 0,
        toFloor = part.CFrame:Inverse() * plane,
        axis = Vector3.yAxis,
        half = Vector3.zero,
      }
  )

  const rects, lifts = {}, {}

  for i, side in sides do
    rects[i] = side.rect
    lifts[i] = side.lift
  end

  const joined = surface.floors(rects, lifts, reach, ON_PLANE, ON_PLANE)
  -- a floor hidden under others where the crack reaches, a baseplate under a road, is let be
  local shown, shownSides = {}, {}

  for i, p in parts do
    if not joined[i] then
      continue
    end

    const over = {}

    for j, other in sides do
      if j ~= i and joined[j] and other.lift > sides[i].lift + OVER then
        table.insert(over, other.rect)
      end
    end

    if i == 1 or not surface.covered(sides[i].rect, over, reach, COVER_SAMPLES) then
      table.insert(shown, p)
      table.insert(shownSides, sides[i])
    end
  end

  -- only the floors themselves must be flat: a ray that lands on something else (a crate on the floor) is let be,
  -- and a floor beside the one hit that is not is left out, as a prop is
  const index = {}

  for i, p in shown do
    index[p] = i
  end

  const dropped = { [1] = spared or nil }

  for _, ring in FLAT_RINGS do
    for i = 1, FLAT_RAYS do
      const angle = 2 * math.pi * (i + ring) / FLAT_RAYS
      const x, z = math.cos(angle) * reach * ring, math.sin(angle) * reach * ring
      -- from high enough over the plane that a top rising away from the hit is met from above, and down as far
      -- under it, so one falling away is met too
      const rise = math.max(4, reach * ring) + STEP
      const chain = cast(plane * Vector3.new(x, rise, z), -up * (2 * rise), params, solid)
      const ray = if chain then chain[1] else nil
      const off = if ray then plane:PointToObjectSpace(ray.Position).Y else -math.huge
      const f = if ray then index[ray.Instance] else nil

      if f and math.abs(off - shownSides[f].lift) > ON_PLANE then
        if f == 1 and not spare then
          return nil, `the top of {shown[1].Name} is not flat under the crack`
        end

        why = why or `the top of {shown[1].Name} is not flat under the crack`
        dropped[f] = true
      end

      -- over a floor's box but nothing there at its top: a MeshPart's or a union's outline is not its box
      for g, side in shownSides do
        if surface.inside({ side.rect }, x, z) and off < side.lift - ON_PLANE then
          if g == 1 and not spare then
            return nil, `the top of {shown[1].Name} does not fill its box under the crack`
          end

          why = why or `the top of {shown[1].Name} does not fill its box under the crack`
          dropped[g] = true
        end
      end
    end
  end

  const kept, keptSides = {}, {}

  for i, p in shown do
    if not dropped[i] then
      table.insert(kept, p)
      table.insert(keptSides, shownSides[i])
    end
  end

  if #kept == 0 then
    return nil, why
  end

  return { plane = plane, parts = kept, sides = keptSides, left = left }, nil
end

-- the floors a crack `reach` studs in reach lands on, found down from `origin` for `range` studs: the part hit and
-- the parts beside it whose tops face the same way near its height. answers nil and why when there is none, or none
-- of it can be cut. where the part hit cannot be cut and one beside it can, that one is the crack's, and the part
-- hit is left whole
function floors.find(
  origin: Vector3,
  range: number,
  reach: number,
  filter: Filter,
  exclude: { Instance }
): (Found?, string?)
  const params = rayParams(filter, exclude)
  const chain = cast(origin, Vector3.new(0, -range, 0), params, filter.respectCanCollide)

  if chain == nil then
    return nil, "there is no ground under it within Range"
  end

  -- a part lying on the ground that cannot be cracked, a rock or a bush, leaves the one under it to crack, and so on
  -- down to the ground
  local first = nil :: string?

  for _, hit in chain do
    const found, why = land(hit, origin, reach, params, filter)

    if found then
      return found, nil
    end

    first = first or why
  end

  -- a thin layer over the ground that cannot be cut itself, a painted patch or a path laid as a union, is passed
  -- through to the ground it lies on, where the cutters still reach up through it (see `floors.lids`)
  if params.FilterType == Enum.RaycastFilterType.Exclude then
    local over = chain[#chain]

    for _ = 1, LAYERS do
      params:AddToFilter(over.Instance)

      const under = cast(origin, Vector3.new(0, -range, 0), params, filter.respectCanCollide)

      if under == nil or over.Position.Y - under[#under].Position.Y > LID then
        break
      end

      for _, hit in under do
        const found = land(hit, origin, reach, params, filter)

        if found then
          return found, nil
        end
      end

      over = under[#under]
    end
  end

  -- mixed ground: the floors beside the ground it landed on, that ground left as it lies. asked last, so a patch
  -- over ground that can be cut still gives way to it
  const around = land(chain[#chain], origin, reach, rayParams(filter, exclude), filter, true)

  if around then
    return around, nil
  end

  return nil, first
end

-- the floor's SurfaceAppearance onto its cut copy, and with `top` its top's Textures and Decals: a union draws no
-- Decals, so a top Decal goes on as a Texture, its pattern started at `corner` in the floor's space (see
-- `look.carry`). the floor's other faces keep their own Decals and Textures showing, which a copy carrying them too
-- would draw twice
const function dress(from: BasePart, to: BasePart, corner: Vector3, top: boolean)
  for _, child in from:GetChildren() do
    if child:IsA("SurfaceAppearance") then
      const was = child.Archivable

      child.Archivable = true

      const copy = child:Clone()

      child.Archivable = was
      copy.Parent = to
    end
  end

  if top then
    look.carry(from, to, corner)
  end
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

-- `source` with `cutters` taken out of it, or nil when the cut failed and false when it took everything. `solid`
-- has it collide in its own shape, hole and all: a box would cover the hole
const function subtract(source: BasePart, cutters: { BasePart }, solid: boolean): (BasePart | false)?
  const ok, result = pcall(function()
    return GeometryService:SubtractAsync(source, cutters, {
      CollisionFidelity = if solid
        then Enum.CollisionFidelity.PreciseConvexDecomposition
        else Enum.CollisionFidelity.Box,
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

-- the key a cut of `part` by these holes is kept under, `kind` and `numbers` telling it from the part's other cuts;
-- nil when a hole has no key
const function named(kind: string, part: BasePart, holes: { Hole }, numbers: { number }): string?
  const keys = {}

  for _, hole in holes do
    if hole.key == nil then
      return nil
    end

    table.insert(keys, `{#hole.key}:{hole.key}`)
  end

  table.sort(keys)

  return cache.key(`{kind}|{cache.sign(part, numbers)}|{table.concat(keys)}`, numbers)
end

-- `source` with the holes' cutters and `more` taken out of it, as `subtract` answers. a cut kept under `name` costs
-- the engine nothing and stands no cutter
const function carve(
  source: BasePart,
  holes: { Hole },
  more: { BasePart },
  name: string?,
  wait: () -> (),
  solid: boolean
): (BasePart | false)?
  if name then
    const kept = cache.take(name)

    if kept then
      return kept[1] or false
    end
  end

  const cutters = table.clone(more)

  for _, hole in holes do
    const cutter = hole.cutter(wait)

    if cutter == nil then
      return nil
    end

    table.insert(cutters, cutter)
  end

  const holed = subtract(source, cutters, solid)

  if name and holed ~= nil then
    cache.keep(name, if holed then { holed } else {})
  end

  return holed
end

-- how many studs the floor's material pattern repeats over, or nil when that is not known: a built-in material's,
-- and an Organic variant's, which does not repeat on its tile (measured 2026-12-07)
const function period(floor: BasePart): number?
  const ok, variant = pcall(function()
    const name = if floor.MaterialVariant ~= ""
      then floor.MaterialVariant
      else MaterialService:GetBaseMaterialOverride(floor.Material)

    return MaterialService:GetMaterialVariant(floor.Material, name)
  end)

  if not ok or variant == nil or variant.MaterialPattern ~= Enum.MaterialPattern.Regular then
    return nil
  end

  return variant.StudsPerTile
end

-- the surface type a part's face along its own `axis` shows
const function faceKind(part: BasePart, axis: Vector3): string
  for _, face in FACES do
    if Vector3.FromNormalId(face[1]):Dot(axis) > 0.5 then
      return (part :: any)[face[2]].Name
    end
  end

  return "Smooth"
end

-- a block floor with every hole cut out, as a Folder of pieces cut from the floor over each cluster of holes and
-- plain parts for the rest, meeting them and each other edge to edge. they are laid out by `surface.span` along the
-- top's own axes, toward the corner its pattern and studs start from, so each draws them where the floor does. a
-- union draws no studs (measured 2026-12-07), so on a studded top a piece keeps only the cells of the stud grid a
-- hole comes near and plain parts take the rest. nil when a cut failed
const function split(floor: Part, axis: Vector3, holes: { Hole }, wait: () -> (), solid: boolean): Folder?
  const along, across = surface.anchor(axis)
  const size = floor.Size
  const hx, hz = math.abs(along:Dot(size)) / 2, math.abs(across:Dot(size)) / 2
  const deep = axis:Abs() * size
  const studs = surface.studs(faceKind(floor, axis), floor.Material.Name)
  const repeats = surface.common(period(floor), studs)

  -- each hole's span on the top, then those that meet joined into one piece, its span laid out again
  type Cluster = { holes: { Hole }, raw: { number }, span: { number } }

  const function lay(raw: { number }): { number }
    const left, right = surface.span(hx, raw[1], raw[2], repeats)
    const back, front = surface.span(hz, raw[3], raw[4], repeats)

    return { left, right, back, front }
  end

  local clusters: { Cluster } = {}

  for _, hole in holes do
    const raw = { math.huge, -math.huge, math.huge, -math.huge }

    for _, corner in hole.flats do
      const at = floor.CFrame:PointToObjectSpace(corner)
      const x, z = along:Dot(at), across:Dot(at)

      raw[1], raw[2] = math.min(raw[1], x - ROUND), math.max(raw[2], x + ROUND)
      raw[3], raw[4] = math.min(raw[3], z - ROUND), math.max(raw[4], z + ROUND)
    end

    table.insert(clusters, { holes = { hole }, raw = raw, span = lay(raw) })
  end

  local merged = true

  while merged do
    merged = false

    for i = 1, #clusters do
      for j = i + 1, #clusters do
        const a, b = clusters[i].span, clusters[j].span

        if math.min(a[2], b[2]) >= math.max(a[1], b[1]) and math.min(a[4], b[4]) >= math.max(a[3], b[3]) then
          const one, other = clusters[i], clusters[j]
          const raw = {
            math.min(one.raw[1], other.raw[1]),
            math.max(one.raw[2], other.raw[2]),
            math.min(one.raw[3], other.raw[3]),
            math.max(one.raw[4], other.raw[4]),
          }

          table.move(other.holes, 1, #other.holes, #one.holes + 1, one.holes)
          one.raw, one.span = raw, lay(raw)
          table.remove(clusters, j)
          merged = true

          break
        end
      end

      if merged then
        break
      end
    end
  end

  const folder = Instance.new("Folder")
  -- one bare copy of the floor that every part is cloned from, as a floor may hold a deep tree
  const template = floors.source(floor)

  folder.Name = floor.Name
  folder.Archivable = false

  -- the box over the top's fromX..toX and fromZ..toZ, through the floor and `extra` studs past each face of it
  const function box(fromX: number, toX: number, fromZ: number, toZ: number, extra: number): (Vector3, CFrame)
    const wide = along:Abs() * (toX - fromX) + across:Abs() * (toZ - fromZ) + axis:Abs() * 2 * extra

    return deep + wide, floor.CFrame * CFrame.new(along * (fromX + toX) / 2 + across * (fromZ + toZ) / 2)
  end

  -- a part of the floor's own over the top's fromX..toX and fromZ..toZ
  const function plain(fromX: number, toX: number, fromZ: number, toZ: number)
    if toX - fromX < THIN or toZ - fromZ < THIN then
      return
    end

    const part = template:Clone()

    part.Size, part.CFrame = box(fromX, toX, fromZ, toZ, 0)
    dress(floor, part, along * toX + across * toZ, axis.Y > 0.5)
    shell(part, folder)
  end

  const spans = {}

  for _, cluster in clusters do
    table.insert(spans, cluster.span)
  end

  for _, rect in surface.tiles(hx, hz, spans) do
    plain(rect[1], rect[2], rect[3], rect[4])
  end

  for _, cluster in clusters do
    const left, right, back, front = table.unpack(cluster.span)

    if right - left < THIN or front - back < THIN then
      continue
    end

    const spares = {}

    if studs then
      const triangles = {}

      for _, hole in cluster.holes do
        for _, corner in hole.flats do
          const at = floor.CFrame:PointToObjectSpace(corner)

          table.insert(triangles, along:Dot(at))
          table.insert(triangles, across:Dot(at))
        end
      end

      for _, rect in surface.free(left, right, back, front, studs, hx, hz, triangles, STUD_CLEAR) do
        plain(rect[1], rect[2], rect[3], rect[4])

        const spare = Instance.new("Part")

        spare.Anchored = true
        spare.Size, spare.CFrame = box(rect[1], rect[2], rect[3], rect[4], 1)
        table.insert(spares, spare)
      end
    end

    const piece = template:Clone()

    piece.Size, piece.CFrame = box(left, right, back, front, 0)

    const name =
      named(if solid then "piece+solid" else "piece", floor, cluster.holes, { left, right, back, front, studs or 0 })
    const holed = carve(piece, cluster.holes, spares, name, wait, solid)

    piece:Destroy()

    for _, spare in spares do
      spare:Destroy()
    end

    if holed == nil then
      template:Destroy()
      folder:Destroy()

      return nil
    end

    if holed then
      dress(floor, holed, floor.CFrame:PointToObjectSpace(holed.ExtentsCFrame.Position), axis.Y > 0.5)
      shell(holed, folder)
    end
  end

  template:Destroy()

  return folder
end

-- the floor with every hole cut out of it, or nil when the cut failed. a cut that takes the whole floor answers
-- an empty Folder, and a block floor a Folder of its pieces
const function cut(floor: BasePart, axis: Vector3, holes: { Hole }, wait: () -> (), solid: boolean): Instance?
  if blocky(floor) then
    return split(floor :: Part, axis, holes, wait, solid)
  end

  const source = floors.source(floor)
  const holed = carve(source, holes, {}, named(if solid then "floor+solid" else "floor", floor, holes, {}), wait, solid)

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
const function service(floor: BasePart, container: Instance, who: any, wait: () -> ())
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
  held.cuttingWith = with

  const made = cut(floor, held.axis, holes, wait, held.solid)

  held.cuttingWith = nil

  if made and made:IsA("BasePart") then
    dress(floor, made, Vector3.zero, held.axis.Y > 0.5)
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

  -- the floor still shows while its first copy waits, and the two would fight for the same pixels
  const first = held.copy == nil or held.waiting

  -- the new copy collides before the old one goes, so a walked floor is never without one
  harden(made, held.solid)

  if held.copy then
    held.copy:Destroy()
  end

  if first then
    made.Parent = nil
  end

  held.copy = made
  held.cutWith = with
  held.waiting = first

  for hole, list in held.pieces do
    if with[hole] then
      for _, piece in list do
        if not piece.hidden and not first then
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

-- whether a hole reaches through the floor's face along its own `normal`
const function breaks(floor: BasePart, hole: Hole, normal: Vector3): boolean
  const face = math.abs((floor.Size / 2):Dot(normal))

  for _, corner in hole.flats do
    if floor.CFrame:PointToObjectSpace(corner):Dot(normal) >= face - ON_PLANE then
      return true
    end
  end

  return false
end

-- cuts this crack's holes, one for each floor it found, into the floors and hides the real floors behind the
-- copies, yielding until each copy holding the hole shows. takes the crack's pieces, one list for each floor: they
-- show with the copy that holds their hole and go when a copy without their hole replaces it, so no frame shows a
-- hole without its pieces or pieces without their hole. `yield` hears, in the frame they show, the holes of newer
-- cracks shown on a floor, for that floor's pieces to give way to. answers nil, why and the floor that refused its
-- cut when it cannot
function floors.join(
  sdk: any,
  ctx: any,
  found: Found,
  holes: { Hole },
  pieces: { { Piece } },
  yield: (index: number, newer: { Hole }) -> (),
  run: (work: () -> ()) -> (),
  wait: () -> ()
): (Ticket?, string?, BasePart?)
  const container = sdk.container(ctx)
  local walked = true
  const who = {}

  for _, floor in found.parts do
    const held = copies[floor]

    if held and held.failed then
      for _, list in pieces do
        drop(list)
      end

      return nil, `{floor.Name} could not be cut`, floor
    end
  end

  sequence += 1

  for i, floor in found.parts do
    local held = copies[floor]

    if held == nil then
      held = {
        copy = nil,
        axis = found.sides[i].axis,
        solid = holes[i].solid and floor.CanCollide,
        holes = {},
        cutWith = {},
        cuttingWith = nil,
        waiting = false,
        pieces = {},
        yields = {},
        again = false,
        cutting = nil,
        failed = false,
      }
      copies[floor] = held
    end

    const hole = holes[i]

    walked = walked and held.solid

    -- the crack's chunks collide where the floor is walked, whatever the crack asked for
    for _, piece in pieces[i] do
      piece.part.CanCollide = held.solid
    end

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

        -- a cut running for another crack may land with this hole in it, and needs them as much
        if not held.cutWith[hole] and not (held.cuttingWith and held.cuttingWith[hole]) then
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
      -- each floor's cut runs on a thread of its own, as its chunks' does
      run(function()
        service(floor, container, who, wait)
      end)

      const held = copies[floor]

      if held and held.failed then
        stop()
        leave()

        return nil, `{floor.Name} could not be cut`, floor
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

    wait()
  end

  stop()

  -- every floor's copy shows in this frame, and its pieces with it
  for _, floor in found.parts do
    const held = copies[floor]

    if held == nil or not held.waiting or held.copy == nil then
      continue
    end

    held.waiting = false
    held.copy.Parent = container

    for hole, list in held.pieces do
      if held.cutWith[hole] then
        for _, piece in list do
          if not piece.hidden then
            piece.part.Parent = container
          end
        end
      end
    end
  end

  -- the real floors hide only once their copies show, through writers that bring them back as the last crack ends.
  -- a hidden part's Textures and Decals go on drawing (measured 2026-12-02), so those on its top hide too: they
  -- would fight the copy's for the same pixels, or draw over the hole. those on its other faces go on showing, but
  -- for a face the hole breaks through, a curb's side, where they would hang over it
  for i, floor in found.parts do
    const axis = found.sides[i].axis

    sdk.getWriter(ctx, floor, "LocalTransparencyModifier"):set(1)

    -- a walked floor gives its collision to its copy and the chunks, which show and collide by now. through a
    -- writer too, so it is solid again as the last crack on it ends, however that crack ends
    const held = copies[floor]

    if held and held.solid and held.copy and held.copy.Parent then
      -- a part that collides is found by every ray and query whatever its CanQuery says, and one that does not
      -- only with it on (measured 2026-12-10): on, the floor is found as it was
      sdk.getWriter(ctx, floor, "CanQuery"):set(true)
      sdk.getWriter(ctx, floor, "CanCollide"):set(false)
    end

    for _, child in floor:GetChildren() do
      if not child:IsA("Decal") then
        continue
      end

      const normal = Vector3.FromNormalId(child.Face)
      const toward = normal:Dot(axis)

      if toward > 0.5 or (toward > -0.5 and breaks(floor, holes[i], normal)) then
        sdk.getWriter(ctx, child, "LocalTransparencyModifier"):set(1)
      end
    end
  end

  const frames, sizes = {}, {}

  for i, floor in found.parts do
    frames[i], sizes[i] = floor.CFrame, floor.Size
  end

  return { found = found, container = container, who = who, frames = frames, sizes = sizes, solid = walked }, nil
end

-- runs a cut another crack left due on this crack's floors; call it from the crack's own loop while it plays.
-- false once a floor has gone, streamed out or been moved, which leaves the copy and the chunks where it was
function floors.keep(ticket: Ticket, wait: () -> ()): boolean
  for i, floor in ticket.found.parts do
    if not floor:IsDescendantOf(workspace) or floor.CFrame ~= ticket.frames[i] or floor.Size ~= ticket.sizes[i] then
      return false
    end

    service(floor, ticket.container, ticket.who, wait)
  end

  return true
end

-- the thin layers lying over the floors a crack cuts, which would lie on over its hole: anchored parts that are not
-- floors of it, their tops within the cutters' reach over the plane. the widest few, as each costs a cut; a flower or
-- a pebble is let be, as any prop is. the Filter's tag holds for them as for the floors: a part it passes through,
-- or with Include Tag one without the tag, is no layer of this crack
function floors.lids(
  plane: CFrame,
  reach: number,
  cut: { BasePart },
  exclude: { Instance },
  filter: Filter
): { BasePart }
  const overlap = OverlapParams.new()
  const floor = {}

  for _, part in cut do
    floor[part] = true
  end

  if filter.mode == "Include Tag" then
    overlap.FilterType = Enum.RaycastFilterType.Include
    overlap.FilterDescendantsInstances = tagged(filter)
  else
    const skip = table.clone(exclude)

    table.move(cut, 1, #cut, #skip + 1, skip)

    for _, instance in tagged(filter) do
      table.insert(skip, instance)
    end

    overlap.FilterDescendantsInstances = skip
  end

  const near =
    workspace:GetPartBoundsInBox(plane * CFrame.new(0, LID / 2, 0), Vector3.new(2 * reach, LID, 2 * reach), overlap)
  const found = {}
  const area = {}

  for _, part in near do
    if floor[part] or part:IsA("Terrain") or part.Transparency >= 1 or not fixed(part) or inCharacter(part) then
      continue
    end

    const at = plane:ToObjectSpace(part.CFrame)
    const size = part.Size
    const tall = math.abs(at.RightVector.Y) * size.X
      + math.abs(at.UpVector.Y) * size.Y
      + math.abs(at.LookVector.Y) * size.Z
    const top = at.Position.Y + tall / 2
    const wide = size.X * size.Y * size.Z / math.max(tall, 1e-3)

    if top > ON_PLANE and top <= LID and wide >= LID_AREA then
      table.insert(found, part)
      area[part] = wide
    end
  end

  table.sort(found, function(a: BasePart, b: BasePart): boolean
    return area[a] > area[b]
  end)

  for i = #found, LIDS + 1, -1 do
    found[i] = nil
  end

  return found
end

-- whether a layer over the floor is thick enough to stand on, so that its copy collides for a crack that is walked
function floors.thick(part: BasePart): boolean
  const size = part.Size

  return math.min(size.X, size.Y, size.Z) >= LID_SOLID
end

-- a lid with a crack's hole taken out of it, ready to show in its place: nil when the cut failed or the hole does
-- not reach it, so the lid is left as it lies, and false when the cut took the whole lid. yields, unless the cut is
-- kept
function floors.lid(part: BasePart, hole: Hole, container: Instance, wait: () -> ()): (BasePart | false)?
  -- a layer thick enough to stand on is cut to collide in its own shape for a crack that is walked
  const solid = hole.solid and part.CanCollide and floors.thick(part)
  const half = part.Size / 2
  local low, high = Vector3.one * math.huge, Vector3.one * -math.huge

  for _, corner in hole.flats do
    const at = part.CFrame:PointToObjectSpace(corner)

    low, high = low:Min(at), high:Max(at)
  end

  -- the box about the hole's cells, a cutter's height over and under them, against the lid's own
  const reach = half + Vector3.one * LID

  if
    low.X > reach.X
    or low.Y > reach.Y
    or low.Z > reach.Z
    or high.X < -reach.X
    or high.Y < -reach.Y
    or high.Z < -reach.Z
  then
    return nil
  end

  const source = floors.source(part)
  const holed = carve(
    source,
    { hole },
    {},
    named(if solid then "lid+solid" else "lid", part, { hole }, {}),
    wait,
    solid
  )

  source:Destroy()

  if holed then
    shell(holed, container)
    holed.Parent = nil
  end

  return holed
end

-- cuts the holes of a crack yet to play into its floors, one for each floor it found, and keeps the cuts (see
-- `cache`): the crack then shows without waiting on the engine, on floors no other crack is open on. the cuts run on
-- threads `run` starts, and `refused` hears each floor the engine would not cut
function floors.precut(
  found: Found,
  holes: { Hole },
  run: (work: () -> ()) -> (),
  wait: () -> (),
  refused: (floor: BasePart) -> ()
)
  for i, floor in found.parts do
    run(function()
      const made = cut(floor, found.sides[i].axis, { holes[i] }, wait, solidOn(floor, holes[i].solid))

      if made then
        made:Destroy()
      else
        refused(floor)
      end
    end)
  end
end

return floors
