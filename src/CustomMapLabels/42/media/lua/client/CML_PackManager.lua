-- CustomMapLabels P1a -- Vector Label Pack Manager
-- Manages file-sourced external packs and API-registered packs separately,
-- performs atomic candidate-snapshot reloads, enforces default-off for external packs,
-- persists user enable/disable states, and collects active symbols safely.
-- Pure ASCII source code.

local Json = require("CML_Json")
local Schema = require("CML_PackSchema")
local Storage = require("CML_Storage")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local PackManager = {}

local fileEntriesByName = {} -- filename -> { pack = normalizedPack, source = "file", sourceId = filename }
local apiEntriesById = {}    -- packId -> { pack = normalizedPack, source = "api", sourceId = tag }
local mergedById = {}        -- packId -> entry
local orderedPackIds = {}    -- sorted list of packId
local states = {}            -- packId -> { enabled = bool, regions = { [regionId] = bool } }
local statesLoaded = false
local diagnostics = {}       -- array of { level, code, source, packId, message }

local function notifyDirty()
    if CML.markDirty then
        CML.markDirty(false)
    end
end

local function trimLeadingSlash(modId)
    if type(modId) ~= "string" then
        return ""
    end
    return (modId:gsub("^\\+", ""))
end

local function normalizeModId(modId)
    if type(modId) ~= "string" then
        return ""
    end
    return modId:gsub("[^%w]", ""):lower()
end

local function addDiagnostic(level, code, source, packId, message)
    table.insert(diagnostics, {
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
        addDiagnostic("warning", "STATES_LOAD_ERROR", "pack_states.json", "", err)
    end
end

local function rebuildMergedIndex()
    mergedById = {}
    orderedPackIds = {}

    -- API-registered packs take established ownership first
    local apiIds = {}
    for pid, _ in pairs(apiEntriesById) do
        table.insert(apiIds, pid)
    end
    table.sort(apiIds)

    local totalBudget = 0
    for _, pid in ipairs(apiIds) do
        local entry = apiEntriesById[pid]
        if totalBudget + entry.pack.symbolCount <= Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET then
            mergedById[pid] = entry
            table.insert(orderedPackIds, pid)
            totalBudget = totalBudget + entry.pack.symbolCount
        else
            addDiagnostic(
                "error",
                "TOTAL_BUDGET_EXCEEDED",
                entry.sourceId,
                pid,
                "total symbol budget exceeded (" .. tostring(Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET) .. ")"
            )
        end
    end

    -- Then file packs in deterministic filename order
    local filenames = {}
    for fname, _ in pairs(fileEntriesByName) do
        table.insert(filenames, fname)
    end
    table.sort(filenames)

    for _, fname in ipairs(filenames) do
        local entry = fileEntriesByName[fname]
        local pid = entry.pack.packId
        if mergedById[pid] then
            addDiagnostic(
                "error",
                "PACK_ID_CONFLICT",
                fname,
                pid,
                "packId '" .. pid .. "' conflicts with existing source '" .. tostring(mergedById[pid].sourceId) .. "'"
            )
        elseif totalBudget + entry.pack.symbolCount > Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET then
            addDiagnostic(
                "error",
                "TOTAL_BUDGET_EXCEEDED",
                fname,
                pid,
                "total symbol budget exceeded (" .. tostring(Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET) .. ")"
            )
        else
            mergedById[pid] = entry
            table.insert(orderedPackIds, pid)
            totalBudget = totalBudget + entry.pack.symbolCount
        end
    end

    table.sort(orderedPackIds)
end

function PackManager.reset()
    fileEntriesByName = {}
    apiEntriesById = {}
    mergedById = {}
    orderedPackIds = {}
    states = {}
    statesLoaded = false
    diagnostics = {}
end

function PackManager.getDiagnostics()
    local copy = {}
    for i = 1, #diagnostics do
        local d = diagnostics[i]
        copy[i] = {
            level = d.level,
            code = d.code,
            source = d.source,
            packId = d.packId,
            message = d.message,
        }
    end
    return copy
end

function PackManager.clearDiagnostics()
    diagnostics = {}
end

function PackManager.registerPack(rawPack, sourceTag)
    ensureStatesLoaded()
    local src = (type(sourceTag) == "string" and sourceTag ~= "") and sourceTag or "api"

    local normalized, err = Schema.validatePack(rawPack)
    if not normalized then
        addDiagnostic("error", "SCHEMA_INVALID", src, "", err)
        return false, err
    end

    local pid = normalized.packId

    -- Reject cross-source conflict with an already loaded file pack
    for fname, fEntry in pairs(fileEntriesByName) do
        if fEntry.pack.packId == pid then
            local msg = "packId '" .. pid .. "' already owned by file '" .. fname .. "'"
            addDiagnostic("error", "PACK_ID_CONFLICT", src, pid, msg)
            return false, msg
        end
    end

    -- Reject duplicate API registration from a different source tag
    local existingApi = apiEntriesById[pid]
    if existingApi and existingApi.sourceId ~= src then
        local msg = "packId '" .. pid .. "' already registered by '" .. existingApi.sourceId .. "'"
        addDiagnostic("error", "PACK_ID_CONFLICT", src, pid, msg)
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

function PackManager.reload()
    ensureStatesLoaded()
    diagnostics = {}

    local filenames, listErr = Storage.listPacks()
    if not filenames then
        -- Directory scan failed: preserve entire previous file snapshot
        addDiagnostic("error", "SCAN_FAILED", "storage", "", listErr or "directory scan failed")
        rebuildMergedIndex()
        return false, listErr
    end

    local candidateFiles = {}
    local claimedPackIds = {}

    -- Reserve API-owned packIds so file packs cannot hijack them
    for pid, aEntry in pairs(apiEntriesById) do
        claimedPackIds[pid] = aEntry.sourceId
    end

    local hadFileError = false
    for _, fname in ipairs(filenames) do
        local rawText, readErr = Storage.readPack(fname)
        local validPack = nil
        local failCode = nil
        local failReason = nil

        if not rawText then
            failCode = "READ_FAILED"
            failReason = readErr
        else
            local decoded, decErr = Json.decode(rawText, {
                maxDepth = Schema.LIMITS.MAX_JSON_DEPTH,
                maxLength = Schema.LIMITS.MAX_FILE_CHARS,
            })
            if not decoded then
                failCode = "JSON_INVALID"
                failReason = decErr
            else
                local normalized, valErr = Schema.validatePack(decoded)
                if not normalized then
                    failCode = "SCHEMA_INVALID"
                    failReason = valErr
                else
                    validPack = normalized
                end
            end
        end

        if validPack then
            local pid = validPack.packId
            if claimedPackIds[pid] then
                hadFileError = true
                addDiagnostic(
                    "error",
                    "PACK_ID_CONFLICT",
                    fname,
                    pid,
                    "packId '" .. pid .. "' conflicts with '" .. tostring(claimedPackIds[pid]) .. "'"
                )
            else
                claimedPackIds[pid] = fname
                candidateFiles[fname] = {
                    pack = validPack,
                    source = "file",
                    sourceId = fname,
                }
            end
        else
            hadFileError = true
            local prev = fileEntriesByName[fname]
            addDiagnostic("error", failCode or "LOAD_FAILED", fname, prev and prev.pack.packId or "", failReason)
            -- Preserve last-good snapshot for this same file if no conflict
            if prev and not claimedPackIds[prev.pack.packId] then
                claimedPackIds[prev.pack.packId] = fname
                candidateFiles[fname] = prev
            end
        end
    end

    -- Atomically commit candidate snapshot (deleted files are naturally dropped)
    fileEntriesByName = candidateFiles
    rebuildMergedIndex()
    notifyDirty()
    return not hadFileError, hadFileError and "one or more pack files failed validation" or nil
end

function PackManager.getPacks()
    ensureStatesLoaded()
    local list = {}
    for i = 1, #orderedPackIds do
        local pid = orderedPackIds[i]
        local entry = mergedById[pid]
        if entry then
            table.insert(list, {
                packId = pid,
                source = entry.source,
                sourceId = entry.sourceId,
                enabled = PackManager.isPackEnabled(pid),
                pack = entry.pack,
            })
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
    return entry.pack, entry.source, entry.sourceId
end

function PackManager.isPackEnabled(packId)
    ensureStatesLoaded()
    local entry = mergedById[packId]
    if not entry then
        return false
    end
    local st = states[packId]
    if st ~= nil and type(st.enabled) == "boolean" then
        return st.enabled
    end
    -- External file packs MUST default to disabled on first import regardless of author flag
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
    if st and type(st.regions) == "table" and type(st.regions[regionId]) == "boolean" then
        return st.regions[regionId]
    end
    -- External file packs force regions off until explicitly enabled by user
    if entry.source == "file" then
        return false
    end
    return reg.defaultEnabled == true
end

function PackManager.setPackEnabled(packId, enabled)
    ensureStatesLoaded()
    if type(packId) ~= "string" or not mergedById[packId] then
        return false, "unknown packId: " .. tostring(packId)
    end
    local flag = enabled == true
    states[packId] = states[packId] or { enabled = flag, regions = {} }
    states[packId].enabled = flag
    local ok, err = Storage.saveStates(states)
    if not ok then
        addDiagnostic("warning", "STATES_SAVE_ERROR", "pack_states.json", packId, err)
    end
    notifyDirty()
    return ok, err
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
    local flag = enabled == true
    local currentPackEnabled = PackManager.isPackEnabled(packId)
    states[packId] = states[packId] or { enabled = currentPackEnabled, regions = {} }
    states[packId].regions = states[packId].regions or {}
    states[packId].regions[regionId] = flag
    local ok, err = Storage.saveStates(states)
    if not ok then
        addDiagnostic("warning", "STATES_SAVE_ERROR", "pack_states.json", packId, err)
    end
    notifyDirty()
    return ok, err
end

-- Build a safe activated-mod lookup index with unambiguous normalized matching.
-- Accepts either:
--   1) Pre-built index { exact = { [id]=true }, normalized = { [norm]=true }, normalizedCount = { [norm]=n } }
--   2) Array of activated modId strings
local function prepareActivatedIndex(activatedInput)
    if type(activatedInput) ~= "table" then
        return { exact = {}, normalized = {}, normalizedCount = {} }
    end
    if type(activatedInput.exact) == "table" then
        return activatedInput
    end

    local exact = {}
    local normalized = {}
    local normalizedCount = {}
    for _, rawId in ipairs(activatedInput) do
        if type(rawId) == "string" and rawId ~= "" then
            local trimmed = trimLeadingSlash(rawId)
            exact[rawId] = true
            exact[trimmed] = true
            local norm = normalizeModId(trimmed)
            if norm ~= "" then
                normalized[norm] = true
                normalizedCount[norm] = (normalizedCount[norm] or 0) + 1
            end
        end
    end
    return {
        exact = exact,
        normalized = normalized,
        normalizedCount = normalizedCount,
    }
end

local function isScopeActive(scope, index)
    if scope.type == "vanilla" then
        return true
    end
    if scope.type ~= "mod" then
        return false
    end
    -- Strict priority: exact -> trimmed leading slash -> unambiguous normalized match.
    -- WorkshopId is metadata/diagnostics only (not blindly matched due to multi-mod Workshop items).
    for _, rawModId in ipairs(scope.modIds) do
        local trimmed = trimLeadingSlash(rawModId)
        if index.exact[rawModId] or index.exact[trimmed] then
            return true
        end
    end
    for _, rawModId in ipairs(scope.modIds) do
        local norm = normalizeModId(trimLeadingSlash(rawModId))
        if norm ~= "" and index.normalized[norm] then
            local cnt = index.normalizedCount and index.normalizedCount[norm] or 1
            if cnt == 1 then
                return true
            end
        end
    end
    return false
end

function PackManager.collectActiveSymbols(activatedInput)
    ensureStatesLoaded()
    local index = prepareActivatedIndex(activatedInput)
    local active = {}

    for i = 1, #orderedPackIds do
        local pid = orderedPackIds[i]
        if PackManager.isPackEnabled(pid) then
            local entry = mergedById[pid]
            if entry then
                for _, region in ipairs(entry.pack.regions) do
                    if PackManager.isRegionEnabled(pid, region.id) and isScopeActive(region.scope, index) then
                        for _, sym in ipairs(region.symbols) do
                            table.insert(active, {
                                packId = pid,
                                regionId = region.id,
                                uid = sym.uid,
                                symbol = sym,
                            })
                        end
                    end
                end
            end
        end
    end

    return active
end

-- Public API facade
CML.PackManager = PackManager
CML.registerPack = PackManager.registerPack
CML.reloadPacks = PackManager.reload

return PackManager
