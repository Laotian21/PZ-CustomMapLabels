-- CustomMapLabels P1b -- Zero-Flicker ISWorldMap Lifecycle Hooks
-- Uses global sentinels on CustomMapLabels to prevent duplicate wrapping or event registration.
-- Pure ASCII source code.

local Engine = require("CML_Engine")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Hooks = CML.Hooks or {}

local function isInGameSession()
    if MainScreen and MainScreen.instance then
        return MainScreen.instance.inGame == true
    end
    return true
end

function Hooks.install()
    if CML._hooksInstalled then
        return true
    end
    if not ISWorldMap then
        return false
    end

    -- 1. Hook initDataAndStyle: official initDefaultAnnotations() runs here and clears non-user symbols
    if type(ISWorldMap.initDataAndStyle) == "function" then
        local origInitDataAndStyle = ISWorldMap.initDataAndStyle
        function ISWorldMap:initDataAndStyle(...)
            Engine.onAnnotationsReinitialized()
            local result = origInitDataAndStyle(self, ...)
            if isInGameSession() then
                Engine.sync(self)
            end
            return result
        end
    end

    -- 2. Hook ShowWorldMap: syncs lazily if options/packs/registry changed while map was closed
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

    -- 3. Hook prerender: O(1) dirty check + debug-mode recovery after map editor reinitDefaultAnnotations()
    -- Never executes full sync per frame when clean.
    if type(ISWorldMap.prerender) == "function" then
        local origPrerender = ISWorldMap.prerender
        function ISWorldMap:prerender(...)
            local result = origPrerender(self, ...)
            if not isInGameSession() then
                return result
            end
            if Engine.isDirty() then
                Engine.sync(self)
            elseif getDebug and getDebug() and Engine.getTrackedCount() > 0 and self.javaObject then
                local okCount, symCount = pcall(function()
                    local mApi = self.javaObject:getAPIv3()
                    local sApi = mApi and mApi:getSymbolsAPIv2()
                    return sApi and sApi:getSymbolCount() or nil
                end)
                if okCount and type(symCount) == "number" and symCount < Engine.getTrackedCount() then
                    Engine.onAnnotationsReinitialized()
                    Engine.sync(self)
                end
            end
            return result
        end
    end

    CML._hooksInstalled = true
    Hooks._installed = true
    return true
end

local function onSessionReset()
    Hooks.install()
    Engine.resetSession()
end

CML.Hooks = Hooks

Hooks.install()

if Events and not CML._hooksEventsRegistered then
    if Events.OnGameBoot then
        Events.OnGameBoot.Add(Hooks.install)
    end
    if Events.OnGameStart then
        Events.OnGameStart.Add(onSessionReset)
    end
    if Events.OnMainMenuEnter then
        Events.OnMainMenuEnter.Add(onSessionReset)
    end
    CML._hooksEventsRegistered = true
end

return Hooks
