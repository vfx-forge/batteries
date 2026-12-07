--!native
const frame = {}

export type opts = {
  -- the look as lut.fill draws it (1024 x 32 RGBA), nil for the picture as it is
  grid: buffer?,
  -- how far red and blue part at full strength, in pixels of the drawn picture
  reach: number,
  -- along the line from the middle, more toward the edges; otherwise the same everywhere, at `angle`
  radial: boolean,
  angle: number,
  -- the share of half the width around the middle a radial split leaves clear
  clear: number,
  -- which way each of red, green and blue moves: -1, 0 or 1
  signs: { number },
  -- 0 draws no lines; up to 1 draws lines at fainter and fainter edges
  lines: number,
  -- the halftone cell in pixels, 0 for none
  dots: number,
  ink: Color3,
}

export type band = {
  -- the capture's rows from `srcFrom` on, `sw` wide, of a capture `sh` tall
  src: buffer,
  sw: number,
  sh: number,
  srcFrom: number,
  -- the drawn picture's size, and the rows of it this band draws
  ow: number,
  oh: number,
  from: number,
  to: number,
  -- rows beyond `from` and `to` the split may sample, which this band shrinks and grades too
  margin: number,
  opts: opts,
}

-- rows `first` to `last` of the drawn picture, shrunk from `band.src` and graded by the look, into `graded` (RGBA)
-- and their brightness before the grade into `bright` (a byte a pixel), row `first` at the start of each: every later
-- sample reads these, a quarter the size of the capture and graded once a pixel instead of once a sample
const function prepare(band: band, first: number, last: number, graded: buffer, bright: buffer)
  const src, sw, ow, grid = band.src, band.sw, band.ow, band.opts.grid
  const sx, sy = sw / ow, band.sh / band.oh
  const lastRow = band.sh - 1

  for oy = first, last do
    const row = (math.min(math.floor(oy * sy), lastRow) - band.srcFrom) * sw
    const base = (oy - first) * ow

    for ox = 0, ow - 1 do
      const i = (row + math.min(math.floor(ox * sx), sw - 1)) * 4
      const r, g, b = buffer.readu8(src, i), buffer.readu8(src, i + 1), buffer.readu8(src, i + 2)
      const o = base + ox

      buffer.writeu8(bright, o, (2126 * r + 7152 * g + 722 * b) // 10000)

      if grid then
        -- the cube's nearest point, which a 32 step grid keeps within 4 of 255 of the engine's own blend
        const at = (((g * 31 + 127) // 255) * 1024 + ((b * 31 + 127) // 255) * 32 + (r * 31 + 127) // 255) * 4

        buffer.writeu32(graded, o * 4, buffer.readu32(grid, at))
      else
        buffer.writeu32(graded, o * 4, buffer.readu32(src, i))
      end
    end
  end
end

-- the capture's rows a band reads, from and to: what its rows and their margin shrink from
function frame.sourceRows(sh: number, oh: number, from: number, to: number, margin: number): (number, number)
  const sy = sh / oh
  const first, last = math.max(from - margin, 0), math.min(to + margin, oh - 1)

  return math.min(math.floor(first * sy), sh - 1), math.min(math.floor(last * sy), sh - 1)
end

-- a band of the frozen frame, rows `from` to `to` as RGBA bytes: each channel sampled where its sign moves it, then
-- inked along edges and in halftone dots
function frame.band(band: band): buffer
  const ow, oh, from, to, opts = band.ow, band.oh, band.from, band.to, band.opts
  const first, last = math.max(from - band.margin, 0), math.min(to + band.margin, oh - 1)
  const graded = buffer.create(ow * (last - first + 1) * 4)
  const bright = buffer.create(ow * (last - first + 1))
  const out = buffer.create(ow * (to - from + 1) * 4)

  prepare(band, first, last, graded, bright)

  const cx, cy = ow / 2, oh / 2
  const lastX = ow - 1
  const reach, clear = opts.reach, opts.clear
  const signR, signG, signB = opts.signs[1], opts.signs[2], opts.signs[3]
  const flatX, flatY = math.cos(opts.angle) * reach, math.sin(opts.angle) * reach
  const radial = opts.radial
  -- an edge is the brightness step across two pixels, at most 255 each way
  const edge = if opts.lines > 0 then (1.02 - opts.lines) * 160 else math.huge
  const cell = opts.dots
  const ink = opts.ink
  const inkWord = math.round(ink.R * 255) + math.round(ink.G * 255) * 256 + math.round(ink.B * 255) * 65536 + 0xFF000000

  for oy = from, to do
    const up = (math.max(oy - 1, 0) - first) * ow
    const down = (math.min(oy + 1, oh - 1) - first) * ow
    const row = (oy - first) * ow

    for ox = 0, lastX do
      local offX, offY = flatX, flatY

      if radial then
        const dx, dy = (ox - cx) / cx, (oy - cy) / cx
        const rr = math.sqrt(dx * dx + dy * dy)
        const k = if rr > clear then (rr - clear) / rr * reach else 0

        offX, offY = dx * k, dy * k
      end

      const rx = math.clamp(math.floor(ox + signR * offX + 0.5), 0, lastX)
      const ry = math.clamp(math.floor(oy + signR * offY + 0.5), first, last) - first
      const gx = math.clamp(math.floor(ox + signG * offX + 0.5), 0, lastX)
      const gy = math.clamp(math.floor(oy + signG * offY + 0.5), first, last) - first
      const bx = math.clamp(math.floor(ox + signB * offX + 0.5), 0, lastX)
      const by = math.clamp(math.floor(oy + signB * offY + 0.5), first, last) - first
      const r = buffer.readu8(graded, (ry * ow + rx) * 4)
      const g = buffer.readu8(graded, (gy * ow + gx) * 4 + 1)
      const b = buffer.readu8(graded, (by * ow + bx) * 4 + 2)
      local inked = false

      if edge < math.huge then
        const across = math.abs(
          buffer.readu8(bright, row + math.min(ox + 1, lastX)) - buffer.readu8(bright, row + math.max(ox - 1, 0))
        )
        const along = math.abs(buffer.readu8(bright, down + ox) - buffer.readu8(bright, up + ox))

        inked = across + along > edge
      end

      if not inked and cell > 0 then
        -- a dot a cell, bigger the darker the picture there, so mid tones read as print; the brightest third stays
        -- clean, as paper does
        const fx = (ox % cell) / cell - 0.5
        const fy = (oy % cell) / cell - 0.5
        const dark = math.clamp((0.65 - (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255) / 0.65, 0, 1)

        inked = fx * fx + fy * fy < dark * 0.25
      end

      const o = ((oy - from) * ow + ox) * 4

      if inked then
        buffer.writeu32(out, o, inkWord)
      else
        buffer.writeu32(out, o, r + g * 256 + b * 65536 + 0xFF000000)
      end
    end
  end

  return out
end

return frame
