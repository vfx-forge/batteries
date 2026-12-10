const cache = {}

-- how many parts are kept at most: a crack on one floor keeps about 50, on a floor of tiles about 150
const KEPT = 800

type Entry = { parts: { BasePart }, tags: { number }?, used: number }

const entries: { [string]: Entry } = {}
local count = 0
local clock = 0
-- how many cuts were let go for room or at a close, ever
local lost = 0

-- what a cut of `part` reads of it, as words, with its numbers added to `numbers`: a part that has moved, grown or
-- changed its look is another part to cut
function cache.sign(part: BasePart, numbers: { number }): string
  const color = part.Color
  const size = part.Size

  table.move({ part.CFrame:GetComponents() }, 1, 12, #numbers + 1, numbers)
  table.move(
    { size.X, size.Y, size.Z, color.R, color.G, color.B, part.Transparency, part.Reflectance },
    1,
    8,
    #numbers + 1,
    numbers
  )

  local shape = ""

  if part:IsA("Part") then
    shape = part.Shape.Name
  elseif part:IsA("MeshPart") then
    shape = `{part.MeshId}|{part.TextureID}`
  elseif part:IsA("PartOperation") then
    shape = tostring(part.UsePartColor)
  end

  return `{part.ClassName}|{part.Material.Name}|{part.MaterialVariant}|{shape}`
end

-- the key a cut made from these words and numbers is kept under: the numbers bit for bit, so only the very same
-- cut answers to it
function cache.key(words: string, numbers: { number }): string
  const packed = buffer.create(8 * #numbers)

  for i, number in numbers do
    buffer.writef64(packed, 8 * (i - 1), number)
  end

  return `{words}|{buffer.tostring(packed)}`
end

const function drop(key: string)
  const entry = entries[key]

  entries[key] = nil
  count -= #entry.parts

  for _, part in entry.parts do
    part:Destroy()
  end
end

-- copies of the parts kept under `key`, as the engine made them, and their tags; nil when none are
function cache.take(key: string): ({ BasePart }?, { number }?)
  const entry = entries[key]

  if entry == nil then
    return nil, nil
  end

  clock += 1
  entry.used = clock

  const parts = table.create(#entry.parts)

  for i, part in entry.parts do
    parts[i] = part:Clone()
  end

  return parts, entry.tags
end

-- keeps copies of `parts`, the engine's answer to a cut, under `key`, with a number for each as its `tags`. the
-- cuts asked for longest ago go as the parts kept pass KEPT
function cache.keep(key: string, parts: { BasePart }, tags: { number }?)
  if entries[key] then
    drop(key)
  end

  const copies = table.create(#parts)

  for i, part in parts do
    copies[i] = part:Clone()
  end

  clock += 1
  entries[key] = { parts = copies, tags = tags, used = clock }
  count += #copies

  while count > KEPT do
    local oldest: string? = nil

    for name, entry in entries do
      if name ~= key and (oldest == nil or entry.used < entries[oldest].used) then
        oldest = name
      end
    end

    if oldest == nil then
      break
    end

    drop(oldest)
    lost += 1
  end
end

-- a count that grows whenever a cut is let go before its key is kept again: what was kept when it last read some
-- number is all still kept while it reads the same
function cache.lost(): number
  return lost
end

function cache.close()
  for key in entries do
    drop(key)
    lost += 1
  end
end

return cache
