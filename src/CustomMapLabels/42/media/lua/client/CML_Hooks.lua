-- CustomMapLabels P1b.1 -- Zero-Flicker ISWorldMap Lifecycle Hooks
-- Uses global sentinels on CustomMapLabels to prevent duplicate wrapping or event registration.
-- Avoids unconditional invalidation on idempotent initDataAndStyle() calls, and uses anchor
-- liveness checks in debug-mode prerender to reliably recover after reinitDefaultAnnotations().
-- Pure ASCII source code.

local Engine = require("CML_Engine")
local PackManagerUI = require("CML_PackManagerUI")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Hooks = CML.Hooks or {}
Hooks.DEBUG_LIVENESS_INTERVAL = 15 -- Check anchor liveness at most once every 15 debug frames

local debugPrerenderCounter = 0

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

    -- 1. Hook initDataAndStyle:
    -- Do NOT unconditionally invalidate tracker here because initDefaultAnnotations() can be a no-op
    -- when annotations are already initialized (I1). Engine.sync() cleanly handles both cases:
    -- still-present tracked symbols are removed cleanly, and wiped symbols are pruned automatically.
    if type(ISWorldMap.initDataAndStyle) == "function" then
        local origInitDataAndStyle = ISWorldMap.initDataAndStyle
        function ISWorldMap:initDataAndStyle(...)
            local result = origInitDataAndStyle(self, ...)
            if isInGameSession() then
                if Engine.hasActiveTrackedState() and not Engine.areTrackedSymbolsAlive(self) then
                    Engine.onAnnotationsReinitialized()
                end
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

    -- 3. Hook prerender:
    -- Normal gameplay: single O(1) Engine.isDirty() check (zero Java calls when clean).
    -- Debug mode: throttled anchor-liveness check recovers even when 1 tracked icon is wiped
    -- alongside many default annotations (symCount >= trackedCount) (I1).
    if type(ISWorldMap.prerender) == "function" then
        local origPrerender = ISWorldMap.prerender
        function ISWorldMap:prerender(...)
            local result = origPrerender(self, ...)
            if not isInGameSession() then
                return result
            end
            if Engine.isDirty() then
                if getDebug and getDebug() and Engine.hasActiveTrackedState() and not Engine.areTrackedSymbolsAlive(self) then
                    Engine.onAnnotationsReinitialized()
                end
                Engine.sync(self)
            elseif getDebug and getDebug() and Engine.hasActiveTrackedState() then
                debugPrerenderCounter = debugPrerenderCounter + 1
                if debugPrerenderCounter >= (Hooks.DEBUG_LIVENESS_INTERVAL or 15) then
                    debugPrerenderCounter = 0
                    if not Engine.areTrackedSymbolsAlive(self) then
                        Engine.onAnnotationsReinitialized()
                        Engine.sync(self)
                    end
                end
            end
            return result
        end
    end

    -- 4. Hook createChildren / render / onMouseDown / close for P2 Pack Manager button & quick-toggle pins
    if type(ISWorldMap.createChildren) == "function" then
        local origCreateChildren = ISWorldMap.createChildren
        function ISWorldMap:createChildren(...)
            local result = origCreateChildren(self, ...)
            PackManagerUI.attachToWorldMap(self)
            return result
        end
    end

    if type(ISWorldMap.render) == "function" then
        local origRender = ISWorldMap.render
        function ISWorldMap:render(...)
            local result = origRender(self, ...)
            if isInGameSession() then
                PackManagerUI.renderQuickPins(self)
            end
            return result
        end
    end

    if type(ISWorldMap.onMouseDown) == "function" then
        local origOnMouseDown = ISWorldMap.onMouseDown
        function ISWorldMap:onMouseDown(x, y, ...)
            if isInGameSession() and PackManagerUI.onWorldMapMouseDown(self, x, y) then
                return true
            end
            return origOnMouseDown(self, x, y, ...)
        end
    end

    if type(ISWorldMap.close) == "function" then
        local origClose = ISWorldMap.close
        function ISWorldMap:close(...)
            PackManagerUI.closeForWorldMap(self)
            return origClose(self, ...)
        end
    end

    -- I1: Real B42 fires BOTH onKeyPress and onKeyRelease for a single ESC tap!
    -- Block underlying map on onKeyPress without closing yet, then close ONE layer on onKeyRelease.
    local hasOnKeyRelease = (type(ISWorldMap.onKeyRelease) == "function")
    if type(ISWorldMap.onKeyPress) == "function" then
        local origOnKeyPress = ISWorldMap.onKeyPress
        function ISWorldMap:onKeyPress(key, ...)
            local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
            if isInGameSession() and key == escCode then
                if hasOnKeyRelease then
                    if PackManagerUI.hasOpenWindow(self) then
                        return true
                    end
                elseif PackManagerUI.handleEscapeKey(self) then
                    return true
                end
            end
            return origOnKeyPress(self, key, ...)
        end
    end

    if hasOnKeyRelease then
        local origOnKeyRelease = ISWorldMap.onKeyRelease
        function ISWorldMap:onKeyRelease(key, ...)
            local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
            if isInGameSession() and key == escCode and PackManagerUI.handleEscapeKey(self) then
                return true
            end
            return origOnKeyRelease(self, key, ...)
        end
    end

    CML._hooksInstalled = true
    Hooks._installed = true
    return true
end

local function onSessionReset()
    debugPrerenderCounter = 0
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
