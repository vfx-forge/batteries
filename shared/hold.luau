const hold = {}

-- one copy of an effect on one instance, kept up by every emit and loop that reaches the instance: each one holding
-- it is a check answering whether it still does. the copy fades in while any does (and always up to its peak once),
-- and fades out once none does
export type Record = {
  holders: { [any]: () -> boolean },
  level: number,
  peaked: boolean,
  kicked: boolean,
  gone: boolean,
  -- the check of the loop holding the copy, while one does
  loop: (() -> boolean)?,
  -- the rows of the latest emit that reached the copy, for it to play from now on
  fresh: any,
}

-- how often a tick waiting on its loop looks again (seconds)
const WATCH = 0.25

function hold.new(): Record
  return { holders = {}, level = 0, peaked = false, kicked = false, gone = false, loop = nil, fresh = nil }
end

function hold.add(record: Record, key: any, holding: () -> boolean)
  record.holders[key] = holding
end

function hold.remove(record: Record, key: any)
  record.holders[key] = nil
end

function hold.holding(record: Record): boolean
  if record.gone then
    return false
  end

  for _, holding in record.holders do
    if holding() then
      return true
    end
  end

  return false
end

-- an emit reached the copy: it climbs to its peak again before it lets go, so a retrigger during its fade brings it
-- back up rather than starting a second copy
function hold.kick(record: Record)
  if not record.gone then
    record.kicked = true
  end
end

-- what the copy plays on is gone: it fades out, and nothing brings it back
function hold.drop(record: Record)
  record.gone = true
  record.kicked = false
end

-- the copy's strength after `dt` more seconds: up at 1 / fadeIn a second, down at 1 / fadeOut
function hold.step(record: Record, dt: number, fadeIn: number, fadeOut: number): number
  if record.kicked then
    record.kicked = false
    record.peaked = false
  end

  if not record.gone and (not record.peaked or hold.holding(record)) then
    record.level = if fadeIn > 0 then math.min(record.level + dt / fadeIn, 1) else 1

    if record.level >= 1 then
      record.peaked = true
    end
  else
    record.level = if fadeOut > 0 then math.max(record.level - dt / fadeOut, 0) else 0
  end

  return record.level
end

-- faded out with nothing left to bring it back
function hold.done(record: Record): boolean
  return record.level <= 0 and not record.kicked and (record.gone or record.peaked) and not hold.holding(record)
end

-- whether a loop is holding the copy now
function hold.looped(record: Record?): boolean
  return record ~= nil and record.loop ~= nil and record.loop()
end

-- the instance's copy, unless it has none or the one it has is going
function hold.current(records: { [Instance]: Record }, ref: Instance): Record?
  const record = records[ref]

  return if record ~= nil and not record.gone then record else nil
end

-- the copy taken off the instance, so an emit from here on starts a new one
function hold.finish(records: { [Instance]: Record }, ref: Instance, record: Record)
  if records[ref] == record then
    records[ref] = nil
  end
end

const function always(): boolean
  return true
end

-- the tick's loop holds the copy from here on, for as long as the tick plays
const function watch(sdk: any, ctx: any, record: Record): () -> boolean
  const function check(): boolean
    return sdk.looping(ctx)
  end

  record.loop = check
  hold.add(record, ctx, check)
  sdk.hold(ctx, function()
    hold.remove(record, ctx)

    if record.loop == check then
      record.loop = nil
    end
  end)

  return check
end

const function start(sdk: any, ctx: any, records: { [Instance]: Record }): Record
  const ref = ctx.ref
  const record = hold.new()

  records[ref] = record
  sdk.hold(ctx, function()
    hold.finish(records, ref, record)
  end)

  return record
end

-- this emit's part in the instance's one copy. answers the record when this emit plays the copy itself, or nil once
-- the copy another emit plays has taken this one in (after it has held the copy as long as it should). a tick of a
-- loop holds the copy while the loop ticks, a plain emit for its Duration
function hold.enter(sdk: any, ctx: any, records: { [Instance]: Record }, attrs: any): Record?
  const ref = ctx.ref
  local record = hold.current(records, ref)

  if ctx.constant then
    if record then
      if hold.looped(record) then
        return nil
      end

      -- Enabled switched back on during the fade, or switched on over a Duration emit
      const check = watch(sdk, ctx, record)

      while records[ref] == record and check() do
        sdk.wait(ctx, WATCH)
      end

      return nil
    end

    record = start(sdk, ctx, records)
    watch(sdk, ctx, record)

    if attrs.EmitDelay > 0 then
      sdk.wait(ctx, attrs.EmitDelay)
    end

    return record
  end

  -- a plain emit of an instance its loop plays leaves it to the loop, as a built-in's does
  if attrs.Enabled and attrs.EmitDuration <= 0 and hold.looped(record) then
    return nil
  end

  if attrs.EmitDelay > 0 then
    sdk.wait(ctx, attrs.EmitDelay)
  end

  record = hold.current(records, ref)

  if record then
    const joined = record

    hold.kick(joined)
    joined.fresh = attrs

    if attrs.EmitDuration > 0 then
      hold.add(joined, ctx, always)
      sdk.hold(ctx, function()
        hold.remove(joined, ctx)
      end)
      sdk.wait(ctx, attrs.EmitDuration)
    end

    return nil
  end

  const made = start(sdk, ctx, records)

  if attrs.EmitDuration > 0 then
    const join = sdk.join(ctx)

    hold.add(made, join, always)
    sdk.spawn(join, function()
      sdk.wait(ctx, attrs.EmitDuration)
      hold.remove(made, join)
    end)
  end

  return made
end

return hold
