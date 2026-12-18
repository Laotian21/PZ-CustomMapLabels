-- CustomMapLabels P1a.2 -- Runtime Symbol Ownership & Lifecycle Tracker
-- Tracks CML-created WorldMapSymbolsV2 symbols using:
--   session generation + symAPI identity + wrapper reference + reliable structural fingerprint
-- P1a.2 guarantees:
--   * B1: setUserDefined(false) runs ONLY in claim() with immediate verification;
--         finalize() validates protection + immutable baseFingerprint BEFORE locking full fingerprint.
--   * B2: claim/finalize failures taint the active transaction; commit requires finalized && reliable;
--         removeSymbolByIndex() failure retains tracking record for retry & reports real counts.
--   * I4: Illiterate-masked text (all '?'/whitespace) on both translated and untranslated getters
--         is treated as unreliable (conservative preserve).
-- Pure ASCII source code.

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Tracker = {}
Tracker.__index = Tracker

local function quantize(v, mult)
    if type(v) ~= "number" or v-v ~= 0 then
        return nil
    end
    return math.floor(v * mult + 0.5)
end

-- Wrap BOTH method lookup (obj[methodName]) and invocation inside pcall.
local function readProperty(obj, methodName)
    return obj[methodName](obj)
end

local function safeCall(obj, methodName)
    if obj == nil then return false, nil end
    local ok, res = pcall(readProperty, obj, methodName)
    if not ok then
        return false, nil
    end
    return true, res
end

-- In B42, the Illiterate trait replaces non-whitespace characters with '?' on BOTH
-- getTranslatedText() and getUntranslatedText(). Such masked strings cannot distinguish
-- two different labels, so treat them as unreliable for ownership matching.
local function isMaskedIlliterateText(s)
    if type(s) ~= "string" or s == "" then
        return false
    end
    return s:find("^[%?%s]+$") ~= nil and s:find("%?") ~= nil
end

-- Public pre-check so P1b / callers can reject known untrackable text before creating a symbol.
function Tracker.isTrackableText(s)
    if type(s) ~= "string" or s == "" then
        return false
    end
    return not isMaskedIlliterateText(s)
end
-- Fail-closed protection check:
-- If isUserDefined() or isShared() throws, is missing, or returns anything other than false,
-- treat the symbol as protected and NEVER delete it.
function Tracker.protectionStatus(sym)
    if sym == nil then return true, false end
    local okUser, isUser = safeCall(sym, "isUserDefined")
    if not okUser or type(isUser) ~= "boolean" then return true, false end
    if isUser then return true, true end
    local okShared, isShared = safeCall(sym, "isShared")
    if not okShared or type(isShared) ~= "boolean" then return true, false end
    return isShared, true
end

function Tracker.isProtectedSymbol(sym)
    return (Tracker.protectionStatus(sym))
end

-- Immutable creation identity fingerprint: (kind, kindSpec, worldX, worldY).
-- Never overwritten by finalize(). Returns (baseFp, true) or (nil, false).
function Tracker.buildBaseFingerprint(sym)
    if sym == nil then
        return nil, false
    end

    local okText, isText = safeCall(sym, "isText")
    local okTex, isTexture = safeCall(sym, "isTexture")
    if not okText or not okTex or type(isText)~="boolean" or type(isTexture)~="boolean" or isText==isTexture then
        return nil, false
    end

    local kind
    if okTex and isTexture == true then
        kind = "texture"
    elseif okText and isText == true then
        kind = "text"
    else
        return nil, false
    end

    local okX, rawX = safeCall(sym, "getWorldX")
    local okY, rawY = safeCall(sym, "getWorldY")
    local wx = okX and quantize(rawX, 100) or nil
    local wy = okY and quantize(rawY, 100) or nil
    if wx == nil or wy == nil then
        return nil, false
    end

    local kindSpec
    if kind == "texture" then
        local okId, symId = safeCall(sym, "getSymbolID")
        if not okId or type(symId) ~= "string" or symId == "" then
            return nil, false
        end
        kindSpec = "tex|" .. tostring(#symId) .. ":" .. symId
    else
        local okLayer, layerId = safeCall(sym, "getLayerID")
        if not okLayer or type(layerId) ~= "string" then
            return nil, false
        end
        local okUntran, untran = safeCall(sym, "getUntranslatedText")
        if not okUntran or (untran~=nil and type(untran)~="string") then return nil,false end
        if untran and untran ~= "" then
            -- Note: Illiterate trait can also mask getUntranslatedText() to "???" in B42
            if isMaskedIlliterateText(untran) then
                return nil, false
            end
            kindSpec = "text_key|" .. tostring(#layerId) .. ":" .. layerId
                .. "|" .. tostring(#untran) .. ":" .. untran
        else
            local okTran, tran = safeCall(sym, "getTranslatedText")
            if not okTran or type(tran) ~= "string" or isMaskedIlliterateText(tran) then
                return nil, false
            end
            kindSpec = "text_plain|" .. tostring(#layerId) .. ":" .. layerId
                .. "|" .. tostring(#tran) .. ":" .. tran
        end
    end

    return table.concat({
        kind,
        kindSpec,
        tostring(wx),
        tostring(wy),
    }, ":"), true
end

-- Full structural fingerprint including style properties.
-- Returns (fingerprintString, true) or (nil, false) if any getter fails or is unreliable.
local function fingerprintWithBase(sym,baseFp)
    local okScale, rawScale = safeCall(sym, "getScale")
    local okRot, rawRot = safeCall(sym, "getRotation")
    local okAx, rawAx = safeCall(sym, "getAnchorX")
    local okAy, rawAy = safeCall(sym, "getAnchorY")
    local okMinZ, rawMinZ = safeCall(sym, "getMinZoom")
    local okMaxZ, rawMaxZ = safeCall(sym, "getMaxZoom")
    local okR, rawR = safeCall(sym, "getRed")
    local okG, rawG = safeCall(sym, "getGreen")
    local okB, rawB = safeCall(sym, "getBlue")
    local okA, rawA = safeCall(sym, "getAlpha")
    local okMp, rawMp = safeCall(sym, "isMatchPerspective")
    local okAz, rawAz = safeCall(sym, "isApplyZoom")

    if not (okScale and okRot and okAx and okAy and okMinZ and okMaxZ
        and okR and okG and okB and okA and okMp and okAz
        and type(rawMp)=="boolean" and type(rawAz)=="boolean")
    then
        return nil, false
    end

    local scale = quantize(rawScale, 1000)
    local rot = quantize(rawRot, 100)
    local ax = quantize(rawAx, 1000)
    local ay = quantize(rawAy, 1000)
    local minZ = quantize(rawMinZ, 100)
    local maxZ = quantize(rawMaxZ, 100)
    local r = quantize(rawR, 1000)
    local g = quantize(rawG, 1000)
    local b = quantize(rawB, 1000)
    local a = quantize(rawA, 1000)
    if not (scale and rot and ax and ay and minZ and maxZ and r and g and b and a) then
        return nil, false
    end

    local mp = (rawMp == true) and "1" or "0"
    local az = (rawAz == true) and "1" or "0"

    return table.concat({
        baseFp,
        tostring(scale), tostring(rot),
        tostring(ax), tostring(ay),
        tostring(minZ), tostring(maxZ),
        tostring(r), tostring(g), tostring(b), tostring(a),
        mp, az,
    }, ":"), true
end

function Tracker.buildFingerprint(sym)
    local base,ok=Tracker.buildBaseFingerprint(sym)
    if not ok then return nil,false end
    return fingerprintWithBase(sym,base)
end

function Tracker.new()
    return setmetatable({
        generation = 1,
        api = nil,
        owned = {},
        count = 0,
    }, Tracker)
end

function Tracker:getCount()
    return self.count
end

function Tracker:getGeneration()
    return self.generation
end

function Tracker:invalidate()
    self.generation = self.generation + 1
    self.api = nil
    self.owned = {}
    self.count = 0
end

function Tracker:ensureApi(symAPI)
    if symAPI == nil then
        self:invalidate()
        return false
    end
    if self.api ~= nil and self.api ~= symAPI then
        self:invalidate()
    end
    self.api = symAPI
    return true
end

-- Remove an exact newly created symbol (scanned top-down) when claim() fails before tracking.
local function removeJustCreatedSymbol(symAPI, sym)
    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or type(total) ~= "number" then
        return false
    end
    for i = total - 1, 0, -1 do
        local okSym, cur = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if okSym and cur == sym then
            if Tracker.isProtectedSymbol(cur) then
                return false
            end
            local rmOk = pcall(function() symAPI:removeSymbolByIndex(i) end)
            return rmOk == true
        end
    end
    return false
end

-- Phase 1 immediately after creating a symbol:
-- ONLY place allowed to call setUserDefined(false). Verifies the flag actually cleared
-- and captures the immutable baseFingerprint.
-- If baseFingerprint fails (e.g. Illiterate masked text "?"), safely removes the just-created
-- non-protected symbol so failed claims never leak orphan symbols (B1).
-- Returns (rec, nil) or (nil, err).
function Tracker:claim(symAPI, sym, meta)
    if not symAPI or not sym then
        return nil, "invalid symAPI or symbol"
    end
    self:ensureApi(symAPI)

    local okSet, setErr = pcall(function()
        if type(sym.setUserDefined) ~= "function" then
            error("missing setUserDefined")
        end
        sym:setUserDefined(false)
    end)
    if not okSet then
        return nil, "setUserDefined(false) failed: " .. tostring(setErr)
    end

    if Tracker.isProtectedSymbol(sym) then
        return nil, "symbol remained protected after setUserDefined(false)"
    end

    local baseFp, baseOk = Tracker.buildBaseFingerprint(sym)
    if not baseOk or not baseFp then
        local reverted = removeJustCreatedSymbol(symAPI, sym)
        local revFailed = reverted and 0 or 1
        return nil, "failed to build reliable base fingerprint on claim (reverted=" .. tostring(reverted) .. ")", revFailed
    end

    -- Until finalize only the immutable base can authorize a rollback.
    -- Reading style here would snapshot the pre-styling defaults twice.
    local m = meta or {}
    local isNew = (self.owned[sym] == nil)
    local rec = {
        generation = self.generation,
        api = symAPI,
        packId = m.packId or "",
        regionId = m.regionId or "",
        symbolId = m.symbolId or "",
        uid = m.uid or "",
        provider = m.provider,
        kind = m.kind or "",
        finalized = false,
        pendingRollback = false,
        baseFingerprint = baseFp,
        baseReliable = true,
        reliable = false,
    }
    self.owned[sym] = rec
    if isNew then
        self.count = self.count + 1
    end
    return rec, nil
end

-- Controlled creation helpers: pre-validate text trackability and bind creation + claim
-- into one lifecycle so failed claims never leave orphaned symbols on the map (B1).
function Tracker:createTranslatedText(symAPI, text, layerID, x, y, meta)
    if not symAPI then
        return nil, nil, "invalid symAPI"
    end
    if not Tracker.isTrackableText(text) then
        return nil, nil, "text is untrackable (empty or masked '?')"
    end
    local okAdd, sym = pcall(function()
        return symAPI:addTranslatedText(text, layerID, x, y)
    end)
    if not okAdd or not sym then
        return nil, nil, "addTranslatedText failed: " .. tostring(sym)
    end
    local rec, err, revFailed = self:claim(symAPI, sym, meta)
    if not rec then
        return nil, nil, err, revFailed or 0
    end
    return sym, rec, nil, 0
end

function Tracker:createUntranslatedText(symAPI, key, layerID, x, y, meta)
    if not symAPI then
        return nil, nil, "invalid symAPI", 0
    end
    if not Tracker.isTrackableText(key) then
        return nil, nil, "key is untrackable (empty or masked '?')", 0
    end
    local okAdd, sym = pcall(function()
        return symAPI:addUntranslatedText(key, layerID, x, y)
    end)
    if not okAdd or not sym then
        return nil, nil, "addUntranslatedText failed: " .. tostring(sym), 0
    end
    local rec, err, revFailed = self:claim(symAPI, sym, meta)
    if not rec then
        return nil, nil, err, revFailed or 0
    end
    return sym, rec, nil, 0
end

function Tracker:createTexture(symAPI, symbolId, x, y, meta)
    if not symAPI then
        return nil, nil, "invalid symAPI", 0
    end
    if type(symbolId) ~= "string" or symbolId == "" then
        return nil, nil, "invalid texture symbolId", 0
    end
    local okAdd, sym = pcall(function()
        return symAPI:addTexture(symbolId, x, y)
    end)
    if not okAdd or not sym then
        return nil, nil, "addTexture failed: " .. tostring(sym), 0
    end
    local rec, err, revFailed = self:claim(symAPI, sym, meta)
    if not rec then
        return nil, nil, err, revFailed or 0
    end
    return sym, rec, nil, 0
end

-- Phase 2 after symbol styling finishes:
-- NEVER calls setUserDefined(false) and NEVER overwrites baseFingerprint.
-- Verifies protection + immutable baseFingerprint BEFORE locking the full fingerprint.
-- Returns (true, nil) or (false, err).
function Tracker:finalize(symAPI, sym)
    if not symAPI or not sym or symAPI ~= self.api then
        return false, "symAPI mismatch on finalize"
    end
    local rec = self.owned[sym]
    if not rec or rec.api ~= symAPI or rec.generation ~= self.generation then
        return false, "untracked or stale symbol on finalize"
    end
    local protected,known=Tracker.protectionStatus(sym)
    if not known then return false,"unreadable protection flags" end
    if protected then
        -- Wrapper was recycled into a user-defined or shared symbol before finalize!
        self:untrack(sym)
        return false, "symbol became protected before finalize (possible PooledObject reuse)"
    end

    local currentBase, baseOk = Tracker.buildBaseFingerprint(sym)
    if not baseOk then return false,"unreadable base on finalize" end
    if currentBase ~= rec.baseFingerprint then
        -- Wrapper identity changed before finalize: untrack and preserve foreign symbol!
        self:untrack(sym)
        return false, "symbol base identity changed before finalize (possible PooledObject reuse)"
    end

    local fullFp, fullOk = fingerprintWithBase(sym,currentBase)
    if not fullOk or not fullFp then
        rec.fingerprint = nil
        rec.reliable = false
        rec.finalized = false
        return false, "failed to build reliable full fingerprint on finalize"
    end

    rec.fingerprint = fullFp
    rec.reliable = true
    rec.finalized = true
    return true, nil
end

function Tracker:track(symAPI, sym, meta)
    local rec, claimErr = self:claim(symAPI, sym, meta)
    if not rec then
        return nil, claimErr
    end
    local finOk, finErr = self:finalize(symAPI, sym)
    if not finOk then
        return nil, finErr
    end
    return rec, nil
end

function Tracker:untrack(sym)
    if sym ~= nil and self.owned[sym] ~= nil then
        self.owned[sym] = nil
        self.count = math.max(0, self.count - 1)
        return true
    end
    return false
end

local function matchesOwnedRecord(self, symAPI, sym, rec, allowUnfinalizedBase)
    if not rec or rec.api ~= symAPI or rec.generation ~= self.generation then
        return false
    end
    local protected,known=Tracker.protectionStatus(sym)
    if not known then return false,true end
    if protected then return false end
    if rec.finalized then
        if not rec.reliable or not rec.fingerprint then
            return false
        end
        local currentFp, okFp = Tracker.buildFingerprint(sym)
        return okFp and currentFp == rec.fingerprint, not okFp
    end
    if allowUnfinalizedBase or rec.pendingRollback then
        if not rec.baseReliable or not rec.baseFingerprint then
            return false
        end
        local currentBase, okBase = Tracker.buildBaseFingerprint(sym)
        return okBase and currentBase == rec.baseFingerprint, not okBase
    end
    return false
end

-- A cheap hint for classifying a symbol that is already known to be
-- non-player. Never use this for deletion or to authorize an export.
function Tracker:hasRecord(symAPI,sym)
    return self.api==symAPI and self.owned[sym]~=nil
end

-- Return only immutable identifiers for the requested provider. A pooled
-- object with changed content must never be attributed to the prior owner.
function Tracker:verifiedSource(symAPI,sym,provider)
    local rec=self.api==symAPI and self.owned[sym]
    if not rec or not provider or rec.provider~=provider then return nil end
    if not rec.finalized or rec.pendingRollback or not matchesOwnedRecord(self,symAPI,sym,rec,false) then
        return nil,true
    end
    return rec.uid,false
end

function Tracker:isOwned(symAPI, sym)
    if not symAPI or not sym or symAPI ~= self.api then
        return false
    end
    local rec = self.owned[sym]
    return (matchesOwnedRecord(self, symAPI, sym, rec, false))
end

-- Check whether ANY finalized tracked symbol is still alive in symAPI (B1).
-- Never triggers full invalidation just because a single anchor was externally deleted;
-- returns true conservatively on enumeration error so transient failures never wipe ownership.
function Tracker:hasAnyTrackedAlive(symAPI)
    if not symAPI or symAPI ~= self.api or self.count == 0 then
        return true
    end
    local hasFinalized = false
    for _, rec in pairs(self.owned) do
        if rec.finalized and rec.reliable then
            hasFinalized = true
            break
        end
    end
    if not hasFinalized then
        return true
    end
    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or type(total) ~= "number" or total<0 or total%1~=0 then
        return true
    end
    for i = 0, total - 1 do
        local okSym, cur = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if not okSym or not cur then
            return true -- Conservative: do not wipe tracker on transient enumeration error
        end
        if cur ~= nil then
            local rec = self.owned[cur]
            if rec then
                local owned,uncertain=matchesOwnedRecord(self,symAPI,cur,rec,false)
                if owned or uncertain then return true end
            end
        end
    end
    return false
end

-- Safe rollback: verifies generation, API, protection, and full/base fingerprint before deleting.
-- Keeps tracking record if removeSymbolByIndex() throws so callers can retry.
local function rollbackBatch(self, symAPI, batchRecords)
    if not symAPI then
        return 0, 0
    end
    -- I3: Short-circuit empty batch rollbacks to avoid O(N*M) map scans when creations fail early
    local hasBatch = false
    for _ in pairs(batchRecords) do
        hasBatch = true
        break
    end
    if not hasBatch then
        return 0, 0
    end
    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or type(total)~="number" or total<0 or total%1~=0 then
        local failed=0
        for _,rec in pairs(batchRecords) do
            rec.pendingRollback=true
            failed=failed+1
        end
        return 0,failed
    end

    local complete,failed=true,0
    local present = {}
    local indicesToRemove = {}
    for i = 0, total - 1 do
        local okSym, sym = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if not okSym or not sym then
            complete=false
        else
            present[sym] = true
            local rec = batchRecords[sym]
            if rec ~= nil then
                local owned,uncertain=matchesOwnedRecord(self,symAPI,sym,rec,true)
                if uncertain then
                    rec.pendingRollback=true
                    failed=failed+1
                elseif owned then
                    indicesToRemove[#indicesToRemove + 1] = { idx = i, sym = sym }
                else
                    -- Mismatch or protected (recycled PooledObject): untrack & preserve!
                    self:untrack(sym)
                end
            end
        end
    end

    local removed = 0
    for i = #indicesToRemove, 1, -1 do
        local item = indicesToRemove[i]
        local rmOk = pcall(function() symAPI:removeSymbolByIndex(item.idx) end)
        if rmOk then
            self:untrack(item.sym)
            removed = removed + 1
        else
            -- Mark pendingRollback so subsequent cleanup() can safely retry using immutable baseFingerprint (B2)
            local rec = batchRecords[item.sym]
            if rec then
                rec.pendingRollback = true
            end
            failed = failed + 1
        end
    end

    -- Untrack any batch records no longer present in symAPI
    for sym,rec in pairs(batchRecords) do
        if not present[sym] then
            if complete then self:untrack(sym)
            else
                rec.pendingRollback=true
                failed=failed+1
            end
        end
    end
    return removed, failed
end

-- Strict transactional batch helper:
--   * Any failed tx.claim() or tx.finalize() taints the transaction and forces rollback.
--   * createFn(tx) MUST return `true` to commit.
--   * Every claimed record MUST be finalized && reliable before commit.
function Tracker:applyTransaction(symAPI, createFn)
    if not self:ensureApi(symAPI) then
        return false, "invalid symbolsAPI"
    end
    local batchRecords = {}
    local txError = nil
    local claimRevertFailed = 0

    local tx = {
        claim = function(sym, meta)
            local rec, err, revFailed = self:claim(symAPI, sym, meta)
            if rec then
                batchRecords[sym] = rec
            else
                txError = txError or (err or "claim failed")
                claimRevertFailed = claimRevertFailed + (revFailed or 0)
            end
            return rec, err
        end,
        createTranslatedText = function(text, layerID, x, y, meta)
            local sym, rec, err, revFailed = self:createTranslatedText(symAPI, text, layerID, x, y, meta)
            if sym and rec then
                batchRecords[sym] = rec
            else
                txError = txError or (err or "createTranslatedText failed")
                claimRevertFailed = claimRevertFailed + (revFailed or 0)
            end
            return sym, rec, err
        end,
        createUntranslatedText = function(key, layerID, x, y, meta)
            local sym, rec, err, revFailed = self:createUntranslatedText(symAPI, key, layerID, x, y, meta)
            if sym and rec then
                batchRecords[sym] = rec
            else
                txError = txError or (err or "createUntranslatedText failed")
                claimRevertFailed = claimRevertFailed + (revFailed or 0)
            end
            return sym, rec, err
        end,
        createTexture = function(symbolId, x, y, meta)
            local sym, rec, err, revFailed = self:createTexture(symAPI, symbolId, x, y, meta)
            if sym and rec then
                batchRecords[sym] = rec
            else
                txError = txError or (err or "createTexture failed")
                claimRevertFailed = claimRevertFailed + (revFailed or 0)
            end
            return sym, rec, err
        end,
        finalize = function(sym)
            local ok, err = self:finalize(symAPI, sym)
            if not ok then
                txError = txError or (err or "finalize failed")
            end
            return ok, err
        end,
    }

    local ok, res, err = pcall(createFn, tx)
    if not ok then
        local _, rbFailed = rollbackBatch(self, symAPI, batchRecords)
        return false, tostring(res), rbFailed + claimRevertFailed
    end
    if txError then
        local _, rbFailed = rollbackBatch(self, symAPI, batchRecords)
        return false, txError, rbFailed + claimRevertFailed
    end
    if res ~= true then
        local _, rbFailed = rollbackBatch(self, symAPI, batchRecords)
        return false, err or "transaction callback did not return true", rbFailed + claimRevertFailed
    end

    for sym, rec in pairs(batchRecords) do
        if self.owned[sym] ~= rec or not rec.finalized or not rec.reliable then
            local _, rbFailed = rollbackBatch(self, symAPI, batchRecords)
            return false, "unfinalized or unreliable symbol in transaction", rbFailed + claimRevertFailed
        end
    end

    return true, nil, 0
end

-- Safe owned cleanup:
-- Returns (removedCount, prunedCount, reusedCount, failedRemoveCount).
-- If removeSymbolByIndex() throws, retains tracking record so cleanup can be retried.
function Tracker:cleanup(symAPI, filterFn)
    if not symAPI then
        self:invalidate()
        return 0, 0, 0, 0
    end
    if self.api ~= nil and self.api ~= symAPI then
        self:invalidate()
        return 0, 0, 0, 0
    end
    if self.count == 0 then
        return 0, 0, 0, 0
    end

    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or type(total) ~= "number" or total<0 or total%1~=0 then
        -- B2: Enumeration failed -> do NOT prune stale records and report failure so Engine aborts rebuild!
        return 0, 0, 0, 1
    end

    local present = {}
    local toRemove = {}
    local reusedCount = 0
    local enumFailedCount = 0

    for i = 0, total - 1 do
        local okSym, sym = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if not okSym or not sym then
            enumFailedCount = enumFailedCount + 1
        else
            present[sym] = true
            local rec = self.owned[sym]
            if rec ~= nil then
                local owned,uncertain=matchesOwnedRecord(self,symAPI,sym,rec,false)
                if uncertain then
                    enumFailedCount=enumFailedCount+1
                elseif owned then
                    if (not filterFn) or filterFn(rec) then
                        toRemove[#toRemove + 1] = { idx = i, sym = sym }
                    end
                else
                    -- Confirmed foreign or protected. Never remove it.
                    self:untrack(sym)
                    reusedCount = reusedCount + 1
                end
            end
        end
    end

    -- Do not leave a partially cleared map on a transient read failure.
    if enumFailedCount>0 then return 0,0,reusedCount,enumFailedCount end
    local removedCount = 0
    local failedCount = 0
    for i = #toRemove, 1, -1 do
        local item = toRemove[i]
        local rmOk = pcall(function() symAPI:removeSymbolByIndex(item.idx) end)
        if rmOk then
            self:untrack(item.sym)
            removedCount = removedCount + 1
        else
            failedCount = failedCount + 1
        end
    end

    -- B2: Only prune stale records when enumeration completed with zero errors!
    local prunedCount = 0
    if enumFailedCount == 0 then
        local stale = {}
        for sym, _ in pairs(self.owned) do
            if not present[sym] then
                stale[#stale + 1] = sym
            end
        end
        for i = 1, #stale do
            if self:untrack(stale[i]) then
                prunedCount = prunedCount + 1
            end
        end
    end

    return removedCount, prunedCount, reusedCount, failedCount
end

CML.SymbolTracker = Tracker
CML.defaultSymbolTracker = Tracker.new()

return Tracker
