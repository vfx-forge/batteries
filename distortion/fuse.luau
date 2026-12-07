--!native
const shapes = require(script.Parent.shapes)

const fuse = {}

-- the most cells along the longest axis per Detail; finer cells follow fingers and accessories more closely
const CELLS = { Low = 28, Medium = 40, High = 56 }
-- a hard ceiling on the grid, whatever the target's size
const MAX_CELLS = 160000
-- vertices per cell of the parts' summed area, aimed at 85% of the budget: an R15 rig's shell came out at 1.4 at
-- Inflate 0.2 (measured 2026-11-30), overlaps hiding some area and Inflate adding to it. a miss builds it twice
const AREA_SHARE = 1.7
-- tries at a coarser grid when the shell still comes out over the budget
const RETRIES = 3
-- grid points the splat sets between pauses: an R15 rig's shell took 1.75 million in 9.7 ms (measured 2026-11-30)
const SPLAT_CHUNK = 900000

export type Part = { cframe: CFrame, size: Vector3, shape: shapes.Shape }

-- hands the frame back between the stages of a build: a ghost took 18 ms of one frame (measured 2026-11-30), and its
-- pose is read before the first stage, so a ghost shown a few frames later still shows the pose it was made in. split
-- into the splat's chunks, the rest of the shell and the mesh, no frame took more than about 5 ms of it
const function pause(opts: { pause: (() -> ())? })
  if opts.pause then
    opts.pause()
  end
end

-- the shell at one cell size, or nil and how many vertices it would have taken
const function net(
  corners: { Vector3 },
  lo: Vector3,
  span: Vector3,
  startCell: number,
  frame: CFrame,
  opts: { inflate: number, budget: number, pause: (() -> ())? }
): (shapes.Shape?, CFrame?, Vector3?, number)
  local cell = startCell
  const iso = math.max(opts.inflate, cell * 0.6)
  local pad = iso + cell * 2
  local nx, ny, nz = 0, 0, 0

  -- the shell is a surface of the field at `iso`, so the grid reaches past it by two cells on every side
  while true do
    nx = math.ceil((span.X + pad * 2) / cell) + 1
    ny = math.ceil((span.Y + pad * 2) / cell) + 1
    nz = math.ceil((span.Z + pad * 2) / cell) + 1

    if nx * ny * nz <= MAX_CELLS then
      break
    end

    cell *= 1.15
    pad = iso + cell * 2
  end

  const origin = lo - Vector3.one * pad
  -- the field is read only where it crosses `iso`, so it is kept no further out than a cell past it
  const reach = iso + cell
  const field = table.create(nx * ny * nz, reach)
  const nxy = nx * ny
  local visits = 0

  -- the distance from every grid point near a surface to the nearest point sampled on it
  const function splat(p: Vector3)
    const g = (p - origin) / cell
    const r = reach / cell
    const x0, x1 = math.max(math.ceil(g.X - r), 0), math.min(math.floor(g.X + r), nx - 1)
    const y0, y1 = math.max(math.ceil(g.Y - r), 0), math.min(math.floor(g.Y + r), ny - 1)
    const z0, z1 = math.max(math.ceil(g.Z - r), 0), math.min(math.floor(g.Z + r), nz - 1)

    for z = z0, z1 do
      const dz = (z - g.Z) * cell

      for y = y0, y1 do
        const dy = (y - g.Y) * cell
        const row = 1 + y * nx + z * nxy

        visits += x1 - x0 + 1

        for x = x0, x1 do
          const dx = (x - g.X) * cell
          const d = math.sqrt(dx * dx + dy * dy + dz * dz)
          const i = row + x

          if d < field[i] then
            field[i] = d
          end
        end
      end
    end
  end

  -- seen from `iso` away, samples this far apart put a dimple of under a fifth of a cell in the shell: the shell sits
  -- off the surface, so it need not be sampled finer than its distance
  const spacing = math.max(cell * 0.7, iso * 0.75)

  for t = 1, #corners, 3 do
    const a, b, c = corners[t], corners[t + 1], corners[t + 2]
    const steps = math.max(math.ceil(math.max((b - a).Magnitude, (c - a).Magnitude, (c - b).Magnitude) / spacing), 1)
    const ab, ac = (b - a) / steps, (c - a) / steps

    for i = 0, steps do
      for j = 0, steps - i do
        splat(a + ab * i + ac * j)
      end
    end

    if visits >= SPLAT_CHUNK then
      visits = 0
      pause(opts)
    end
  end

  pause(opts)

  -- the outside: every point the border reaches without crossing the shell. what it never reaches is inside the
  -- body, so the shell has no inner surface around a hollow torso or between the legs' meshes
  const outside = table.create(nx * ny * nz, false)
  const queue = {}

  const function visit(x: number, y: number, z: number)
    const i = 1 + x + y * nx + z * nxy

    if not outside[i] and field[i] > iso then
      outside[i] = true
      table.insert(queue, i)
    end
  end

  for z = 0, nz - 1 do
    for y = 0, ny - 1 do
      visit(0, y, z)
      visit(nx - 1, y, z)
    end
  end

  for z = 0, nz - 1 do
    for x = 0, nx - 1 do
      visit(x, 0, z)
      visit(x, ny - 1, z)
    end
  end

  for y = 0, ny - 1 do
    for x = 0, nx - 1 do
      visit(x, y, 0)
      visit(x, y, nz - 1)
    end
  end

  local head = 1

  while head <= #queue do
    const i = queue[head] - 1
    const x, y, z = i % nx, (i // nx) % ny, i // nxy

    head += 1

    if x > 0 then
      visit(x - 1, y, z)
    end

    if x < nx - 1 then
      visit(x + 1, y, z)
    end

    if y > 0 then
      visit(x, y - 1, z)
    end

    if y < ny - 1 then
      visit(x, y + 1, z)
    end

    if z > 0 then
      visit(x, y, z - 1)
    end

    if z < nz - 1 then
      visit(x, y, z + 1)
    end
  end

  -- signed: above 0 outside the shell, below it inside
  for i, d in field do
    field[i] = if outside[i] then d - iso else math.min(d - iso, -cell * 0.5)
  end

  -- surface nets: one vertex per cube the surface passes through, at the mean of where it crosses the cube's edges
  const vertexOf: { [number]: number } = {}
  const positions: { Vector3 } = {}

  for z = 0, nz - 2 do
    for y = 0, ny - 2 do
      for x = 0, nx - 2 do
        const base = 1 + x + y * nx + z * nxy
        local sum, count = Vector3.zero, 0
        local inside, outsideCount = 0, 0

        for k = 0, 7 do
          const dx, dy, dz = k % 2, (k // 2) % 2, k // 4

          if field[base + dx + dy * nx + dz * nxy] < 0 then
            inside += 1
          else
            outsideCount += 1
          end
        end

        if inside == 0 or outsideCount == 0 then
          continue
        end

        -- the twelve edges of the cube, each from a corner toward +x, +y or +z
        for k = 0, 7 do
          const dx, dy, dz = k % 2, (k // 2) % 2, k // 4
          const fa = field[base + dx + dy * nx + dz * nxy]

          for axis = 1, 3 do
            const ex, ey, ez = if axis == 1 then 1 else 0, if axis == 2 then 1 else 0, if axis == 3 then 1 else 0

            if dx + ex > 1 or dy + ey > 1 or dz + ez > 1 then
              continue
            end

            const fb = field[base + (dx + ex) + (dy + ey) * nx + (dz + ez) * nxy]

            if (fa < 0) == (fb < 0) then
              continue
            end

            const t = fa / (fa - fb)

            sum += Vector3.new(x + dx + ex * t, y + dy + ey * t, z + dz + ez * t)
            count += 1
          end
        end

        table.insert(positions, origin + (sum / count) * cell)
        vertexOf[base] = #positions
      end
    end
  end

  if #positions == 0 or #positions > opts.budget then
    return nil, nil, nil, #positions
  end

  -- a quad around every grid edge the surface crosses, from the four cubes that share it, wound outward
  const tris: { { number } } = {}

  const function quad(a: number?, b: number?, c: number?, d: number?, flip: boolean)
    if not (a and b and c and d) then
      return
    end

    if flip then
      table.insert(tris, { a, c, b })
      table.insert(tris, { a, d, c })
    else
      table.insert(tris, { a, b, c })
      table.insert(tris, { a, c, d })
    end
  end

  for z = 1, nz - 2 do
    for y = 1, ny - 2 do
      for x = 1, nx - 2 do
        const i = 1 + x + y * nx + z * nxy
        const inside = field[i] < 0

        -- toward +x: the cubes at (x, y - 1 or y, z - 1 or z)
        if (field[i + 1] < 0) ~= inside then
          quad(vertexOf[i - nx - nxy], vertexOf[i - nxy], vertexOf[i], vertexOf[i - nx], not inside)
        end

        if (field[i + nx] < 0) ~= inside then
          quad(vertexOf[i - 1 - nxy], vertexOf[i - 1], vertexOf[i], vertexOf[i - nxy], not inside)
        end

        if (field[i + nxy] < 0) ~= inside then
          quad(vertexOf[i - 1 - nx], vertexOf[i - nx], vertexOf[i], vertexOf[i - 1], not inside)
        end
      end
    end
  end

  -- area weighted normals, the quads already wound outward
  const normals = table.create(#positions, Vector3.zero)

  for _, t in tris do
    const a, b, c = positions[t[1]], positions[t[2]], positions[t[3]]
    const face = (b - a):Cross(c - a)

    for k = 1, 3 do
      normals[t[k]] += face
    end
  end

  -- fitted into the unit cube around its own middle, as every shape is
  local vlo, vhi = Vector3.one * math.huge, -Vector3.one * math.huge

  for _, p in positions do
    vlo, vhi = vlo:Min(p), vhi:Max(p)
  end

  const middle, extent = (vlo + vhi) / 2, (vhi - vlo):Max(Vector3.one * 1e-6)
  const shape: shapes.Shape = { positions = {}, normals = {}, edge = {}, tris = tris, twoSided = false }

  for i, p in positions do
    const n = normals[i] * extent

    shape.positions[i] = (p - middle) / extent
    shape.normals[i] = if n.Magnitude > 1e-9 then n.Unit else Vector3.yAxis
    shape.edge[i] = 1
  end

  return shape, frame * CFrame.new(middle), extent, #positions
end

-- one closed shell around every part at once, `inflate` studs off their surfaces, with where it sits and its size in
-- studs; nil when there is nothing to wrap or the shell is over the budget. separate shells crossed at every joint,
-- and glass shows only the nearest surface, so a copied body read as pieces cutting into each other; one surface
-- bends the background as one body
function fuse.shell(
  parts: { Part },
  frame: CFrame,
  opts: { inflate: number, detail: string, budget: number, pause: (() -> ())? }
): (shapes.Shape?, CFrame?, Vector3?)
  -- every triangle in the frame's space
  const corners: { Vector3 } = {}
  local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge

  for _, part in parts do
    const positions = part.shape.positions
    const toFrame = frame:ToObjectSpace(part.cframe)

    for _, t in part.shape.tris do
      for k = 1, 3 do
        const p = toFrame * (positions[t[k]] * part.size)

        table.insert(corners, p)
        lo, hi = lo:Min(p), hi:Max(p)
      end
    end
  end

  if #corners == 0 then
    return nil, nil, nil
  end

  const span = hi - lo
  local area = 0

  for t = 1, #corners, 3 do
    area += (corners[t + 1] - corners[t]):Cross(corners[t + 2] - corners[t]).Magnitude / 2
  end

  -- a surface net puts about one vertex per cell of area, so the cell is no finer than the budget pays for
  local cell = math.max(
    math.max(span.X, span.Y, span.Z) / (CELLS[opts.detail] or CELLS.Medium),
    math.sqrt(area * AREA_SHARE / opts.budget)
  )

  for _ = 1, RETRIES do
    const shape, cframe, size, count = net(corners, lo, span, cell, frame, opts)

    if shape then
      return shape, cframe, size
    end

    if count == 0 then
      break
    end

    cell *= math.sqrt(count / opts.budget) * 1.05
  end

  return nil, nil, nil
end

return fuse
