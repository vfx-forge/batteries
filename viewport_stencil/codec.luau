const codec = {}

-- what the main thread keeps of a network: how long it takes to grow and its main cracks, for the beams
export type Net = {
  maxT: number,
  paths: { { kind: string, points: { Vector2 }, widths: { number }, t: { number } } },
}

-- a buffer and where the next value goes in it
type Cursor = { b: buffer, at: number }

const function putU32(c: Cursor, value: number)
  buffer.writeu32(c.b, c.at, value)
  c.at += 4
end

const function putF64(c: Cursor, value: number)
  buffer.writef64(c.b, c.at, value)
  c.at += 8
end

const function takeU32(c: Cursor): number
  const value = buffer.readu32(c.b, c.at)

  c.at += 4

  return value
end

const function takeF64(c: Cursor): number
  const value = buffer.readf64(c.b, c.at)

  c.at += 8

  return value
end

const function takeVector(c: Cursor): Vector2
  const x = takeF64(c)

  return Vector2.new(x, takeF64(c))
end

-- a network's main cracks and the walls' outline and mask built from it, as one buffer to cross between VMs
function codec.writeShapes(net: any, shapes: any): buffer
  const mains = {}
  local size = 8 + 4

  for _, path in net.paths do
    if path.kind == "main" then
      table.insert(mains, path)
      size += 4 + #path.points * 32
    end
  end

  size += 4

  for _, loop in shapes.loops do
    size += 8 + #loop.rim * 48
  end

  size += 4

  for _, strip in shapes.strips do
    size += 8 + #strip.c * 48
  end

  const mesh = shapes.mask

  size += 4 + #mesh.xs * 16 + 4 + #mesh.tris * 4

  const c = { b = buffer.create(size), at = 0 }

  putF64(c, net.maxT)
  putU32(c, #mains)

  for _, path in mains do
    putU32(c, #path.points)

    for i, p in path.points do
      putF64(c, p.X)
      putF64(c, p.Y)
      putF64(c, path.widths[i])
      putF64(c, path.t[i])
    end
  end

  putU32(c, #shapes.loops)

  for _, loop in shapes.loops do
    putU32(c, if loop.hole then 1 else 0)
    putU32(c, #loop.rim)

    for i, p in loop.rim do
      putF64(c, p.X)
      putF64(c, p.Y)
      putF64(c, loop.c[i].X)
      putF64(c, loop.c[i].Y)
      putF64(c, loop.w[i])
      putF64(c, loop.t[i])
    end
  end

  putU32(c, #shapes.strips)

  for _, strip in shapes.strips do
    putU32(c, (if strip.free[1] then 1 else 0) + (if strip.free[2] then 2 else 0))
    putU32(c, #strip.c)

    for i, p in strip.c do
      putF64(c, p.X)
      putF64(c, p.Y)
      putF64(c, strip.w[i])
      putF64(c, strip.t[i])
      putF64(c, strip.nrm[i].X)
      putF64(c, strip.nrm[i].Y)
    end
  end

  putU32(c, #mesh.xs)

  for i, x in mesh.xs do
    putF64(c, x)
    putF64(c, mesh.ys[i])
  end

  putU32(c, #mesh.tris)

  for _, index in mesh.tris do
    putU32(c, index)
  end

  return c.b
end

-- what writeShapes wrote: the network's part the main thread keeps, and the shapes
function codec.readShapes(b: buffer): (Net, any)
  const c = { b = b, at = 0 }
  const net = { maxT = takeF64(c), paths = {} }

  for _ = 1, takeU32(c) do
    const n = takeU32(c)
    const path = { kind = "main", points = table.create(n), widths = table.create(n), t = table.create(n) }

    for i = 1, n do
      path.points[i] = takeVector(c)
      path.widths[i] = takeF64(c)
      path.t[i] = takeF64(c)
    end

    table.insert(net.paths, path)
  end

  const loops = {}

  for _ = 1, takeU32(c) do
    const hole = takeU32(c) == 1
    const n = takeU32(c)
    const loop = { rim = table.create(n), c = table.create(n), w = table.create(n), t = table.create(n), hole = hole }

    for i = 1, n do
      loop.rim[i] = takeVector(c)
      loop.c[i] = takeVector(c)
      loop.w[i] = takeF64(c)
      loop.t[i] = takeF64(c)
    end

    table.insert(loops, loop)
  end

  const strips = {}

  for _ = 1, takeU32(c) do
    const ends = takeU32(c)
    const n = takeU32(c)
    const strip = {
      c = table.create(n),
      w = table.create(n),
      t = table.create(n),
      nrm = table.create(n),
      free = { ends % 2 == 1, ends // 2 == 1 },
    }

    for i = 1, n do
      strip.c[i] = takeVector(c)
      strip.w[i] = takeF64(c)
      strip.t[i] = takeF64(c)
      strip.nrm[i] = takeVector(c)
    end

    table.insert(strips, strip)
  end

  const vertices = takeU32(c)
  const xs, ys = table.create(vertices), table.create(vertices)

  for i = 1, vertices do
    xs[i] = takeF64(c)
    ys[i] = takeF64(c)
  end

  const indices = takeU32(c)
  const tris = table.create(indices)

  for i = 1, indices do
    tris[i] = takeU32(c)
  end

  return net, { loops = loops, strips = strips, mask = { xs = xs, ys = ys, tris = tris } }
end

-- a glow field (field.luau) as one buffer: its side and half, then each of `names` side * side f32s
function codec.writeField(f: any, names: { string }): buffer
  const bytes = f.side * f.side * 4
  const b = buffer.create(12 + #names * bytes)

  buffer.writeu32(b, 0, f.side)
  buffer.writef64(b, 4, f.half)

  for i, name in names do
    buffer.copy(b, 12 + (i - 1) * bytes, f[name], 0, bytes)
  end

  return b
end

function codec.readField(b: buffer, names: { string })
  const side = buffer.readu32(b, 0)
  const bytes = side * side * 4
  const f: { [string]: any } = { side = side, half = buffer.readf64(b, 4) }

  for i, name in names do
    const out = buffer.create(bytes)

    buffer.copy(out, 0, b, 12 + (i - 1) * bytes, bytes)
    f[name] = out
  end

  return f
end

return codec
