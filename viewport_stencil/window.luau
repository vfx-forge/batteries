local _ = [[
The regions of this file marked as adapted are adapted from ViewportStencil by
Aziorux (Sebas_Devv), https://github.com/sebasvcx/ViewportStencil, itself based
on rbx-viewport-window by EgoMoose, https://github.com/EgoMoose/rbx-viewport-window,
both under the MIT License. That code, as its authors released it, stays under
the MIT License; the changes to it and the rest of this file are under the
VFX Forge Effects License 1.0, as the Viewport Stencil's init.luau says.

Copyright (c) 2026 Aziorux (Sebas_Devv)
Copyright (c) 2025 EgoMoose

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
]]

const window = {}

const MAX_DISTANCE = 1000
-- begin adapted from ViewportStencil and rbx-viewport-window (MIT, see the notice above)
const MIN_FOV = 1
const MAX_FOV = 120
const MAX_FOV_RAD = math.rad(MAX_FOV)
const TAN_HALF_MAX_FOV = math.tan(MAX_FOV_RAD / 2)

-- the basis of a part's top face in surfacegui canvas space
const BACK = -Vector3.FromNormalId(Enum.NormalId.Top)
const RIGHT = CFrame.fromAxisAngle(Vector3.new(BACK.Y, 0, 0), math.pi / 2) * BACK
const TOP = BACK:Cross(RIGHT).Unit
const SURFACE_ROTATION = CFrame.fromMatrix(Vector3.zero, RIGHT, TOP, BACK)
-- end adapted from ViewportStencil and rbx-viewport-window

export type Window = {
  part: Part,
  surfaceGui: SurfaceGui,
  viewport: ViewportFrame,
  camera: Camera,
  -- half the part's height: how far the window floats over the surface
  lift: number,
  hidden: boolean,
  dirty: boolean,
  visible: boolean,
  canvasHeight: number,
  lastCFrame: CFrame?,
  lastViewportSize: Vector2?,
  lastFieldOfView: number?,
  surfaceCFrame: CFrame,
  surfaceSize: Vector2,
  viewRotation: CFrame,
  center: Vector3,
  radius: number,
}

-- the part, the surfacegui, its viewportframe and camera, parented to `holder` and `guiRoot`; hidden until the
-- first render that sees it
function window.new(holder: Instance, guiRoot: Instance, lift: number): Window
  const part = Instance.new("Part")

  part.Name = "ViewportStencil"
  part.Archivable = false
  part.Locked = true
  part.Anchored = true
  part.CanCollide = false
  part.CanQuery = false
  part.CanTouch = false
  part.CastShadow = false
  part.Transparency = 1

  -- a viewportframe renders only from a surfacegui under the gui root with an adornee, not one inside the part
  -- (measured in studio's editor, 2026-10-05)
  const surfaceGui = Instance.new("SurfaceGui")

  surfaceGui.Name = "ViewportStencil"
  surfaceGui.Face = Enum.NormalId.Top
  surfaceGui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
  surfaceGui.ClipsDescendants = true
  surfaceGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
  surfaceGui.ResetOnSpawn = false
  -- distance culling happens in render
  surfaceGui.MaxDistance = 0
  surfaceGui.Enabled = false
  surfaceGui.Adornee = part

  const viewport = Instance.new("ViewportFrame")

  viewport.AnchorPoint = Vector2.new(0.5, 0.5)
  viewport.Position = UDim2.fromScale(0.5, 0.5)
  viewport.Size = UDim2.fromScale(1, 1)
  viewport.BackgroundTransparency = 1
  viewport.Parent = surfaceGui

  const camera = Instance.new("Camera")

  camera.Parent = viewport
  viewport.CurrentCamera = camera
  part.Parent = holder
  surfaceGui.Parent = guiRoot

  return {
    part = part,
    surfaceGui = surfaceGui,
    viewport = viewport,
    camera = camera,
    lift = lift,
    hidden = false,
    dirty = true,
    visible = false,
    canvasHeight = -1,
    lastCFrame = nil,
    lastViewportSize = nil,
    lastFieldOfView = nil,
    surfaceCFrame = CFrame.identity,
    surfaceSize = Vector2.one,
    viewRotation = CFrame.identity,
    center = Vector3.zero,
    radius = 0,
  }
end

-- the window over `size` studs of the surface at `cframe`, its up vector out of the surface
function window.place(self: Window, cframe: CFrame, size: Vector2)
  const part = self.part

  part.Size = Vector3.new(size.X, self.lift * 2, size.Y)
  part.CFrame = cframe

  const partSize = part.Size

  -- begin adapted from ViewportStencil and rbx-viewport-window (MIT, see the notice above)
  self.surfaceCFrame = part.CFrame * CFrame.new(-BACK * partSize / 2) * SURFACE_ROTATION
  self.surfaceSize = Vector2.new((partSize * RIGHT).Magnitude, (partSize * TOP).Magnitude)
  self.viewRotation = self.surfaceCFrame.Rotation * CFrame.Angles(0, math.pi, 0)
  -- end adapted from ViewportStencil and rbx-viewport-window
  self.center = self.surfaceCFrame.Position
  self.radius = self.surfaceSize.Magnitude / 2
  self.canvasHeight = -1
  self.dirty = true
end

-- begin adapted from ViewportStencil and rbx-viewport-window (MIT, see the notice above)
-- for a camera at `position`: its offset over the surface in surface sizes (0, 0 the center), the viewport's size
-- in surface sizes, the viewport camera's field of view in degrees, the x and y scale of its cframe, and the
-- distance to the surface plane, 0 or less behind it
const function solve(self: Window, position: Vector3): (number, number, number, number, number, number)
  const relative = self.surfaceCFrame:PointToObjectSpace(position)
  const offsetX = relative.X / self.surfaceSize.X
  const offsetY = relative.Y / self.surfaceSize.Y
  const distance = -relative.Z
  -- centered under the camera, the viewport has to reach |offset| + 0.5 on each side to cover the surface;
  -- sqrt(x^2 + y^2) would never go below sqrt(2) and waste about half the pixels
  const scale = 1 + 2 * math.max(math.abs(offsetX), math.abs(offsetY))
  const halfHeight = self.surfaceSize.Y / 2
  const fov = 2 * math.atan2(halfHeight, distance)

  -- past the max fov, it stays clamped and the image shrinks instead
  if fov > MAX_FOV_RAD then
    return offsetX, offsetY, scale, MAX_FOV, distance * TAN_HALF_MAX_FOV / halfHeight / scale, distance
  end

  return offsetX, offsetY, scale, math.max(math.deg(fov), MIN_FOV), 1 / scale, distance
end
-- end adapted from ViewportStencil and rbx-viewport-window

-- the bounding sphere against the max distance and the camera frustum
const function inView(self: Window, cameraCFrame: CFrame, tanX: number, tanY: number): boolean
  const center = cameraCFrame:PointToObjectSpace(self.center)
  const radius = self.radius

  if center.Magnitude - radius > MAX_DISTANCE then
    return false
  end

  -- radius times sec(half fov) turns "radius away from the side plane" into an offset along x and y
  const depth = -center.Z

  return depth > -radius
    and math.abs(center.X) <= depth * tanX + radius * math.sqrt(1 + tanX * tanX)
    and math.abs(center.Y) <= depth * tanY + radius * math.sqrt(1 + tanY * tanY)
end

-- lines the viewport up with the world behind the window for `camera`; nothing when neither moved
function window.render(self: Window, camera: Camera)
  const cameraCFrame = camera.CFrame
  const viewportSize = camera.ViewportSize
  const fieldOfView = camera.FieldOfView
  const moved = cameraCFrame ~= self.lastCFrame
    or viewportSize ~= self.lastViewportSize
    or fieldOfView ~= self.lastFieldOfView

  if not (moved or self.dirty) then
    return
  end

  self.lastCFrame = cameraCFrame
  self.lastViewportSize = viewportSize
  self.lastFieldOfView = fieldOfView
  self.dirty = false

  const tanY = math.tan(math.rad(fieldOfView) / 2)
  const tanX = tanY * viewportSize.X / math.max(viewportSize.Y, 1)
  const position = cameraCFrame.Position
  local visible = not self.hidden and inView(self, cameraCFrame, tanX, tanY)
  local offsetX, offsetY, scale, fov, factor, distance = 0, 0, 1, 1, 1, 0

  if visible then
    offsetX, offsetY, scale, fov, factor, distance = solve(self, position)
    -- behind the surface the projection breaks down
    visible = distance > 0
  end

  -- a disabled surfacegui also stops its viewportframe rendering, which is most of the cost
  if visible ~= self.visible then
    self.visible = visible
    self.surfaceGui.Enabled = visible
  end

  if not visible then
    return
  end

  const surfaceSize = self.surfaceSize
  const viewportHeight = viewportSize.Y

  if viewportHeight ~= self.canvasHeight then
    self.canvasHeight = viewportHeight
    self.surfaceGui.CanvasSize = Vector2.new(viewportHeight * surfaceSize.X / surfaceSize.Y, viewportHeight)
  end

  self.viewport.Position = UDim2.fromScale(0.5 - offsetX, 0.5 - offsetY)
  self.viewport.Size = UDim2.fromScale(scale, scale)
  self.camera.FieldOfView = fov
  -- begin adapted from ViewportStencil and rbx-viewport-window (MIT, see the notice above)
  -- x and y scaled on purpose: the cframe that is not orthonormal is what skews the projection
  self.camera.CFrame = (self.viewRotation + position) * CFrame.new(0, 0, 0, factor, 0, 0, 0, factor, 0, 0, 0, 1)
  -- end adapted from ViewportStencil and rbx-viewport-window
end

return window
