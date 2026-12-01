local HIDE_OPPONENT = false

local SCHEDULE = {
  [252] = {'none', nil},
  [256] = {'one-strong', true},
  [380] = {'none', nil},
  [384] = {false, nil},
  [448] = {'one-strong', nil},
  [512] = {false, false},
  [608] = {'one-weak', nil},
  [640] = {'one-strong', nil},
  [648] = {'none', nil},
  [656] = {'one-strong', nil},
  [760] = {'none', nil},
  [768] = {false, nil},
}
local END_STEP = 896

local clock = 0
local later_q = {}
local zoomTw, focusTw = nil, nil
local focusChar = nil
local stageZoom = 0.5
local pattern = nil
local lastStep = -1
local introFade = nil

local function later(sec, fn) table.insert(later_q, {t = clock + sec, fn = fn}) end

local function bounceOut(t)
  if t < 1 / 2.75 then return 7.5625 * t * t
  elseif t < 2 / 2.75 then t = t - 1.5 / 2.75; return 7.5625 * t * t + 0.75
  elseif t < 2.5 / 2.75 then t = t - 2.25 / 2.75; return 7.5625 * t * t + 0.9375
  else t = t - 2.625 / 2.75; return 7.5625 * t * t + 0.984375 end
end
local BASE = {
  linear = function(t) return t end,
  quad = function(t) return t * t end,
  quart = function(t) return t * t * t * t end,
  sine = function(t) return 1 - math.cos(t * math.pi / 2) end,
  expo = function(t) if t <= 0 then return 0 end return 2 ^ (10 * (t - 1)) end,
  circ = function(t) return 1 - math.sqrt(1 - t * t) end,
  bounce = function(t) return 1 - bounceOut(1 - t) end,
}
local function getEase(n)
  if n == nil or n == 'instant' then return nil end
  if n == 'linear' then return BASE.linear end
  if n == 'smoothStepInOut' then return function(t) return t * t * (3 - 2 * t) end end
  local base, dir
  if n:sub(-5) == 'InOut' then base, dir = n:sub(1, -6), 'InOut'
  elseif n:sub(-3) == 'Out' then base, dir = n:sub(1, -4), 'Out'
  elseif n:sub(-2) == 'In' then base, dir = n:sub(1, -3), 'In' end
  local f = BASE[base]
  if not f then return BASE.linear end
  if dir == 'In' then return f end
  if dir == 'Out' then return function(t) return 1 - f(1 - t) end end
  if base == 'bounce' then
    return function(t) if t < 0.5 then return (1 - bounceOut(1 - 2 * t)) / 2 end return (1 + bounceOut(2 * t - 1)) / 2 end
  end
  return function(t) if t < 0.5 then return f(2 * t) / 2 end return 1 - f(2 - 2 * t) / 2 end
end

local function split(s, sep)
  local r = {}
  for piece in string.gmatch(s, '([^'.. sep.. ']+)') do table.insert(r, piece) end
  return r
end

local function charTarget(c)
  if c == 0 then
    return getMidpointX('boyfriend') - 118, getMidpointY('boyfriend') - 100
  end
  return getMidpointX('dad') + 150, getMidpointY('dad') - 50
end

-- FIX 0.7.3
local function setCam(x, y, hard)
  triggerEvent('Camera Follow Pos', x, y)
  if hard then
    setProperty('camFollowPos.x', x)
    setProperty('camFollowPos.y', y)
  end
end

function ftbbCamTo(char, x, y, dur, easeName)
  setProperty('isCameraOnForcedPos', true)
  local fn = getEase(easeName)
  local tx, ty = x, y
  if char == 0 or char == 1 then tx, ty = charTarget(char); focusChar = char else focusChar = nil end
  if fn == nil or dur <= 0 then
    focusTw = nil
    triggerEvent('Camera Follow Pos', tx, ty)
  else
    focusTw = {t0 = clock, dur = dur, fn = fn, fx = getProperty('camFollow.x'), fy = getProperty('camFollow.y'),
               char = (char == 0 or char == 1) and char or nil, tx = tx, ty = ty}
  end
end

function ftbbZoomTo(target, dur, easeName)
  local fn = getEase(easeName)
  if fn == nil or dur <= 0 then
    zoomTw = nil
    setProperty('defaultCamZoom', target)
    setProperty('camGame.zoom', target)
  else
    zoomTw = {t0 = clock, dur = dur, fn = fn, from = getProperty('defaultCamZoom'), to = target}
  end
end

function onEvent(name, v1, v2)
  if name == 'FTBB Focus' then
    local a, b = split(v1, ','), split(v2, ',')
    ftbbCamTo(tonumber(a[1]), tonumber(a[2]) or 0, tonumber(a[3]) or 0, tonumber(b[1]) or 0, b[2])
  elseif name == 'FTBB Zoom' then
    local a, b = split(v1, ','), split(v2, ',')
    local z = tonumber(a[1])
    if a[2] == 'stage' then z = z * stageZoom end
    ftbbZoomTo(z, tonumber(b[1]) or 0, b[2])
  end
end

local function intensityFor(p, step)
  if p == 'reggaeton' then
    local m = step % 8
    if m == 0 then return 2 elseif m == 3 or m == 4 then return 0.6 elseif m == 6 then return 1.0 end
  elseif p == 'reggaeton_build_up' then
    local m = step % 16
    if m == 0 then return 2 elseif m == 4 then return 0.6 elseif m == 8 then return 1.0 elseif m == 12 then return 0.6 end
  elseif p == 'trap' then
    local m = step % 32
    if m == 0 or m == 16 then return 1.5
    elseif m == 4 or m == 20 then return 0.6
    elseif m == 8 or m == 24 then return 2.0
    elseif m == 12 or m == 13 then return 0.2
    elseif m == 27 then return 1.8 end
  elseif p == 'alterno' then
    local m = step % 8
    if m == 0 then return 3 elseif m == 3 or m == 6 then return 1 end
  elseif p == 'palmas-piano' then
    local m = step % 16
    if m == 0 then return 2 elseif m == 10 then return 0.8 end
  elseif p == 'one-weak' then
    if step % 4 == 0 then if step % 16 == 0 then return 1.2 end return 0.8 end
  elseif p == 'one-strong' then
    if step % 4 == 0 then if step % 16 == 0 then return 2.0 end return 1.1 end
  elseif p == 'one-equal-strong' then
    if step % 4 == 0 then return 2.0 end
  elseif p == 'one-every-other' then
    if step % 4 == 0 then if step % 8 == 4 then return 1.6 end return 1.1 end
  elseif p == 'one-just-every-other' then
    if step % 8 == 4 then return 1.6 end
  elseif p == 'four-weak' then
    if step % 16 == 0 then return 0.6 end
  end
  return 0
end

local function bump(intensity)
  local k = 0.015 * intensity
  setProperty('camGame.zoom', getProperty('camGame.zoom') + getProperty('defaultCamZoom') * k)
  setProperty('camHUD.zoom', getProperty('camHUD.zoom') + 2 * k)
end

local function iconBop()
  for _, ic in ipairs({'iconP1', 'iconP2'}) do
    setProperty(ic.. '.scale.x', 1.2)
    setProperty(ic.. '.scale.y', 1.2)
  end
end

local function applyStep(step)
  local e = SCHEDULE[step]
  if e then
    if e[1] ~= nil then pattern = (e[1] ~= 'none' and e[1] or nil) end
    if e[1] == false then pattern = nil end
    if e[2] ~= nil then setProperty('boyfriend.danceIdle', e[2]) end
  end
  if step == END_STEP then
    cameraFade('camGame', '000000', 1.5, false)
    cameraFade('camHUD', '000000', 1.5, false)
  end
  if pattern ~= nil then
    local i = intensityFor(pattern, step)
    if i ~= 0 then bump(i); iconBop() end
  end
end

function onStepHit()
  if lastStep < 0 then lastStep = curStep - 1 end
  for s = lastStep + 1, curStep do applyStep(s) end
  lastStep = curStep
end

function onBeatHit()
  if pattern == nil and curBeat % 4 == 0 then bump(1) end
end

function onCreate()
  setPropertyFromClass('GameOverSubstate', 'loopSoundName', 'gameOver-ftbb')
  setPropertyFromClass('GameOverSubstate', 'endSoundName', 'gameOverEnd-ftbb')
end

local SUBS = {
  {107664, 109907, '¡Jajaja, ay!'},
  {110748, 114393, '¡Uy, disfrutando la noche y muchas cosas!'},
  {116075, 120561, 'Todos son santos cuando hablan de pecados ajenos...'},
  {121121, 122804, '¡Ay! Ay...'},
  {125047, 127290, 'Quién entiende estas cosas'},
  {127570, 129533, 'Quién entiende...'},
}
local subShown = ''

function onCreatePost()
  stageZoom = getProperty('defaultCamZoom')

  if HIDE_OPPONENT then
    for i = 0, 3 do setPropertyFromGroup('opponentStrums', i, 'visible', false) end
  end

  setProperty('boyfriend.danceIdle', false)
  setProperty('boyfriend.danceEveryNumBeats', 1)
  setProperty('dad.danceEveryNumBeats', 1)
  setProperty('dad.danceIdle', false)

  -- subs
  makeLuaText('subtitle', '', 1000, 140, 600)
  setTextSize('subtitle', 30)
  setTextAlignment('subtitle', 'center')
  setObjectCamera('subtitle', 'camHUD')
  addLuaText('subtitle')
end

function onSpawnNote(id, noteData, noteType, isSustainNote)
  if HIDE_OPPONENT and not getPropertyFromGroup('notes', id, 'mustPress') then
    setPropertyFromGroup('notes', id, 'visible', false)
  end
end

local introPlayed = false
function onStartCountdown()
  if isStoryMode and not introPlayed then
    introPlayed = true
    setProperty('camHUD.alpha', 0)
    ftbbCamTo(-1, 700, -100, 0, 'instant')
    ftbbZoomTo(1.1 * stageZoom, 0, 'instant')
    ftbbZoomTo(0.8 * stageZoom, 1.5, 'circOut')
    cameraFlash('camGame', '000000', 1, true)
    later(0.3, function() playSound('ftbb/intro', 1) end)
    later(1.8, function() ftbbCamTo(1, 0, 0, 2.4, 'quartInOut') end)
    later(3.7, function() characterPlayAnim('dad', 'hey', true); setProperty('dad.specialAnim', true) end)
    later(3.9, function() ftbbCamTo(0, 0, 0, 1.8, 'expoInOut') end)
    later(4.9, function() characterPlayAnim('boyfriend', 'hey', true); setProperty('boyfriend.specialAnim', true) end)
    later(6.3, function() introFade = false; startCountdown() end)
    return Function_Stop
  end
  return Function_Continue
end

function onSongStart()
  if introPlayed then
    introFade = {t0 = clock, dur = stepCrochet * 16 / 1000}
  end
end

function onUpdate(elapsed)
  setProperty('camZooming', false)
  clock = clock + elapsed

  for i = #later_q, 1, -1 do
    local q = later_q[i]
    if clock >= q.t then table.remove(later_q, i); q.fn() end
  end

  if zoomTw then
    local t = math.min(1, (clock - zoomTw.t0) / zoomTw.dur)
    setProperty('defaultCamZoom', zoomTw.from + (zoomTw.to - zoomTw.from) * zoomTw.fn(t))
    if t >= 1 then zoomTw = nil end
  end

  local ratio = math.max(0, math.min(1, 1 - elapsed * 3.125))
  local dz = getProperty('defaultCamZoom')
  setProperty('camGame.zoom', dz + (getProperty('camGame.zoom') - dz) * ratio)
  setProperty('camHUD.zoom', 1 + (getProperty('camHUD.zoom') - 1) * ratio)

  if focusTw then
    local f = focusTw
    local t = math.min(1, (clock - f.t0) / f.dur)
    local tx, ty = f.tx, f.ty
    if f.char ~= nil then tx, ty = charTarget(f.char) end
    local k = f.fn(t)
    triggerEvent('Camera Follow Pos', f.fx + (tx - f.fx) * k, f.fy + (ty - f.fy) * k)
    if t >= 1 then focusTw = nil end
  elseif focusChar ~= nil then
    local tx, ty = charTarget(focusChar)
    triggerEvent('Camera Follow Pos', tx, ty)
  end

  if introFade then
    local t = math.min(1, (clock - introFade.t0) / introFade.dur)
    local e = t * t * t
    setSoundVolume('', e)
    setProperty('vocals.volume', e)
    setProperty('camHUD.alpha', e)
    if t >= 1 then introFade = nil end
  end

  -- subs update
  local pos = getSongPosition()
  local cur = ''
  for i = 1, #SUBS do
    if pos >= SUBS[i][1] and pos < SUBS[i][2] then cur = SUBS[i][3]; break end
  end
  if cur ~= subShown then setTextString('subtitle', cur); subShown = cur end
end

-- FIX 0.7.3: bloquea la camara automatica
function onMoveCamera(focus)
  if focusTw ~= nil or focusChar ~= nil then
    return Function_Stop
  end
end