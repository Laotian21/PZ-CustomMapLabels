-- CustomMapLabels P1a.1 -- Runtime Symbol Ownership & Lifecycle Tracker
-- Tracks CML-created WorldMapSymbolsV2 symbols using:
--   session generation + symAPI identity + wrapper reference + reliable structural fingerprint
-- Fixes:
--   * B1: Distinguishes text_key (untranslated) vs text_plain (translated) fingerprints so
--         PooledObject reuse into different plain text at same coords/style is never mis-deleted.
--   * B2: Transaction rollback validates ownership/fingerprint (full if finalized, immutable
--         base fingerprint if unfinalized), requires explicit `true` return, and requires all
--         claimed symbols to be finalized before commit.
--   * I1: Fail-closed safeCall & isProtectedSymbol (any missing/throwing getter preserves symbol).
-- Pure ASCII source code.

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Tracker = {}
Tracker.__index = Tracker

local function quantize(v, mult)
    if type(v) ~= "number" or v ~= v then
        return nil
    end
    return math.floor(v * mult + 0.5)
end

-- Wrap BOTH method lookup (obj[methodName]) and invocation inside pcall.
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

-- Fail-closed protection check:
-- If isUserDefined() or isShared() throws, is missing, or returns anything other than false,
-- treat the symbol as protected and NEVER delete it.
function Tracker.isProtectedSymbol(sym)
    if sym == nil then
        return true
    end
    local okUser, isUser = safeCall(sym, "isUserDefined")
    if not okUser or isUser ~= false then
        return true
    end
    local okShared, isShared = safeCall(sym, "isShared")
    if not okShared or isShared ~= false then
        return true
    end
    return false
end

-- Immutable creation identity fingerprint: (kind, kindSpec, worldX, worldY).
-- Used both as the prefix of full fingerprint and to verify unfinalized symbols during rollback.
-- Returns (fingerprintString, true) or (nil, false) if any required getter failed/is unreliable.
function Tracker.buildBaseFingerprint(sym)
    if sym == nil then
        return nil, false
    end

    local okText, isText = safeCall(sym, "isText")
    local okTex, isTexture = safeCall(sym, "isTexture")
    if not okText and not okTex then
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
        if okUntran and type(untran) == "string" and untran ~= "" then
            -- Untranslated key text (stable even under Illiterate trait or language switch)
            kindSpec = "text_key|" .. tostring(#layerId) .. ":" .. layerId
                .. "|" .. tostring(#untran) .. ":" .. untran
        else
            -- Plain translated text: MUST include actual translated text to prevent
            -- PooledObject reuse collisions at identical coords & style (B1).
            local okTran, tran = safeCall(sym, "getTranslatedText")
            if not okTran or type(tran) ~= "string" then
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
-- Returns (fingerprintString, true) or (nil, false) if any getter fails.
function Tracker.buildFingerprint(sym)
    local baseFp, baseOk = Tracker.buildBaseFingerprint(sym)
    if not baseOk or not baseFp then
        return nil, false
    end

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
        and okR and okG and okB and okA and okMp and okAz)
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

-- Phase 1 immediately after creating a symbol:
-- Clears default userDefined=true and records immutable baseFingerprint for safe rollback.
function Tracker:claim(symAPI, sym, meta)
    if not symAPI or not sym then
        return nil
    end
    self:ensureApi(symAPI)

    pcall(function()
        if type(sym.setUserDefined) == "function" then
            sym:setUserDefined(false)
        end
    end)

    local baseFp, baseOk = Tracker.buildBaseFingerprint(sym)
    local fullFp, fullOk = Tracker.buildFingerprint(sym)

    local m = meta or {}
    local isNew = (self.owned[sym] == nil)
    local rec = {
        generation = self.generation,
        api = symAPI,
        packId = m.packId or "",
        regionId = m.regionId or "",
        symbolId = m.symbolId or "",
        uid = m.uid or "",
        kind = m.kind or "",
        finalized = false,
        baseFingerprint = baseFp,
        baseReliable = baseOk,
        fingerprint = fullFp,
        reliable = fullOk,
    }
    self.owned[sym] = rec
    if isNew then
        self.count = self.count + 1
    end
    return rec
end

-- Phase 2 after all symbol styling properties are applied:
-- Locks the final full structural fingerprint.
function Tracker:finalize(symAPI, sym)
    if not symAPI or not sym or symAPI ~= self.api then
        return false
    end
    local rec = self.owned[sym]
    if not rec or rec.generation ~= self.generation then
        return false
    end
    pcall(function()
        if type(sym.setUserDefined) == "function" then
            sym:setUserDefined(false)
        end
    end)
    local baseFp, baseOk = Tracker.buildBaseFingerprint(sym)
    local fullFp, fullOk = Tracker.buildFingerprint(sym)
    rec.baseFingerprint = baseFp
    rec.baseReliable = baseOk
    rec.fingerprint = fullFp
    rec.reliable = fullOk
    rec.finalized = true
    return fullOk
end

function Tracker:track(symAPI, sym, meta)
    local rec = self:claim(symAPI, sym, meta)
    if not rec then
        return nil
    end
    self:finalize(symAPI, sym)
    return rec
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
    if Tracker.isProtectedSymbol(sym) then
        return false
    end
    if rec.finalized then
        if not rec.reliable or not rec.fingerprint then
            return false
        end
        local currentFp, okFp = Tracker.buildFingerprint(sym)
        return okFp and currentFp == rec.fingerprint
    end
    if allowUnfinalizedBase then
        if not rec.baseReliable or not rec.baseFingerprint then
            return false
        end
        local currentBase, okBase = Tracker.buildBaseFingerprint(sym)
        return okBase and currentBase == rec.baseFingerprint
    end
    return false
end

function Tracker:isOwned(symAPI, sym)
    if not symAPI or not sym or symAPI ~= self.api then
        return false
    end
    local rec = self.owned[sym]
    return matchesOwnedRecord(self, symAPI, sym, rec, false)
end

-- Safe rollback: verifies generation, API, protection, and full/base fingerprint before deleting.
-- If a wrapper was externally deleted and recycled into a foreign symbol mid-transaction,
-- rollback detects the mismatch, untracks it, and PRESERVES the foreign symbol (B2).
local function rollbackBatch(self, symAPI, batchRecords)
    if not symAPI then
        return 0
    end
    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or type(total) ~= "number" then
        for sym, _ in pairs(batchRecords) do
            self:untrack(sym)
        end
        return 0
    end

    local indicesToRemove = {}
    for i = 0, total - 1 do
        local okSym, sym = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if okSym and sym ~= nil then
            local rec = batchRecords[sym]
            if rec ~= nil then
                if matchesOwnedRecord(self, symAPI, sym, rec, true) then
                    indicesToRemove[#indicesToRemove + 1] = { idx = i, sym = sym }
                else
                    -- Mismatch or protected (recycled PooledObject): untrack & preserve!
                    self:untrack(sym)
                end
            end
        end
    end

    for i = #indicesToRemove, 1, -1 do
        local item = indicesToRemove[i]
        pcall(function() symAPI:removeSymbolByIndex(item.idx) end)
        self:untrack(item.sym)
    end

    for sym, _ in pairs(batchRecords) do
        self:untrack(sym)
    end
    return #indicesToRemove
end

-- Strict transactional batch helper:
--   * createFn(tx) MUST return `true` to commit (returning `false`, `nil`, or throwing rolls back).
--   * Every symbol passed to tx.claim() MUST be finalized via tx.finalize() before commit;
--     otherwise the entire batch rolls back to prevent stale fingerprints.
function Tracker:applyTransaction(symAPI, createFn)
    if not self:ensureApi(symAPI) then
        return false, "invalid symbolsAPI"
    end
    local batchRecords = {}
    local tx = {
        claim = function(sym, meta)
            local rec = self:claim(symAPI, sym, meta)
            if rec then
                batchRecords[sym] = rec
            end
            return rec
        end,
        finalize = function(sym)
            return self:finalize(symAPI, sym)
        end,
    }

    local ok, res, err = pcall(createFn, tx)
    if not ok then
        rollbackBatch(self, symAPI, batchRecords)
        return false, tostring(res)
    end
    if res ~= true then
        rollbackBatch(self, symAPI, batchRecords)
        return false, err or "transaction callback did not return true"
    end

    -- Enforce that every claimed symbol completed finalize() before commit
    for _, rec in pairs(batchRecords) do
        if not rec.finalized then
            rollbackBatch(self, symAPI, batchRecords)
            return false, "unfinalized symbol in transaction (missing tx.finalize)"
        end
    end

    return true, nil
end

-- Safe owned cleanup:
-- 1) Rejects cross-API cleanup (invalidates stale tracking instead of touching a new API).
-- 2) Unconditionally skips protected symbols (fail-closed on throwing/missing getters).
-- 3) Requires object identity + generation + full reliable fingerprint match.
-- 4) Detects PooledObject reuse -> untracks and PRESERVES foreign symbol.
-- 5) Removes confirmed indices in reverse order and prunes externally deleted records.
function Tracker:cleanup(symAPI, filterFn)
    if not symAPI then
        self:invalidate()
        return 0, 0, 0
    end
    if self.api ~= nil and self.api ~= symAPI then
        self:invalidate()
        return 0, 0, 0
    end
    if self.count == 0 then
        return 0, 0, 0
    end

    local okCount, total = safeCall(symAPI, "getSymbolCount")
    if not okCount or type(total) ~= "number" then
        return 0, 0, 0
    end

    local present = {}
    local toRemove = {}
    local reusedCount = 0

    for i = 0, total - 1 do
        local okSym, sym = pcall(function() return symAPI:getSymbolByIndex(i) end)
        if okSym and sym ~= nil then
            present[sym] = true
            local rec = self.owned[sym]
            if rec ~= nil then
                if matchesOwnedRecord(self, symAPI, sym, rec, false) then
                    if (not filterFn) or filterFn(rec) then
                        toRemove[#toRemove + 1] = { idx = i, sym = sym }
                    end
                else
                    -- Protected, unreliable getter, or PooledObject recycled: untrack & preserve!
                    self:untrack(sym)
                    reusedCount = reusedCount + 1
                end
            end
        end
    end

    for i = #toRemove, 1, -1 do
        local item = toRemove[i]
        pcall(function() symAPI:removeSymbolByIndex(item.idx) end)
        self:untrack(item.sym)
    end

    local prunedCount = 0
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

    return #toRemove, prunedCount, reusedCount
end

CML.SymbolTracker = Tracker
CML.defaultSymbolTracker = Tracker.new()

return Tracker
