-- CustomMapLabels P1a.1 -- Storage Abstraction Layer
-- Prefers Build 42 `getModStorage()` (Zomboid/mod_storage/<lowercase_modId>/),
-- with automatic fallback to legacy `listFilesInZomboidLuaDirectory` / `getFileReader` / `getFileWriter`.
-- Propagates Java List enumeration failures loudly and verifies state writes via read-back.
-- Pure ASCII source code. Never constructs file paths from untrusted external packId values.

local Json = require("CML_Json")
local Schema = require("CML_PackSchema")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local Storage = {}

Storage.MOD_STORAGE_PACKS_DIR = "packs"
Storage.MOD_STORAGE_STATES_FILE = "pack_states.json"

Storage.LEGACY_PACKS_DIR = "CustomMapLabels_Packs/packs"
Storage.LEGACY_STATES_FILE = "CustomMapLabels_Packs/pack_states.json"

local customBackend = nil

function Storage.setBackend(backend)
    customBackend = backend
end

function Storage.resetBackend()
    customBackend = nil
end

local WIN_RESERVED_STEMS = {
    CON = true, PRN = true, AUX = true, NUL = true,
    COM1 = true, COM2 = true, COM3 = true, COM4 = true, COM5 = true,
    COM6 = true, COM7 = true, COM8 = true, COM9 = true,
    LPT1 = true, LPT2 = true, LPT3 = true, LPT4 = true, LPT5 = true,
    LPT6 = true, LPT7 = true, LPT8 = true, LPT9 = true,
}

function Storage.isSafePackFilename(filename)
    if type(filename) ~= "string" then
        return false
    end
    if #filename == 0 or #filename > 128 then
        return false
    end
    if filename:find("[/\\:]") or filename:find("%.%.", 1, false) then
        return false
    end
    if not filename:lower():find("%.json$") then
        return false
    end
    -- Guard Windows reserved device names (e.g. CON.json, NUL.json, COM1.json) (B1)
    local stem = filename:sub(1, #filename - 5):upper()
    local baseStem = stem:match("^([^%.]+)") or stem
    if WIN_RESERVED_STEMS[baseStem] then
        return false
    end
    return true
end

function Storage.normalizeNewlines(content)
    if type(content) ~= "string" then
        return ""
    end
    local s = content:gsub("\r\n", "\n"):gsub("\r", "\n")
    s = s:gsub("\n+$", "")
    return s
end

function Storage.sanitizePackFilename(packId, suffix)
    local base = type(packId) == "string" and packId or "pack"
    base = base:gsub("[^A-Za-z0-9_%-]", "_")
    base = base:gsub("^_+", ""):gsub("_+$", "")
    if base == "" then
        base = "pack"
    end
    if WIN_RESERVED_STEMS[base:upper()] then
        base = "pack_" .. base
    end
    local suf = (type(suffix) == "string" and suffix ~= "") and suffix or ""
    local maxBase = 110 - #suf
    if #base > maxBase then
        base = base:sub(1, maxBase)
    end
    local fname = base .. suf .. ".json"
    if not Storage.isSafePackFilename(fname) then
        return nil, "could not construct safe filename"
    end
    return fname, nil
end

-- Returns (items, nil) on success, or (nil, err) if enumeration fails at any point.
local function normalizeJavaOrLuaList(listObj)
    if listObj == nil then
        return {}, nil
    end

    local okProbe, hasJavaList = pcall(function()
        return (type(listObj) == "userdata" or type(listObj) == "table")
            and listObj.size ~= nil and listObj.get ~= nil
    end)
    if not okProbe then
        return nil, "failed to inspect directory list object: " .. tostring(hasJavaList)
    end

    if hasJavaList then
        local okSize, n = pcall(function()
            return listObj:size()
        end)
        if not okSize then
            return nil, "directory list size() failed: " .. tostring(n)
        end
        if type(n) ~= "number" or n < 0 or math.floor(n) ~= n then
            return nil, "directory list size() returned invalid count: " .. tostring(n)
        end

        local out = {}
        for i = 0, n - 1 do
            local okItem, item = pcall(function()
                return listObj:get(i)
            end)
            if not okItem then
                return nil, "directory list get(" .. tostring(i) .. ") failed: " .. tostring(item)
            end
            if type(item) ~= "string" then
                return nil, "directory list get(" .. tostring(i) .. ") returned non-string"
            end
            out[#out + 1] = item
        end
        return out, nil
    end

    if type(listObj) == "table" then
        local out = {}
        for i = 1, #listObj do
            if type(listObj[i]) ~= "string" then
                return nil, "directory list entry #" .. tostring(i) .. " is non-string"
            end
            out[#out + 1] = listObj[i]
        end
        return out, nil
    end

    return nil, "unsupported directory list type: " .. type(listObj)
end

local function readAllFromReader(reader, maxChars)
    if not reader then
        return nil, "file not found or reader is nil"
    end
    local limit = maxChars or Schema.LIMITS.MAX_FILE_CHARS
    local lines = {}
    local lineCount = 0
    local totalLen = 0
    local truncated = false

    local ok, err = pcall(function()
        while true do
            local line = reader:readLine()
            if line == nil then
                break
            end
            totalLen = totalLen + #line + 1
            if totalLen > limit then
                truncated = true
                break
            end
            lineCount = lineCount + 1
            lines[lineCount] = line
        end
    end)

    pcall(function()
        if reader.close then
            reader:close()
        end
    end)

    if not ok then
        return nil, "read error: " .. tostring(err)
    end
    if truncated then
        return nil, "file exceeds max size limit (" .. tostring(limit) .. " chars)"
    end
    return table.concat(lines, "\n"), nil
end

local function writeAllToWriter(writer, content)
    if not writer then
        return false, "failed to open file writer"
    end
    local ok, err = pcall(function()
        writer:write(content)
    end)
    local closeOk, closeErr = pcall(function()
        if writer.close then
            writer:close()
        end
    end)
    if not ok then
        return false, "write error: " .. tostring(err)
    end
    if not closeOk then
        return false, "close error: " .. tostring(closeErr)
    end
    return true, nil
end

local function resolveModStorage()
    if type(getModStorage) ~= "function" then
        return nil
    end
    local ok, ms = pcall(getModStorage)
    if ok and ms ~= nil then
        return ms
    end
    return nil
end

function Storage.getBackendKind()
    if customBackend then
        return customBackend.kind or "custom"
    end
    if resolveModStorage() then
        return "mod_storage"
    end
    if type(getFileReader) == "function" or type(listFilesInZomboidLuaDirectory) == "function" then
        return "legacy"
    end
    return "none"
end

local function extractPackFilenames(rawList)
    local items, enumErr = normalizeJavaOrLuaList(rawList)
    if not items then
        return nil, enumErr
    end
    local filtered = {}
    local seen = {}
    for _, name in ipairs(items) do
        if type(name) == "string" and not name:find("%.%.", 1, false) then
            local cleaned = name:gsub("^packs[/\\]", "")
            if Storage.isSafePackFilename(cleaned) and not seen[cleaned] then
                seen[cleaned] = true
                table.insert(filtered, cleaned)
            end
        end
    end
    table.sort(filtered)
    return filtered, nil
end

function Storage.listPacks()
    if customBackend then
        if type(customBackend.listPacks) ~= "function" then
            return nil, "storage backend does not support listPacks"
        end
        local ok, raw, err = pcall(customBackend.listPacks)
        if not ok then
            return nil, "listPacks failed: " .. tostring(raw)
        end
        if raw == nil then
            return nil, err or "listPacks returned nil"
        end
        return extractPackFilenames(raw)
    end

    local ms = resolveModStorage()
    if ms and ms.list then
        local ok, raw = pcall(function()
            return ms:list(Storage.MOD_STORAGE_PACKS_DIR)
        end)
        if not ok then
            return nil, "ModStorage:list failed: " .. tostring(raw)
        end
        if raw == nil then
            return {}, nil
        end
        return extractPackFilenames(raw)
    end

    if type(listFilesInZomboidLuaDirectory) == "function" then
        local ok, raw = pcall(listFilesInZomboidLuaDirectory, Storage.LEGACY_PACKS_DIR)
        if not ok then
            return nil, "listFilesInZomboidLuaDirectory failed: " .. tostring(raw)
        end
        if raw == nil then
            return {}, nil
        end
        return extractPackFilenames(raw)
    end

    return nil, "no directory listing API available"
end

function Storage.readPack(filename)
    if not Storage.isSafePackFilename(filename) then
        return nil, "unsafe pack filename: " .. tostring(filename)
    end

    if customBackend then
        if type(customBackend.readPack) ~= "function" then
            return nil, "storage backend does not support readPack"
        end
        local ok, content, err = pcall(customBackend.readPack, filename)
        if not ok then
            return nil, "readPack failed: " .. tostring(content)
        end
        if content == nil then
            return nil, err or ("pack file not found: " .. filename)
        end
        if type(content) ~= "string" then
            return nil, "readPack returned non-string"
        end
        if #content > Schema.LIMITS.MAX_FILE_CHARS then
            return nil, "file exceeds max size limit (" .. tostring(Schema.LIMITS.MAX_FILE_CHARS) .. " chars)"
        end
        return content, nil
    end

    local ms = resolveModStorage()
    if ms and ms.reader then
        local relPath = Storage.MOD_STORAGE_PACKS_DIR .. "/" .. filename
        local ok, reader = pcall(function()
            return ms:reader(relPath)
        end)
        if not ok then
            return nil, "ModStorage:reader failed: " .. tostring(reader)
        end
        return readAllFromReader(reader, Schema.LIMITS.MAX_FILE_CHARS)
    end

    if type(getFileReader) == "function" then
        local relPath = Storage.LEGACY_PACKS_DIR .. "/" .. filename
        local ok, reader = pcall(getFileReader, relPath, false)
        if not ok then
            return nil, "getFileReader failed: " .. tostring(reader)
        end
        return readAllFromReader(reader, Schema.LIMITS.MAX_FILE_CHARS)
    end

    return nil, "no file reader API available"
end

-- Check whether a pack file already exists on disk (case-insensitive guard via listPacks + ModStorage:exists) (B1).
-- Returns (existsBool, errOrNil). On enumeration error returns (nil, err) so callers fail closed.
function Storage.packExists(filename)
    if not Storage.isSafePackFilename(filename) then
        return nil, "unsafe pack filename: " .. tostring(filename)
    end
    local lowerTarget = filename:lower()

    if customBackend then
        if type(customBackend.packExists) == "function" then
            local ok, ex = pcall(customBackend.packExists, filename)
            if not ok then
                return nil, "packExists failed: " .. tostring(ex)
            end
            if ex == true then
                return true, nil
            end
        end
        local files, listErr = Storage.listPacks()
        if not files then
            return nil, listErr
        end
        for _, f in ipairs(files) do
            if f:lower() == lowerTarget then
                return true, nil
            end
        end
        return false, nil
    end

    local ms = resolveModStorage()
    if ms and ms.exists then
        local relPath = Storage.MOD_STORAGE_PACKS_DIR .. "/" .. filename
        local okEx, ex = pcall(function() return ms:exists(relPath) end)
        if not okEx then
            return nil, "ModStorage:exists failed: " .. tostring(ex)
        end
        if ex == true then
            return true, nil
        end
    end

    local files, listErr = Storage.listPacks()
    if not files then
        return nil, listErr
    end
    for _, f in ipairs(files) do
        if f:lower() == lowerTarget then
            return true, nil
        end
    end
    return false, nil
end

local function writePackRawOnly(filename, normalizedContent)
    if customBackend then
        if type(customBackend.writePack) ~= "function" then
            return false, "storage backend does not support writePack"
        end
        local ok, res, err = pcall(customBackend.writePack, filename, normalizedContent)
        if not ok then
            return false, "writePack failed: " .. tostring(res)
        end
        if res == false then
            return false, err or "writePack returned false"
        end
        return true, nil
    end

    local ms = resolveModStorage()
    if ms and ms.writer then
        local relPath = Storage.MOD_STORAGE_PACKS_DIR .. "/" .. filename
        local ok, writer = pcall(function()
            return ms:writer(relPath)
        end)
        if not ok then
            return false, "ModStorage:writer(pack) failed: " .. tostring(writer)
        end
        return writeAllToWriter(writer, normalizedContent)
    end

    if type(getFileWriter) == "function" then
        local relPath = Storage.LEGACY_PACKS_DIR .. "/" .. filename
        local ok, writer = pcall(getFileWriter, relPath, true, false)
        if not ok then
            return false, "getFileWriter(pack) failed: " .. tostring(writer)
        end
        return writeAllToWriter(writer, normalizedContent)
    end

    return false, "no file writer API available"
end

local function verifyPackReadBack(filename, expectedNormalized)
    if customBackend and (type(customBackend.readPack) ~= "function" or customBackend.skipReadBack) then
        return true, nil
    end
    local rb, rbErr = Storage.readPack(filename)
    if rbErr then
        return false, "pack write verification read-back failed: " .. tostring(rbErr)
    end
    if Storage.normalizeNewlines(rb) ~= expectedNormalized then
        return false, "pack write verification failed (read-back mismatch)"
    end
    return true, nil
end

-- Normalized, read-back verified pack write with overwrite guard & backup rollback (B1, B2).
-- opts.allowOverwrite: if false/omitted and file already exists, refuses write without touching disk.
local function stripLeadingBom(text)
    if type(text) ~= "string" then
        return text
    end
    if Json.IS_UTF16_STRING then
        if #text >= 1 and string.byte(text, 1) == 0xFEFF then
            return string.sub(text, 2)
        end
    else
        if #text >= 3
            and string.byte(text, 1) == 0xEF
            and string.byte(text, 2) == 0xBB
            and string.byte(text, 3) == 0xBF
        then
            return string.sub(text, 4)
        end
    end
    return text
end

function Storage.writePack(filename, content, opts)
    opts = opts or {}
    if not Storage.isSafePackFilename(filename) then
        return false, "unsafe pack filename: " .. tostring(filename)
    end
    if type(content) ~= "string" then
        return false, "pack content must be a string"
    end
    local normalized = Storage.normalizeNewlines(content)
    if #normalized == 0 then
        return false, "pack content must be non-empty"
    end
    if #normalized > Schema.LIMITS.MAX_FILE_CHARS then
        return false, "pack content exceeds max size limit (" .. tostring(Schema.LIMITS.MAX_FILE_CHARS) .. " chars)"
    end

    local exists, exErr = Storage.packExists(filename)
    if exErr then
        return false, "failed to verify target file existence before write: " .. tostring(exErr)
    end
    if exists and not opts.allowOverwrite then
        return false, "target pack file already exists: " .. filename
    end
    if opts.expectedOriginalRaw ~= nil and not exists then
        return false, "target file '" .. filename .. "' disappeared before overwrite; write cancelled"
    end

    -- Preserve backup of existing file before overwriting so a truncated/failed write can roll back (B2),
    -- and verify expectedOriginalRaw right before writePackRawOnly to close the pre-write race window (P2.3 B1).
    local backup = nil
    if exists then
        local prevText, prevErr = Storage.readPack(filename)
        if prevErr then
            return false, "failed to read backup of existing pack before overwrite: " .. tostring(prevErr)
        end
        if opts.expectedOriginalRaw ~= nil then
            if type(prevText) ~= "string" then
                return false, "target file '" .. filename .. "' disappeared before overwrite; write cancelled"
            end
            local curNorm = Storage.normalizeNewlines(stripLeadingBom(prevText))
            local expNorm = Storage.normalizeNewlines(stripLeadingBom(opts.expectedOriginalRaw))
            if curNorm ~= expNorm then
                return false, "target file '" .. filename .. "' changed on disk before overwrite; write cancelled"
            end
        end
        backup = Storage.normalizeNewlines(prevText)
    end

    local wOk, wErr = writePackRawOnly(filename, normalized)
    local rbOk, rbErr = false, nil
    if wOk then
        rbOk, rbErr = verifyPackReadBack(filename, normalized)
    end

    if not wOk or not rbOk then
        local failMsg = wErr or rbErr or "write failed"
        if backup ~= nil then
            local restOk = writePackRawOnly(filename, backup)
            local restRbOk = restOk and verifyPackReadBack(filename, backup)
            if not restRbOk then
                failMsg = failMsg .. " (AND backup restore verification failed!)"
            end
        end
        return false, failMsg
    end

    return true, nil
end

function Storage.deletePack(filename)
    if not Storage.isSafePackFilename(filename) then
        return false, "unsafe pack filename: " .. tostring(filename)
    end

    if customBackend then
        if type(customBackend.deletePack) ~= "function" then
            return false, "storage backend does not support deletePack"
        end
        local ok, res, err = pcall(customBackend.deletePack, filename)
        if not ok then
            return false, "deletePack failed: " .. tostring(res)
        end
        if res == false then
            return false, err or "deletePack returned false"
        end
        return true, nil
    end

    local ms = resolveModStorage()
    if ms and ms.delete then
        local relPath = Storage.MOD_STORAGE_PACKS_DIR .. "/" .. filename
        local ok, deleted = pcall(function()
            return ms:delete(relPath)
        end)
        if not ok then
            return false, "ModStorage:delete failed: " .. tostring(deleted)
        end
        if deleted == false then
            return false, "ModStorage:delete returned false for " .. filename
        end
        return true, nil
    end

    return false, "pack deletion requires Build 42 ModStorage API"
end

local function readStatesRaw()
    if customBackend then
        if type(customBackend.readStates) ~= "function" then
            return nil, nil
        end
        local ok, content, err = pcall(customBackend.readStates)
        if not ok then
            return nil, "readStates failed: " .. tostring(content)
        end
        return content, err
    end

    local ms = resolveModStorage()
    if ms and ms.reader then
        local knownToExist = false
        if ms.exists then
            local okEx, exists = pcall(function() return ms:exists(Storage.MOD_STORAGE_STATES_FILE) end)
            if not okEx then
                return nil, "ModStorage:exists(states) failed: " .. tostring(exists)
            end
            if not exists then
                return nil, nil
            end
            knownToExist = true
        end
        local ok, reader = pcall(function()
            return ms:reader(Storage.MOD_STORAGE_STATES_FILE)
        end)
        if not ok then
            return nil, "ModStorage:reader(states) failed: " .. tostring(reader)
        end
        if not reader then
            -- Real B42 ModStorage.reader() catches IOException and returns Java null.
            -- When exists() already confirmed the file is present, nil MUST be treated as io_error (I1).
            if knownToExist then
                return nil, "ModStorage:reader(states) returned nil for existing file (IOException)"
            end
            return nil, nil
        end
        return readAllFromReader(reader, Schema.LIMITS.MAX_FILE_CHARS)
    end

    if type(getFileReader) == "function" then
        local ok, reader = pcall(getFileReader, Storage.LEGACY_STATES_FILE, false)
        if not ok then
            return nil, "getFileReader(states) failed: " .. tostring(reader)
        end
        if not reader then
            return nil, nil
        end
        return readAllFromReader(reader, Schema.LIMITS.MAX_FILE_CHARS)
    end

    return nil, nil
end

local function normalizeStatesTable(decoded)
    local out = {}
    if type(decoded) ~= "table" or decoded == Json.null or Json.getContainerType(decoded) == "array" then
        return nil, "states root must be a JSON object"
    end
    for packId, entry in pairs(decoded) do
        if type(packId) == "string" and type(entry) == "table" and entry ~= Json.null then
            local cleanRegions = {}
            if type(entry.regions) == "table" and entry.regions ~= Json.null then
                for regId, regEnabled in pairs(entry.regions) do
                    if type(regId) == "string" and type(regEnabled) == "boolean" then
                        cleanRegions[regId] = regEnabled
                    end
                end
            end
            local src = (type(entry.source) == "string") and entry.source or nil
            local srcId = (type(entry.sourceId) == "string") and entry.sourceId or nil
            out[packId] = {
                enabled = entry.enabled == true,
                source = src,
                sourceId = srcId,
                regions = cleanRegions,
            }
        end
    end
    return out, nil
end

-- Returns (statesTable, errOrNil, statusKind)
-- statusKind is one of: "ok", "missing", "corrupted", "io_error".
function Storage.loadStates()
    local raw, readErr = readStatesRaw()
    if readErr then
        return {}, readErr, "io_error"
    end
    if not raw or raw == "" then
        return {}, nil, "missing"
    end
    local decoded, decErr = Json.decode(raw, {
        maxDepth = 16,
        maxLength = Schema.LIMITS.MAX_FILE_CHARS,
    })
    if not decoded then
        return {}, "corrupted pack_states.json: " .. tostring(decErr), "corrupted"
    end
    local normalized, normErr = normalizeStatesTable(decoded)
    if not normalized then
        return {}, "invalid pack_states.json: " .. tostring(normErr), "corrupted"
    end
    return normalized, nil, "ok"
end

local function verifyStatesReadBack(expectedEncoded)
    local readBack, rbErr = readStatesRaw()
    if rbErr then
        return false, "state write verification read-back failed: " .. tostring(rbErr)
    end
    if readBack ~= expectedEncoded then
        return false, "state write verification failed (read-back mismatch)"
    end
    return true, nil
end

function Storage.saveStates(states)
    if type(states) ~= "table" then
        return false, "states must be a table"
    end
    local payload = Json.object({})
    for packId, entry in pairs(states) do
        if type(packId) == "string" and type(entry) == "table" then
            local regs = Json.object({})
            if type(entry.regions) == "table" then
                for regId, enabled in pairs(entry.regions) do
                    if type(regId) == "string" and type(enabled) == "boolean" then
                        regs[regId] = enabled
                    end
                end
            end
            local item = Json.object({
                enabled = entry.enabled == true,
                regions = regs,
            })
            if type(entry.source) == "string" and entry.source ~= "" then
                item.source = entry.source
            end
            if type(entry.sourceId) == "string" and entry.sourceId ~= "" then
                item.sourceId = entry.sourceId
            end
            payload[packId] = item
        end
    end

    local encoded, encErr = Json.encode(payload)
    if not encoded then
        return false, "failed to encode states: " .. tostring(encErr)
    end

    if customBackend then
        if type(customBackend.writeStates) ~= "function" then
            return false, "storage backend does not support writeStates"
        end
        local ok, res, err = pcall(customBackend.writeStates, encoded)
        if not ok then
            return false, "writeStates failed: " .. tostring(res)
        end
        if res == false then
            return false, err or "writeStates returned false"
        end
        if type(customBackend.readStates) == "function" and not customBackend.skipReadBack then
            return verifyStatesReadBack(encoded)
        end
        return true, nil
    end

    local ms = resolveModStorage()
    if ms and ms.writer then
        local ok, writer = pcall(function()
            return ms:writer(Storage.MOD_STORAGE_STATES_FILE)
        end)
        if not ok then
            return false, "ModStorage:writer failed: " .. tostring(writer)
        end
        local wOk, wErr = writeAllToWriter(writer, encoded)
        if not wOk then
            return false, wErr
        end
        if ms.reader then
            return verifyStatesReadBack(encoded)
        end
        return true, nil
    end

    if type(getFileWriter) == "function" then
        local ok, writer = pcall(getFileWriter, Storage.LEGACY_STATES_FILE, true, false)
        if not ok then
            return false, "getFileWriter failed: " .. tostring(writer)
        end
        local wOk, wErr = writeAllToWriter(writer, encoded)
        if not wOk then
            return false, wErr
        end
        if type(getFileReader) == "function" then
            return verifyStatesReadBack(encoded)
        end
        return true, nil
    end

    return false, "no file writer API available"
end

CML.Storage = Storage
return Storage
