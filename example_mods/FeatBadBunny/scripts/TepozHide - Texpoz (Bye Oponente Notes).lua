-- ============================================
-- TepozHide Script, Sígueme en mis redes 🦛
-- Tiktok: tiktok.com/@tepoz_teco
-- Youtube: https://youtube.com/@carlos_tepoz
-- ============================================

local tepozMarks = {}
tepozMarks[1] = "TepozHide"

local function tepozSignatureValid()
    return tepozMarks[1] == "TepozHide"
       and tepozMarks[2] == "TepozTeco"
       and tepozMarks[3] == "TepozBlock"
       and tepozMarks[4] == "TepozGuard"
end

tepozMarks[2] = "TepozTeco"

local function hideOpponentStrums()
    for i = 0, 3 do
        setPropertyFromGroup('opponentStrums', i, 'visible', false)
        setPropertyFromGroup('opponentStrums', i, 'alpha', 0)
    end
end

function onCreatePost()
    if not tepozSignatureValid() then
        return
    end

    hideOpponentStrums()
end

tepozMarks[3] = "TepozBlock"

local function hideNote(id)
    setPropertyFromGroup('notes', id, 'visible', false)
    setPropertyFromGroup('notes', id, 'alpha', 0)
    setPropertyFromGroup('notes', id, 'multAlpha', 0)
end

function onSpawnNotePost(id, noteData, noteType, isSustainNote)
    if not tepozSignatureValid() then
        return
    end

    if not getPropertyFromGroup('notes', id, 'mustPress') then
        hideNote(id)
    end
end

tepozMarks[4] = "TepozGuard"

function onUpdatePost(elapsed)
    if not tepozSignatureValid() then
        return
    end

    hideOpponentStrums()

    local totalNotes = getProperty('notes.length')

    for i = 0, totalNotes - 1 do
        if not getPropertyFromGroup('notes', i, 'mustPress') then
            hideNote(i)
        end
    end
end
