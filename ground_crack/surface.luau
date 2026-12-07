const surface = {}

-- a floor's top face in the crack's plane: its center, the unit way its X runs, and its half sizes
export type Rect = { cx: number, cz: number, rx: number, rz: number, hx: number, hz: number }

-- a floor a crack lies on: its top in the crack's plane, the transform from the plane into the floor's own space
-- (the floor's center at the origin), the floor's own axis its top faces along, and its half size
export type Side = { rect: Rect, toFloor: CFrame, axis: Vector3, half: Vector3 }

-- whether a point of the crack's plane lies on one of the floors' tops
function surface.inside(rects: { Rect }, x: number, z: number): boolean
  for _, rect in rects do
    const dx, dz = x - rect.cx, z - rect.cz
    const along = dx * rect.rx + dz * rect.rz
    const across = dz * rect.rx - dx * rect.rz

    if math.abs(along) <= rect.hx and math.abs(across) <= rect.hz then
      return true
    end
  end

  return false
end

-- the part of a polygon of the plane (`xs`, `zs`, in order) that lies on a floor's top, in the same order; a polygon
-- wholly on it comes back as it is, one wholly off it as nothing
function surface.clip(rect: Rect, xs: { number }, zs: { number }): ({ number }, { number })
  local us, vs = {}, {}
  local inside = true

  for i, x in xs do
    const dx, dz = x - rect.cx, zs[i] - rect.cz

    us[i] = dx * rect.rx + dz * rect.rz
    vs[i] = dz * rect.rx - dx * rect.rz

    if math.abs(us[i]) > rect.hx or math.abs(vs[i]) > rect.hz then
      inside = false
    end
  end

  if inside then
    return table.clone(xs), table.clone(zs)
  end

  -- the polygon kept on the near side of each of the rect's four edges in turn: `sign` * coordinate <= limit
  for _, edge in { { 1, 1 }, { 1, -1 }, { 2, 1 }, { 2, -1 } } do
    const axis, sign = edge[1], edge[2]
    const limit = if axis == 1 then rect.hx else rect.hz
    const nextUs, nextVs = {}, {}
    const n = #us

    for i = 1, n do
      const j = i % n + 1
      const a = sign * (if axis == 1 then us[i] else vs[i]) - limit
      const b = sign * (if axis == 1 then us[j] else vs[j]) - limit

      if a <= 0 then
        table.insert(nextUs, us[i])
        table.insert(nextVs, vs[i])
      end

      if (a <= 0) ~= (b <= 0) then
        const t = a / (a - b)

        table.insert(nextUs, us[i] + (us[j] - us[i]) * t)
        table.insert(nextVs, vs[i] + (vs[j] - vs[i]) * t)
      end
    end

    us, vs = nextUs, nextVs

    if #us == 0 then
      break
    end
  end

  const outXs, outZs = table.create(#us), table.create(#us)

  for i, u in us do
    outXs[i] = rect.cx + u * rect.rx - vs[i] * rect.rz
    outZs[i] = rect.cz + u * rect.rz + vs[i] * rect.rx
  end

  return outXs, outZs
end

return surface
