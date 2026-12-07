const fog = {}

-- studs off the fog's end comes at full thickness, a wall
const WALL = 30
-- an Atmosphere's density at full thickness
const DENSE = 0.9

-- Lighting's FogStart and FogEnd at `thick` (0 to 1) from the place's own. the end comes in geometrically and eased:
-- a place's end is 100000 studs unless it set one, and pulled in on a straight line it was still 70000 studs off at
-- 0.3, where nothing shows. this way 0.3 ends about 1200 studs off, a haze, 0.5 about 300 and 1 at the wall
function fog.range(start: number, finish: number, thick: number): (number, number)
  if thick <= 0 or finish <= 0 then
    return start, finish
  end

  const far = finish * (math.min(finish, WALL) / finish) ^ math.sqrt(math.min(thick, 1))

  return math.min(start * (1 - math.min(thick, 1)), far), far
end

-- an Atmosphere's Density at `thick` from the place's own; a place already denser keeps its own
function fog.density(base: number, thick: number): number
  return math.max(base, base + (DENSE - base) * math.clamp(thick, 0, 1))
end

return fog
