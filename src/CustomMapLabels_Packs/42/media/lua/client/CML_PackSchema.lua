-- CustomMapLabels P1a -- Vector Label Pack Schema v1 Validator & Normalizer
-- Pure ASCII source code. Strictly validates decoded JSON pack tables before runtime adoption.

local Json = require("CML_Json")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Schema = {}

Schema.SUPPORTED_VERSION = 1

Schema.LIMITS = {
    MAX_FILE_CHARS = 1048576,
    MAX_GUIDE_CHARS = 4194304,
    MAX_TOTAL_INPUT_CHARS = 4194304,
    MAX_PACK_FILES = 64,
    MAX_JSON_DEPTH = 32,
    MAX_SYMBOLS_PER_PACK = 2000,
    MAX_REGIONS_PER_PACK = 128,
    MAX_REQUIRED_ICON_MODS = 32,
    MAX_SYMBOL_IDS_PER_ICON_MOD = 256,
    MAX_TEXT_LENGTH = 512,
    MAX_NAME_LENGTH = 128,
    MAX_ID_LENGTH = 64,
    MAX_TOTAL_SYMBOLS_BUDGET = 10000,
}

local HUGE = math.huge or (1 / 0)

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= HUGE and n ~= -HUGE
end

local function isNullOrNil(v)
    return v == nil or v == Json.null
end

local function isValidId(s)
    if type(s) ~= "string" then
        return false
    end
    if #s == 0 or #s > Schema.LIMITS.MAX_ID_LENGTH then
        return false
    end
    if s:find("%.%.", 1, false) then
        return false
    end
    -- Explicit ASCII range (Kahlua2 %w matches non-ASCII Java letters)
    return s:find("^[A-Za-z0-9_%.%-]+$") ~= nil
end

local function isValidDecimalWorkshopId(s)
    if s == "" then
        return true
    end
    if type(s) ~= "string" or #s > 32 then
        return false
    end
    -- Explicit ASCII digits (Kahlua2 %d matches non-ASCII Java digits)
    return s:find("^[0-9]+$") ~= nil
end

local function validateLocalizedName(raw, path)
    if type(raw) == "string" then
        if #raw == 0 or #raw > Schema.LIMITS.MAX_NAME_LENGTH then
            return nil, path .. " must be a non-empty string (<= " .. tostring(Schema.LIMITS.MAX_NAME_LENGTH) .. " chars)"
        end
        return { en = raw, cn = raw }, nil
    end

    if type(raw) ~= "table" or raw == Json.null or Json.getContainerType(raw) == "array" then
        return nil, path .. " must be a string or {en, cn} object"
    end

    local en = nil
    if not isNullOrNil(raw.en) then
        en = raw.en
    end
    local cn = nil
    if not isNullOrNil(raw.cn) then
        cn = raw.cn
    end

    if en ~= nil and (type(en) ~= "string" or #en == 0 or #en > Schema.LIMITS.MAX_NAME_LENGTH) then
        return nil, path .. ".en must be a non-empty string (<= " .. tostring(Schema.LIMITS.MAX_NAME_LENGTH) .. " chars)"
    end
    if cn ~= nil and (type(cn) ~= "string" or #cn == 0 or #cn > Schema.LIMITS.MAX_NAME_LENGTH) then
        return nil, path .. ".cn must be a non-empty string (<= " .. tostring(Schema.LIMITS.MAX_NAME_LENGTH) .. " chars)"
    end
    if not en and not cn then
        return nil, path .. " must provide at least one of 'en' or 'cn'"
    end

    return {
        en = en or cn,
        cn = cn or en,
    }, nil
end

local function isArrayLike(tbl)
    if type(tbl) ~= "table" or tbl == Json.null then
        return false, 0
    end
    -- Reject JSON objects (including empty "{}") masquerading as arrays
    if Json.getContainerType(tbl) == "object" then
        return false, 0
    end
    local count = 0
    local maxIdx = 0
    for k, _ in pairs(tbl) do
        if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
            return false, 0
        end
        count = count + 1
        if k > maxIdx then
            maxIdx = k
        end
    end
    if maxIdx ~= count then
        return false, 0
    end
    return true, count
end

local function validateRequiredIconMods(raw)
    if isNullOrNil(raw) then
        return {}, nil
    end
    local okArr, count = isArrayLike(raw)
    if not okArr then
        return nil, "requiredIconMods must be an array"
    end
    if count > Schema.LIMITS.MAX_REQUIRED_ICON_MODS then
        return nil, "requiredIconMods count exceeds limit (" .. tostring(count) .. " > " .. tostring(Schema.LIMITS.MAX_REQUIRED_ICON_MODS) .. ")"
    end
    local out = {}
    for i = 1, count do
        local item = raw[i]
        local basePath = "requiredIconMods[" .. tostring(i) .. "]"
        if type(item) ~= "table" or item == Json.null or Json.getContainerType(item) == "array" then
            return nil, basePath .. " must be an object"
        end
        if type(item.modId) ~= "string" then
            return nil, basePath .. ".modId must be a non-empty string"
        end
        local cleanedModId = (item.modId:gsub("^\\+", ""))
        if #cleanedModId == 0 or #cleanedModId > Schema.LIMITS.MAX_NAME_LENGTH then
            return nil, basePath .. ".modId must be a non-empty string after trimming leading slashes"
        end
        local wid = ""
        if not isNullOrNil(item.workshopId) then
            if type(item.workshopId) ~= "string" or not isValidDecimalWorkshopId(item.workshopId) then
                return nil, basePath .. ".workshopId must be a decimal string"
            end
            wid = item.workshopId
        end
        local modName = cleanedModId
        if not isNullOrNil(item.name) then
            if type(item.name) ~= "string" or #item.name > Schema.LIMITS.MAX_NAME_LENGTH then
                return nil, basePath .. ".name must be a string (<= " .. tostring(Schema.LIMITS.MAX_NAME_LENGTH) .. " chars)"
            end
            modName = item.name
        end
        local symIds = {}
        if not isNullOrNil(item.symbolIds) then
            local okSym, symCount = isArrayLike(item.symbolIds)
            if not okSym then
                return nil, basePath .. ".symbolIds must be an array"
            end
            if symCount > Schema.LIMITS.MAX_SYMBOL_IDS_PER_ICON_MOD then
                return nil, basePath .. ".symbolIds count exceeds limit (" .. tostring(symCount) .. " > " .. tostring(Schema.LIMITS.MAX_SYMBOL_IDS_PER_ICON_MOD) .. ")"
            end
            for j = 1, symCount do
                local sid = item.symbolIds[j]
                if type(sid) ~= "string" or #sid == 0 or #sid > Schema.LIMITS.MAX_NAME_LENGTH then
                    return nil, basePath .. ".symbolIds[" .. tostring(j) .. "] must be a non-empty string"
                end
                symIds[j] = sid
            end
        end
        out[i] = {
            modId = cleanedModId,
            workshopId = wid,
            name = modName,
            symbolIds = symIds,
        }
    end
    return out, nil
end

local function validateScope(raw, path)
    if type(raw) ~= "table" or raw == Json.null or Json.getContainerType(raw) == "array" then
        return nil, path .. " must be an object"
    end
    local stype = raw.type
    if stype ~= "vanilla" and stype ~= "mod" and stype ~= "global" then
        return nil, path .. ".type must be 'vanilla', 'mod' or 'global'"
    end

    local modIds = {}
    if not isNullOrNil(raw.modIds) then
        local okArr, count = isArrayLike(raw.modIds)
        if not okArr then
            return nil, path .. ".modIds must be an array"
        end
        for i = 1, count do
            local mid = raw.modIds[i]
            if type(mid) ~= "string" then
                return nil, path .. ".modIds[" .. tostring(i) .. "] must be a non-empty string"
            end
            local cleaned = (mid:gsub("^\\+", ""))
            if #cleaned == 0 or #cleaned > Schema.LIMITS.MAX_NAME_LENGTH then
                return nil, path .. ".modIds[" .. tostring(i) .. "] must be a non-empty string after trimming leading slashes"
            end
            modIds[i] = cleaned
        end
    end

    if stype == "mod" and #modIds == 0 then
        return nil, path .. ".modIds must be non-empty when scope.type is 'mod'"
    end

    local wid = ""
    if not isNullOrNil(raw.workshopId) then
        if type(raw.workshopId) ~= "string" or not isValidDecimalWorkshopId(raw.workshopId) then
            return nil, path .. ".workshopId must be a decimal string"
        end
        wid = raw.workshopId
    end

    if stype == "global" and (#modIds > 0 or wid ~= "") then
        return nil, path .. " cannot bind global regions to modIds or workshopId"
    end
    local center = nil
    if not isNullOrNil(raw.center) then
        if type(raw.center) ~= "table" or raw.center == Json.null then
            return nil, path .. ".center must be an object"
        end
        if not isFinite(raw.center.x) or not isFinite(raw.center.y) then
            return nil, path .. ".center.x and .y must be finite numbers"
        end
        center = { x = raw.center.x, y = raw.center.y }
    end

    return {
        type = stype,
        modIds = modIds,
        workshopId = wid,
        center = center,
    }, nil
end

local function validateColorChannel(v, path, defaultVal)
    if isNullOrNil(v) then
        return defaultVal, nil
    end
    if not isFinite(v) or v < 0 or v > 1 then
        return nil, path .. " must be a finite number in [0, 1]"
    end
    return v, nil
end

local function validateSymbol(raw, path, packId, regionId)
    if type(raw) ~= "table" or raw == Json.null then
        return nil, path .. " must be an object"
    end

    if not isValidId(raw.id) then
        return nil, path .. ".id must be a valid ASCII identifier (1.." .. tostring(Schema.LIMITS.MAX_ID_LENGTH) .. " chars)"
    end

    local kind = raw.kind
    if kind ~= "text" and kind ~= "texture" then
        return nil, path .. ".kind must be 'text' or 'texture'"
    end

    if not isFinite(raw.x) or raw.x < -1000000 or raw.x > 1000000 then
        return nil, path .. ".x must be a finite coordinate in [-1000000, 1000000]"
    end
    if not isFinite(raw.y) or raw.y < -1000000 or raw.y > 1000000 then
        return nil, path .. ".y must be a finite coordinate in [-1000000, 1000000]"
    end

    local textVal = nil
    local layerID = nil
    local symbolId = nil

    if kind == "text" then
        if type(raw.text) ~= "string" or #raw.text == 0 or #raw.text > Schema.LIMITS.MAX_TEXT_LENGTH then
            return nil, path .. ".text must be a non-empty string (<= " .. tostring(Schema.LIMITS.MAX_TEXT_LENGTH) .. " chars)"
        end
        textVal = raw.text
        if isNullOrNil(raw.layerID) then
            layerID = "text-note"
        elseif type(raw.layerID) == "string" and #raw.layerID > 0 and #raw.layerID <= Schema.LIMITS.MAX_ID_LENGTH then
            layerID = raw.layerID
        else
            return nil, path .. ".layerID must be a non-empty string (<= " .. tostring(Schema.LIMITS.MAX_ID_LENGTH) .. " chars)"
        end
    else
        if type(raw.symbolId) ~= "string" or #raw.symbolId == 0 or #raw.symbolId > Schema.LIMITS.MAX_NAME_LENGTH then
            return nil, path .. ".symbolId must be a non-empty string"
        end
        symbolId = raw.symbolId
    end

    local scale = 1.0
    if not isNullOrNil(raw.scale) then
        if not isFinite(raw.scale) or raw.scale <= 0 or raw.scale > 50 then
            return nil, path .. ".scale must be a finite number in (0, 50]"
        end
        scale = raw.scale
    end

    local rotation = 0.0
    if not isNullOrNil(raw.rotation) then
        if not isFinite(raw.rotation) or raw.rotation < -360 or raw.rotation > 360 then
            return nil, path .. ".rotation must be a finite number in [-360, 360]"
        end
        rotation = raw.rotation
    end

    local anchorX = 0.5
    if not isNullOrNil(raw.anchorX) then
        if not isFinite(raw.anchorX) or raw.anchorX < 0 or raw.anchorX > 1 then
            return nil, path .. ".anchorX must be in [0, 1]"
        end
        anchorX = raw.anchorX
    end

    local anchorY = 0.5
    if not isNullOrNil(raw.anchorY) then
        if not isFinite(raw.anchorY) or raw.anchorY < 0 or raw.anchorY > 1 then
            return nil, path .. ".anchorY must be in [0, 1]"
        end
        anchorY = raw.anchorY
    end

    local matchPerspective = false
    if not isNullOrNil(raw.matchPerspective) then
        if type(raw.matchPerspective) ~= "boolean" then
            return nil, path .. ".matchPerspective must be a boolean"
        end
        matchPerspective = raw.matchPerspective
    end

    local applyZoom = true
    if not isNullOrNil(raw.applyZoom) then
        if type(raw.applyZoom) ~= "boolean" then
            return nil, path .. ".applyZoom must be a boolean"
        end
        applyZoom = raw.applyZoom
    end

    local minZoom = 0.0
    if not isNullOrNil(raw.minZoom) then
        if not isFinite(raw.minZoom) or raw.minZoom < 0 or raw.minZoom > 24 then
            return nil, path .. ".minZoom must be in [0, 24]"
        end
        minZoom = raw.minZoom
    end

    local maxZoom = 24.0
    if not isNullOrNil(raw.maxZoom) then
        if not isFinite(raw.maxZoom) or raw.maxZoom < 0 or raw.maxZoom > 24 then
            return nil, path .. ".maxZoom must be in [0, 24]"
        end
        maxZoom = raw.maxZoom
    end

    if minZoom > maxZoom then
        return nil, path .. ".minZoom (" .. tostring(minZoom) .. ") must be <= maxZoom (" .. tostring(maxZoom) .. ")"
    end

    local hasColor = (not isNullOrNil(raw.r)) or (not isNullOrNil(raw.g)) or (not isNullOrNil(raw.b)) or (not isNullOrNil(raw.a))
    local r, errR = validateColorChannel(raw.r, path .. ".r", 0.0)
    if errR then return nil, errR end
    local g, errG = validateColorChannel(raw.g, path .. ".g", 0.0)
    if errG then return nil, errG end
    local b, errB = validateColorChannel(raw.b, path .. ".b", 0.0)
    if errB then return nil, errB end
    local a, errA = validateColorChannel(raw.a, path .. ".a", 1.0)
    if errA then return nil, errA end

    return {
        id = raw.id,
        uid = packId .. "/" .. regionId .. "/" .. raw.id,
        kind = kind,
        text = textVal,
        layerID = layerID,
        symbolId = symbolId,
        x = raw.x,
        y = raw.y,
        r = r,
        g = g,
        b = b,
        a = a,
        hasColor = hasColor,
        scale = scale,
        rotation = rotation,
        anchorX = anchorX,
        anchorY = anchorY,
        matchPerspective = matchPerspective,
        applyZoom = applyZoom,
        minZoom = minZoom,
        maxZoom = maxZoom,
    }, nil
end

function Schema.validatePack(raw)
    if type(raw) ~= "table" or raw == Json.null then
        return nil, "pack root must be a JSON object"
    end

    if type(raw.schemaVersion) ~= "number" or raw.schemaVersion ~= Schema.SUPPORTED_VERSION or math.floor(raw.schemaVersion) ~= raw.schemaVersion then
        return nil, "schemaVersion must be integer " .. tostring(Schema.SUPPORTED_VERSION)
    end

    if not isValidId(raw.packId) then
        return nil, "packId must be a valid ASCII identifier (1.." .. tostring(Schema.LIMITS.MAX_ID_LENGTH) .. " chars)"
    end
    local packId = raw.packId

    local name, errName = validateLocalizedName(raw.name, "name")
    if not name then
        return nil, errName
    end

    local author = ""
    if not isNullOrNil(raw.author) then
        if type(raw.author) ~= "string" or #raw.author > Schema.LIMITS.MAX_NAME_LENGTH then
            return nil, "author must be a string (<= " .. tostring(Schema.LIMITS.MAX_NAME_LENGTH) .. " chars)"
        end
        author = raw.author
    end

    local version = "1.0.0"
    if not isNullOrNil(raw.version) then
        if type(raw.version) ~= "string" or #raw.version == 0 or #raw.version > Schema.LIMITS.MAX_ID_LENGTH then
            return nil, "version must be a non-empty string (<= " .. tostring(Schema.LIMITS.MAX_ID_LENGTH) .. " chars)"
        end
        version = raw.version
    end

    local defaultEnabled = false
    if not isNullOrNil(raw.defaultEnabled) then
        if type(raw.defaultEnabled) ~= "boolean" then
            return nil, "defaultEnabled must be a boolean"
        end
        defaultEnabled = raw.defaultEnabled
    end

    local requiredIconMods, errIcons = validateRequiredIconMods(raw.requiredIconMods)
    if not requiredIconMods then
        return nil, errIcons
    end

    local okRegions, regionCount = isArrayLike(raw.regions)
    if not okRegions or regionCount == 0 then
        return nil, "regions must be a non-empty array"
    end
    if regionCount > Schema.LIMITS.MAX_REGIONS_PER_PACK then
        return nil, "regions count exceeds limit (" .. tostring(regionCount) .. " > " .. tostring(Schema.LIMITS.MAX_REGIONS_PER_PACK) .. ")"
    end

    local regions = {}
    local regionsById = {}
    local totalSymbols = 0

    for i = 1, regionCount do
        local rawReg = raw.regions[i]
        local regPath = "regions[" .. tostring(i) .. "]"
        if type(rawReg) ~= "table" or rawReg == Json.null then
            return nil, regPath .. " must be an object"
        end

        if not isValidId(rawReg.id) then
            return nil, regPath .. ".id must be a valid ASCII identifier"
        end
        if regionsById[rawReg.id] then
            return nil, "duplicate region id '" .. rawReg.id .. "' in pack '" .. packId .. "'"
        end

        local regName, errRegName = validateLocalizedName(rawReg.name, regPath .. ".name")
        if not regName then
            return nil, errRegName
        end

        local regDefaultEnabled = false
        if not isNullOrNil(rawReg.defaultEnabled) then
            if type(rawReg.defaultEnabled) ~= "boolean" then
                return nil, regPath .. ".defaultEnabled must be a boolean"
            end
            regDefaultEnabled = rawReg.defaultEnabled
        end

        local scope, errScope = validateScope(rawReg.scope, regPath .. ".scope")
        if not scope then
            return nil, errScope
        end

        local okSyms, symCount = isArrayLike(rawReg.symbols)
        if not okSyms then
            return nil, regPath .. ".symbols must be an array"
        end

        totalSymbols = totalSymbols + symCount
        if totalSymbols > Schema.LIMITS.MAX_SYMBOLS_PER_PACK then
            return nil, "pack symbol count exceeds limit (" .. tostring(totalSymbols) .. " > " .. tostring(Schema.LIMITS.MAX_SYMBOLS_PER_PACK) .. ")"
        end

        local symbols = {}
        local seenSymIds = {}
        for j = 1, symCount do
            local symPath = regPath .. ".symbols[" .. tostring(j) .. "]"
            local sym, errSym = validateSymbol(rawReg.symbols[j], symPath, packId, rawReg.id)
            if not sym then
                return nil, errSym
            end
            if seenSymIds[sym.id] then
                return nil, "duplicate symbol id '" .. sym.id .. "' in region '" .. rawReg.id .. "'"
            end
            seenSymIds[sym.id] = true
            symbols[j] = sym
        end

        local normalizedRegion = {
            id = rawReg.id,
            name = regName,
            defaultEnabled = regDefaultEnabled,
            scope = scope,
            symbols = symbols,
            symbolCount = symCount,
        }
        regions[i] = normalizedRegion
        regionsById[rawReg.id] = normalizedRegion
    end

    return {
        schemaVersion = Schema.SUPPORTED_VERSION,
        packId = packId,
        name = name,
        author = author,
        version = version,
        defaultEnabled = defaultEnabled,
        requiredIconMods = requiredIconMods,
        regions = regions,
        regionsById = regionsById,
        symbolCount = totalSymbols,
    }, nil
end

CML.PackSchema = Schema
return Schema
