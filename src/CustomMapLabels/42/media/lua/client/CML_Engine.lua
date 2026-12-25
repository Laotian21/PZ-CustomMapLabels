-- CustomMapLabels v3.0 Core -- Synchronization & Built-in Label Rendering Engine
-- Features:
--   * Managed ownership & PooledObject-safe cleanup via CML_SymbolTracker
--   * Cleanup failure guard (never duplicates symbols when removeSymbolByIndex fails)
--   * In-place per-instance vanilla rewrites via setUntranslatedText() (zero userDefined save pollution)
--   * Spatially matched, post-render, retryable suppression of overlapping third-party hardcoded texts
--   * Lightweight extension seams (registerSyncProvider / registerReloadHook) for optional addons
--   * Unified hot-reload entry point (Engine.reloadAll / CML.reloadAll)
-- Pure ASCII source code.

local Registry = require("CML_Registry")
local MapIndex = require("CML_MapIndex")
local Options = require("CML_Options")
local ModIndex = require("CML_ModIndex")
local SymbolTracker = require("CML_SymbolTracker")
local Layers=require("CML_ConstantLayers")
local Visibility=require("CML_Visibility")
local Personal=require("CML_PersonalLabels")
local Mine=require("CML_MyLabels")
local Templates=require("CML_AuthorTemplates")
local Theme=require("CML_Theme")
local Renderer=require("CML_LabelRenderer")
local MapText=require("CML_MapText")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Engine = {}
-- The UI can already have rendered the world map when OnGameStart fires.
-- Keep the ownership and restoration tables bound to the actual symbols API.
local boundSymbolsAPI = nil
local warnedUnmatched = false
Engine.vanillaSites = require("generated/CML_VanillaSites")
Engine.activeSites = {}
Engine.buildNames = {}
local siteKeys = {}
for _, site in pairs(Engine.vanillaSites) do siteKeys[site.sourceKey] = true end
Engine.SUPPRESS_RADIUS = 150 -- Max world-tile distance to consider a third-party text overlapping our label
Engine._dirty = true
Engine._tracker = SymbolTracker.new(true)
Engine._rewritesBySymbol = {}         -- [sym] = { api, originalText, rewriteKey, fingerprint }
Engine._rewriteFallbackByKeyPos = {}  -- [rewriteKey .. "@" .. posKey] = originalText
Engine._suppressedOriginals = {}      -- [canonicalKey] = array of captured original symbol props
Engine._pendingLeakedRestores = {}    -- array of { sym, api, origProps, baseFp } awaiting repair (B3)
Engine._hiddenTowns = {}
Engine._missingIconsByPack = {}       -- Optional diagnostics map populated by expansion providers
Engine._renderDiagnostics = {}
Engine._draftTranslations = {}        -- [key] = { en = str, cn = str } for instant in-game author draft preview
Engine._activeLabelOverlay = {}
Engine._syncProviders = {}            -- [id] = { beforeSync?, render?, resetSession? }
Engine._reloadHooks = {}              -- [id] = function(mapUI) -> ok, err
Engine._lastSyncStats = {
    builtinRendered = 0,
    packTextRendered = 0,
    packTextureRendered = 0,
    packIconsMissing = 0,
    packSymbolsFailed = 0,
    cleanupFailures = 0,
    rollbackFailures = 0,
}

local function buildPositionKey(x, y)
    return tostring(math.floor((x or 0) + 0.5)) .. ":" .. tostring(math.floor((y or 0) + 0.5))
end

local function safeCall(obj, methodName)
    if obj == nil then
        return false, nil
    end
    local ok, found, res = pcall(function()
        local fn = obj[methodName]
        if type(fn) ~= "function" then
            return false
        end
        return true, fn(obj)
    end)
    if not ok or not found then
        return false, nil
    end
    return true, res
end

local syncRevision=0
function Engine.getSyncRevision() return syncRevision end

function Engine.isDirty()
    return Engine._dirty
end

function Engine.getTrackedCount()
    return Engine._tracker:getCount()
end

local function countMapEntries(tbl)
    local n = 0
    for _ in pairs(tbl) do
        n = n + 1
    end
    return n
end

local function buildSuppressedSnapshotKey(origProps)
    return table.concat({
        tostring(origProps.originalText or ""),
        tostring(origProps.layerID or ""),
        buildPositionKey(origProps.x, origProps.y),
    }, "|")
end

local function matchesTrackedRewrite(symAPI, sym, rec)
    if not rec or rec.api ~= symAPI then
        return false
    end
    local protected,known=SymbolTracker.protectionStatus(sym)
    if not known then return false,true end
    if protected then return false end
    local fp, okFp = SymbolTracker.buildFingerprint(sym)
    return okFp and fp == rec.fingerprint,not okFp
end

function Engine.hasActiveTrackedState()
    return Engine._tracker:getCount() > 0 or countMapEntries(Engine._rewritesBySymbol) > 0
        or countMapEntries(Engine._hiddenTowns) > 0
end

-- Read-only export exclusion check (P3a B1 + P3.1 I3 + P3.2 I1):
-- Returns (excluded: bool, reason: "cml_managed" | "identity_read_error" | nil).
-- Matches rec.api + rec.sym FIRST so pending leaks never interfere with unrelated player symbols;
-- when a matching pending leak lacks fullFp or identity getters fail, returns "identity_read_error"
-- so the exporter excludes the symbol AND marks the scan incomplete.
function Engine.hasSymbolRecord(symAPI,sym)
    return Engine._tracker:hasRecord(symAPI,sym)
end

-- Reconfirm both provider and identity before a map-pick can expose a
-- read-only catalog/pack record. Private author drafts are never sources.
function Engine.verifyMapSource(api,sym,kind,key)
    if type(key)~="string" then return false end
    if kind=="pack" then return Engine._tracker:verifiedSource(api,sym,"vector_packs")==key end
    if kind=="label" and key:sub(1,8)=="catalog/" then
        return Engine._tracker:verifiedSource(api,sym,"cml_catalog")=="__builtin__/"..key:sub(9)
    end
    if kind=="label" and key:sub(1,5)=="site/" then
        local r=Engine._rewritesBySymbol[sym]
        return matchesTrackedRewrite(api,sym,r) and key=="site/"..r.rewriteKey.."/"..buildPositionKey(sym:getWorldX(),sym:getWorldY())
    end
    return false
end
function Engine.isExportExcluded(symAPI, sym)
    if symAPI == nil or sym == nil then
        return true, "identity_read_error"
    end
    local okOwned, isOwned = pcall(function() return Engine._tracker:isOwned(symAPI, sym) end)
    if not okOwned then
        return true, "identity_read_error"
    end
    if isOwned then
        return true, "cml_managed"
    end
    if #Engine._pendingLeakedRestores > 0 then
        local matchedRec = nil
        for i = 1, #Engine._pendingLeakedRestores do
            local rec = Engine._pendingLeakedRestores[i]
            if rec and rec.api == symAPI and rec.sym == sym then
                matchedRec = rec
                break
            end
        end
        if matchedRec then
            local okShared, curShared = safeCall(sym, "isShared")
            if not okShared or type(curShared) ~= "boolean" then
                return true, "identity_read_error"
            end
            if curShared == true then
                return false, nil -- Leaked restores are always non-shared; shared symbol is a recycled player note
            end
            local okUser, curUser = safeCall(sym, "isUserDefined")
            if not okUser or type(curUser) ~= "boolean" then
                return true, "identity_read_error"
            end
            if matchedRec.expectedUserDefined ~= nil and curUser ~= matchedRec.expectedUserDefined then
                return false, nil
            end
            if matchedRec.fullFp == nil then
                return true, "identity_read_error"
            end
            local fp, okFp = SymbolTracker.buildFingerprint(sym)
            if not okFp then
                return true, "identity_read_error"
            end
            if fp == matchedRec.fullFp then
                return true, "cml_managed"
            end
        end
    end
    return false, nil
end

-- Check whether ANY tracked symbol OR tracked vanilla rewrite is still alive.
-- Returns true conservatively on transient enumeration errors (B1).
function Engine.areTrackedSymbolsAlive(mapUI)
    local symAPI = Engine._resolveMapSymbolsAPI(mapUI)
    if not symAPI then
        return true
    end
    local hasTracker = Engine._tracker:getCount() > 0
    local hasRewrites = countMapEntries(Engine._rewritesBySymbol) > 0
    -- With only native towns on the map, a visibility change may be our sole anchor.
    local hiddenOnly = not hasTracker and not hasRewrites
    if hiddenOnly and countMapEntries(Engine._hiddenTowns) == 0 then
        return true
    end
    if hasTracker and Engine._tracker:hasAnyTrackedAlive(symAPI) then
        return true
    end
    if hasRewrites or hiddenOnly then
        local okCount, total = safeCall(symAPI, "getSymbolCount")
        if not okCount or type(total) ~= "number" then
            return true
        end
        for i = 0, total - 1 do
            local okSym, cur = pcall(function() return symAPI:getSymbolByIndex(i) end)
            if not okSym then
                return true
            end
            if cur ~= nil then
                local rec = Engine._rewritesBySymbol[cur]
                if rec then
                    local matches,unknown=matchesTrackedRewrite(symAPI,cur,rec)
                    if matches or unknown then return true end
                end
                local hidden = hiddenOnly and Engine._hiddenTowns[cur]
                if hidden and hidden.api == symAPI and not SymbolTracker.isProtectedSymbol(cur) then
                    local ok, visible = safeCall(cur, "isVisible")
                    local fp, reliable = SymbolTracker.buildFingerprint(cur)
                    if not ok or not reliable or (not visible and fp == hidden.fp) then return true end
                end
            end
        end
    end
    return false
end

-- Called when official annotations were genuinely wiped (e.g. reinitDefaultAnnotations).
-- Preserves _suppressedOriginals and _rewritesBySymbol (both self-reconcile safely in Engine.sync)
-- so external deletion of the last tracked symbol never loses third-party or rewrite restoration data (B1).
function Engine.onAnnotationsReinitialized()
    MapText.reset()
    Engine._tracker:invalidate()
    Engine._dirty = true
end

local function sortedKeys(tbl)
    local out = {}
    for k, _ in pairs(tbl) do
        out[#out + 1] = k
    end
    table.sort(out)
    return out
end

function Engine.registerSyncProvider(id, provider)
    if type(id) ~= "string" or id == "" or type(provider) ~= "table" then
        return false
    end
    Engine._syncProviders[id] = provider
    Engine._dirty = true
    return true
end

function Engine.unregisterSyncProvider(id)
    if type(id) ~= "string" then
        return false
    end
    Engine._syncProviders[id] = nil
    Engine._dirty = true
    return true
end

function Engine.registerReloadHook(id, fn)
    if type(id) ~= "string" or id == "" or type(fn) ~= "function" then
        return false
    end
    Engine._reloadHooks[id] = fn
    return true
end

function Engine.unregisterReloadHook(id)
    if type(id) ~= "string" then
        return false
    end
    Engine._reloadHooks[id] = nil
    return true
end

function Engine.resetSession()
    MapText.reset()
    Engine._activeLabelOverlay = {}
    syncRevision=syncRevision+1
    Visibility.reset()
    Personal.reset()
    Mine.reset()
    MapIndex.invalidate(true)
    boundSymbolsAPI = nil
    Engine.activeSites = {}
    Engine._hiddenTowns = {}
    warnedUnmatched = false
    Engine._dirty = true
    -- A menu transition can bypass ISWorldMap:close. Drop only this
    -- editor's verified sample while the old API binding is still valid.
    local panel=ISWorldMap_instance and ISWorldMap_instance._cmlAuthorStyle
    local tracker=Engine._tracker
    if panel and tracker.api and Engine._resolveMapSymbolsAPI(ISWorldMap_instance)==tracker.api then
        pcall(tracker.cleanup,tracker,tracker.api,function(rec)
            return rec.packId=="__author__" and rec.styleToken~=nil
        end)
    end
    tracker:invalidate()
    tracker.diagnosticExclusions={}
    Engine._rewritesBySymbol = {}
    Engine._rewriteFallbackByKeyPos = {}
    Engine._suppressedOriginals = {}
    Engine._pendingLeakedRestores = {}
    Engine._missingIconsByPack = {}
    Engine._renderDiagnostics = {}
    for _, pid in ipairs(sortedKeys(Engine._syncProviders)) do
        local provider = Engine._syncProviders[pid]
        if provider and type(provider.resetSession) == "function" then
            pcall(provider.resetSession)
        end
    end
end

function Engine.buildActivatedModsIndex()
    return ModIndex.buildFromGame()
end

function Engine.isAnyModIdActivated(modIds, activatedIndex)
    return ModIndex.isAnyActivated(modIds, activatedIndex)
end

-- Check MapSymbolDefinitions before creating texture symbols to prevent missing-icon crashes.
function Engine.isTextureSymbolDefined(symbolId)
    if type(symbolId) ~= "string" or symbolId == "" then
        return false
    end
    if not MapSymbolDefinitions then
        return false
    end
    local ok, def = pcall(function()
        local inst = MapSymbolDefinitions.getInstance()
        if not inst then
            return nil
        end
        return inst:getSymbolById(symbolId)
    end)
    return ok and def ~= nil
end

function Engine.setMissingIcons(missingByPack)
    Engine._missingIconsByPack = type(missingByPack) == "table" and missingByPack or {}
end

function Engine.getMissingIcons()
    local copy = {}
    for packId, list in pairs(Engine._missingIconsByPack) do
        local arr = {}
        for i = 1, #list do
            arr[i] = list[i]
        end
        copy[packId] = arr
    end
    return copy
end

function Engine.getRenderDiagnostics()
    local copy = {}
    for i = 1, #Engine._renderDiagnostics do
        local d = Engine._renderDiagnostics[i]
        copy[i] = {
            level = d.level,
            code = d.code,
            packId = d.packId,
            uid = d.uid,
            message = d.message,
        }
    end
    return copy
end

function Engine.getLastSyncStats()
    local s = Engine._lastSyncStats
    return {
        builtinRendered = s.builtinRendered,
        hiddenTowns = s.hiddenTowns or 0,
        townFailures = s.townFailures or 0,
        packTextRendered = s.packTextRendered,
        packTextureRendered = s.packTextureRendered,
        packIconsMissing = s.packIconsMissing,
        packSymbolsFailed = s.packSymbolsFailed,
        cleanupFailures = s.cleanupFailures,
        rollbackFailures = s.rollbackFailures,
    }
end

local Locale=require("CML_Locale")
local isChineseRuntimeLocale=Locale.isChinese

function Engine.setDraftTranslation(key, cnText, enText)
    if type(key) ~= "string" or key == "" then
        return false
    end
    local cn = (type(cnText) == "string" and cnText ~= "") and cnText or nil
    local en = (type(enText) == "string" and enText ~= "") and enText or nil
    if not cn and not en then
        Engine._draftTranslations[key] = nil
        return false
    end
    Engine._draftTranslations[key] = {
        -- Keep the two languages sparse. The primary display may fall back
        -- to the other language, but the optional English subtitle must only
        -- use a real English value and never repeat a Chinese-only draft.
        cn = cn,
        en = en,
    }
    Engine._dirty = true
    return true
end

function Engine.localDraftName(pair)
    if isChineseRuntimeLocale() then return pair.cn or pair.en end
    return pair.en or pair.cn
end

function Engine.getDraftDisplayText(key)
    local rec=Engine._draftTranslations[key]
    if rec then return Engine.localDraftName(rec) end
    local pair=Engine.buildNames[key]
    if not pair or pair.authorOnly then return nil end
    local value=Engine.localDraftName(pair)
    local cached=getTextOrNull and getTextOrNull(key)
    if cached==value then return nil end
    -- Do not replace an independent localization with our English fallback.
    local lang=isChineseRuntimeLocale() and "cn" or "en"
    if cached and getTextOrNull("UI_CML_Author_"..lang.."_"..key)==value then return nil end
    return value
end

-- Exchange data only. Retain ownership records so sync can reconcile
-- removed labels and restore native symbols at their original positions.
function Engine.exchangeBuild(nextBuild)
    local old={registry=Registry.exchange(nextBuild.registry),sites=Engine.vanillaSites,
        names=Engine.buildNames,drafts=Engine._draftTranslations,active=Engine.activeSites}
    Engine.vanillaSites,Engine.buildNames=nextBuild.sites,nextBuild.names
    Engine.activeSites,Engine._draftTranslations=nextBuild.active,nextBuild.drafts
    siteKeys={}
    for _,site in pairs(Engine.vanillaSites) do siteKeys[site.sourceKey]=true end
    Engine._dirty=true
    return old
end

function Engine.clearDraftTranslations()
    Engine._draftTranslations = {}
    Engine._dirty = true
end

local function addRenderDiag(level, code, packId, uid, message)
    Engine._renderDiagnostics[#Engine._renderDiagnostics + 1] = {
        level = level,
        code = code,
        packId = packId or "",
        uid = uid or "",
        message = message or "",
    }
end

Engine.addRenderDiagnostic = addRenderDiag

-- Exception-isolated property capture (I2): returns (props, nil) or (nil, err).
local function captureSymbolPropsSafe(sym)
    local ok, res = pcall(function()
        return {
            x = sym:getWorldX(),
            y = sym:getWorldY(),
            layerID = (type(sym.getLayerID) == "function") and sym:getLayerID() or nil,
            r = sym:getRed(),
            g = sym:getGreen(),
            b = sym:getBlue(),
            a = sym:getAlpha(),
            scale = sym:getScale(),
            rotation = sym:getRotation(),
            anchorX = sym:getAnchorX(),
            anchorY = sym:getAnchorY(),
            matchPerspective = sym:isMatchPerspective(),
            applyZoom = sym:isApplyZoom(),
            minZoom = sym:getMinZoom(),
            maxZoom = sym:getMaxZoom(),
            userDefined = false,
        }
    end)
    if not ok then
        return nil, tostring(res)
    end
    return res, nil
end

local function applySymbolProps(sym, props)
    sym:setRGBA(props.r, props.g, props.b, props.a)
    sym:setScale(props.scale)
    sym:setRotation(props.rotation)
    sym:setAnchor(props.anchorX, props.anchorY)
    sym:setMatchPerspective(props.matchPerspective)
    sym:setApplyZoom(props.applyZoom)
    sym:setMinZoom(props.minZoom)
    sym:setMaxZoom(props.maxZoom)
    if props.x ~= nil and props.y ~= nil and type(sym.setPosition) == "function" then
        sym:setPosition(props.x, props.y)
    end
    if props.userDefined ~= nil and type(sym.setUserDefined) == "function" then
        sym:setUserDefined(props.userDefined == true)
    end
end

Engine.applySymbolProps = applySymbolProps

function Engine._resolveMapSymbolsAPI(mapUI)
    local target = mapUI or ISWorldMap_instance
    if not target or not target.javaObject then
        return nil
    end
    local okMap, mapAPI = pcall(function() return target.javaObject:getAPIv3() end)
    if not okMap or not mapAPI then
        return nil
    end
    local okSym, symAPI = pcall(function() return mapAPI:getSymbolsAPIv2() end)
    if not okSym then
        return nil
    end
    return symAPI
end

-- Deduplicated snapshot recorder for suppressed originals (B3).
local function recordSuppressedOriginal(canonicalKey, origProps)
    Engine._suppressedOriginals[canonicalKey] = Engine._suppressedOriginals[canonicalKey] or {}
    local list = Engine._suppressedOriginals[canonicalKey]
    local dedupeKey = buildSuppressedSnapshotKey(origProps)
    for i = 1, #list do
        if buildSuppressedSnapshotKey(list[i]) == dedupeKey then
            return
        end
    end
    list[#list + 1] = origProps
end

-- Check if an equivalent non-user original symbol is already present on symAPI (prevents duplicate restores after reinit) (B3).
local function hasEquivalentOriginalPresent(symAPI, origProps)
    local okC, total = safeCall(symAPI, "getSymbolCount")
    if not okC or type(total) ~= "number" then
        return false
    end
    local targetKey = buildSuppressedSnapshotKey(origProps)
    for i = 0, total - 1 do
        local okS, sym = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if okS and sym and not SymbolTracker.isProtectedSymbol(sym) then
            local okT, isText = safeCall(sym, "isText")
            if okT and isText == true then
                local okU, untran = safeCall(sym, "getUntranslatedText")
                local okL, layerId = safeCall(sym, "getLayerID")
                local okX, wx = safeCall(sym, "getWorldX")
                local okY, wy = safeCall(sym, "getWorldY")
                if okU and okL and okX and okY then
                    local curKey = table.concat({
                        tostring(untran or ""),
                        tostring(layerId or ""),
                        buildPositionKey(wx, wy),
                    }, "|")
                    if curKey == targetKey then
                        return true
                    end
                end
            end
        end
    end
    return false
end

-- Returns (ok, err, leakedInfoOrNil) (B3):
-- leakedInfoOrNil is { sym, api, origProps, baseFp } when creation succeeded, setUserDefined/style failed,
-- AND revert remove ALSO failed, allowing the next sync to verify identity and repair userDefined=false cleanly.
local function restoreSingleSuppressedSymbol(symAPI, origProps)
    if hasEquivalentOriginalPresent(symAPI, origProps) then
        return true, nil, nil
    end
    local okAdd, restored = pcall(function()
        return symAPI:addUntranslatedText(origProps.originalText, origProps.layerID or "text-place", origProps.x, origProps.y)
    end)
    if not okAdd or not restored then
        return false, "addUntranslatedText failed: " .. tostring(restored), nil
    end

    local function tryRevertAdded()
        local okC, total = safeCall(symAPI, "getSymbolCount")
        if okC and type(total) == "number" then
            for i = total - 1, 0, -1 do
                local okS, cur = pcall(function() return symAPI:getSymbolByIndex(i) end)
                if okS and cur == restored then
                    local rmOk = pcall(function() symAPI:removeSymbolByIndex(i) end)
                    return rmOk == true
                end
            end
        end
        return false
    end

    local function buildLeakInfo()
        local fullFp, fullOk = SymbolTracker.buildFingerprint(restored)
        local okUser, wasUser = safeCall(restored, "isUserDefined")
        local expectedUser = nil
        if okUser and type(wasUser) == "boolean" then
            expectedUser = wasUser
        end
        return {
            sym = restored,
            api = symAPI,
            origProps = origProps,
            fullFp = fullOk and fullFp or nil,
            expectedUserDefined = expectedUser,
        }
    end

    -- Immediately clear userDefined=true before styling so a style throw never pollutes player save
    local okClear, clearErr = pcall(function()
        restored:setUserDefined(false)
    end)
    if not okClear or SymbolTracker.isProtectedSymbol(restored) then
        local reverted = tryRevertAdded()
        local leakInfo = nil
        if not reverted then
            leakInfo = buildLeakInfo()
        end
        return false, "failed to clear userDefined on restored symbol: " .. tostring(clearErr), leakInfo
    end
    local okStyle, styleErr = pcall(applySymbolProps, restored, origProps)
    if not okStyle then
        local reverted = tryRevertAdded()
        local leakInfo = nil
        if not reverted then
            leakInfo = buildLeakInfo()
        end
        return false, "failed to apply props on restored symbol: " .. tostring(styleErr), leakInfo
    end
    return true, nil, nil
end

-- Repair any previously leaked restored original symbols once the B42 API recovers (B2/Important).
-- Verifies exact symAPI + wrapper reference + FULL structural fingerprint + non-shared before repairing.
-- Distinguishes transient getter throws (keep for retry & report failure) from confirmed mismatches (drop & preserve).
local function repairPendingLeakedRestores(symAPI)
    if #Engine._pendingLeakedRestores == 0 then
        return 0
    end
    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or type(total) ~= "number" then
        return #Engine._pendingLeakedRestores
    end

    local presentMap = {}
    local enumErrors = 0
    for i = 0, total - 1 do
        local okS, cur = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if not okS then
            enumErrors = enumErrors + 1
        elseif cur ~= nil then
            presentMap[cur] = true
        end
    end

    local stillPending = {}
    local repairFailures = 0

    for _, entry in ipairs(Engine._pendingLeakedRestores) do
        if entry.api ~= symAPI then
            -- Different map API instance: stale ref cannot be repaired here
        elseif presentMap[entry.sym] then
            if not entry.fullFp or entry.expectedUserDefined == nil then
                -- Never had a reliable full fingerprint + userDefined state: conservatively preserve
            else
                local okShared, isShared = safeCall(entry.sym, "isShared")
                local okUser, curUser = safeCall(entry.sym, "isUserDefined")
                local curFull, fullOk = SymbolTracker.buildFingerprint(entry.sym)
                if (not okShared) or (not okUser) or (not fullOk) then
                    -- Transient getter read error: keep pending & report failure so next sync retries cleanly
                    stillPending[#stillPending + 1] = entry
                    repairFailures = repairFailures + 1
                elseif isShared == false and curUser == entry.expectedUserDefined and curFull == entry.fullFp then
                    local okClear = pcall(function() entry.sym:setUserDefined(false) end)
                    local okProps = okClear and (not SymbolTracker.isProtectedSymbol(entry.sym))
                        and pcall(applySymbolProps, entry.sym, entry.origProps)
                    if not okProps then
                        stillPending[#stillPending + 1] = entry
                        repairFailures = repairFailures + 1
                    end
                end
                -- Confirmed shared, userDefined mismatch, or full fingerprint mismatch: drop cleanly & preserve foreign symbol!
            end
        elseif enumErrors > 0 then
            stillPending[#stillPending + 1] = entry
            repairFailures = repairFailures + 1
        end
    end

    Engine._pendingLeakedRestores = stillPending
    return repairFailures
end

-- In-place text mutation via B42 WorldMapTextSymbolV2:setUntranslatedText() (B1).
-- Preserves original object, styles, and userDefined=false with zero risk of save pollution.
local function setRewriteText(sym, newText, plain)
    if not sym or type(newText) ~= "string" or newText == "" then
        return false, "invalid symbol or text"
    end
    local ok, err = pcall(function()
        if plain then sym:setTranslatedText(newText); return end
        if type(sym.setUntranslatedText) ~= "function" then
            error("missing setUntranslatedText")
        end
        sym:setUntranslatedText(newText)
    end)
    if not ok then
        return false, tostring(err)
    end
    return true, nil
end

-- Only bind a built-in annotation at its known original position and layer.
-- Repeated river names are separate sites. Never store Java objects in the UI.
local function getVanillaSite(sym, text, previous, plain)
    if previous and previous.siteId then return previous.siteId, previous.originalSite end
    local source = previous and previous.originalText or text
    local key = Registry.rewritesExact[source] or source
    if not siteKeys[key] then return end
    local okX, x = safeCall(sym, "getWorldX")
    local okY, y = safeCall(sym, "getWorldY")
    if not okX or not okY or type(x) ~= "number" or type(y) ~= "number" then return end
    if x ~= math.floor(x) or y ~= math.floor(y) then return end
    local id = tostring(x) .. "_" .. tostring(y)
    local site = Engine.vanillaSites[id]
    if not site or site.sourceKey ~= key or (site.plain == true) ~= plain then return end
    local okLayer, layer = safeCall(sym, "getLayerID")
    local okScale, scale = safeCall(sym, "getScale")
    if not okLayer or layer ~= site.layerID or not okScale or type(scale) ~= "number" then return end
    local original=captureSymbolPropsSafe(sym)
    if not original then return end
    original.text,original.plain=source,plain
    return id,original
end

-- Native sites keep their player flags. Only touch a style group
-- if this or the preceding override supplied it. Inherit from the original,
-- never from the last edited value, including when reverting a partial write.
local function applySite(symAPI, sym, id, original, edit, currentText, wasPlain, constant, pinned)
    local text = original.text
    local usePlain = original.plain
    if edit and edit.personalText then
        text,usePlain=edit.personalText,true
    elseif edit and not edit.keepText then
        local preview = Engine.getDraftDisplayText(edit.key)
        usePlain = preview ~= nil
        text = preview or edit.key
        if not SymbolTracker.isTrackableText(text) then return false end
    end
    local dest = edit or original
    local old = captureSymbolPropsSafe(sym)
    if not old or not SymbolTracker.buildFingerprint(sym) then return false end
    local previous=Engine._rewritesBySymbol[sym]
    local prior=previous and previous.siteStyle
    local function changed(k)
        return (edit and edit[k]~=nil) or (prior and prior[k]~=nil)
    end
    local function write(target, label, plain, layer)
        if layer or (previous and previous.constantLayer) or constant then
            local restore=target==old and old.layerID or original.layerID
            sym:setLayerID(layer or restore)
        end
        if plain then sym:setTranslatedText(label) else sym:setUntranslatedText(label) end
        if changed("rotation") then sym:setRotation(target.rotation or original.rotation) end
        if changed("anchorX") or changed("anchorY") then
            sym:setAnchor(target.anchorX or original.anchorX,target.anchorY or original.anchorY)
        end
        if changed("r") or changed("g") or changed("b") or changed("a") then
            sym:setRGBA(target.r or original.r,target.g or original.g,target.b or original.b,target.a or original.a)
        end
        if constant or (previous and previous.constantLayer) or changed("minZoom") or changed("maxZoom") then
            sym:setMinZoom(layer and pinned and 0 or target.minZoom or original.minZoom)
            sym:setMaxZoom(layer and pinned and 24 or target.maxZoom or original.maxZoom)
        end
        sym:setScale(target.scale)
        sym:setPosition(target.x, target.y)
    end
    if edit and (edit.personalText or edit.personalNames or Engine._draftTranslations[edit.key]) then
        Engine._tracker.diagnosticExclusions[sym]=symAPI
    end
    local success, fp = pcall(function()
        write(dest, text, usePlain, constant)
        local current = SymbolTracker.buildFingerprint(sym)
        if not current then error("unreadable site after change") end
        return current
    end)
    if not success then
        local reverted = pcall(write, old, currentText, wasPlain)
        addRenderDiag("error", "SITE_UPDATE_FAILED", "", id, tostring(fp) .. " restored=" .. tostring(reverted))
        return false
    end
    if edit then
        Engine._rewritesBySymbol[sym] = {
            api = symAPI, originalText = original.text, rewriteKey = edit.key,
            fingerprint = fp, siteId = id, originalSite = original, siteStyle = edit, constantLayer=constant,
        }
    else
        Engine._rewritesBySymbol[sym] = nil
    end
    return true
end

local function isWithinSuppressionRadius(sx, sy, placements)
    if type(sx) ~= "number" or type(sy) ~= "number" or type(placements) ~= "table" then
        return false
    end
    local r2 = Engine.SUPPRESS_RADIUS * Engine.SUPPRESS_RADIUS
    for _, pos in ipairs(placements) do
        local dx = sx - pos.x
        local dy = sy - pos.y
        if (dx * dx + dy * dy) <= r2 then
            return true
        end
    end
    return false
end

-- P3.6.2: keep native towns in their original symbol objects. Only our
-- own visibility changes may be undone, never a player's or another mod's.
local Town = {}

local function setTownVisible(sym, value)
    local ok, result = pcall(function()
        sym:setVisible(value)
        return sym:isVisible()
    end)
    return ok and result == value
end

function Town.restore(api, sym)
    local rec = Engine._hiddenTowns[sym]
    if not rec then return true end
    local protected, known = SymbolTracker.protectionStatus(sym)
    if not known then return false end
    if rec.api == api and not protected then
        local fp, reliable = SymbolTracker.buildFingerprint(sym)
        if not reliable then return false end
        if fp == rec.fp then
            -- isVisible also checks the game's PlaceNames option, so a false
            -- readback cannot prove that setVisible(true) failed.
            if not pcall(function() sym:setVisible(true) end) then return false end
        end
    end
    Engine._hiddenTowns[sym] = nil
    return true
end

-- Retain only scalar observations from the existing town scan. Never
-- expose symbol wrappers or infer successful rendering from an option.
function Engine.authorTownFacts(ui,index)
    local facts=ui and ui._cmlTownFacts
    if not facts or Engine.isDirty() or not index or facts.revision~=MapIndex.revision()
        or not boundSymbolsAPI or Engine._resolveMapSymbolsAPI(ui)~=boundSymbolsAPI then return end
    return facts
end

local function townName(text)
    return Registry.singleLine(text):lower()
end

-- Match explicit keys and localized names, never a substring or Workshop ID.
local function townAliases(label)
    local names = {}
    local function add(value)
        if value and value ~= "" then
            local name = townName(value)
            if SymbolTracker.isTrackableText(name) then names[name] = true end
        end
    end
    add(label.key)
    add(label.text and label.text.en)
    add(label.text and label.text.cn)
    add(Engine.getDraftDisplayText(label.key))
    if getTextOrNull then
        add(getTextOrNull(label.key))
        add(getTextOrNull("UI_CML_Author_en_" .. label.key))
        add(getTextOrNull("UI_CML_Author_cn_" .. label.key))
    end
    return names
end

local function belongsTo(entry, ids)
    for _, id in ipairs(ids or {}) do
        if Registry.trimLeadingSlash(id) == entry.modId then return true end
    end
    return false
end

local function catalogKnows(state, entry, name)
    if not state.catalog[entry] then
        local names = {}
        local mod = MapIndex.catalog(entry)
        if mod then
            for _, label in ipairs(mod.labels) do
                if label.type == "Town" and label.key then
                    for alias in pairs(townAliases(label)) do names[alias] = true end
                end
            end
        end
        state.catalog[entry] = names
    end
    return state.catalog[entry][name]
end

function Town.observe(state, sym, text, siteId, originalSite)
    local ox, x = safeCall(sym, "getWorldX")
    local oy, y = safeCall(sym, "getWorldY")
    if not ox or not oy or type(x) ~= "number" or type(y) ~= "number" then
        state.incomplete = true
        return
    end
    local owner, cell = MapIndex.at(x,y)
    if not owner then return end
    local ok, visible = safeCall(sym, "isVisible")
    local okScale, scale = safeCall(sym, "getScale")
    if not ok or type(visible) ~= "boolean" or not okScale or type(scale) ~= "number" then
        state.incomplete = true
        return
    end
    if not visible or scale <= 0 then return end
    local name = townName(text)
    if not SymbolTracker.isTrackableText(name) then
        if name ~= "" then state.incomplete = true end
        return
    end
    local lower = false
    if siteId then
        -- Only exact, catalogued native towns can be attributed to vanilla.
        -- Keep author-edited sites under the existing per-instance editor.
        if not Engine.vanillaSites[siteId] or Engine.vanillaSites[siteId].override or not MapIndex.nativeHidden(originalSite.x,originalSite.y,nil) then return end
        lower = true
    elseif #cell.maps > 1 and not catalogKnows(state,owner,name) then
        -- A name from a lower mod must be positively identified in its
        -- catalog at this position. Unknown names remain untouched.
        for _, other in ipairs(cell.maps) do
            if other.rank > owner.rank and catalogKnows(state,other,name)
                and MapIndex.nativeHidden(x,y,{other.modId}) then
                lower = true
                break
            end
        end
    end
    if not lower then state.occupied[owner] = true end
    local fp, reliable = SymbolTracker.buildFingerprint(sym)
    if not reliable or not fp then state.incomplete = true; return end
    state.candidates[#state.candidates+1] = {sym=sym, owner=owner, name=name, lower=lower, fp=fp,
        text=text, x=x, y=y}
end

function Town.rendered(state, data)
    if data.layerID ~= "text-town" or not data.townIds then return end
    local owner = MapIndex.at(data.x, data.y)
    if not owner or not belongsTo(owner,data.townIds) then return end
    local names = state.rendered[owner] or {}
    state.rendered[owner] = names
    if not data.autoText then
        for alias in pairs(townAliases(data)) do names[alias] = (names[alias] or 0) + 1 end
    end
end

-- Only retain a scalar fingerprint plus the wrapper needed for restoration.
-- An already invisible native site belongs to another filter and is left alone.
function Town.hidePersonal(api,sym,site,records)
    local ok,visible=safeCall(sym,"isVisible")
    if not ok or type(visible)~="boolean" then return false end
    if not visible then return true end
    local fp,reliable=SymbolTracker.buildFingerprint(sym)
    if not reliable or not fp or SymbolTracker.isProtectedSymbol(sym) then return false end
    local rec={api=api,fp=fp,x=site.x,y=site.y,name=site.text,reason="PersonalHidden"}
    Engine._hiddenTowns[sym]=rec
    if not setTownVisible(sym,false) then
        Town.restore(api,sym)
        return false
    end
    records[sym]=rec
    return true
end

function Town.reconcile(state, api)
    local hidden, failed = 0, 0
    for _, cand in ipairs(state.candidates) do
        local names = state.rendered[cand.owner]
        local replace = cand.lower and (names or state.occupied[cand.owner])
            or (not cand.lower and names and names[cand.name] == 1)
        local sym = cand.sym
        if replace and not SymbolTracker.isProtectedSymbol(sym) then
            local fp, reliable = SymbolTracker.buildFingerprint(sym)
            if reliable and fp == cand.fp then
                Engine._hiddenTowns[sym] = {api=api, fp=fp, name=cand.text, x=cand.x, y=cand.y,
                    owner=cand.owner.dir, reason=cand.lower and "TownBelow" or "TownDuplicate"}
                if setTownVisible(sym,false) then
                    hidden = hidden + 1
                else
                    failed = failed + 1
                    Town.restore(api,sym)
                    addRenderDiag("warning","TOWN_HIDE_FAILED","",cand.owner.dir,cand.name)
                end
            end
        end
    end
    return hidden, failed
end

local function localProps(raw,scope,owner)
    local full=Registry.buildLabelProps(raw)
    if full and full.key then
        -- Discovered folders have no registry scope or personal override ID.
        full.source = (scope == "mod" or raw.autoDir) and "mod" or "vanilla"
        local p=Personal.get(scope,owner,full.key)
        full.explicitInk=raw.r~=nil or raw.g~=nil or raw.b~=nil or raw.a~=nil
        if p then
            Personal.apply(full,p,full.type or "POI",isChineseRuntimeLocale() and "cn" or "en")
            if p.r or p.g or p.b or p.a then full.explicitInk=true end
            if p.cn or p.en then
                local source=full.text or Engine.buildNames[full.key] or {}
                full.text={cn=p.cn or source.cn,en=p.en or source.en}
            end
        end
    end
    return full
end

local function visitGroups(activatedIndex, modLabelsOn, vanillaExtraOn, visit)
    if modLabelsOn then
        for _, modEntry in ipairs(Registry.mods) do
            if Engine.isAnyModIdActivated(modEntry.modIds, activatedIndex) then
                visit(modEntry.labels, modEntry.modIds,"mod",modEntry.id)
            end
        end
    end
    if vanillaExtraOn then
        for _, grp in ipairs(Registry.vanillaGroups) do
            if grp.defaultEnabled ~= false then
                visit(grp.labels,nil,"extra",grp.id)
            end
        end
    end
end

-- Read-only, requested by the user once per inspection. Stream only scalar
-- data to the UI; never enumerate player symbols or force a map rebuild.
function Engine.visitCoverageLabels(visit)
    if Options.get("masterSwitch") ~= true then return "MasterOff" end
    local index = Engine.buildActivatedModsIndex()
    visitGroups(index, Options.get("enableModLabels") == true, Options.get("enableVanillaExtra") == true,
        function(labels, ids,scope,owner)
            for _, raw in ipairs(labels) do
                local full = localProps(raw,scope,owner)
                if full and full.key and Options.isCategoryEnabled(full.category) then
                    local text = full.personalText or Engine.getDraftDisplayText(full.key)
                    if not text then
                        if getTextOrNull then text = getTextOrNull(full.key) else text = full.key end
                    end
                    if text then
                        local pinned=Visibility.get(scope,owner,full.key)
                        local reason=Visibility.hidden(scope,owner,full.key) and "PersonalHidden" or nil
                        visit(full.x,full.y,ids,text,full.key,reason,nil,"text",nil,nil,
                            pinned and 0 or full.minZoom,pinned and 24 or full.maxZoom)
                    end
                end
            end
        end)
    Mine.visit(function(full,ids,id)
        if not Options.isCategoryEnabled(full.category) then return end
        local pin=Visibility.get("mine",id,full.key)
        local reason=Visibility.hidden("mine",id,full.key) and "PersonalHidden" or nil
        visit(full.x,full.y,ids,Engine.localDraftName(full.text),full.key,reason,nil,"text",nil,nil,
            pin and 0 or full.minZoom,pin and 24 or full.maxZoom)
    end)
    for _, rec in pairs(Engine._hiddenTowns) do
        if not rec.overlay then visit(rec.x,rec.y,nil,rec.name,nil,rec.reason,rec.owner) end
    end
    for _, id in ipairs(sortedKeys(Engine._syncProviders)) do
        local provider = Engine._syncProviders[id]
        if provider.visitCoverage and not pcall(provider.visitCoverage,index,visit) then
            return "Partial"
        end
    end
end

function Engine.sync(mapUI)
    syncRevision=syncRevision+1
    mapUI=mapUI or ISWorldMap_instance
    if mapUI then mapUI._cmlTownFacts=nil end
    local symAPI = Engine._resolveMapSymbolsAPI(mapUI)
    if not symAPI then
        Engine._dirty = true
        return false
    end

    -- A temporarily missing API above is not proof of a new world. Only
    -- release old references after a different API has actually resolved.
    if boundSymbolsAPI and boundSymbolsAPI ~= symAPI then
        Engine.resetSession()
    end
    boundSymbolsAPI = symAPI

    -- Notify optional expansion providers before syncing (e.g. lazy first-load of external packs)
    Engine._renderDiagnostics = {}
    local providerErrors = 0
    local providerIds = sortedKeys(Engine._syncProviders)
    for _, pid in ipairs(providerIds) do
        local provider = Engine._syncProviders[pid]
        if provider and type(provider.beforeSync) == "function" then
            local okBefore, beforeErr = pcall(provider.beforeSync, mapUI, symAPI)
            if not okBefore then
                providerErrors = providerErrors + 1
                addRenderDiag("error", "SYNC_PROVIDER_BEFORE_FAILED", pid, "", tostring(beforeErr))
            end
        end
    end

    local masterOn = Options.get("masterSwitch") == true
    local labelsOn = masterOn and not (mapUI and mapUI._cmlHideLargeLabels)
    local modLabelsOn = labelsOn and (Options.get("enableModLabels") == true)
    local vanillaRewriteOn = labelsOn and (Options.get("enableVanillaRewrite") == true)
    local vanillaExtraOn = labelsOn and (Options.get("enableVanillaExtra") == true)
    local scaleMultiplier = Options.getScaleMultiplier()
    local colorMode = Options.getColorMode()
    local modernOverlay=Renderer.available(mapUI)
    local display=(Theme.getBigLabelDisplayPreferences and Theme.getBigLabelDisplayPreferences()) or Theme.getPreferences()
    local labelStyle=(Theme.getBigLabelDisplayStyle and Theme.getBigLabelDisplayStyle()) or Theme.getBigLabelStyle()
    local labelContext={ui=mapUI,api=mapUI and mapUI.mapAPI,symbols=symAPI,layers={},categories=display.haloCategories,style=labelStyle}
    -- English subtitles are for Simplified Chinese only. Other languages keep their
    -- native map lettering and do not load or draw a second script.
    local bilingual=modernOverlay and display.showBilingualSubtitle and Locale.allowsEnglishSubtitle()
    local subLanguage=bilingual and "en"
    local function prepare(props,key,title,names)
        if not modernOverlay then return end
        local sub
        if subLanguage and key then
            -- A personal edit may override just one language. Preserve the
            -- opposite name from author reloads or the cold-start UI catalog.
            local pair=Engine._draftTranslations[key] or Engine.buildNames[key]
            sub=(type(names)=="table" and names[subLanguage]) or (pair and pair[subLanguage])
            if not sub and getTextOrNull then
                local field="UI_CML_Author_"..subLanguage.."_"..key
                sub=getTextOrNull(field)
                if sub==field then sub=nil end
            end
        end
        local ok,record=pcall(Renderer.prepare,props,title,sub,labelContext)
        if ok then return record end
    end
    local overlays={englishOnly=bilingual,onRotationFailure=Engine.markDirty}
    local activatedIndex = Engine.buildActivatedModsIndex()
    local usedLayers={}

    -- Step 1: Compute the exact set of active built-in labels to insert
    local labelsToInsert = {}
    local activeBuiltInKeys, townKeys = {}, {}
    local seenPlacement = {}

    local function enqueueBuiltInLabels(labels, modIds,scope,owner)
        for _, rawLabel in ipairs(labels) do
            local author=mapUI and mapUI._cmlAuthorStyle
            local full = (not author or author.source~=rawLabel) and localProps(rawLabel,scope,owner)
            if full and full.key and not Visibility.hidden(scope,owner,full.key)
                and Options.isCategoryEnabled(full.category) and not MapIndex.hidden(full.x, full.y, modIds) then
                local hasGameText = (not getTextOrNull) or (getTextOrNull(full.key) ~= nil)
                local hasDraftText = (Engine.getDraftDisplayText(full.key) ~= nil)
                if hasGameText or hasDraftText or full.autoText or full.personalText then
                    local dedupe = full.key .. "@" .. buildPositionKey(full.x, full.y)
                    if not seenPlacement[dedupe] then
                        seenPlacement[dedupe] = true
                        activeBuiltInKeys[full.key] = true
                        activeBuiltInKeys[full.key:lower()] = true
                        if full.layerID == "text-town" then
                            full.townIds = modIds
                            townKeys[full.key] = true
                        end
                        full.localPin=scope and Visibility.get(scope,owner,full.key)
                        labelsToInsert[#labelsToInsert + 1] = full
                    end
                end
            end
        end
    end

    visitGroups(activatedIndex, modLabelsOn, vanillaExtraOn, enqueueBuiltInLabels)

    -- Private labels never supply aliases or replacements for town suppression.
    if labelsOn then
        local panel=mapUI and mapUI._cmlAuthorStyle
        local sample=panel and panel.rec
        Mine.visit(function(full,ids,id)
            if sample and sample.scope=="mine" and sample.id==id then return end
            if Visibility.hidden("mine",id,full.key) or not Options.isCategoryEnabled(full.category)
                or MapIndex.hidden(full.x,full.y,ids) then return end
            full.personalText=Engine.localDraftName(full.text)
            full.source=ids and "mod" or "vanilla"
            full.localPin=Visibility.get("mine",id,full.key)
            full.privateId=id
            labelsToInsert[#labelsToInsert+1]=full
        end)
    end

    local townEnabled = modLabelsOn and Options.isCategoryEnabled("Town")
    -- B42 isVisible() also returns false for a globally disabled PlaceNames layer.
    -- Do not infer that every map is missing its name in that case.
    local api = mapUI and mapUI.mapAPI
    if townEnabled and api and api.getBoolean then
        local ok, showNames = pcall(function() return api:getBoolean("PlaceNames") end)
        townEnabled = ok and showNames == true
    end
    local discover = townEnabled and Options.get("discoverMaps")
    -- Step 2: Safely clean all CML-created symbols via SymbolTracker.
    -- B2: If any tracked symbol failed to remove, ABORT rebuilding so repeated syncs NEVER duplicate symbols!
    -- Release only our verified visibility changes before the tracker can
    -- recycle any wrappers. Retain failed leases for an explicit retry.
    if not MapText.release() then
        addRenderDiag("warning","TEXT_RESTORE_FAILED","","","Visibility restore failed")
        Engine._dirty=false
        return false
    end
    local _, _, unmatched, cleanupFailed = Engine._tracker:cleanup(symAPI)
    if unmatched > 0 then
        -- Never claim by icon ID or coordinates. A recycled wrapper may now
        -- refer to a player's own note, even at the exact same position.
        local msg = tostring(unmatched) .. " symbol(s) preserved after ownership check failed"
        addRenderDiag("warning", "CLEANUP_OWNERSHIP_CHANGED", "", "", msg)
        if not warnedUnmatched then
            warnedUnmatched = true
            print("[CustomMapLabels] " .. msg)
        end
    end
    if cleanupFailed > 0 then
        addRenderDiag(
            "error",
            "CLEANUP_REMOVE_FAILED",
            "",
            "",
            "aborted rebuild because " .. tostring(cleanupFailed) .. " tracked symbol(s) failed to remove"
        )
        Engine._lastSyncStats = {
            builtinRendered = 0,
            packTextRendered = 0,
            packTextureRendered = 0,
            packIconsMissing = 0,
            packSymbolsFailed = 0,
            cleanupFailures = cleanupFailed,
            rollbackFailures = 0,
        }
        -- Clear _dirty so prerender does NOT spin every frame; next explicit sync/reloadAll will retry cleanly
        Engine._dirty = false
        return false
    end

    Engine._activeLabelOverlay=overlays
    local textState=MapText.begin(mapUI,symAPI,masterOn,captureSymbolPropsSafe,Engine.markDirty)
    -- Step 2b: Repair any pending leaked restored symbols from prior dual-faults before scanning (B3)
    local rollbackFailures = repairPendingLeakedRestores(symAPI)

    -- Step 3: In-place per-instance vanilla landmark rewrites & restorations (B1, B2, I2).
    -- Never mutates untracked third-party MapLabel_* symbols when vanillaRewriteOn is false (I2).
    -- Tracks enumeration completeness so a transient getSymbolByIndex() throw NEVER prunes _rewritesBySymbol (B2).
    local managedExact, managedLower = Registry.getAllManagedKeys()
    local presentRewrites = {}
    -- B42 Kahlua tables retain strong keys. Reuse this enumeration to
    -- release absent wrappers, even after tracker ownership was lost.
    local excluded=Engine._tracker.diagnosticExclusions
    local absent={}
    for sym in pairs(excluded) do absent[sym]=true end
    local nativeOverlaySites = {}
    local activeSites = {}
    local suppressCandidates = {}
    local spatialTowns = type(getLotDirectories) == "function"
    local towns = {occupied={}, candidates={}, rendered={}, catalog={}, incomplete=false}
    local personalSites = {}
    local index=spatialTowns and townEnabled and MapIndex.ensure()
    local facts={revision=MapIndex.revision(),byDir={}}
    local restoreFailures = 0

    local okTotal, totalSymbols = safeCall(symAPI, "getSymbolCount")
    local rewriteEnumComplete = okTotal and type(totalSymbols) == "number" and totalSymbols>=0 and totalSymbols%1==0
    local rewriteEnumErrors = rewriteEnumComplete and 0 or 1
    local allWrappersSeen=rewriteEnumComplete
    totalSymbols = rewriteEnumComplete and totalSymbols or 0

    -- Losing the original text on a transient getter failure makes a
    -- native rewrite irreversible. Keep its binding until identity is known.
    local function readFailed(rec)
        towns.incomplete=true
        if rec then rewriteEnumErrors=rewriteEnumErrors+1 end
    end
    local function protectedOrUnreadable(sym)
        local protected,known=SymbolTracker.protectionStatus(sym)
        if not known then readFailed(Engine._rewritesBySymbol[sym]) end
        if protected and known and textState and textState.private and not Engine.isExportExcluded(symAPI,sym) then
            MapText.add(textState,"native",sym)
        end
        return protected
    end
    for i = 0, totalSymbols - 1 do
        local okSym, sym = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if okSym and sym then absent[sym]=nil end
        if not okSym or not sym then
            allWrappersSeen=false
            rewriteEnumErrors = rewriteEnumErrors + 1
        elseif not Town.restore(symAPI, sym) then
            restoreFailures = restoreFailures + 1
            rewriteEnumErrors = rewriteEnumErrors + 1
            addRenderDiag("warning","TOWN_RESTORE_FAILED","","","Will retry next sync")
        elseif not protectedOrUnreadable(sym) then
            local rewriteRec=Engine._rewritesBySymbol[sym]
            local okText, isText = safeCall(sym, "isText")
            if not okText or type(isText) ~= "boolean" then readFailed(rewriteRec) end
            if okText and isText == true then
                local okUntran, untranslated = safeCall(sym, "getUntranslatedText")
                local plain = okUntran and (untranslated == nil or untranslated == "")
                if plain then
                    okUntran, untranslated = safeCall(sym, "getTranslatedText")
                end
                local spatialTown = false
                if spatialTowns then
                    local okLayer, layer = safeCall(sym, "getLayerID")
                    spatialTown = layer == "text-town"
                    if not okLayer or not layer or (spatialTown and not okUntran) then towns.incomplete = true end
                end
                local isTrackedRewrite,unknown=matchesTrackedRewrite(symAPI,sym,rewriteRec)
                if unknown or not okUntran or type(untranslated)~="string" or untranslated=="" then
                    if rewriteRec or spatialTown then readFailed(rewriteRec) end
                else
                    if isTrackedRewrite then
                        presentRewrites[sym] = true
                    elseif rewriteRec ~= nil then
                        Engine._rewritesBySymbol[sym] = nil
                    end

                    local previous = isTrackedRewrite and rewriteRec or nil
                    local siteId, originalSite = getVanillaSite(sym, untranslated, previous, plain)
                    local site=siteId and Engine.vanillaSites[siteId]
                    if site then activeSites[siteId] = originalSite end
                    if spatialTown and townEnabled and not site then
                        Town.observe(towns,sym,untranslated)
                    end
                    local sample=mapUI and mapUI._cmlAuthorStyle
                    local preview=sample and sample.rec and sample.owner and sample.owner.preferencesOnly and sample.rec.scope=="vanilla" and sample.rec.id==siteId
                    local hideSite=site and (preview or (vanillaRewriteOn and Visibility.hidden("vanilla",siteId)))
                    local patch=site and vanillaRewriteOn and Personal.get("vanilla",siteId)
                    local override = site and vanillaRewriteOn and site.override
                    if not override and vanillaRewriteOn and site and originalSite.plain then
                        local key = site.sourceKey
                        if Engine.getDraftDisplayText(key) or (getTextOrNull and getTextOrNull(key)) then
                            override = { key = key, x = originalSite.x, y = originalSite.y, scale = originalSite.scale }
                        end
                    end
                    local pinned
                    if site and vanillaRewriteOn and not hideSite and Visibility.get("vanilla",siteId) and sym.setLayerID then
                        pinned=Layers.resolve(mapUI,originalSite.layerID,usedLayers,addRenderDiag)
                    end
                    if (pinned or patch) and not override then
                        local key=Registry.findRewriteKey(originalSite.text)
                        if not key or not (Engine.getDraftDisplayText(key) or (getTextOrNull and getTextOrNull(key))) then
                            key=nil
                        end
                        override={key=key or originalSite.text,keepText=not key,
                            x=originalSite.x,y=originalSite.y,scale=originalSite.scale}
                    end
                    if patch then
                        local copy={}
                        for k,v in pairs(override) do copy[k]=v end
                        if patch.minZoom or patch.maxZoom then
                            copy.minZoom=copy.minZoom or originalSite.minZoom
                            copy.maxZoom=copy.maxZoom or originalSite.maxZoom
                        end
                        Personal.apply(copy,patch,Templates.fromLayer(site.layerID),isChineseRuntimeLocale() and "cn" or "en")
                        if patch.cn or patch.en then copy.personalNames=patch end
                        override=copy
                    end
                    if override or (previous and previous.siteId) then
                        local constant=pinned
                        if not constant and override and sym.setLayerID and
                            (override.minZoom or override.maxZoom) and Templates.extended(Templates.fromLayer(originalSite.layerID),
                                override.minZoom or originalSite.minZoom,override.maxZoom or originalSite.maxZoom) then
                            constant=Layers.resolve(mapUI,originalSite.layerID,usedLayers,addRenderDiag)
                        end
                        if applySite(symAPI, sym, siteId, originalSite, override, untranslated, plain, constant, pinned) then
                            presentRewrites[sym] = override and true or nil
                        else
                            rewriteEnumErrors = rewriteEnumErrors + 1
                        end
                    elseif isTrackedRewrite then
                        local key=vanillaRewriteOn and Registry.findRewriteKey(rewriteRec.originalText)
                        local localized=key and Engine.getDraftDisplayText(key)
                        if key and not managedExact[key] and (localized or (getTextOrNull and getTextOrNull(key))) then
                            local desired=localized or key
                            if desired~=untranslated or plain~=(localized~=nil) then
                                if Engine._draftTranslations[key] then excluded[sym]=symAPI end
                                local ok=setRewriteText(sym,desired,localized)
                                local fp,valid=SymbolTracker.buildFingerprint(sym)
                                if ok and valid and fp then
                                    rewriteRec.rewriteKey,rewriteRec.fingerprint=key,fp
                                else
                                    if ok then setRewriteText(sym,untranslated,plain) end
                                    rewriteEnumErrors=rewriteEnumErrors+1
                                end
                            end
                        else
                            local originalText = rewriteRec.originalText
                                or Registry.getDefaultSourceForRewrite(untranslated)
                            if originalText then
                                local okSet, setErr = setRewriteText(sym, originalText)
                                if okSet then
                                    Engine._rewritesBySymbol[sym] = nil
                                    presentRewrites[sym] = nil
                                else
                                    addRenderDiag("warning", "REWRITE_RESTORE_FAILED", "", untranslated, setErr)
                                end
                            end
                        end
                    elseif not plain and not untranslated:find("^MapLabel_") then
                        local rewriteKey = Registry.findRewriteKey(untranslated)
                        if rewriteKey then
                            local canonicalKey = managedExact[rewriteKey] and rewriteKey
                                or managedLower[rewriteKey:lower()]
                            if canonicalKey then
                                -- Defer suppression until AFTER replacement built-in label actually renders + spatial check (B3/I1)
                                if not spatialTown and not (spatialTowns and townKeys[canonicalKey])
                                    and (activeBuiltInKeys[canonicalKey] or activeBuiltInKeys[canonicalKey:lower()]) then
                                    suppressCandidates[#suppressCandidates + 1] = {
                                        sym = sym,
                                        canonicalKey = canonicalKey,
                                        originalText = untranslated,
                                    }
                                end
                            elseif vanillaRewriteOn and (Engine.getDraftDisplayText(rewriteKey) or (getTextOrNull and getTextOrNull(rewriteKey))) then
                                local okX, wx = safeCall(sym, "getWorldX")
                                local okY, wy = safeCall(sym, "getWorldY")
                                local localized=Engine.getDraftDisplayText(rewriteKey)
                                if Engine._draftTranslations[rewriteKey] then excluded[sym]=symAPI end
                                local okSet, setErr = setRewriteText(sym, localized or rewriteKey, localized)
                                if okSet then
                                    if okX and okY then
                                        Engine._rewriteFallbackByKeyPos[rewriteKey .. "@" .. buildPositionKey(wx, wy)] = untranslated
                                    end
                                    local fp, okFp = SymbolTracker.buildFingerprint(sym)
                                    if okFp and fp then
                                        Engine._rewritesBySymbol[sym] = {
                                            api = symAPI,
                                            originalText = untranslated,
                                            rewriteKey = rewriteKey,
                                            fingerprint = fp,
                                        }
                                        presentRewrites[sym] = true
                                    else
                                        setRewriteText(sym,untranslated)
                                        rewriteEnumErrors=rewriteEnumErrors+1
                                    end
                                else
                                    addRenderDiag("warning", "VANILLA_REWRITE_FAILED", "", rewriteKey, setErr)
                                end
                            end
                        end
                    end
                    -- A verified site can already use the right key without a rewrite.
                    if (modernOverlay or textState) and vanillaRewriteOn and site and not hideSite and not Engine._rewritesBySymbol[sym] then
                        local fp,valid=SymbolTracker.buildFingerprint(sym)
                        if valid and fp then
                            nativeOverlaySites[sym]={api=symAPI,fingerprint=fp,rewriteKey=site.sourceKey}
                        end
                    end
                    -- A local zoom override changes both layer ID and fingerprint.
                    -- Reconcile the original town role against the final symbol.
                    if hideSite then
                        if not Town.hidePersonal(symAPI,sym,originalSite,personalSites) then
                            rewriteEnumErrors=rewriteEnumErrors+1
                            addRenderDiag("warning","PERSONAL_HIDE_FAILED","",siteId,"Will retry next sync")
                        end
                    elseif site and spatialTowns and townEnabled and originalSite.layerID=="text-town" then
                        Town.observe(towns,sym,originalSite.text,siteId,originalSite)
                    end
                end
            end
        end
    end

    if allWrappersSeen then
        for sym in pairs(absent) do excluded[sym]=nil end
    end
    -- B2: Only prune stale rewrite entries when enumeration completed cleanly!
    if rewriteEnumComplete and rewriteEnumErrors == 0 then
        Engine.activeSites = activeSites
        -- Drop stale wrappers only after a complete scan. Keep this pass's
        -- verified personal hides for restoration before the next rewrite.
        Engine._hiddenTowns = personalSites
        for sym, _ in pairs(Engine._rewritesBySymbol) do
            if not presentRewrites[sym] then
                Engine._rewritesBySymbol[sym] = nil
            end
        end
    else
        addRenderDiag(
            "error",
            "REWRITE_ENUM_FAILED",
            "",
            "",
            "preserved _rewritesBySymbol because map enumeration had " .. tostring(rewriteEnumErrors) .. " error(s)"
        )
    end

    local townsComplete = townEnabled and rewriteEnumComplete and rewriteEnumErrors == 0 and not towns.incomplete
    if townsComplete and index and not index.unresolved then
        for _,candidate in ipairs(towns.candidates) do
            local dir=candidate.owner.dir
            if not candidate.lower and not facts.byDir[dir] then
                facts.byDir[dir]={state="Named",name=candidate.text,x=candidate.x,y=candidate.y}
            end
        end
    end
    if discover and townsComplete then
        MapIndex.discover(function(label) enqueueBuiltInLabels({label}, label.modIds) end, towns.occupied)
    end
    if towns.incomplete then
        addRenderDiag("warning","TOWN_SCAN_INCOMPLETE","","","Skipped discovery and town suppression")
    end

    -- Step 4: Render built-in mod & vanilla extra labels via controlled SymbolTracker transactions
    local builtinRendered = 0
    local renderedPlacementsByKey = {} -- [canonicalKey] = array of { x, y }

    for _, data in ipairs(labelsToInsert) do
        local draftDisplayText = data.personalText or data.autoText or Engine.getDraftDisplayText(data.key)
        local layer=data.layerID or "text-place"
        -- A custom span may cross the source layer's fade stops. Only a pin
        -- overrides the symbol's own bounds. Both paths share one layer copy.
        local extend=data.localPin or Templates.extended(data.type or "POI",data.minZoom,data.maxZoom)
        local constant=extend and Layers.resolve(mapUI,layer,usedLayers,addRenderDiag)
        local pinned=data.localPin and constant
        local trackableText = draftDisplayText or data.key
        if SymbolTracker.isTrackableText(trackableText) then
            local overlay,publicSymbol
            local okTx, txErr, rbFailed = Engine._tracker:applyTransaction(symAPI, function(tx)
                local meta = {
                    -- Only catalog labels can grant public diagnostic attribution.
                    provider = not data.privateId and not data.personalText and not Engine._draftTranslations[data.key]
                        and "cml_catalog" or nil,
                    packId = data.privateId and "__personal__" or "__builtin__",
                    regionId = data.category or "POI",
                    symbolId = data.key,
                    uid = (data.privateId and "__personal__/" or "__builtin__/") .. data.key,
                    kind = "text",
                }
                local sym
                if draftDisplayText then
                    sym = tx.createTranslatedText(draftDisplayText, constant or layer, data.x, data.y, meta)
                else
                    sym = tx.createUntranslatedText(data.key, constant or layer, data.x, data.y, meta)
                end
                if not sym then
                    return false, "failed to create built-in label"
                end

                local r, g, b, a
                if colorMode == 2 and not data.explicitInk then
                    r, g, b, a = 0.0, 0.0, 0.0, 0.0
                else
                    r = data.r or 0.0
                    g = data.g or 0.0
                    b = data.b or 0.0
                    a = data.a or 1.0
                end

                local effective={
                    x = data.x,
                    y = data.y,
                    r = r,
                    g = g,
                    b = b,
                    a = a,
                    scale = (data.scale or 1.0) * scaleMultiplier,
                    rotation = data.rotation or 0.0,
                    anchorX = data.anchorX or 0.5,
                    anchorY = data.anchorY or 0.5,
                    matchPerspective = data.matchPerspective ~= false,
                    applyZoom = data.applyZoom ~= false,
                    minZoom = pinned and 0 or data.minZoom or 0.0,
                    maxZoom = pinned and 24 or data.maxZoom or 24.0,
                }
                applySymbolProps(sym,effective)
                if modernOverlay and not SymbolTracker.isProtectedSymbol(sym) then
                    effective.layerID=constant or layer
                    effective.inherit=colorMode==2 and not data.explicitInk
                    effective.source=data.source or "mod"
                    effective.explicitInk=data.explicitInk==true
                    effective.groundOverride=data.groundOverride
                    local title=draftDisplayText or (getTextOrNull and getTextOrNull(data.key))
                    local record=prepare(effective,data.key,title,data.text)
                    local ok,visible=safeCall(sym,"isVisible")
                    if record and ok and visible and sym.setVisible then
                        if setTownVisible(sym,false) then overlay=record
                        else pcall(sym.setVisible,sym,true) end
                    end
                end
                tx.finalize(sym)
                if meta.provider then publicSymbol=sym end
                return true
            end)
            rollbackFailures = rollbackFailures + (rbFailed or 0)
            if okTx then
                if publicSymbol then
                    MapText.add(textState,"label",publicSymbol,"catalog/"..data.key,
                        draftDisplayText or (getTextOrNull and getTextOrNull(data.key)),overlay)
                end
                builtinRendered = builtinRendered + 1
                if overlay then overlays[#overlays+1]=overlay end
                if not data.privateId and townsComplete and spatialTowns then Town.rendered(towns,data) end
                if data.autoDir then
                    facts.byDir[data.autoDir]={state="Auto",name=data.autoText,x=data.x,y=data.y}
                end
                if not data.privateId then
                    renderedPlacementsByKey[data.key] = renderedPlacementsByKey[data.key] or {}
                    table.insert(renderedPlacementsByKey[data.key], { x = data.x, y = data.y })
                end
            else
                addRenderDiag("warning", "BUILTIN_RENDER_FAILED", "__builtin__", data.key, txErr)
            end
        end
    end

    local hiddenTowns, hideFailures = 0, 0
    if townsComplete then hiddenTowns, hideFailures = Town.reconcile(towns,symAPI) end

    -- Only take over confirmed current rewrites, after overlap suppression.
    -- Reuse the identity-checked restoration path on the next sync.
    if (modernOverlay or textState) and vanillaRewriteOn and rewriteEnumComplete and rewriteEnumErrors==0 then
        local paintedNative={}
        for sym in pairs(presentRewrites) do nativeOverlaySites[sym]=Engine._rewritesBySymbol[sym] end
        for sym,rec in pairs(nativeOverlaySites) do
            if not Engine._hiddenTowns[sym] and not SymbolTracker.isProtectedSymbol(sym)
                and matchesTrackedRewrite(symAPI,sym,rec) then
                local props=captureSymbolPropsSafe(sym)
                local ok,title=safeCall(sym,"getTranslatedText")
                if props and ok and title and title~="" then
                    if title==rec.rewriteKey and getTextOrNull then title=getTextOrNull(title) end
                    local read,custom=safeCall(sym,"hasCustomColor")
                    props.inherit=not custom
                    props.source="vanilla"
                    props.explicitInk=read and custom==true
                    if rec.siteStyle then props.groundOverride=rec.siteStyle.groundOverride end
                    local names=rec.siteStyle and rec.siteStyle.personalNames
                    local overlay=read and type(custom)=="boolean" and prepare(props,rec.rewriteKey,title,names)
                    local wasVisible,visible=safeCall(sym,"isVisible")
                    local painted
                    if overlay and wasVisible and visible and sym.setVisible then
                        local binding={api=symAPI,fp=rec.fingerprint,overlay=true}
                        Engine._hiddenTowns[sym]=binding
                        if setTownVisible(sym,false) then
                            -- Multiple directories can supply the same native
                            -- annotation. Keep every restoration binding, but
                            -- do not let copies occlude their own subtitle.
                            local identity=rec.fingerprint..(custom and ":custom" or ":layer")
                            if not paintedNative[identity] then
                                paintedNative[identity]=true
                                painted=overlay
                                overlays[#overlays+1]=overlay
                            end
                        else Town.restore(symAPI,sym) end
                    end
                    if wasVisible and visible and (painted or not Engine._hiddenTowns[sym]) then
                        MapText.add(textState,"label",sym,"site/"..rec.rewriteKey.."/"..buildPositionKey(props.x,props.y),title,painted)
                    end
                end
            end
        end
    end

    -- Step 5a: Reconcile previously suppressed third-party originals against ACTUALLY rendered replacements (I1, B3, I3).
    -- If a replacement built-in label was deactivated OR failed to render this sync, restore the original!
    for managedKey, capturedList in pairs(Engine._suppressedOriginals) do
        local activePlacements = renderedPlacementsByKey[managedKey]
        local remaining = {}
        for _, origProps in ipairs(capturedList) do
            local stillCovered = activePlacements ~= nil
                and isWithinSuppressionRadius(origProps.x, origProps.y, activePlacements)
            if stillCovered then
                remaining[#remaining + 1] = origProps
            else
                local okRest, restErr, leakedInfo = restoreSingleSuppressedSymbol(symAPI, origProps)
                if not okRest then
                    if leakedInfo then
                        -- Queue pending repair so next sync clears userDefined=false & restores props cleanly (B3)
                        Engine._pendingLeakedRestores[#Engine._pendingLeakedRestores + 1] = leakedInfo
                        rollbackFailures = rollbackFailures + 1
                        addRenderDiag("error", "SUPPRESS_RESTORE_REVERT_FAILED", "", managedKey, restErr)
                    else
                        remaining[#remaining + 1] = origProps
                        addRenderDiag("warning", "SUPPRESS_RESTORE_FAILED", "", managedKey, restErr)
                    end
                end
            end
        end
        if #remaining > 0 then
            Engine._suppressedOriginals[managedKey] = remaining
        else
            Engine._suppressedOriginals[managedKey] = nil
        end
    end

    -- Step 5b: Suppress overlapping third-party hardcoded texts ONLY when:
    --   1) Replacement built-in label actually rendered successfully
    --   2) Third-party symbol is spatially within SUPPRESS_RADIUS of our rendered label (B3)
    --   3) Original symbol properties were captured cleanly (I2)
    if #suppressCandidates > 0 then
        local suppressTargetSet = {}
        local hasTargets = false
        for _, cand in ipairs(suppressCandidates) do
            local placements = renderedPlacementsByKey[cand.canonicalKey]
            if placements and not SymbolTracker.isProtectedSymbol(cand.sym) then
                local origProps, capErr = captureSymbolPropsSafe(cand.sym)
                if not origProps then
                    addRenderDiag("warning", "SUPPRESS_CAPTURE_FAILED", "", cand.canonicalKey, capErr)
                elseif isWithinSuppressionRadius(origProps.x, origProps.y, placements) then
                    origProps.originalText = cand.originalText
                    suppressTargetSet[cand.sym] = {
                        canonicalKey = cand.canonicalKey,
                        origProps = origProps,
                    }
                    hasTargets = true
                end
            end
        end

        if hasTargets then
            local okC, curTotal = safeCall(symAPI, "getSymbolCount")
            curTotal = (okC and type(curTotal) == "number") and curTotal or 0
            local toRemove = {}
            for i = 0, curTotal - 1 do
                local okS, cur = pcall(function() return symAPI:getSymbolByIndex(i) end)
                if okS and cur and suppressTargetSet[cur] and not SymbolTracker.isProtectedSymbol(cur) then
                    toRemove[#toRemove + 1] = { idx = i, info = suppressTargetSet[cur] }
                end
            end
            for i = #toRemove, 1, -1 do
                local entry = toRemove[i]
                local okRm, rmErr = pcall(function() symAPI:removeSymbolByIndex(entry.idx) end)
                if okRm then
                    recordSuppressedOriginal(entry.info.canonicalKey, entry.info.origProps)
                else
                    addRenderDiag("warning", "SUPPRESS_REMOVE_FAILED", "", entry.info.canonicalKey, tostring(rmErr))
                end
            end
        end
    end

    -- Step 6: Run registered expansion sync providers (e.g. CustomMapLabels_Packs vector packs)
    local syncStats = {
        builtinRendered = builtinRendered,
        hiddenTowns = hiddenTowns,
        townFailures = hideFailures + restoreFailures,
        packTextRendered = 0,
        packTextureRendered = 0,
        packIconsMissing = 0,
        packSymbolsFailed = 0,
        cleanupFailures = 0,
        rollbackFailures = rollbackFailures,
    }
    Engine._missingIconsByPack = {}

    local providerCtx = {
        mapUI = mapUI,
        symAPI = symAPI,
        tracker = Engine._tracker,
        activatedIndex = activatedIndex,
        masterOn = masterOn,
        scaleMultiplier = scaleMultiplier,
        colorMode = colorMode,
        prepareLabel = prepare,
        mapText = textState,
        stats = syncStats,
        applySymbolProps = Engine.applySymbolProps,
        isTextureSymbolDefined = Engine.isTextureSymbolDefined,
        addRenderDiag = addRenderDiag,
        setMissingIcons = Engine.setMissingIcons,
    }

    for _, pid in ipairs(providerIds) do
        local provider = Engine._syncProviders[pid]
        if provider and type(provider.render) == "function" then
            local okProv, provErr = pcall(provider.render, providerCtx)
            if not okProv then
                providerErrors = providerErrors + 1
                addRenderDiag("error", "SYNC_PROVIDER_FAILED", pid, "", tostring(provErr))
            end
        end
    end

    MapText.finish(textState,overlays,rewriteEnumComplete and rewriteEnumErrors==0 and providerErrors==0)
    rollbackFailures = syncStats.rollbackFailures or rollbackFailures
    if rollbackFailures > 0 then
        addRenderDiag("error", "ROLLBACK_FAILED", "", "", tostring(rollbackFailures) .. " rollback removal(s) failed")
    end

    if mapUI and rollbackFailures==0 and rewriteEnumComplete and rewriteEnumErrors==0 then
        Layers.prune(mapUI._cmlConstantLayers,usedLayers)
    end
    Engine._lastSyncStats = syncStats
    if mapUI and townsComplete and index and not index.unresolved and hideFailures==0 and rollbackFailures==0 then
        mapUI._cmlTownFacts=facts
    end
    Engine._dirty = false
    return rollbackFailures == 0 and hideFailures == 0 and rewriteEnumComplete and rewriteEnumErrors == 0 and providerErrors == 0
end

function Engine.markDirty(syncNowIfReady)
    Engine._dirty = true
    if syncNowIfReady and ISWorldMap_instance and MainScreen and MainScreen.instance and MainScreen.instance.inGame then
        Engine.sync(ISWorldMap_instance)
    end
end

-- Unified hot-reload entry point used by ModOptions Force Refresh, DebugTool Force Sync, and addons.
function Engine.reloadAll(mapUI)
    -- Explicit refresh retries the Java renderer once. Automatic restoration
    -- must not re-enter a failing widget every frame.
    local target = mapUI or ISWorldMap_instance
    if target then target._cmlNoGround,target._cmlFailedMapWidget,target._cmlLabelFrame=nil,nil,nil end
    Visibility.reload()
    Personal.reload()
    Mine.reload()
    MapIndex.invalidate(false)
    local reloadOk = true
    local reloadErr = nil
    for _, hid in ipairs(sortedKeys(Engine._reloadHooks)) do
        local hookFn = Engine._reloadHooks[hid]
        if type(hookFn) == "function" then
            local okCall, hOk, hErr = pcall(hookFn, mapUI)
            if not okCall then
                reloadOk = false
                reloadErr = reloadErr or tostring(hOk)
            elseif hOk == false then
                reloadOk = false
                reloadErr = reloadErr or tostring(hErr or "reload hook failed")
            end
        end
    end

    Engine._dirty = true

    local syncOk = false
    if target and (not MainScreen or not MainScreen.instance or MainScreen.instance.inGame) then
        syncOk = Engine.sync(target)
    end
    return syncOk, reloadOk, reloadErr
end

CML.Engine = Engine
CML.sync = Engine.sync
CML.markDirty = Engine.markDirty
CML.reloadAll = Engine.reloadAll

return Engine
