const haze = {}

-- an Atmosphere hazes glass over its whole outline, at every Transparency from 1 up and whatever its vertices' alpha
-- (measured 2026-12-21): the glass shows what is behind it hazed a second time, toward the Atmosphere's own color,
-- so a dark backdrop comes out lighter and bluer and a bright one darker. of the backdrop, the glass lets through
-- exp(-GLASS x Density^3 x distance) in red, the distance being the backdrop's from the camera, and the backdrop's own
-- haze lets through exp(-BACKDROP x e^(DENSITY x Density) x distance^1.5), green and blue hazed faster by their
-- CHANNEL factors: fitted to a Bubble before a Sandstone wall 60 to 300 studs away under Density 0.3 to 0.6, its haze
-- to within 1.6 levels but for blue past Density 0.45 (up to 4.3). Color only tints the haze where Haze is above 0,
-- and Decay, Glare, Offset, the camera's height and the time of day change it by under a level
const GLASS = 0.0173
const BACKDROP = 1.47e-6
const DENSITY = 10.86
const GLASS_CHANNEL = { 1, 1.39, 2.2 }
const BACKDROP_CHANNEL = { 1, 1.23, 1.7 }
-- the color it hazes toward, from Studio's default sky with a white Atmosphere and no Haze, and how far Haze (up to
-- 1, which it stops at) takes that toward Color
const HORIZON = { 127 / 255, 129 / 255, 146 / 255 }
const TINT = 0.45
const TINT_GAIN = 1.15
-- what the backdrop is taken for before its own haze: a Baseplate's gray Sandstone lit by Studio's default sky. a
-- fill can only blend, so it takes the haze off a backdrop this bright and leaves a little of it on a darker or
-- brighter one
const GROUND = { 64 / 255, 66 / 255, 71 / 255 }
-- that gray's own luminance, and the luminance from which a sunlit backdrop is about as bright as the haze's color,
-- so that the haze darkens it and a dark fill would darken it further (measured 2026-12-21, a SmoothPlastic wall 171
-- studs away under Density 0.5: the haze took 5 levels off one of 0.45 gray and 16 off one of 0.6, and the fill for
-- GROUND half as many again)
const GROUND_ALBEDO = 0.357
const BRIGHT_ALBEDO = 0.45
-- the least share a fill is laid for
const UNSEEN = 0.002
-- seconds over which the fill follows what it is worked out to be, about two thirds of the way: worked out anew every
-- frame from one ray, it would jump as the ray crosses a skyline, a pole or a part of another color
const EASE = 0.12

export type rgb = { number }

-- how much of each channel of a backdrop `distance` studs from the camera glass lets through its haze at Density
-- `density`, and how much the backdrop's own haze does: 1 with no haze, 0 for the sky
function haze.through(density: number, distance: number): (rgb, rgb)
  if density <= 0 or distance <= 0 then
    return { 1, 1, 1 }, { 1, 1, 1 }
  end

  if distance == math.huge then
    return { 0, 0, 0 }, { 0, 0, 0 }
  end

  const glass = GLASS * density ^ 3 * distance
  const backdrop = BACKDROP * math.exp(DENSITY * density) * distance ^ 1.5
  const kept, own = {}, {}

  for i = 1, 3 do
    kept[i] = math.exp(-glass * GLASS_CHANNEL[i])
    own[i] = math.exp(-backdrop * BACKDROP_CHANNEL[i])
  end

  return kept, own
end

-- the color glass is hazed toward, under an Atmosphere with `amount` of Haze tinted `tint`
function haze.color(amount: number, tint: rgb): rgb
  const w = TINT * math.clamp(amount, 0, 1)
  const color = {}

  for i = 1, 3 do
    color[i] = HORIZON[i] * (1 - w + w * TINT_GAIN * tint[i])
  end

  return color
end

-- the fill (a color and how solid it is) that takes the haze off glass that lets `kept` of a backdrop through toward
-- `color`, the backdrop's own haze letting `own` of it through. it maps the glass as GROUND comes out back to GROUND
-- as it shows without the glass, as thin as it can be: black where the haze is lighter, white where it is darker. a
-- backdrop whose color has a luminance of `albedo` over GROUND's takes less of it, and one past BRIGHT_ALBEDO none.
-- an opacity of 0 when it has nothing to take off
function haze.counter(kept: rgb, own: rgb, color: rgb, albedo: number?): (rgb, number)
  local opacity = 0
  const want, seen = {}, {}

  for i = 1, 3 do
    want[i] = color[i] + (GROUND[i] - color[i]) * own[i]
    seen[i] = color[i] + (want[i] - color[i]) * kept[i]

    const need = if seen[i] > want[i]
      then (seen[i] - want[i]) / math.max(seen[i], 1e-6)
      else (want[i] - seen[i]) / math.max(1 - seen[i], 1e-6)

    opacity = math.max(opacity, need)
  end

  if opacity < UNSEEN then
    return { 0, 0, 0 }, 0
  end

  const fill = {}

  for i = 1, 3 do
    fill[i] = math.clamp((want[i] - (1 - opacity) * seen[i]) / opacity, 0, 1)
  end

  if albedo and albedo > GROUND_ALBEDO then
    opacity *= math.clamp((BRIGHT_ALBEDO - albedo) / (BRIGHT_ALBEDO - GROUND_ALBEDO), 0, 1)
  end

  return fill, if opacity < UNSEEN then 0 else opacity
end

export type Eased = { opacity: number, tint: rgb, started: boolean }

-- a fill that eases, for `ease`
function haze.eased(): Eased
  return { opacity = 0, tint = { 0, 0, 0 }, started = false }
end

-- the fill `state` shows `dt` seconds after its last, on its way to `fill` at `opacity`; the first takes it at once.
-- it eases the opacity and the color times the opacity, which is what a blend adds, so the glass goes from the one
-- blend to the other in a straight line and a fill coming in from none keeps its color
function haze.ease(state: Eased, dt: number, fill: rgb, opacity: number): (rgb, number)
  const k = if state.started then 1 - math.exp(-math.max(dt, 0) / EASE) else 1

  state.started = true
  state.opacity += (opacity - state.opacity) * k

  for i = 1, 3 do
    state.tint[i] += (fill[i] * opacity - state.tint[i]) * k
  end

  if state.opacity < UNSEEN then
    return { 0, 0, 0 }, 0
  end

  return {
    math.clamp(state.tint[1] / state.opacity, 0, 1),
    math.clamp(state.tint[2] / state.opacity, 0, 1),
    math.clamp(state.tint[3] / state.opacity, 0, 1),
  },
    state.opacity
end

-- how much of a fill at `opacity` is laid over glass `strength` of the way in. the haze holds at full however faint
-- the bend, so a faded glass is a tinted disk until it goes, and then it goes at once; a full bend hides it among what
-- it bends. the fill is drawn over particles and beams in front of the glass too, dimming them by about its own
-- opacity (measured 2026-12-21: 9 to 11 percent), so it comes in only as the bend goes: none at full strength, all of
-- it as the glass fades to nothing
function haze.laid(opacity: number, strength: number): number
  return opacity * (1 - math.clamp(strength, 0, 1))
end

-- `color` laid at `opacity` over `under` at `beneath`, as one fill: what a Highlight shows of two blends in a row
function haze.over(under: rgb, beneath: number, color: rgb, opacity: number): (rgb, number)
  const total = 1 - (1 - beneath) * (1 - opacity)

  if total <= 0 then
    return { 0, 0, 0 }, 0
  end

  const fill = {}

  for i = 1, 3 do
    fill[i] = (under[i] * beneath * (1 - opacity) + color[i] * opacity) / total
  end

  return fill, total
end

return haze
