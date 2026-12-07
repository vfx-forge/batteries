--!native
const field = {}

-- a pixel's side in world studs at scale 1
const PIXEL = 0.22
-- a big crack's field is coarser rather than slower: at 1024 a Radius 60 crack baked in 330 ms and its glow
-- repainted in 4.2 ms a frame (measured 2026-10-07)
const MIN_SIDE = 128
const MAX_SIDE = 512
-- the field reaches this many glow spreads past the crack, so the glow fades out inside it
const MARGIN = 1.7
-- light just outside a crack, as a share of the light inside it
const RIM_LIGHT = 0.8

-- the glow's opacity over a slit: full. the window draws the walls over it there; cut out, it left a stepped gray
-- rim around every slit (measured 2026-10-07)
const INNER_ALPHA = 1
-- how far from a crack edge the shade reaches, in base units
const SHADE_REACH = 1.5

-- the crack stamped into a square grid of pixels: how hot its core is, when the crack reaches it, and the glow's
-- opacity, the glow's emissive mask and the shade before the crack opens and the stencil fades
export type Field = {
  side: number,
  half: number,
  -- f32 per pixel, row-major: row v, column u is the base point (-half + (u + 0.5) * px, -half + (v + 0.5) * px)
  core: buffer,
  t: buffer,
  alpha: buffer,
  mask: buffer,
  shade: buffer,
}

-- the field's names, in the order they are sent between VMs
field.BUFFERS = { "core", "t", "alpha", "mask", "shade" }

-- pixels per side for a field of half-width `half` (base units) shown `k` times its base size
function field.sideFor(half: number, k: number): number
  return math.clamp(math.ceil(2 * half * k / PIXEL), MIN_SIDE, MAX_SIDE)
end

-- each capsule only visits the pixels its light can reach; the arithmetic is on plain numbers, since vector
-- maths allocates and this loop runs about a million times
function field.bake(net: any, spread: number, k: number): Field
  const half = net.extent + spread * MARGIN
  const side = field.sideFor(half, k)
  const px = 2 * half / side
  const count = side * side
  const light = buffer.create(count * 4)
  const core = buffer.create(count * 4)
  const tBuf = buffer.create(count * 4)
  const edge = buffer.create(count * 4)
  for i = 0, count - 1 do
    buffer.writef32(edge, i * 4, math.huge)
  end

  const readf32, writef32, sqrt, floor = buffer.readf32, buffer.writef32, math.sqrt, math.floor
  const maxT = net.maxT
  for _, c in net.capsules do
    const ax, ay = c.a.X, c.a.Y
    const abx, aby = c.b.X - ax, c.b.Y - ay
    const ll = abx * abx + aby * aby
    const inv = if ll > 1e-12 then 1 / ll else 0
    const wa, dw = c.wa, c.wb - c.wa
    const ta, dt = c.ta, c.tb - c.ta
    const wmax = math.max(c.wa, c.wb)
    const reach = wmax / 2 + spread * sqrt(wmax)
    const xLo, xHi = math.min(ax, c.b.X), math.max(ax, c.b.X)
    const yLo, yHi = math.min(ay, c.b.Y), math.max(ay, c.b.Y)
    const v0 = math.max(0, floor((yLo - reach + half) / px))
    const v1 = math.min(side - 1, floor((yHi + reach + half) / px))
    for v = v0, v1 do
      const y = -half + (v + 0.5) * px
      const dy0 = y - ay
      -- the row only meets the capsule's reach where the circle around the segment's span crosses it
      const off = if y < yLo then yLo - y elseif y > yHi then y - yHi else 0
      const span = if off < reach then sqrt(reach * reach - off * off) else -1
      const u0 = math.max(0, floor((xLo - span + half) / px))
      const u1 = math.min(side - 1, floor((xHi + span + half) / px))
      const row = v * side
      for u = u0, if span < 0 then -1 else u1 do
        const dx = -half + (u + 0.5) * px - ax
        local f = (dx * abx + dy0 * aby) * inv
        if f < 0 then
          f = 0
        elseif f > 1 then
          f = 1
        end

        const w = wa + dw * f
        const qx, qy = dx - abx * f, dy0 - aby * f
        const cd = sqrt(qx * qx + qy * qy)
        const d = cd - w / 2
        const o = (row + u) * 4
        if d <= 0 then
          const ridge = (1 - cd / (w / 2)) * math.clamp((w - 0.5) / 1.2, 0, 1)
          const was = readf32(core, o)
          -- inside, a pixel takes its time from the capsule whose core runs through it
          if readf32(light, o) < 1 or ridge > was then
            writef32(tBuf, o, ta + dt * f)
          end

          writef32(light, o, 1)
          if ridge > was then
            writef32(core, o, ridge)
          end

          writef32(edge, o, 0)
        else
          const spill = spread * sqrt(w)
          if d < spill then
            const g = 1 - d / spill
            const l = RIM_LIGHT * g * g
            if l > readf32(light, o) then
              writef32(light, o, l)
              -- the light spreads out from a slit as it opens, so a sliver of crack lights only the ground beside it;
              -- never later than the crack's end, so Growth 1 lights it all
              writef32(tBuf, o, math.min(ta + dt * f + d, maxT))
            end
          end

          if d < readf32(edge, o) then
            writef32(edge, o, d)
          end
        end
      end
    end
  end

  -- light and edge are read once, into what the glow and the shade show, and dropped
  const alpha, mask, shade = buffer.create(count * 4), buffer.create(count * 4), buffer.create(count * 4)

  for i = 0, count - 1 do
    const o = i * 4
    const l, e = readf32(light, o), readf32(edge, o)

    writef32(alpha, o, if e == 0 then INNER_ALPHA else l ^ 0.7)
    writef32(mask, o, l ^ 1.5)
    writef32(shade, o, if e > 0 and e < SHADE_REACH then 1 - e / SHADE_REACH else 0)
  end

  return { side = side, half = half, core = core, t = tBuf, alpha = alpha, mask = mask, shade = shade }
end

return field
