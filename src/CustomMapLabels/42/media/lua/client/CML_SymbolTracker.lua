-- CustomMapLabels P1a -- Runtime Symbol Ownership & Lifecycle Tracker
-- Tracks CML-created WorldMapSymbolsV2 symbols using (session generation + API identity +
-- wrapper object reference + structural property fingerprint) to protect player-drawn,
-- network-shared, and recycled PooledObject third-party symbols from accidental deletion.
-- Pure ASCII source code.

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Tracker = {}
Tracker.__index = Tracker

local function quantize(v, mult)
    if type(v) ~= "number" or v ~= v then
        return 0
    end
    return math.floor(v * mult + 0.5)
end

local function safeCall(obj, methodName, defaultVal)
    if not obj then
        return defaultVal
    end
    local fn = obj[methodName]
    if type(fn) ~= "function" then
        return defaultVal
    end
    local ok, res = pcall(fn, obj)
    if not ok or res == nil then
        return defaultVal
    end
    return res
end

-- Unconditionally protect player-drawn symbols and network-shared symbols.
function Tracker.isProtectedSymbol(sym)
    if sym == nil then
        return true
    end
    if safeCall(sym, "isUserDefined", false) == true then
        return true
    end
    if safeCall(sym, "isShared", false) == true then
        return true
    end
    return false
end

-- Build an Illiterate-safe structural fingerprint from verified WorldMapBaseSymbolV2 getters.
-- Does not depend on getTranslatedText() (which can be altered by the Illiterate trait).
function Tracker.buildFingerprint(sym)
    if sym == nil then
        return ""
    end
    local isText = safeCall(sym, "isText", false) == true
    local isTexture = safeCall(sym, "isTexture", false) == true
    local kind = isTexture and "texture" or (isText and "text" or "unknown")

    local wx = quantize(safeCall(sym, "getWorldX", 0), 100)
    local wy = quantize(safeCall(sym, "getWorldY", 0), 100)
    local scale = quantize(safeCall(sym, "getScale", 1), 1000)
    local rot = quantize(safeCall(sym, "getRotation", 0), 100)
    local ax = quantize(safeCall(sym, "getAnchorX", 0.5), 1000)
    local ay = quantize(safeCall(sym, "getAnchorY", 0.5), 1000)
    local minZ = quantize(safeCall(sym, "getMinZoom", 0), 100)
    local maxZ = quantize(safeCall(sym, "getMaxZoom", 24), 100)
    local r = quantize(safeCall(sym, "getRed", 0), 1000)
    local g = quantize(safeCall(sym, "getGreen", 0), 1000)
    local b = quantize(safeCall(sym, "getBlue", 0), 1000)
    local a = quantize(safeCall(sym, "getAlpha", 1), 1000)
    local mp = safeCall(sym, "isMatchPerspective", false) and "1" or "0"
    local az = safeCall(sym, "isApplyZoom", true) and "1" or "0"

    local kindSpec = ""
    if kind == "texture" then
        kindSpec = tostring(safeCall(sym, "getSymbolID", ""))
    elseif kind == "text" then
        local layerId = tostring(safeCall(sym, "getLayerID", ""))
        local untran = tostring(safeCall(sym, "getUntranslatedText", ""))
        kindSpec = layerId .. "|" .. untran
    end

    return table.concat({
        kind,
        kindSpec,
        tostring(wx), tostring(wy),
        tostring(scale), tostring(rot),
        tostring(ax), tostring(ay),
        tostring(minZ), tostring(maxZ),
        tostring(r), tostring(g), tostring(b), tostring(a),
        mp, az,
    }, ":")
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
-- Clear default userDefined=true and claim provisional ownership so mid-batch failures can roll back.
function Tracker:claim(symAPI, sym, meta)
    if not symAPI or not sym then
        return nil
    end
    self:ensureApi(symAPI)

    if type(sym.setUserDefined) == "function" then
        sym:setUserDefined(false)
    end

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
        fingerprint = Tracker.buildFingerprint(sym),
    }
    self.owned[sym] = rec
    if isNew then
        self.count = self.count + 1
    end
    return rec
end

-- Phase 2 after all symbol styling properties (RGBA, scale, zoom, anchor, rotation) are applied:
-- Lock the final structural fingerprint.
function Tracker:finalize(symAPI, sym)
    if not symAPI or not sym or symAPI ~= self.api then
        return false
    end
    local rec = self.owned[sym]
    if not rec or rec.generation ~= self.generation then
        return false
    end
    if type(sym.setUserDefined) == "function" then
        sym:setUserDefined(false)
    end
    rec.fingerprint = Tracker.buildFingerprint(sym)
    rec.finalized = true
    return true
end

-- Convenience one-step tracker for already-configured symbols.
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

function Tracker:isOwned(symAPI, sym)
    if not symAPI or not sym or symAPI ~= self.api then
        return false
    end
    if Tracker.isProtectedSymbol(sym) then
        return false
    end
    local rec = self.owned[sym]
    if not rec or rec.api ~= symAPI or rec.generation ~= self.generation then
        return false
    end
    return Tracker.buildFingerprint(sym) == rec.fingerprint
end

-- Remove a specific set of symbols (used for transaction rollback).
local function removeSpecificSymbols(self, symAPI, targetSet)
    if not symAPI or type(symAPI.getSymbolCount) ~= "function" then
        return 0
    end
    local indicesToRemove = {}
    local total = symAPI:getSymbolCount()
    for i = 0, total - 1 do
        local sym = symAPI:getSymbolByIndex(i)
        if sym and targetSet[sym] and not Tracker.isProtectedSymbol(sym) then
            table.insert(indicesToRemove, { idx = i, sym = sym })
        end
    end
    for i = #indicesToRemove, 1, -1 do
        local item = indicesToRemove[i]
        symAPI:removeSymbolByIndex(item.idx)
        self:untrack(item.sym)
    end
    -- Clean any remaining untracked refs from targetSet
    for sym, _ in pairs(targetSet) do
        self:untrack(sym)
    end
    return #indicesToRemove
end

-- Transactional batch helper:
-- createFn(tx) calls tx.claim(sym, meta) right after creation and tx.finalize(sym) after styling.
-- If createFn throws or returns false, every symbol claimed in this transaction is rolled back.
function Tracker:applyTransaction(symAPI, createFn)
    if not self:ensureApi(symAPI) then
        return false, "invalid symbolsAPI"
    end
    local batch = {}
    local tx = {
        claim = function(sym, meta)
            local rec = self:claim(symAPI, sym, meta)
            if rec then
                batch[sym] = true
            end
            return rec
        end,
        finalize = function(sym)
            return self:finalize(symAPI, sym)
        end,
    }

    local ok, res, err = pcall(createFn, tx)
    if not ok then
        removeSpecificSymbols(self, symAPI, batch)
        return false, tostring(res)
    end
    if res == false then
        removeSpecificSymbols(self, symAPI, batch)
        return false, err or "transaction aborted"
    end
    return true, nil
end

-- Safe owned cleanup:
-- 1) Rejects cross-API cleanup (invalidates stale tracking instead of touching a new API).
-- 2) Unconditionally skips userDefined and shared symbols.
-- 3) Requires object identity + generation + structural fingerprint match.
-- 4) Detects PooledObject reuse (object match + fingerprint mismatch) -> untracks and PRESERVES symbol.
-- 5) Removes confirmed indices in reverse order.
-- 6) Prunes tracking records whose symbols were externally removed (e.g. reinitDefaultAnnotations).
function Tracker:cleanup(symAPI, filterFn)
    if not symAPI then
        self:invalidate()
        return 0, 0, 0
    end
    if self.api ~= nil and self.api ~= symAPI then
        self:invalidate()
        return 0, 0, 0
    end
    if self.count == 0 or type(symAPI.getSymbolCount) ~= "function" then
        return 0, 0, 0
    end

    local present = {}
    local toRemove = {}
    local reusedCount = 0

    local total = symAPI:getSymbolCount()
    for i = 0, total - 1 do
        local sym = symAPI:getSymbolByIndex(i)
        if sym ~= nil then
            present[sym] = true
            local rec = self.owned[sym]
            if rec ~= nil then
                if Tracker.isProtectedSymbol(sym) then
                    -- PooledObject recycled into a user-drawn or shared symbol: untrack & preserve!
                    self:untrack(sym)
                    reusedCount = reusedCount + 1
                elseif rec.api ~= symAPI or rec.generation ~= self.generation then
                    self:untrack(sym)
                    reusedCount = reusedCount + 1
                else
                    local currentFp = Tracker.buildFingerprint(sym)
                    if currentFp ~= rec.fingerprint then
                        -- PooledObject recycled with different properties: untrack & preserve!
                        self:untrack(sym)
                        reusedCount = reusedCount + 1
                    elseif (not filterFn) or filterFn(rec) then
                        table.insert(toRemove, { idx = i, sym = sym })
                    end
                end
            end
        end
    end

    -- Delete confirmed indices in reverse order
    for i = #toRemove, 1, -1 do
        local item = toRemove[i]
        symAPI:removeSymbolByIndex(item.idx)
        self:untrack(item.sym)
    end

    -- Prune stale tracking entries that are no longer present in symAPI
    local prunedCount = 0
    local stale = {}
    for sym, _ in pairs(self.owned) do
        if not present[sym] then
            table.insert(stale, sym)
        end
    end
    for i = 1, #stale do
        if self:untrack(stale[i]) then
            prunedCount = prunedCount + 1
        end
    end

    return #toRemove, prunedCount, reusedCount
end

-- Module-level default tracker + constructor
CML.SymbolTracker = Tracker
CML.defaultSymbolTracker = Tracker.new()

return Tracker
