const network = {}

-- the network lies on the surface plane (x, y) in base units, centered on the origin, its main cracks reaching
-- about R: along the edges of a voronoi diagram, forking into the emptiest sectors, linked near the center, with
-- thin cracks that reach for a neighbor and stop short and tips frayed into hairlines
network.R = 15

const R = network.R
const W0, TIP = 2.6, 0.3
-- main cracks keep this far apart, except near the center and where a fork leaves its host
const MAIN_GAP = 1.8
-- thin cracks stay this far from anything already cracked, so they stop short instead of joining
const GAP = 1.4
const HUB = 1.6

export type Params = {
  rays: number,
  forks: number,
  links: NumberRange,
  reachers: number,
  fray: number,
  wobble: number,
}

export type Capsule = { a: Vector2, b: Vector2, wa: number, wb: number, ta: number, tb: number, kind: string }

export type Path = { kind: string, arm: boolean?, points: { Vector2 }, widths: { number }, t: { number } }

export type Net = { capsules: { Capsule }, paths: { Path }, maxT: number, extent: number }

const function smooth(x: number): number
  x = math.clamp(x, 0, 1)
  return x * x * (3 - 2 * x)
end

-- wide for about half its length, then a smooth taper to the tip
const function mainProfile(u: number, w0: number): number
  return TIP + (w0 - TIP) * (1 - smooth(u) ^ 2.2)
end

-- the voronoi diagram of the sites: vertex positions and, per vertex, its edges ({ to, e }), each edge one shared table
const function voronoi(sites: { Vector2 }): ({ Vector2 }, { { any } })
  const pts = table.clone(sites)
  const big = 1000
  table.insert(pts, Vector2.new(-big, -big))
  table.insert(pts, Vector2.new(big, -big))
  table.insert(pts, Vector2.new(0, big))
  const nSites = #sites
  const function circum(a, b, c)
    const d = 2 * (a.X * (b.Y - c.Y) + b.X * (c.Y - a.Y) + c.X * (a.Y - b.Y))
    const ux = (
      (a.X ^ 2 + a.Y ^ 2) * (b.Y - c.Y)
      + (b.X ^ 2 + b.Y ^ 2) * (c.Y - a.Y)
      + (c.X ^ 2 + c.Y ^ 2) * (a.Y - b.Y)
    ) / d
    const uy = (
      (a.X ^ 2 + a.Y ^ 2) * (c.X - b.X)
      + (b.X ^ 2 + b.Y ^ 2) * (a.X - c.X)
      + (c.X ^ 2 + c.Y ^ 2) * (b.X - a.X)
    ) / d
    const cc = Vector2.new(ux, uy)
    return cc, (a - cc).Magnitude
  end

  -- delaunay by bowyer-watson
  local tris = {}
  do
    const c, rr = circum(pts[nSites + 1], pts[nSites + 2], pts[nSites + 3])
    table.insert(tris, { nSites + 1, nSites + 2, nSites + 3, c = c, r = rr })
  end

  for i = 1, nSites do
    const p = pts[i]
    const bad, keep = {}, {}
    for _, t in tris do
      if (p - t.c).Magnitude < t.r then
        table.insert(bad, t)
      else
        table.insert(keep, t)
      end
    end

    const edgeCount = {}
    for _, t in bad do
      for k = 1, 3 do
        const a, b = t[k], t[k % 3 + 1]
        const key = math.min(a, b) * 10000 + math.max(a, b)
        edgeCount[key] = (edgeCount[key] or 0) + 1
      end
    end

    tris = keep
    for key, cnt in edgeCount do
      if cnt == 1 then
        const a, b = math.floor(key / 10000), key % 10000
        const c, rr = circum(pts[a], pts[b], p)
        table.insert(tris, { a, b, i, c = c, r = rr })
      end
    end
  end

  -- its dual
  const edgeTris = {}
  for ti, t in tris do
    for k = 1, 3 do
      const a, b = t[k], t[k % 3 + 1]
      const key = math.min(a, b) * 10000 + math.max(a, b)
      edgeTris[key] = edgeTris[key] or {}
      table.insert(edgeTris[key], ti)
    end
  end

  const vpos, adj = {}, {}
  for ti, t in tris do
    vpos[ti] = t.c
    adj[ti] = {}
  end

  for _, list in edgeTris do
    if #list == 2 then
      const a, b = list[1], list[2]
      if vpos[a].Magnitude < R * 1.6 and vpos[b].Magnitude < R * 1.6 then
        const e = { a = a, b = b }
        table.insert(adj[a], { to = b, e = e })
        table.insert(adj[b], { to = a, e = e })
      end
    end
  end

  return vpos, adj
end

function network.generate(rng: Random, params: Params): Net
  const mainCount = params.rays

  -- sites: a ring close to the center whose edges become the main cracks' roots, then rings outward
  const sites = {}
  const turn = rng:NextNumber(0, math.pi * 2)
  for i = 1, mainCount do
    const a = turn + (i - 1) / mainCount * math.pi * 2 + rng:NextNumber(-0.25, 0.25)
    table.insert(sites, Vector2.new(math.cos(a), math.sin(a)) * rng:NextNumber(1.8, 2.4))
  end

  local r = 2.2
  while r < R + 12 do
    const spacing = 3.4 + 0.22 * r
    r += spacing * 0.85
    const n = math.max(5, math.floor(2 * math.pi * r / spacing))
    const off = rng:NextNumber(0, math.pi * 2)
    for i = 1, n do
      const a = off + (i - 1) / n * math.pi * 2 + rng:NextNumber(-0.4, 0.4) * (2 * math.pi / n)
      table.insert(sites, Vector2.new(math.cos(a), math.sin(a)) * (r + rng:NextNumber(-0.3, 0.3) * spacing))
    end
  end

  const vpos, adj = voronoi(sites)

  const paths, used, mains = {}, {}, {}
  -- main cracks never meet or run alongside each other: a step may not land on another main crack or within
  -- MAIN_GAP of one, except near the center and near the point the crack leaves from
  -- the distance is to the other cracks' edges, not just their vertices: two vertices can sit far apart while the
  -- edge between them passes close
  const onMain, mainEdges = {}, {}
  const function clear(v, from)
    if onMain[v] then
      return false
    end

    const p = vpos[v]
    -- the center is free for all: more rays than six need more room there before they can keep apart
    if p.Magnitude < 3 + math.max(0, mainCount - 6) * 0.9 then
      return true
    end

    const origin = vpos[from]
    for _, e in mainEdges do
      -- the crack it leaves from may stay close near the point it leaves at; every other crack may not
      if (e[1] - origin).Magnitude < 2.5 or (e[2] - origin).Magnitude < 2.5 then
        continue
      end

      const ab = e[2] - e[1]
      const t = math.clamp((p - e[1]):Dot(ab) / math.max(ab:Dot(ab), 1e-9), 0, 1)
      if (p - (e[1] + ab * t)).Magnitude < MAIN_GAP then
        return false
      end
    end

    return true
  end

  const function pickNext(cur, dir, spread, from)
    local best, bs = nil, -math.huge
    for _, n in adj[cur] do
      if not used[n.e] and clear(n.to, from) then
        const s = (vpos[n.to] - vpos[cur]).Unit:Dot(dir) + rng:NextNumber(-spread, spread)
        if s > bs then
          best, bs = n, s
        end
      end
    end

    return best, bs
  end

  -- a main crack holds its own heading (aim) as much as the outward one, and the last step's, so it bends rather
  -- than zigzags and the tips don't all swing one way
  const function walkMain(from, first, reach, aim)
    const verts = { from, first.to }
    used[first.e] = true
    local cur = first.to
    while vpos[cur].Magnitude < reach do
      const last = (vpos[cur] - vpos[verts[#verts - 1]]).Unit
      const n, s = pickNext(cur, (vpos[cur].Unit + aim + last * 0.8).Unit, 0.2, from)
      if not n or s < 0.1 then
        break
      end

      used[n.e] = true
      cur = n.to
      table.insert(verts, cur)
    end

    for k, v in verts do
      onMain[v] = true
      if k > 1 then
        table.insert(mainEdges, { vpos[verts[k - 1]], vpos[v] })
      end
    end

    return verts
  end

  -- the hub: the edges right at the center, as wide as a main crack's root
  const hub = {}
  for vi, p in vpos do
    if p.Magnitude < HUB then
      hub[vi] = true
    end
  end

  for vi in hub do
    for _, n in adj[vi] do
      if hub[n.to] then
        used[n.e] = true
        table.insert(paths, { verts = { vi, n.to }, w0 = W0, w1 = W0, kind = "hub" })
      end
    end
  end

  -- one main crack per evenly spaced direction: for each, the hub exit closest to it, each exit used once, so no
  -- sector is left empty and no two run side by side
  const starts = {}
  for vi in hub do
    for _, n in adj[vi] do
      if not hub[n.to] then
        table.insert(starts, { from = vi, n = n, angle = math.atan2(vpos[n.to].Y, vpos[n.to].X) })
      end
    end
  end

  table.sort(starts, function(a, b)
    return a.angle < b.angle
  end)

  -- each is walked as soon as it is chosen, and an exit whose first edge already runs into a main crack is passed
  -- over: the first edge out of the hub can be long
  const taken = {}
  for k = 1, mainCount do
    const want = turn + (k - 0.5) / mainCount * math.pi * 2
    local best, bd = nil, math.huge
    for i, s in starts do
      if not taken[i] and not used[s.n.e] and clear(s.n.to, s.from) then
        const d = math.abs((s.angle - want + math.pi) % (2 * math.pi) - math.pi)
        if d < bd then
          best, bd = i, d
        end
      end
    end

    if best and bd < 1.6 * math.pi / mainCount then
      taken[best] = true
      local s = starts[best]
      const verts = walkMain(s.from, s.n, R * rng:NextNumber(0.85, 1.0), Vector2.new(math.cos(want), math.sin(want)))
      const p = { verts = verts, w0 = W0, w1 = TIP, kind = "main" }
      table.insert(paths, p)
      table.insert(mains, p)
    end
  end

  const roots = table.clone(mains)

  -- the gap after each root, counter-clockwise to the next root's tip; forks and reachers go where it is widest
  const function angleOf(v)
    return math.atan2(vpos[v].Y, vpos[v].X)
  end

  const gapAfter = {}
  for i, m in roots do
    const nb = roots[i % #roots + 1]
    gapAfter[i] = (angleOf(nb.verts[#nb.verts]) - angleOf(m.verts[#m.verts])) % (2 * math.pi)
  end

  -- a Y fork from the host's middle into one side (+1 counter-clockwise, -1 clockwise); the arm leaves its host at
  -- 30 degrees or more, or the two run side by side as a bundle
  const function fork(m, sign)
    if #m.verts < 4 then
      return false
    end

    const ks = {}
    for k = 2, #m.verts - 1 do
      const u = (k - 1) / (#m.verts - 1)
      if u >= 0.3 and u <= 0.6 then
        table.insert(ks, k)
      end
    end

    while #ks > 0 do
      const k = table.remove(ks, rng:NextInteger(1, #ks))
      const cur = m.verts[k]
      const hostDir = (vpos[m.verts[k + 1]] - vpos[cur]).Unit
      local n, s = nil, -math.huge
      for _, cand in adj[cur] do
        if not used[cand.e] and clear(cand.to, cur) then
          const d = (vpos[cand.to] - vpos[cur]).Unit
          const cross = hostDir.X * d.Y - hostDir.Y * d.X
          const score = d:Dot(vpos[cur].Unit)
          if d:Dot(hostDir) < math.cos(math.rad(30)) and cross * sign > 0 and score > s then
            n, s = cand, score
          end
        end
      end

      if n and s > 0 then
        const a = math.atan2(hostDir.Y, hostDir.X) + sign * math.rad(35)
        const verts = walkMain(cur, n, R * rng:NextNumber(0.75, 0.9), Vector2.new(math.cos(a), math.sin(a)))
        const hostW = mainProfile((k - 1) / (#m.verts - 1), W0)
        const p = { verts = verts, w0 = hostW * 0.6, w1 = TIP, kind = "main", arm = true }
        table.insert(paths, p)
        table.insert(mains, p)
        return true
      end
    end

    return false
  end

  -- the widest gaps fork first, each from whichever side of the gap has not forked yet
  const order = {}
  for i in roots do
    table.insert(order, i)
  end

  table.sort(order, function(a, b)
    return gapAfter[a] > gapAfter[b]
  end)

  const forkCount = math.floor(params.forks * #roots)
  local forked, forks = {}, 0
  for _, i in order do
    if forks >= forkCount then
      break
    end

    const j = i % #roots + 1
    const tries = if rng:NextNumber() < 0.5 then { { i, 1 }, { j, -1 } } else { { j, -1 }, { i, 1 } }
    for _, t in tries do
      if not forked[t[1]] and fork(roots[t[1]], t[2]) then
        forked[t[1]] = true
        forks += 1
        break
      end
    end
  end

  -- everything after the main cracks stays clear of what is already cracked
  const occupied, occupiedList = {}, {}
  const function occupy(v)
    if not occupied[v] then
      occupied[v] = true
      table.insert(occupiedList, v)
    end
  end

  for _, p in paths do
    for _, v in p.verts do
      occupy(v)
    end
  end

  const function free(v, from)
    if occupied[v] then
      return false
    end

    for _, o in occupiedList do
      if o ~= from and (vpos[o] - vpos[v]).Magnitude < GAP then
        return false
      end
    end

    return true
  end

  -- minDot: how far a step may turn from the heading; the first heading is kept, so a thin crack bends with the
  -- lattice but never curls away from it
  const function thin(from, dir, w0, w1, edges, kind, spread, minDot)
    minDot = minDot or -0.1
    const verts = { from }
    local cur = from
    const aim = dir
    for _ = 1, edges do
      local best, bs = nil, -math.huge
      for _, n in adj[cur] do
        const along = (vpos[n.to] - vpos[cur]).Unit:Dot(dir)
        if not used[n.e] and along >= minDot and free(n.to, cur) then
          const s = along + rng:NextNumber(-spread, spread)
          if s > bs then
            best, bs = n, s
          end
        end
      end

      if not best then
        break
      end

      used[best.e] = true
      cur = best.to
      table.insert(verts, cur)
      dir = (aim + (vpos[cur] - vpos[verts[#verts - 1]]).Unit).Unit
    end

    if #verts > 1 then
      table.insert(paths, { verts = verts, w0 = w0, w1 = w1, kind = kind })
      for _, v in verts do
        occupy(v)
      end
    end

    return verts
  end

  -- links: just out of the center glow, a main crack is joined to another by a short crack, closing a small plate
  const onCrack = {}
  for ci, m in mains do
    for _, v in m.verts do
      onCrack[v] = onCrack[v] or ci
    end
  end

  const function inBand(v)
    const d = vpos[v].Magnitude
    return d >= 3 and d <= 9
  end

  const pairOrder = {}
  for i in roots do
    table.insert(pairOrder, rng:NextInteger(1, #pairOrder + 1), i)
  end

  const linkTarget = rng:NextInteger(math.round(params.links.Min), math.round(params.links.Max))
  local links = 0
  for _, i in pairOrder do
    if links >= linkTarget then
      break
    end

    -- breadth first from root i's band to another main crack's band, at most 4 edges, through vertices nothing
    -- else uses
    const queue, prev, seen = {}, {}, {}
    for _, v in roots[i].verts do
      if inBand(v) then
        table.insert(queue, { v = v, depth = 0 })
        seen[v] = true
      end
    end

    local found
    local head = 1
    while head <= #queue and not found do
      const q = queue[head]
      head += 1
      for _, n in adj[q.v] do
        if not used[n.e] and not seen[n.to] then
          const at = onCrack[n.to]
          if at and at ~= i and inBand(n.to) and q.depth >= 1 then
            prev[n.to] = { v = q.v, e = n.e }
            found = n.to
            break
          elseif not occupied[n.to] and q.depth + 1 < 4 then
            seen[n.to] = true
            prev[n.to] = { v = q.v, e = n.e }
            table.insert(queue, { v = n.to, depth = q.depth + 1 })
          end
        end
      end
    end

    if found then
      const verts = { found }
      local v = found
      while prev[v] do
        used[prev[v].e] = true
        v = prev[v].v
        table.insert(verts, 1, v)
      end

      table.insert(paths, { verts = verts, w0 = 0.55, w1 = 0.55, kind = "link" })
      for _, lv in verts do
        occupy(lv)
      end

      links += 1
    end
  end

  -- reachers: from the middle of a main crack, a thin crack heads for the neighbor across the wider gap and stops
  -- short; a main vertex's one free edge points either way, so every vertex in the middle stretch is tried
  for i, m in roots do
    const before = (i - 2) % #roots + 1
    const nbr = if gapAfter[i] >= gapAfter[before] then roots[i % #roots + 1] else roots[before]
    if rng:NextNumber() < params.reachers then
      const candidates = {}
      for k = 2, #m.verts - 1 do
        const u = (k - 1) / (#m.verts - 1)
        if u >= 0.35 and u <= 0.85 then
          table.insert(candidates, k)
        end
      end

      while #candidates > 0 do
        const k = table.remove(candidates, rng:NextInteger(1, #candidates))
        const from = m.verts[k]
        const toward = vpos[nbr.verts[math.min(#nbr.verts, k)]]
        if #thin(from, (toward - vpos[from]).Unit, 0.32, 0.08, 2, "reach", 0.15) > 1 then
          break
        end
      end
    end
  end

  -- tails: a root's tip frays into `fray` thin cracks, an arm's into one fewer (at least one); each ends in a
  -- hairline outward. tails split around the outward direction, not the tip's last edge, so they fan out evenly
  const function hair(verts)
    if #verts < 2 then
      return
    end

    const last = verts[#verts]
    const dir = (vpos[last] - vpos[verts[#verts - 1]]).Unit
    thin(last, (dir + vpos[last].Unit).Unit, 0.09, 0.03, rng:NextInteger(1, 2), "hair", 0.25, 0.6)
  end

  -- a tail keeps close to its heading; only when the lattice offers nothing that straight does it turn more
  const function tail(tipV, d)
    local verts = thin(tipV, d, TIP * 0.8, 0.09, 2, "tail", 0.3, 0.55)
    if #verts < 2 then
      verts = thin(tipV, d, TIP * 0.8, 0.09, 2, "tail", 0.3, 0.15)
    end

    if #verts < 2 then
      -- no room for a tail: the tip still ends in a hairline rather than bare
      thin(tipV, d, 0.14, 0.03, 1, "hair", 0.25, 0.15)
      return
    end

    hair(verts)
  end

  const fray = math.max(0, math.round(params.fray))
  for _, m in mains do
    const count = if m.arm then (if fray > 0 then math.max(1, fray - 1) else 0) else fray
    const tipV = m.verts[#m.verts]
    const dir = (vpos[tipV] - vpos[m.verts[#m.verts - 1]]).Unit
    const base = (dir + vpos[tipV].Unit).Unit
    const side = Vector2.new(-base.Y, base.X)
    if count == 1 then
      tail(tipV, (base + side * rng:NextNumber(-0.4, 0.4)).Unit)
    elseif count >= 2 then
      -- the two side tails alternate which goes first, so a blocked side never biases one way; any more go
      -- between them
      const first = if rng:NextNumber() < 0.5 then 1 else -1
      for _, sgn in { first, -first } do
        tail(tipV, (base + side * sgn * rng:NextNumber(0.4, 0.6)).Unit)
      end

      for extra = 1, count - 2 do
        tail(tipV, (base + side * (extra / (count - 1) * 1.2 - 0.6)).Unit)
      end
    end
  end

  -- reveal time along the network: main cracks from 0 at the hub, everything else from the vertex it grew out of,
  -- a link from its earlier end
  const vt = {}
  const function edgeLengths(p)
    local total, lens = 0, {}
    for k = 1, #p.verts - 1 do
      lens[k] = (vpos[p.verts[k + 1]] - vpos[p.verts[k]]).Magnitude
      total += lens[k]
    end

    return total, lens
  end

  for _, p in paths do
    local start
    if p.kind == "hub" or (p.kind == "main" and not p.arm) then
      start = 0
    elseif p.kind == "link" then
      start = math.min(vt[p.verts[1]] or 0, vt[p.verts[#p.verts]] or 0)
    else
      start = vt[p.verts[1]] or 0
    end

    const _, lens = edgeLengths(p)
    local s = start
    vt[p.verts[1]] = vt[p.verts[1]] or s
    for k = 1, #p.verts - 1 do
      s += lens[k]
      vt[p.verts[k + 1]] = vt[p.verts[k + 1]] or s
    end

    p.t0 = start
  end

  -- paths to samples: gentle bends inside each edge, width smooth over the path's length
  const out: { Path } = {}
  const capsules: { Capsule } = {}
  local maxT, extent = 0, 0
  for _, p in paths do
    const total, lens = edgeLengths(p)
    const pseed = rng:NextNumber(0, 1000)
    const path: Path = { kind = p.kind, arm = p.arm, points = {}, widths = {}, t = {} }
    local s0 = 0
    for k = 1, #p.verts - 1 do
      const a, b = vpos[p.verts[k]], vpos[p.verts[k + 1]]
      const len = lens[k]
      const nrm = Vector2.new(-(b - a).Y, (b - a).X) / math.max(len, 1e-6)
      const bendAmp = (if p.kind == "main" or p.kind == "hub" then 0.12 else 0.2) * params.wobble
      const steps = math.max(2, math.ceil(len / 0.5))
      for j = (k == 1 and 0 or 1), steps do
        const t = j / steps
        const s = s0 + t * len
        const u = s / math.max(total, 1e-6)
        const pos = a:Lerp(b, t) + nrm * bendAmp * len * math.noise(t * 1.6, pseed + k, 0.37) * math.sin(t * math.pi)
        local w
        if p.kind == "main" then
          w = mainProfile(u, p.w0) * (1 + 0.22 * math.noise(s * 0.3, pseed, 0.37))
        elseif p.kind == "hub" then
          w = p.w0
        elseif p.kind == "tail" or p.kind == "reach" or p.kind == "hair" then
          w = p.w1 + (p.w0 - p.w1) * (1 - u) ^ 1.4
        else
          w = p.w0 * (0.7 + 0.3 * math.sin(u * math.pi))
        end

        table.insert(path.points, pos)
        table.insert(path.widths, w)
        table.insert(path.t, p.t0 + s)
        maxT = math.max(maxT, p.t0 + s)
        extent = math.max(extent, math.abs(pos.X), math.abs(pos.Y))
      end

      s0 += len
    end

    for i = 1, #path.points - 1 do
      table.insert(capsules, {
        a = path.points[i],
        b = path.points[i + 1],
        wa = path.widths[i],
        wb = path.widths[i + 1],
        ta = path.t[i],
        tb = path.t[i + 1],
        kind = path.kind,
      })
    end

    table.insert(out, path)
  end

  return { capsules = capsules, paths = out, maxT = maxT, extent = extent }
end

return network
