const presets = {}

-- what a row rests at under every preset that leaves it out: nothing changed
presets.BASE = {
  FadeIn = 0.03,
  EmitDuration = 0,
  FadeOut = 0.4,
  Exposure = 0,
  Sun = 1,
  Ambient = Color3.new(1, 1, 1),
  AmbientAmount = 0,
  Fog = 0,
  FogColor = Color3.fromRGB(40, 30, 60),
  Tint = Color3.new(1, 1, 1),
  Saturation = 0,
  Contrast = 0,
  Brighten = 0,
  Blur = 0,
  Bloom = 0,
  BloomSize = 24,
  BloomThreshold = 0.9,
  Rays = 0,
  RaysSpread = 0.5,
  Focus = 0,
  FocusDistance = 20,
  FocusRadius = 10,
  ChangeTime = false,
  Time = 0,
  SkySpin = 0,
  SkyTurn = Vector3.zero,
}

-- stylua: ignore
presets.LOOKS = {
  None = {},
  -- a big hit: the picture punches bright and glows for a beat
  Impact = {
    Exposure = 1.1, Contrast = 0.3, Saturation = 0.25, Bloom = 1, BloomSize = 32, BloomThreshold = 1.2,
    FadeIn = 0.02, EmitDuration = 0.04, FadeOut = 0.35,
  },
  -- a warm flash: fire lights the shade orange and the sun throws rays as it dies down
  Explosion = {
    Exposure = 1.1, Tint = Color3.fromRGB(255, 210, 165), Ambient = Color3.fromRGB(255, 140, 60), AmbientAmount = 0.6,
    Contrast = 0.2, Saturation = 0.15, Bloom = 1, BloomThreshold = 0.9, Rays = 0.5, RaysSpread = 0.8,
    FadeIn = 0.03, EmitDuration = 0.15, FadeOut = 1.4,
  },
  -- an ultimate's mood: the sun goes out, the world sinks toward red and the horizon bleeds
  Darkness = {
    Exposure = -1, Sun = 0, Ambient = Color3.fromRGB(60, 10, 20), AmbientAmount = 0.85, Saturation = -0.35,
    Contrast = 0.3, Tint = Color3.fromRGB(255, 150, 150), Fog = 0.35, FogColor = Color3.fromRGB(40, 5, 10),
    FadeIn = 0.5, EmitDuration = 3, FadeOut = 1.2,
  },
  -- time stops: the color drains to a cold gray and the picture softens
  ["Time Stop"] = {
    Saturation = -0.85, Contrast = 0.2, Brighten = 0.03, Tint = Color3.fromRGB(200, 220, 255), Blur = 3,
    FadeIn = 0.12, EmitDuration = 2, FadeOut = 0.4,
  },
  -- an arena taken over: violet fog closes in, the sun dims and the sky turns. Enabled holds it
  Domain = {
    Exposure = -0.9, Sun = 0.15, Ambient = Color3.fromRGB(150, 60, 180), AmbientAmount = 0.7, Fog = 0.7,
    FogColor = Color3.fromRGB(60, 15, 80), Tint = Color3.fromRGB(255, 170, 235), Saturation = -0.2, Contrast = 0.25,
    SkySpin = 4,
    FadeIn = 1.2, EmitDuration = 4, FadeOut = 1.5,
  },
  -- knocked out or dying: the world fades to a dim, blurred gray
  Knockout = {
    Exposure = -0.9, Saturation = -1, Contrast = -0.1, Blur = 10,
    FadeIn = 0.8, EmitDuration = 2.5, FadeOut = 1.5,
  },
}

presets.NAMES = { "Impact", "Explosion", "Darkness", "Time Stop", "Domain", "Knockout", "None" }

presets.DEFAULT = "Impact"

-- the look an instance saved under an earlier preset name plays now
presets.RENAMED = { Flash = "Impact", Blast = "Explosion", Blackout = "Darkness", Daze = "Knockout" }

-- the look a Preset row names, the default one for a name it does not know
function presets.look(name: any): { [string]: any }
  const looks = presets.LOOKS :: { [string]: { [string]: any } }

  return looks[name] or looks[presets.RENAMED[name]] or looks[presets.DEFAULT]
end

return presets
