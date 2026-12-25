local uiText=require("CML_GlyphFallback").translate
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
local Context = require("CML_CoverageStore")
local Schema = require("CML_PackSchema")
local Storage = require("CML_Storage")
local Engine = require("CML_Engine")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local PackEditor = CML.PackEditor or {}

PackEditor.BOUNDS_PADDING = 600
PackEditor.PREVIEW_DELAY_MS = 140
PackEditor.PREVIEW_BATCH_SIZE = 32
PackEditor.MODIFY_MATCH_RADIUS = 25.0

local HUGE = math.huge or (1 / 0)
local sessionSeq = 0
local saveContextProvider = nil
local activeSessionId = nil
-- Same-session live ownership table:
-- [sessionId] = { api = symAPI, personalRefs = { [sym]={ kind, initialKey, wasInBounds } }, draftRefs = { [sym]=true }, cleanupRefSet = { [sym]=true } or nil }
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
        local ok, val = pcall(uiText, key, ...)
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

local function safeCall(obj, methodName)
    if obj == nil then
        return false, nil
    end
    -- B42 logs explicit error() calls even inside pcall. Missing getters
    -- are ordinary capability checks, not exceptions.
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

local function coerceGameModeString(val)
    if type(val) == "string" then
        return val
    end
    if val == nil then
        return ""
    end
    -- B42 zombie.core.GameMode is not an enum. toString() returns its ID.
    local okTs, ts = safeCall(val, "toString")
    if okTs and type(ts) == "string" and ts ~= "" then
        return ts
    end
    local okName, nm = safeCall(val, "name")
    if okName and type(nm) == "string" and nm ~= "" then
        return nm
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

    local client = Exporter.clientMode()
    if client == nil then return nil end
    local serverKey, legacyServerKey = "singleplayer", nil
    if client then
        -- The old server name and IP are not unique across ports or accounts.
        -- Keep old metadata only to offer the non-destructive exit action.
        local ok, user, steam = pcall(Context.localAccount)
        if not ok or not user or type(getServerIP)~="function" or type(getServerPort)~="function"
            or saveName=="singleplayer_default" then return nil end
        local okIP, ip = pcall(getServerIP)
        local okPort, port = pcall(getServerPort)
        if not okIP or type(ip)~="string" or not ip:find("%S") or #ip>512 or ip:find("%c")
            or not okPort or type(port)~="string" or not port:match("^%d+$")
            or tonumber(port)<1 or tonumber(port)>65535 then return nil end
        local name = ""
        if type(getServerName)=="function" then
            local got, value = pcall(getServerName)
            if got and type(value)=="string" then name=value end
        end
        legacyServerKey = "mp:" .. name .. "@" .. ip
        serverKey = "mp2:" .. #ip .. ":" .. ip .. ":" .. port .. ":" .. #user .. ":" .. user .. ":" .. tostring(steam)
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

    if client and (charKey=="local_player" or charKey:match("^|%s*$")) then return nil end
    return {
        saveName = saveName,
        serverKey = serverKey,
        legacyServerKey = legacyServerKey,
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

local function legacyRecovery(a,b)
    return a and b and b.legacyServerKey and a.serverKey==b.legacyServerKey
        and a.saveName==b.saveName and a.characterKey==b.characterKey
end

PackManager.setSaveContextMatcher(function(lockCtx,strict)
    local now=PackEditor.getCurrentSaveContext()
    return PackEditor.saveContextsMatch(lockCtx,now) or (not strict and legacyRecovery(lockCtx,now))
end)

PackManager.setSaveKeyProvider(function()
    local now=PackEditor.getCurrentSaveContext()
    if type(now)~="table" then return nil end
    return tostring(now.saveName or "default").."|"..tostring(now.serverKey or "sp").."|"..tostring(now.characterKey or "local")
end)

-- =========================================================================
-- 1. Full Structural Snapshot Key (I1: includes zoom bounds, perspective & applyZoom!)
-- =========================================================================

-- WorldMapBaseSymbol.save stores (byte)(channel * 255f). Use the same
-- persistence domain on both sides, including the float round-trip at n/255.
local function savedChannel(v)
    local byte = math.floor(math.max(0, math.min(1, v)) * 255 + 0.00001)
    return roundNumber(roundNumber(byte / 255, 4), 3)
end

function PackEditor.buildSnapshotKey(snap)
    if type(snap) ~= "table" then
        return ""
    end
    local r, g, b, a = 0, 0, 0, 1
    if snap.hasColor ~= false then
        r = savedChannel(snap.r or 0)
        g = savedChannel(snap.g or 0)
        b = savedChannel(snap.b or 0)
        a = savedChannel(snap.a ~= nil and snap.a or 1)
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

-- Same content at the same location cannot prove ownership after a restart.
-- Strip the eight trailing style fields from the right (text may contain "|").
local function placementKey(key)
    return key:match("^(.*)|[^|]*|[^|]*|[^|]*|[^|]*|[^|]*|[^|]*|[^|]*|[^|]*$") or key
end

local function overlapsPersonal(lock, keys)
    local locations = {}
    for key, _ in pairs(lock.preExistingFps) do locations[placementKey(key)] = true end
    if not keys and #lock.baselineSymbols == 0 then return false end
    for i, snap in ipairs(lock.baselineSymbols) do
        if locations[placementKey((keys and keys[i]) or PackEditor.buildSnapshotKey(snap))] then return true end
    end
    return false
end

-- B1: Strict disk-fresh lock ownership & save-context verification before any read/save/discard/cleanup!
local function requireOwnedEditingLock(expectedSessionId, keepOnly)
    local lockObj, lockErr, status = PackManager.getEditingLockStrict()
    if status ~= "ok" or not lockObj then
        return nil, "editing lock unavailable (" .. tostring(status) .. ": " .. tostring(lockErr or "none") .. ")"
    end
    local expSid = expectedSessionId or activeSessionId
    if expSid ~= nil and lockObj.sessionId ~= expSid then
        return nil, tr("UI_CML_Edit_ErrSessionChanged")
    end
    local now = PackEditor.getCurrentSaveContext()
    if not PackEditor.saveContextsMatch(lockObj.saveContext, now) and not (keepOnly and legacyRecovery(lockObj.saveContext,now)) then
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

local function cloneTable(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for key, item in pairs(value) do out[key] = cloneTable(item) end
    return out
end

local function deriveGuidePack(entry, packId)
    local Json = require("CML_Json")
    local PackSchema = require("CML_PackSchema")
    local candidate = cloneTable(entry.pack)
    candidate.packId = packId
    candidate.guide = nil
    candidate.kind = nil
    candidate.canvasCount = nil
    candidate.regionsById = nil
    candidate.symbolCount = nil
    local valid, validErr = PackSchema.validatePack(candidate)
    if not valid then return nil, "guide base pack is invalid: " .. tostring(validErr) end
    local raw, encErr = Json.encode(candidate)
    if not raw then return nil, "failed to encode guide-derived pack: " .. tostring(encErr) end
    local filename, fileErr = PackManager.chooseImportFilename(packId)
    if not filename then return nil, fileErr end
    local ok, importErr = PackManager.importFromJson(raw, { allowOverwrite = false, expectedNewFilename = filename })
    if not ok then return nil, importErr end
    local derived = findPackEntryById(packId)
    if not derived or not derived.pack then return nil, "derived guide pack did not load" end
    return derived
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
    for i = total - 1, 0, -1 do
        local okSym, cur = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if okSym and cur ~= nil and targetSet[cur] and Exporter.nativePermission(cur, false) then
            pcall(function() symAPI:removeSymbolByIndex(i) end)
        end
    end
    -- A successful Java call does not prove removal. Re-enumerate after rollback.
    local okAfter, count = safeCall(symAPI, "getSymbolCount")
    if not okAfter or type(count) ~= "number" or count < 0 then return #refs, refs end
    local residuals = {}
    for i = 0, count - 1 do
        local okSym, cur = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if not okSym or cur == nil then return #refs, refs end
        if targetSet[cur] then residuals[#residuals + 1] = cur end
    end
    local failures = #residuals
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
    if not Exporter.nativePermission(sym, false) then return sym, "draft permission unavailable" end

    -- I1: Mark userDefined BEFORE styling so even if setRGBA/setScale throws partway through,
    -- any residual symbol on the map can still be read accurately by extractSymbolSnapshot!
    if type(sym.setUserDefined) == "function" then
        pcall(function() sym:setUserDefined(true) end)
    end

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

-- I1: Read the ACTUAL current state of residual symbols directly from symAPI (never use planned/expected style!)
-- Accepts either an array of symbol refs or a set table { [sym] = true }.
-- Returns (sortedKeys, untrackableCount, stillPresentRefSet)
local function collectResidualTargetKeys(symAPI, residualRefsOrSet)
    local refSet = {}
    local refCount = 0
    if type(residualRefsOrSet) == "table" then
        if #residualRefsOrSet > 0 then
            for i = 1, #residualRefsOrSet do
                local s = residualRefsOrSet[i]
                if s ~= nil and not refSet[s] then
                    refSet[s] = true
                    refCount = refCount + 1
                end
            end
        else
            for s, v in pairs(residualRefsOrSet) do
                if v and s ~= nil then
                    refSet[s] = true
                    refCount = refCount + 1
                end
            end
        end
    end
    if refCount == 0 then
        return {}, 0, {}
    end
    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or type(total) ~= "number" or total < 0 then
        return {}, refCount, refSet
    end
    local keys = {}
    local untrackable = 0
    local stillPresent = {}
    for i = 0, total - 1 do
        local okSym, sym = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if not okSym or sym == nil then
            untrackable = untrackable + 1
        elseif sym ~= nil and refSet[sym] then
            stillPresent[sym] = true
            local snap, _, isReadErr = Exporter.extractSymbolSnapshot(symAPI, sym, i, { includeShared = false, keepRawColor = true })
            if isReadErr or not snap then
                untrackable = untrackable + 1
            else
                keys[#keys + 1] = PackEditor.buildSnapshotKey(snap)
            end
        end
    end
    -- If enumeration failed, keep all original identities for the next retry.
    if untrackable > 0 then return {}, untrackable, refSet end
    table.sort(keys)
    return keys, 0, stillPresent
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
    private_locked = true,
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
local function inspectEditArea(symAPI, lockObj, preview)
    if not symAPI or not lockObj or not lockObj.editBounds then
        return { ok = false, complete = false, err = "missing symAPI or editBounds", readErrorCount = 1 }
    end
    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or type(total) ~= "number" or total < 0 then
        return { ok = false, complete = false, err = "failed to read symbol count", readErrorCount = 1 }
    end

    local boundsOps = makeBoundsRectOps(lockObj.editBounds)
    local live = getLiveSessionState(lockObj, symAPI)
    if not live and not (preview and preview.cursor) and overlapsPersonal(lockObj, preview and preview.keys) then
        return { ok = false, complete = false, err = tr("UI_CML_Edit_ErrOverlap") }
    end
    -- Only the read-only HUD uses a cursor. Destructive actions use a fresh
    -- synchronous scan, never the preview records or a cached object identity.
    local work = preview or {}
    local remainingPre = work.remainingPre or copyMultiset(lockObj.preExistingFps)
    local remainingOutside = work.remainingOutside or copyMultiset(lockObj.outsidePersonalFps)
    local inBoundsRecords = work.records or {}
    local readErrors = 0
    local untrackableCount = work.untrackable or 0
    local outOfBoundsDraftCount = work.outside or 0
    local first = work.cursor or 0
    local stop = preview and math.min(first + PackEditor.PREVIEW_BATCH_SIZE, total) or total
    for i = first, stop - 1 do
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
                    local snap, skipReason, isReadErr = Exporter.extractSymbolSnapshot(symAPI, sym, i, { includeShared = false, keepRawColor = true })
                    if isReadErr then
                        readErrors = readErrors + 1
                    elseif not snap then
                        if UNRELIABLE_DRAFT_SKIP_REASONS[skipReason] or (live and live.draftRefs[sym]) then
                            untrackableCount = untrackableCount + 1
                        end
                    else
                        local rec = { index = i, snap = snap, key = PackEditor.buildSnapshotKey(snap) }
                        if not preview then rec.sym = sym end
                        if live and not live.draftRefs[sym] then rec.personal = live.personalRefs[sym] end
                        inBoundsRecords[#inBoundsRecords + 1] = rec
                    end
                elseif live and live.draftRefs[sym] then
                    local okU, isU = safeCall(sym, "isUserDefined")
                    if not okU or type(isU)~="boolean" then
                        readErrors=readErrors+1
                    elseif isU then
                        outOfBoundsDraftCount = outOfBoundsDraftCount + 1
                    end
                elseif live and live.personalRefs[sym] then
                    local pInfo = live.personalRefs[sym]
                    local okU, isU = safeCall(sym, "isUserDefined")
                    local okSh, isSh = safeCall(sym, "isShared")
                    if not okU or type(isU)~="boolean" or not okSh or type(isSh)~="boolean" then
                        readErrors=readErrors+1
                    elseif isU and not isSh then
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
                else
                    -- B1: Reconcile outside-of-bounds personal notes across restarts as well!
                    local outSnap, _, isOutReadErr = Exporter.extractSymbolSnapshot(symAPI, sym, i, { includeShared = false, keepRawColor = true })
                    if isOutReadErr then
                        readErrors = readErrors + 1
                    elseif outSnap then
                        local outKey = PackEditor.buildSnapshotKey(outSnap)
                        if (remainingOutside[outKey] or 0) > 0 then
                            remainingOutside[outKey] = remainingOutside[outKey] - 1
                        elseif (remainingPre[outKey] or 0) > 0 then
                            remainingPre[outKey] = remainingPre[outKey] - 1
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

    if not preview then
        local okAfter,after=safeCall(symAPI,"getSymbolCount")
        if not okAfter or after~=total then
            return {ok=false,complete=false,err="symbol count changed during edit scan",readErrorCount=1}
        end
    end
    if preview and stop < total then
        work.remainingPre, work.remainingOutside = remainingPre, remainingOutside
        work.records, work.cursor = inBoundsRecords, stop
        work.untrackable, work.outside = untrackableCount, outOfBoundsDraftCount
        return { pending = true }
    end

    -- Step A: In live session, protect ALL exact personalRefs (both originally in-bounds AND dragged-in from outside!) (B3)
    -- When PackCanvas manages the live session, any in-bounds userDefined symbol
    -- that was NOT registered as a session draft belongs to the player's private
    -- notes and must never be absorbed into the pack or deleted on cleanup.
    local isPersonalRec = {}
    if live then
        for idx, rec in ipairs(inBoundsRecords) do
            local pInfo = rec.personal
            if pInfo and pInfo.kind == rec.snap.kind then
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
            elseif live.canvasManaged and not preview and rec.sym ~= nil and not (live.draftRefs and live.draftRefs[rec.sym]) then
                isPersonalRec[idx] = true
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

    -- B1: Unify in-bounds AND outside-of-bounds personal note reconciliation!
    -- Any unexplained disappearance from EITHER preExistingFps OR outsidePersonalFps
    -- (e.g. an outside personal note dragged into editBounds before a restart) fails closed!
    local missingPersonalCount = 0
    for _, cnt in pairs(remainingPre) do
        if cnt > 0 then
            missingPersonalCount = missingPersonalCount + cnt
        end
    end
    for _, cnt in pairs(remainingOutside) do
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
        -- Keep live object identity available to the diff stage.  In an active
        -- editor session a newly drawn user symbol is not automatically part
        -- of the draft.  Matching it to a baseline by fingerprint would turn
        -- a nearby add into a silent modification.  Preview scans omit Java
        -- objects, so the guard is applied only when the records carry refs.
        liveOwnedDraftRefs = (live and not preview) and live.draftRefs or nil,
        liveBaselineRefToIdx = (live and not preview) and live.baselineRefToIdx or nil,
        liveBaselineIds = live and live.baselineIds or nil,
        liveAddedRefs = (live and not preview) and live.addedRefs or nil,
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

local function freezeCleanupRefSet(live, records)
    if not live then
        return
    end
    local refSet = {}
    for i = 1, #(records or {}) do
        local s = records[i] and records[i].sym
        if s ~= nil then
            refSet[s] = true
        end
    end
    live.cleanupRefSet = refSet
end

-- A durable in-progress marker precedes destructive work. Without live object
-- identity a restart cannot distinguish a replacement from an interrupted deletion.
local function cleanupTargetDraftSymbols(symAPI, lockObj, targetKeyList, opts)
    opts = opts or {}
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

    local live = getLiveSessionState(lockObj, symAPI)
    local liveCleanupRefs = (live and live.cleanupRefSet) or nil
    local toRemove = {}
    if liveCleanupRefs then
        -- B2: Prefer exact live object references first; reject non-owned lookalikes!
        for i = 1, #area.draftRecords do
            local rec = area.draftRecords[i]
            if liveCleanupRefs[rec.sym] and (remainingTargets[rec.key] or 0) > 0 then
                remainingTargets[rec.key] = remainingTargets[rec.key] - 1
                toRemove[#toRemove + 1] = rec
            end
        end
        for i = 1, #area.draftRecords do
            local rec = area.draftRecords[i]
            if (not liveCleanupRefs[rec.sym]) and (remainingTargets[rec.key] or 0) > 0 then
                return false, 1, "ambiguous cleanup target: newly drawn symbol shares pending cleanup fingerprint"
            end
        end
    else
        for i = 1, #area.draftRecords do
            local rec = area.draftRecords[i]
            if (remainingTargets[rec.key] or 0) > 0 then
                remainingTargets[rec.key] = remainingTargets[rec.key] - 1
                toRemove[#toRemove + 1] = rec
            end
        end
    end

    local unmatchedCount = 0
    for _, cnt in pairs(remainingTargets) do
        if cnt > 0 then
            unmatchedCount = unmatchedCount + cnt
        end
    end
    if unmatchedCount > 0 and (opts.strictAllPresent or not liveCleanupRefs)
        and (#area.draftRecords > 0 or liveCleanupRefs ~= nil) then
        return false, unmatchedCount, tr("UI_CML_Edit_ErrAmbiguous")
    end

    if lockObj.cleanupInProgress and not liveCleanupRefs and #toRemove > 0 then
        return false, 1, tr("UI_CML_Edit_ErrAmbiguous")
    end
    if #toRemove > 0 then
        lockObj.cleanupInProgress = true
        local persisted, persistErr = PackManager.updateEditingLock(lockObj.sessionId, lockObj)
        if not persisted then
            return false, 1, "cannot mark cleanup in progress: " .. tostring(persistErr)
        end
    end

    -- Retain the original references until an independent scan proves absence.
    local verifyRefs = liveCleanupRefs or {}
    local originalKeys = {}
    for k = #toRemove, 1, -1 do
        local rec = toRemove[k]
        verifyRefs[rec.sym] = true
        originalKeys[rec.sym] = rec.key
        local okCheck, cur = pcall(function() return symAPI:getSymbolByIndex(rec.index) end)
        local okUser, user = safeCall(cur, "isUserDefined")
        if okCheck and cur == rec.sym and okUser and user == true and Exporter.nativePermission(cur, false) then
            pcall(function() symAPI:removeSymbolByIndex(rec.index) end)
        end
    end
    local _, unreadable, stillPresent = collectResidualTargetKeys(symAPI, verifyRefs)
    if unreadable > 0 then
        return false, unreadable, "cannot verify draft removal; retry cleanup"
    end
    local leftover = {}
    for sym, _ in pairs(stillPresent) do
        if not originalKeys[sym] then
            return false, 1, "cleanup verification failed: bound draft changed"
        end
        leftover[#leftover + 1] = originalKeys[sym]
    end
    if live then
        live.cleanupRefSet = stillPresent
        for sym, _ in pairs(verifyRefs) do
            if not stillPresent[sym] then live.draftRefs[sym] = nil end
        end
    end
    if #leftover > 0 then
        table.sort(leftover)
        lockObj.cleanupTargets = leftover
        lockObj.cleanupInProgress = false
        local okPersist, persistErr = PackManager.updateEditingLock(lockObj.sessionId, lockObj)
        if not okPersist then
            return false, #leftover, "failed to persist remaining cleanup targets: " .. tostring(persistErr)
        end
        return false, #leftover, "draft cleanup failed to remove " .. tostring(#leftover) .. " symbol(s)"
    end
    return true, 0, nil
end

function PackEditor.isEditing()
    return PackManager.getCurrentEditingLockSummary() ~= nil
end

function PackEditor.getActiveLock()
    return PackManager.getEditingLock(false)
end

function PackEditor.getActiveLockSummary()
    return PackManager.getCurrentEditingLockSummary()
end

function PackEditor.getActiveDraftRefs(symAPI)
    local lockObj = PackManager.getEditingLock(false)
    local live = getLiveSessionState(lockObj, symAPI)
    if not live or type(live.draftRefs) ~= "table" then
        return nil
    end
    local out = {}
    for sym, owned in pairs(live.draftRefs) do
        if owned then out[sym] = true end
    end
    return out
end

function PackEditor.setCanvasManaged(symAPI, active)
    local lockObj = PackManager.getEditingLock(false)
    local live = getLiveSessionState(lockObj, symAPI)
    if not live then return false end
    live.canvasManaged = active == true
    return true
end

function PackEditor.registerDraftRef(symAPI, sym)
    if not sym then return false end
    local lockObj = PackManager.getEditingLock(false)
    if not lockObj or lockObj.phase ~= "EDITING" then return false end
    local live = getLiveSessionState(lockObj, symAPI)
    if not live or (live.personalRefs and live.personalRefs[sym]) then return false end
    live.draftRefs[sym] = true
    if not (live.baselineRefToIdx and live.baselineRefToIdx[sym]) then
        live.addedRefs = live.addedRefs or {}
        live.addedRefs[sym] = true
    end
    return true
end

function PackEditor.unregisterDraftRef(symAPI, sym)
    if not sym then return false end
    local lockObj = PackManager.getEditingLock(false)
    if not lockObj or lockObj.phase ~= "EDITING" then return false end
    local live = getLiveSessionState(lockObj, symAPI)
    if not live or not live.draftRefs then return false end
    live.draftRefs[sym] = nil
    if live.addedRefs then live.addedRefs[sym] = nil end
    if live.baselineRefToIdx then live.baselineRefToIdx[sym] = nil end
    return true
end

-- =========================================================================
-- 2. Core Unlock / Diff / Save / Discard / Export Pipeline
-- =========================================================================

function PackEditor.unlockRegion(mapUI, packId, regionId, opts)
    opts = opts or {}
    if Exporter.clientMode() == nil then return false, tr("UI_CML_Edit_ErrWrongSaveContext") end
    local targetMap = mapUI or ISWorldMap_instance
    local lockStatus = PackManager.getEditingLockStatus(true)
    if lockStatus == "corrupted" or lockStatus == "io_error" then
        return false, tr("UI_CML_Edit_ErrLockCorrupted", tostring(lockStatus))
    end
    if PackManager.getEditingLockSummary() ~= nil then
        if not PackManager.getCurrentEditingLockSummary() then return false, tr("UI_CML_Edit_ErrWrongSaveContext") end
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

    local expectedPolicy = entry.pack.guide and "guide_read_only"
        or (entry.source == "api" and "standard_derived" or "standard_draft")
    if opts.draftPolicy ~= nil and opts.draftPolicy ~= expectedPolicy then
        return false, "draft policy changed while opening pack"
    end
    if opts.expectedSource ~= nil and tostring(opts.expectedSource) ~= tostring(entry.source or "") then
        return false, "pack source changed while opening draft"
    end
    if opts.expectedSourceId ~= nil and tostring(opts.expectedSourceId) ~= tostring(entry.sourceId or "") then
        return false, "pack source identity changed while opening draft"
    end
    local originalPackId = packId
    -- Keep the exact source bytes of a guide/API entry separately from the
    -- normalized derived pack.  Schema validation intentionally drops unknown
    -- extension fields, while the lock still needs the original identity for
    -- recovery/audit and a later explicit re-import.
    local originalSource = entry.source
    local originalSourceId = entry.sourceId or ""
    local originalRawSnapshot = entry.rawText
    if entry.pack.guide then
        if opts.draftPolicy ~= "guide_read_only" then return false, tr("UI_CML_Guide_ReadOnly") end
        local derivedId = tostring(packId) .. "_local"
        if findPackEntryById(derivedId) then
            return false, tr("UI_CML_Edit_ErrApiLocalExists", derivedId)
        end
        local derived, deriveErr = deriveGuidePack(entry, derivedId)
        if not derived then return false, deriveErr end
        packId, entry = derivedId, derived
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
                local snap, skipReason, isReadErr = Exporter.extractSymbolSnapshot(symAPI, sym, i, { includeShared = false, keepRawColor = true })
                if isReadErr or skipReason == "private_locked" or (inBounds and UNRELIABLE_DRAFT_SKIP_REASONS[skipReason]) then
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
    local baselineIds = {}
    local preservedMissing = {}
    for i = 1, #(reg.symbols or {}) do
        local snap = Exporter.packSymbolToSnapshot(reg.symbols[i], i)
        if snap then
            -- Do not round an existing byte/255 color below its byte boundary.
            local src = reg.symbols[i]
            if snap.hasColor then
                snap.r, snap.g, snap.b, snap.a = src.r or 0, src.g or 0, src.b or 0, src.a or 1
            end
            if snap.kind == "texture" and not Engine.isTextureSymbolDefined(snap.symbolId) then
                snap.origId = src.id
                preservedMissing[#preservedMissing + 1] = snap
            else
                if snap.kind == "text" and snap.hasColor == false then
                    snap.r, snap.g, snap.b, snap.a = 0.0, 0.0, 0.0, 1.0
                    snap.hasColor = true
                end
                spawnableBaseline[#spawnableBaseline + 1] = snap
                baselineIds[#spawnableBaseline] = src.id
            end
        end
    end

    local sid = nextSessionId()
    local saveCtx = PackEditor.getCurrentSaveContext()
    if not saveCtx then return false,tr("UI_CML_Edit_ErrWrongSaveContext") end
    local lockObj = {
        sessionId = sid,
        phase = "PREPARING",
        saveContext = saveCtx,
        packId = packId,
        originalPackId = originalPackId,
        targetPackId = targetPackId,
        regionId = regionId,
        source = entry.source,
        sourceId = entry.sourceId or "",
        originalSource = originalSource,
        originalSourceId = originalSourceId,
        originalRawSnapshot = originalRawSnapshot,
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

    if overlapsPersonal(lockObj) then
        return false, tr("UI_CML_Edit_ErrOverlap")
    end
    local okLock, lockErr = PackManager.acquireEditingLock(lockObj)
    if not okLock then
        return false, "failed to persist editing lock: " .. tostring(lockErr)
    end

    local syncOk = Engine.sync(targetMap)
    if syncOk ~= true then
        local okClr, clrErr = PackManager.clearEditingLock(sid)
        Engine.sync(targetMap)
        if not okClr then
            return false, tr("UI_CML_Edit_ErrSyncFailed") .. " (and failed to clear lock: " .. tostring(clrErr) .. ")"
        end
        return false, tr("UI_CML_Edit_ErrSyncFailed")
    end

    local spawnedRefs = {}
    local draftRefSet = {}
    local baselineRefToIdx = {}
    local spawnErr = nil
    for i = 1, #spawnableBaseline do
        local sym, err = spawnDraftSymbol(symAPI, spawnableBaseline[i])
        if sym ~= nil then
            spawnedRefs[#spawnedRefs + 1] = sym
            draftRefSet[sym] = true
            baselineRefToIdx[sym] = i
        end
        if err then
            spawnErr = err
            break
        end
    end

    if spawnErr then
        local rbFailures, residualRefs = removeSymbolRefs(symAPI, spawnedRefs)
        if rbFailures == 0 then
            local okClr, clrErr = PackManager.clearEditingLock(sid)
            Engine.sync(targetMap)
            if not okClr then
                return false, "spawn failed and rolled back, but clearing editing lock failed: " .. tostring(clrErr)
            end
            return false, "failed to spawn editable draft symbols (rolled back): " .. tostring(spawnErr)
        end
        -- B3 & I1: Read ACTUAL residual symbol states from symAPI (not planned styles!) and check updateEditingLock!
        local residualKeys, untrackableResiduals, stillPresentRefs = collectResidualTargetKeys(symAPI, residualRefs)
        activeSessionId = sid
        sessionOwnedRefs[sid] = {
            api = symAPI,
            personalRefs = personalRefs,
            draftRefs = draftRefSet,
            cleanupRefSet = stillPresentRefs,
        }
        local lockPersistNote = ""
        if untrackableResiduals == 0 and #residualKeys > 0 then
            lockObj.phase = "ROLLBACK_CLEANUP_PENDING"
            lockObj.cleanupTargets = residualKeys
            local okRbLock, rbLockErr = PackManager.updateEditingLock(sid, lockObj)
            if not okRbLock then
                lockObj.phase = "PREPARING"
                lockObj.cleanupTargets = {}
                lockPersistNote = "; failed to persist ROLLBACK_CLEANUP_PENDING: " .. tostring(rbLockErr)
            end
        else
            lockPersistNote = "; " .. tostring(untrackableResiduals) .. " residual symbol(s) could not be fingerprinted"
        end
        PackEditor.syncBanner(targetMap)
        return false, "spawn failed AND rollback left " .. tostring(rbFailures) .. " draft(s)" .. lockPersistNote .. " (" .. tostring(spawnErr) .. ")"
    end

    lockObj.phase = "EDITING"
    local okEditPhase, phaseErr = PackManager.updateEditingLock(sid, lockObj)
    if not okEditPhase then
        local rbFailures, residualRefs = removeSymbolRefs(symAPI, spawnedRefs)
        if rbFailures == 0 then
            local okClr, clrErr = PackManager.clearEditingLock(sid)
            Engine.sync(targetMap)
            if not okClr then
                return false, "failed to commit EDITING phase (" .. tostring(phaseErr) .. ") and failed to clear lock: " .. tostring(clrErr)
            end
            return false, "failed to commit EDITING phase: " .. tostring(phaseErr)
        end
        -- B3 & I1: Read ACTUAL residual symbol states and strictly check rollback lock persistence!
        local residualKeys, untrackableResiduals, stillPresentRefs = collectResidualTargetKeys(symAPI, residualRefs)
        activeSessionId = sid
        sessionOwnedRefs[sid] = {
            api = symAPI,
            personalRefs = personalRefs,
            draftRefs = draftRefSet,
            cleanupRefSet = stillPresentRefs,
        }
        local lockPersistNote = ""
        if untrackableResiduals == 0 and #residualKeys > 0 then
            lockObj.phase = "ROLLBACK_CLEANUP_PENDING"
            lockObj.cleanupTargets = residualKeys
            local okRbLock, rbLockErr = PackManager.updateEditingLock(sid, lockObj)
            if not okRbLock then
                lockObj.phase = "PREPARING"
                lockObj.cleanupTargets = {}
                lockPersistNote = "; failed to persist ROLLBACK_CLEANUP_PENDING: " .. tostring(rbLockErr)
            end
        else
            lockPersistNote = "; " .. tostring(untrackableResiduals) .. " residual symbol(s) could not be fingerprinted"
        end
        PackEditor.syncBanner(targetMap)
        return false, "failed to commit EDITING phase (" .. tostring(phaseErr) .. ") AND rollback left " .. tostring(rbFailures) .. " draft(s)" .. lockPersistNote
    end

    activeSessionId = sid
    sessionOwnedRefs[sid] = {
        api = symAPI,
        personalRefs = personalRefs,
        draftRefs = draftRefSet,
        baselineRefToIdx = baselineRefToIdx,
        baselineIds = baselineIds,
        addedRefs = {},
        canvasManaged = false,
        cleanupRefSet = nil,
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
        packId = originalPackId,
        targetPackId = targetPackId,
        derived = targetPackId ~= originalPackId,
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
    local preview = not opts.strictDisk and opts.preview or nil
    if opts.strictDisk then
        local err
        lockObj, err = requireOwnedEditingLock(opts.expectedSessionId)
        if not lockObj then
            local isWrongCtx = tostring(err):find("save", 1, true) ~= nil or err == tr("UI_CML_Edit_ErrWrongSaveContext")
            return { ok = false, complete = false, contextMismatch = isWrongCtx, err = err }
        end
    else
        lockObj = (preview and preview.lock) or PackManager.getEditingLock(false)
        if preview then preview.lock = lockObj end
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

    if preview then
        preview.keys = preview.keys or {}
        local symbols = lockObj.baselineSymbols
        local start = #preview.keys + 1
        for j = start, math.min(#symbols, start + PackEditor.PREVIEW_BATCH_SIZE - 1) do
            preview.keys[j] = PackEditor.buildSnapshotKey(symbols[j])
        end
        if #preview.keys < #symbols and not preview.cursor then return { pending = true } end
    end
    local area = inspectEditArea(symAPI, lockObj, preview)
    if area.pending then return area end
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
    local modifiedItems = {}

    local baseKeys = {}
    local baseByKey = {}
    for j = 1, #baseline do
        local k = (preview and preview.keys[j]) or PackEditor.buildSnapshotKey(baseline[j])
        baseKeys[j] = k
        baseByKey[k] = baseByKey[k] or {}
        baseByKey[k][#baseByKey[k] + 1] = j
    end

    local function assignOrigId(draftSnap, bIdx)
        local origId = (area.liveBaselineIds and area.liveBaselineIds[bIdx]) or (baseline[bIdx] and baseline[bIdx].id)
        if type(origId) == "string" and origId ~= "" then
            draftSnap.origId = origId
        end
    end

    -- Step 0: Direct live-object identity for baseline symbols spawned by unlockRegion.
    -- Keeps explicit edits tied to their exact original baseline ID and prevents
    -- deleted baseline symbols from being silently matched to newly created items.
    if area.liveBaselineRefToIdx then
        for i = 1, #draftItems do
            local rec = area.draftRecords[i]
            local bIdx = rec and rec.sym and area.liveBaselineRefToIdx[rec.sym]
            if bIdx and baseline[bIdx] and not baseMatched[bIdx] then
                baseMatched[bIdx] = true
                draftMatched[i] = true
                assignOrigId(draftItems[i], bIdx)
                if rec.key == baseKeys[bIdx] then
                    unchanged = unchanged + 1
                else
                    modified = modified + 1
                    modifiedItems[#modifiedItems + 1] = {
                        before = baseline[bIdx],
                        after = draftItems[i],
                    }
                end
            end
        end
    end

    local function canMatchLiveRecord(i)
        if not area.liveSession or not area.liveOwnedDraftRefs then return true end
        local rec = area.draftRecords[i]
        if not rec or rec.sym == nil then return true end
        if area.liveAddedRefs and area.liveAddedRefs[rec.sym] then return false end
        return area.liveOwnedDraftRefs[rec.sym] == true
    end

    for i = 1, #draftItems do
        if not draftMatched[i] then
            local k = area.draftRecords[i].key
            local bucket = baseByKey[k]
            if canMatchLiveRecord(i) and bucket then
                while #bucket > 0 and baseMatched[bucket[#bucket]] do table.remove(bucket) end
                if #bucket > 0 then
                    local bIdx = table.remove(bucket)
                    baseMatched[bIdx] = true
                    draftMatched[i] = true
                    assignOrigId(draftItems[i], bIdx)
                    unchanged = unchanged + 1
                end
            end
        end
    end

    -- Only unmatched symbols need proximity matching. A move can cross a
    -- cell boundary, so examine all nine neighboring cells and break ties by index.
    local radius = PackEditor.MODIFY_MATCH_RADIUS
    local maxR2 = radius * radius
    local grid = {}
    for j, item in ipairs(baseline) do
        if not baseMatched[j] then
            local cx, cy = math.floor(item.x / radius), math.floor(item.y / radius)
            grid[cx] = grid[cx] or {}
            local bucket = grid[cx][cy] or {}
            grid[cx][cy] = bucket
            bucket[#bucket + 1] = j
        end
    end
    for i = 1, #draftItems do
        if not draftMatched[i] and canMatchLiveRecord(i) then
            local d = draftItems[i]
            local bestJ = nil
            local bestD2 = maxR2 + 1e-9
            local cx, cy = math.floor(d.x / radius), math.floor(d.y / radius)
            for x = cx - 1, cx + 1 do
                for y = cy - 1, cy + 1 do
                    local bucket = grid[x] and grid[x][y]
                    if bucket then
                        for _, j in ipairs(bucket) do
                            if not baseMatched[j] and isSameDiffKind(baseline[j], d) then
                                local dx, dy = baseline[j].x - d.x, baseline[j].y - d.y
                                local d2 = dx * dx + dy * dy
                                if d2 <= maxR2 and (d2 < bestD2 or (d2 == bestD2 and j < bestJ)) then
                                    bestD2, bestJ = d2, j
                                end
                            end
                        end
                    end
                end
            end
            if bestJ then
                baseMatched[bestJ] = true
                draftMatched[i] = true
                assignOrigId(d, bestJ)
                modified = modified + 1
                modifiedItems[#modifiedItems + 1] = {
                    before = baseline[bestJ],
                    after = d,
                }
            end
        end
    end

    local added, addedItems = 0, {}
    for i = 1, #draftItems do
        if not draftMatched[i] then
            added = added + 1
            addedItems[added] = draftItems[i]
        end
    end

    local deleted = 0
    local deletedLabels = {}
    local deletedItems = {}
    for j = 1, #baseline do
        if not baseMatched[j] then
            deleted = deleted + 1
            deletedLabels[#deletedLabels + 1] = (baseline[j].kind == "text") and baseline[j].text or baseline[j].symbolId
            deletedItems[#deletedItems + 1] = baseline[j]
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

    local otherRegionsCount = PackManager.countOtherRegionSymbols(lockObj.packId, lockObj.regionId)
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
        modifiedItems = modifiedItems,
        addedItems = addedItems,
        deleted = deleted,
        deletedLabels = deletedLabels,
        deletedItems = deletedItems,
        unchanged = unchanged,
        preservedMissing = #preserved,
        totalRegionSymbols = #finalItems,
        currentRegionSymbols = #finalItems,
        otherRegionSymbols = otherRegionsCount,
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

local function buildUpdatedJsonFromLock(lockObj, diff, snapshot)
    local baseEntry = findPackEntryById(lockObj.packId)
    local basePack = snapshot or (baseEntry and baseEntry.pack or nil)
    local scope = lockObj.regionScope or { type = "vanilla", modIds = {} }
    local center = (scope.center and isFinite(scope.center.x) and isFinite(scope.center.y))
        and scope.center
        or Exporter.computeSelectionCenter(nil, diff.items)

    local iconAnalysis = Exporter.analyzeCustomIcons(diff.items)
    local packName = (basePack and basePack.name) or lockObj.packName or { en = lockObj.packId, cn = lockObj.packId }
    local regionName = lockObj.regionName or { en = lockObj.regionId, cn = lockObj.regionId }

    local nextVersion = Exporter.bumpPatchVersion((basePack and basePack.version) or lockObj.version)
    local meta = {
        packId = lockObj.targetPackId or lockObj.packId,
        packNameEn = type(packName) == "table" and (packName.en or packName.cn) or tostring(packName),
        packNameCn = type(packName) == "table" and (packName.cn or packName.en) or tostring(packName),
        regionId = lockObj.regionId,
        regionNameEn = type(regionName) == "table" and (regionName.en or regionName.cn) or tostring(regionName),
        regionNameCn = type(regionName) == "table" and (regionName.cn or regionName.en) or tostring(regionName),
        author = (basePack and basePack.author) or lockObj.author or "",
        version = nextVersion,
        scopeType = scope.type or "vanilla",
        modIds = scope.modIds or {},
        workshopId = scope.workshopId or "",
        center = center,
        requiredIconMods = iconAnalysis.requiredIconMods,
        basePack = basePack,
        targetRegionId = lockObj.regionId,
    }

    local jsonStr, err = Exporter.exportToJson(diff.items, meta)
    return jsonStr, err, baseEntry, nextVersion
end

-- Never infer disk state from mergedById: reload may preserve a stale entry.
local function classifyPendingSaveDiskState(lockObj)
    local meta = lockObj.pendingSaveMeta
    if not meta or meta.expectedFilename == "" then return "stale" end
    local filename = meta.expectedFilename
    if lockObj.source == "api" then
        local exists, err = Storage.packExists(filename)
        if err or exists == nil then return "stale" end
        if not exists then return "uncommitted" end
    end
    local raw, readErr = Storage.readPack(filename)
    if readErr or not raw then return "stale" end
    local current = Storage.normalizeNewlines(raw)
    local expected = Storage.normalizeNewlines(meta.expectedJson)
    if current == expected and PackManager.verifySavedFile(meta.targetPackId, filename, expected) then
        return "committed"
    end
    if lockObj.source == "file" and current == lockObj.rawSnapshot
        and PackManager.verifySavedFile(lockObj.packId, filename, current) then
        return "uncommitted"
    end
    return "stale"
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
    if diff.crossSessionDeletions and opts.confirmCrossSessionDeletions ~= true
        and opts.confirmCrossSaveSig ~= diff.sig then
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

-- Only a new, verified file can release a conflicted draft. Rebuild unchanged
-- regions from the original file image, never from an external replacement.
function PackEditor.saveCopy(mapUI, opts)
    opts = opts or {}
    local lock, err = requireOwnedEditingLock(opts.expectedSessionId)
    if not lock then return false, err end
    if lock.phase ~= "EDITING" or not opts.expectedSig then return false, tr("UI_CML_Edit_ErrSessionChanged") end
    local diff = PackEditor.computeEditDiff(mapUI, {strictDisk=true,expectedSessionId=lock.sessionId})
    local blocked = checkDiffSaveBlockers(diff, opts)
    if blocked then return false, blocked end
    if diff.sig ~= opts.expectedSig then return false, tr("UI_CML_Edit_ErrSessionChanged") end
    local base
    if lock.source == "file" then
        base = require("CML_Guide").readPack(lock.rawSnapshot)
    else
        local entry = findPackEntryById(lock.packId)
        if entry and entry.source == lock.source and entry.sourceId == lock.sourceId then base = entry.pack end
    end
    if not base or base.guide or base.packId ~= lock.packId or not base.regionsById[lock.regionId] then
        return false, tr("UI_CML_Edit_ErrBasePackStale")
    end
    local id = lock.packId:sub(1,Schema.LIMITS.MAX_ID_LENGTH-6).."_draft"
    if findPackEntryById(id) then return false,tr("UI_CML_Edit_ErrApiLocalExists",id) end
    local filename, nameErr = PackManager.chooseImportFilename(id)
    if not filename then return false,nameErr end
    local fork = {}
    for k,v in pairs(lock) do fork[k]=v end
    fork.targetPackId = id
    local raw, buildErr = buildUpdatedJsonFromLock(fork,diff,base)
    if not raw then return false,buildErr end
    local ok, why = PackManager.importFromJson(raw,{allowOverwrite=false,expectedNewFilename=filename})
    if not ok then return false,why end
    local current = PackEditor.computeEditDiff(mapUI,{strictDisk=true,expectedSessionId=lock.sessionId})
    if not current.ok or current.sig ~= diff.sig then return false,tr("UI_CML_Edit_ErrSessionChanged") end
    local done, cleanupErr = PackEditor.discardAndRelock(mapUI,{expectedSessionId=lock.sessionId})
    return done,cleanupErr,{filename=filename,targetPackId=id,originalPackId=lock.packId,derived=true}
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
        -- Retain the WAL through cleanup retries. Older locks did not record this proof.
        if not lockObj.pendingSaveMeta then return false, tr("UI_CML_Edit_ErrAmbiguous") end
        if classifyPendingSaveDiskState(lockObj) ~= "committed" then
            return false, tr("UI_CML_Edit_ErrBasePackStale")
        end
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
        local originalPackId = lockObj.originalPackId or lockObj.packId
        return true, nil, {
            originalPackId = originalPackId,
            targetPackId = lockObj.targetPackId,
            derived = lockObj.targetPackId ~= originalPackId,
            resumedCleanup = true,
        }
    end

    -- I2: Recover cleanly from interrupted SAVING phase (e.g. pack wrote OK, SAVE_CLEANUP_PENDING write failed!)
    if lockObj.phase == "SAVING" then
        local diskState = classifyPendingSaveDiskState(lockObj)
        local meta = lockObj.pendingSaveMeta
        local savedFilename = meta.expectedFilename
        if diskState == "stale" then
            return false, tr("UI_CML_Edit_ErrBasePackStale")
        end
        if diskState == "uncommitted" then
            local resumeOpts = {
                editingSessionId = lockObj.sessionId,
            }
            if lockObj.source == "file" then
                resumeOpts.allowOverwrite = true
                resumeOpts.expectedFilename = meta.expectedFilename
                resumeOpts.expectedOriginalRaw = lockObj.rawSnapshot
            else
                resumeOpts.allowOverwrite = false
                resumeOpts.expectedNewFilename = meta.expectedFilename
            end
            local okImport, importErr, _, fn = PackManager.importFromJson(meta.expectedJson, resumeOpts)
            if not okImport then
                return false, importErr
            end
            savedFilename = fn or savedFilename
        end

        lockObj.phase = "SAVE_CLEANUP_PENDING"
        local okPhase, phaseErr = PackManager.updateEditingLock(lockObj.sessionId, lockObj)
        if not okPhase then
            return false, "pack saved (" .. tostring(savedFilename) .. ") but failed to persist SAVE_CLEANUP_PENDING: " .. tostring(phaseErr)
        end
        local cleanOk, cleanErrCount, cleanErr = cleanupTargetDraftSymbols(symAPI, lockObj, lockObj.cleanupTargets)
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
        local originalPackId = lockObj.originalPackId or lockObj.packId
        return true, nil, {
            filename = savedFilename,
            originalPackId = originalPackId,
            targetPackId = lockObj.targetPackId,
            derived = lockObj.targetPackId ~= originalPackId,
            resumedSave = true,
        }
    end

    if lockObj.phase ~= "EDITING" then
        return false, tr("UI_CML_Edit_ErrUncommittedCrash")
    end

    local diff = PackEditor.computeEditDiff(targetMap, { strictDisk = true, expectedSessionId = lockObj.sessionId })
    local blockErr = checkDiffSaveBlockers(diff, opts)
    if blockErr then
        return false, blockErr, diff
    end
    if opts.expectedSig and opts.expectedSig ~= diff.sig then return false,tr("UI_CML_Edit_ErrSessionChanged"),diff end

    local jsonStr, buildErr, baseEntry, nextVersion = buildUpdatedJsonFromLock(lockObj, diff)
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
        if baseEntry.sourceId ~= lockObj.sourceId or baseEntry.rawText ~= lockObj.rawSnapshot then
            return false, tr("UI_CML_Edit_ErrBasePackStale")
        end
        importOpts.allowOverwrite = true
        local onDisk, diskErr = Storage.readPack(baseEntry.sourceId)
        if diskErr or not onDisk or Storage.normalizeNewlines(onDisk) ~= lockObj.rawSnapshot then
            return false,tr("UI_CML_Edit_ErrBasePackStale"),diff
        end
        importOpts.expectedFilename = baseEntry.sourceId
        importOpts.expectedOriginalRaw = lockObj.rawSnapshot
    else
        importOpts.allowOverwrite = false
        local filename, nameErr = PackManager.chooseImportFilename(lockObj.targetPackId)
        if not filename then return false, nameErr end
        importOpts.expectedNewFilename = filename
    end

    -- I2 & B2: Write-Ahead Log - persist SAVING + expectedJson/version + bound cleanupTargets BEFORE writing pack!
    local targetKeys = buildCleanupTargetKeyList(diff.draftRecords)
    local live = getLiveSessionState(lockObj, symAPI)
    freezeCleanupRefSet(live, diff.draftRecords)
    lockObj.phase = "SAVING"
    lockObj.cleanupTargets = targetKeys
    lockObj.pendingSaveMeta = {
        targetPackId = lockObj.targetPackId,
        expectedVersion = nextVersion or lockObj.version,
        expectedJson = jsonStr,
        expectedFilename = importOpts.expectedFilename or importOpts.expectedNewFilename,
    }
    local okSaving, savingErr = PackManager.updateEditingLock(lockObj.sessionId, lockObj)
    if not okSaving then
        return false, "failed to persist SAVING phase before pack write: " .. tostring(savingErr)
    end

    local okImport, importErr, _, savedFilename = PackManager.importFromJson(jsonStr, importOpts)
    if not okImport then
        -- A reviewed UI write may return to editing only if the WAL and the
        -- untouched original are both still provable. Uncertain writes retain
        -- their recovery intent and must never be forked or retried blindly.
        if opts.expectedSig and classifyPendingSaveDiskState(lockObj)=="uncommitted" then
            local current=requireOwnedEditingLock(lockObj.sessionId)
            if current and current.phase=="SAVING" and current.pendingSaveMeta
                and current.pendingSaveMeta.expectedJson==jsonStr
                and current.pendingSaveMeta.expectedFilename==lockObj.pendingSaveMeta.expectedFilename then
                current.phase,current.cleanupTargets,current.pendingSaveMeta="EDITING",nil,nil
                if PackManager.updateEditingLock(lockObj.sessionId,current) and live then live.cleanupRefSet=nil end
            end
        end
        return false, importErr
    end

    -- Keep the expected file image until the cleanup has been verified.
    lockObj.phase = "SAVE_CLEANUP_PENDING"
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
        originalPackId = lockObj.originalPackId or lockObj.packId,
        targetPackId = lockObj.targetPackId,
        derived = lockObj.targetPackId ~= (lockObj.originalPackId or lockObj.packId),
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
    local cleanupOpts = {}

    if lockObj.phase == "SAVING" then
        -- I2: If pack already landed on disk, forbid discard (must finish save cleanup); otherwise allow clean abort!
        local diskState = classifyPendingSaveDiskState(lockObj)
        if diskState ~= "uncommitted" then
            return false, tr("UI_CML_Edit_ErrSavePending")
        end
        targetKeys = lockObj.cleanupTargets
        lockObj.phase = "DISCARD_CLEANUP_PENDING"
        lockObj.pendingSaveMeta = nil
        local okPhase, phaseErr = PackManager.updateEditingLock(lockObj.sessionId, lockObj)
        if not okPhase then
            return false, "failed to persist DISCARD_CLEANUP_PENDING from SAVING: " .. tostring(phaseErr)
        end
    elseif lockObj.phase == "PREPARING" then
        -- B3: NEVER rescan editBounds for a PREPARING lock without trusted cleanupTargets!
        local live = getLiveSessionState(lockObj, symAPI)
        if not live or not live.cleanupRefSet then
            return false, "cannot safely discard PREPARING lock without trusted cleanupTargets"
        end
        local residualKeys, untrackableResiduals, stillPresentRefs = collectResidualTargetKeys(symAPI, live.cleanupRefSet)
        if untrackableResiduals > 0 then
            return false, "cannot safely discard PREPARING lock: " .. tostring(untrackableResiduals) .. " residual symbol(s) could not be fingerprinted"
        end
        live.cleanupRefSet = stillPresentRefs
        if #residualKeys == 0 then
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
        lockObj.phase = "ROLLBACK_CLEANUP_PENDING"
        lockObj.cleanupTargets = residualKeys
        local okRbLock, rbLockErr = PackManager.updateEditingLock(lockObj.sessionId, lockObj)
        if not okRbLock then
            return false, "failed to persist ROLLBACK_CLEANUP_PENDING from PREPARING: " .. tostring(rbLockErr)
        end
        targetKeys = residualKeys
        cleanupOpts.strictAllPresent = true
    elseif lockObj.phase == "DISCARD_CLEANUP_PENDING" or lockObj.phase == "ROLLBACK_CLEANUP_PENDING" then
        targetKeys = lockObj.cleanupTargets
        if lockObj.phase == "ROLLBACK_CLEANUP_PENDING" then
            cleanupOpts.strictAllPresent = true
        end
    elseif lockObj.phase == "EDITING" then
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
        local live = getLiveSessionState(lockObj, symAPI)
        freezeCleanupRefSet(live, area.draftRecords)
        -- B2: Persist DISCARD_CLEANUP_PENDING with exact bound cleanupTargets AND check return value!
        lockObj.phase = "DISCARD_CLEANUP_PENDING"
        lockObj.cleanupTargets = targetKeys
        local okPhase, phaseErr = PackManager.updateEditingLock(lockObj.sessionId, lockObj)
        if not okPhase then
            return false, "failed to persist DISCARD_CLEANUP_PENDING: " .. tostring(phaseErr)
        end
    else
        return false, "unexpected editing lock phase: " .. tostring(lockObj.phase)
    end

    local cleanOk, _, cleanErr = cleanupTargetDraftSymbols(symAPI, lockObj, targetKeys, cleanupOpts)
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

-- Keep the map notes, releasing session references only after the lock
-- has been cleared successfully. The banner confirms the phase first.
local function keepNotes(lock, mapUI)
    local ok, clearErr = PackManager.clearEditingLock(lock.sessionId)
    if not ok then return false, clearErr end
    sessionOwnedRefs[lock.sessionId] = nil
    if activeSessionId == lock.sessionId then activeSessionId = nil end
    PackEditor.closeBanner(mapUI)
    Engine.sync(mapUI)
    return true
end

local banner = require("CML_EditBanner").bind(PackEditor, {
    tr = tr,
    nowMs = nowMs,
    isFinite = isFinite,
    safeCall = safeCall,
    requireOwnedEditingLock = requireOwnedEditingLock,
    checkDiffSaveBlockers = checkDiffSaveBlockers,
    keepNotes = keepNotes,
})
PackEditor.hudArea = banner.hudArea
PackEditor.handleEscape = banner.handleEscape
PackEditor.closeBanner = banner.closeBanner
PackEditor.syncBanner = banner.syncBanner
PackEditor.renderOverlay = banner.renderOverlay

function PackEditor.closeForWorldMap(mapUI)
    PackEditor.closeBanner(mapUI)
end

CML.PackEditor = PackEditor
CML.unlockPackRegion = PackEditor.unlockRegion
CML.saveEditingRegion = PackEditor.saveAndRelock
CML.discardEditingRegion = PackEditor.discardAndRelock

return PackEditor
