const ahead = {}

-- how many places are remembered to have played a crack, or to have had one cut for them
const PLACES = 32

-- the cut last asked for at a place: what it was cut from, as words, whether it still runs, and `cache.lost` as it
-- finished
export type Cut = { words: string, running: boolean, lost: number }
-- a place cracks play at: the seed of the crack cut ahead for it by chance, or false when none was, how many times
-- that was noted, its last cut, the floors there the engine would not cut, and when it was last asked for
type Place = { seed: (number | false)?, noted: number, cut: Cut?, barred: { [any]: true }?, used: number }
-- the rows that decide where a crack lies and which floors it breaks
export type Rows = {
  Style: string,
  Filter: string,
  FilterTag: string,
  CollisionGroup: string,
  Radius: number,
  Length: number,
  StartWidth: number,
  EndWidth: number,
  ChunkSize: number,
  Range: number,
  Direction: { X: number, Y: number, Z: number },
  RespectCanCollide: boolean,
}

const places: { [string]: Place } = {}
local count = 0
-- counts the times a place was asked for, so the one asked for longest ago is known
local clock = 0

-- a place past PLACES lets the one asked for longest ago go, never one whose cut still runs: its crack waits on that
-- cut, and its seed and barred floors are what the cut is made from
const function at(where: string): Place
  local place = places[where]

  clock += 1

  if place == nil then
    if count >= PLACES then
      local oldest: string? = nil

      for name, other in places do
        if other.cut and other.cut.running then
          continue
        end

        if oldest == nil or other.used < places[oldest].used then
          oldest = name
        end
      end

      if oldest then
        places[oldest] = nil
        count -= 1
      end
    end

    count += 1
    place = { noted = 0, used = clock }
    places[where] = place
  end

  place.used = clock

  return place
end

-- where a crack plays and how it is laid out, as the words and numbers of a key: `frame` is the attachment's
-- WorldCFrame in its twelve numbers. the next crack with the same ones lands on the same floors, so an emit and the
-- prepare before it ask with the one key
function ahead.spot(frame: { number }, rows: Rows): (string, { number })
  const numbers = table.clone(frame)
  const aim = rows.Direction

  table.move({
    rows.Radius,
    rows.Length,
    rows.StartWidth,
    rows.EndWidth,
    rows.ChunkSize,
    rows.Range,
    aim.X,
    aim.Y,
    aim.Z,
    if rows.RespectCanCollide then 1 else 0,
  }, 1, 10, #numbers + 1, numbers)

  return `{rows.Style}|{rows.Filter}|{rows.FilterTag}|{rows.CollisionGroup}`, numbers
end

-- the seed of the crack cut ahead for a place, false when one played there and none was cut, nil for a place that
-- is new
function ahead.seed(where: string): (number | false)?
  const place = places[where]

  return if place then place.seed else nil
end

-- the seed of the crack now cut ahead for a place, which its next crack by chance takes; false when none is
function ahead.note(where: string, seed: number | false)
  const place = at(where)

  place.seed = seed
  place.noted += 1
end

-- how many times a seed was noted for the place: a crack that reads it as it starts knows, as it ends, whether a
-- prepare noted one meanwhile
function ahead.noted(where: string): number
  const place = places[where]

  return if place then place.noted else 0
end

-- starts a cut for a place, made from `words`, and answers it; nil when that very cut is running, or was made and
-- the cache has let nothing go since (`lost` is `cache.lost` now), so there is nothing to do
function ahead.begin(where: string, words: string, lost: number): Cut?
  const place = at(where)
  const last = place.cut

  if last and last.words == words and (last.running or last.lost == lost) then
    return nil
  end

  const cut = { words = words, running = true, lost = lost }

  place.cut = cut

  return cut
end

-- the cut is made and kept, `lost` being `cache.lost` now
function ahead.finish(cut: Cut, lost: number)
  cut.running = false
  cut.lost = lost
end

-- a cut that ended before it was made is forgotten, so the next one asked for starts over
function ahead.cancel(where: string, cut: Cut)
  const place = places[where]

  if not cut.running then
    return
  end

  cut.running = false

  if place and place.cut == cut then
    place.cut = nil
  end
end

-- whether a cut for the place still runs: a crack emitted there waits for it, since asking the engine for the
-- same cuts beside it would only take as long again
function ahead.cutting(where: string): boolean
  const place = places[where]

  return place ~= nil and place.cut ~= nil and place.cut.running
end

-- a floor at the place the engine would not cut: the place's cracks leave it as it lies from here on
function ahead.bar(where: string, floor: any)
  const place = at(where)
  const barred = place.barred or {}

  barred[floor] = true
  place.barred = barred
end

-- the floors barred at the place, nil when none are
function ahead.barred(where: string): { [any]: true }?
  const place = places[where]

  return if place then place.barred else nil
end

function ahead.close()
  table.clear(places)
  count = 0
  clock = 0
end

return ahead
