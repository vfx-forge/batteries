const fade = {}

-- glass glints in the sun at full brightness however faint its bend is (measured 2026-12-07: the glint holds at every
-- Transparency, and a Reflectance, Color, Highlight or Material change leaves it, or takes the bend with it), and
-- only its area follows its size, so the last of a fade out shrinks the shape to take the glint out as the bend ends
const TAIL_FROM = 0.3
const TAIL_SIZE = 0.15

-- how far in the distortion is at `t`: up over FadeIn, held, and down over FadeOut from `release`
function fade.envelope(t: number, fadeIn: number, fadeOut: number, release: number?): number
  if t < fadeIn then
    return t / fadeIn
  end

  if release == nil or t < release then
    return 1
  end

  if fadeOut <= 0 then
    return 0
  end

  const left = 1 - math.clamp((t - release) / fadeOut, 0, 1)

  -- eased in, so a shockwave or an afterimage holds most of its strength before it goes
  return 1 - (1 - left) * (1 - left)
end

-- the share of its full size it has grown to at `t`, eased out
function fade.grown(t: number, from: number, time: number): number
  if time <= 0 or t >= time then
    return 1
  end

  const x = 1 - t / time

  return from + (1 - from) * (1 - x * x)
end

-- the share of its size it has at `t`, on the way to `size` over the fade out from `release`
function fade.shrunk(t: number, fadeOut: number, release: number?, size: number): number
  if release == nil or t <= release or size == 1 then
    return 1
  end

  const p = if fadeOut <= 0 then 1 else math.clamp((t - release) / fadeOut, 0, 1)

  return 1 + (size - 1) * p
end

function fade.tail(strength: number, t: number, release: number?): number
  if release == nil or t <= release or strength >= TAIL_FROM then
    return 1
  end

  const x = math.max(strength, 0) / TAIL_FROM

  return TAIL_SIZE + (1 - TAIL_SIZE) * x * x * (3 - 2 * x)
end

-- where the rows' modifiers stand at `elapsed` for a distortion kept on past its own length: the start lanes play
-- from the top and wait at `hold`, and the end lanes play from `release`
function fade.lanes(elapsed: number, hold: number, release: number?): number
  if release == nil or elapsed < release then
    return math.min(elapsed, hold)
  end

  return hold + elapsed - release
end

-- the Transparency the fill or the outline of the glass's Highlight takes for an Opacity row, with the glass
-- `strength` of the way in. a Highlight has no fade of its own, so it takes the glass's and is gone when the glass
-- is. an Opacity stops at 1: under a Transparency of 0 the engine keeps the blend going past the color and takes the
-- backdrop away from it, so a fill at -1 drew black over a white wall and brighter only over a dark one
-- (measured 2026-12-10)
function fade.cover(opacity: number, strength: number): number
  return 1 - math.clamp(opacity, 0, 1) * math.clamp(strength, 0, 1)
end

return fade
