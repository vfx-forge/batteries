const GeometryService = game:GetService("GeometryService")

const look = require(script.Parent.look)
const cache = require(script.Parent.cache)
const floors = require(script.Parent.floors)
const layout = require(script.Parent.layout)
const surface = require(script.Parent.surface)

const chunks = {}

-- a cutter reaches this far over the floor's top: one flush with it makes the cut give the floor back whole
-- (measured 2026-12-02)
const ABOVE = 1
-- the scatter at Roughness 1: how far a chunk's middle moves (studs) and how far it tilts and rolls; and the turn
-- every chunk takes whatever the roughness
const RISE = 0.85
const TURN = math.rad(14)
const STEADY = math.rad(2)
-- the share of the way in from the edge over which the scatter grows to its whole
const SCATTER_IN = 0.25
-- the jump as the wave lands: how long it lasts (seconds), and how high at the edge and how much more at the middle
const JOLT_TIME = 0.2
-- how high a sinking chunk's far corner may tip over the floor: a share of Depth, and a share of the chunk's own
-- reach so Roughness still tips chunks at a Depth of 0
const TIP = 0.35
const TIP_FREE = 0.15
-- the In the spring, the jolt and each chunk's lag were tuned at: a shorter In plays them faster, and 0 lands every
-- chunk in place at once (seconds)
const PACE_IN = 0.3
-- how late a chunk may land after the wave reaches it, at PACE_IN (seconds)
const LAG_IN = 0.05
const JOLT_EDGE = 0.3
const JOLT_MIDDLE = 0.9
-- seams open 1.5 times as wide within this share of the way out from the middle
const INNER = 0.45
-- a seam never shrinks a chunk below this share of its size
const MIN_SCALE = 0.6
-- the healing: a chunk sets off home this share of Out after the outermost, and takes this share to get there
const LEAVE = 0.6
const RETURN = 0.4
-- the seam closes over this last share of a chunk's return
const CLOSE = 0.35
-- how much more a chunk's motion is let take than it needs, so the thickness is never cut too close (studs)
const SPARE = 0.1
-- how long the landing's spring rings, at PACE_IN: past it, it is within 1e-4 of still and counts as landed, so a
-- chunk that has stopped is not moved again every frame (seconds)
const RING = 1.4
-- how far past the moving cells the piece of a block floor broken for them reaches (studs)
const CROP = 2

export type Chunk = {
  -- the part shown: the piece, or a clip of it while a newer crack lies over it
  part: BasePart,
  piece: BasePart,
  clip: BasePart?,
  clippedBy: { [floors.Hole]: true },
  ticket: number,
  hidden: boolean,
  floor: number,
  -- the cell it is a piece of, and what the floors know of it
  cell: number,
  entry: floors.Piece,
  rest: CFrame,
  -- its cell on the floor's top, as `surface.clip` leaves it (world space)
  outline: { Vector3 },
  -- the top middle of its whole cell, which it turns about, and the way out from the hit there
  hinge: Vector3,
  out: Vector3,
  arrive: number,
  -- when it starts back, as a share of Out, and a little lag of its own (seconds)
  leave: number,
  lag: number,
  -- the surface at its middle, as `layout.parts` splits it
  b: number,
  bx: number,
  bz: number,
  l: number,
  lx: number,
  lz: number,
  -- the scatter's draws at Roughness 1, and its steady turn
  rise: number,
  tilt: number,
  roll: number,
  steadyTilt: number,
  steadyRoll: number,
  jolt: number,
  reach: number,
  full: Vector3,
  -- its bounds' middle in its own space, which a seam shrinks it about
  middle: Vector3,
  inner: boolean,
  held: number?,
  scale: Vector3?,
  -- where the part shown was last put, nil when it has yet to be
  at: CFrame?,
  -- the layer over the floor it is a piece of (see `Built.layer`), nil for a piece of the floor itself
  layer: BasePart?,
}

export type Built = {
  chunks: { Chunk },
  -- for each floor, in the order the floors were found: its cutter and the key its hole is kept under (see
  -- `floors.Hole`), its chunks' thickness and its pieces
  cutters: { (wait: () -> ()) -> BasePart? },
  keys: { string },
  thick: { number },
  -- and its own thickness, which no chunk may drop out under
  deep: { number },
  pieces: { { floors.Piece } },
  found: floors.Found,
  plane: CFrame,
  container: Instance,
  -- how far from the hit the chunks reach (studs)
  reach: number,
  -- whether the crack sinks (Crater and Fissure) rather than rises
  sinks: boolean,
  -- the moving cells as triangles on the plane's top (world space, three corners to each), as the cutters cut them
  flats: { Vector3 },
  key: { depth: number, rough: number }?,
  cleared: boolean,
  -- how fast the chunks land, as a share of the pace at PACE_IN; 0 lands them at once
  pace: number,
  -- a thin layer lying over the crack's floors, a painted patch or a path, broken into the crack's cells as a floor
  -- is: each piece rides the chunk of its cell, so the chunks keep what lay on them. answers the pieces as chunks
  -- yet to show (see `chunks.show`), nil when the engine would not cut the layer. yields, unless the cut is kept
  layer: (part: BasePart, wait: () -> ()) -> { Chunk }?,
}

export type Options = {
  shape: layout.Shape,
  depth: number,
  rough: number,
  dark: number,
  fadeIn: number,
  fadeOut: number,
  -- whether the chunks are cut to collide: in their own shapes, as the hulls the cells are
  solid: boolean,
  next: (lo: number, hi: number) -> number,
  container: Instance,
  -- runs work on a thread of its own, and yields the thread that calls it a frame
  run: (work: () -> ()) -> (),
  wait: () -> (),
}

-- what a cell's chunks share on every floor it crosses
type Plan = {
  mx: number,
  mz: number,
  reach: number,
  d: number,
  -- where its seed lies across the crack (see `layout.measure`), and which way out is at its middle
  q: number,
  ox: number,
  oz: number,
  arrive: number,
  leave: number,
  lag: number,
  parts: { number },
  rise: number,
  tilt: number,
  roll: number,
  steadyTilt: number,
  steadyRoll: number,
  jolt: number,
}

const function smoothstep(x: number): number
  const t = math.clamp(x, 0, 1)

  return t * t * (3 - 2 * t)
end

const function shell(part: BasePart)
  part.Name = "GroundCrack"
  part.Anchored = true
  part.CanCollide = false
  part.CanQuery = false
  part.CanTouch = false
  part.Archivable = false
  part.Locked = true
end

-- how far a chunk could need to move at `depth` and `rough`, with its spring's overshoot and jolt (studs)
const function need(plan: Plan, depth: number, rough: number): number
  const p = plan.parts
  const h = depth * p[1] + rough * (p[4] + plan.rise)
  const gx, gz = depth * p[2] + rough * p[5], depth * p[3] + rough * p[6]
  const angle = math.atan(math.sqrt(gx * gx + gz * gz))
    + math.abs(plan.steadyTilt)
    + rough * math.abs(plan.tilt)
    + math.abs(plan.steadyRoll)
    + rough * math.abs(plan.roll)
  const lean = plan.reach * math.sin(math.min(angle * layout.OVERSHOOT, math.pi / 2))

  return layout.OVERSHOOT * (math.abs(h) + lean) + plan.jolt + SPARE
end

const function cleanup(built: Built)
  for _, list in built.pieces do
    for _, piece in list do
      piece.part:Destroy()
    end
  end
end

-- the triangle a, b, c on the plane's top as its two wedges, standing `tall` down through the floor from `y` over
-- its top, added to `out`; `rim` as `layout.wedges` takes it
const function wedges(
  plane: CFrame,
  flat: { number },
  rim: { boolean },
  y: number,
  tall: number,
  floor: BasePart,
  color: Color3,
  out: { BasePart }
)
  for _, w in layout.wedges(flat[1], flat[2], flat[3], flat[4], flat[5], flat[6], rim) do
    const corner = plane * Vector3.new(w[1], y, w[2])
    const apex = plane * Vector3.new(w[3], y, w[4])
    const tip = plane * Vector3.new(w[5], y, w[6])
    -- a wedge's right angle is at its bottom back edge: up its Y to the apex, and down its Z to the tip
    const up = (apex - corner).Unit
    const back = (corner - tip).Unit
    const wedge = Instance.new("WedgePart")

    wedge.Anchored = true
    wedge.Size = Vector3.new(tall, (apex - corner).Magnitude, (corner - tip).Magnitude)
    wedge.CFrame = CFrame.fromMatrix((apex + tip) / 2, up:Cross(back), up, back)
    wedge.Material = floor.Material
    wedge.Color = color
    table.insert(out, wedge)
  end
end

-- the crack's chunks of every floor it lies on, and the cutters that take them out of the floors: the cells that
-- move, cut from a slab under each floor's top as thick as their motion needs and the floor allows. yields. nil, why
-- and the floor when the engine refuses a floor's cut
function chunks.build(
  found: floors.Found,
  cells: { layout.Cell },
  moving: { boolean },
  opts: Options
): (Built?, string?, BasePart?)
  const plane = found.plane
  const shape = opts.shape
  const next = opts.next
  const pace = math.clamp(opts.fadeIn / PACE_IN, 0, 1)
  const plans: { [number]: Plan } = {}
  local most = 0

  for i, cell in cells do
    if not moving[i] then
      continue
    end

    const mx, mz = layout.middle(cell)
    local reach = 0

    for j, x in cell.xs do
      reach = math.max(reach, math.sqrt((x - mx) ^ 2 + (cell.zs[j] - mz) ^ 2))
    end

    const d = math.sqrt(cell.sx * cell.sx + cell.sz * cell.sz)
    -- the wave reaches a cell by its seed, as the cut splits it; the scatter and the way out are read at its middle
    const along, q = layout.measure(shape, cell.sx, cell.sz)
    const _, middle, ox, oz = layout.measure(shape, mx, mz)
    const k = 1 - math.min(middle, 1)
    const scatter = math.min(k / SCATTER_IN, 1)
    const plan: Plan = {
      mx = mx,
      mz = mz,
      reach = reach,
      d = d,
      q = q,
      ox = ox,
      oz = oz,
      arrive = along * opts.fadeIn + next(0, LAG_IN) * pace,
      leave = (1 - q) * LEAVE,
      lag = next(0, 0.08),
      parts = { layout.parts(shape, mx, mz) },
      rise = next(-1, 1) * RISE * scatter,
      tilt = next(-1, 1) * TURN * scatter,
      roll = next(-1, 1) * TURN * scatter,
      steadyTilt = next(-1, 1) * STEADY,
      steadyRoll = next(-1, 1) * STEADY,
      jolt = (JOLT_EDGE + JOLT_MIDDLE * k) * next(0.6, 1.4),
    }

    plans[i] = plan
    most = math.max(most, need(plan, opts.depth, opts.rough))
  end

  const built: Built = {
    chunks = {},
    cutters = {},
    keys = {},
    thick = {},
    deep = {},
    pieces = {},
    found = found,
    plane = plane,
    container = opts.container,
    reach = 0,
    sinks = shape.crater,
    flats = {},
    key = nil,
    cleared = false,
    pace = pace,
    layer = nil :: any,
  }

  for _, plan in plans do
    built.reach = math.max(built.reach, plan.d + plan.reach)
  end

  -- the moving cells, whose seeds split what the cutters take out of each floor into its chunks
  const kept: { number } = {}

  for i in cells do
    if moving[i] then
      table.insert(kept, i)
    end
  end

  const black = Color3.new(0, 0, 0)
  const joined: { [string]: BasePart } = {}
  const flats, rims = layout.flats(cells, moving)

  for _, flat in flats do
    for k = 1, 6, 2 do
      table.insert(built.flats, plane * Vector3.new(flat[k], 0, flat[k + 1]))
    end
  end

  local tallest = 0

  for f in found.parts do
    const side = found.sides[f]
    const floorThick = 2 * math.abs(side.axis:Dot(side.half))
    local thick = layout.thickness(floorThick, most, shape.crater)

    -- too thin to move at all: a slab half as thick still opens the seams
    if thick < 0.1 then
      thick = floorThick / 2
    end

    built.thick[f] = thick
    built.deep[f] = floorThick
    built.pieces[f] = {}
    tallest = math.max(tallest, thick)
  end

  -- what every cut of this crack is made from, for the keys its cuts are kept under: the plane, the cells that
  -- move as the cutters stand on them, how tall the cutters are joined and how dark
  const crack = { plane:GetComponents() }

  table.insert(crack, tallest)
  table.insert(crack, opts.dark)

  for i, flat in flats do
    table.move(flat, 1, 6, #crack + 1, crack)

    for k = 1, 3 do
      table.insert(crack, if rims[i][k] then 1 else 0)
    end
  end

  local column: BasePart? = nil
  -- the thread the engine is joining the column for: one cancelled as its crack was cleared is dead, and the next
  -- to ask joins the column itself rather than wait on it forever
  local joining: thread? = nil
  local refused = false

  -- the moving cells as one part: a block of them from over the top down the thickest slab, so no wall of floor
  -- stands between them. plain wedges, never mesh pieces: a cut by a mesh comes back a mesh, which the engine's
  -- occlusion culling hides behind far smaller parts in front of it, where a union of parts draws (measured
  -- 2026-12-03; see the floors' own pieces below for what was measured 2026-12-10). the engine takes 25 to 70 ms to join them (measured 2026-12-10), so they are joined once, and only
  -- when a cut it has yet to make needs them. yields, by `wait` while another thread has the engine joining them;
  -- nil when the engine would not join them
  const function stand(floor: BasePart, wait: () -> ()): BasePart?
    while joining and coroutine.status(joining) ~= "dead" do
      wait()
    end

    if column or refused then
      return column
    end

    joining = coroutine.running()

    const list = {}

    for i, flat in flats do
      wedges(plane, flat, rims[i], (ABOVE - tallest) / 2, tallest + ABOVE, floor, floor.Color, list)
    end

    const united, whole = pcall(function()
      return GeometryService:UnionAsync(list[1], table.move(list, 2, #list, 1, {}), {
        CollisionFidelity = Enum.CollisionFidelity.Box,
        SplitApart = false,
      })
    end)

    for _, wedge in list do
      wedge:Destroy()
    end

    if united and whole[1] then
      for i = 2, #whole do
        whole[i]:Destroy()
      end

      column = whole[1]
    else
      refused = true
    end

    joining = nil

    return column
  end

  -- the floors still being cut, and why the first of them that could not be was not
  local pending = 0
  local failure: string? = nil
  local refusing: BasePart? = nil

  const function quit(why: string, floor: BasePart)
    failure = failure or why
    refusing = refusing or floor
    pending -= 1
  end

  for f, floor in found.parts do
    const side = found.sides[f]
    const thick = built.thick[f]
    const tint = floor.Color:Lerp(black, opts.dark)
    -- floors of one thickness and look share a cutter: a grid of tiles stands one, not one each
    const kind = `{thick}|{side.lift}|{tint:ToHex()}|{floor.Material.Name}`

    -- the floor's cutter: a copy of the column stood at the floor's own top, which a curb or a step lifts off the
    -- plane, down the floor's own slab. its color is the cut's walls and floor, the seams' dark. the one part cuts
    -- the slab out of the floor and the hole into it, and a cut by it costs the engine an eighth of one by the
    -- wedges it is joined from (measured 2026-12-10: 3.6 ms for 30). yields the first time it is asked for
    const function cutter(wait: () -> ()): BasePart?
      const whole = stand(floor, wait)

      if whole == nil then
        return nil
      end

      if joined[kind] == nil then
        const stood = whole:Clone()

        stood.CFrame = whole.CFrame + plane.UpVector * (side.lift - thick + tallest)
        stood.UsePartColor = true
        stood.Color = tint
        stood.Material = floor.Material
        joined[kind] = stood
      end

      return joined[kind]
    end

    const about = table.clone(crack)

    table.move({ side.lift, thick, tint.R, tint.G, tint.B }, 1, 5, #about + 1, about)
    built.cutters[f] = cutter
    built.keys[f] = cache.key(`hole|{floor.Material.Name}`, about)

    -- a block or a cylinder is broken as the plain part it is, never as the slab the cutter takes out of it: the
    -- engine hides a piece broken from a cut part whole as soon as anything covers its middle, a rock or a crate
    -- standing on it, where a piece broken from a plain part draws (measured 2026-12-10). a plain part has no rim to
    -- stop the moving cells at, so the still cells beside them are broken too and their pieces let go
    const whole = floor:IsA("Part") and (floor.Shape == Enum.PartType.Block or floor.Shape == Enum.PartType.Cylinder)
    -- only the cells that lie on this floor split it: a cell's seed splits nothing past its own cell, so the rest
    -- change no chunk here
    const sites, ids = {}, {}
    local live = 0

    for i, cell in cells do
      if not (whole or moving[i]) then
        continue
      end

      if #surface.clip(side.rect, cell.xs, cell.zs) >= 3 then
        const site = plane * Vector3.new(cell.sx, side.lift - thick / 2, cell.sz)

        table.insert(sites, site)
        table.insert(ids, i)
        table.move({ site.X, site.Y, site.Z }, 1, 3, #about + 1, about)

        if moving[i] then
          live += 1
        end
      end
    end

    if live == 0 then
      continue
    end

    -- the top of a plain floor as a plain part: as thick as the chunks, and of a block only as wide as the moving
    -- cells that lie on it
    const function top(): BasePart
      const source = floors.source(floor)
      const half = floor.Size / 2
      const flat = side.axis:Abs()
      local low, high = -half, half

      if (floor :: Part).Shape == Enum.PartType.Block then
        low, high = Vector3.one * math.huge, Vector3.one * -math.huge

        for _, i in ids do
          if not moving[i] then
            continue
          end

          for j, x in cells[i].xs do
            const at = floor.CFrame:PointToObjectSpace(plane * Vector3.new(x, 0, cells[i].zs[j]))

            low, high = low:Min(at), high:Max(at)
          end
        end

        low = (low - Vector3.one * CROP):Max(-half)
        high = (high + Vector3.one * CROP):Min(half)
      end

      const over = side.axis * (built.deep[f] / 2)
      const under = over - side.axis * thick

      low = low - low * flat + over:Min(under)
      high = high - high * flat + over:Max(under)
      source.Size = high - low
      source.CFrame = floor.CFrame * CFrame.new((low + high) / 2)

      return source
    end

    pending += 1

    const name = cache.key(`chunks{if opts.solid then "+hull" else ""}|{cache.sign(floor, about)}`, about)

    -- the floors are cut on threads of their own, so a floor whose cut is kept does not wait on one whose cut is not
    opts.run(function()
      local parts, tags = cache.take(name)

      if parts == nil or tags == nil then
        local slab: BasePart

        if whole then
          slab = top()
        else
          const with = cutter(opts.wait)

          if with == nil then
            return quit(`{floor.Name} could not be cut`, floor)
          end

          -- a union's or a mesh's chunks are what the cutter takes out of the floor and no more nor less, so put
          -- back they fill the hole whole: the cutter stands out past the cells where its wedges met
          const source = floors.source(floor)
          const sliced, slabs = pcall(function()
            return GeometryService:IntersectAsync(source, { with }, {
              CollisionFidelity = Enum.CollisionFidelity.Box,
              SplitApart = false,
            })
          end)

          source:Destroy()

          if not sliced or slabs[1] == nil then
            return quit(`{floor.Name} could not be cut`, floor)
          end

          slab = slabs[1]

          if slab:IsA("PartOperation") then
            slab.UsePartColor = true
            slab.Color = floor.Color
          end
        end

        -- a cell is a hull, so a chunk cut to collide as one collides in its own shape and leaves the seams open
        const broke, pieces = pcall(function()
          if opts.solid then
            return GeometryService:FragmentAsync(slab, sites, { CollisionFidelity = Enum.CollisionFidelity.Hull })
          end

          return GeometryService:FragmentAsync(slab, sites)
        end)

        slab:Destroy()

        if not broke then
          return quit(`{floor.Name} could not be broken: {pieces}`, floor)
        end

        const made, marks = {}, {}

        for _, entry in pieces do
          -- a still cell's piece is no chunk
          if plans[ids[entry.Index]] then
            table.insert(made, entry.Instance)
            table.insert(marks, entry.Index)
          else
            entry.Instance:Destroy()
          end
        end

        cache.keep(name, made, marks)
        parts, tags = made, marks
      end

      for at, piece in parts :: { BasePart } do
        const index = ids[(tags :: { number })[at]]
        const plan = plans[index]

        if plan == nil then
          piece:Destroy()

          continue
        end

        shell(piece)
        look.dress(piece, floor)

        -- a mesh floor's pieces carry its color in their vertices, which Color would tint again; a part's carry none
        if floor:IsA("MeshPart") then
          piece.Color = Color3.new(1, 1, 1)
        end

        -- a Texture's pattern on the piece starts at the middle of its bounds (measured 2026-12-02), which reach a
        -- hair past its cell where a cutter stood out past the rim
        const cell = cells[index]
        const xs, zs = surface.clip(side.rect, cell.xs, cell.zs)
        const bounds = plane:PointToObjectSpace(piece.ExtentsCFrame.Position)
        const bx, bz = bounds.X, bounds.Z

        if side.axis.Y > 0.5 then
          look.carry(floor, piece, side.toFloor * Vector3.new(bx, 0, bz))
        end

        const out = Vector3.new(plan.ox, 0, plan.oz)
        const p = plan.parts

        const kept: floors.Piece = { part = piece }
        const outline = table.create(#xs)

        for j, x in xs do
          outline[j] = plane * Vector3.new(x, 0, zs[j])
        end

        table.insert(built.pieces[f], kept)
        table.insert(built.chunks, {
          part = piece,
          piece = piece,
          clip = nil,
          clippedBy = {},
          ticket = 0,
          hidden = false,
          floor = f,
          cell = index,
          entry = kept,
          rest = piece.CFrame,
          outline = outline,
          -- on its own floor's top, so a chunk on a curb turns about its own rim and does not slide over it
          hinge = plane * Vector3.new(plan.mx, side.lift, plan.mz),
          out = plane:VectorToWorldSpace(out),
          arrive = plan.arrive,
          leave = plan.leave,
          lag = plan.lag,
          b = p[1],
          bx = p[2],
          bz = p[3],
          l = p[4],
          lx = p[5],
          lz = p[6],
          rise = plan.rise,
          tilt = plan.tilt,
          roll = plan.roll,
          steadyTilt = plan.steadyTilt,
          steadyRoll = plan.steadyRoll,
          jolt = plan.jolt,
          reach = plan.reach,
          full = piece.Size,
          middle = piece.CFrame:PointToObjectSpace(plane * Vector3.new(bx, side.lift - thick / 2, bz)),
          inner = plan.q < INNER,
          held = nil,
          scale = nil,
          at = nil,
          layer = nil,
        })
      end

      pending -= 1
    end)
  end

  while pending > 0 do
    opts.wait()
  end

  built.layer = function(part: BasePart, wait: () -> ()): { Chunk }?
    -- a seam narrows a piece along its own X and Z, so only a layer lying flat as it was made is broken
    if math.abs(part.CFrame.UpVector:Dot(plane.UpVector)) < 0.999 then
      return {}
    end

    -- the chunk each cell's piece rides: the cell's own on the floor found first
    const under: { [number]: Chunk } = {}

    for _, chunk in built.chunks do
      if chunk.layer == nil then
        under[chunk.cell] = under[chunk.cell] or chunk
      end
    end

    const height = plane:PointToObjectSpace(part.Position).Y
    const about = table.clone(crack)
    const sites, ids = {}, {}

    for _, i in kept do
      if under[i] then
        const site = plane * Vector3.new(cells[i].sx, height, cells[i].sz)

        table.insert(sites, site)
        table.insert(ids, i)
        table.move({ site.X, site.Y, site.Z }, 1, 3, #about + 1, about)
      end
    end

    if #sites == 0 or built.cutters[1] == nil then
      return {}
    end

    const name = cache.key(`layer|{cache.sign(part, about)}`, about)
    local parts, tags = cache.take(name)

    if parts == nil or tags == nil then
      const with = built.cutters[1](wait)

      if with == nil then
        return nil
      end

      const source = floors.source(part)
      const sliced, slabs = pcall(function()
        return GeometryService:IntersectAsync(source, { with }, {
          CollisionFidelity = Enum.CollisionFidelity.Box,
          SplitApart = false,
        })
      end)

      source:Destroy()

      if not sliced then
        return nil
      end

      const made, marks = {}, {}
      const slab = slabs[1]

      if slab then
        const broke, pieces = pcall(function()
          return GeometryService:FragmentAsync(slab, sites)
        end)

        for _, other in slabs do
          other:Destroy()
        end

        if not broke then
          return nil
        end

        for i, entry in pieces do
          made[i], marks[i] = entry.Instance, entry.Index
        end
      end

      cache.keep(name, made, marks)
      parts, tags = made, marks
    end

    const riders = {}
    -- a union painted in more colors than one, and a mesh, carry them in their vertices, which Color would tint
    const painted = part:IsA("MeshPart") or (part:IsA("PartOperation") and not part.UsePartColor)

    for at, piece in parts :: { BasePart } do
      const below = under[ids[(tags :: { number })[at]]]

      if below == nil then
        piece:Destroy()

        continue
      end

      shell(piece)
      look.dress(piece, part)

      if painted then
        piece.Color = Color3.new(1, 1, 1)
      end

      const rider = table.clone(below)

      rider.part = piece
      rider.piece = piece
      rider.clip = nil
      rider.clippedBy = {}
      rider.ticket = 0
      rider.hidden = false
      rider.entry = { part = piece }
      rider.rest = piece.CFrame
      rider.full = piece.Size
      rider.middle = piece.CFrame:PointToObjectSpace(piece.ExtentsCFrame.Position)
      rider.scale = nil
      rider.at = nil
      rider.layer = part
      table.insert(riders, rider)
    end

    return riders
  end

  -- the column and the cutters stood from it are never parented, and a later cut may ask for them: another crack's
  -- over this one's chunks, or the floor's with a hole more. they are left to be collected with the crack
  if failure then
    cleanup(built)

    return nil, failure, refusing
  end

  return built, nil, nil
end

-- how a chunk's cell slopes, where its middle goes and how far it turns, at `depth` and `rough`
const function motion(chunk: Chunk, depth: number, rough: number, sinks: boolean)
  const gx = depth * chunk.bx + rough * chunk.lx
  const gz = depth * chunk.bz + rough * chunk.lz
  const slope = math.sqrt(gx * gx + gz * gz)
  const height = depth * chunk.b + rough * (chunk.l + chunk.rise)
  local tilt = math.atan(slope) + chunk.steadyTilt + rough * chunk.tilt
  local roll = chunk.steadyRoll + rough * chunk.roll

  -- a chunk sinking into the ground tips its far corner only so far over the floor
  if sinks then
    const share =
      layout.lean(height, math.abs(tilt) + math.abs(roll), chunk.reach, TIP * depth + TIP_FREE * chunk.reach)

    tilt *= share
    roll *= share
  end

  return gx, gz, slope, height, tilt, roll
end

-- every chunk where it is at `t` seconds into the crack, with `release` when the healing started (nil while it
-- holds) and the rows a frame may change
function chunks.place(
  built: Built,
  t: number,
  release: number?,
  live: { depth: number, rough: number, seam: number, fadeOut: number }
)
  const key = built.key

  if key == nil or key.depth ~= live.depth or key.rough ~= live.rough then
    built.key = { depth = live.depth, rough = live.rough }

    -- a cell's chunks on every floor it crosses move as one, as far as the thinnest of them may, so a step
    -- between floors never opens
    const least: { [number]: number } = {}

    for _, chunk in built.chunks do
      const _, _, _, height, tilt, roll = motion(chunk, live.depth, live.rough, built.sinks)
      const held = layout.hold(
        height,
        math.abs(tilt) + math.abs(roll),
        chunk.reach,
        chunk.jolt,
        built.thick[chunk.floor],
        built.deep[chunk.floor]
      )

      least[chunk.cell] = math.min(least[chunk.cell] or 1, held)
    end

    for _, chunk in built.chunks do
      chunk.held = least[chunk.cell]
    end
  end

  const plane = built.plane
  const up = plane.UpVector
  const parts, frames = {}, {}

  for _, chunk in built.chunks do
    if chunk.hidden then
      continue
    end

    const u = t - chunk.arrive
    local back = 1

    if release ~= nil then
      const since = t - release - (chunk.leave * live.fadeOut + chunk.lag)

      if since > 0 then
        back = if live.fadeOut > 0 then 1 - smoothstep(since / (RETURN * live.fadeOut)) else 0
      end
    end

    -- the seam: open from the wave on, closing over the last of the chunk's return. a clip keeps its size
    local scale = Vector3.one

    if chunk.part == chunk.piece then
      const open = if u >= 0 then math.clamp(back / CLOSE, 0, 1) else 0
      const gap = live.seam * (if chunk.inner then 1.5 else 1)
      const full = chunk.full
      const narrow =
        Vector3.new(math.max(1 - 2 * gap / full.X, MIN_SCALE), 1, math.max(1 - 2 * gap / full.Z, MIN_SCALE))

      scale = Vector3.one + (narrow - Vector3.one) * open

      if chunk.scale ~= scale then
        chunk.scale = scale
        chunk.part.Size = full * scale
      end
    end

    -- a piece scales about the slab's middle, which is its CFrame, so it is moved back to shrink about its own
    const rest = chunk.rest * CFrame.new((Vector3.one - scale) * chunk.middle)
    local frame = rest

    if u >= 0 and back > 0 then
      const gx, gz, slope, height, tilt, roll = motion(chunk, live.depth, live.rough, built.sinks)
      const held = chunk.held :: number
      -- the landing, on a clock that runs faster for a shorter In
      const v = if built.pace > 0 then u / built.pace else math.huge
      const spring = if v < RING then 1 - math.exp(-7 * v) * math.cos(17 * v) else 1
      const s = spring * back * held
      const jump = if v < JOLT_TIME then math.sin(math.pi * v / JOLT_TIME) * chunk.jolt * back * held else 0
      -- uphill, so the turn below lifts that side
      const dir = if slope > 1e-4 then plane:VectorToWorldSpace(Vector3.new(gx / slope, 0, gz / slope)) else chunk.out
      const turn = CFrame.fromAxisAngle(up:Cross(dir), -tilt * s) * CFrame.fromAxisAngle(dir, roll * s)

      frame = CFrame.new(chunk.hinge + up * (height * s + jump)) * turn * CFrame.new(-chunk.hinge) * rest
    end

    if frame == chunk.at then
      continue
    end

    chunk.at = frame
    table.insert(parts, chunk.part)
    table.insert(frames, frame)
  end

  if #parts > 0 then
    workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
  end
end

-- tells the floors what the chunk shows now, so a new copy shows that and a dropped one takes all of it
const function sync(chunk: Chunk)
  chunk.at = nil
  chunk.entry.part = chunk.part
  chunk.entry.spare = if chunk.part ~= chunk.piece then chunk.piece else nil
  chunk.entry.hidden = chunk.hidden
end

const function hide(chunk: Chunk)
  chunk.hidden = true
  chunk.piece.Parent = nil

  if chunk.clip then
    chunk.clip:Destroy()
    chunk.clip = nil
  end

  chunk.part = chunk.piece
  sync(chunk)
end

-- whether a hole reaches a chunk: its circle first, then the circle about each triangle its cutter stands on,
-- since a fissure's circle takes in a whole Length about its start and would clip every older chunk beside it
const function under(hole: floors.Hole, chunk: Chunk, up: Vector3): boolean
  if (hole.at - chunk.hinge).Magnitude >= hole.reach + chunk.reach then
    return false
  end

  const flats = hole.flats

  for k = 1, #flats, 3 do
    const a, b, c = flats[k], flats[k + 1], flats[k + 2]
    const middle = (a + b + c) / 3
    const apart = middle - chunk.hinge
    const flat = apart - up * apart:Dot(up)
    const wide = math.max((a - middle).Magnitude, (b - middle).Magnitude, (c - middle).Magnitude)

    if flat.Magnitude < wide + chunk.reach then
      return true
    end
  end

  return false
end

-- whether the holes' triangles cover a chunk's cell, read on the chunk's own plane. `read` keeps each hole's
-- triangles as that plane has them, for the next chunk
const function covered(
  plane: CFrame,
  chunk: Chunk,
  holes: { [floors.Hole]: true },
  read: { [floors.Hole]: { { number } } }
): boolean
  const triangles = {}

  for hole in holes do
    local own = read[hole]

    if own == nil then
      const flats = hole.flats

      own = {}
      read[hole] = own

      for k = 1, #flats, 3 do
        const a = plane:PointToObjectSpace(flats[k])
        const b = plane:PointToObjectSpace(flats[k + 1])
        const c = plane:PointToObjectSpace(flats[k + 2])

        table.insert(own, { a.X, a.Z, b.X, b.Z, c.X, c.Z })
      end
    end

    table.move(own, 1, #own, #triangles + 1, triangles)
  end

  const xs, zs = table.create(#chunk.outline), table.create(#chunk.outline)

  for j, corner in chunk.outline do
    const at = plane:PointToObjectSpace(corner)

    xs[j], zs[j] = at.X, at.Z
  end

  return layout.covered(triangles, xs, zs)
end

-- floor `index`'s chunks give way to the newer cracks' holes shown over them: a chunk one crosses is swapped for a
-- clip of it with their cutters taken out, and one they take whole is hidden; with none over it, the chunk is
-- itself again. the clips are cut on threads `run` starts, and each shows once cut
function chunks.yield(built: Built, index: number, newer: { floors.Hole }, run: (work: () -> ()) -> (), wait: () -> ())
  const read = {}

  for _, chunk in built.chunks do
    if chunk.floor ~= index then
      continue
    end

    const over: { [floors.Hole]: true } = {}

    for _, hole in newer do
      if under(hole, chunk, built.plane.UpVector) then
        over[hole] = true
      end
    end

    local same = true

    for hole in over do
      if not chunk.clippedBy[hole] then
        same = false
      end
    end

    for hole in chunk.clippedBy do
      if not over[hole] then
        same = false
      end
    end

    if same then
      continue
    end

    chunk.clippedBy = over
    chunk.ticket += 1

    -- a chunk the newer holes take whole is hidden at once: cut away, it comes back as slivers where its faces meet
    -- theirs, which a crack emitted again over itself does at every chunk
    if next(over) ~= nil and covered(built.plane, chunk, over, read) then
      hide(chunk)

      continue
    end

    if next(over) == nil then
      if chunk.clip then
        chunk.clip:Destroy()
        chunk.clip = nil
      end

      chunk.part = chunk.piece
      chunk.hidden = false
      chunk.piece.Parent = built.container
      sync(chunk)

      continue
    end

    const ticket = chunk.ticket

    run(function()
      const cutters = {}

      for hole in over do
        table.insert(cutters, hole.cutter(wait))
      end

      chunk.piece.Archivable = true

      const source = chunk.piece:Clone()

      chunk.piece.Archivable = false
      source:ClearAllChildren()
      source.Size = chunk.full
      source.CFrame = chunk.rest

      -- a chunk that collides is clipped to collide in what is left of its shape
      const solid = chunk.piece.CanCollide
      const ok, result = pcall(function()
        return GeometryService:SubtractAsync(source, cutters, {
          CollisionFidelity = if solid
            then Enum.CollisionFidelity.PreciseConvexDecomposition
            else Enum.CollisionFidelity.Box,
          SplitApart = false,
        })
      end)

      source:Destroy()

      if built.cleared or chunk.ticket ~= ticket then
        if ok then
          for _, part in result do
            part:Destroy()
          end
        end

        return
      end

      if not ok or result[1] == nil then
        hide(chunk)

        return
      end

      for i = 2, #result do
        result[i]:Destroy()
      end

      const clip = result[1]
      const floor = chunk.layer or built.found.parts[chunk.floor]
      -- the clip keeps the piece's CFrame, but a Texture's pattern starts at the middle of what is left of it
      -- (measured 2026-12-02)
      const left = built.plane:PointToObjectSpace(clip.ExtentsCFrame.Position)

      shell(clip)
      clip.CanCollide = solid
      look.dress(clip, floor)
      const side = built.found.sides[chunk.floor]

      if chunk.layer == nil and side.axis.Y > 0.5 then
        look.carry(floor, clip, side.toFloor * Vector3.new(left.X, 0, left.Z))
      end

      -- its vertices carry the colors, which Color would tint again
      if clip:IsA("MeshPart") then
        clip.Color = Color3.new(1, 1, 1)
      end

      clip.Parent = built.container

      if chunk.clip then
        chunk.clip:Destroy()
      end

      chunk.clip = clip
      chunk.part = clip
      chunk.hidden = false
      chunk.piece.Parent = nil
      sync(chunk)
    end)
  end
end

-- a layer's pieces (see `Built.layer`) show with the crack and ride its chunks from here on, colliding where the
-- chunks they ride do
function chunks.show(built: Built, riders: { Chunk })
  if built.cleared then
    for _, rider in riders do
      rider.piece:Destroy()
    end

    return
  end

  -- each rides the chunk of its cell as far as that one is held, which is worked out again with them in
  built.key = nil

  for _, rider in riders do
    for _, chunk in built.chunks do
      if chunk.cell == rider.cell and chunk.layer == nil then
        rider.piece.CanCollide = chunk.piece.CanCollide

        break
      end
    end

    table.insert(built.chunks, rider)
    table.insert(built.pieces[rider.floor], rider.entry)
    rider.piece.Parent = built.container
  end
end

-- a crack cut ahead of its emit and never shown: its pieces go, and what the engine cut stays kept (see `cache`)
-- for the crack that plays
function chunks.drop(built: Built)
  built.cleared = true
  cleanup(built)
end

-- the crack has ended: every chunk goes back to rest as it is, clipped or hidden, and stays until the floors drop
-- it with the copy that holds its hole, so nothing shows over a newer crack or leaves a hole bare
function chunks.clear(built: Built)
  built.cleared = true

  const parts, frames = {}, {}

  for _, chunk in built.chunks do
    if chunk.hidden then
      continue
    end

    if chunk.part == chunk.piece then
      chunk.piece.Size = chunk.full
    end

    table.insert(parts, chunk.part)
    table.insert(frames, chunk.rest)
  end

  workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
end

return chunks
