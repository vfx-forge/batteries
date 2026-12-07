--!native
const lut = {}

-- a color correction LUT is a 32 x 32 x 32 cube laid out as 32 slices side by side, each 32 x 32: Studio takes
-- nothing but 1024 x 32 and ignores any other size (seen 2026-11-30)
const N = 32
const LAST = N - 1

lut.SIZE = Vector2.new(N * N, N)
lut.BYTES = N * N * N * 4

export type look = (r: number, g: number, b: number) -> (number, number, number)

const function byte(v: number): number
  return math.clamp(math.round(v * 255), 0, 255)
end

-- the image a look makes, as RGBA bytes: slice x // 32 is blue, x within the slice red, and y green
function lut.fill(buf: buffer, look: look)
  for g = 0, LAST do
    for b = 0, LAST do
      for r = 0, LAST do
        const ro, go, bo = look(r / LAST, g / LAST, b / LAST)
        const i = (g * N * N + b * N + r) * 4

        buffer.writeu8(buf, i, byte(ro))
        buffer.writeu8(buf, i + 1, byte(go))
        buffer.writeu8(buf, i + 2, byte(bo))
        buffer.writeu8(buf, i + 3, 255)
      end
    end
  end
end

const function luma(r: number, g: number, b: number): number
  return 0.2126 * r + 0.7152 * g + 0.0722 * b
end

const function smoothstep(a: number, b: number, x: number): number
  if b <= a then
    return if x < a then 0 else 1
  end

  const t = math.clamp((x - a) / (b - a), 0, 1)

  return t * t * (3 - 2 * t)
end

function lut.identity(r: number, g: number, b: number)
  return r, g, b
end

function lut.invert(r: number, g: number, b: number)
  return 1 - r, 1 - g, 1 - b
end

-- two colors split at a brightness: a manga impact frame's ink and paper
function lut.ink(threshold: number, softness: number, ink: Color3, paper: Color3, flip: boolean?): look
  const lo, hi = threshold - softness / 2, threshold + softness / 2
  const from, to = if flip then paper else ink, if flip then ink else paper

  return function(r: number, g: number, b: number)
    const t = smoothstep(lo, hi, luma(r, g, b))

    return from.R + (to.R - from.R) * t, from.G + (to.G - from.G) * t, from.B + (to.B - from.B) * t
  end
end

-- shadows to one color and highlights to another, through the brightness between
function lut.duotone(shadow: Color3, highlight: Color3): look
  return function(r: number, g: number, b: number)
    const t = luma(r, g, b)

    return shadow.R + (highlight.R - shadow.R) * t,
      shadow.G + (highlight.G - shadow.G) * t,
      shadow.B + (highlight.B - shadow.B) * t
  end
end

-- each channel cut to `levels` steps
function lut.posterize(levels: number): look
  const steps = math.max(math.round(levels) - 1, 1)

  return function(r: number, g: number, b: number)
    return math.round(r * steps) / steps, math.round(g * steps) / steps, math.round(b * steps) / steps
  end
end

-- hue turned by `degrees` around the gray axis and saturation scaled, brightness kept
function lut.hue(degrees: number, saturation: number): look
  const a = math.rad(degrees)
  const c, s = math.cos(a), math.sin(a)
  -- rotation about (1, 1, 1) / sqrt 3
  const k = (1 - c) / 3
  const q = s / math.sqrt(3)
  const m00, m01, m02 = c + k, k - q, k + q
  const m10, m11, m12 = k + q, c + k, k - q
  const m20, m21, m22 = k - q, k + q, c + k

  return function(r: number, g: number, b: number)
    const ro = m00 * r + m01 * g + m02 * b
    const go = m10 * r + m11 * g + m12 * b
    const bo = m20 * r + m21 * g + m22 * b
    const l = luma(ro, go, bo)

    return l + (ro - l) * saturation, l + (go - l) * saturation, l + (bo - l) * saturation
  end
end

return lut
