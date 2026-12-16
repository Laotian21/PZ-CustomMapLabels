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
local statesLoadStatus = "unloaded" -- "unloaded" | "ok" | "missing" | "corrupted" | "io_error"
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

local function ensureStatesLoaded(allowRetry)
    if statesLoadStatus == "ok" or statesLoadStatus == "missing" then
        return
    end
    if statesLoadStatus == "corrupted" and not allowRetry then
        return
    end
    if statesLoadStatus == "io_error" and not allowRetry then
        return
    end

    local loaded, err, kind = Storage.loadStates()
    kind = kind or (err and "corrupted" or "ok")

    if kind == "ok" or kind == "missing" then
        states = loaded or {}
        statesLoadStatus = kind
        stateDiagnostics = {}
    elseif kind == "io_error" then
        -- Do NOT overwrite memory with permanent loaded=true; allow retry on next reload()
        statesLoadStatus = "io_error"
        stateDiagnostics = {}
        addDiagnostic(stateDiagnostics, "error", "STATES_IO_ERROR", "pack_states.json", "", err or "I/O error reading states")
    else
        states = {}
        statesLoadStatus = "corrupted"
        stateDiagnostics = {}
        addDiagnostic(stateDiagnostics, "warning", "STATES_LOAD_ERROR", "pack_states.json", "", err or "corrupted states file")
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

-- Strict source-bound authorization (I1):
-- BOTH source and sourceId MUST be present and match exactly.
-- Legacy state entries missing source/sourceId never match and migrate safely to default-off.
local function stateMatchesEntrySource(st, entry)
    if not st or not entry then
        return false
    end
    if type(st.source) ~= "string" or st.source == "" or st.source ~= entry.source then
        return false
    end
    if type(st.sourceId) ~= "string" or st.sourceId == "" or st.sourceId ~= entry.sourceId then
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
    statesLoadStatus = "unloaded"
    stateDiagnostics = {}
    runtimeDiagnostics = {}
end

function PackManager.getStatesLoadStatus()
    ensureStatesLoaded(false)
    return statesLoadStatus
end

function PackManager.hasCorruptedStates()
    ensureStatesLoaded(false)
    return statesLoadStatus == "corrupted"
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
    -- Retry reading pack_states.json if a previous load hit a transient I/O error (I2)
    ensureStatesLoaded(true)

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

    -- Phase 2b: Pre-reserve symbol budget for ALL still-present existing file owners first (I3),
    -- so an oversized update to one existing file can NEVER evict a valid sibling existing pack!
    local existingNames = {}
    for fname, _ in pairs(fileEntriesByName) do
        if presentSet[fname] then
            existingNames[#existingNames + 1] = fname
        end
    end
    table.sort(existingNames)

    local reservedExistingBudget = {} -- fname -> pre-reserved symbol count
    for _, fname in ipairs(existingNames) do
        local prev = fileEntriesByName[fname]
        local prevPid = prev.pack.packId
        if not claimedOwners[prevPid] then
            reservedExistingBudget[fname] = prev.pack.symbolCount
            usedSymbols = usedSymbols + prev.pack.symbolCount
        end
    end

    local deferredNewcomers = {} -- filenames that are new OR switched to a different packId

    for _, fname in ipairs(existingNames) do
        local prev = fileEntriesByName[fname]
        local prevPid = prev.pack.packId
        local reserved = reservedExistingBudget[fname] or 0
        local res = parsedByName[fname]

        if res and res.ok then
            local newPid = res.pack.packId
            if newPid == prevPid then
                if claimedOwners[prevPid] then
                    hadError = true
                    usedSymbols = usedSymbols - reserved
                    addDiagnostic(
                        runtimeDiagnostics,
                        "error",
                        "PACK_ID_CONFLICT",
                        fname,
                        prevPid,
                        "packId '" .. prevPid .. "' conflicts with '" .. tostring(claimedOwners[prevPid]) .. "'"
                    )
                else
                    local delta = res.pack.symbolCount - reserved
                    if usedSymbols + delta > Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET then
                        -- Oversized update rejected: keep prev within its already-reserved budget!
                        hadError = true
                        addDiagnostic(
                            runtimeDiagnostics,
                            "error",
                            "TOTAL_BUDGET_EXCEEDED",
                            fname,
                            prevPid,
                            "updated pack exceeds total symbol budget; preserving last-good snapshot"
                        )
                        claimedOwners[prevPid] = fname
                        candidateFiles[fname] = prev
                    else
                        claimedOwners[prevPid] = fname
                        candidateFiles[fname] = {
                            pack = res.pack,
                            source = "file",
                            sourceId = fname,
                        }
                        usedSymbols = usedSymbols + delta
                    end
                end
            else
                -- Existing file changed packId: release its old reservation and evaluate in newcomer phase
                usedSymbols = usedSymbols - reserved
                deferredNewcomers[#deferredNewcomers + 1] = fname
            end
        else
            -- Parse/validation failed for existing file: keep last-good snapshot within reserved budget!
            hadError = true
            addDiagnostic(
                runtimeDiagnostics,
                "error",
                (res and res.code) or "LOAD_FAILED",
                fname,
                prevPid,
                (res and res.reason) or "failed to reload pack file"
            )
            if not claimedOwners[prevPid] then
                claimedOwners[prevPid] = fname
                candidateFiles[fname] = prev
            else
                usedSymbols = usedSymbols - reserved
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

local function guardStateWriteAllowed(opts)
    ensureStatesLoaded(true)
    if statesLoadStatus == "io_error" then
        return false, "refusing to overwrite pack_states.json while previous state load failed (io_error)"
    end
    if statesLoadStatus == "corrupted" and not (opts and opts.forceOverwrite == true) then
        return false, "refusing to silently overwrite corrupted pack_states.json (pass forceOverwrite=true to reset)"
    end
    return true, nil
end

function PackManager.setPackEnabled(packId, enabled, opts)
    local canWrite, guardErr = guardStateWriteAllowed(opts)
    if not canWrite then
        addDiagnostic(runtimeDiagnostics, "warning", "STATES_WRITE_BLOCKED", "pack_states.json", tostring(packId), guardErr)
        return false, guardErr
    end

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
    statesLoadStatus = "ok"
    stateDiagnostics = {}
    notifyDirty()
    return true, nil
end

function PackManager.setRegionEnabled(packId, regionId, enabled, opts)
    local canWrite, guardErr = guardStateWriteAllowed(opts)
    if not canWrite then
        addDiagnostic(runtimeDiagnostics, "warning", "STATES_WRITE_BLOCKED", "pack_states.json", tostring(packId), guardErr)
        return false, guardErr
    end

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
    statesLoadStatus = "ok"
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
