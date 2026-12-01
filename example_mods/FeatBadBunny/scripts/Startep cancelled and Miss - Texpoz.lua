-- Lo hizo Tepoz(teco) 🦛
-- Sígueme en mis redes ;)
-- Tiktok : tiktok.com/@tepoz_teco
-- Youtube: https://youtube.com/@carlos_tepoz
--===============================
function onCreate()
    setProperty('skipCountdown', true)
end

function onStartCountdown()
    setProperty('skipCountdown', true)
    return Function_Continue
end
--===============================
local missSounds = {
    'missnote1',
    'missnote2',
    'missnote3'
}

function noteMiss(id, direction, noteType, isSustainNote)
    playSound(missSounds[getRandomInt(1, 3)], 1)
end

function noteMissPress(direction)
    playSound(missSounds[getRandomInt(1, 3)], 1)
end
