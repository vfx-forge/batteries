const shade = {}

-- what one playing vignette shows now: its opacity at this moment (strength times its fade), and its look
export type Look = {
  opacity: number,
  color: Color3,
  size: number,
  soft: number,
  -- counts up with every vignette started, so a tie goes to the newest
  serial: number,
}

-- what the screen shows: the top vignette's opacity, with its color, size and softness eased in from the ones the
-- screen had as it took over
export type Shown = {
  top: Look?,
  opacity: number,
  color: Color3,
  size: number,
  soft: number,
  -- the color, size and softness the screen had as the top last changed, and how far it has eased from them, 0 to 1
  was: { color: Color3, size: number, soft: number },
  eased: number,
}

-- how far out the gradient's sequence reaches, where the screen's sides are 1: past the corners (about 1.41), so the
-- whole screen lies on it
shade.SPAN = 1.5

-- keypoints across the ramp. the engine draws a straight line between two, which strays from the smoothstep by at
-- most 0.75 / RAMP ^ 2 of opacity, and a NumberSequence holds 20 at most
const RAMP = 12
-- the narrowest ramp, so a Soft of 0 is a hard edge rather than a division by zero
const EDGE = 1e-3

-- how much stronger another vignette has to be to take the screen from the one it shows, so two near the same
-- strength do not trade it back and forth every frame
const MARGIN = 0.01

-- seconds the screen takes to ease from one vignette's color, size and softness into the next's as it takes over
shade.EASE = 0.15

-- how dark the shade is `d` from the middle, where the screen's sides are 1 and its corners about 1.41: clear in
-- the middle, half way at `size`, and easing from clear to full over `soft` either side of it
function shade.alpha(d: number, size: number, soft: number): number
  const t = math.clamp((d - size + soft) / math.max(2 * soft, EDGE), 0, 1)

  return t * t * (3 - 2 * t)
end

-- the gradient's transparency keypoints, as { time, value } pairs: clear in the middle, the ramp drawn with RAMP
-- straight pieces, and the full shade out to the gradient's end, time 1 being SPAN from the middle
function shade.keypoints(size: number, soft: number): { { number } }
  const width = math.max(2 * soft, EDGE)
  const points = { { 0, 1 - shade.alpha(0, size, soft) } }

  for i = 0, RAMP do
    const time = (size - soft + width * i / RAMP) / shade.SPAN

    if time > points[#points][1] and time < 1 then
      table.insert(points, { time, 1 - shade.alpha(time * shade.SPAN, size, soft) })
    end
  end

  table.insert(points, { 1, 1 - shade.alpha(shade.SPAN, size, soft) })

  return points
end

-- the look the screen shows while several vignettes play at once: the strongest at this moment, the newest on a
-- tie, so they never stack darker than the darkest of them and one fading out under a stronger one never shows. the
-- one shown now (`held`) keeps the screen until another is stronger by more than MARGIN
function shade.strongest(looks: { [any]: Look }, held: Look?): Look?
  local best: Look? = nil
  local kept = false

  for _, look in looks do
    if look.opacity <= 0 then
      continue
    end

    if look == held then
      kept = true
    end

    if best == nil or look.opacity > best.opacity or (look.opacity == best.opacity and look.serial > best.serial) then
      best = look
    end
  end

  if kept and best ~= held and (best :: Look).opacity - (held :: Look).opacity <= MARGIN then
    return held
  end

  return best
end

-- a screen showing nothing yet. `color` only fills its fields: the first look shown replaces them at once
function shade.shown(color: Color3): Shown
  return {
    top = nil,
    opacity = 0,
    color = color,
    size = 1,
    soft = 1,
    was = { color = color, size = 1, soft = 1 },
    eased = 1,
  }
end

-- in steps of 1 / 256, so a size or softness on the move builds the gradient's keypoints again only when the change
-- can show
function shade.quantize(value: number): number
  return math.round(value * 256) / 256
end

-- the screen follows the looks playing: a new top takes over from where the screen is, and its ease runs on the
-- top's own `dt` (passed `by` the top's step), once a frame and on its clock. the first look shown after none shows
-- at once, fading in from clear
function shade.follow(shown: Shown, looks: { [any]: Look }, by: Look?, dt: number)
  const top = shade.strongest(looks, shown.top)

  if top == nil then
    shown.top = nil
    shown.opacity = 0

    return
  end

  if top ~= shown.top then
    shown.was = { color = shown.color, size = shown.size, soft = shown.soft }
    shown.eased = if shown.top == nil then 1 else 0
    shown.top = top
  end

  if by == top then
    shown.eased = if shade.EASE > 0 then math.min(shown.eased + dt / shade.EASE, 1) else 1
  end

  const was = shown.was
  const t = shown.eased * shown.eased * (3 - 2 * shown.eased)

  shown.opacity = top.opacity
  shown.color = was.color:Lerp(top.color, t)
  shown.size = shade.quantize(was.size + (top.size - was.size) * t)
  shown.soft = shade.quantize(was.soft + (top.soft - was.soft) * t)
end

return shade
