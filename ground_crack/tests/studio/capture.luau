const AssetService = game:GetService("AssetService")
const HttpService = game:GetService("HttpService")
const CaptureService = game:GetService("CaptureService")

const capture = {}

-- the shots are kept in gray, two by two pixels to one, which steadies the diffs against a pixel's dither
const DOWN = 2
-- seconds a capture may take before it counts as failed
const TIMEOUT = 10

export type Shot = { w: number, h: number, data: buffer }

-- the screenshot behind `id` in gray, two by two pixels to one
@native
const function gray(id: string): Shot
  const image = AssetService:CreateEditableImageAsync(Content.fromUri(id))
  const size = image.Size
  const pixels = image:ReadPixelsBuffer(Vector2.zero, size)
  const w, h = size.X // DOWN, size.Y // DOWN
  const data = buffer.create(w * h)

  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local sum = 0

      for dy = 0, DOWN - 1 do
        for dx = 0, DOWN - 1 do
          const at = ((y * DOWN + dy) * size.X + x * DOWN + dx) * 4

          sum += buffer.readu8(pixels, at) + buffer.readu8(pixels, at + 1) + buffer.readu8(pixels, at + 2)
        end
      end

      buffer.writeu8(data, y * w + x, sum // (3 * DOWN * DOWN))
    end
  end

  image:Destroy()

  return { w = w, h = h, data = data }
end

-- the 3D view as it draws now, in gray. yields
function capture.shot(): Shot
  local result = nil :: Shot?
  local failed = nil :: string?

  CaptureService:CaptureScreenshot(function(id: string)
    const ok, err = pcall(function()
      result = gray(id)
    end)

    if not ok then
      failed = tostring(err)
    end
  end)

  const started = os.clock()

  while result == nil and failed == nil do
    if os.clock() - started > TIMEOUT then
      error("the capture timed out", 2)
    end

    task.wait()
  end

  if failed then
    error(`the capture failed: {failed}`, 2)
  end

  return result :: Shot
end

-- the view once it has stopped changing, as textures and materials stream in: shots a little apart until two
-- differ by at most `still` gray levels on average, or the last after `tries`. yields
function capture.settled(still: number, tries: number): Shot
  local last = capture.shot()

  for _ = 1, tries do
    task.wait(0.4)

    const next = capture.shot()
    const change = capture.diff(last, next, function()
      return true
    end, 255)

    last = next

    if change <= still then
      break
    end
  end

  return last
end

-- where a world point lands in a shot, in shares of its width and height, and whether it is in front of the camera
function capture.project(point: Vector3): (number, number, boolean)
  const camera = workspace.CurrentCamera
  const at, visible = camera:WorldToViewportPoint(point)
  const size = camera.ViewportSize

  return at.X / size.X, at.Y / size.Y, visible and at.Z > 0
end

-- the mean gray-level change between two shots over the pixels `keep` lets through, and the share of those pixels
-- that changed by more than `step` levels
@native
function capture.diff(a: Shot, b: Shot, keep: (x: number, y: number) -> boolean, step: number): (number, number)
  local sum, over, n = 0, 0, 0

  for y = 0, a.h - 1 do
    for x = 0, a.w - 1 do
      if not keep(x / a.w, y / a.h) then
        continue
      end

      const d = math.abs(buffer.readu8(a.data, y * a.w + x) - buffer.readu8(b.data, y * b.w + x))

      sum += d
      n += 1

      if d > step then
        over += 1
      end
    end
  end

  if n == 0 then
    return 0, 0
  end

  return sum / n, over / n
end

-- the shot as a binary PGM, posted to `url` for a look outside Studio; nothing when the post fails
function capture.post(url: string, name: string, shot: Shot)
  const header = `P5\n{shot.w} {shot.h}\n255\n`
  const body = buffer.create(#header + shot.w * shot.h)

  buffer.writestring(body, 0, header)
  buffer.copy(body, #header, shot.data)

  pcall(HttpService.PostAsync, HttpService, `{url}/{name}.pgm`, buffer.tostring(body))
end

return capture
