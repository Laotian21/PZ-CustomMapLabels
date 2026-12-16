-- CustomMapLabels P1a.1 -- Vector Label Pack Manager
-- Two-phase ownership-preserving candidate snapshots, strict source-bound authorization,
-- fail-safe state persistence, unified ModIndex matching, upfront symbol/file/byte budgets,
-- and defensive copies on public API responses.
-- Pure ASCII source code.

local Json = require("CML_Json")
local Schema = require("CML_PackSchema")
local Storage = require("CML_Storage")
local ModIndex = require("CML_ModIndex")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local PackManager = {}

local fileEntriesByName = {} -- filename -> { pack, source = "file", sourceId = filename }
local apiEntriesById = {}    -- packId -> { pack, source = "api", sourceId = tag }
local mergedById = {}        -- packId -> entry
local orderedPackIds = {}    -- sorted list of packId
local states = {}            -- packId -> { enabled, source, sourceId, regions = { [regId]=bool } }
local statesLoaded = false
local statesCorrupted = false
local stateDiagnostics = {}
local runtimeDiagnostics = {}

local function notifyDirty()
    if CML.markDirty then
        CML.markDirty(false)
    end
end

local function deepCopy(val)
    if type(val) ~= "table" then
        return val
    end
    local out = {}
    for k, v in pairs(val) do
        out[k] = deepCopy(v)
    end
    return out
end

local function addDiagnostic(bucket, level, code, source, packId, message)
    table.insert(bucket, {
        level = level,
        code = code,
        source = source or "",
        packId = packId or "",
        message = message or "",
    })
end

local function ensureStatesLoaded()
    if statesLoaded then
        return
    end
    local loaded, err = Storage.loadStates()
    states = loaded or {}
    statesLoaded = true
    if err then
        statesCorrupted = true
        addDiagnostic(stateDiagnostics, "warning", "STATES_LOAD_ERROR", "pack_states.json", "", err)
    else
        statesCorrupted = false
    end
end

local function currentTotalSymbols(excludeApiPackId)
    local total = 0
    for pid, entry in pairs(apiEntriesById) do
        if pid ~= excludeApiPackId then
            total = total + entry.pack.symbolCount
        end
    end
    for _, entry in pairs(fileEntriesByName) do
        total = total + entry.pack.symbolCount
    end
    return total
end

local function rebuildMergedIndex()
    mergedById = {}
    orderedPackIds = {}

    for pid, entry in pairs(apiEntriesById) do
        mergedById[pid] = entry
        table.insert(orderedPackIds, pid)
    end

    for _, entry in pairs(fileEntriesByName) do
        local pid = entry.pack.packId
        if not mergedById[pid] then
            mergedById[pid] = entry
            table.insert(orderedPackIds, pid)
        end
    end

    table.sort(orderedPackIds)
end

local function cloneStates(src)
    local out = {}
    for pid, entry in pairs(src) do
        local regs = {}
        if type(entry.regions) == "table" then
            for rid, flag in pairs(entry.regions) do
                regs[rid] = flag
            end
        end
        out[pid] = {
            enabled = entry.enabled == true,
            source = entry.source,
            sourceId = entry.sourceId,
            regions = regs,
        }
    end
    return out
end

-- Check whether a saved state entry belongs to the current pack's source.
-- Prevents a different file reusing an old packId from silently inheriting user enablement.
local function stateMatchesEntrySource(st, entry)
    if not st then
        return false
    end
    if st.source ~= nil and st.source ~= entry.source then
        return false
    end
    if st.sourceId ~= nil and st.sourceId ~= entry.sourceId then
        return false
    end
    return true
end

function PackManager.reset()
    fileEntriesByName = {}
    apiEntriesById = {}
    mergedById = {}
    orderedPackIds = {}
    states = {}
    statesLoaded = false
    statesCorrupted = false
    stateDiagnostics = {}
    runtimeDiagnostics = {}
end

function PackManager.hasCorruptedStates()
    ensureStatesLoaded()
    return statesCorrupted
end

function PackManager.getDiagnostics()
    ensureStatesLoaded()
    local copy = {}
    for i = 1, #stateDiagnostics do
        copy[#copy + 1] = deepCopy(stateDiagnostics[i])
    end
    for i = 1, #runtimeDiagnostics do
        copy[#copy + 1] = deepCopy(runtimeDiagnostics[i])
    end
    return copy
end

function PackManager.clearDiagnostics()
    stateDiagnostics = {}
    runtimeDiagnostics = {}
end

function PackManager.registerPack(rawPack, sourceTag)
    ensureStatesLoaded()
    local src = (type(sourceTag) == "string" and sourceTag ~= "") and sourceTag or "api"

    local normalized, err = Schema.validatePack(rawPack)
    if not normalized then
        addDiagnostic(runtimeDiagnostics, "error", "SCHEMA_INVALID", src, "", err)
        return false, err
    end

    local pid = normalized.packId

    -- Reject cross-source conflict with an already loaded file pack
    for fname, fEntry in pairs(fileEntriesByName) do
        if fEntry.pack.packId == pid then
            local msg = "packId '" .. pid .. "' already owned by file '" .. fname .. "'"
            addDiagnostic(runtimeDiagnostics, "error", "PACK_ID_CONFLICT", src, pid, msg)
            return false, msg
        end
    end

    -- Reject duplicate API registration from a different source tag
    local existingApi = apiEntriesById[pid]
    if existingApi and existingApi.sourceId ~= src then
        local msg = "packId '" .. pid .. "' already registered by '" .. existingApi.sourceId .. "'"
        addDiagnostic(runtimeDiagnostics, "error", "PACK_ID_CONFLICT", src, pid, msg)
        return false, msg
    end

    -- Enforce global symbol budget UPFRONT before accepting registration
    local projected = currentTotalSymbols(pid) + normalized.symbolCount
    if projected > Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET then
        local msg = "total symbol budget exceeded (" .. tostring(projected) .. " > " .. tostring(Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET) .. ")"
        addDiagnostic(runtimeDiagnostics, "error", "TOTAL_BUDGET_EXCEEDED", src, pid, msg)
        return false, msg
    end

    apiEntriesById[pid] = {
        pack = normalized,
        source = "api",
        sourceId = src,
    }

    rebuildMergedIndex()
    notifyDirty()
    return true, nil
end

function PackManager.unregisterApiPack(packId)
    if type(packId) ~= "string" or not apiEntriesById[packId] then
        return false
    end
    apiEntriesById[packId] = nil
    rebuildMergedIndex()
    notifyDirty()
    return true
end

-- Two-phase ownership-preserving candidate snapshot reload:
--   Phase 1: Scan + read (with file-count and total-input budgets) + parse + validate all candidates.
--   Phase 2a: Reserve API-owned packIds and symbol budget.
--   Phase 2b: Preserve existing file owners that are still present (same packId update, or fallback to last-good on error).
--   Phase 2c: Admit non-conflicting newcomers within total symbol budget; quarantine colliding newcomers (no alphabetical hijack!).
function PackManager.reload()
    runtimeDiagnostics = {}
    ensureStatesLoaded()

    local filenames, listErr = Storage.listPacks()
    if not filenames then
        addDiagnostic(runtimeDiagnostics, "error", "SCAN_FAILED", "storage", "", listErr or "directory scan failed")
        rebuildMergedIndex()
        return false, listErr
    end

    local hadError = false
    local presentSet = {}
    local filesToProcess = filenames
    if #filenames > Schema.LIMITS.MAX_PACK_FILES then
        hadError = true
        addDiagnostic(
            runtimeDiagnostics,
            "error",
            "FILE_COUNT_LIMIT_EXCEEDED",
            "storage",
            "",
            "pack file count exceeds limit (" .. tostring(#filenames) .. " > " .. tostring(Schema.LIMITS.MAX_PACK_FILES) .. ")"
        )
        -- Still keep existing known files prioritized inside the bounded scan window
        local prioritized = {}
        local seen = {}
        for _, fname in ipairs(filenames) do
            if fileEntriesByName[fname] and #prioritized < Schema.LIMITS.MAX_PACK_FILES then
                prioritized[#prioritized + 1] = fname
                seen[fname] = true
            end
        end
        for _, fname in ipairs(filenames) do
            if not seen[fname] and #prioritized < Schema.LIMITS.MAX_PACK_FILES then
                prioritized[#prioritized + 1] = fname
                seen[fname] = true
            end
        end
        filesToProcess = prioritized
    end

    for _, fname in ipairs(filesToProcess) do
        presentSet[fname] = true
    end

    -- Phase 1: Parse & validate all present files (with cumulative input budget)
    local parsedByName = {}
    local totalInputChars = 0

    for _, fname in ipairs(filesToProcess) do
        local rawText, readErr = Storage.readPack(fname)
        if not rawText then
            parsedByName[fname] = { ok = false, code = "READ_FAILED", reason = readErr }
        elseif totalInputChars + #rawText > Schema.LIMITS.MAX_TOTAL_INPUT_CHARS then
            parsedByName[fname] = {
                ok = false,
                code = "TOTAL_INPUT_BUDGET_EXCEEDED",
                reason = "cumulative pack input exceeds limit (" .. tostring(Schema.LIMITS.MAX_TOTAL_INPUT_CHARS) .. " chars)",
            }
        else
            totalInputChars = totalInputChars + #rawText
            local decoded, decErr = Json.decode(rawText, {
                maxDepth = Schema.LIMITS.MAX_JSON_DEPTH,
                maxLength = Schema.LIMITS.MAX_FILE_CHARS,
            })
            if not decoded then
                parsedByName[fname] = { ok = false, code = "JSON_INVALID", reason = decErr }
            else
                local normalized, valErr = Schema.validatePack(decoded)
                if not normalized then
                    parsedByName[fname] = { ok = false, code = "SCHEMA_INVALID", reason = valErr }
                else
                    parsedByName[fname] = { ok = true, pack = normalized }
                end
            end
        end
    end

    -- Phase 2a: Reserve API-owned packIds and symbol budget
    local candidateFiles = {}
    local claimedOwners = {} -- packId -> sourceId
    local usedSymbols = 0

    for pid, aEntry in pairs(apiEntriesById) do
        claimedOwners[pid] = aEntry.sourceId
        usedSymbols = usedSymbols + aEntry.pack.symbolCount
    end

    -- Phase 2b: Existing still-present file owners get first priority (anti-hijack!)
    local existingNames = {}
    for fname, _ in pairs(fileEntriesByName) do
        if presentSet[fname] then
            existingNames[#existingNames + 1] = fname
        end
    end
    table.sort(existingNames)

    local deferredNewcomers = {} -- filenames that are new OR switched to a different packId

    for _, fname in ipairs(existingNames) do
        local prev = fileEntriesByName[fname]
        local prevPid = prev.pack.packId
        local res = parsedByName[fname]

        if res and res.ok then
            local newPid = res.pack.packId
            if newPid == prevPid then
                if claimedOwners[prevPid] then
                    hadError = true
                    addDiagnostic(
                        runtimeDiagnostics,
                        "error",
                        "PACK_ID_CONFLICT",
                        fname,
                        prevPid,
                        "packId '" .. prevPid .. "' conflicts with '" .. tostring(claimedOwners[prevPid]) .. "'"
                    )
                elseif usedSymbols + res.pack.symbolCount > Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET then
                    hadError = true
                    addDiagnostic(
                        runtimeDiagnostics,
                        "error",
                        "TOTAL_BUDGET_EXCEEDED",
                        fname,
                        prevPid,
                        "updated pack exceeds total symbol budget; preserving last-good snapshot"
                    )
                    if usedSymbols + prev.pack.symbolCount <= Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET then
                        claimedOwners[prevPid] = fname
                        candidateFiles[fname] = prev
                        usedSymbols = usedSymbols + prev.pack.symbolCount
                    end
                else
                    claimedOwners[prevPid] = fname
                    candidateFiles[fname] = {
                        pack = res.pack,
                        source = "file",
                        sourceId = fname,
                    }
                    usedSymbols = usedSymbols + res.pack.symbolCount
                end
            else
                -- Existing file changed its packId: evaluate in newcomer phase so it cannot hijack another existing owner
                deferredNewcomers[#deferredNewcomers + 1] = fname
            end
        else
            -- Parse/validation failed for existing file: keep last-good snapshot!
            hadError = true
            addDiagnostic(
                runtimeDiagnostics,
                "error",
                (res and res.code) or "LOAD_FAILED",
                fname,
                prevPid,
                (res and res.reason) or "failed to reload pack file"
            )
            if not claimedOwners[prevPid] and usedSymbols + prev.pack.symbolCount <= Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET then
                claimedOwners[prevPid] = fname
                candidateFiles[fname] = prev
                usedSymbols = usedSymbols + prev.pack.symbolCount
            end
        end
    end

    -- Collect brand-new filenames into deferredNewcomers
    for _, fname in ipairs(filesToProcess) do
        if not fileEntriesByName[fname] then
            deferredNewcomers[#deferredNewcomers + 1] = fname
        end
    end
    table.sort(deferredNewcomers)

    -- Phase 2c: Count unclaimed newcomer collisions first (quarantine ALL colliding newcomers!)
    local newcomerPidCounts = {}
    for _, fname in ipairs(deferredNewcomers) do
        local res = parsedByName[fname]
        if res and res.ok then
            local pid = res.pack.packId
            if not claimedOwners[pid] then
                newcomerPidCounts[pid] = (newcomerPidCounts[pid] or 0) + 1
            end
        end
    end

    for _, fname in ipairs(deferredNewcomers) do
        local res = parsedByName[fname]
        if not res or not res.ok then
            hadError = true
            addDiagnostic(
                runtimeDiagnostics,
                "error",
                (res and res.code) or "LOAD_FAILED",
                fname,
                "",
                (res and res.reason) or "failed to load pack file"
            )
        else
            local pid = res.pack.packId
            if claimedOwners[pid] then
                hadError = true
                addDiagnostic(
                    runtimeDiagnostics,
                    "error",
                    "PACK_ID_CONFLICT",
                    fname,
                    pid,
                    "packId '" .. pid .. "' already owned by '" .. tostring(claimedOwners[pid]) .. "' (hijack rejected)"
                )
            elseif (newcomerPidCounts[pid] or 0) > 1 then
                hadError = true
                addDiagnostic(
                    runtimeDiagnostics,
                    "error",
                    "PACK_ID_CONFLICT",
                    fname,
                    pid,
                    "ambiguous duplicate packId '" .. pid .. "' across multiple new files (all quarantined)"
                )
            elseif usedSymbols + res.pack.symbolCount > Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET then
                hadError = true
                addDiagnostic(
                    runtimeDiagnostics,
                    "error",
                    "TOTAL_BUDGET_EXCEEDED",
                    fname,
                    pid,
                    "total symbol budget exceeded (" .. tostring(usedSymbols + res.pack.symbolCount) .. " > " .. tostring(Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET) .. ")"
                )
            else
                claimedOwners[pid] = fname
                candidateFiles[fname] = {
                    pack = res.pack,
                    source = "file",
                    sourceId = fname,
                }
                usedSymbols = usedSymbols + res.pack.symbolCount
            end
        end
    end

    -- Atomic commit
    fileEntriesByName = candidateFiles
    rebuildMergedIndex()
    notifyDirty()
    return not hadError, hadError and "one or more pack files failed validation or conflicted" or nil
end

function PackManager.getPacks()
    ensureStatesLoaded()
    local list = {}
    for i = 1, #orderedPackIds do
        local pid = orderedPackIds[i]
        local entry = mergedById[pid]
        if entry then
            list[#list + 1] = {
                packId = pid,
                source = entry.source,
                sourceId = entry.sourceId,
                enabled = PackManager.isPackEnabled(pid),
                pack = deepCopy(entry.pack),
            }
        end
    end
    return list
end

function PackManager.getPack(packId)
    ensureStatesLoaded()
    local entry = mergedById[packId]
    if not entry then
        return nil
    end
    return deepCopy(entry.pack), entry.source, entry.sourceId
end

function PackManager.isPackEnabled(packId)
    ensureStatesLoaded()
    local entry = mergedById[packId]
    if not entry then
        return false
    end
    local st = states[packId]
    if st ~= nil and stateMatchesEntrySource(st, entry) and type(st.enabled) == "boolean" then
        return st.enabled
    end
    -- External file packs MUST default to disabled on first import or source change
    if entry.source == "file" then
        return false
    end
    return entry.pack.defaultEnabled == true
end

function PackManager.isRegionEnabled(packId, regionId)
    ensureStatesLoaded()
    local entry = mergedById[packId]
    if not entry then
        return false
    end
    local reg = entry.pack.regionsById[regionId]
    if not reg then
        return false
    end
    local st = states[packId]
    if st ~= nil and stateMatchesEntrySource(st, entry)
        and type(st.regions) == "table" and type(st.regions[regionId]) == "boolean"
    then
        return st.regions[regionId]
    end
    if entry.source == "file" then
        return false
    end
    return reg.defaultEnabled == true
end

function PackManager.setPackEnabled(packId, enabled)
    ensureStatesLoaded()
    local entry = mergedById[packId]
    if type(packId) ~= "string" or not entry then
        return false, "unknown packId: " .. tostring(packId)
    end

    local candidate = cloneStates(states)
    local flag = enabled == true
    local existing = candidate[packId]
    local prevRegions = (existing and stateMatchesEntrySource(existing, entry) and existing.regions) or {}
    candidate[packId] = {
        enabled = flag,
        source = entry.source,
        sourceId = entry.sourceId,
        regions = prevRegions,
    }

    local ok, err = Storage.saveStates(candidate)
    if not ok then
        addDiagnostic(runtimeDiagnostics, "warning", "STATES_SAVE_ERROR", "pack_states.json", packId, err)
        return false, err
    end

    states = candidate
    statesCorrupted = false
    stateDiagnostics = {}
    notifyDirty()
    return true, nil
end

function PackManager.setRegionEnabled(packId, regionId, enabled)
    ensureStatesLoaded()
    local entry = mergedById[packId]
    if not entry then
        return false, "unknown packId: " .. tostring(packId)
    end
    if not entry.pack.regionsById[regionId] then
        return false, "unknown regionId '" .. tostring(regionId) .. "' in pack '" .. packId .. "'"
    end

    local candidate = cloneStates(states)
    local flag = enabled == true
    local existing = candidate[packId]
    local keepExisting = existing ~= nil and stateMatchesEntrySource(existing, entry)
    local currentPackEnabled = keepExisting and (existing.enabled == true) or PackManager.isPackEnabled(packId)
    local regs = (keepExisting and existing.regions) or {}
    regs[regionId] = flag
    candidate[packId] = {
        enabled = currentPackEnabled,
        source = entry.source,
        sourceId = entry.sourceId,
        regions = regs,
    }

    local ok, err = Storage.saveStates(candidate)
    if not ok then
        addDiagnostic(runtimeDiagnostics, "warning", "STATES_SAVE_ERROR", "pack_states.json", packId, err)
        return false, err
    end

    states = candidate
    statesCorrupted = false
    stateDiagnostics = {}
    notifyDirty()
    return true, nil
end

local function isScopeActive(scope, index)
    if scope.type == "vanilla" then
        return true
    end
    if scope.type ~= "mod" then
        return false
    end
    return ModIndex.isAnyActivated(scope.modIds, index)
end

-- Internal zero-copy read-only collector for CML_Engine (P1b).
function PackManager._collectActiveSymbolsInternal(activatedInput)
    ensureStatesLoaded()
    local index = ModIndex.ensureIndex(activatedInput)
    local active = {}

    for i = 1, #orderedPackIds do
        local pid = orderedPackIds[i]
        if PackManager.isPackEnabled(pid) then
            local entry = mergedById[pid]
            if entry then
                for _, region in ipairs(entry.pack.regions) do
                    if PackManager.isRegionEnabled(pid, region.id) and isScopeActive(region.scope, index) then
                        for _, sym in ipairs(region.symbols) do
                            active[#active + 1] = {
                                packId = pid,
                                regionId = region.id,
                                uid = sym.uid,
                                symbol = sym,
                            }
                        end
                    end
                end
            end
        end
    end

    return active
end

-- Public collector returns defensive copies so third-party callers cannot mutate validated packs.
function PackManager.collectActiveSymbols(activatedInput)
    local raw = PackManager._collectActiveSymbolsInternal(activatedInput)
    local out = {}
    for i = 1, #raw do
        local item = raw[i]
        out[i] = {
            packId = item.packId,
            regionId = item.regionId,
            uid = item.uid,
            symbol = deepCopy(item.symbol),
        }
    end
    return out
end

-- Public API facade
CML.PackManager = PackManager
CML.registerPack = PackManager.registerPack
CML.reloadPacks = PackManager.reload

return PackManager
