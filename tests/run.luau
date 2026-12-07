const process = require("@lune/process")
const harness = require("@tests/harness")

require("@batteries/shared/crack/tests/mask.spec")
require("@batteries/shared/tests/hold.spec")
require("@batteries/lighting/tests/fog.spec")
require("@batteries/lighting/tests/presets.spec")
require("@batteries/ground_crack/tests/surface.spec")
require("@batteries/ground_crack/tests/layout.spec")
require("@batteries/viewport_stencil/tests/codec.spec")
require("@batteries/viewport_stencil/tests/field.spec")
require("@batteries/vignette/tests/shade.spec")

process.exit(harness.run())
