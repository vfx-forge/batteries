const look = {}

const function copyOf<T>(instance: T & Instance): T
  const was = instance.Archivable

  instance.Archivable = true

  const copy = instance:Clone()

  instance.Archivable = was

  return copy
end

-- the floor's surface on a chunk cut from it
function look.dress(chunk: BasePart, floor: BasePart)
  chunk.Material = floor.Material
  chunk.MaterialVariant = floor.MaterialVariant
  chunk.Color = floor.Color
  chunk.Reflectance = floor.Reflectance
  chunk.Transparency = floor.Transparency
  chunk.CastShadow = floor.CastShadow

  for _, child in floor:GetChildren() do
    if child:IsA("SurfaceAppearance") then
      copyOf(child).Parent = chunk
    end
  end
end

-- the floor's top Textures, and its top Decals as the Textures that draw the same on a Part's top: one tile the size
-- of the top (measured 2026-12-02). a union, a mesh and a hole draw no Decals, so every copy carries these
function look.topTextures(floor: BasePart): { Texture }
  const out = {}

  for _, child in floor:GetChildren() do
    if not child:IsA("Decal") or child.Face ~= Enum.NormalId.Top then
      continue
    end

    if child:IsA("Texture") then
      table.insert(out, copyOf(child))

      continue
    end

    const texture = Instance.new("Texture")

    texture.Name = child.Name
    texture.TextureContent = child.TextureContent
    texture.Color3 = child.Color3
    texture.Transparency = child.Transparency
    texture.ZIndex = child.ZIndex
    texture.Face = Enum.NormalId.Top
    texture.StudsPerTileU = floor.Size.X
    texture.StudsPerTileV = floor.Size.Z
    table.insert(out, texture)
  end

  for _, texture in out do
    texture.LocalTransparencyModifier = 0
  end

  return out
end

-- the floor's top Textures on `to`, turned as the floor is with its top within the floor's, whose pattern starts
-- at `corner` in the floor's space: a Part's top starts at its +X, +Z corner, a union's or a mesh's (one whose faces
-- span its bounds) at its center. each is moved on by how far that lies in from the floor's corner (measured
-- 2026-12-02)
function look.carry(floor: BasePart, to: BasePart, corner: Vector3)
  const half = floor.Size / 2

  for _, texture in look.topTextures(floor) do
    texture.OffsetStudsU += half.X - corner.X
    texture.OffsetStudsV += half.Z - corner.Z
    texture.Parent = to
  end
end

return look
