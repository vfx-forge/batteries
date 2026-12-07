const codec = require(script.Parent.codec)
const field = require(script.Parent.field)
const contour = require(script.Parent.crack.contour)
const network = require(script.Parent.crack.network)

-- a seed that grows no main crack is retried with a few others before giving up
const NETWORK_TRIES = 3

export type Job = {
  -- "shapes" for the network's main cracks and the walls' outline and mask, "field" for the glow field
  kind: string,
  seed: number,
  rays: number,
  forks: number,
  linksMin: number,
  linksMax: number,
  reachers: number,
  fray: number,
  wobble: number,
  -- how far past the network the mask reaches, in base units
  margin: number,
  spread: number,
  -- base units to studs
  k: number,
}

-- the same job grows the same network in every VM, so the shapes and the field each grow their own
const function grow(job: Job): network.Net?
  const params = {
    rays = job.rays,
    forks = job.forks,
    links = NumberRange.new(job.linksMin, job.linksMax),
    reachers = job.reachers,
    fray = job.fray,
    wobble = job.wobble,
  }

  for try = 0, NETWORK_TRIES do
    const candidate = network.generate(Random.new(job.seed + 101 * try), params)

    for _, path in candidate.paths do
      if path.kind == "main" then
        return candidate
      end
    end
  end

  return nil
end

-- one half of a crack's build for sdk.parallel: an empty buffer when the seed grows no crack
return function(job: Job): buffer
  const net = grow(job)

  if not net then
    return buffer.create(0)
  end

  if job.kind == "field" then
    return codec.writeField(field.bake(net, job.spread, job.k), field.BUFFERS)
  end

  -- the mask covers the widest window the crack can ask for
  return codec.writeShapes(net, contour.build(net, net.extent + 2 + job.margin))
end
