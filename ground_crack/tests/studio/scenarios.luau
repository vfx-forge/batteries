const AssetService = game:GetService("AssetService")
const GeometryService = game:GetService("GeometryService")
const MaterialService = game:GetService("MaterialService")

const scenarios = {}

-- how far apart the cells are laid out along X, and how far out Terrain's cells lie so no other cell meets it (studs)
const SPACING = 600
const TERRAIN_AT = Vector3.new(0, 0, 4000)
-- Studio's own textures, so the harness loads nothing from the web: a grid like a baseplate's
const GRID = "rbxasset://textures/grid16.png"
const VARIANT = "GroundCrackHarnessGrid"

-- what a cell expects: "crack" plays and heals with the floors named in `hides` hidden while it plays, "refuse" warns
-- with `warns` in the warning and changes nothing, and "known" is a limit the harness only reports
export type Cell = {
  name: string,
  model: Model,
  attachment: Attachment,
  focus: Vector3,
  radius: number,
  expect: string,
  hides: { string }?,
  warns: string?,
  note: string?,
  -- how much the view away from the crack may change, as a mean in gray levels and a share of its pixels, when not
  -- the harness's own
  still: { number }?,
  -- where the floors it may hide are looked for: its own model, or the workspace for a place's own floors
  scope: Instance?,
}

const function part(model: Model, name: string, size: Vector3, frame: CFrame, props: { [string]: any }?): Part
  const p = Instance.new("Part")

  p.Name = name
  p.Anchored = true
  p.Size = size
  p.CFrame = frame
  p.Material = Enum.Material.SmoothPlastic
  p.Color = Color3.fromRGB(140, 140, 140)
  p.TopSurface = Enum.SurfaceType.Smooth
  p.BottomSurface = Enum.SurfaceType.Smooth

  for key, value in props or {} do
    (p :: any)[key] = value
  end

  p.Parent = model

  return p
end

-- a block whose top lies at `top`, centered over x, z
const function slab(model: Model, name: string, x: number, z: number, top: number, size: Vector3, props: any?): Part
  return part(model, name, size, CFrame.new(x, top - size.Y / 2, z), props)
end

const function texture(parent: Instance, face: Enum.NormalId, studs: number, transparency: number): Texture
  const t = Instance.new("Texture")

  t.Texture = GRID
  t.Face = face
  t.StudsPerTileU = studs
  t.StudsPerTileV = studs
  t.Transparency = transparency
  t.Parent = parent

  return t
end

-- a Regular MaterialVariant on Plastic whose grid repeats every 25 studs, made once
const function variant(): string
  if MaterialService:FindFirstChild(VARIANT) == nil then
    const v = Instance.new("MaterialVariant")

    v.Name = VARIANT
    v.BaseMaterial = Enum.Material.Plastic
    v.ColorMap = GRID
    v.StudsPerTile = 25
    v.MaterialPattern = Enum.MaterialPattern.Regular
    v.Parent = MaterialService
  end

  return VARIANT
end

-- the attachment a cell emits, in an invisible holder `over` studs over `at`
const function crack(model: Model, at: Vector3, attrs: { [string]: any }?): Attachment
  const holder = Instance.new("Part")

  holder.Name = "Holder"
  holder.Anchored = true
  holder.CanCollide = false
  holder.CanQuery = false
  holder.CanTouch = false
  holder.Transparency = 1
  holder.Size = Vector3.one
  holder.CFrame = CFrame.new(at + Vector3.new(0, 2, 0))
  holder.Parent = model

  const attachment = Instance.new("Attachment")

  attachment.Name = "GroundCrack"
  attachment.Parent = holder

  attachment:SetAttribute("Seed", 7)
  attachment:SetAttribute("EmitDuration", 1.6)

  for key, value in attrs or {} do
    attachment:SetAttribute(key, value)
  end

  attachment:AddTag("ForgeGroundCrack")

  return attachment
end

-- each cell's builder: given the cell's origin and its model, the attachment and what it expects
const BUILDERS: { { name: string, build: (o: Vector3, m: Model) -> any } } = {
  {
    name = "plastic",
    build = function(o, m)
      slab(m, "Floor", o.X, o.Z, 0, Vector3.new(80, 4, 80))

      return { at = o, expect = "crack", hides = { "Floor" } }
    end,
  },
  {
    name = "grid_baseplate",
    build = function(o, m)
      -- the crack off the floor's middle, toward +X +Z, where plain parts used to overlap and draw the grid twice
      const floor = slab(m, "Baseplate", o.X, o.Z, 0, Vector3.new(1024, 16, 1024), { Material = Enum.Material.Plastic })

      texture(floor, Enum.NormalId.Top, 8, 0.8)

      return { at = o + Vector3.new(130, 0, 90), expect = "crack", hides = { "Baseplate" } }
    end,
  },
  {
    name = "variant",
    build = function(o, m)
      slab(m, "Floor", o.X, o.Z, 0, Vector3.new(512, 8, 512), {
        Material = Enum.Material.Plastic,
        MaterialVariant = variant(),
        Color = Color3.fromRGB(200, 200, 200),
      })

      return { at = o + Vector3.new(37, 0, -61), expect = "crack", hides = { "Floor" } }
    end,
  },
  {
    name = "studs",
    build = function(o, m)
      slab(m, "Floor", o.X, o.Z, 0, Vector3.new(128, 4, 128), {
        Material = Enum.Material.Plastic,
        TopSurface = Enum.SurfaceType.Studs,
      })

      return { at = o + Vector3.new(10.3, 0, -7.6), expect = "crack", hides = { "Floor" } }
    end,
  },
  {
    name = "weld",
    build = function(o, m)
      slab(m, "Floor", o.X, o.Z, 0, Vector3.new(129, 4, 127), {
        Material = Enum.Material.Plastic,
        TopSurface = Enum.SurfaceType.Weld,
      })

      -- a plain part draws a weld top's far rows a hair off from the whole floor even where it lies on the pattern:
      -- 0.4 to 0.7 levels there, against 9 for one off it (measured 2026-12-07)
      return {
        at = o + Vector3.new(-3.3, 0, 4.1),
        expect = "crack",
        hides = { "Floor" },
        still = { 1, 0.05 },
        note = "a plain part draws the far rows of a weld top a hair off",
      }
    end,
  },
  {
    name = "hinge",
    build = function(o, m)
      slab(m, "Floor", o.X, o.Z, 0, Vector3.new(64, 4, 64), { TopSurface = Enum.SurfaceType.Hinge })

      return { at = o, expect = "refuse", warns = "Hinge" }
    end,
  },
  {
    name = "street",
    build = function(o, m)
      -- a road, a curb half a stud up, and grass a little over the road, each its own color and the curb a variant.
      -- smooth plastic stands in for asphalt and grass, whose grain a copy draws anew (see builtin_grain)
      slab(m, "Road", o.X - 20, o.Z, 0, Vector3.new(40, 2, 200), {
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.fromRGB(60, 60, 66),
      })
      slab(m, "Sidewalk", o.X + 6, o.Z, 0.5, Vector3.new(12, 2.5, 200), {
        Material = Enum.Material.Plastic,
        MaterialVariant = variant(),
        Color = Color3.fromRGB(190, 190, 180),
      })
      slab(m, "Grass", o.X + 42, o.Z, 0.2, Vector3.new(60, 2, 200), {
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.fromRGB(80, 140, 60),
      })

      return { at = o + Vector3.new(-2, 0, 0), radius = 16, expect = "crack", hides = { "Road", "Sidewalk", "Grass" } }
    end,
  },
  {
    name = "street_fissure",
    build = function(o, m)
      slab(m, "Road", o.X - 20, o.Z, 0, Vector3.new(40, 2, 200), {
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.fromRGB(60, 60, 66),
      })
      slab(m, "Sidewalk", o.X + 6, o.Z, 0.5, Vector3.new(12, 2.5, 200), {
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.fromRGB(190, 190, 180),
      })
      slab(m, "Grass", o.X + 42, o.Z, 0.2, Vector3.new(60, 2, 200), {
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.fromRGB(80, 140, 60),
      })

      return {
        at = o + Vector3.new(-12, 0, 0),
        center = o + Vector3.new(5, 0, 5),
        attrs = { Style = "Fissure", Direction = Vector3.new(1, 0, 0.3), Length = 36 },
        radius = 22,
        expect = "crack",
        hides = { "Road", "Sidewalk", "Grass" },
      }
    end,
  },
  {
    name = "step",
    build = function(o, m)
      slab(m, "Low", o.X - 30, o.Z, 0, Vector3.new(60, 4, 80))
      slab(m, "High", o.X + 30, o.Z, 1.5, Vector3.new(60, 5.5, 80), { Color = Color3.fromRGB(170, 120, 90) })

      return { at = o + Vector3.new(-3, 0, 0), expect = "crack", hides = { "Low", "High" } }
    end,
  },
  {
    name = "partial_overlap",
    build = function(o, m)
      slab(m, "Ground", o.X, o.Z, 0, Vector3.new(120, 4, 120), {
        Material = Enum.Material.Plastic,
        MaterialVariant = variant(),
      })
      slab(m, "Rug", o.X + 15, o.Z + 10, 0.2, Vector3.new(30, 0.4, 30), {
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.fromRGB(150, 50, 50),
      })

      return { at = o + Vector3.new(2, 0, 0), expect = "crack", hides = { "Ground", "Rug" } }
    end,
  },
  {
    name = "thin_road_on_studs",
    build = function(o, m)
      slab(m, "Baseplate", o.X, o.Z, 0, Vector3.new(256, 4, 256), {
        Material = Enum.Material.Plastic,
        TopSurface = Enum.SurfaceType.Studs,
      })
      slab(m, "Road", o.X, o.Z, 0.05, Vector3.new(40, 0.05, 200), {
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.fromRGB(60, 60, 66),
        CanCollide = false,
      })

      return { at = o, attrs = { Radius = 8 }, expect = "crack", hides = { "Road" } }
    end,
  },
  {
    name = "flush_road_on_studs",
    build = function(o, m)
      slab(m, "Baseplate", o.X, o.Z, 0, Vector3.new(256, 4, 256), {
        Material = Enum.Material.Plastic,
        TopSurface = Enum.SurfaceType.Studs,
      })
      slab(m, "Road", o.X - 20, o.Z, 0, Vector3.new(40, 2, 200), {
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.fromRGB(60, 60, 66),
      })

      return {
        at = o + Vector3.new(-3, 0, 0),
        expect = "known",
        note = "two tops in one plane fight for their pixels, and which draws can flip once both are copied",
      }
    end,
  },
  {
    name = "road_on_studs",
    build = function(o, m)
      slab(m, "Baseplate", o.X, o.Z, 0, Vector3.new(256, 4, 256), {
        Material = Enum.Material.Plastic,
        TopSurface = Enum.SurfaceType.Studs,
      })
      slab(m, "Road", o.X - 20, o.Z, 1, Vector3.new(40, 1, 200), {
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.fromRGB(60, 60, 66),
        CanCollide = false,
      })

      return { at = o + Vector3.new(-3, 1, 0), expect = "crack", hides = { "Baseplate", "Road" } }
    end,
  },
  {
    name = "meshpart",
    build = function(o, m)
      -- a box as an editable mesh, 60 by 4 by 60 studs
      const mesh = AssetService:CreateEditableMesh()
      const ids = {}

      for _, x in { -0.5, 0.5 } do
        for _, y in { -0.5, 0.5 } do
          for _, z in { -0.5, 0.5 } do
            table.insert(ids, mesh:AddVertex(Vector3.new(x, y, z)))
          end
        end
      end

      -- the corners as x, y, z bits: 1 is -x -y -z, 8 is +x +y +z
      for _, f in { { 1, 2, 4, 3 }, { 5, 7, 8, 6 }, { 1, 5, 6, 2 }, { 3, 4, 8, 7 }, { 1, 3, 7, 5 }, { 2, 6, 8, 4 } } do
        mesh:AddTriangle(ids[f[1]], ids[f[2]], ids[f[3]])
        mesh:AddTriangle(ids[f[1]], ids[f[3]], ids[f[4]])
      end

      const floor = AssetService:CreateMeshPartAsync(Content.fromObject(mesh))

      floor.Name = "Floor"
      floor.Anchored = true
      floor.Size = Vector3.new(60, 4, 60)
      floor.CFrame = CFrame.new(o.X, -2, o.Z)
      floor.Material = Enum.Material.SmoothPlastic
      floor.Color = Color3.fromRGB(150, 150, 160)
      floor.Parent = m

      return { at = o, radius = 12, expect = "crack", hides = { "Floor" } }
    end,
  },
  {
    name = "union",
    build = function(o, m)
      const a = slab(
        m,
        "A",
        o.X - 20,
        o.Z,
        0,
        Vector3.new(40, 4, 80),
        { Material = Enum.Material.Plastic, MaterialVariant = variant() }
      )
      const b = slab(
        m,
        "B",
        o.X + 20,
        o.Z,
        0,
        Vector3.new(40, 4, 80),
        { Material = Enum.Material.Plastic, MaterialVariant = variant() }
      )
      const united = GeometryService:UnionAsync(a, { b })[1]

      a:Destroy()
      b:Destroy()
      united.Name = "Floor"
      united.Parent = m

      return { at = o + Vector3.new(4, 0, 0), expect = "crack", hides = { "Floor" } }
    end,
  },
  {
    name = "rotated",
    build = function(o, m)
      part(m, "Floor", Vector3.new(200, 4, 200), CFrame.new(o.X, -2, o.Z) * CFrame.Angles(0, math.rad(30), 0), {
        Material = Enum.Material.Plastic,
        MaterialVariant = variant(),
      })

      return { at = o + Vector3.new(12, 0, 5), expect = "crack", hides = { "Floor" } }
    end,
  },
  {
    name = "sloped",
    build = function(o, m)
      -- a ramp tilted 12 degrees about Z, the crack where its top passes y 0
      part(m, "Ramp", Vector3.new(200, 4, 200), CFrame.Angles(0, 0, math.rad(12)) * CFrame.new(0, -2, 0) + o, {
        Material = Enum.Material.Plastic,
        MaterialVariant = variant(),
      })

      return { at = o + Vector3.new(0, 0, 3), expect = "crack", hides = { "Ramp" } }
    end,
  },
  {
    name = "upside_down",
    build = function(o, m)
      part(m, "Floor", Vector3.new(201, 4, 203), CFrame.new(o.X, -2, o.Z) * CFrame.Angles(math.pi, 0, 0), {
        Material = Enum.Material.Plastic,
        MaterialVariant = variant(),
      })

      return { at = o + Vector3.new(-17, 0, 23), expect = "crack", hides = { "Floor" } }
    end,
  },
  {
    name = "glass",
    build = function(o, m)
      slab(m, "Ground", o.X, o.Z, -8, Vector3.new(100, 4, 100), { Color = Color3.fromRGB(40, 40, 50) })
      slab(m, "Glass", o.X, o.Z, 0, Vector3.new(80, 2, 80), {
        Material = Enum.Material.Glass,
        Transparency = 0.5,
        Color = Color3.fromRGB(120, 180, 220),
      })

      return { at = o, expect = "crack", hides = { "Glass" } }
    end,
  },
  {
    name = "canquery_off",
    build = function(o, m)
      slab(m, "Ground", o.X, o.Z, 0, Vector3.new(120, 4, 120))
      slab(m, "Road", o.X, o.Z, 0.5, Vector3.new(40, 0.5, 120), {
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.fromRGB(60, 60, 66),
        CanQuery = false,
      })

      return {
        at = o + Vector3.new(0, 0.5, 0),
        radius = 8,
        expect = "known",
        note = "no spatial query sees a CanQuery off part, so the crack breaks the ground under it",
      }
    end,
  },
  {
    name = "decals",
    build = function(o, m)
      const floor = slab(m, "Floor", o.X, o.Z, 0, Vector3.new(60, 4, 60), {
        Material = Enum.Material.Plastic,
        Color = Color3.fromRGB(200, 200, 200),
      })
      const decal = Instance.new("Decal")

      decal.Texture = "rbxasset://textures/face.png"
      decal.Face = Enum.NormalId.Top
      decal.Parent = floor
      texture(floor, Enum.NormalId.Top, 6, 0.3)

      const side = Instance.new("Decal")

      side.Texture = "rbxasset://textures/face.png"
      side.Face = Enum.NormalId.Back
      side.Parent = floor

      return { at = o + Vector3.new(5, 0, 8), expect = "crack", hides = { "Floor" } }
    end,
  },
  {
    name = "rock_lying",
    build = function(o, m)
      slab(m, "Ground", o.X, o.Z, 0, Vector3.new(120, 4, 120))
      part(m, "Rock", Vector3.new(6, 6, 6), CFrame.new(o.X, 3, o.Z), {
        Shape = Enum.PartType.Ball,
        Material = Enum.Material.Rock,
        CanCollide = false,
      })

      return { at = o + Vector3.new(0, 6, 0), expect = "crack", hides = { "Ground" } }
    end,
  },
  {
    name = "road_on_slab",
    build = function(o, m)
      slab(m, "Ground", o.X, o.Z, 0, Vector3.new(160, 4, 160))
      slab(m, "Slab", o.X, o.Z, 2, Vector3.new(120, 2, 120), { CanCollide = false, Color = Color3.fromRGB(90, 90, 90) })
      slab(m, "Road", o.X, o.Z, 3, Vector3.new(40, 1, 120), {
        CanCollide = false,
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.fromRGB(60, 60, 66),
      })

      return { at = o + Vector3.new(0, 3, 0), attrs = { Radius = 8 }, expect = "crack", hides = { "Road" } }
    end,
  },
  {
    name = "triggers",
    build = function(o, m)
      slab(m, "Ground", o.X, o.Z, 0, Vector3.new(80, 4, 80))

      -- more than a ray once stepped past before it gave up
      for i = 1, 120 do
        part(m, `Trigger{i}`, Vector3.new(20, 0.1, 20), CFrame.new(o.X, 1 + i * 0.15, o.Z), {
          CanCollide = false,
          Transparency = 1,
        })
      end

      return { at = o + Vector3.new(0, 20, 0), attrs = { Range = 40 }, expect = "crack", hides = { "Ground" } }
    end,
  },
  {
    name = "terrain",
    build = function(o, _)
      const at = o + TERRAIN_AT

      workspace.Terrain:FillBlock(CFrame.new(at.X, -6, at.Z), Vector3.new(80, 12, 80), Enum.Material.Grass)

      return { at = at, expect = "refuse", warns = "Terrain" }
    end,
  },
  {
    name = "road_on_terrain",
    build = function(o, m)
      const at = o + TERRAIN_AT

      -- Terrain's voxel faces sit 2 studs off the multiples of 4, so this fill's top is at -2
      workspace.Terrain:FillBlock(CFrame.new(at.X, -8, at.Z), Vector3.new(120, 12, 120), Enum.Material.Grass)
      slab(m, "Road", at.X - 20, at.Z, 0.5, Vector3.new(40, 4, 120), {
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.fromRGB(60, 60, 66),
      })

      return {
        at = at + Vector3.new(-3, 0.5, 0),
        expect = "crack",
        hides = { "Road" },
        note = "the cells over Terrain stay still",
      }
    end,
  },
  {
    name = "builtin_grain",
    build = function(o, m)
      slab(m, "Floor", o.X, o.Z, 0, Vector3.new(120, 4, 120), { Material = Enum.Material.Slate })

      return {
        at = o,
        expect = "known",
        note = "a copy of a part draws a built-in material's grain anew, so a cracked Slate or Grass floor's grain changes while it plays",
      }
    end,
  },
  {
    name = "upside_down_texture",
    build = function(o, m)
      const floor = part(m, "Floor", Vector3.new(120, 4, 120), CFrame.new(o.X, -2, o.Z) * CFrame.Angles(math.pi, 0, 0))

      texture(floor, Enum.NormalId.Bottom, 8, 0.3)

      return { at = o, expect = "refuse", warns = "only a Top's" }
    end,
  },
  {
    name = "tiles",
    build = function(o, m)
      -- a fissure across a floor of 4 stud tiles, each its own part, which once read as covered and broke in patches.
      -- each tile is cut on its own, so the crack opens seconds late: 3.2 s for 35 tiles of 3 studs
      for i = -8, 8 do
        for j = -8, 8 do
          slab(m, `Tile{i}_{j}`, o.X + i * 4, o.Z + j * 4, 0, Vector3.new(4, 1, 4), {
            Color = if (i + j) % 2 == 0 then Color3.fromRGB(170, 170, 160) else Color3.fromRGB(120, 120, 115),
          })
        end
      end

      return {
        at = o + Vector3.new(-12, 0, -2),
        attrs = { Style = "Fissure", Direction = Vector3.new(1, 0, 0.2), Length = 26 },
        center = o,
        radius = 18,
        expect = "crack",
      }
    end,
  },
  {
    name = "wide_street",
    build = function(o, m)
      -- a narrow sidewalk in a wide crack, which once fell between the samples that looked for what covers it
      slab(m, "Road", o.X - 30, o.Z, 0, Vector3.new(60, 2, 300), { Color = Color3.fromRGB(60, 60, 66) })
      slab(m, "Sidewalk", o.X + 5, o.Z, 0.5, Vector3.new(10, 2.5, 300), {
        Material = Enum.Material.Plastic,
        MaterialVariant = variant(),
      })
      slab(m, "Grass", o.X + 60, o.Z, 0.2, Vector3.new(100, 2, 300), { Color = Color3.fromRGB(80, 140, 60) })

      return {
        at = o + Vector3.new(-8, 0, 0),
        attrs = { Radius = 60 },
        expect = "crack",
        hides = { "Road", "Sidewalk", "Grass" },
      }
    end,
  },
  {
    name = "props",
    build = function(o, m)
      -- a crate, a bench and a rock on the floor within the crack: each is let be, and none stops it
      slab(m, "Ground", o.X, o.Z, 0, Vector3.new(120, 4, 120), {
        Material = Enum.Material.Plastic,
        MaterialVariant = variant(),
      })
      slab(m, "Crate", o.X + 6, o.Z - 5, 2, Vector3.new(3, 2, 3), { Color = Color3.fromRGB(150, 110, 60) })
      slab(m, "Seat", o.X - 7, o.Z + 4, 1.6, Vector3.new(6, 0.3, 1.6), { Color = Color3.fromRGB(120, 80, 50) })
      slab(m, "Studded", o.X - 3, o.Z - 8, 1.2, Vector3.new(2, 1.2, 2), {
        Material = Enum.Material.Plastic,
        TopSurface = Enum.SurfaceType.Studs,
        FrontSurface = Enum.SurfaceType.Studs,
      })

      const mesh = AssetService:CreateEditableMesh()
      const base = {}

      for k = 0, 5 do
        const angle = k * math.pi / 3

        table.insert(base, mesh:AddVertex(Vector3.new(math.cos(angle) * 0.5, -0.5, math.sin(angle) * 0.5)))
      end

      const tip = mesh:AddVertex(Vector3.new(0.1, 0.5, -0.05))
      const bottom = mesh:AddVertex(Vector3.new(0, -0.5, 0))

      for k = 1, 6 do
        const nextK = k % 6 + 1

        mesh:AddTriangle(base[k], tip, base[nextK])
        mesh:AddTriangle(base[nextK], bottom, base[k])
      end

      const rock = AssetService:CreateMeshPartAsync(Content.fromObject(mesh))

      rock.Name = "Rock"
      rock.Anchored = true
      rock.Size = Vector3.new(4, 1.8, 4)
      rock.CFrame = CFrame.new(o.X + 8, 0.9, o.Z + 7)
      rock.Color = Color3.fromRGB(110, 105, 100)
      rock.Parent = m

      return { at = o, expect = "crack", hides = { "Ground" } }
    end,
  },
  {
    name = "rock_on_plank",
    build = function(o, m)
      -- a rock that cannot be cracked, on a plank lying on the ground: the plank breaks, and the ground it covers
      -- across the crack is let be
      slab(m, "Ground", o.X, o.Z, 0, Vector3.new(120, 4, 120))
      slab(m, "Plank", o.X, o.Z, 0.5, Vector3.new(60, 0.5, 60), {
        CanCollide = false,
        Color = Color3.fromRGB(150, 110, 70),
      })
      part(m, "Rock", Vector3.new(4, 4, 4), CFrame.new(o.X, 2.5, o.Z), {
        Shape = Enum.PartType.Ball,
        CanCollide = false,
      })

      return { at = o + Vector3.new(0, 4.5, 0), expect = "crack", hides = { "Plank" } }
    end,
  },
  {
    name = "curb_decal",
    build = function(o, m)
      -- a curb with a Decal on its side, which a hole through that side would leave hanging over it
      slab(m, "Road", o.X - 30, o.Z, 0, Vector3.new(60, 2, 120), { Color = Color3.fromRGB(60, 60, 66) })

      const curb = slab(m, "Curb", o.X + 30, o.Z, 1, Vector3.new(60, 3, 120), {
        Material = Enum.Material.Plastic,
        MaterialVariant = variant(),
      })
      const decal = Instance.new("Decal")

      decal.Texture = GRID
      decal.Face = Enum.NormalId.Left
      decal.Parent = curb

      return { at = o + Vector3.new(-3, 0, 0), expect = "crack", hides = { "Road", "Curb" } }
    end,
  },
  {
    name = "corner",
    build = function(o, m)
      -- near the +X +Z corner of an odd sized floor, where the plain parts end on the floor's edges
      slab(m, "Floor", o.X, o.Z, 0, Vector3.new(50.3, 4, 50.7), {
        Material = Enum.Material.Plastic,
        MaterialVariant = variant(),
      })

      return { at = o + Vector3.new(13.9, 0, 14.2), radius = 8, expect = "crack", hides = { "Floor" } }
    end,
  },
}

-- every cell, each in its own model under `parent` at its own spot along X, kept out of the workspace until it runs
function scenarios.build(parent: Instance, only: { string }?): { Cell }
  const cells = {}

  for i, builder in BUILDERS do
    if only and not table.find(only, builder.name) then
      continue
    end

    const origin = Vector3.new(i * SPACING, 0, 0)
    const model = Instance.new("Model")

    model.Name = builder.name

    const ok, spec = pcall(builder.build, origin, model)

    if not ok then
      model:Destroy()
      table.insert(
        cells,
        {
          name = builder.name,
          expect = "skip",
          note = `could not be built: {spec}`,
        } :: any
      )

      continue
    end

    const attachment = crack(model, spec.at, spec.attrs)

    model.Parent = parent

    table.insert(cells, {
      name = builder.name,
      model = model,
      attachment = attachment,
      focus = spec.center or spec.at,
      radius = spec.radius or (if spec.attrs and spec.attrs.Radius then spec.attrs.Radius else 15),
      expect = spec.expect,
      hides = spec.hides,
      warns = spec.warns,
      note = spec.note,
      still = spec.still,
    })
  end

  return cells
end

-- a cell over a spot of a place already open, for a place's own floors: an attachment `lift` studs over the ground
-- found under `at`, in a model of its own
function scenarios.spot(parent: Instance, name: string, at: Vector3, attrs: { [string]: any }?, expect: string?): Cell
  const model = Instance.new("Model")

  model.Name = name

  const attachment = crack(model, at, attrs)

  model.Parent = parent

  return {
    name = name,
    model = model,
    attachment = attachment,
    focus = at,
    radius = if attrs and attrs.Radius then attrs.Radius else 15,
    expect = expect or "crack",
    scope = workspace,
  }
end

return scenarios
