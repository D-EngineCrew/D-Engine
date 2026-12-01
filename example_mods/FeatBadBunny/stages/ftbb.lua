-- FTBB stage (ported from V-Slice FTBBStage.hx / ftbb.json)
-- Clouds, sun and water are driven from Lua so they move even when shaders are off/unsupported.
local UP = 2.0          -- stage layers were downscaled to 0.5x to fit mobile GPUs
local shaderTime = 0
local sunAngle = 0

local SKY_Y = -1300
local skyH = 1682 * UP
local WATER_X, WATER_Y = -2150, -1400
local waterW, waterH = 2800 * UP, 1682 * UP

local sunShaderOn, waterShaderOn = false, false
local dolphinAlive, dolphinFgAlive = false, false
local DOL_OFF = {-183, -336}
local DFG_OFF = {1034.3, 837.1}

local function try(f, ...)
  return pcall(f, ...)
end

-- initLuaShader's default GLSL version (120) is rejected by many Android GPUs ("C++ exception"),
-- so try other versions; each has its own copy of the .frag (ftbbSun100.frag, ...).
-- If none works the effect is replaced by a plain Lua animation, silently.
local function tryShader(sprite, base)
  for _, v in ipairs({100, 130, 300}) do
    local ok = pcall(function()
      initLuaShader(base .. v, v)
      setSpriteShader(sprite, base .. v)
    end)
    if ok then return true end
  end
  return false
end

local function layer(tag, img, x, y, sf, front)
  makeLuaSprite(tag, 'stages/ftbb/' .. img, x, y)
  setScrollFactor(tag, sf, sf)
  scaleObject(tag, UP, UP)
  addLuaSprite(tag, front or false)
end

function onCreate()
  -- sky = two stacked copies that scroll vertically and wrap (same motion as the V-Slice sky shader)
  layer('sky',   'sky',   -2150, SKY_Y, 0.3)
  layer('sky2',  'sky',   -2150, SKY_Y + skyH - 1, 0.3)
  local h = getProperty('sky.height')
  if h ~= nil and h > 0 then skyH = h end

  layer('sun',   'sun',    650,  -480,  0.4)

  makeAnimatedLuaSprite('dolphin', 'stages/ftbb/dolphin', 1080 + DOL_OFF[1], 200 + DOL_OFF[2])
  addAnimationByPrefix('dolphin', 'jump', 'Jump', 24, false)
  setScrollFactor('dolphin', 0.5, 0.5)
  addLuaSprite('dolphin', false)
  setProperty('dolphin.visible', false)

  -- water = two side-by-side copies that scroll horizontally and wrap (the V-Slice water shader does
  -- fract(uv.x + t) plus a small vertical bob). water.png already has the shader's top cutoff baked in.
  layer('water',  'water', WATER_X, WATER_Y, 0.5)
  layer('water2', 'water', WATER_X + waterW - 1, WATER_Y, 0.5)
  local ww = getProperty('water.width')
  if ww ~= nil and ww > 0 then waterW = ww end
  local wh = getProperty('water.height')
  if wh ~= nil and wh > 0 then waterH = wh end

  layer('floor', 'floor', -2138,    24, 1)
  layer('palm1', 'palm-leaf-1', -1000, -393, 1.1)
  layer('palm2', 'palm-leaf-2',  1400,  -40, 1.05)

  -- foreground (V-Slice zIndex 900+)
  layer('flowers', 'flowers', -905, 438, 1, true)

  makeAnimatedLuaSprite('dolphinFg', 'stages/ftbb/dolphin-fg', -2138 + DFG_OFF[1], -400 + DFG_OFF[2])
  addAnimationByPrefix('dolphinFg', 'jump', 'Jump', 24, false)
  scaleObject('dolphinFg', 2.8571, 2.8571)
  addLuaSprite('dolphinFg', true)
  setProperty('dolphinFg.visible', false)

  layer('addGlow', 'add', -1857, -1300, 0.2, true)
  try(setBlendMode, 'addGlow', 'add')
  setProperty('addGlow.alpha', 0.35)

  -- optional shaders (sun wobble + water ripple); no error text is shown if the device can't run them
  if shadersEnabled ~= false then
    sunShaderOn = tryShader('sun', 'ftbbSun')
    waterShaderOn = tryShader('water', 'ftbbWater')
  end
  if waterShaderOn then
    setProperty('water2.visible', false)   -- the shader scrolls the single sprite itself
  end
end

function spawnDolphin(x)
  setProperty('dolphin.x', x + DOL_OFF[1])
  setProperty('dolphin.visible', true)
  objectPlayAnimation('dolphin', 'jump', true)
  dolphinAlive = true
end

function spawnDolphinFg(x)
  setProperty('dolphinFg.x', x + DFG_OFF[1])
  setProperty('dolphinFg.visible', true)
  objectPlayAnimation('dolphinFg', 'jump', true)
  dolphinFgAlive = true
end

function onBeatHit()
  if not dolphinAlive and getRandomBool(10) then
    spawnDolphin(getRandomInt(-400, 1400))
  elseif not dolphinFgAlive and getRandomBool(10) then
    spawnDolphinFg(getRandomInt(-2138, -2138 + 1100))
  end
end

function onUpdate(elapsed)
  shaderTime = shaderTime + elapsed * 0.5   -- same clock rate as FTBBStage.update

  -- sky: V-Slice shader samples uv.y + iTime * 0.05, i.e. the clouds slide upward and wrap
  local off = ((shaderTime * 0.05) % 1) * skyH
  setProperty('sky.y', SKY_Y - off)
  setProperty('sky2.y', SKY_Y - off + skyH - 1)

  -- water: uv.x + iTime * 0.05 slides it left and wraps; bob = sin(iTime * 3) * 0.005 of its height
  if not waterShaderOn then
    local woff = ((shaderTime * 0.05) % 1) * waterW
    local bob = math.sin(shaderTime * 3.0) * 0.005 * waterH
    setProperty('water.x', WATER_X - woff)
    setProperty('water2.x', WATER_X - woff + waterW - 1)
    setProperty('water.y', WATER_Y + bob)
    setProperty('water2.y', WATER_Y + bob)
  else
    setShaderFloat('water', 'iTime', shaderTime)
  end

  -- sun: angularVelocity = 3 deg/s
  sunAngle = sunAngle + 3 * elapsed
  setProperty('sun.angle', sunAngle)
  if sunShaderOn then setShaderFloat('sun', 'iTime', shaderTime) end

  if dolphinAlive and getProperty('dolphin.animation.curAnim.finished') then
    setProperty('dolphin.visible', false)
    dolphinAlive = false
  end
  if dolphinFgAlive and getProperty('dolphinFg.animation.curAnim.finished') then
    setProperty('dolphinFg.visible', false)
    dolphinFgAlive = false
  end
end
