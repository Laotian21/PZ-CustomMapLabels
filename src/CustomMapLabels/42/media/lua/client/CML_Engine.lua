-- CustomMapLabels P1b -- Synchronization & Vector Pack Rendering Engine
-- Features:
--   * Managed ownership & PooledObject-safe cleanup via CML_SymbolTracker
--   * External & API vector label pack rendering (plain translated text + texture icons)
--   * MapSymbolDefinitions missing-icon protection with per-pack deduplicated diagnostics
--   * Per-instance reversible vanilla landmark rewrites (no multi-spelling loss)
--   * Active-only reversible suppression of overlapping third-party hardcoded labels
--   * Unified hot-reload entry point (Engine.reloadAll / CML.reloadAll)
-- Pure ASCII source code.

local Registry = require("CML_Registry")
local Options = require("CML_Options")
local ModIndex = require("CML_ModIndex")
local PackManager = require("CML_PackManager")
local SymbolTracker = require("CML_SymbolTracker")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Engine = {}
Engine._dirty = true
Engine._packsLoadedOnce = false
Engine._tracker = SymbolTracker.new()
Engine._rewritesBySymbol = {}         -- [sym] = { api, originalText, rewriteKey, fingerprint }
Engine._rewriteFallbackByKeyPos = {}  -- [rewriteKey .. "@" .. posKey] = originalText
Engine._suppressedOriginals = {}      -- [managedKey] = array of captured original symbol props
Engine._missingIconsByPack = {}       -- [packId] = array of missing symbolIds
Engine._loggedMissingDigest = ""
Engine._renderDiagnostics = {}
Engine._lastSyncStats = {
    builtinRendered = 0,
    packTextRendered = 0,
    packTextureRendered = 0,
    packIconsMissing = 0,
    packSymbolsFailed = 0,
}

local function buildPositionKey(x, y)
    return tostring(math.floor((x or 0) + 0.5)) .. ":" .. tostring(math.floor((y or 0) + 0.5))
end

local function safeCall(obj, methodName)
    if obj == nil then
        return false, nil
    end
    local ok, res = pcall(function()
        local fn = obj[methodName]
        if type(fn) ~= "function" then
            error("missing method " .. tostring(methodName))
        end
        return fn(obj)
    end)
    if not ok then
        return false, nil
    end
    return true, res
end

function Engine.isDirty()
    return Engine._dirty
end

function Engine.getTrackedCount()
    return Engine._tracker:getCount()
end

-- Called whenever official initDefaultAnnotations() / reinitDefaultAnnotations() wipes non-user symbols.
-- Invalidates tracker generation & stale per-symbol wrapper refs so PooledObject reuse is never mis-matched.
function Engine.onAnnotationsReinitialized()
    Engine._tracker:invalidate()
    Engine._rewritesBySymbol = {}
    Engine._suppressedOriginals = {}
    Engine._dirty = true
end

function Engine.resetSession()
    Engine._dirty = true
    Engine._packsLoadedOnce = false
    Engine._tracker:invalidate()
    Engine._rewritesBySymbol = {}
    Engine._rewriteFallbackByKeyPos = {}
    Engine._suppressedOriginals = {}
    Engine._missingIconsByPack = {}
    Engine._loggedMissingDigest = ""
    Engine._renderDiagnostics = {}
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
        packTextRendered = s.packTextRendered,
        packTextureRendered = s.packTextureRendered,
        packIconsMissing = s.packIconsMissing,
        packSymbolsFailed = s.packSymbolsFailed,
    }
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

local function captureSymbolProps(sym)
    return {
        x = sym:getWorldX(),
        y = sym:getWorldY(),
        layerID = sym:getLayerID(),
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
    if props.userDefined ~= nil and type(sym.setUserDefined) == "function" then
        sym:setUserDefined(props.userDefined == true)
    end
end

local function resolveMapSymbolsAPI(mapUI)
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

local function matchesTrackedRewrite(symAPI, sym, rec)
    if not rec or rec.api ~= symAPI then
        return false
    end
    if SymbolTracker.isProtectedSymbol(sym) then
        return false
    end
    local fp, okFp = SymbolTracker.buildFingerprint(sym)
    return okFp and fp == rec.fingerprint
end

local function logMissingIconsIfChanged(missingByPack)
    local packIds = {}
    for pid, _ in pairs(missingByPack) do
        packIds[#packIds + 1] = pid
    end
    table.sort(packIds)

    local digestParts = {}
    for _, pid in ipairs(packIds) do
        local list = missingByPack[pid]
        table.sort(list)
        digestParts[#digestParts + 1] = pid .. "=" .. table.concat(list, ",")
    end
    local digest = table.concat(digestParts, ";")

    if digest ~= Engine._loggedMissingDigest then
        Engine._loggedMissingDigest = digest
        if digest ~= "" then
            print("[CustomMapLabels] Missing texture symbol definitions (skipped icons): " .. digest)
        end
    end
end

function Engine.sync(mapUI)
    local symAPI = resolveMapSymbolsAPI(mapUI)
    if not symAPI then
        Engine._dirty = true
        return false
    end

    -- First sync in a session discovers external packs once (default-off for newly seen files)
    if not Engine._packsLoadedOnce then
        Engine._packsLoadedOnce = true
        PackManager.reload()
    end

    Engine._renderDiagnostics = {}

    local masterOn = Options.get("masterSwitch") == true
    local modLabelsOn = masterOn and (Options.get("enableModLabels") == true)
    local vanillaRewriteOn = masterOn and (Options.get("enableVanillaRewrite") == true)
    local vanillaExtraOn = masterOn and (Options.get("enableVanillaExtra") == true)
    local scaleMultiplier = Options.getScaleMultiplier()
    local colorMode = Options.getColorMode()

    local activatedIndex = Engine.buildActivatedModsIndex()

    -- Step 1: Compute the exact set of active built-in labels BEFORE scanning/suppressing originals,
    -- so we NEVER suppress a third-party hardcoded label unless an active CML label actually replaces it.
    local labelsToInsert = {}
    local activeBuiltInKeys = {}
    local seenPlacement = {}

    local function enqueueBuiltInLabels(labels)
        for _, rawLabel in ipairs(labels) do
            local full = Registry.buildLabelProps(rawLabel)
            if full and full.key and Options.isCategoryEnabled(full.category) then
                if (not getTextOrNull) or getTextOrNull(full.key) then
                    local dedupe = full.key .. "@" .. buildPositionKey(full.x, full.y)
                    if not seenPlacement[dedupe] then
                        seenPlacement[dedupe] = true
                        activeBuiltInKeys[full.key] = true
                        activeBuiltInKeys[full.key:lower()] = true
                        labelsToInsert[#labelsToInsert + 1] = full
                    end
                end
            end
        end
    end

    if modLabelsOn then
        for _, modEntry in ipairs(Registry.mods) do
            if Engine.isAnyModIdActivated(modEntry.modIds, activatedIndex) then
                enqueueBuiltInLabels(modEntry.labels)
            end
        end
    end

    if vanillaExtraOn then
        for _, grp in ipairs(Registry.vanillaGroups) do
            if grp.defaultEnabled ~= false then
                enqueueBuiltInLabels(grp.labels)
            end
        end
    end

    -- Step 2: Safely clean all CML-created symbols (both built-in and pack symbols) via SymbolTracker
    Engine._tracker:cleanup(symAPI)

    -- Step 3: Restore any previously suppressed third-party originals whose owning managed key is no longer active
    for managedKey, capturedList in pairs(Engine._suppressedOriginals) do
        if not activeBuiltInKeys[managedKey] and not activeBuiltInKeys[managedKey:lower()] then
            for _, origProps in ipairs(capturedList) do
                local okAdd, restored = pcall(function()
                    return symAPI:addUntranslatedText(origProps.originalText, origProps.layerID or "text-place", origProps.x, origProps.y)
                end)
                if okAdd and restored then
                    pcall(applySymbolProps, restored, origProps)
                end
            end
            Engine._suppressedOriginals[managedKey] = nil
        end
    end

    -- Step 4: Scan remaining map symbols for:
    --   a) Legacy/untracked built-in MapLabel_* keys (ghost cleanup across reloads)
    --   b) Per-instance reversible vanilla/third-party landmark rewrites
    --   c) Active-only reversible suppression of overlapping third-party hardcoded texts
    local managedExact, managedLower = Registry.getAllManagedKeys()
    local indicesToRemove = {}
    local symbolsToRebuild = {}
    local presentRewrites = {}

    local okTotal, totalSymbols = safeCall(symAPI, "getSymbolCount")
    totalSymbols = (okTotal and type(totalSymbols) == "number") and totalSymbols or 0

    for i = 0, totalSymbols - 1 do
        local okSym, sym = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if okSym and sym and not SymbolTracker.isProtectedSymbol(sym) then
            local okText, isText = safeCall(sym, "isText")
            if okText and isText == true then
                local okUntran, untranslated = safeCall(sym, "getUntranslatedText")
                if okUntran and type(untranslated) == "string" and untranslated ~= "" then
                    local rewriteRec = Engine._rewritesBySymbol[sym]
                    local isTrackedRewrite = rewriteRec ~= nil and matchesTrackedRewrite(symAPI, sym, rewriteRec)
                    if isTrackedRewrite then
                        presentRewrites[sym] = true
                    elseif rewriteRec ~= nil then
                        -- Stale/recycled rewrite wrapper: untrack cleanly
                        Engine._rewritesBySymbol[sym] = nil
                    end

                    local isManaged = managedExact[untranslated] or (managedLower[untranslated:lower()] ~= nil)
                    if isManaged then
                        indicesToRemove[#indicesToRemove + 1] = i
                    elseif isTrackedRewrite or Registry.isRewriteKey(untranslated) then
                        if not vanillaRewriteOn then
                            local posKey = buildPositionKey(sym:getWorldX(), sym:getWorldY())
                            local originalText = (isTrackedRewrite and rewriteRec.originalText)
                                or Engine._rewriteFallbackByKeyPos[untranslated .. "@" .. posKey]
                                or Registry.getDefaultSourceForRewrite(untranslated)
                            if originalText then
                                local props = captureSymbolProps(sym)
                                props.newText = originalText
                                props.isRestore = true
                                props.oldSym = sym
                                indicesToRemove[#indicesToRemove + 1] = i
                                symbolsToRebuild[#symbolsToRebuild + 1] = props
                            end
                        end
                    elseif not untranslated:find("^MapLabel_") then
                        local rewriteKey = Registry.findRewriteKey(untranslated)
                        if rewriteKey then
                            local canonicalKey = managedExact[rewriteKey] and rewriteKey
                                or managedLower[rewriteKey:lower()]
                            if canonicalKey then
                                -- Only suppress third-party hardcoded text when our matching managed label is ACTIVE!
                                if activeBuiltInKeys[canonicalKey] or activeBuiltInKeys[canonicalKey:lower()] then
                                    local origProps = captureSymbolProps(sym)
                                    origProps.originalText = untranslated
                                    Engine._suppressedOriginals[canonicalKey] = Engine._suppressedOriginals[canonicalKey] or {}
                                    table.insert(Engine._suppressedOriginals[canonicalKey], origProps)
                                    indicesToRemove[#indicesToRemove + 1] = i
                                end
                            elseif vanillaRewriteOn and getTextOrNull and getTextOrNull(rewriteKey) then
                                local posKey = buildPositionKey(sym:getWorldX(), sym:getWorldY())
                                Engine._rewriteFallbackByKeyPos[rewriteKey .. "@" .. posKey] = untranslated
                                local props = captureSymbolProps(sym)
                                props.newText = rewriteKey
                                props.originalText = untranslated
                                props.rewriteKey = rewriteKey
                                props.isRewrite = true
                                indicesToRemove[#indicesToRemove + 1] = i
                                symbolsToRebuild[#symbolsToRebuild + 1] = props
                            end
                        end
                    end
                end
            end
        end
    end

    -- Prune stale rewrite entries no longer present in symAPI
    for sym, _ in pairs(Engine._rewritesBySymbol) do
        if not presentRewrites[sym] then
            Engine._rewritesBySymbol[sym] = nil
        end
    end

    -- Remove collected indices in descending order
    if #indicesToRemove > 0 then
        table.sort(indicesToRemove, function(a, b) return a > b end)
        local removed = {}
        for _, idx in ipairs(indicesToRemove) do
            if not removed[idx] then
                pcall(function() symAPI:removeSymbolByIndex(idx) end)
                removed[idx] = true
            end
        end
    end

    -- Apply per-instance vanilla rewrites or restorations
    for _, props in ipairs(symbolsToRebuild) do
        if props.oldSym then
            Engine._rewritesBySymbol[props.oldSym] = nil
        end
        local okAdd, sym = pcall(function()
            return symAPI:addUntranslatedText(props.newText, props.layerID or "text-place", props.x, props.y)
        end)
        if okAdd and sym then
            pcall(applySymbolProps, sym, props)
            if props.isRewrite then
                local fp, okFp = SymbolTracker.buildFingerprint(sym)
                if okFp and fp then
                    Engine._rewritesBySymbol[sym] = {
                        api = symAPI,
                        originalText = props.originalText,
                        rewriteKey = props.rewriteKey,
                        fingerprint = fp,
                    }
                end
            end
        end
    end

    -- Step 5: Render built-in mod & vanilla extra labels through controlled SymbolTracker transactions
    local builtinRendered = 0
    for _, data in ipairs(labelsToInsert) do
        if SymbolTracker.isTrackableText(data.key) then
            local okTx, txErr = Engine._tracker:applyTransaction(symAPI, function(tx)
                local sym = tx.createUntranslatedText(data.key, data.layerID or "text-place", data.x, data.y, {
                    packId = "__builtin__",
                    regionId = data.category or "POI",
                    symbolId = data.key,
                    uid = "__builtin__/" .. data.key,
                    kind = "text",
                })
                if not sym then
                    return false, "failed to create built-in label"
                end

                local r, g, b, a
                if colorMode == 2 then
                    r, g, b, a = 0.0, 0.0, 0.0, 0.0
                else
                    r = data.r or 0.0
                    g = data.g or 0.0
                    b = data.b or 0.0
                    a = data.a or 1.0
                end

                applySymbolProps(sym, {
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
                    minZoom = data.minZoom or 0.0,
                    maxZoom = data.maxZoom or 24.0,
                })
                tx.finalize(sym)
                return true
            end)
            if okTx then
                builtinRendered = builtinRendered + 1
            else
                addRenderDiag("warning", "BUILTIN_RENDER_FAILED", "__builtin__", data.key, txErr)
            end
        end
    end

    -- Step 6: Render enabled Vector Label Packs (plain translated text + texture icons)
    -- Missing icons are aggregated per pack & skipped without blocking healthy text/icons.
    local missingByPack = {}
    local missingSets = {}
    local packTextRendered = 0
    local packTextureRendered = 0
    local packIconsMissing = 0
    local packSymbolsFailed = 0

    if masterOn then
        local activePackItems = PackManager._collectActiveSymbolsInternal(activatedIndex)
        for _, item in ipairs(activePackItems) do
            local s = item.symbol
            local meta = {
                packId = item.packId,
                regionId = item.regionId,
                symbolId = s.id,
                uid = item.uid,
                kind = s.kind,
            }

            if s.kind == "texture" then
                if not Engine.isTextureSymbolDefined(s.symbolId) then
                    packIconsMissing = packIconsMissing + 1
                    missingSets[item.packId] = missingSets[item.packId] or {}
                    if not missingSets[item.packId][s.symbolId] then
                        missingSets[item.packId][s.symbolId] = true
                        missingByPack[item.packId] = missingByPack[item.packId] or {}
                        table.insert(missingByPack[item.packId], s.symbolId)
                    end
                else
                    local okTx, txErr = Engine._tracker:applyTransaction(symAPI, function(tx)
                        local sym = tx.createTexture(s.symbolId, s.x, s.y, meta)
                        if not sym then
                            return false, "createTexture failed"
                        end
                        applySymbolProps(sym, {
                            r = s.r,
                            g = s.g,
                            b = s.b,
                            a = s.a,
                            scale = (s.scale or 1.0) * scaleMultiplier,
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
                    if okTx then
                        packTextureRendered = packTextureRendered + 1
                    else
                        packSymbolsFailed = packSymbolsFailed + 1
                        addRenderDiag("warning", "PACK_TEXTURE_RENDER_FAILED", item.packId, item.uid, txErr)
                    end
                end
            elseif s.kind == "text" then
                if not SymbolTracker.isTrackableText(s.text) then
                    packSymbolsFailed = packSymbolsFailed + 1
                    addRenderDiag("warning", "UNTRACKABLE_TEXT_SKIPPED", item.packId, item.uid, "text is untrackable (empty or masked '?')")
                else
                    local okTx, txErr = Engine._tracker:applyTransaction(symAPI, function(tx)
                        local sym = tx.createTranslatedText(s.text, s.layerID or "text-note", s.x, s.y, meta)
                        if not sym then
                            return false, "createTranslatedText failed"
                        end
                        local r, g, b, a
                        if colorMode == 2 or not s.hasColor then
                            r, g, b, a = 0.0, 0.0, 0.0, 0.0
                        else
                            r, g, b, a = s.r, s.g, s.b, s.a
                        end
                        applySymbolProps(sym, {
                            r = r,
                            g = g,
                            b = b,
                            a = a,
                            scale = (s.scale or 1.0) * scaleMultiplier,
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
                    if okTx then
                        packTextRendered = packTextRendered + 1
                    else
                        packSymbolsFailed = packSymbolsFailed + 1
                        addRenderDiag("warning", "PACK_TEXT_RENDER_FAILED", item.packId, item.uid, txErr)
                    end
                end
            end
        end
    end

    Engine._missingIconsByPack = missingByPack
    logMissingIconsIfChanged(missingByPack)

    Engine._lastSyncStats = {
        builtinRendered = builtinRendered,
        packTextRendered = packTextRendered,
        packTextureRendered = packTextureRendered,
        packIconsMissing = packIconsMissing,
        packSymbolsFailed = packSymbolsFailed,
    }

    Engine._dirty = false
    return true
end

function Engine.markDirty(syncNowIfReady)
    Engine._dirty = true
    if syncNowIfReady and ISWorldMap_instance and MainScreen and MainScreen.instance and MainScreen.instance.inGame then
        Engine.sync(ISWorldMap_instance)
    end
end

-- Unified hot-reload entry point used by ModOptions Force Refresh, DebugTool Force Sync, and API.
-- Rescans external JSON packs atomically, marks dirty, and syncs the open world map if ready.
function Engine.reloadAll(mapUI)
    Engine._packsLoadedOnce = true
    local reloadOk, reloadErr = PackManager.reload()
    Engine._dirty = true

    local target = mapUI or ISWorldMap_instance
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
