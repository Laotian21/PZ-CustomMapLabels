-- CustomMapLabels v3.0 — Zero-Flicker ISWorldMap Lifecycle Hooks

local Engine = require("CML_Engine")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Hooks = {}
Hooks._installed = false

local function isInGameSession()
    if MainScreen and MainScreen.instance then
        return MainScreen.instance.inGame == true
    end
    return true
end

function Hooks.install()
    if Hooks._installed then
        return true
    end
    if not ISWorldMap then
        return false
    end

    -- 1. Hook initDataAndStyle: runs right after official initDefaultAnnotations()
    if type(ISWorldMap.initDataAndStyle) == "function" then
        local origInitDataAndStyle = ISWorldMap.initDataAndStyle
        function ISWorldMap:initDataAndStyle(...)
            local result = origInitDataAndStyle(self, ...)
            if isInGameSession() then
                Engine.sync(self)
            end
            return result
        end
    end

    -- 2. Hook ShowWorldMap: syncs lazily if options/registry changed while map was closed
    if type(ISWorldMap.ShowWorldMap) == "function" then
        local origShowWorldMap = ISWorldMap.ShowWorldMap
        function ISWorldMap.ShowWorldMap(...)
            local result = origShowWorldMap(...)
            if isInGameSession() and ISWorldMap_instance and Engine.isDirty() then
                Engine.sync(ISWorldMap_instance)
            end
            return result
        end
    end

    Hooks._installed = true
    return true
end

local function onSessionReset()
    Hooks.install()
    Engine.resetSession()
end

CML.Hooks = Hooks

-- Install immediately if ISWorldMap is already loaded, and ensure via lifecycle events
Hooks.install()

if Events then
    if Events.OnGameBoot then
        Events.OnGameBoot.Add(Hooks.install)
    end
    if Events.OnGameStart then
        Events.OnGameStart.Add(onSessionReset)
    end
    if Events.OnMainMenuEnter then
        Events.OnMainMenuEnter.Add(onSessionReset)
    end
end

return Hooks
