--!native
const shapes = require(script.Parent.shapes)

const skin = {}

-- the most parts a point of the shell follows: three cover a shoulder or a hip, where an arm or a leg meets the torso
-- and a limb's two halves
const MOST = 3
-- a part further from a point than the nearest by this many blend widths adds nothing to it
const REACH = 3

export type Bone = { part: BasePart, cframe: CFrame, size: Vector3 }

export type Skin = {
  bones: { Bone },
  world: { Vector3 },
  normals: { Vector3 },
  ids: { number },
  weights: { number },
  count: number,
  posed: { CFrame },
}

-- how far a point is from a part's box, 0 inside it
const function distance(bone: Bone, point: Vector3): number
  const l = bone.cframe:PointToObjectSpace(point)
  const half = bone.size / 2
  const x = math.max(math.abs(l.X) - half.X, 0)
  const y = math.max(math.abs(l.Y) - half.Y, 0)
  const z = math.max(math.abs(l.Z) - half.Z, 0)

  return math.sqrt(x * x + y * y + z * z)
end

-- ties every point of a shell to the parts it wraps, as the target stood when the shell was built: a point between two
-- parts, at a joint, follows both in proportion, so the shell bends there instead of tearing. `shape` sits in the unit
-- cube, placed by `cframe` at `size` studs
function skin.bind(shape: shapes.Shape, cframe: CFrame, size: Vector3, bones: { Bone }, blend: number): Skin
  const count = #shape.positions
  const world, normals = table.create(count), table.create(count)
  const ids, weights = table.create(count * MOST, 0), table.create(count * MOST, 0)
  const near, far = table.create(MOST, 0), table.create(MOST, 0)

  for v, p in shape.positions do
    const point = cframe:PointToWorldSpace(p * size)
    const n = cframe:VectorToWorldSpace(shape.normals[v] / size)

    world[v] = point
    normals[v] = if n.Magnitude > 1e-9 then n.Unit else Vector3.yAxis

    for k = 1, MOST do
      near[k], far[k] = 0, math.huge
    end

    -- the nearest few, kept sorted
    for j, bone in bones do
      const d = distance(bone, point)

      if d >= far[MOST] then
        continue
      end

      local k = MOST

      while k > 1 and d < far[k - 1] do
        near[k], far[k] = near[k - 1], far[k - 1]
        k -= 1
      end

      near[k], far[k] = j, d
    end

    local sum = 0
    const base = (v - 1) * MOST

    for k = 1, MOST do
      if near[k] == 0 or far[k] - far[1] > blend * REACH then
        break
      end

      const w = math.exp(-(far[k] - far[1]) / blend)

      ids[base + k] = near[k]
      weights[base + k] = w
      sum += w
    end

    for k = 1, MOST do
      weights[base + k] /= math.max(sum, 1e-9)
    end
  end

  const posed = table.create(#bones)

  for j, bone in bones do
    posed[j] = bone.cframe
  end

  return { bones = bones, world = world, normals = normals, ids = ids, weights = weights, count = count, posed = posed }
end

-- where every part is now; a part that has left the place stays where it was last
function skin.snapshot(s: Skin): { CFrame }
  const frames = table.create(#s.bones)

  for j, bone in s.bones do
    frames[j] = if bone.part.Parent then bone.part.CFrame else s.posed[j]
  end

  return frames
end

-- where a piece built at `cframe` stands now, carried by the biggest part (the first: the build sorts them so), so
-- that a pose is only how the rest sit against it
function skin.frame(s: Skin, frames: { CFrame }, cframe: CFrame): CFrame
  return frames[1] * s.bones[1].cframe:Inverse() * cframe
end

-- whether any part has moved against the others since the last pose: the whole target moving alone needs no new pose
function skin.moved(s: Skin, frames: { CFrame }): boolean
  const root = frames[1] * s.posed[1]:Inverse()

  for j, now in frames do
    if not (root * s.posed[j]):FuzzyEq(now, 1e-4) then
      return true
    end
  end

  return false
end

-- the shell posed as the parts stand in `frames`, into `shape`'s points and normals in the unit cube space of a piece
-- placed at `frame` and `size` studs, as the build placed it
function skin.pose(s: Skin, frames: { CFrame }, frame: CFrame, size: Vector3, shape: shapes.Shape)
  const motion = table.create(#s.bones)

  for j, bone in s.bones do
    motion[j] = frames[j] * bone.cframe:Inverse()
    s.posed[j] = frames[j]
  end

  const ids, weights, world, normals = s.ids, s.weights, s.world, s.normals
  const positions, outNormals = shape.positions, shape.normals

  for v = 1, s.count do
    const base = (v - 1) * MOST
    const p0, n0 = world[v], normals[v]
    local p, n = Vector3.zero, Vector3.zero

    for k = 1, MOST do
      const w = weights[base + k]

      if w <= 0 then
        break
      end

      const m = motion[ids[base + k]]

      p += m:PointToWorldSpace(p0) * w
      n += m:VectorToWorldSpace(n0) * w
    end

    positions[v] = frame:PointToObjectSpace(p) / size

    -- squeezed into the unit cube, a normal stretches the other way
    const inner = frame:VectorToObjectSpace(n) * size

    outNormals[v] = if inner.Magnitude > 1e-9 then inner.Unit else Vector3.yAxis
  end
end

return skin
