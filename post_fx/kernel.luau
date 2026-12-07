--!native
const frame = require(script.Parent.frame)

-- one band of a frozen frame, for sdk.parallel
return function(band: frame.band): buffer
  return frame.band(band)
end
