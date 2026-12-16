-- CustomMapLabels P1a.1 -- Shared Activated Mod Index
-- Unified between CML_Engine and CML_PackManager so exact, slash-trimmed,
-- and unambiguous ASCII-normalized matching follow one identical contract.
-- Pure ASCII source code.

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local ModIndex = {}

function ModIndex.trimLeadingSlash(modId)
    if type(modId) ~= "string" then
        return ""
    end
    return (modId:gsub("^\\+", ""))
end

function ModIndex.normalizeModId(modId)
    if type(modId) ~= "string" then
        return ""
    end
    -- Explicit ASCII class (Kahlua2 %w matches non-ASCII Java letters)
    return modId:gsub("[^A-Za-z0-9]", ""):lower()
end

local function addModId(index, seenTrimmed, rawId)
    if type(rawId) ~= "string" or rawId == "" then
        return
    end
    local trimmed = ModIndex.trimLeadingSlash(rawId)
    if trimmed == "" then
        return
    end
    index.exact[rawId] = true
    index.trimmed[trimmed] = true
    if not seenTrimmed[trimmed] then
        seenTrimmed[trimmed] = true
        local norm = ModIndex.normalizeModId(trimmed)
        if norm ~= "" then
            index.normalized[norm] = true
            index.normalizedCount[norm] = (index.normalizedCount[norm] or 0) + 1
        end
    end
end

-- Build index from:
--   1) A PZ Java ArrayList (size() / get(i))
--   2) A Lua array of modId strings
--   3) nil (returns empty index)
function ModIndex.build(activatedList)
    local index = {
        exact = {},
        trimmed = {},
        normalized = {},
        normalizedCount = {},
        complete = true,
    }
    if activatedList == nil then
        return index
    end

    local seenTrimmed = {}
    local okProbe, isJavaList = pcall(function()
        return (type(activatedList) == "userdata" or type(activatedList) == "table")
            and activatedList.size ~= nil and activatedList.get ~= nil
    end)
    if not okProbe then
        index.complete = false
        return index
    end

    if isJavaList then
        local ok, count = pcall(function() return activatedList:size() end)
        if not ok or type(count) ~= "number" or count < 0 then
            index.complete = false
            return index
        end
        for i = 0, count - 1 do
            local okItem, rawId = pcall(function() return activatedList:get(i) end)
            if not okItem then
                index.complete = false
            else
                addModId(index, seenTrimmed, rawId)
            end
        end
        return index
    end

    if type(activatedList) == "table" then
        for i = 1, #activatedList do
            addModId(index, seenTrimmed, activatedList[i])
        end
    end
    return index
end

function ModIndex.buildFromGame()
    if type(getActivatedMods) ~= "function" then
        return ModIndex.build(nil)
    end
    local ok, activated = pcall(getActivatedMods)
    if not ok or not activated then
        return ModIndex.build(nil)
    end
    return ModIndex.build(activated)
end

-- Normalize either an already-built index table or a raw Lua/Java list of modIds.
function ModIndex.ensureIndex(input)
    if type(input) == "table" and type(input.exact) == "table" then
        return input
    end
    return ModIndex.build(input)
end

-- Strict matching priority:
--   1. Exact modId match
--   2. Leading-slash-trimmed match
--   3. Unambiguous ASCII-normalized match ONLY when index.normalizedCount is present and == 1
function ModIndex.isAnyActivated(candidateModIds, activatedInput)
    if type(candidateModIds) ~= "table" or activatedInput == nil then
        return false
    end
    local index = ModIndex.ensureIndex(activatedInput)
    local exact = index.exact
    local trimmedMap = index.trimmed
    local normalizedMap = index.normalized
    local normalizedCount = index.normalizedCount

    for _, rawId in ipairs(candidateModIds) do
        if type(rawId) == "string" and rawId ~= "" then
            if exact and exact[rawId] then
                return true
            end
            local trimmed = ModIndex.trimLeadingSlash(rawId)
            if trimmed ~= "" then
                if (exact and exact[trimmed]) or (trimmedMap and trimmedMap[trimmed]) then
                    return true
                end
            end
        end
    end

    -- Normalized fallback is DISABLED unless enumeration was complete AND normalizedCount is present
    if index.complete ~= false and type(normalizedMap) == "table" and type(normalizedCount) == "table" then
        for _, rawId in ipairs(candidateModIds) do
            if type(rawId) == "string" and rawId ~= "" then
                local trimmed = ModIndex.trimLeadingSlash(rawId)
                local norm = ModIndex.normalizeModId(trimmed)
                if norm ~= "" and normalizedMap[norm] and normalizedCount[norm] == 1 then
                    return true
                end
            end
        end
    end

    return false
end

CML.ModIndex = ModIndex
return ModIndex
