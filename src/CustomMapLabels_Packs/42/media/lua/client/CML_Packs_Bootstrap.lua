local Visibility = require("CML_MapVisibility")
-- CustomMapLabels_Packs -- Expansion Bootstrap
-- Registers the vector label pack sync provider and hot-reload hook with CustomMapLabels core Engine,
-- and installs the optional ISWorldMap UI / quick-pin / modal ESC lifecycle hooks.
-- Pure ASCII source code.

local Engine = require("CML_Engine")
local StylePreview = require("CML_StylePreview")
local StyleEditor = require("CML_StyleEditor")
local Desk=require("CML_PackDesk")
local SymbolTracker = require("CML_SymbolTracker")
local PackManager = require("CML_PackManager")
local PacksOptions = require("CML_Packs_Options")
local PackManagerUI = require("CML_PackManagerUI")
local PackExporter = require("CML_PackExporter")
local SelectionTool = require("CML_SelectionTool")
local Areas = require("CML_CoverageAreas")
local PackEditor = require("CML_PackEditor")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Bootstrap = CML.PacksBootstrap or {}

local PROVIDER_ID = "vector_packs"

function CML.authorStyleBusy(ui)
    return ui._cmlPackManagerWin or ui._cmlStyle or ui._cmlDesk or PackEditor.isEditing()
        or SelectionTool.isActive(ui) or SelectionTool.isExportModalOpen(ui)
end
local packsLoadedOnce = false
local loggedMissingByPack = {}

local function isInGameSession()
    if MainScreen and MainScreen.instance then
        return MainScreen.instance.inGame == true
    end
    return true
end

local function logMissingIconsIfChanged(missingByPack)
    local packIds = {}
    for pid, _ in pairs(missingByPack) do
        packIds[#packIds + 1] = pid
    end
    table.sort(packIds)

    -- Hiding a region or entering edit mode temporarily empties its list.
    -- Do not re-log the same missing IDs when the region comes back.
    local changed = {}
    for _, pid in ipairs(packIds) do
        local list = missingByPack[pid]
        table.sort(list)
        local digest = table.concat(list, ",")
        if digest ~= "" and loggedMissingByPack[pid] ~= digest then
            loggedMissingByPack[pid] = digest
            changed[#changed + 1] = pid .. "=" .. digest
        end
    end
    if #changed > 0 then
        print("[CustomMapLabels] Missing texture symbol definitions (skipped icons): " .. table.concat(changed, ";"))
    end
end

local vectorPacksProvider = {
    visitCoverage = PackManager.visitCoverage,
    resetSession = function()
        -- Ownership references belong to the old world/API. The persisted
        -- lock stays on disk for conservative cross-session recovery.
        PackEditor.resetSessionRefs()
        PackManagerUI.invalidateQuickPinCache()
        packsLoadedOnce = false
        loggedMissingByPack = {}
    end,

    beforeSync = function()
        Areas.sync(false)
        if not packsLoadedOnce then
            packsLoadedOnce = true
            PackManager.reload()
        end
    end,

    render = function(ctx)
        local missingByPack = {}
        local missingSets = {}
        local packTextRendered = 0
        local packTextureRendered = 0
        local packIconsMissing = 0
        local packSymbolsFailed = 0
        local rollbackFailures = ctx.stats.rollbackFailures or 0

        if ctx.masterOn and not (ctx.mapUI and ctx.mapUI._cmlHidePackLayer) then
            local activePackItems = PackManager._collectActiveSymbolsInternal(ctx.activatedIndex)
            StylePreview.filter(ctx.mapUI,activePackItems)
            for _, item in ipairs(activePackItems) do
                local s = item.symbol
                local meta = {
                    packId = item.packId,
                    regionId = item.regionId,
                    symbolId = s.id,
                    uid = item.uid,
                    provider = "vector_packs",
                    kind = s.kind,
                }

                if s.kind == "texture" then
                    if not ctx.isTextureSymbolDefined(s.symbolId) then
                        packIconsMissing = packIconsMissing + 1
                        missingSets[item.packId] = missingSets[item.packId] or {}
                        if not missingSets[item.packId][s.symbolId] then
                            missingSets[item.packId][s.symbolId] = true
                            missingByPack[item.packId] = missingByPack[item.packId] or {}
                            table.insert(missingByPack[item.packId], s.symbolId)
                        end
                    else
                        local okTx, txErr, rbFailed = ctx.tracker:applyTransaction(ctx.symAPI, function(tx)
                            local sym = tx.createTexture(s.symbolId, s.x, s.y, meta)
                            if not sym then
                                return false, "createTexture failed"
                            end
                            ctx.applySymbolProps(sym, {
                                x = s.x,
                                y = s.y,
                                r = s.r,
                                g = s.g,
                                b = s.b,
                                a = s.a,
                                scale = (s.scale or 1.0) * ctx.scaleMultiplier,
                                rotation = s.rotation or 0.0,
                                anchorX = s.anchorX or 0.5,
                                anchorY = s.anchorY or 0.5,
                                matchPerspective = s.matchPerspective == true,
                                applyZoom = s.applyZoom ~= false,
                                minZoom = s.minZoom or 0.0,
                                maxZoom = s.maxZoom or 24.0,
                            })
                            tx.finalize(sym)
                            return true
                        end)
                        rollbackFailures = rollbackFailures + (rbFailed or 0)
                        if okTx then
                            packTextureRendered = packTextureRendered + 1
                        else
                            packSymbolsFailed = packSymbolsFailed + 1
                            ctx.addRenderDiag("warning", "PACK_TEXTURE_RENDER_FAILED", item.packId, item.uid, txErr)
                        end
                    end
                elseif s.kind == "text" then
                    if not SymbolTracker.isTrackableText(s.text) then
                        packSymbolsFailed = packSymbolsFailed + 1
                        ctx.addRenderDiag(
                            "warning",
                            "UNTRACKABLE_TEXT_SKIPPED",
                            item.packId,
                            item.uid,
                            "text is untrackable (empty or masked '?')"
                        )
                    else
                        local okTx, txErr, rbFailed = ctx.tracker:applyTransaction(ctx.symAPI, function(tx)
                            local sym = tx.createTranslatedText(s.text, s.layerID or "text-note", s.x, s.y, meta)
                            if not sym then
                                return false, "createTranslatedText failed"
                            end
                            local r, g, b, a
                            if ctx.colorMode == 2 or not s.hasColor then
                                r, g, b, a = 0.0, 0.0, 0.0, 0.0
                            else
                                r, g, b, a = s.r, s.g, s.b, s.a
                            end
                            ctx.applySymbolProps(sym, {
                                x = s.x,
                                y = s.y,
                                r = r,
                                g = g,
                                b = b,
                                a = a,
                                scale = (s.scale or 1.0) * ctx.scaleMultiplier,
                                rotation = s.rotation or 0.0,
                                anchorX = s.anchorX or 0.5,
                                anchorY = s.anchorY or 0.5,
                                matchPerspective = s.matchPerspective == true,
                                applyZoom = s.applyZoom ~= false,
                                minZoom = s.minZoom or 0.0,
                                maxZoom = s.maxZoom or 24.0,
                            })
                            tx.finalize(sym)
                            return true
                        end)
                        rollbackFailures = rollbackFailures + (rbFailed or 0)
                        if okTx then
                            packTextRendered = packTextRendered + 1
                        else
                            packSymbolsFailed = packSymbolsFailed + 1
                            ctx.addRenderDiag("warning", "PACK_TEXT_RENDER_FAILED", item.packId, item.uid, txErr)
                        end
                    end
                end
            end
        end

        ctx.stats.packTextRendered = (ctx.stats.packTextRendered or 0) + packTextRendered
        ctx.stats.packTextureRendered = (ctx.stats.packTextureRendered or 0) + packTextureRendered
        ctx.stats.packIconsMissing = (ctx.stats.packIconsMissing or 0) + packIconsMissing
        ctx.stats.packSymbolsFailed = (ctx.stats.packSymbolsFailed or 0) + packSymbolsFailed
        ctx.stats.rollbackFailures = rollbackFailures

        StylePreview.render(ctx)
        ctx.setMissingIcons(missingByPack)
        logMissingIconsIfChanged(missingByPack)
    end,
}

function Bootstrap.resetMissingIconLogDigest()
    loggedMissingByPack = {}
end

function Bootstrap.registerEngineIntegration()
    Engine.registerSyncProvider(PROVIDER_ID, vectorPacksProvider)
    Engine.registerReloadHook(PROVIDER_ID, function()
        Areas.sync(true)
        packsLoadedOnce = true
        return PackManager.reload()
    end)
    return true
end

-- Vanilla add, edit, move, rotate and erase all finish here. Invalidate
-- the active HUD only, and preserve the original tool's call and result.
local function installSymbolChangeHook()
    if not ISWorldMapSymbolTool or type(ISWorldMapSymbolTool.syncMapItem) ~= "function"
        or CML._packsSymbolHookInstalled then return end
    local original = ISWorldMapSymbolTool.syncMapItem
    function ISWorldMapSymbolTool:syncMapItem(...)
        local banner = self.mapUI and self.mapUI._cmlEditBanner
        if banner then banner:markChanged() end
        local desk=self.mapUI and self.mapUI._cmlDesk
        if desk and desk.mode=="overlap" then desk.noteChanged=true end
        return original(self, ...)
    end
    CML._packsSymbolHookInstalled = true
end

function Bootstrap.installHooks()
    installSymbolChangeHook()
    if CML._packsHooksInstalled then
        return true
    end
    if not ISWorldMap then
        return false
    end

    if type(ISWorldMap.render) == "function" then
        local origRender = ISWorldMap.render
        function ISWorldMap:render(...)
            local result = origRender(self, ...)
            if isInGameSession() then
                PackManagerUI.renderQuickPins(self)
                PackEditor.renderOverlay(self)
                SelectionTool.render(self)
                StyleEditor.overlay(self)
                if not Visibility.editorPaused(self,self._cmlDesk) then Desk.overlay(self) end
            end
            return result
        end
    end

    if type(ISWorldMap.onMouseDown) == "function" then
        local origOnMouseDown = ISWorldMap.onMouseDown
        function ISWorldMap:onMouseDown(x, y, ...)
            if isInGameSession() then
                if StyleEditor.mouse(self,"down",x,y) then return true end
                if SelectionTool.onWorldMapMouseDown(self, x, y) then
                    return true
                end
                if PackManagerUI.onWorldMapMouseDown(self, x, y) then
                    return true
                end
            end
            return origOnMouseDown(self, x, y, ...)
        end
    end

    if type(ISWorldMap.onMouseMove) == "function" then
        local origOnMouseMove = ISWorldMap.onMouseMove
        function ISWorldMap:onMouseMove(dx, dy, ...)
            if isInGameSession() and (StyleEditor.mouse(self,"move") or SelectionTool.onWorldMapMouseMove(self)) then
                return true
            end
            return origOnMouseMove(self, dx, dy, ...)
        end
    end

    if type(ISWorldMap.onMouseUp) == "function" then
        local origOnMouseUp = ISWorldMap.onMouseUp
        function ISWorldMap:onMouseUp(x, y, ...)
            if isInGameSession() and (StyleEditor.mouse(self,"up",x,y) or SelectionTool.onWorldMapMouseUp(self, x, y, false)) then
                return true
            end
            return origOnMouseUp(self, x, y, ...)
        end
    end

    if type(ISWorldMap.onMouseUpOutside) == "function" then
        local origOnMouseUpOutside = ISWorldMap.onMouseUpOutside
        function ISWorldMap:onMouseUpOutside(x, y, ...)
            if isInGameSession() and (StyleEditor.mouse(self,"outside",x,y) or SelectionTool.onWorldMapMouseUp(self, x, y, true)) then
                return true
            end
            return origOnMouseUpOutside(self, x, y, ...)
        end
    end

    if type(ISWorldMap.onMouseWheel) == "function" then
        local origOnMouseWheel = ISWorldMap.onMouseWheel
        function ISWorldMap:onMouseWheel(del, ...)
            local desk=self._cmlDesk
            if desk and not Visibility.editorPaused(self,desk) then
                if desk.guideDrag or desk.drag or desk.middlePan or (desk.isMouseOver and desk:isMouseOver()) then return true end
                return origOnMouseWheel(self,del,...)
            end
            local w=self._cmlStyle
            if w and (w.manager.previewModal or (not Visibility.editorPaused(self,w) and
                (w.gesture or w.drag or w.middlePan or (w.isMouseOver and w:isMouseOver())))) then return true end
            if isInGameSession() and SelectionTool.onWorldMapMouseWheel(self) then
                return true
            end
            return origOnMouseWheel(self, del, ...)
        end
    end

    if type(ISWorldMap.onRightMouseDown) == "function" then
        local origOnRightMouseDown = ISWorldMap.onRightMouseDown
        function ISWorldMap:onRightMouseDown(x, y, ...)
            local w=self._cmlDesk or self._cmlStyle
            if isInGameSession() and ((w and not Visibility.editorPaused(self,w)) or SelectionTool.onWorldMapRightMouseDown(self)) then
                return true
            end
            return origOnRightMouseDown(self, x, y, ...)
        end
    end

    if type(ISWorldMap.onRightMouseUp) == "function" then
        local origOnRightMouseUp = ISWorldMap.onRightMouseUp
        function ISWorldMap:onRightMouseUp(x, y, ...)
            local w=self._cmlDesk or self._cmlStyle
            if isInGameSession() and ((w and not Visibility.editorPaused(self,w)) or SelectionTool.onWorldMapRightMouseUp(self)) then
                return true
            end
            return origOnRightMouseUp(self, x, y, ...)
        end
    end

    if type(ISWorldMap.close) == "function" then
        local origClose = ISWorldMap.close
        function ISWorldMap:close(...)
            SelectionTool.closeForWorldMap(self)
            PackEditor.closeForWorldMap(self)
            local hadStyle=self._cmlStyle~=nil
            PackManagerUI.closeForWorldMap(self)
            if hadStyle and isInGameSession() then Engine.sync(self) end
            return origClose(self, ...)
        end
    end

    if type(ISWorldMap.isKeyConsumed) == "function" then
        local origIsKeyConsumed = ISWorldMap.isKeyConsumed
        function ISWorldMap:isKeyConsumed(key, ...)
            if isInGameSession() then
                local manager = self._cmlPackManagerWin
                if ((self._cmlDesk and not Visibility.editorPaused(self,self._cmlDesk)) or (manager and manager.toolMode)) and key ~= ((Keyboard and Keyboard.KEY_ESCAPE) or 1) then return true end
                if SelectionTool.isKeyConsumed(self, key) then
                    return true
                end
                local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
                if key == escCode and PackManagerUI.hasOpenWindow(self) then
                    return true
                end
            end
            return origIsKeyConsumed(self, key, ...)
        end
    end

    -- Real B42 fires BOTH onKeyPress and onKeyRelease for a single ESC tap:
    -- block underlying map on onKeyPress without closing yet, then close ONE layer on onKeyRelease.
    -- Priority stack: ExportModal -> PenDraft -> SelectionMode -> ImportPreview -> PackManager -> ISWorldMap.
    local hasOnKeyRelease = (type(ISWorldMap.onKeyRelease) == "function")
    if type(ISWorldMap.onKeyPress) == "function" then
        local origOnKeyPress = ISWorldMap.onKeyPress
        function ISWorldMap:onKeyPress(key, ...)
            if isInGameSession() then
                local manager = self._cmlPackManagerWin
                if ((self._cmlDesk and not Visibility.editorPaused(self,self._cmlDesk)) or (manager and manager.toolMode)) and key ~= ((Keyboard and Keyboard.KEY_ESCAPE) or 1) then return true end
                if SelectionTool.onKeyPress(self, key) then
                    return true
                end
                local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
                if key == escCode then
                    if hasOnKeyRelease then
                        if PackManagerUI.hasOpenWindow(self) then
                            return true
                        end
                    elseif PackManagerUI.handleEscapeKey(self) then
                        return true
                    end
                end
            end
            return origOnKeyPress(self, key, ...)
        end
    end

    if hasOnKeyRelease then
        local origOnKeyRelease = ISWorldMap.onKeyRelease
        function ISWorldMap:onKeyRelease(key, ...)
            if isInGameSession() then
                local manager = self._cmlPackManagerWin
                if ((self._cmlDesk and not Visibility.editorPaused(self,self._cmlDesk)) or (manager and manager.toolMode)) and key ~= ((Keyboard and Keyboard.KEY_ESCAPE) or 1) then return true end
                if SelectionTool.onKeyRelease(self, key) then
                    return true
                end
                local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
                if key == escCode and PackManagerUI.handleEscapeKey(self) then
                    return true
                end
            end
            return origOnKeyRelease(self, key, ...)
        end
    end

    CML._packsHooksInstalled = true
    Bootstrap._hooksInstalled = true
    return true
end

function Bootstrap.install()
    Bootstrap.registerEngineIntegration()
    return Bootstrap.installHooks()
end

local function onSessionReset()
    Bootstrap.install()
    PackManagerUI.invalidateQuickPinCache()
end

CML.PacksBootstrap = Bootstrap
CML.prepareCoverage = Areas.sync
CML.coverageIconSources = PackManager.coverageIconSources

Bootstrap.install()

if Events and not CML._packsEventsRegistered then
    if Events.OnGameBoot then
        Events.OnGameBoot.Add(Bootstrap.install)
    end
    if Events.OnGameStart then
        Events.OnGameStart.Add(onSessionReset)
    end
    if Events.OnMainMenuEnter then
        Events.OnMainMenuEnter.Add(onSessionReset)
    end
    CML._packsEventsRegistered = true
end

return Bootstrap
