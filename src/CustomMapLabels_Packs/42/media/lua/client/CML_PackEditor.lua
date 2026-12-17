-- CustomMapLabels_Packs P3.5b -- Per-Region Lock / Unlock In-Place Editing Workflow
-- Features:
--   * Strict disk-fresh session ownership (requireOwnedEditingLock) - never falls back to stale cache on I/O error (B1)
--   * Explicit 5-intent persisted phases: PREPARING, EDITING, SAVE_CLEANUP_PENDING, DISCARD_CLEANUP_PENDING,
--     ROLLBACK_CLEANUP_PENDING -> LOCKED, with bound cleanupTargets snapshots & checked phase writes (B2)
--   * Whole-map personal note ref + outsidePersonalFps tracking & unconditional missingPersonalCount fail-closed (B3)
--   * Full content-bound discard confirmation signature (I1), unified unreadable/oversized/masked draft conflict guard (I2),
--     real B42 GameMode object support + cross-session deletion confirmation (I3), zero-deep-copy render summary (N1)
-- Pure ASCII source code. All user-facing Chinese/English labels come from Translate/{CN,EN}/UI.json via getText().

local Exporter = require("CML_PackExporter")
local PackManager = require("CML_PackManager")
local Schema = require("CML_PackSchema")
local Engine = require("CML_Engine")
local UIUtil = require("CML_Packs_UIUtil")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local PackEditor = CML.PackEditor or {}

PackEditor.BOUNDS_PADDING = 600
PackEditor.DIFF_REFRESH_MS = 350
PackEditor.MODIFY_MATCH_RADIUS = 25.0

local HUGE = math.huge or (1 / 0)
local sessionSeq = 0
local saveContextProvider = nil
local activeSessionId = nil
-- Same-session live ownership table:
-- [sessionId] = { api = symAPI, personalRefs = { [sym]={ kind, initialKey, wasInBounds } }, draftRefs = { [sym]=true } }
local sessionOwnedRefs = {}

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= HUGE and n ~= -HUGE
end

local function roundNumber(val, decimals)
    if not isFinite(val) then
        return 0
    end
    local factor = 10 ^ (decimals or 2)
    if val >= 0 then
        return math.floor(val * factor + 0.5) / factor
    end
    return math.ceil(val * factor - 0.5) / factor
end

local function tr(key, ...)
    if type(getText) == "function" then
        local ok, val = pcall(getText, key, ...)
        if ok and type(val) == "string" then
            return val
        end
    end
    return key
end

local function nowMs()
    if type(getTimestampMs) == "function" then
        local ok, ms = pcall(getTimestampMs)
        if ok and type(ms) == "number" then
            return ms
        end
    end
    return math.floor((os.clock and os.clock() or 0) * 1000)
end

local function nextSessionId()
    sessionSeq = sessionSeq + 1
    return "cml_edit_" .. tostring(nowMs()) .. "_" .. tostring(sessionSeq)
end

local function safeCopyClipboard(text)
    if Clipboard and type(Clipboard.setClipboard) == "function" and type(text) == "string" then
        local ok = pcall(Clipboard.setClipboard, text)
        return ok == true
    end
    return false
end

local function isChineseLocale()
    if Translator and type(Translator.getLanguage) == "function" then
        local ok, lang = pcall(function()
            local l = Translator.getLanguage()
            return l and l:name() or ""
        end)
        if ok and type(lang) == "string" then
            local up = lang:upper()
            return up == "CN" or up == "ZH" or up == "CH"
        end
    end
    return false
end

local function resolveLocName(nameObj, fallback)
    if type(nameObj) == "string" and nameObj ~= "" then
        return nameObj
    end
    if type(nameObj) == "table" then
        if isChineseLocale() then
            return (nameObj.cn and nameObj.cn ~= "" and nameObj.cn)
                or (nameObj.en and nameObj.en ~= "" and nameObj.en)
                or tostring(fallback or "")
        end
        return (nameObj.en and nameObj.en ~= "" and nameObj.en)
            or (nameObj.cn and nameObj.cn ~= "" and nameObj.cn)
            or tostring(fallback or "")
    end
    return tostring(fallback or "")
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

local function coerceGameModeString(val)
    if type(val) == "string" then
        return val
    end
    if val == nil then
        return ""
    end
    -- I3: Real B42 getWorld():getGameMode() can return a zombie.core.GameMode Java object!
    local okName, nm = safeCall(val, "name")
    if okName and type(nm) == "string" and nm ~= "" then
        return nm
    end
    local okTs, ts = safeCall(val, "toString")
    if okTs and type(ts) == "string" and ts ~= "" then
        return ts
    end
    local okS, s = pcall(tostring, val)
    return (okS and type(s) == "string") and s or ""
end

-- =========================================================================
-- 0. Save / Server / Character Context Binding (B2, I3)
-- =========================================================================

function PackEditor.setSaveContextProvider(fn)
    saveContextProvider = (type(fn) == "function") and fn or nil
end

function PackEditor.resetSessionRefs()
    sessionOwnedRefs = {}
    activeSessionId = nil
end

function PackEditor.getCurrentSaveContext()
    if type(saveContextProvider) == "function" then
        local ok, custom = pcall(saveContextProvider)
        if ok and type(custom) == "table" then
            return {
                saveName = tostring(custom.saveName or "default_save"),
                serverKey = tostring(custom.serverKey or "singleplayer"),
                characterKey = tostring(custom.characterKey or "local_player"),
            }
        end
    end

    local saveName = "singleplayer_default"
    if type(getWorld) == "function" then
        local okW, world = pcall(getWorld)
        if okW and world then
            local okMode, mode = safeCall(world, "getGameMode")
            local okName, wName = safeCall(world, "getWorld")
            local mStr = okMode and coerceGameModeString(mode) or ""
            local wStr = (okName and type(wName) == "string" and wName ~= "") and wName or ""
            if mStr ~= "" or wStr ~= "" then
                saveName = mStr .. ":" .. wStr
            end
        end
    end

    local serverKey = "singleplayer"
    if type(isClient) == "function" then
        local okC, client = pcall(isClient)
        if okC and client == true then
            local sName = ""
            if type(getServerName) == "function" then
                local okSN, sn = pcall(getServerName)
                if okSN and type(sn) == "string" then sName = sn end
            end
            local sIp = ""
            if type(getServerIP) == "function" then
                local okSI, si = pcall(getServerIP)
                if okSI and type(si) == "string" then sIp = si end
            end
            serverKey = "mp:" .. sName .. "@" .. sIp
        end
    end

    -- I3: Use stable username + character full name (avoid volatile getOnlineID() across MP reconnects!)
    local charKey = "local_player"
    if type(getPlayer) == "function" then
        local okP, pl = pcall(getPlayer)
        if okP and pl then
            local okU, uname = safeCall(pl, "getUsername")
            local okD, desc = safeCall(pl, "getDescriptor")
            local fullName = ""
            if okD and desc then
                local okF, fn = safeCall(desc, "getForename")
                local okS, sn = safeCall(desc, "getSurname")
                fullName = tostring((okF and fn) or "") .. " " .. tostring((okS and sn) or "")
            end
            charKey = tostring((okU and uname) or "") .. "|" .. fullName
        end
    end

    return {
        saveName = saveName,
        serverKey = serverKey,
        characterKey = charKey,
    }
end

function PackEditor.saveContextsMatch(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return false
    end
    return tostring(a.saveName or "") == tostring(b.saveName or "")
        and tostring(a.serverKey or "") == tostring(b.serverKey or "")
        and tostring(a.characterKey or "") == tostring(b.characterKey or "")
end

PackManager.setSaveContextMatcher(function(lockCtx)
    return PackEditor.saveContextsMatch(lockCtx, PackEditor.getCurrentSaveContext())
end)

-- =========================================================================
-- 1. Full Structural Snapshot Key (I1: includes zoom bounds, perspective & applyZoom!)
-- =========================================================================

function PackEditor.buildSnapshotKey(snap)
    if type(snap) ~= "table" then
        return ""
    end
    local r, g, b, a = 0, 0, 0, 1
    if snap.hasColor ~= false then
        r = roundNumber(snap.r or 0, 3)
        g = roundNumber(snap.g or 0, 3)
        b = roundNumber(snap.b or 0, 3)
        a = roundNumber(snap.a ~= nil and snap.a or 1, 3)
    end
    local payload = (snap.kind == "text") and tostring(snap.text or "") or tostring(snap.symbolId or "")
    local layer = (snap.kind == "text") and tostring((snap.layerID and snap.layerID ~= "") and snap.layerID or "text-note") or ""
    return table.concat({
        tostring(snap.kind or ""),
        payload,
        layer,
        string.format("%.2f", roundNumber(snap.x or 0, 2)),
        string.format("%.2f", roundNumber(snap.y or 0, 2)),
        string.format("%.3f", roundNumber(snap.scale or 1, 3)),
        string.format("%.2f", roundNumber(snap.rotation or 0, 2)),
        string.format("%.3f", roundNumber(snap.anchorX ~= nil and snap.anchorX or 0.5, 3)),
        string.format("%.3f", roundNumber(snap.anchorY ~= nil and snap.anchorY or 0.5, 3)),
        string.format("%.3f,%.3f,%.3f,%.3f", r, g, b, a),
        string.format("%.2f..%.2f", roundNumber(snap.minZoom or 0, 2), roundNumber(snap.maxZoom ~= nil and snap.maxZoom or 24, 2)),
        (snap.matchPerspective == true) and "1" or "0",
        (snap.applyZoom ~= false) and "1" or "0",
    }, "|")
end

-- B1: Strict disk-fresh lock ownership & save-context verification before any read/save/discard/cleanup!
local function requireOwnedEditingLock(expectedSessionId)
    local lockObj, lockErr, status = PackManager.getEditingLockStrict()
    if status ~= "ok" or not lockObj then
        return nil, "editing lock unavailable (" .. tostring(status) .. ": " .. tostring(lockErr or "none") .. ")"
    end
    local expSid = expectedSessionId or activeSessionId
    if expSid ~= nil and lockObj.sessionId ~= expSid then
        return nil, tr("UI_CML_Edit_ErrSessionChanged")
    end
    if not PackEditor.saveContextsMatch(lockObj.saveContext, PackEditor.getCurrentSaveContext()) then
        return nil, tr("UI_CML_Edit_ErrWrongSaveContext")
    end
    return lockObj, nil
end

local function computeRegionBounds(region)
    local minX, maxX, minY, maxY = nil, nil, nil, nil
    local function includePt(x, y)
        if not isFinite(x) or not isFinite(y) then
            return
        end
        if not minX or x < minX then minX = x end
        if not maxX or x > maxX then maxX = x end
        if not minY or y < minY then minY = y end
        if not maxY or y > maxY then maxY = y end
    end

    for _, sym in ipairs((region and region.symbols) or {}) do
        includePt(sym.x, sym.y)
    end
    if region and region.scope and region.scope.center then
        includePt(region.scope.center.x, region.scope.center.y)
    end
    if not minX then
        minX, maxX, minY, maxY = 10000, 11000, 9500, 10500
    end

    local pad = PackEditor.BOUNDS_PADDING
    return {
        x1 = roundNumber(minX - pad, 2),
        y1 = roundNumber(minY - pad, 2),
        x2 = roundNumber(maxX + pad, 2),
        y2 = roundNumber(maxY + pad, 2),
    }
end

local function makeBoundsRectOps(bounds)
    local op = Exporter.makeRectOp("add", bounds.x1, bounds.y1, bounds.x2, bounds.y2)
    return { op }
end

local function findPackEntryById(packId)
    local packs = PackManager.getPacks() or {}
    for i = 1, #packs do
        if packs[i].packId == packId then
            return packs[i]
        end
    end
    return nil
end

local function removeSymbolRefs(symAPI, refs)
    if not symAPI or type(refs) ~= "table" or #refs == 0 then
        return 0, {}
    end
    local targetSet = {}
    for i = 1, #refs do
        if refs[i] ~= nil then
            targetSet[refs[i]] = true
        end
    end
    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or type(total) ~= "number" then
        return #refs, refs
    end
    local failures = 0
    for i = total - 1, 0, -1 do
        local okSym, cur = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if okSym and cur ~= nil and targetSet[cur] then
            local okRm = pcall(function() symAPI:removeSymbolByIndex(i) end)
            if okRm then
                targetSet[cur] = nil
            else
                failures = failures + 1
            end
        end
    end
    local residuals = {}
    for symRef, _ in pairs(targetSet) do
        failures = failures + 1
        residuals[#residuals + 1] = symRef
    end
    return failures, residuals
end

local function spawnDraftSymbol(symAPI, snap)
    local sym = nil
    local okCreate, res
    if snap.kind == "text" then
        okCreate, res = pcall(function()
            return symAPI:addTranslatedText(snap.text, snap.layerID or "text-note", snap.x, snap.y)
        end)
    elseif snap.kind == "texture" then
        okCreate, res = pcall(function()
            return symAPI:addTexture(snap.symbolId, snap.x, snap.y)
        end)
    else
        return nil, "unsupported symbol kind: " .. tostring(snap.kind)
    end
    if not okCreate or not res then
        return nil, "failed to create draft symbol: " .. tostring(res)
    end
    sym = res

    local r, g, b, a = 0.0, 0.0, 0.0, 1.0
    if snap.hasColor ~= false then
        r = snap.r or 0.0
        g = snap.g or 0.0
        b = snap.b or 0.0
        a = (snap.a ~= nil) and snap.a or 1.0
    end

    local okProps, propErr = pcall(Engine.applySymbolProps, sym, {
        x = snap.x,
        y = snap.y,
        r = r,
        g = g,
        b = b,
        a = a,
        scale = snap.scale or 1.0,
        rotation = snap.rotation or 0.0,
        anchorX = (snap.anchorX ~= nil) and snap.anchorX or 0.5,
        anchorY = (snap.anchorY ~= nil) and snap.anchorY or 0.5,
        matchPerspective = snap.matchPerspective == true,
        applyZoom = snap.applyZoom ~= false,
        minZoom = snap.minZoom or 0.0,
        maxZoom = (snap.maxZoom ~= nil) and snap.maxZoom or 24.0,
        userDefined = true,
    })
    if not okProps then
        return sym, "failed to style draft symbol: " .. tostring(propErr)
    end

    local okUser, isUser = safeCall(sym, "isUserDefined")
    if not okUser or isUser ~= true then
        return sym, "draft symbol is not userDefined after spawn"
    end
    return sym, nil
end

local function copyMultiset(src)
    local out = {}
    if type(src) == "table" then
        for k, v in pairs(src) do
            if type(k) == "string" and type(v) == "number" and v > 0 then
                out[k] = v
            end
        end
    end
    return out
end

local function getLiveSessionState(lockObj, symAPI)
    if not lockObj or not lockObj.sessionId or not symAPI then
        return nil
    end
    local rec = sessionOwnedRefs[lockObj.sessionId]
    if rec and rec.api == symAPI then
        return rec
    end
    return nil
end

-- Reasons returned by Exporter.extractSymbolSnapshot that mean a userDefined candidate inside editBounds
-- could NOT be reliably represented or tracked (I2: illiterates '???', >512 text, missing symbolId, etc.)
local UNRELIABLE_DRAFT_SKIP_REASONS = {
    untrackable_text = true,
    text_too_long = true,
    missing_symbol_id = true,
    symbol_id_too_long = true,
    unsupported_kind = true,
}

-- Strict single-pass symbol classifier over symAPI for computeEditDiff & cleanup:
--   * Fails closed on ANY enumeration, coordinate, or snapshot read error.
--   * Recognizes whole-map live personalRefs (including outside notes dragged INTO editBounds!) (B3).
--   * Recognizes outsidePersonalFps even across restarts when unmodified outside notes enter editBounds (B3).
--   * Unconditionally raises personalConflict whenever missingPersonalCount > 0 (EVEN in liveSession!) (B3).
--   * Treats ALL unreliable userDefined symbols ('???', >512 chars, etc.) as conflict for BOTH save & cleanup (I2).
local function inspectEditArea(symAPI, lockObj)
    if not symAPI or not lockObj or not lockObj.editBounds then
        return { ok = false, complete = false, err = "missing symAPI or editBounds", readErrorCount = 1 }
    end
    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or type(total) ~= "number" or total < 0 then
        return { ok = false, complete = false, err = "failed to read symbol count", readErrorCount = 1 }
    end

    local boundsOps = makeBoundsRectOps(lockObj.editBounds)
    local live = getLiveSessionState(lockObj, symAPI)
    local remainingPre = copyMultiset(lockObj.preExistingFps)
    local remainingOutside = copyMultiset(lockObj.outsidePersonalFps)

    local inBoundsRecords = {}
    local readErrors = 0
    local untrackableCount = 0
    local outOfBoundsDraftCount = 0

    for i = 0, total - 1 do
        local okSym, sym = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if not okSym or not sym then
            readErrors = readErrors + 1
        else
            local okX, wx = safeCall(sym, "getWorldX")
            local okY, wy = safeCall(sym, "getWorldY")
            if not okX or not okY or not isFinite(wx) or not isFinite(wy) then
                readErrors = readErrors + 1
            else
                local inBounds = Exporter.containsPoint(boundsOps, wx, wy)
                if inBounds then
                    local snap, skipReason, isReadErr = Exporter.extractSymbolSnapshot(symAPI, sym, i, { includeShared = false })
                    if isReadErr then
                        readErrors = readErrors + 1
                    elseif not snap then
                        if UNRELIABLE_DRAFT_SKIP_REASONS[skipReason] then
                            untrackableCount = untrackableCount + 1
                        end
                    else
                        inBoundsRecords[#inBoundsRecords + 1] = {
                            index = i,
                            sym = sym,
                            snap = snap,
                            key = PackEditor.buildSnapshotKey(snap),
                        }
                    end
                elseif live then
                    if live.draftRefs[sym] then
                        local okU, isU = safeCall(sym, "isUserDefined")
                        if okU and isU == true then
                            outOfBoundsDraftCount = outOfBoundsDraftCount + 1
                        end
                    elseif live.personalRefs[sym] then
                        local pInfo = live.personalRefs[sym]
                        local okU, isU = safeCall(sym, "isUserDefined")
                        local okSh, isSh = safeCall(sym, "isShared")
                        if okU and isU == true and okSh and isSh == false then
                            if pInfo.wasInBounds and pInfo.initialKey and (remainingPre[pInfo.initialKey] or 0) > 0 then
                                remainingPre[pInfo.initialKey] = remainingPre[pInfo.initialKey] - 1
                            end
                        end
                    end
                end
            end
        end
    end

    if readErrors > 0 then
        return {
            ok = false,
            complete = false,
            err = "incomplete symbol scan (" .. tostring(readErrors) .. " read error(s))",
            readErrorCount = readErrors,
        }
    end

    -- Step A: In live session, protect ALL exact personalRefs (both originally in-bounds AND dragged-in from outside!) (B3)
    local isPersonalRec = {}
    if live then
        for idx, rec in ipairs(inBoundsRecords) do
            local pInfo = live.personalRefs[rec.sym]
            if pInfo and (not live.draftRefs[rec.sym]) and pInfo.kind == rec.snap.kind then
                isPersonalRec[idx] = true
                if pInfo.wasInBounds then
                    if pInfo.initialKey and (remainingPre[pInfo.initialKey] or 0) > 0 then
                        remainingPre[pInfo.initialKey] = remainingPre[pInfo.initialKey] - 1
                    end
                else
                    if pInfo.initialKey and (remainingOutside[pInfo.initialKey] or 0) > 0 then
                        remainingOutside[pInfo.initialKey] = remainingOutside[pInfo.initialKey] - 1
                    end
                end
            end
        end
    end

    -- Step B: Match remaining preExistingFps (and outsidePersonalFps dragged inside) by exact snapshot key
    local draftRecords = {}
    for idx, rec in ipairs(inBoundsRecords) do
        if not isPersonalRec[idx] then
            if (remainingPre[rec.key] or 0) > 0 then
                remainingPre[rec.key] = remainingPre[rec.key] - 1
                isPersonalRec[idx] = true
            elseif (remainingOutside[rec.key] or 0) > 0 then
                remainingOutside[rec.key] = remainingOutside[rec.key] - 1
                isPersonalRec[idx] = true
            else
                draftRecords[#draftRecords + 1] = rec
            end
        end
    end

    local missingPersonalCount = 0
    for _, cnt in pairs(remainingPre) do
        if cnt > 0 then
            missingPersonalCount = missingPersonalCount + cnt
        end
    end

    return {
        ok = true,
        complete = true,
        err = nil,
        readErrorCount = 0,
        liveSession = (live ~= nil),
        draftRecords = draftRecords,
        untrackableCount = untrackableCount,
        outOfBoundsDraftCount = outOfBoundsDraftCount,
        missingPersonalCount = missingPersonalCount,
        -- B3: Unexplained missing pre-existing personal notes ALWAYS fail closed (even in liveSession!)
        personalConflict = (missingPersonalCount > 0),
    }
end

local function buildCleanupTargetKeyList(draftRecords)
    local keys = {}
    for i = 1, #(draftRecords or {}) do
        keys[i] = draftRecords[i].key
    end
    table.sort(keys)
    return keys
end

-- Strict two-pass targeted draft cleanup (B1, B2, B3, I2):
--   * Pass 1 verifies complete scan, zero personalConflict, zero OOB drafts, zero unreliable drafts (I2).
--   * Removes ONLY draft symbols matching the bound targetKeyList multiset (NEVER deletes brand-new symbols
--     drawn after a failed cleanup attempt!) (B2).
local function cleanupTargetDraftSymbols(symAPI, lockObj, targetKeyList)
    local area = inspectEditArea(symAPI, lockObj)
    if not area.ok or not area.complete then
        return false, area.readErrorCount or 1, area.err or "incomplete scan during cleanup"
    end
    if area.personalConflict then
        return false, 1, tr("UI_CML_Edit_ErrPersonalConflict", tostring(area.missingPersonalCount))
    end
    if area.outOfBoundsDraftCount > 0 then
        return false, 1, tr("UI_CML_Edit_ErrOutOfBounds", tostring(area.outOfBoundsDraftCount))
    end
    if area.untrackableCount > 0 then
        return false, 1, tr("UI_CML_Edit_ErrUntrackableText", tostring(area.untrackableCount))
    end

    -- Build exact target multiset from bound cleanupTargets (never sweeps arbitrary new notes!)
    local remainingTargets = {}
    for i = 1, #(targetKeyList or {}) do
        local k = targetKeyList[i]
        remainingTargets[k] = (remainingTargets[k] or 0) + 1
    end

    local toRemove = {}
    for i = 1, #area.draftRecords do
        local rec = area.draftRecords[i]
        if (remainingTargets[rec.key] or 0) > 0 then
            remainingTargets[rec.key] = remainingTargets[rec.key] - 1
            toRemove[#toRemove + 1] = rec
        end
    end

    local removeFailures = 0
    for k = #toRemove, 1, -1 do
        local rec = toRemove[k]
        local okCheck, cur = pcall(function() return symAPI:getSymbolByIndex(rec.index) end)
        if okCheck and cur == rec.sym then
            local okRm = pcall(function() symAPI:removeSymbolByIndex(rec.index) end)
            if not okRm then
                removeFailures = removeFailures + 1
            end
        else
            local found = false
            local okC2, tot2 = safeCall(symAPI, "getSymbolCount")
            if okC2 and type(tot2) == "number" then
                for j = tot2 - 1, 0, -1 do
                    local okS2, cur2 = pcall(function() return symAPI:getSymbolByIndex(j) end)
                    if okS2 and cur2 == rec.sym then
                        local okRm2 = pcall(function() symAPI:removeSymbolByIndex(j) end)
                        found = okRm2 == true
                        break
                    end
                end
            end
            if not found then
                removeFailures = removeFailures + 1
            end
        end
    end

    if removeFailures > 0 then
        return false, removeFailures, "draft cleanup failed to remove " .. tostring(removeFailures) .. " symbol(s)"
    end
    return true, 0, nil
end

function PackEditor.isEditing()
    return PackManager.getEditingLockSummary() ~= nil
end

function PackEditor.getActiveLock()
    return PackManager.getEditingLock(false)
end

function PackEditor.getActiveLockSummary()
    return PackManager.getEditingLockSummary()
end

-- =========================================================================
-- 2. Core Unlock / Diff / Save / Discard / Export Pipeline
-- =========================================================================

function PackEditor.unlockRegion(mapUI, packId, regionId)
    local targetMap = mapUI or ISWorldMap_instance
    local lockStatus = PackManager.getEditingLockStatus(true)
    if lockStatus == "corrupted" or lockStatus == "io_error" then
        return false, tr("UI_CML_Edit_ErrLockCorrupted", tostring(lockStatus))
    end
    if PackManager.getEditingLockSummary() ~= nil then
        return false, tr("UI_CML_Edit_ErrAlreadyEditing")
    end
    if CML.SelectionTool and (CML.SelectionTool.isActive(targetMap) or CML.SelectionTool.isExportModalOpen(targetMap)) then
        return false, tr("UI_CML_Edit_ErrSelectionActive")
    end

    local symAPI = Engine._resolveMapSymbolsAPI(targetMap)
    if not symAPI then
        return false, tr("UI_CML_Edit_ErrNoSymApi")
    end

    local entry = findPackEntryById(packId)
    if not entry or not entry.pack then
        return false, "unknown packId: " .. tostring(packId)
    end
    local reg = entry.pack.regionsById and entry.pack.regionsById[regionId] or nil
    if not reg then
        return false, "unknown regionId: " .. tostring(regionId)
    end

    local targetPackId = packId
    if entry.source == "api" then
        targetPackId = packId .. "_local"
        local existingLocal = findPackEntryById(targetPackId)
        if existingLocal then
            return false, tr("UI_CML_Edit_ErrApiLocalExists", targetPackId)
        end
    elseif entry.source == "file" and type(entry.rawText) ~= "string" then
        return false, "missing file snapshot for pack '" .. tostring(packId) .. "'"
    end

    local editBounds = computeRegionBounds(reg)
    local boundsOps = makeBoundsRectOps(editBounds)

    -- B3: Snapshot ALL pre-existing local personal notes across the ENTIRE map BEFORE spawning!
    -- Notes inside editBounds go into preExistingFps; notes outside go into outsidePersonalFps; ALL go into personalRefs!
    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or type(total) ~= "number" or total < 0 then
        return false, tr("UI_CML_Edit_ErrPreScanFailed", "failed to read symbol count")
    end

    local preExistingFps = {}
    local outsidePersonalFps = {}
    local personalRefs = {}
    local preReadErrors = 0
    for i = 0, total - 1 do
        local okSym, sym = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if not okSym or not sym then
            preReadErrors = preReadErrors + 1
        else
            local okX, wx = safeCall(sym, "getWorldX")
            local okY, wy = safeCall(sym, "getWorldY")
            if not okX or not okY or not isFinite(wx) or not isFinite(wy) then
                preReadErrors = preReadErrors + 1
            else
                local inBounds = Exporter.containsPoint(boundsOps, wx, wy)
                local snap, skipReason, isReadErr = Exporter.extractSymbolSnapshot(symAPI, sym, i, { includeShared = false })
                if isReadErr or (inBounds and UNRELIABLE_DRAFT_SKIP_REASONS[skipReason]) then
                    preReadErrors = preReadErrors + 1
                elseif snap then
                    local key = PackEditor.buildSnapshotKey(snap)
                    personalRefs[sym] = { kind = snap.kind, initialKey = key, wasInBounds = inBounds }
                    if inBounds then
                        preExistingFps[key] = (preExistingFps[key] or 0) + 1
                    else
                        outsidePersonalFps[key] = (outsidePersonalFps[key] or 0) + 1
                    end
                end
            end
        end
    end
    if preReadErrors > 0 then
        return false, tr("UI_CML_Edit_ErrPreScanFailed", tostring(preReadErrors) .. " read/mask error(s)")
    end

    local spawnableBaseline = {}
    local preservedMissing = {}
    for i = 1, #(reg.symbols or {}) do
        local snap = Exporter.packSymbolToSnapshot(reg.symbols[i], i)
        if snap then
            if snap.kind == "texture" and not Engine.isTextureSymbolDefined(snap.symbolId) then
                preservedMissing[#preservedMissing + 1] = snap
            else
                if snap.kind == "text" and snap.hasColor == false then
                    snap.r, snap.g, snap.b, snap.a = 0.0, 0.0, 0.0, 1.0
                    snap.hasColor = true
                end
                spawnableBaseline[#spawnableBaseline + 1] = snap
            end
        end
    end

    local sid = nextSessionId()
    local saveCtx = PackEditor.getCurrentSaveContext()
    local lockObj = {
        sessionId = sid,
        phase = "PREPARING",
        saveContext = saveCtx,
        packId = packId,
        targetPackId = targetPackId,
        regionId = regionId,
        source = entry.source,
        sourceId = entry.sourceId or "",
        version = entry.pack.version or "1.0.0",
        rawSnapshot = (entry.source == "file") and entry.rawText or "",
        author = entry.pack.author or "",
        packName = entry.pack.name,
        regionName = reg.name,
        regionScope = reg.scope,
        editBounds = editBounds,
        baselineSymbols = spawnableBaseline,
        preservedMissingSymbols = preservedMissing,
        preExistingFps = preExistingFps,
        outsidePersonalFps = outsidePersonalFps,
        cleanupTargets = {},
    }

    local okLock, lockErr = PackManager.acquireEditingLock(lockObj)
    if not okLock then
        return false, "failed to persist editing lock: " .. tostring(lockErr)
    end

    local syncOk = Engine.sync(targetMap)
    if syncOk ~= true then
        PackManager.clearEditingLock(sid)
        Engine.sync(targetMap)
        return false, tr("UI_CML_Edit_ErrSyncFailed")
    end

    local spawnedRefs = {}
    local spawnedKeyByRef = {}
    local draftRefSet = {}
    local spawnErr = nil
    for i = 1, #spawnableBaseline do
        local sym, err = spawnDraftSymbol(symAPI, spawnableBaseline[i])
        if sym ~= nil then
            spawnedRefs[#spawnedRefs + 1] = sym
            spawnedKeyByRef[sym] = PackEditor.buildSnapshotKey(spawnableBaseline[i])
            draftRefSet[sym] = true
        end
        if err then
            spawnErr = err
            break
        end
    end

    if spawnErr then
        local rbFailures, residualRefs = removeSymbolRefs(symAPI, spawnedRefs)
        if rbFailures == 0 then
            PackManager.clearEditingLock(sid)
            Engine.sync(targetMap)
            return false, "failed to spawn editable draft symbols (rolled back): " .. tostring(spawnErr)
        end
        -- B2: Persist explicit ROLLBACK_CLEANUP_PENDING with exact residual target keys!
        local residualKeys = {}
        for i = 1, #residualRefs do
            local rk = spawnedKeyByRef[residualRefs[i]]
            if rk and rk ~= "" then residualKeys[#residualKeys + 1] = rk end
        end
        table.sort(residualKeys)
        lockObj.phase = "ROLLBACK_CLEANUP_PENDING"
        lockObj.cleanupTargets = residualKeys
        PackManager.updateEditingLock(sid, lockObj)
        activeSessionId = sid
        sessionOwnedRefs[sid] = {
            api = symAPI,
            personalRefs = personalRefs,
            draftRefs = draftRefSet,
        }
        PackEditor.syncBanner(targetMap)
        return false, "spawn failed AND rollback left " .. tostring(rbFailures) .. " draft(s); retry Discard cleanup (" .. tostring(spawnErr) .. ")"
    end

    lockObj.phase = "EDITING"
    local okEditPhase, phaseErr = PackManager.updateEditingLock(sid, lockObj)
    if not okEditPhase then
        local rbFailures, residualRefs = removeSymbolRefs(symAPI, spawnedRefs)
        if rbFailures == 0 then
            PackManager.clearEditingLock(sid)
            Engine.sync(targetMap)
        else
            local residualKeys = {}
            for i = 1, #residualRefs do
                local rk = spawnedKeyByRef[residualRefs[i]]
                if rk and rk ~= "" then residualKeys[#residualKeys + 1] = rk end
            end
            table.sort(residualKeys)
            lockObj.phase = "ROLLBACK_CLEANUP_PENDING"
            lockObj.cleanupTargets = residualKeys
            PackManager.updateEditingLock(sid, lockObj)
            activeSessionId = sid
            sessionOwnedRefs[sid] = { api = symAPI, personalRefs = personalRefs, draftRefs = draftRefSet }
        end
        return false, "failed to commit EDITING phase: " .. tostring(phaseErr)
    end

    activeSessionId = sid
    sessionOwnedRefs[sid] = {
        api = symAPI,
        personalRefs = personalRefs,
        draftRefs = draftRefSet,
    }

    if targetMap and targetMap._cmlPackManagerWin and targetMap._cmlPackManagerWin:isVisible() then
        targetMap._cmlPackManagerWin:close()
    end

    if targetMap and targetMap.mapAPI and type(targetMap.mapAPI.transitionTo) == "function" then
        local ctr = (reg.scope and reg.scope.center) or {
            x = (editBounds.x1 + editBounds.x2) * 0.5,
            y = (editBounds.y1 + editBounds.y2) * 0.5,
        }
        pcall(function() targetMap.mapAPI:transitionTo(ctr.x, ctr.y, 13.5) end)
    end

    PackEditor.syncBanner(targetMap)
    return true, nil, {
        sessionId = sid,
        spawned = #spawnableBaseline,
        preservedMissing = #preservedMissing,
        editBounds = editBounds,
    }
end

local function isSameDiffKind(a, b)
    if a.kind ~= b.kind then
        return false
    end
    if a.kind == "texture" then
        return a.symbolId == b.symbolId
    end
    return true
end

function PackEditor.computeEditDiff(mapUI, opts)
    opts = opts or {}
    local targetMap = mapUI or ISWorldMap_instance
    local lockObj
    if opts.strictDisk then
        local err
        lockObj, err = requireOwnedEditingLock(opts.expectedSessionId)
        if not lockObj then
            local isWrongCtx = tostring(err):find("save", 1, true) ~= nil or err == tr("UI_CML_Edit_ErrWrongSaveContext")
            return { ok = false, complete = false, contextMismatch = isWrongCtx, err = err }
        end
    else
        lockObj = PackManager.getEditingLock(false)
        if not lockObj then
            return { ok = false, complete = false, err = "no active editing session" }
        end
        if not PackEditor.saveContextsMatch(lockObj.saveContext, PackEditor.getCurrentSaveContext()) then
            return {
                ok = false,
                complete = false,
                contextMismatch = true,
                err = tr("UI_CML_Edit_ErrWrongSaveContext"),
            }
        end
    end

    local symAPI = Engine._resolveMapSymbolsAPI(targetMap)
    if not symAPI then
        return { ok = false, complete = false, err = "symbols API unavailable" }
    end

    local area = inspectEditArea(symAPI, lockObj)
    if not area.ok or not area.complete then
        return {
            ok = false,
            complete = false,
            err = area.err or ("scan incomplete (" .. tostring(area.readErrorCount) .. " read errors)"),
            readErrorCount = area.readErrorCount or 1,
        }
    end

    local draftItems = {}
    local sortedDraftKeys = {}
    for i = 1, #area.draftRecords do
        draftItems[i] = area.draftRecords[i].snap
        sortedDraftKeys[i] = area.draftRecords[i].key
    end
    table.sort(sortedDraftKeys)

    local baseline = lockObj.baselineSymbols or {}
    local baseMatched = {}
    local draftMatched = {}
    local unchanged = 0
    local modified = 0

    local baseByKey = {}
    for j = 1, #baseline do
        local k = PackEditor.buildSnapshotKey(baseline[j])
        baseByKey[k] = baseByKey[k] or {}
        baseByKey[k][#baseByKey[k] + 1] = j
    end

    for i = 1, #draftItems do
        local k = PackEditor.buildSnapshotKey(draftItems[i])
        local bucket = baseByKey[k]
        if bucket and #bucket > 0 then
            local bIdx = table.remove(bucket, 1)
            baseMatched[bIdx] = true
            draftMatched[i] = true
            unchanged = unchanged + 1
        end
    end

    local maxR2 = PackEditor.MODIFY_MATCH_RADIUS * PackEditor.MODIFY_MATCH_RADIUS
    for i = 1, #draftItems do
        if not draftMatched[i] then
            local d = draftItems[i]
            local bestJ = nil
            local bestD2 = maxR2 + 1e-9
            for j = 1, #baseline do
                if not baseMatched[j] and isSameDiffKind(baseline[j], d) then
                    local dx = (baseline[j].x or 0) - (d.x or 0)
                    local dy = (baseline[j].y or 0) - (d.y or 0)
                    local d2 = dx * dx + dy * dy
                    if d2 <= maxR2 and d2 < bestD2 then
                        bestD2 = d2
                        bestJ = j
                    end
                end
            end
            if bestJ then
                baseMatched[bestJ] = true
                draftMatched[i] = true
                modified = modified + 1
            end
        end
    end

    local added = 0
    for i = 1, #draftItems do
        if not draftMatched[i] then
            added = added + 1
        end
    end

    local deleted = 0
    local deletedLabels = {}
    for j = 1, #baseline do
        if not baseMatched[j] then
            deleted = deleted + 1
            deletedLabels[#deletedLabels + 1] = (baseline[j].kind == "text") and baseline[j].text or baseline[j].symbolId
        end
    end

    local draftsUncommitted = (not area.liveSession)
        and (lockObj.phase == "PREPARING" or (#baseline > 0 and #draftItems == 0))
    -- I3: Flag unexplained cross-session partial deletions so caller/UI must explicitly confirm before overwriting!
    local crossSessionDeletions = (not area.liveSession) and (not draftsUncommitted) and (deleted > 0)

    local finalItems = {}
    for i = 1, #draftItems do
        finalItems[#finalItems + 1] = draftItems[i]
    end
    local preserved = lockObj.preservedMissingSymbols or {}
    for i = 1, #preserved do
        finalItems[#finalItems + 1] = preserved[i]
    end

    local otherRegionsCount = 0
    local baseEntry = findPackEntryById(lockObj.packId)
    if baseEntry and baseEntry.pack and baseEntry.pack.regions then
        for _, r in ipairs(baseEntry.pack.regions) do
            if r.id ~= lockObj.regionId then
                otherRegionsCount = otherRegionsCount + #(r.symbols or {})
            end
        end
    end

    local totalPackSymbols = #finalItems + otherRegionsCount
    local overLimit = (totalPackSymbols > Schema.LIMITS.MAX_SYMBOLS_PER_PACK)

    -- I1: Full content-bound signature including sessionId, phase, counts, AND sorted snapshot key multiset!
    local fullSig = table.concat({
        tostring(lockObj.sessionId),
        tostring(lockObj.phase),
        tostring(area.missingPersonalCount or 0),
        tostring(area.outOfBoundsDraftCount or 0),
        tostring(area.untrackableCount or 0),
        table.concat(sortedDraftKeys, "\n"),
    }, "||")

    return {
        ok = true,
        complete = true,
        err = nil,
        items = finalItems,
        draftItems = draftItems,
        draftRecords = area.draftRecords,
        sortedDraftKeys = sortedDraftKeys,
        added = added,
        modified = modified,
        deleted = deleted,
        deletedLabels = deletedLabels,
        unchanged = unchanged,
        preservedMissing = #preserved,
        totalRegionSymbols = #finalItems,
        totalPackSymbols = totalPackSymbols,
        overLimit = overLimit,
        readErrorCount = 0,
        liveSession = area.liveSession,
        personalConflict = area.personalConflict == true,
        missingPersonalCount = area.missingPersonalCount or 0,
        hasOutOfBoundsDraft = (area.outOfBoundsDraftCount or 0) > 0,
        outOfBoundsCount = area.outOfBoundsDraftCount or 0,
        hasUntrackableDraft = (area.untrackableCount or 0) > 0,
        untrackableCount = area.untrackableCount or 0,
        draftsUncommitted = draftsUncommitted == true,
        crossSessionDeletions = crossSessionDeletions == true,
        phase = lockObj.phase,
        sig = fullSig,
    }
end

local function buildUpdatedJsonFromLock(lockObj, diff)
    local baseEntry = findPackEntryById(lockObj.packId)
    local basePack = baseEntry and baseEntry.pack or nil
    local scope = lockObj.regionScope or { type = "vanilla", modIds = {} }
    local center = (scope.center and isFinite(scope.center.x) and isFinite(scope.center.y))
        and scope.center
        or Exporter.computeSelectionCenter(nil, diff.items)

    local iconAnalysis = Exporter.analyzeCustomIcons(diff.items)
    local packName = (basePack and basePack.name) or lockObj.packName or { en = lockObj.packId, cn = lockObj.packId }
    local regionName = lockObj.regionName or { en = lockObj.regionId, cn = lockObj.regionId }

    local meta = {
        packId = lockObj.targetPackId or lockObj.packId,
        packNameEn = type(packName) == "table" and (packName.en or packName.cn) or tostring(packName),
        packNameCn = type(packName) == "table" and (packName.cn or packName.en) or tostring(packName),
        regionId = lockObj.regionId,
        regionNameEn = type(regionName) == "table" and (regionName.en or regionName.cn) or tostring(regionName),
        regionNameCn = type(regionName) == "table" and (regionName.cn or regionName.en) or tostring(regionName),
        author = (basePack and basePack.author) or lockObj.author or "",
        version = Exporter.bumpPatchVersion((basePack and basePack.version) or lockObj.version),
        scopeType = (scope.type == "mod") and "mod" or "vanilla",
        modIds = scope.modIds or {},
        workshopId = scope.workshopId or "",
        center = center,
        requiredIconMods = iconAnalysis.requiredIconMods,
        basePack = basePack,
        targetRegionId = lockObj.regionId,
    }

    local jsonStr, err = Exporter.exportToJson(diff.items, meta)
    return jsonStr, err, baseEntry
end

local function checkDiffSaveBlockers(diff, opts)
    opts = opts or {}
    if not diff.ok or not diff.complete then
        return diff.err or "incomplete scan"
    end
    if diff.personalConflict then
        return tr("UI_CML_Edit_ErrPersonalConflict", tostring(diff.missingPersonalCount))
    end
    if diff.draftsUncommitted then
        return tr("UI_CML_Edit_ErrUncommittedCrash")
    end
    if diff.crossSessionDeletions and opts.confirmCrossSessionDeletions ~= true then
        return tr("UI_CML_Edit_ErrCrossSessionDeleteConfirm", tostring(diff.deleted))
    end
    if diff.hasOutOfBoundsDraft then
        return tr("UI_CML_Edit_ErrOutOfBounds", tostring(diff.outOfBoundsCount))
    end
    if diff.hasUntrackableDraft then
        return tr("UI_CML_Edit_ErrUntrackableText", tostring(diff.untrackableCount))
    end
    if #diff.items == 0 then
        return tr("UI_CML_Edit_ErrEmptyRegion")
    end
    if diff.overLimit then
        return tr("UI_CML_Edit_ErrOverLimit", diff.totalPackSymbols, Schema.LIMITS.MAX_SYMBOLS_PER_PACK)
    end
    return nil
end

function PackEditor.exportEditingJson(mapUI, opts)
    opts = opts or {}
    local targetMap = mapUI or ISWorldMap_instance
    local lockObj, lockErr = requireOwnedEditingLock(opts.expectedSessionId)
    if not lockObj then
        return false, lockErr
    end
    if lockObj.phase ~= "EDITING" then
        return false, "cannot export JSON while editing session is in phase '" .. tostring(lockObj.phase) .. "'"
    end
    local diff = PackEditor.computeEditDiff(targetMap, { strictDisk = true, expectedSessionId = lockObj.sessionId })
    local blockErr = checkDiffSaveBlockers(diff, { confirmCrossSessionDeletions = true })
    if blockErr then
        return false, blockErr
    end
    local jsonStr, err = buildUpdatedJsonFromLock(lockObj, diff)
    if not jsonStr then
        return false, err
    end
    if not safeCopyClipboard(jsonStr) then
        return false, tr("UI_CML_Export_ClipboardFail")
    end
    return true, nil, jsonStr, diff
end

function PackEditor.saveAndRelock(mapUI, opts)
    opts = opts or {}
    local targetMap = mapUI or ISWorldMap_instance
    -- B1: Strict disk-fresh ownership & saveContext check!
    local lockObj, lockErr = requireOwnedEditingLock(opts.expectedSessionId)
    if not lockObj then
        return false, lockErr
    end
    local symAPI = Engine._resolveMapSymbolsAPI(targetMap)
    if not symAPI then
        return false, tr("UI_CML_Edit_ErrNoSymApi")
    end

    -- B2: Strictly separate transaction intents!
    if lockObj.phase == "DISCARD_CLEANUP_PENDING" or lockObj.phase == "ROLLBACK_CLEANUP_PENDING" then
        return false, tr("UI_CML_Edit_ErrDiscardPending")
    end
    if lockObj.phase == "SAVE_CLEANUP_PENDING" then
        -- Pack already written; ONLY retry cleaning the bound cleanupTargets snapshot (never sweep new notes!)
        local cleanOk, _, cleanErr = cleanupTargetDraftSymbols(symAPI, lockObj, lockObj.cleanupTargets)
        if not cleanOk then
            return false, tostring(cleanErr)
        end
        local okClr, clrErr = PackManager.clearEditingLock(lockObj.sessionId)
        if not okClr then
            return false, "drafts cleaned but failed to clear lock: " .. tostring(clrErr)
        end
        sessionOwnedRefs[lockObj.sessionId] = nil
        if activeSessionId == lockObj.sessionId then activeSessionId = nil end
        PackEditor.closeBanner(targetMap)
        Engine.sync(targetMap)
        return true, nil, { targetPackId = lockObj.targetPackId, resumedCleanup = true }
    end

    if lockObj.phase ~= "EDITING" then
        return false, tr("UI_CML_Edit_ErrUncommittedCrash")
    end

    local diff = PackEditor.computeEditDiff(targetMap, { strictDisk = true, expectedSessionId = lockObj.sessionId })
    local blockErr = checkDiffSaveBlockers(diff, opts)
    if blockErr then
        return false, blockErr, diff
    end

    local jsonStr, buildErr, baseEntry = buildUpdatedJsonFromLock(lockObj, diff)
    if not jsonStr then
        return false, buildErr
    end

    local importOpts = {
        editingSessionId = lockObj.sessionId,
    }
    if lockObj.source == "file" then
        if not baseEntry or baseEntry.source ~= "file" then
            return false, tr("UI_CML_Edit_ErrBasePackStale")
        end
        if baseEntry.rawText ~= lockObj.rawSnapshot then
            return false, tr("UI_CML_Edit_ErrBasePackStale")
        end
        importOpts.allowOverwrite = true
        importOpts.expectedFilename = baseEntry.sourceId
        importOpts.expectedOriginalRaw = lockObj.rawSnapshot
    else
        importOpts.allowOverwrite = false
    end

    local okImport, importErr, _, savedFilename = PackManager.importFromJson(jsonStr, importOpts)
    if not okImport then
        return false, importErr
    end

    -- B2: Persist SAVE_CLEANUP_PENDING with exact bound cleanupTargets AND check persistence result!
    local targetKeys = buildCleanupTargetKeyList(diff.draftRecords)
    lockObj.phase = "SAVE_CLEANUP_PENDING"
    lockObj.cleanupTargets = targetKeys
    local okPhase, phaseErr = PackManager.updateEditingLock(lockObj.sessionId, lockObj)
    if not okPhase then
        return false, "pack saved (" .. tostring(savedFilename) .. ") but failed to persist SAVE_CLEANUP_PENDING: " .. tostring(phaseErr)
    end

    local cleanOk, cleanErrCount, cleanErr = cleanupTargetDraftSymbols(symAPI, lockObj, targetKeys)
    if not cleanOk then
        return false, tr("UI_CML_Edit_SavedWithCleanupWarn", tostring(savedFilename), tostring(cleanErrCount), tostring(cleanErr))
    end

    local okClr, clrErr = PackManager.clearEditingLock(lockObj.sessionId)
    if not okClr then
        return false, "saved pack (" .. tostring(savedFilename) .. ") but failed to clear editing lock: " .. tostring(clrErr)
    end

    sessionOwnedRefs[lockObj.sessionId] = nil
    if activeSessionId == lockObj.sessionId then activeSessionId = nil end
    PackEditor.closeBanner(targetMap)
    Engine.sync(targetMap)

    return true, nil, {
        filename = savedFilename,
        diff = diff,
        cleanupErrors = 0,
        targetPackId = lockObj.targetPackId,
    }
end

function PackEditor.discardAndRelock(mapUI, opts)
    opts = opts or {}
    local targetMap = mapUI or ISWorldMap_instance
    -- B1: Strict disk-fresh ownership & saveContext check BEFORE touching any map symbol!
    local lockObj, lockErr = requireOwnedEditingLock(opts.expectedSessionId)
    if not lockObj then
        return false, lockErr
    end
    local symAPI = Engine._resolveMapSymbolsAPI(targetMap)
    if not symAPI then
        return false, tr("UI_CML_Edit_ErrNoSymApi")
    end

    if lockObj.phase == "SAVE_CLEANUP_PENDING" then
        return false, tr("UI_CML_Edit_ErrSavePending")
    end

    local targetKeys = nil
    if lockObj.phase == "DISCARD_CLEANUP_PENDING" or lockObj.phase == "ROLLBACK_CLEANUP_PENDING" then
        targetKeys = lockObj.cleanupTargets
    else
        local area = inspectEditArea(symAPI, lockObj)
        if not area.ok or not area.complete then
            return false, area.err or "incomplete scan; discard blocked"
        end
        if area.personalConflict then
            return false, tr("UI_CML_Edit_ErrPersonalConflict", tostring(area.missingPersonalCount))
        end
        if area.outOfBoundsDraftCount > 0 then
            return false, tr("UI_CML_Edit_ErrOutOfBounds", tostring(area.outOfBoundsDraftCount))
        end
        if area.untrackableCount > 0 then
            return false, tr("UI_CML_Edit_ErrUntrackableText", tostring(area.untrackableCount))
        end
        targetKeys = buildCleanupTargetKeyList(area.draftRecords)
        -- B2: Persist DISCARD_CLEANUP_PENDING with exact bound cleanupTargets AND check return value!
        lockObj.phase = "DISCARD_CLEANUP_PENDING"
        lockObj.cleanupTargets = targetKeys
        local okPhase, phaseErr = PackManager.updateEditingLock(lockObj.sessionId, lockObj)
        if not okPhase then
            return false, "failed to persist DISCARD_CLEANUP_PENDING: " .. tostring(phaseErr)
        end
    end

    local cleanOk, _, cleanErr = cleanupTargetDraftSymbols(symAPI, lockObj, targetKeys)
    if not cleanOk then
        return false, tostring(cleanErr)
    end

    local okClr, clrErr = PackManager.clearEditingLock(lockObj.sessionId)
    if not okClr then
        return false, "failed to clear editing lock: " .. tostring(clrErr)
    end

    sessionOwnedRefs[lockObj.sessionId] = nil
    if activeSessionId == lockObj.sessionId then activeSessionId = nil end
    PackEditor.closeBanner(targetMap)
    Engine.sync(targetMap)
    return true, nil
end

-- =========================================================================
-- 3. Floating Top Draft Banner UI (CML_EditDraftBanner) & Map Bounds Outline
-- =========================================================================

local EditDraftBanner = nil

local function buildEditBannerClass()
    if EditDraftBanner then
        return EditDraftBanner
    end
    if not ISPanel and type(require) == "function" then
        pcall(require, "ISUI/ISPanel")
    end
    if not ISButton and type(require) == "function" then
        pcall(require, "ISUI/ISButton")
    end
    if not ISPanel or not ISButton then
        return nil
    end

    EditDraftBanner = ISPanel:derive("CML_EditDraftBanner")

    function EditDraftBanner:new(x, y, width, height, mapUI, boundSessionId)
        local o = ISPanel:new(x, y, width, height)
        setmetatable(o, self)
        self.__index = self
        o.mapUI = mapUI
        o.boundSessionId = boundSessionId
        o.backgroundColor = { r = 0.14, g = 0.11, b = 0.05, a = 0.94 }
        o.borderColor = { r = 0.92, g = 0.68, b = 0.22, a = 0.96 }
        o.lastDiffMs = -10000
        o.cachedDiff = nil
        o.statusMsg = ""
        o.statusIsError = false
        o.confirmDiscardSig = nil
        o.confirmCrossSaveSig = nil
        return o
    end

    function EditDraftBanner:createChildren()
        ISPanel.createChildren(self)
        local fontS = UIFont and UIFont.Small
        local fontH = UIUtil.getFontHeight(fontS)
        local btnH = math.max(26, fontH + 8)
        local pad = 10
        local gap = 8

        local saveW = UIUtil.calcButtonWidth(tr("UI_CML_Edit_Btn_SaveLock"), 106, 20)
        local copyW = UIUtil.calcButtonWidth(tr("UI_CML_Edit_Btn_CopyJson"), 92, 20)
        local discW = math.max(
            UIUtil.calcButtonWidth(tr("UI_CML_Edit_Btn_Discard"), 88, 20),
            UIUtil.calcButtonWidth(tr("UI_CML_Edit_Btn_ConfirmDiscard"), 100, 20)
        )
        local jumpW = UIUtil.calcButtonWidth(tr("UI_CML_Btn_Jump"), 60, 18)

        local innerW = self.width - pad * 2
        local btnStartY = pad + fontH + 8
        local pos, btnBlockH = UIUtil.layoutButtonRows(
            {
                { w = saveW },
                { w = copyW },
                { w = discW },
                { w = jumpW, alignRight = true },
            },
            pad, btnStartY, innerW, btnH, gap, 6
        )

        self.saveBtn = ISButton:new(pos[1].x, pos[1].y, pos[1].w, pos[1].h, tr("UI_CML_Edit_Btn_SaveLock"), self, self.onSaveAndRelock)
        self.saveBtn:initialise()
        self:addChild(self.saveBtn)

        self.copyBtn = ISButton:new(pos[2].x, pos[2].y, pos[2].w, pos[2].h, tr("UI_CML_Edit_Btn_CopyJson"), self, self.onCopyJson)
        self.copyBtn:initialise()
        self:addChild(self.copyBtn)

        self.discardBtn = ISButton:new(pos[3].x, pos[3].y, pos[3].w, pos[3].h, tr("UI_CML_Edit_Btn_Discard"), self, self.onDiscard)
        self.discardBtn:initialise()
        self:addChild(self.discardBtn)

        self.jumpBtn = ISButton:new(pos[4].x, pos[4].y, pos[4].w, pos[4].h, tr("UI_CML_Btn_Jump"), self, self.onJump)
        self.jumpBtn:initialise()
        self:addChild(self.jumpBtn)

        self.layoutPad = pad
        self.statusLineY = btnStartY + btnBlockH + 6
        local desiredH = self.statusLineY + fontH + pad
        if self.setHeight then
            self:setHeight(desiredH)
        else
            self.height = desiredH
        end
    end

    function EditDraftBanner:resetDiscardConfirm()
        self.confirmDiscardSig = nil
        if self.discardBtn and self.discardBtn.setTitle then
            self.discardBtn:setTitle(tr("UI_CML_Edit_Btn_Discard"))
        end
    end

    function EditDraftBanner:refreshDiffIfNeeded(force)
        local t = nowMs()
        if not force and self.cachedDiff ~= nil and (t - (self.lastDiffMs or 0)) < PackEditor.DIFF_REFRESH_MS then
            return self.cachedDiff
        end
        self.cachedDiff = PackEditor.computeEditDiff(self.mapUI)
        self.lastDiffMs = t
        -- I1: Full content-bound sig invalidates both discard & cross-session save confirmations on ANY content edit!
        if self.confirmDiscardSig ~= nil and (not self.cachedDiff or not self.cachedDiff.ok or self.cachedDiff.sig ~= self.confirmDiscardSig) then
            self:resetDiscardConfirm()
        end
        if self.confirmCrossSaveSig ~= nil and (not self.cachedDiff or not self.cachedDiff.ok or self.cachedDiff.sig ~= self.confirmCrossSaveSig) then
            self.confirmCrossSaveSig = nil
        end
        return self.cachedDiff
    end

    function EditDraftBanner:onSaveAndRelock()
        self:resetDiscardConfirm()
        local diff = self:refreshDiffIfNeeded(true)
        local confirmCross = (diff and diff.ok and diff.crossSessionDeletions and self.confirmCrossSaveSig == diff.sig)
        local ok, errOrWarn, resOrDiff = PackEditor.saveAndRelock(self.mapUI, {
            expectedSessionId = self.boundSessionId,
            confirmCrossSessionDeletions = confirmCross,
        })
        if not ok then
            if resOrDiff and resOrDiff.crossSessionDeletions and resOrDiff.sig then
                self.confirmCrossSaveSig = resOrDiff.sig
            end
            self.statusMsg = tostring(errOrWarn or "save failed")
            self.statusIsError = true
            self:refreshDiffIfNeeded(true)
            return false
        end
        self.confirmCrossSaveSig = nil
        return true
    end

    function EditDraftBanner:onCopyJson()
        self:resetDiscardConfirm()
        local ok, err, jsonStr, diff = PackEditor.exportEditingJson(self.mapUI, {
            expectedSessionId = self.boundSessionId,
        })
        if ok then
            self.statusMsg = tr("UI_CML_Export_CopiedOk", diff and diff.totalRegionSymbols or 0, jsonStr and #jsonStr or 0)
            self.statusIsError = false
        else
            self.statusMsg = tostring(err)
            self.statusIsError = true
        end
    end

    function EditDraftBanner:onDiscard()
        self.confirmCrossSaveSig = nil
        local diff = self:refreshDiffIfNeeded(true)
        if not diff or not diff.ok or not diff.complete then
            self:resetDiscardConfirm()
            self.statusMsg = tostring((diff and diff.err) or "scan failed; discard blocked")
            self.statusIsError = true
            return false
        end
        local hasChanges = ((diff.added or 0) + (diff.modified or 0) + (diff.deleted or 0) > 0)
        if hasChanges and self.confirmDiscardSig ~= diff.sig then
            self.confirmDiscardSig = diff.sig
            if self.discardBtn and self.discardBtn.setTitle then
                self.discardBtn:setTitle(tr("UI_CML_Edit_Btn_ConfirmDiscard"))
            end
            self.statusMsg = tr("UI_CML_Edit_DiscardConfirmHint")
            self.statusIsError = true
            return false
        end
        self:resetDiscardConfirm()
        local ok, err = PackEditor.discardAndRelock(self.mapUI, {
            expectedSessionId = self.boundSessionId,
        })
        if not ok then
            self.statusMsg = tostring(err or "discard failed")
            self.statusIsError = true
            return false
        end
        return true
    end

    function EditDraftBanner:onJump()
        local summary = PackManager.getEditingLockSummary()
        if not summary or not self.mapUI or not self.mapUI.mapAPI or type(self.mapUI.mapAPI.transitionTo) ~= "function" then
            return
        end
        local eb = summary.editBounds
        local ctr = (summary.regionScope and summary.regionScope.center) or {
            x = (eb.x1 + eb.x2) * 0.5,
            y = (eb.y1 + eb.y2) * 0.5,
        }
        pcall(function() self.mapUI.mapAPI:transitionTo(ctr.x, ctr.y, 13.5) end)
    end

    function EditDraftBanner:render()
        ISPanel.render(self)
        local summary = PackManager.getEditingLockSummary()
        if not summary then
            return
        end
        local pad = self.layoutPad or 10
        local fontS = UIFont and UIFont.Small
        local innerW = self.width - pad * 2
        local diff = self:refreshDiffIfNeeded(false)

        local pName = resolveLocName(summary.packName, summary.packId)
        local rName = resolveLocName(summary.regionName, summary.regionId)
        local header
        if diff and diff.ok then
            header = tr(
                "UI_CML_Edit_BannerHeader",
                pName,
                rName,
                tostring(diff.added or 0),
                tostring(diff.modified or 0),
                tostring(diff.deleted or 0)
            )
        else
            header = "[EDIT] " .. pName .. " / " .. rName
        end
        self:drawText(UIUtil.truncateText(fontS, header, innerW), pad, pad, 1.0, 0.90, 0.50, 1, fontS)

        local statusTxt = self.statusMsg or ""
        local isErr = self.statusIsError == true
        if statusTxt == "" then
            if diff and not diff.ok then
                statusTxt = tostring(diff.err or "")
                isErr = true
            elseif diff and diff.personalConflict then
                statusTxt = tr("UI_CML_Edit_ErrPersonalConflict", tostring(diff.missingPersonalCount))
                isErr = true
            elseif diff and diff.draftsUncommitted then
                statusTxt = tr("UI_CML_Edit_ErrUncommittedCrash")
                isErr = true
            elseif diff and diff.hasOutOfBoundsDraft then
                statusTxt = tr("UI_CML_Edit_ErrOutOfBounds", tostring(diff.outOfBoundsCount))
                isErr = true
            elseif diff and diff.hasUntrackableDraft then
                statusTxt = tr("UI_CML_Edit_ErrUntrackableText", tostring(diff.untrackableCount))
                isErr = true
            elseif diff and diff.overLimit then
                statusTxt = tr("UI_CML_Edit_ErrOverLimit", diff.totalPackSymbols, Schema.LIMITS.MAX_SYMBOLS_PER_PACK)
                isErr = true
            elseif summary.source == "api" then
                statusTxt = tr("UI_CML_Edit_ApiBannerHint", tostring(summary.targetPackId))
            else
                statusTxt = tr("UI_CML_Edit_BannerHint")
            end
        end
        if statusTxt ~= "" then
            local sr = isErr and 1.0 or 0.85
            local sg = isErr and 0.45 or 0.92
            local sb = isErr and 0.40 or 0.78
            self:drawText(UIUtil.truncateText(fontS, statusTxt, innerW), pad, self.statusLineY or (self.height - 22), sr, sg, sb, 1, fontS)
        end
    end

    return EditDraftBanner
end

function PackEditor.closeBanner(mapUI)
    local targetMap = mapUI or ISWorldMap_instance
    if targetMap and targetMap._cmlEditBanner then
        local b = targetMap._cmlEditBanner
        if b.setVisible then b:setVisible(false) end
        if b.removeFromUIManager then b:removeFromUIManager() end
        targetMap._cmlEditBanner = nil
    end
end

function PackEditor.syncBanner(mapUI)
    local targetMap = mapUI or ISWorldMap_instance
    if not targetMap then
        return nil
    end
    local summary = PackManager.getEditingLockSummary()
    if not summary then
        PackEditor.closeBanner(targetMap)
        return nil
    end
    if targetMap._cmlEditBanner and targetMap._cmlEditBanner:isVisible() then
        if targetMap._cmlEditBanner.boundSessionId == summary.sessionId then
            return targetMap._cmlEditBanner
        end
        PackEditor.closeBanner(targetMap)
    end
    local Cls = buildEditBannerClass()
    if not Cls then
        return nil
    end
    local sw = (getCore and getCore():getScreenWidth()) or targetMap.width or 1280
    local fontH = UIUtil.getFontHeight(UIFont and UIFont.Small)
    local needW = UIUtil.calcButtonWidth(tr("UI_CML_Edit_Btn_SaveLock"), 106, 20)
        + UIUtil.calcButtonWidth(tr("UI_CML_Edit_Btn_CopyJson"), 92, 20)
        + UIUtil.calcButtonWidth(tr("UI_CML_Edit_Btn_ConfirmDiscard"), 100, 20)
        + UIUtil.calcButtonWidth(tr("UI_CML_Btn_Jump"), 60, 18)
        + 70
    local w = math.min(sw - 32, math.max(520, needW))
    local h = math.max(84, fontH * 3 + 48)
    local x = math.max(16, math.floor((sw - w) / 2))
    local y = 12
    local banner = Cls:new(x, y, w, h, targetMap, summary.sessionId)
    banner:initialise()
    banner:addToUIManager()
    if banner.bringToTop then
        banner:bringToTop()
    end
    targetMap._cmlEditBanner = banner
    return banner
end

function PackEditor.renderOverlay(mapUI)
    if not mapUI then
        return
    end
    local summary = PackManager.getEditingLockSummary()
    if not summary then
        if mapUI._cmlEditBanner then
            PackEditor.closeBanner(mapUI)
        end
        return
    end
    PackEditor.syncBanner(mapUI)

    if not PackEditor.saveContextsMatch(summary.saveContext, PackEditor.getCurrentSaveContext()) then
        return
    end

    local mapAPI = mapUI.mapAPI
    local eb = summary.editBounds
    if not mapAPI or not eb or type(mapAPI.worldToUIX) ~= "function" or type(mapAPI.worldToUIY) ~= "function" then
        return
    end
    local corners = {
        { x = mapAPI:worldToUIX(eb.x1, eb.y1), y = mapAPI:worldToUIY(eb.x1, eb.y1) },
        { x = mapAPI:worldToUIX(eb.x2, eb.y1), y = mapAPI:worldToUIY(eb.x2, eb.y1) },
        { x = mapAPI:worldToUIX(eb.x2, eb.y2), y = mapAPI:worldToUIY(eb.x2, eb.y2) },
        { x = mapAPI:worldToUIX(eb.x1, eb.y2), y = mapAPI:worldToUIY(eb.x1, eb.y2) },
    }
    if type(mapUI.drawLine) == "function" then
        for i = 1, 4 do
            local a = corners[i]
            local b = corners[(i % 4) + 1]
            if isFinite(a.x) and isFinite(a.y) and isFinite(b.x) and isFinite(b.y) then
                mapUI:drawLine(a.x, a.y, b.x, b.y, 0.85, 0.96, 0.72, 0.22)
            end
        end
    end
end

function PackEditor.closeForWorldMap(mapUI)
    PackEditor.closeBanner(mapUI)
end

CML.PackEditor = PackEditor
CML.unlockPackRegion = PackEditor.unlockRegion
CML.saveEditingRegion = PackEditor.saveAndRelock
CML.discardEditingRegion = PackEditor.discardAndRelock

return PackEditor
