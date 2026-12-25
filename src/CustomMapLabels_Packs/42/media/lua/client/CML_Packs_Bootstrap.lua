local Visibility = require("CML_MapVisibility")
-- CustomMapLabels_Packs -- Expansion Bootstrap
-- Registers the vector label pack sync provider and hot-reload hook with CustomMapLabels core Engine,
-- and installs the optional ISWorldMap UI / quick-pin / modal ESC lifecycle hooks.
-- Pure ASCII source code.

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Engine = require("CML_Engine") or CML.Engine
local MapText=require("CML_MapText")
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
local PackSession = require("CML_PackSession")
local PackDraft = require("CML_PackDraft")
local UnifiedMarkersUI = require("CML_UnifiedMarkersUI")
local CanvasRuntime = require("CML_CanvasRuntime")
local IconCatalog = require("CML_IconCatalog")
local okHD,HDManifest = pcall(require,"generated/CML_HDIconManifest")
if okHD and HDManifest then IconCatalog.loadManifest(HDManifest) end
local UnifiedMarkers = require("CML_UnifiedMarkers")
local PackDraft = require("CML_PackDraft")

CML.PackDraft = PackDraft

local Bootstrap = CML.PacksBootstrap or {}

local warnedMissingEngine = false
local function resolveEngine(context)
    if type(Engine) == "table" then return Engine end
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
        print("[CustomMapLabels_Packs] CML_Packs_Bootstrap: CML_Engine unavailable (" .. tostring(context or "runtime") .. "); check earlier console.txt errors")
    end
    return nil
end

local PROVIDER_ID = "vector_packs"
-- A region edit may expose provisional userDefined symbols to the engine.
-- Never treat them as personal handwriting, including orphaned edit locks.
local MapSources=require("CML_MapSources")
local GuideLayer=require("CML_GuideLayer")
MapText.setProvider(MapSources)
CML.canvasDiagnostics=require("CML_CanvasOverview").inspect
CML.IconCatalog=IconCatalog
CML.UnifiedMarkers=UnifiedMarkers
CML.PackDraft=PackDraft
CML.UnifiedMarkersUI=UnifiedMarkersUI
function CML.isCanvasEditing(ui) return ui~=nil and CanvasRuntime.isEditing(ui) end
local function enterCanvas(ui,open,arg)
    if not ui or Visibility.paused(ui) or ui._cmlThemeGuide or ui._cmlDraftWindow or ui._cmlCoverage or ui._cmlTextDiagnostics
        or ui._cmlAuthorStyle or ui._cmlStyle or ui._cmlDesk or ui._cmlPackManagerWin or PackEditor.isEditing() then
        return false,"UI_CML_Canvas_Unavailable"
    end
    local symbols=ui.symbolsUI
    local tool=symbols and symbols.currentTool
    -- Deactivating a vanilla note tool cancels its open text dialog.
    if type(tool)=="table" and tool.modal then return false,"UI_CML_Canvas_Unavailable" end
    local ok,err=open(ui,arg)
    if ok then
        ui.dragging=false
        if ui.stashMapUI and ui.closeStashMap and not Visibility.hidden(ui.stashMapUI) then ui:closeStashMap() end
        local options=ui.optionsUI
        if options and not Visibility.hidden(options) then
            for _,entry in pairs(options.doubleBoxes or {}) do
                if entry.isFocused and entry.unfocus and entry:isFocused() then entry:unfocus() end
            end
            options:setVisible(false)
        end
        if symbols and symbols.currentTool then
            if symbols.setCurrentTool then symbols:setCurrentTool(nil) else symbols.currentTool=nil end
        end
        if symbols and symbols._cmlAdvancedCanvasEntry and symbols._cmlAdvancedCanvasEntry.setVisible then
            symbols._cmlAdvancedCanvasEntry:setVisible(false)
        end
    end
    return ok,err
end
function CML.openCanvas(ui)
    if SelectionTool.isActive(ui) or SelectionTool.isExportModalOpen(ui) then return false,"UI_CML_Canvas_Unavailable" end
    return enterCanvas(ui,CanvasRuntime.open)
end
function CML.openCanvasShare(ui,opts) return enterCanvas(ui,CanvasRuntime.openShare,opts) end
function CML.copySelectionToCanvas(ui,region) return enterCanvas(ui,CanvasRuntime.copySelection,region) end
function CML.shouldBlockMapRightClick(ui)
    return CML.isCanvasEditing(ui) or SelectionTool.shouldBlockMapRightClick(ui)
end

function CML.authorStyleBusy(ui)
    return ui._cmlPackManagerWin or ui._cmlStyle or ui._cmlDesk or PackEditor.isEditing()
        or CML.isCanvasEditing(ui) or SelectionTool.isActive(ui) or SelectionTool.isExportModalOpen(ui)
end
local packsLoadedOnce = false
local loggedMissingByPack = {}
local buildPackDuplicateIndex
local hideStalePackDuplicate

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
        GuideLayer.reset()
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
        Bootstrap._lastContext=ctx
        local missingByPack = {}
        local missingSets = {}
        local packTextRendered = 0
        local packTextureRendered = 0
        local packIconsMissing = 0
        local function missingIcon(pid,id)
            packIconsMissing=packIconsMissing+1
            local seen=missingSets[pid] or {}
            if seen[id] then return end
            seen[id]=true;missingSets[pid]=seen
            local list=missingByPack[pid] or {}
            list[#list+1]=id;missingByPack[pid]=list
        end
        local packSymbolsFailed = 0
        local rollbackFailures = ctx.stats.rollbackFailures or 0

        if ctx.masterOn and not (ctx.mapUI and ctx.mapUI._cmlHidePackLayer) then
            local activePackItems, coveredPackItems = PackManager._collectActiveSymbolsInternal(ctx.activatedIndex,ctx.mapUI)
            StylePreview.filter(ctx.mapUI,activePackItems)
            if #activePackItems > 0 or (coveredPackItems and #coveredPackItems > 0) then
                ctx._packDupIndex = buildPackDuplicateIndex(ctx)
            end
            for _, item in ipairs(activePackItems) do
                local s = item.symbol
                local committed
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
                        missingIcon(item.packId,s.symbolId)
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
                            committed=sym
                            return true
                        end)
                        rollbackFailures = rollbackFailures + (rbFailed or 0)
                        if okTx then
                            hideStalePackDuplicate(ctx,committed,s,item.packId)
                            MapText.add(ctx.mapText,"pack",committed,item.uid,s.symbolId,nil,s)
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
                            committed=sym
                            return true
                        end)
                        rollbackFailures = rollbackFailures + (rbFailed or 0)
                        if okTx then
                            hideStalePackDuplicate(ctx,committed,s,item.packId)
                            MapText.add(ctx.mapText,"pack",committed,item.uid,s.text,nil,s)
                            packTextRendered = packTextRendered + 1
                        else
                            packSymbolsFailed = packSymbolsFailed + 1
                            ctx.addRenderDiag("warning", "PACK_TEXT_RENDER_FAILED", item.packId, item.uid, txErr)
                        end
                    end
                end
            end
            if coveredPackItems and #coveredPackItems > 0 and ctx.mapText then
                for _, item in ipairs(coveredPackItems) do
                    hideStalePackDuplicate(ctx, nil, item.symbol, item.packId, true)
                end
            end
        end

        -- Opt-in per-save + per-pack historical save duplicate hiding (Option B).
        -- Runs even when the pack or PackLayer is disabled so legacy save copies
        -- remain reversibly hidden without mutating map_symbols.bin.
        if ctx.mapText and type(PackManager.collectHistoricalHidePackIds) == "function" then
            local histPacks = PackManager.collectHistoricalHidePackIds()
            if #histPacks > 0 then
                ctx._packDupIndex = ctx._packDupIndex or buildPackDuplicateIndex(ctx)
                for _, pid in ipairs(histPacks) do
                    local defs = PackManager.collectPackDefinedSymbols(pid)
                    for _, item in ipairs(defs) do
                        hideStalePackDuplicate(ctx, nil, item.symbol, pid, false)
                    end
                end
            end
        end
        ctx._packDupIndex = nil

        for _,row in ipairs(GuideLayer.sync(ctx.mapUI,ctx.activatedIndex,ctx.masterOn)) do
            if row.item.kind=="icon" and not ctx.isTextureSymbolDefined(row.item.symbolId) then
                missingIcon(row.packId,row.item.symbolId)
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
    local eng = resolveEngine("registerEngineIntegration")
    if not eng or type(eng.registerSyncProvider) ~= "function" or type(eng.registerReloadHook) ~= "function" then
        return false
    end
    eng.registerSyncProvider(PROVIDER_ID, vectorPacksProvider)
    eng.registerReloadHook(PROVIDER_ID, function()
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

-- Reversibly hide an exact-identity duplicate already present on the map
-- (either an orphaned non-user pack symbol or an overlapping userDefined copy
-- from map_symbols.bin whose display is superseded by an enabled pack).
-- Never invokes missing Java getters (e.g. getLayerID on textures), never
-- mutates or deletes player symbols, and routes leases through CML_MapText so
-- disabling the pack, editing notes, or closing the map restores visibility.
local DUPLICATE_COORD_EPS = 0.02

local function safeSymCall(sym,name,default)
    if sym==nil then return default end
    local ok,found,v=pcall(function()
        local fn=sym[name]
        if type(fn)~="function" then return false end
        return true,fn(sym)
    end)
    if ok and found then return v end
    return default
end

local function duplicateBucketKey(bx,by)
    return tostring(bx)..":"..tostring(by)
end

function buildPackDuplicateIndex(ctx, includeSuppressed)
    if not ctx or not ctx.symAPI or not ctx.tracker then return nil end
    local n=safeSymCall(ctx.symAPI,"getSymbolCount",nil)
    if type(n)~="number" or n<=0 then return {} end
    local buckets={}
    for i=0,n-1 do
        local okS,candidate=pcall(function() return ctx.symAPI:getSymbolByIndex(i) end)
        local visible=candidate and safeSymCall(candidate,"isVisible",false)==true
        local suppressed=not visible and includeSuppressed==true and candidate and ctx.mapText
            and type(MapText.isSuppressedDuplicate)=="function"
            and MapText.isSuppressedDuplicate(ctx.mapText,candidate)==true
        if okS and candidate and safeSymCall(candidate,"isShared",true)==false
            and (visible or suppressed) then
            local okOwned,owned=pcall(function() return ctx.tracker:isOwned(ctx.symAPI,candidate) end)
            if okOwned and owned~=true then
                local isUser=safeSymCall(candidate,"isUserDefined",nil)
                local x,y=safeSymCall(candidate,"getWorldX",nil),safeSymCall(candidate,"getWorldY",nil)
                if type(isUser)=="boolean" and type(x)=="number" and type(y)=="number" then
                    local isText=safeSymCall(candidate,"isText",false)==true
                    local isTex=safeSymCall(candidate,"isTexture",false)==true
                    local entry
                    if isText and not isTex then
                        local untran=safeSymCall(candidate,"getUntranslatedText",nil)
                        if not isUser or untran==nil or untran=="" then
                            local txt=safeSymCall(candidate,"getTranslatedText",nil)
                            local layer=safeSymCall(candidate,"getLayerID",nil)
                            if type(txt)=="string" and txt~="" and type(layer)=="string" then
                                entry={sym=candidate,index=i,user=isUser,kind="text",x=x,y=y,text=txt,layer=layer}
                            end
                        end
                    elseif isTex and not isText then
                        local sid=safeSymCall(candidate,"getSymbolID",nil)
                        if type(sid)=="string" and sid~="" then
                            entry={sym=candidate,index=i,user=isUser,kind="texture",x=x,y=y,symbolId=sid}
                        end
                    end
                    if entry then
                        local key=duplicateBucketKey(math.floor(x+0.5),math.floor(y+0.5))
                        local list=buckets[key]
                        if not list then list={}; buckets[key]=list end
                        list[#list+1]=entry
                    end
                end
            end
        end
    end
    return buckets
end

-- Compatibility marker for static guards: hideStalePackDuplicate(ctx,committed,spec)
function hideStalePackDuplicate(ctx,committed,spec,packId,force)
    if not ctx or not spec or not ctx.symAPI or not ctx.tracker then return end
    if type(packId)~="string" then return end
    -- An enabled pack always owns the visible replacement and must suppress an
    -- exact save-file copy to avoid double rendering.  The opt-in historical
    -- switch is only needed for the second path, where the pack is already
    -- disabled or covered and there is no committed replacement to anchor the
    -- reversible lease.
    if committed==nil and force~=true then
        if type(PackManager.isHistoricalDuplicateHidden)~="function"
            or not PackManager.isHistoricalDuplicateHidden(packId) then return end
    end
    local kind=spec.kind
    if kind~="text" and kind~="texture" then return end
    local x=committed and safeSymCall(committed,"getWorldX",nil) or spec.x
    local y=committed and safeSymCall(committed,"getWorldY",nil) or spec.y
    if type(x)~="number" or type(y)~="number" then return end
    local text,layer,symbolId
    if kind=="text" then
        text=committed and safeSymCall(committed,"getTranslatedText",nil) or spec.text
        layer=committed and safeSymCall(committed,"getLayerID",nil) or spec.layerID or "text-note"
        if type(text)~="string" or text=="" or type(layer)~="string" then return end
    else
        symbolId=committed and safeSymCall(committed,"getSymbolID",nil) or spec.symbolId
        if type(symbolId)~="string" or symbolId=="" then return end
    end
    local buckets=ctx._packDupIndex
    if not buckets then buckets=buildPackDuplicateIndex(ctx) end
    if not buckets then return end
    local bx,by=math.floor(x+0.5),math.floor(y+0.5)
    for ox=-1,1 do
        for oy=-1,1 do
            local list=buckets[duplicateBucketKey(bx+ox,by+oy)]
            if list then
                for _,entry in ipairs(list) do
                    local candidate=entry.sym
                    local optInOnly=(committed==nil and force~=true)
                    if not entry.hidden and candidate~=committed and entry.kind==kind
                        and (not optInOnly or entry.user==true)
                        and math.abs(entry.x-x)<=DUPLICATE_COORD_EPS
                        and math.abs(entry.y-y)<=DUPLICATE_COORD_EPS then
                        local same=(kind=="text" and entry.text==text and entry.layer==layer)
                            or (kind=="texture" and entry.symbolId==symbolId)
                        if same then
                            local owned=false
                            local okOwned,v=pcall(function() return ctx.tracker:isOwned(ctx.symAPI,candidate) end)
                            if okOwned then owned=v==true end
                            if not owned and safeSymCall(candidate,"isVisible",false)==true then
                                local hid=false
                                if ctx.mapText and type(MapText.suppressDuplicate)=="function" then
                                    hid=MapText.suppressDuplicate(ctx.mapText,candidate)==true
                                elseif entry.user==false and committed~=nil then
                                    local okSet=pcall(function() candidate:setVisible(false) end)
                                    hid=okSet==true
                                end
                                if hid then entry.hidden=true end
                            end
                        end
                    end
                end
            end
        end
    end
end

local function historicalMatches(ctx,packId)
    if not ctx or type(packId)~="string" then return {} end
    local buckets=buildPackDuplicateIndex(ctx,true)
    if not buckets then return {} end
    local defs=(type(PackManager.collectPackDefinedSymbols)=="function" and PackManager.collectPackDefinedSymbols(packId)) or {}
    local found,seen={},{}
    for _,item in ipairs(defs) do
        if item.symbol then
            local spec=item.symbol
            local x,y=spec.x,spec.y
            local kind=spec.kind
            local text,layer,sid
            if kind=="text" then text,layer=spec.text,spec.layerID or "text-note"
            elseif kind=="texture" then sid=spec.symbolId end
            if type(x)=="number" and type(y)=="number" then
                local bx,by=math.floor(x+0.5),math.floor(y+0.5)
                for ox=-1,1 do for oy=-1,1 do
                    local list=buckets[duplicateBucketKey(bx+ox,by+oy)]
                    for _,entry in ipairs(list or {}) do
                        local identity=entry.user==true and entry.kind==kind
                            and ((kind=="text" and entry.text==text and entry.layer==layer)
                                or (kind=="texture" and entry.symbolId==sid))
                        local distance=math.max(math.abs(entry.x-x),math.abs(entry.y-y))
                        if identity and distance<=2 and not seen[entry.sym] then
                            seen[entry.sym]=true
                            entry.packSpec=spec
                            entry.packRegionId=item.regionId
                            entry.packSymbolId=spec.id
                            local changedFields={}
                            if distance>DUPLICATE_COORD_EPS then
                                changedFields[#changedFields+1]="x"
                                changedFields[#changedFields+1]="y"
                            end
                            local function changedNum(method,expected,key,eps)
                                local actual=safeSymCall(entry.sym,method,nil)
                                if type(actual)=="number" and type(expected)=="number" and math.abs(actual-expected)>(eps or .001) then
                                    changedFields[#changedFields+1]=key
                                end
                            end
                            changedNum("getScale",spec.scale,"scale")
                            changedNum("getRotation",spec.rotation,"rotation")
                            changedNum("getAnchorX",spec.anchorX,"anchorX")
                            changedNum("getAnchorY",spec.anchorY,"anchorY")
                            changedNum("getRed",spec.r,"r",.01)
                            changedNum("getGreen",spec.g,"g",.01)
                            changedNum("getBlue",spec.b,"b",.01)
                            changedNum("getAlpha",spec.a,"a",.01)
                            local mp=safeSymCall(entry.sym,"getMatchPerspective",nil)
                            if mp==nil then mp=safeSymCall(entry.sym,"isMatchPerspective",nil) end
                            if type(mp)=="boolean" and spec.matchPerspective~=nil and mp~=spec.matchPerspective then
                                changedFields[#changedFields+1]="matchPerspective"
                            end
                            if #changedFields>0 then
                                entry.diverged=true
                                entry.changedFields=changedFields
                            else
                                entry.diverged=false
                                entry.changedFields=nil
                            end
                            found[#found+1]=entry
                        end
                    end
                end end
            end
        end
    end
    return found
end

function Bootstrap.getHistoricalDuplicateStats(mapUI,packId)
    local ctx=Bootstrap._lastContext
    if not ctx or (mapUI and ctx.mapUI~=mapUI) then return 0,{} end
    local list=historicalMatches(ctx,packId)
    return #list,list
end

-- Embed a native-styled "Map Canvas" button directly inside ISWorldMapSymbols
-- immediately above addNoteBtn (below the symbol grid tab panel). Prefer
-- gently trimming spare empty rows at the bottom of panel.panel so total panel
-- height and lower mod controls (sketch/slider mods) never move or overflow;
-- fall back to shifting lower buttons only if a mega symbol pack fills all rows.
local function ensureVanillaCanvasEntry(mapUI)
    local panel=mapUI and mapUI.symbolsUI
    if not panel or not ISButton or not panel.addChild then return end
    local anchorBtn=panel.addNoteBtn or panel.removeBtn
    if not anchorBtn then
        if not panel._cmlVanillaEntryDiagnostic then
            panel._cmlVanillaEntryDiagnostic=true
            panel._cmlVanillaEntryDiagnosticReason="addNoteBtn_unavailable"
        end
        return
    end
    local spacing=UI_BORDER_SPACING or 6
    local b=panel._cmlAdvancedCanvasEntry
    if not b then
        local bx=anchorBtn.x or (spacing+1)
        local bw=anchorBtn.width or math.max(40,(panel.width or 180)-spacing*2-2)
        local bh=anchorBtn.height or 24
        b=ISButton:new(bx,math.max(0,(anchorBtn.y or 0)-bh-2),bw,bh,getText("UI_CML_BoardBar_canvasAdvanced"),panel,function()
            if CML.isCanvasEditing(mapUI) then return true end
            if panel.setCurrentTool then pcall(function() panel:setCurrentTool(nil) end) else panel.currentTool=nil end
            local wasVisible=not panel.isVisible or panel:isVisible()
            if CML.openCanvas and CML.openCanvas(mapUI) and panel.setVisible then
                mapUI._cmlRestoreSymbolsOnCanvasClose=wasVisible
                panel:setVisible(false)
            end
            return true
        end)
        b:initialise()
        for _,key in ipairs({"backgroundColor","backgroundColorMouseOver","backgroundColorPressed","textColor","font"}) do
            local v=anchorBtn[key]
            if type(v)=="table" then b[key]={r=v.r,g=v.g,b=v.b,a=v.a}
            elseif v~=nil then b[key]=v end
        end
        b.enable=true
        b.tooltip=nil
        if b.setEnable then b:setEnable(true) end
        b.borderColor={r=0.45,g=0.45,b=0.45,a=0.85}
        b.internal="CML_CANVAS"
        panel:addChild(b)
        panel._cmlAdvancedCanvasEntry=b
        mapUI._cmlAdvancedCanvasEntry=b
    end
    local bx=anchorBtn.x or (spacing+1)
    local bw=anchorBtn.width or math.max(40,(panel.width or 180)-spacing*2-2)
    local bh=anchorBtn.height or 24
    local editBtn=panel.editNoteBtn
    local compact=editBtn and editBtn.y and anchorBtn.y and ((editBtn.y-(anchorBtn.y+bh))<=4)
    local gapY=compact and 2 or 6
    local targetY=(anchorBtn.y or 0)-bh-gapY
    local tabPanel=panel.panel
    if tabPanel and tabPanel.y and tabPanel.height then
        local tabBottom=tabPanel.y+tabPanel.height
        local wantTabBottom=targetY-gapY
        if tabBottom>wantTabBottom then
            local tabHeaderH=tabPanel.tabHeight or (bh+2)
            local maxSymBottom=0
            if type(panel.buttonList)=="table" then
                for _,symBtn in ipairs(panel.buttonList) do
                    if symBtn and symBtn.y and symBtn.height then
                        local sb=symBtn.y+symBtn.height
                        if sb>maxSymBottom then maxSymBottom=sb end
                    end
                end
            end
            local minTabH=math.max(120,tabHeaderH+maxSymBottom+10)
            local desiredTabH=wantTabBottom-tabPanel.y
            if desiredTabH>=minTabH then
                if tabPanel.setHeight then tabPanel:setHeight(desiredTabH) else tabPanel.height=desiredTabH end
                if type(tabPanel.viewList)=="table" then
                    local viewH=math.max(40,desiredTabH-tabHeaderH)
                    for _,entry in ipairs(tabPanel.viewList) do
                        local view=entry and entry.view
                        if view then
                            if view.setHeight then view:setHeight(viewH) else view.height=viewH end
                        end
                    end
                end
            else
                -- Symbol tabs are packed full: keep tabPanel intact and shift lower controls cleanly.
                local by=tabBottom+gapY
                local shift=(by+bh+gapY)-(anchorBtn.y or 0)
                if shift>0 then
                    local anchorY=anchorBtn.y or 0
                    if type(panel.children)=="table" then
                        for _,ch in pairs(panel.children) do
                            if ch and ch~=b and ch~=tabPanel and type(ch.y)=="number" and ch.y>=anchorY then
                                if ch.setY then ch:setY(ch.y+shift) else ch.y=ch.y+shift end
                            end
                        end
                    end
                    local newH=(panel.height or 0)+shift
                    if panel.setHeight then panel:setHeight(newH) else panel.height=newH end
                    targetY=by
                end
            end
        end
    end
    if b.setX then b:setX(bx) else b.x=bx end
    if b.setY then b:setY(targetY) else b.y=targetY end
    if b.setWidth then b:setWidth(bw) else b.width=bw end
    if b.setHeight then b:setHeight(bh) else b.height=bh end
    if b.setTitle then b:setTitle(getText("UI_CML_BoardBar_canvasAdvanced")) end
    if b.setEnable then b:setEnable(true) else b.enable=true end
    b.tooltip=nil
    local toolbar=mapUI._cmlCanvasToolbar
    local busy=toolbar and (not toolbar.isVisible or toolbar:isVisible())
    if b.setVisible then b:setVisible(not busy and panel:isVisible()) end
end

function Bootstrap.installHooks()
    installSymbolChangeHook()
    if ISWorldMapSymbols and ISWorldMapSymbols.setCurrentTool and not CML._canvasSymbolHookInstalled then
        local setTool=ISWorldMapSymbols.setCurrentTool
        function ISWorldMapSymbols:setCurrentTool(tool,...)
            if tool and CML.isCanvasEditing(self.mapUI) then return end
            return setTool(self,tool,...)
        end
        CML._canvasSymbolHookInstalled=true
    end
    if CML._packsHooksInstalled then
        return true
    end
    if not ISWorldMap then
        return false
    end

    -- B42 draws the map before Lua prerender, then children, then Lua render.
    -- Keep canvas marks under native panels and the canvas dialogs.
    local origPrerender = ISWorldMap.prerender
    local function drawCanvas(self, ...)
        if isInGameSession() then
            local st=MapText.get(self)
            if not Visibility.paused(self) and not pcall(GuideLayer.render,self,st and st.guideFilter) then
                GuideLayer.reset(self)
                if st and st.guideFilter then MapText.pause(self) end
            end
            CanvasRuntime.render(self)
        end
        return ...
    end
    function ISWorldMap:prerender(...)
        if type(origPrerender) == "function" then
            return drawCanvas(self, origPrerender(self, ...))
        end
        return drawCanvas(self)
    end

    if type(ISWorldMap.render) == "function" then
        local origRender = ISWorldMap.render
        function ISWorldMap:render(...)
            local result = origRender(self, ...)
            if isInGameSession() then
                ensureVanillaCanvasEntry(self)
                PackManagerUI.renderQuickPins(self)
                PackEditor.renderOverlay(self)
                PackSession.renderOverlay(self)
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
                if CanvasRuntime.down(self,x,y,false) then return true end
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

    if type(ISWorldMap.onMouseDownOutside)=="function" then
        local outside=ISWorldMap.onMouseDownOutside
        function ISWorldMap:onMouseDownOutside(x,y,...)
            if isInGameSession() and SelectionTool.hasReview(self) then return true end
            if isInGameSession() and CanvasRuntime.down(self,x,y,true) then return true end
            return outside(self,x,y,...)
        end
    end

    if type(ISWorldMap.onMouseMove) == "function" then
        local origOnMouseMove = ISWorldMap.onMouseMove
        function ISWorldMap:onMouseMove(dx, dy, ...)
            if isInGameSession() and ((not self._cmlOutsideMove and CanvasRuntime.move(self,self:getMouseX(),self:getMouseY(),false)) or StyleEditor.mouse(self,"move") or SelectionTool.onWorldMapMouseMove(self)) then
                return true
            end
            return origOnMouseMove(self, dx, dy, ...)
        end
    end

    -- B42 delegates the outside callback back to onMouseMove.
    if type(ISWorldMap.onMouseMoveOutside)=="function" then
        local outside=ISWorldMap.onMouseMoveOutside
        function ISWorldMap:onMouseMoveOutside(dx,dy,...)
            if isInGameSession() and SelectionTool.hasReview(self) then return true end
            if isInGameSession() and CanvasRuntime.move(self,self:getMouseX(),self:getMouseY(),true) then return true end
            self._cmlOutsideMove=true
            local result=outside(self,dx,dy,...)
            self._cmlOutsideMove=nil
            return result
        end
    end

    if type(ISWorldMap.onMouseUp) == "function" then
        local origOnMouseUp = ISWorldMap.onMouseUp
        function ISWorldMap:onMouseUp(x, y, ...)
            if isInGameSession() and (CanvasRuntime.up(self,x,y,false) or StyleEditor.mouse(self,"up",x,y) or SelectionTool.onWorldMapMouseUp(self, x, y, false)) then
                return true
            end
            return origOnMouseUp(self, x, y, ...)
        end
    end

    if type(ISWorldMap.onMouseUpOutside) == "function" then
        local origOnMouseUpOutside = ISWorldMap.onMouseUpOutside
        function ISWorldMap:onMouseUpOutside(x, y, ...)
            if isInGameSession() and (CanvasRuntime.up(self,x,y,true) or StyleEditor.mouse(self,"outside",x,y) or SelectionTool.onWorldMapMouseUp(self, x, y, true)) then
                return true
            end
            return origOnMouseUpOutside(self, x, y, ...)
        end
    end

    if type(ISWorldMap.onMouseWheel) == "function" then
        local origOnMouseWheel = ISWorldMap.onMouseWheel
        function ISWorldMap:onMouseWheel(del, ...)
            if isInGameSession() and CanvasRuntime.wheel(self, del) then return true end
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
            if isInGameSession() and CanvasRuntime.right(self,x,y,true) then return true end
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
            if isInGameSession() and CanvasRuntime.right(self,x,y,false) then return true end
            local w=self._cmlDesk or self._cmlStyle
            if isInGameSession() and ((w and not Visibility.editorPaused(self,w)) or SelectionTool.onWorldMapRightMouseUp(self)) then
                return true
            end
            return origOnRightMouseUp(self, x, y, ...)
        end
    end

    local function closeTools(ui)
        ui._cmlCanvasEsc=nil
        CanvasRuntime.close(ui,true)
        SelectionTool.closeForWorldMap(ui)
    end
    if type(ISWorldMap.setVisible)=="function" then
        local visible=ISWorldMap.setVisible
        function ISWorldMap:setVisible(show,...)
            if show==false and not self._cmlClosingMap then closeTools(self) end
            return visible(self,show,...)
        end
    end
    if type(ISWorldMap.close) == "function" then
        -- Let vanilla tools, stash maps and other handlers consume B before guarding close.
        local joypadOwner
        if type(ISWorldMap.onJoypadDown) == "function" then
            local original = ISWorldMap.onJoypadDown
            local function restoreOwner(previous,ok,...)
                joypadOwner=previous
                if not ok then error((...)) end
                return ...
            end
            function ISWorldMap:onJoypadDown(button,...)
                if not (Joypad and button==Joypad.BButton and self.joyfocus and CanvasRuntime.isEditing(self)) then
                    return original(self,button,...)
                end
                local previous=joypadOwner
                joypadOwner=self
                return restoreOwner(previous,pcall(original,self,button,...))
            end
        end
        local origClose = ISWorldMap.close
        function ISWorldMap:close(...)
            if joypadOwner==self and not CanvasRuntime.canUserClose(self) then return false end
            closeTools(self)
            PackEditor.closeForWorldMap(self)
            local hadStyle=self._cmlStyle~=nil
            PackManagerUI.closeForWorldMap(self)
            if hadStyle and isInGameSession() then Engine.sync(self) end
            self._cmlClosingMap=true
            local result=origClose(self,...)
            self._cmlClosingMap=nil
            return result
        end
    end

    if type(ISWorldMap.isKeyConsumed) == "function" then
        local origIsKeyConsumed = ISWorldMap.isKeyConsumed
        function ISWorldMap:isKeyConsumed(key, ...)
            if isInGameSession() then
                if self._cmlCanvasEsc==key or CanvasRuntime.consumesKey(self,key) then return true end
                if key ~= ((Keyboard and Keyboard.KEY_ESCAPE) or 1) and PackManagerUI.consumesToolKeys(self) then return true end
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
                if key ~= ((Keyboard and Keyboard.KEY_ESCAPE) or 1) and PackManagerUI.consumesToolKeys(self) then return true end
                if self._cmlCanvasEsc==key then return true end
                if CanvasRuntime.key(self,key,false) then
                    if hasOnKeyRelease and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then self._cmlCanvasEsc=key end
                    return true
                end
                if SelectionTool.onKeyPress(self, key) then
                    if not hasOnKeyRelease and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
                        SelectionTool.onKeyRelease(self,key)
                    end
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
                if self._cmlCanvasEsc==key then
                    self._cmlCanvasEsc=nil
                    CanvasRuntime.key(self,key,true)
                    return true
                end
                if key ~= ((Keyboard and Keyboard.KEY_ESCAPE) or 1) and PackManagerUI.consumesToolKeys(self) then return true end
                if CanvasRuntime.key(self,key,true) then return true end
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
    GuideLayer.reset()
    CanvasRuntime.reset()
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
