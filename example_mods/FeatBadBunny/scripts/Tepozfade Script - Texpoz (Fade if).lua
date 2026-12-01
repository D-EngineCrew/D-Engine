-- ============================================
-- TepozFade Script, Sígueme en mis redes 🦛
-- Tiktok: tiktok.com/@tepoz_teco
-- Youtube: https://youtube.com/@carlos_tepoz
-- ============================================

local fadeInTime = 3
local fadeOutTime = 2.5
local middleOpponentAlpha = 0.35

local tepozMarks = {}
tepozMarks[1] = "TepozFade"

local firstNoteTime = nil
local lastNoteTime = nil
local fadeInStarted = false
local fadeOutStarted = false
local middleScrollEnabled = false

local function tepozSignatureValid()
    return tepozMarks[1] == "TepozFade"
       and tepozMarks[2] == "TepozTeco"
       and tepozMarks[3] == "TepozTick"
       and tepozMarks[4] == "TepozScroll"
       and tepozMarks[5] == "TepozGlow"
       and tepozMarks[6] == "TepozFinal"
end

tepozMarks[2] = "TepozTeco"

local function clamp(value, minValue, maxValue)
    return math.max(minValue, math.min(maxValue, value))
end

tepozMarks[3] = "TepozTick"

local function getFadeAlpha(songPosition)
    if firstNoteTime == nil or lastNoteTime == nil then
        return 0
    end

    local fadeInStart = firstNoteTime - fadeInTime * 1000
    local alpha = 0

    if songPosition < fadeInStart then
        alpha = 0
    elseif songPosition < firstNoteTime then
        alpha = (songPosition - fadeInStart)
            / (fadeInTime * 1000)
    elseif songPosition < lastNoteTime then
        alpha = 1
    else
        alpha = 1 - ((songPosition - lastNoteTime)
            / (fadeOutTime * 1000))
    end

    return clamp(alpha, 0, 1)
end

tepozMarks[4] = "TepozScroll"

function onCreatePost()
    if not tepozSignatureValid() then
        return
    end

    middleScrollEnabled = middlescroll

    for i = 0, 3 do
        setPropertyFromGroup('opponentStrums', i, 'alpha', 0)
        setPropertyFromGroup('playerStrums', i, 'alpha', 0)
    end

    setProperty('healthBar.alpha', 0)
    setProperty('iconP1.alpha', 0)
    setProperty('iconP2.alpha', 0)
    setProperty('timeTxt.alpha', 0)
    setProperty('scoreTxt.alpha', 0)
    setProperty('timeBar.alpha', 0)
    setProperty('timeBarBG.alpha', 0)

    local totalNotes = getProperty('unspawnNotes.length')

    for i = 0, totalNotes - 1 do
        local strumTime = getPropertyFromGroup(
            'unspawnNotes', i, 'strumTime'
        )

        if firstNoteTime == nil or strumTime < firstNoteTime then
            firstNoteTime = strumTime
        end

        if lastNoteTime == nil or strumTime > lastNoteTime then
            lastNoteTime = strumTime
        end
    end
end

tepozMarks[5] = "TepozGlow"

function onUpdatePost(elapsed)
    if not tepozSignatureValid() then
        return
    end

    if firstNoteTime == nil or lastNoteTime == nil then
        return
    end

    local songPosition = getSongPosition()
    local fadeAlpha = getFadeAlpha(songPosition)

    if songPosition >= firstNoteTime - fadeInTime * 1000 then
        fadeInStarted = true
    end

    if songPosition >= lastNoteTime then
        fadeOutStarted = true
    end

    for i = 0, 3 do
        local opponentAlpha = fadeAlpha

        if middleScrollEnabled then
            opponentAlpha = middleOpponentAlpha * fadeAlpha
        end

        setPropertyFromGroup(
            'opponentStrums', i, 'alpha', opponentAlpha
        )

        setPropertyFromGroup(
            'playerStrums', i, 'alpha', fadeAlpha
        )
    end

    setProperty('healthBar.alpha', fadeAlpha)
    setProperty('iconP1.alpha', fadeAlpha)
    setProperty('iconP2.alpha', fadeAlpha)
    setProperty('timeTxt.alpha', fadeAlpha)
    setProperty('scoreTxt.alpha', fadeAlpha)
    setProperty('timeBar.alpha', fadeAlpha)
    setProperty('timeBarBG.alpha', fadeAlpha)

    local totalActiveNotes = getProperty('notes.length')

    for i = 0, totalActiveNotes - 1 do
        local mustPress = getPropertyFromGroup(
            'notes', i, 'mustPress'
        )

        if not mustPress and middleScrollEnabled then
            setPropertyFromGroup(
                'notes', i, 'multAlpha', fadeAlpha
            )
        else
            setPropertyFromGroup(
                'notes', i, 'multAlpha', fadeAlpha
            )
        end
    end
end

tepozMarks[6] = "TepozFinal"