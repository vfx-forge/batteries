--!native
const shapes = {}

const TAU = 2 * math.pi

-- columns x rows (sphere, dome, torus), rings x segments (disc), along x around (tube)
const GRIDS = {
  sphere = { Low = { 24, 12 }, Medium = { 36, 18 }, High = { 52, 26 } },
  disc = { Low = { 8, 24 }, Medium = { 12, 36 }, High = { 18, 52 } },
  tube = { Low = { 16, 8 }, Medium = { 24, 10 }, High = { 40, 12 } },
}

GRIDS.dome = GRIDS.sphere
GRIDS.torus = GRIDS.sphere

-- the face subdivisions of a flat-faced primitive, so its normals have vertices to bend
const FACE_STEPS = { Low = 2, Medium = 4, High = 6 }

-- a shape as plain data, fitted into the unit cube around the origin so a MeshPart's Size scales it exactly:
-- positions, original normals, an edge weight (0 on every border) and a ripple coordinate
export type Shape = {
  positions: { Vector3 },
  normals: { Vector3 },
  edge: { number },
  r: { number }?,
  tris: { { number } },
  twoSided: boolean,
  axisRadius: number?,
  weld: { number }?,
  inverted: boolean?,
  -- filled in by shapes.extent
  extent: Vector3?,
}

const function smoothstep(a: number, b: number, x: number): number
  const t = math.clamp((x - a) / (b - a), 0, 1)

  return t * t * (3 - 2 * t)
end

function shapes.grid(detail: string, kind: string): (number, number)
  const grids = GRIDS[kind]
  const g = grids[detail] or grids.Medium

  return g[1], g[2]
end

-- the shape's extent per axis, kept on it: a MeshPart's Size maps this extent; 0 on a flat axis
function shapes.extent(shape: Shape): Vector3
  if shape.extent then
    return shape.extent
  end

  local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge

  for _, p in shape.positions do
    lo, hi = lo:Min(p), hi:Max(p)
  end

  shape.extent = hi - lo

  return hi - lo
end

const function new(withR: boolean): Shape
  return {
    positions = {},
    normals = {},
    edge = {},
    r = if withR then {} else nil,
    tris = {},
    twoSided = false,
  }
end

const function add(shape: Shape, p: Vector3, n: Vector3, edge: number, r: number?): number
  table.insert(shape.positions, p)
  table.insert(shape.normals, n.Unit)
  table.insert(shape.edge, edge)

  if shape.r then
    table.insert(shape.r, r or 0)
  end

  return #shape.positions
end

const function quad(shape: Shape, a: number, b: number, c: number, d: number)
  table.insert(shape.tris, { a, b, c })
  table.insert(shape.tris, { a, c, d })
end

-- winds every triangle the way its vertices' normals face, whatever order it was added in
const function orient(shape: Shape)
  const positions, normals = shape.positions, shape.normals

  for _, t in shape.tris do
    const a, b, c = positions[t[1]], positions[t[2]], positions[t[3]]
    const face = (b - a):Cross(c - a)

    if face:Dot(normals[t[1]] + normals[t[2]] + normals[t[3]]) < 0 then
      t[2], t[3] = t[3], t[2]
    end
  end
end

-- turns the shape inside out: normals in, triangles rewound so only the far side draws
const function invert(shape: Shape)
  for i, n in shape.normals do
    shape.normals[i] = -n
  end

  shape.inverted = true
  orient(shape)
end

-- a closed surface of revolution around y: poles at the ends, `rows` rings between, wrapped columns
const function sphere(
  shape: Shape,
  columns: number,
  rows: number,
  point: (number, number) -> (Vector3, Vector3, number, number?)
)
  const top = add(shape, point(0, 0))
  const rings = {}

  for i = 1, rows - 1 do
    const ring = {}

    for j = 0, columns - 1 do
      ring[j] = add(shape, point(i / rows, j / columns))
    end

    rings[i] = ring
  end

  const bottom = add(shape, point(1, 0))

  for j = 0, columns - 1 do
    const k = (j + 1) % columns

    table.insert(shape.tris, { top, rings[1][k], rings[1][j] })
    table.insert(shape.tris, { bottom, rings[rows - 1][j], rings[rows - 1][k] })

    for i = 1, rows - 2 do
      quad(shape, rings[i][j], rings[i][k], rings[i + 1][k], rings[i + 1][j])
    end
  end
end

const function ellipsoidPoint(v: number, u: number): (Vector3, Vector3, number)
  const theta, phi = math.pi * v, TAU * u
  const n = Vector3.new(math.sin(theta) * math.cos(phi), math.cos(theta), math.sin(theta) * math.sin(phi))

  return n * 0.5, n, 1
end

const function bubble(detail: string): Shape
  const shape = new(false)
  const columns, rows = shapes.grid(detail, "sphere")

  sphere(shape, columns, rows, ellipsoidPoint)

  return shape
end

-- a dome over the base y = -0.5 up to y = 0.5, half a unit wide: an ellipsoid cap whose normals follow its
-- stretched shape; the edge weight fades to 0 at the base rim
const function lens(detail: string): Shape
  const shape = new(true)
  const columns, sphereRows = shapes.grid(detail, "dome")
  const rows = math.max(sphereRows // 2, 6)

  const function point(v: number, u: number)
    const theta, phi = math.pi / 2 * v, TAU * u
    -- exactly 0 on the base ring, where cos(pi / 2) is not
    const s, c = math.sin(theta), if v >= 1 then 0 else math.cos(theta)
    const p = Vector3.new(0.5 * s * math.cos(phi), -0.5 + c, 0.5 * s * math.sin(phi))
    -- the gradient of (x / 0.5)^2 + (y + 0.5)^2 + (z / 0.5)^2
    const n = Vector3.new(p.X / 0.25, p.Y + 0.5, p.Z / 0.25)

    return p, n, smoothstep(0, 0.25, c), v
  end

  const top = add(shape, point(0, 0))
  const rings = {}

  for i = 1, rows do
    const ring = {}

    for j = 0, columns - 1 do
      ring[j] = add(shape, point(i / rows, j / columns))
    end

    rings[i] = ring
  end

  for j = 0, columns - 1 do
    const k = (j + 1) % columns

    table.insert(shape.tris, { top, rings[1][k], rings[1][j] })

    for i = 1, rows - 1 do
      quad(shape, rings[i][j], rings[i][k], rings[i + 1][k], rings[i + 1][j])
    end
  end

  orient(shape)

  return shape
end

-- a torus lying in xz, filling x and z to +-0.5: tube radius a = thickness / 4, so a thickness of 1 closes the hole
const function ring(detail: string, thickness: number): Shape
  const shape = new(true)
  const columns, rows = shapes.grid(detail, "torus")
  const a = 0.25 * math.clamp(thickness, 0.02, 1)
  const major = 0.5 - a
  const ids = {}

  shape.axisRadius = major

  for i = 0, rows - 1 do
    const alpha = TAU * i / rows

    ids[i] = {}

    for j = 0, columns - 1 do
      const phi = TAU * j / columns
      const radial = Vector3.new(math.cos(phi), 0, math.sin(phi))
      const n = radial * math.cos(alpha) + Vector3.yAxis * math.sin(alpha)

      -- across the band, from the inner edge to the outer one
      ids[i][j] = add(shape, radial * major + n * a, n, 1, (1 + math.cos(alpha)) / 2)
    end
  end

  for i = 0, rows - 1 do
    const i2 = (i + 1) % rows

    for j = 0, columns - 1 do
      const j2 = (j + 1) % columns

      quad(shape, ids[i][j], ids[i][j2], ids[i2][j2], ids[i2][j])
    end
  end

  return shape
end

-- a flat disc in xz facing +y, seen from both sides; it fades out toward its rim
const function sheet(detail: string): Shape
  const shape = new(true)
  const rings, segments = shapes.grid(detail, "disc")
  const center = add(shape, Vector3.zero, Vector3.yAxis, 1, 0)
  const ids = {}

  shape.twoSided = true

  for i = 1, rings do
    const rho = i / rings

    ids[i] = {}

    for j = 0, segments - 1 do
      const phi = TAU * j / segments

      ids[i][j] = add(
        shape,
        Vector3.new(math.cos(phi), 0, math.sin(phi)) * (0.5 * rho),
        Vector3.yAxis,
        1 - smoothstep(0.55, 1, rho),
        rho
      )
    end
  end

  for j = 0, segments - 1 do
    const k = (j + 1) % segments

    table.insert(shape.tris, { center, ids[1][k], ids[1][j] })

    for i = 1, rings - 1 do
      quad(shape, ids[i][j], ids[i][k], ids[i + 1][k], ids[i + 1][j])
    end
  end

  orient(shape)

  return shape
end

function shapes.build(kind: string, opts: { detail: string, invert: boolean, ringThickness: number? }): Shape
  if kind == "Sheet" then
    return sheet(opts.detail)
  end

  local shape = nil

  if kind == "Lens" then
    shape = lens(opts.detail)

    if opts.invert then
      -- a bowl: the dome mirrored through its middle, so the hollow side faces +y
      for i, p in shape.positions do
        const n = shape.normals[i]

        shape.positions[i] = Vector3.new(p.X, -p.Y, p.Z)
        shape.normals[i] = Vector3.new(n.X, -n.Y, n.Z)
      end
    end
  elseif kind == "Ring" then
    shape = ring(opts.detail, opts.ringThickness or 0.3)
  else
    shape = bubble(opts.detail)
  end

  orient(shape)

  if opts.invert then
    invert(shape)
  end

  return shape
end

-- a flat face from `origin` along `du` and `dv`, cut into steps x steps cells, all with the normal `n`
const function face(shape: Shape, steps: number, origin: Vector3, du: Vector3, dv: Vector3, n: Vector3)
  const ids = {}

  for i = 0, steps do
    ids[i] = {}

    for j = 0, steps do
      ids[i][j] = add(shape, origin + du * (j / steps) + dv * (i / steps), n, 1)
    end
  end

  for i = 0, steps - 1 do
    for j = 0, steps - 1 do
      quad(shape, ids[i][j], ids[i][j + 1], ids[i + 1][j + 1], ids[i + 1][j])
    end
  end
end

-- a flat triangle a, b, c cut into rows, all with the normal `n`
const function triangle(shape: Shape, steps: number, a: Vector3, b: Vector3, c: Vector3, n: Vector3)
  const ids = {}

  for i = 0, steps do
    ids[i] = {}

    for j = 0, steps - i do
      ids[i][j] = add(shape, a + (b - a) * (j / steps) + (c - a) * (i / steps), n, 1)
    end
  end

  for i = 0, steps - 1 do
    for j = 0, steps - i - 1 do
      table.insert(shape.tris, { ids[i][j], ids[i][j + 1], ids[i + 1][j] })

      if j < steps - i - 1 then
        table.insert(shape.tris, { ids[i][j + 1], ids[i + 1][j + 1], ids[i + 1][j] })
      end
    end
  end
end

-- flat faces keep vertices of their own so each has its own normal; `weld` maps every vertex to the first one at
-- its position, which tells where faces meet
function shapes.weld(shape: Shape): Shape
  const first = {}
  const remap = {}

  for i, p in shape.positions do
    const key = `{math.round(p.X * 1e4)},{math.round(p.Y * 1e4)},{math.round(p.Z * 1e4)}`
    const f = first[key]

    if f then
      remap[i] = f
    else
      first[key] = i
      remap[i] = i
    end
  end

  shape.weld = remap

  return shape
end

const function block(steps: number): Shape
  const shape = new(false)
  const h = 0.5

  face(shape, steps, Vector3.new(-h, -h, h), Vector3.new(1, 0, 0), Vector3.new(0, 1, 0), Vector3.zAxis)
  face(shape, steps, Vector3.new(h, -h, -h), Vector3.new(-1, 0, 0), Vector3.new(0, 1, 0), -Vector3.zAxis)
  face(shape, steps, Vector3.new(h, -h, h), Vector3.new(0, 0, -1), Vector3.new(0, 1, 0), Vector3.xAxis)
  face(shape, steps, Vector3.new(-h, -h, -h), Vector3.new(0, 0, 1), Vector3.new(0, 1, 0), -Vector3.xAxis)
  face(shape, steps, Vector3.new(-h, h, -h), Vector3.new(1, 0, 0), Vector3.new(0, 0, 1), Vector3.yAxis)
  face(shape, steps, Vector3.new(-h, -h, h), Vector3.new(1, 0, 0), Vector3.new(0, 0, -1), -Vector3.yAxis)

  return shape
end

-- a wedge rising toward +z: bottom, back (z = 0.5), slope, two triangular sides (raycast, 2026-10-07)
const function wedge(steps: number): Shape
  const shape = new(false)
  const h = 0.5

  face(shape, steps, Vector3.new(-h, -h, -h), Vector3.new(1, 0, 0), Vector3.new(0, 0, 1), -Vector3.yAxis)
  face(shape, steps, Vector3.new(-h, -h, h), Vector3.new(1, 0, 0), Vector3.new(0, 1, 0), Vector3.zAxis)
  face(shape, steps, Vector3.new(-h, -h, -h), Vector3.new(1, 0, 0), Vector3.new(0, 1, 1), Vector3.new(0, 1, -1).Unit)
  triangle(shape, steps, Vector3.new(h, -h, -h), Vector3.new(h, -h, h), Vector3.new(h, h, h), Vector3.xAxis)
  triangle(shape, steps, Vector3.new(-h, -h, -h), Vector3.new(-h, -h, h), Vector3.new(-h, h, h), -Vector3.xAxis)

  return shape
end

-- a corner wedge: apex over the corner x = 0.5, z = -0.5, top = min(x, -z) (raycast, 2026-10-07)
const function cornerWedge(steps: number): Shape
  const shape = new(false)
  const h = 0.5
  const apex = Vector3.new(h, h, -h)

  face(shape, steps, Vector3.new(-h, -h, -h), Vector3.new(1, 0, 0), Vector3.new(0, 0, 1), -Vector3.yAxis)
  -- the two upright faces through the vertical edge
  triangle(shape, steps, Vector3.new(h, -h, -h), Vector3.new(h, -h, h), apex, Vector3.xAxis)
  triangle(shape, steps, Vector3.new(h, -h, -h), Vector3.new(-h, -h, -h), apex, -Vector3.zAxis)
  -- the two slopes: y = x (over x < -z) and y = -z (over -z < x)
  triangle(shape, steps, Vector3.new(-h, -h, -h), Vector3.new(-h, -h, h), apex, Vector3.new(-1, 1, 0).Unit)
  triangle(shape, steps, Vector3.new(-h, -h, h), Vector3.new(h, -h, h), apex, Vector3.new(0, 1, 1).Unit)

  return shape
end

-- a cylinder along x, as the engine's: a smooth side and two flat caps
const function cylinder(detail: string): Shape
  const shape = new(false)
  const segments = shapes.grid(detail, "sphere")
  const steps = FACE_STEPS[detail] or FACE_STEPS.Medium
  const side = {}

  for i = 0, steps do
    const x = -0.5 + i / steps

    side[i] = {}

    for j = 0, segments - 1 do
      const phi = TAU * j / segments
      const n = Vector3.new(0, math.cos(phi), math.sin(phi))

      side[i][j] = add(shape, Vector3.new(x, 0, 0) + n * 0.5, n, 1)
    end
  end

  for i = 0, steps - 1 do
    for j = 0, segments - 1 do
      const k = (j + 1) % segments

      quad(shape, side[i][j], side[i][k], side[i + 1][k], side[i + 1][j])
    end
  end

  for _, x in { -0.5, 0.5 } do
    const n = Vector3.new(math.sign(x), 0, 0)
    const center = add(shape, Vector3.new(x, 0, 0), n, 1)
    const rim = {}

    for j = 0, segments - 1 do
      const phi = TAU * j / segments

      rim[j] = add(shape, Vector3.new(x, 0.5 * math.cos(phi), 0.5 * math.sin(phi)), n, 1)
    end

    for j = 0, segments - 1 do
      table.insert(shape.tris, { center, rim[j], rim[(j + 1) % segments] })
    end
  end

  return shape
end

function shapes.primitive(partType: Enum.PartType, inverted: boolean, detail: string): Shape
  const steps = FACE_STEPS[detail] or FACE_STEPS.Medium
  local shape = nil

  if partType == Enum.PartType.Ball then
    shape = bubble(detail)
  elseif partType == Enum.PartType.Cylinder then
    shape = cylinder(detail)
  elseif partType == Enum.PartType.Wedge then
    shape = wedge(steps)
  elseif partType == Enum.PartType.CornerWedge then
    shape = cornerWedge(steps)
  else
    shape = block(steps)
  end

  orient(shape)

  if inverted then
    invert(shape)
  end

  return shapes.weld(shape)
end

-- the stand-in for a part whose geometry can't be read: a coarse sphere filling the part's box, cheap enough for
-- many small parts of a model (62 vertices)
function shapes.ellipsoid(inverted: boolean): Shape
  const shape = new(false)

  sphere(shape, 12, 6, ellipsoidPoint)
  orient(shape)

  if inverted then
    invert(shape)
  end

  return shape
end

return shapes
