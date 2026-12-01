local targetHealth = 1
local drainSpeed = 0.004
scoreName = "Score"

function onCreatePost()
    setHealthBarColors('FF0000', '66FF33')
    targetHealth = getProperty('health')
    setProperty('scoreTxt.x', getProperty('scoreTxt.x') + 160)
    setProperty('scoreTxt.y', getProperty('scoreTxt.y') - 10)
end

function onUpdate(elapsed)
    local currentHealth = getProperty('health')
    if currentHealth > targetHealth then
        setProperty('health', currentHealth - drainSpeed)
        if getProperty('health') < targetHealth then
            setProperty('health', targetHealth)
        end
    end
end

function onUpdatePost()
    setProperty('scoreTxt.text', scoreName .. ': ' .. getProperty('songScore'))
end

function goodNoteHit(id, noteData, noteType, isSustainNote)
    targetHealth = math.min(2, targetHealth + 0.015)
    setProperty('health', targetHealth)
end

function noteMiss(id, direction, noteType, isSustainNote)
    targetHealth = math.max(0, getProperty('health') - 0.023)
end