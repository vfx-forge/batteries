const AssetService = game:GetService("AssetService")

const fuse = require(script.Parent.fuse)
const shapes = require(script.Parent.shapes)

const replicate = {}

-- the most parts copied; the smallest go first, they barely change the outline
const MAX_PARTS = 64
-- a corner's push is divided by how far its direction leans off its faces' normals, so each face moves the whole
-- `inflate`; past this lean it is capped, or a sharp tip would spike out
const MIN_LEAN = 0.5
-- how far a primitive's normals lean out from its center: a block's flat faces barely bend, so an R6 copy read as
-- glass boxes outlined at their edges; leaned, each face bends all over like a soft lens
const ROUND = 0.8

-- the most vertices copied per Detail, since every one is shaded each frame
replicate.BUDGET = { Low = 1500, Medium = 3000, High = 5000 }
-- the most vertices one copied mesh keeps: a distortion shell needs the silhouette, not the detail. a full R15 body
-- (4575 vertices) shaded in 2.1 ms a frame, over budget (measured 2026-10-07)
replicate.PART_CAP = { Low = 80, Medium = 160, High = 320 }

-- each mesh read once per cap: an afterimage plays again and again on the same rig, and reading a mesh takes an
-- EditableMesh of it. false for one that could not be read: a mesh neither the game's owner nor the player owns
-- (nearly every avatar mesh in a live game) is refused, and asking again sent a yielding request for every part of
-- every build
const meshes: { [string]: shapes.Shape | false } = {}

export type Source = {
  part: BasePart?,
  piece: { shape: shapes.Shape, cframe: CFrame, size: Vector3 },
  kind: string,
  -- for a fused shell, the parts it was built around, as they stood
  bones: { { part: BasePart, cframe: CFrame, size: Vector3 } }?,
}

const PRIMITIVES = {
  [Enum.PartType.Block] = true,
  [Enum.PartType.Ball] = true,
  [Enum.PartType.Cylinder] = true,
  [Enum.PartType.Wedge] = true,
  [Enum.PartType.CornerWedge] = true,
}

-- the parts worth copying: seen, not a distortion's own, biggest first
const function partsOf(target: Instance): { BasePart }
  const found = {}

  const function consider(part: Instance)
    if not part:IsA("BasePart") or part.Transparency >= 1 then
      return
    end

    if part:HasTag("ForgeDistortion") or part:IsDescendantOf(workspace.Terrain) then
      return
    end

    table.insert(found, part)
  end

  consider(target)

  for _, d in target:GetDescendants() do
    consider(d)
  end

  table.sort(found, function(a: BasePart, b: BasePart)
    const sa, sb = a.Size, b.Size

    return sa.X * sa.Y * sa.Z > sb.X * sb.Y * sb.Z
  end)

  while #found > MAX_PARTS do
    table.remove(found)
  end

  return found
end

replicate.partsOf = partsOf

-- merges vertices that share a cell of an n x n x n grid over the unit cube; triangles that fold into a line or a
-- point go
const function clustered(shape: shapes.Shape, n: number): shapes.Shape
  const cells, sums, normals, counts = {}, {}, {}, {}
  const remap = {}

  for i, p in shape.positions do
    const key = math.floor((p.X + 0.5) * n * 0.9999)
      + math.floor((p.Y + 0.5) * n * 0.9999) * 64
      + math.floor((p.Z + 0.5) * n * 0.9999) * 4096
    local index = cells[key]

    if not index then
      table.insert(sums, Vector3.zero)
      table.insert(normals, Vector3.zero)
      table.insert(counts, 0)
      index = #sums
      cells[key] = index
    end

    sums[index] += p
    normals[index] += shape.normals[i]
    counts[index] += 1
    remap[i] = index
  end

  const out: shapes.Shape = { positions = {}, normals = {}, edge = {}, tris = {}, twoSided = false }

  for index, sum in sums do
    const n0 = normals[index]

    out.positions[index] = sum / counts[index]
    -- opposite faces of a thin part cancel: keep the first one's way
    out.normals[index] = if n0.Magnitude > 1e-3 then n0.Unit else Vector3.yAxis
    out.edge[index] = 1
  end

  const seen = {}

  for _, t in shape.tris do
    const a, b, c = remap[t[1]], remap[t[2]], remap[t[3]]

    if a == b or b == c or a == c then
      continue
    end

    const key = `{a}:{b}:{c}`

    if not seen[key] then
      seen[key] = true
      table.insert(out.tris, { a, b, c })
    end
  end

  return out
end

-- at most `cap` vertices, the grid coarser until they fit
const function simplified(shape: shapes.Shape, cap: number): shapes.Shape
  if #shape.positions <= cap then
    return shape
  end

  for n = 12, 2, -1 do
    const out = clustered(shape, n)

    if #out.positions <= cap and #out.tris > 0 then
      return out
    end
  end

  return clustered(shape, 2)
end

-- a loaded mesh as a Shape fitted to the unit cube, or nil when it can't be read
const function readMesh(part: MeshPart, cap: number): shapes.Shape?
  const ok, mesh = pcall(function()
    return AssetService:CreateEditableMeshAsync(Content.fromUri(part.MeshId))
  end)

  if not ok or not mesh then
    return nil
  end

  const shape: shapes.Shape = { positions = {}, normals = {}, edge = {}, tris = {}, twoSided = false }
  const corners = {}
  local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge

  for _, v in mesh:GetVertices() do
    const p = mesh:GetPosition(v)

    lo, hi = lo:Min(p), hi:Max(p)
  end

  const center, extent = (lo + hi) / 2, (hi - lo):Max(Vector3.one * 1e-6)

  for _, face in mesh:GetFaces() do
    const vertices = mesh:GetFaceVertices(face)
    const normals = mesh:GetFaceNormals(face)
    const a, b, c = mesh:GetPosition(vertices[1]), mesh:GetPosition(vertices[2]), mesh:GetPosition(vertices[3])
    const flat = (b - a):Cross(c - a)
    const tri = {}

    for k = 1, 3 do
      const nid = normals[k]
      -- one vertex per position and normal, so hard edges keep their own normals
      const key = `{vertices[k]}:{nid or 0}`
      local index = corners[key]

      if not index then
        const n = if nid then mesh:GetNormal(nid) else flat
        -- fitted into the unit cube, the normal stretches the other way
        const fitted = n * extent

        table.insert(shape.positions, (mesh:GetPosition(vertices[k]) - center) / extent)
        table.insert(shape.normals, if fitted.Magnitude > 1e-9 then fitted.Unit else Vector3.yAxis)
        table.insert(shape.edge, 1)
        index = #shape.positions
        corners[key] = index
      end

      tri[k] = index
    end

    table.insert(shape.tris, tri)
  end

  mesh:Destroy()

  if #shape.tris == 0 then
    return nil
  end

  return shapes.weld(simplified(shape, cap))
end

-- a copy of the mesh's shape, its points its own since a shell moves them
const function meshShape(part: MeshPart, cap: number): shapes.Shape?
  const key = `{part.MeshId}:{cap}`
  local shape = meshes[key]

  if shape == false then
    return nil
  end

  if shape == nil then
    shape = readMesh(part, cap)
    meshes[key] = shape or false

    if not shape then
      return nil
    end
  end

  return {
    positions = table.clone(shape.positions),
    normals = table.clone(shape.normals),
    edge = shape.edge,
    tris = shape.tris,
    twoSided = shape.twoSided,
    weld = shape.weld,
  }
end

-- the copy as one closed, smooth shell around its part: every vertex pushed `inflate` studs out, and the vertices at
-- one position (a box's corner, a mesh's hard edge) moved together along their faces' mean normal and given it as
-- their own. split, the faces pulled apart into seams, and each flat face bent the background as one block
const function shell(shape: shapes.Shape, size: Vector3, inflate: number, round: number)
  const weld = shape.weld or {}
  const sums, members = {}, {}

  for i, n in shape.normals do
    -- the normal in studs: a unit cube stretched by size turns its normals the other way
    local studs = n / size

    if studs.Magnitude <= 1e-9 then
      continue
    end

    const out = shape.positions[i] * size

    if round > 0 and out.Magnitude > 1e-9 then
      studs = studs.Unit + out.Unit * round
    end

    const group = weld[i] or i

    sums[group] = (sums[group] or Vector3.zero) + studs.Unit
    members[group] = members[group] or {}
    table.insert(members[group], studs.Unit)
  end

  for i, p in shape.positions do
    const group = weld[i] or i
    const sum = sums[group]

    if sum == nil or sum.Magnitude <= 1e-9 then
      continue
    end

    const direction = sum.Unit
    local lean = 1

    for _, n in members[group] do
      lean = math.min(lean, direction:Dot(n))
    end

    shape.normals[i] = (direction * size).Unit

    if inflate > 0 then
      shape.positions[i] = p + direction * (inflate / math.max(lean, MIN_LEAN)) / size
    end
  end

  shape.extent = nil
end

-- a part's own shape fitted to the unit cube, and what it was read from; nil for a part with no shape to read
const function partShape(part: BasePart, detail: string): (shapes.Shape?, string)
  if part:IsA("MeshPart") and part.MeshId ~= "" then
    return meshShape(part, replicate.PART_CAP[detail] or replicate.PART_CAP.Medium), "mesh"
  elseif part:IsA("Part") and PRIMITIVES[part.Shape] then
    return shapes.primitive(part.Shape, false, detail), "primitive"
  elseif part:IsA("WedgePart") then
    return shapes.primitive(Enum.PartType.Wedge, false, detail), "primitive"
  elseif part:IsA("CornerWedgePart") then
    return shapes.primitive(Enum.PartType.CornerWedge, false, detail), "primitive"
  end

  return nil, "ellipsoid"
end

-- one shell around the whole target as it stands now, in the target's own rotation; nil when there is no visible
-- part, or when the shell would take more vertices than the budget
function replicate.fused(
  target: Instance,
  opts: { budget: number, inflate: number, detail: string, pause: (() -> ())? }
): { Source }
  const parts, bones = {}, {}

  for _, part in partsOf(target) do
    const shape = partShape(part, opts.detail) or shapes.ellipsoid(false)

    table.insert(parts, { cframe = part.CFrame, size = part.Size, shape = shape })
    table.insert(bones, { part = part, cframe = part.CFrame, size = part.Size })
  end

  if #parts == 0 then
    return {}
  end

  const pivot = if target:IsA("PVInstance") then (target :: PVInstance):GetPivot() else parts[1].cframe
  const shape, cframe, size = fuse.shell(parts, pivot, opts)

  if not shape or not cframe or not size then
    return {}
  end

  return { { part = nil, piece = { shape = shape, cframe = cframe, size = size }, kind = "fused", bones = bones } }
end

-- copies of the target's parts, biggest first, as many as the vertex budget takes
function replicate.collect(target: Instance, opts: { budget: number, inflate: number, detail: string }): { Source }
  const sources = {}
  local used = 0

  for _, part in partsOf(target) do
    local shape, kind = partShape(part, opts.detail)

    -- a shape over what is left of the budget falls back to the coarse stand-in
    if not shape or used + #shape.positions > opts.budget then
      shape = shapes.ellipsoid(false)
      kind = "ellipsoid"
    end

    if used + #shape.positions > opts.budget then
      break
    end

    used += #shape.positions
    shell(shape, part.Size, opts.inflate, if kind == "primitive" then ROUND else 0)

    -- Size maps the shape's extent: the inflated copy is drawn that much bigger than the part
    const size = part.Size * shapes.extent(shape)

    table.insert(sources, { part = part, piece = { shape = shape, cframe = part.CFrame, size = size }, kind = kind })
  end

  return sources
end

-- every copy to where its part is now
function replicate.follow(sources: { Source })
  for _, source in sources do
    const part = source.part

    if part and part.Parent then
      source.piece.cframe = part.CFrame
    end
  end
end

return replicate
