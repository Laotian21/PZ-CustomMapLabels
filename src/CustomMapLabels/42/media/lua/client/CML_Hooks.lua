local Frame = require("CML_DialogFrame")
-- CustomMapLabels v3.0 Core -- Zero-Flicker ISWorldMap Lifecycle Hooks
-- Uses global sentinels on CustomMapLabels to prevent duplicate wrapping or event registration.
-- Avoids unconditional invalidation on idempotent initDataAndStyle() calls, and uses anchor
-- liveness checks in debug-mode prerender to reliably recover after reinitDefaultAnnotations().
-- Pure ASCII source code.

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Engine = require("CML_Engine") or CML.Engine
local MapIndex = require("CML_MapIndex")
local Visibility=require("CML_MapVisibility")
local Menu = require("CML_MapMenu")
local LabelRenderer = require("CML_LabelRenderer")
local MapText=require("CML_MapText")

local Hooks = CML.Hooks or {}
Hooks.DEBUG_LIVENESS_INTERVAL = 15 -- Check anchor liveness at most once every 15 debug frames

local debugPrerenderCounter = 0
local warnedMissingEngine = false

local function resolveEngine(context)
    if type(Engine) == "table" then
        return Engine
    end
    if type(CML.Engine) == "table" then
        Engine = CML.Engine
        return Engine
    end
    local ok, loaded = pcall(require, "CML_Engine")
    if ok and type(loaded) == "table" then
        Engine = loaded
        return Engine
    end
    if not warnedMissingEngine then
        warnedMissingEngine = true
        print("[CustomMapLabels] CML_Hooks: CML_Engine unavailable (" .. tostring(context or "runtime") .. "); check earlier console.txt errors")
    end
    return nil
end

-- B42 may leave currentTool populated after the symbols panel is collapsed.
-- A hidden panel ends the native edit transaction, while a visible panel keeps
-- the tool active until the vanilla callback clears it.
local function reconcileNativeSymbolEditing(ui)
    local panel=ui and ui.symbolsUI
    if not panel then return end
    local visible=true
    if panel.isVisible then
        local ok,v=pcall(function() return panel:isVisible() end)
        if ok then visible=v==true end
    end
    if not visible and panel.currentTool then
        if panel.undisplay then pcall(function() panel:undisplay() end)
        elseif panel.setCurrentTool then pcall(function() panel:setCurrentTool(nil) end)
        else panel.currentTool=nil end
    end
    local editing=visible and panel.currentTool~=nil
    if ui._cmlNativeEditing==nil then
        -- The first frame after a preview or map reopen already has a fresh
        -- Engine snapshot. Establish the baseline without forcing a second
        -- sync, which would invalidate an in-progress inspector preview.
        ui._cmlNativeEditing=editing
        return
    end
    if ui._cmlNativeEditing~=editing then
        ui._cmlNativeEditing=editing
        if not editing then MapText.pause(ui) end
        local eng = resolveEngine("nativeEditing")
        if eng then eng.markDirty(false) end
    end
end

local function isInGameSession()
    if MainScreen and MainScreen.instance then
        return MainScreen.instance.inGame == true
    end
    return true
end

function Hooks.install()
    if ISWorldMapSymbols and ISWorldMapSymbols.setCurrentTool and not CML._textToolInstalled then
        local original=ISWorldMapSymbols.setCurrentTool
        function ISWorldMapSymbols:setCurrentTool(nextTool,...)
            local u=self.mapUI
            if self.currentTool~=nextTool and u and u==ISWorldMap_instance then
                if nextTool then MapText.pause(u) end
                local eng = resolveEngine("setCurrentTool")
                if eng then eng.markDirty(false) end
            end
            return original(self,nextTool,...)
        end
        CML._textToolInstalled=true
    end
    if CML._hooksInstalled then
        return true
    end
    if not ISWorldMap then
        return false
    end

    -- One button in either load order. The optional add-on only supplies rows.
    local create=ISWorldMap.createChildren
    if create then
        function ISWorldMap:createChildren(...)
            local result=create(self,...)
            Menu.attach(self)
            return result
        end
    end
    local close=ISWorldMap.close
    if close then
        function ISWorldMap:close(...)
            if self._cmlThemeGuide then self._cmlThemeGuide:close() end
            Menu.close(self)
            Frame.clearSession(self)
            if MapText.pause(self) then
                local eng = resolveEngine("close")
                if eng then eng.markDirty(false) end
            end
            return close(self,...)
        end
    end
    local release=ISWorldMap.onKeyRelease
    local function hook(name)
        local original=ISWorldMap[name]
        if not original then return end
        ISWorldMap[name]=function(self,key,...)
            if self._cmlThemeGuide
                and not Visibility.paused(self) and not Visibility.hidden(self._cmlThemeGuide) then
                if key==((Keyboard and Keyboard.KEY_ESCAPE) or 1)
                    and (name=="onKeyRelease" or (name=="onKeyPress" and not release)) then Menu.handleEscape(self) end
                return true
            end
            if self._cmlMenu and not Visibility.paused(self) and not Visibility.hidden(self._cmlMenu)
                and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
                if name=="onKeyRelease" or (name=="onKeyPress" and not release) then Menu.close(self) end
                return true
            end
            return original(self,key,...)
        end
    end
    hook("isKeyConsumed")
    hook("onKeyPress")
    hook("onKeyRelease")
    for _,event in ipairs({"onMouseDown","onMouseUp","onRightMouseDown","onRightMouseUp","onMouseWheel"}) do
        local original=ISWorldMap[event]
        if original then
            ISWorldMap[event]=function(self,...)
                if self._cmlThemeGuide and not Visibility.paused(self) and not Visibility.hidden(self._cmlThemeGuide) then
                    return true
                end
                return original(self,...)
            end
        end
    end

    -- Native visibility depends on PlaceNames. Recheck once on toggle,
    -- without polling the option or scanning the map during ordinary frames.
    if WorldMapOptions and type(WorldMapOptions.onTickBox) == "function" then
        local originalTick = WorldMapOptions.onTickBox
        function WorldMapOptions:onTickBox(index, selected, option, ...)
            local result = originalTick(self,index,selected,option,...)
            if option and (option:getName()=="PlaceNames" or option:getName()=="Symbols") and isInGameSession() then
                local eng = resolveEngine("onTickBox")
                if eng then eng.markDirty(false) end
            end
            return result
        end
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
                local eng = resolveEngine("initDataAndStyle")
                if eng then
                    if eng.hasActiveTrackedState() and not eng.areTrackedSymbolsAlive(self) then
                        eng.onAnnotationsReinitialized()
                    end
                    eng.sync(self)
                end
            end
            return result
        end
    end

    -- 2. Hook ShowWorldMap: syncs lazily if options/packs/registry changed while map was closed
    if type(ISWorldMap.ShowWorldMap) == "function" then
        local origShowWorldMap = ISWorldMap.ShowWorldMap
        function ISWorldMap.ShowWorldMap(...)
            local result = origShowWorldMap(...)
            if isInGameSession() and ISWorldMap_instance then
                local eng = resolveEngine("ShowWorldMap")
                if eng and eng.isDirty() then
                    eng.sync(ISWorldMap_instance)
                end
            end
            return result
        end
    end

    -- 3. Hook prerender:
    -- O(1) option and font checks. Never enumerate symbols on clean frames.
    -- Debug mode: throttled anchor-liveness check recovers even when 1 tracked icon is wiped
    -- alongside many default annotations (symCount >= trackedCount) (I1).
    if type(ISWorldMap.prerender) == "function" then
        local origPrerender = ISWorldMap.prerender
        function ISWorldMap:prerender(...)
            local result = origPrerender(self, ...)
            if not isInGameSession() then
                return result
            end
            reconcileNativeSymbolEditing(self)
            local eng = resolveEngine("prerender")
            if MapText.check(self) and eng then eng.markDirty(false) end
            if eng then
                if eng.isDirty() then
                    if getDebug and getDebug() and eng.hasActiveTrackedState() and not eng.areTrackedSymbolsAlive(self) then
                        eng.onAnnotationsReinitialized()
                    end
                    eng.sync(self)
                elseif getDebug and getDebug() and eng.hasActiveTrackedState() then
                    debugPrerenderCounter = debugPrerenderCounter + 1
                    if debugPrerenderCounter >= (Hooks.DEBUG_LIVENESS_INTERVAL or 15) then
                        debugPrerenderCounter = 0
                        if not eng.areTrackedSymbolsAlive(self) then
                            eng.onAnnotationsReinitialized()
                            eng.sync(self)
                        end
                    end
                end
            end
            -- Draw the grid below label text and the map's child panels.
            MapIndex.render(self)
            if eng and not self._cmlOverlayFailed and not pcall(LabelRenderer.render,self,eng._activeLabelOverlay) then
                self._cmlOverlayFailed=true
                eng.markDirty(false)
            end
            MapText.render(self)
            -- A transient sample must not invalidate the full map projection
            -- or disable other modern labels when a preview layer fails.
            local panel=self._cmlAuthorStyle
            local preview=panel and panel.live and panel.live.preview
            if preview and not self._cmlOverlayFailed then
                local ok,drawn=pcall(LabelRenderer.render,self,preview,true)
                if not ok or drawn==false then
                    panel.nativePreview,panel.live,self._cmlLabelPreviewFrame=true,nil,nil
                    if eng then eng.markDirty(false) end
                end
            end
            return result
        end
    end

    if type(ISWorldMap.render) == "function" then
        local original = ISWorldMap.render
        function ISWorldMap:render(...)
            local result = original(self, ...)
            Menu.sync(self)
            if self._cmlCoverage then self._cmlCoverage:drawLocator() end
            if self._cmlTextDiagnostics then self._cmlTextDiagnostics:drawLocator() end
            local draft=self._cmlDraftWindow
            if draft and draft.resultStrip and draft.drawLocator then draft:drawLocator() end
            return result
        end
    end
    CML._hooksInstalled = true
    Hooks._installed = true
    return true
end

local function onGameStart()
    local opts=require("CML_Options")
    opts.loadTheme()
    opts.syncThemeControls(require("CML_Theme").getPreferences())
    MapIndex.invalidate(true)
    MapIndex.ensure()
    debugPrerenderCounter = 0
    Hooks.install()
    -- A map opened by an earlier handler may already own symbols. Reconcile
    -- them on the next normal sync, without opening or scanning the map here.
    local eng = resolveEngine("onGameStart")
    if eng then
        local tracked = eng.getTrackedCount()
        if tracked > 0 then
            print("[CustomMapLabels] OnGameStart after map sync; retaining " .. tostring(tracked) .. " tracked symbol(s)")
        end
        eng.markDirty(false)
    end
end

local function onMainMenuEnter()
    debugPrerenderCounter = 0
    Hooks.install()
    local eng = resolveEngine("onMainMenuEnter")
    if eng and type(eng.resetSession) == "function" then
        eng.resetSession()
    end
end

CML.Hooks = Hooks

Hooks.install()

if Events and not CML._hooksEventsRegistered then
    if Events.OnGameBoot then
        Events.OnGameBoot.Add(Hooks.install)
    end
    if Events.OnGameStart then
        Events.OnGameStart.Add(onGameStart)
    end
    if Events.OnMainMenuEnter then
        Events.OnMainMenuEnter.Add(onMainMenuEnter)
    end
    CML._hooksEventsRegistered = true
end

return Hooks
