const AssetService = game:GetService("AssetService")
const PhysicsService = game:GetService("PhysicsService")

const shapes = require(script.Parent.shapes)

const layers = {}

const WHITE = Color3.new(1, 1, 1)
-- a box collision skips the hull the engine works out for any other fidelity, the most of a mesh part's cost
-- (measured on the viewport stencil's walls, 2026-11-29); glass never collides
const MESH_OPTIONS = { CollisionFidelity = Enum.CollisionFidelity.Box }
-- the Transparency from which a Highlight's fill or outline is taken as showing nothing
const UNSEEN = 0.999
-- the depth a Highlight is made with, which the glass's own has whenever it is off
const THROUGH = Enum.HighlightDepthMode.AlwaysOnTop

-- the collision group the runtime registers that does not collide with StudioSelectable, so a click goes through
-- the glass; a place whose runtime has not registered it keeps the default group
layers.UNSELECTABLE = "ForgeMouseIgnore"
-- what a failed build says when the engine had no memory left for another editable mesh
layers.NO_MEMORY = "no memory left for another EditableMesh"

function layers.unselectable(part: BasePart)
  if PhysicsService:IsCollisionGroupRegistered(layers.UNSELECTABLE) then
    part.CollisionGroup = layers.UNSELECTABLE
  end
end

export type Piece = { shape: shapes.Shape, cframe: CFrame, size: Vector3 }

-- a piece's mesh, which all its echo layers draw: they differ only in size and in how far their glass bends, which
-- their parts' Transparency sets, so one write a frame serves them all
const function meshOf(shape: shapes.Shape)
  const mesh = AssetService:CreateEditableMesh()

  if mesh == nil then
    error(layers.NO_MEMORY, 0)
  end

  const count = #shape.positions
  -- in batches: an afterimage builds a few thousand vertices at every ghost, and one call a vertex took 5.5 ms of
  -- it against 3.7 (measured 2026-11-30)
  const vertices = mesh:BatchAdd(Enum.MeshAttribute.Vertex, shape.positions)
  const normals = mesh:BatchAdd(Enum.MeshAttribute.Normal, shape.normals)
  -- hidden until the first frame is written
  const colors = mesh:BatchAdd(Enum.MeshAttribute.Color, table.create(count, WHITE), table.create(count, 0))
  const corners, faceNormals, faceColors = {}, {}, {}

  for i, t in shape.tris do
    const a, b, c = t[1], t[2], t[3]

    corners[i] = { vertices[a], vertices[b], vertices[c] }
    faceNormals[i] = { normals[a], normals[b], normals[c] }
    faceColors[i] = { colors[a], colors[b], colors[c] }
  end

  const faces = mesh:BatchAdd(Enum.MeshAttribute.Face, corners)

  mesh:BatchSetFaceAttributes(faces, faceNormals)
  mesh:BatchSetFaceAttributes(faces, faceColors)

  return { mesh = mesh, vertices = vertices, normals = normals, colors = colors }
end

const function layer(drawn: any, twoSided: boolean, name: string, parent: Model)
  const part = AssetService:CreateMeshPartAsync(Content.fromObject(drawn.mesh), MESH_OPTIONS)
  part.Name = name
  part.Material = Enum.Material.Glass
  part.Transparency = 2
  part.Anchored = true
  part.CanCollide = false
  part.CanQuery = false
  part.CanTouch = false
  part.CastShadow = false
  part.Archivable = false
  part.Locked = true
  layers.unselectable(part)
  part.DoubleSided = twoSided
  part.Parent = parent
  return { part = part, size = nil :: Vector3?, transparency = 2 }
end

-- builds every piece's layers, shown under `holder`; errors where editable meshes are not allowed. a bare piece has
-- a mesh and no parts, for copies to draw
function layers.new(
  pieces: { Piece },
  opts: { echo: number, spread: number, falloff: number, bare: boolean? },
  holder: Instance
)
  const model = Instance.new("Model")
  model.Name = "Distortion"
  model.Archivable = false
  -- glass at Transparency 2 refracts only with a Highlight over it, and one that is off under the Model serves every
  -- part in it (measured 2026-10-07)
  const highlight = Instance.new("Highlight")
  highlight.Enabled = false
  highlight.Parent = model

  const self = {
    model = model,
    holder = holder,
    pieces = {},
    spread = opts.spread,
    falloff = opts.falloff,
    echo = math.clamp(math.round(opts.echo), 1, 3),
    shown = false,
    spares = {},
    -- the Highlight, whether its fill or outline shows, and what was last written to it
    cover = { highlight = highlight, shown = false, written = {} },
  }
  -- a build that fails part way leaves no mesh behind
  const built, problem = pcall(function()
    for index, piece in pieces do
      const drawn = meshOf(piece.shape)
      const entry = { shape = piece.shape, drawn = drawn, layers = {} }

      self.pieces[index] = entry

      if not opts.bare then
        for k = 1, self.echo do
          entry.layers[k] = layer(drawn, piece.shape.twoSided, `Layer{index}_{k}`, model)
        end
      end

      layers.place(self, index, piece.cframe, piece.size)
    end
  end)

  if not built then
    layers.destroy(self)
    error(problem, 0)
  end

  return self
end

-- another set of parts drawing a piece's mesh, or `drawn`, placed and faded on its own: an afterimage's ghosts all
-- show one shell, so a ghost costs a part a layer instead of a mesh of its own
function layers.copy(self: any, index: number, drawn: any?)
  const source = self.pieces[index]
  const entry = { shape = source.shape, drawn = drawn or source.drawn, layers = {} }

  for k = 1, self.echo do
    entry.layers[k] = layer(entry.drawn, source.shape.twoSided, `Copy{index}_{k}`, self.model)
  end

  return entry
end

-- a mesh of its own for a piece's copies, with the piece's faces, for a copy whose points move apart from the piece's;
-- destroyed with the rest
function layers.spare(self: any, index: number)
  const drawn = meshOf(self.pieces[index].shape)

  table.insert(self.spares, drawn)

  return drawn
end

-- a copy taken out of the scene to wait for its next ghost, or put back: making its parts again would cost a mesh part
-- each, and glass left in the scene hides the particles behind it even with nothing to bend
function layers.park(self: any, entry: any, parked: boolean)
  for _, l in entry.layers do
    l.part.Parent = if parked then nil else self.model
  end
end

function layers.drop(entry: any)
  for _, l in entry.layers do
    l.part:Destroy()
  end

  table.clear(entry.layers)
end

-- moves and sizes a piece; echo layer k (from 1) is (k - 1) x spread bigger. a flat axis keeps the mesh's own
-- thickness, which Size would otherwise blow up
function layers.place(self: any, index: number | any, cframe: CFrame, size: Vector3)
  const entry = if type(index) == "number" then self.pieces[index] else index
  const extent = shapes.extent(entry.shape)
  for k, l in entry.layers do
    const part = l.part
    local grown = size * (1 + (k - 1) * self.spread)
    const mesh = part.MeshSize
    grown = Vector3.new(
      if extent.X > 1e-6 then grown.X else mesh.X,
      if extent.Y > 1e-6 then grown.Y else mesh.Y,
      if extent.Z > 1e-6 then grown.Z else mesh.Z
    )
    if l.size ~= grown then
      part.Size = grown
      l.size = grown
    end

    if part.CFrame ~= cframe then
      part.CFrame = cframe
    end
  end
end

-- a frame's normals and alphas (and moved vertices: the frame's, or `positions` for a shape that moves itself) into a
-- piece's mesh. a changed mesh goes to the GPU whole that frame, which cost an afterimage's two dozen ghost meshes
-- 5.4 ms a frame (measured 2026-11-30), so write only what the frame changed
function layers.write(self: any, index: number | any, out, positions: { Vector3 }?)
  const drawn = (if type(index) == "number" then self.pieces[index] else index).drawn
  const mesh = drawn.mesh
  positions = out.positions or positions
  -- one call an attribute: a call a vertex took 0.43 ms a frame for a 2717 vertex ghost, a batch 0.094
  -- (measured 2026-11-30)
  mesh:BatchSetValues(drawn.normals, out.normals)
  mesh:BatchSetValues(drawn.colors, out.alpha)

  if positions then
    mesh:BatchSetValues(drawn.vertices, positions)
  end
end

-- how far every layer of a piece bends what is behind it, from 0 to 1, echo layers each falling off from the one
-- before. glass refracts nothing at Transparency 1 and more on the way to 2, so a fade costs a property a layer
-- instead of the whole mesh again. the bend comes on fast: measured against 2, it is 3x / (1 + 2x) of it at 1 + x
-- (0.26 at 1.1, 0.49 at 1.25, 0.75 at 1.5, 2026-11-30), so a straight Transparency fade held a ghost on and dropped
-- it at the end; the inverse makes the bend follow the strength
function layers.fade(self: any, index: number | any, strength: number)
  const entry = if type(index) == "number" then self.pieces[index] else index
  local fade = math.clamp(strength, 0, 1)

  for _, l in entry.layers do
    -- under 1 the glass turns opaque
    const transparency = 1.001 + fade / (3 - 2 * fade) * 0.999

    if math.abs(transparency - l.transparency) > 0.002 then
      l.part.Transparency = transparency
      l.transparency = transparency
    end

    fade *= self.falloff
  end
end

const function put(cover: any, property: string, value: any)
  if cover.written[property] ~= value then
    cover.highlight[property] = value
    cover.written[property] = value
  end
end

-- the fill and the outline the Highlight draws over every part of the glass, echo layers and copies with it, each a
-- color and a Transparency, and whether they show through what stands in front. it is on only while one of them
-- shows; a fill leaves the bend as it is (measured 2026-08-27 on a glass Part: the same with FillTransparency 1)
function layers.cover(
  self: any,
  fillColor: Color3,
  fillTransparency: number,
  outlineColor: Color3,
  outlineTransparency: number,
  depth: Enum.HighlightDepthMode
)
  const cover = self.cover

  if fillTransparency >= UNSEEN and outlineTransparency >= UNSEEN then
    layers.uncover(self)

    return
  end

  put(cover, "FillColor", fillColor)
  put(cover, "FillTransparency", fillTransparency)
  put(cover, "OutlineColor", outlineColor)
  put(cover, "OutlineTransparency", outlineTransparency)
  put(cover, "DepthMode", depth)

  if not cover.shown then
    cover.highlight.Enabled = true
    cover.shown = true
  end
end

-- the Highlight off again, as the glass has it until a fill or an outline is asked for: off, it draws nothing and
-- still lets the glass refract. a depth written for a fill goes back with it, so the glass is left as it was made
function layers.uncover(self: any)
  const cover = self.cover

  if cover.shown then
    cover.highlight.Enabled = false
    cover.shown = false
  end

  if cover.written.DepthMode ~= nil then
    put(cover, "DepthMode", THROUGH)
  end
end

-- in the scene or out of it: idle glass would still hide the particles behind it
function layers.setShown(self: any, shown: boolean)
  if self.shown == shown then
    return
  end

  self.shown = shown
  self.model.Parent = if shown then self.holder else nil
end

function layers.destroy(self: any)
  for _, entry in self.pieces do
    entry.drawn.mesh:Destroy()
  end

  for _, drawn in self.spares do
    drawn.mesh:Destroy()
  end

  self.model:Destroy()
end

return layers
