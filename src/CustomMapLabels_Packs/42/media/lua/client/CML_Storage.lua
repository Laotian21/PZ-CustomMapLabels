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
local MAX_EDITING_LOCK_CHARS = Schema.LIMITS.MAX_FILE_CHARS * 4

Storage.MOD_STORAGE_PACKS_DIR = "packs"
Storage.MOD_STORAGE_STATES_FILE = "pack_states.json"
Storage.MOD_STORAGE_EDITING_LOCK_FILE = "editing_lock.json"

Storage.LEGACY_PACKS_DIR = "CustomMapLabels_Packs/packs"
Storage.LEGACY_STATES_FILE = "CustomMapLabels_Packs/pack_states.json"
Storage.LEGACY_EDITING_LOCK_FILE = "CustomMapLabels_Packs/editing_lock.json"

local customBackend = nil
local customEditingLockRaw = nil

function Storage.setBackend(backend)
    customBackend = backend
    customEditingLockRaw = nil
end

function Storage.resetBackend()
    customBackend = nil
    customEditingLockRaw = nil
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
            totalLen = totalLen + #line + (lineCount > 0 and 1 or 0)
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

-- Legacy APIs are only for game builds without getModStorage. A transient
-- failure must never switch the directory between a read and a write.
local function checkedStorage(method,verify)
    local ms=getModStorage()
    if not ms or (method and not ms[method]) or (verify and (not ms.reader or not ms.exists)) then
        error("ModStorage unavailable or incomplete")
    end
    return ms
end

local function resolveModStorage(method,verify)
    if type(getModStorage)~="function" then return nil end
    local ok,ms=pcall(checkedStorage,method,verify)
    if ok then return ms end
    return nil,"ModStorage unavailable: "..tostring(ms)
end

function Storage.getBackendKind()
    if customBackend then
        return customBackend.kind or "custom"
    end
    local ms,err=resolveModStorage()
    if err then return "unavailable" end
    if ms then return "mod_storage" end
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

    local ms,msErr=resolveModStorage("list")
    if msErr then return nil,msErr end
    if ms then
        local ok, raw = pcall(function()
            return ms:list(Storage.MOD_STORAGE_PACKS_DIR)
        end)
        if not ok then
            return nil, "ModStorage:list failed: " .. tostring(raw)
        end
        if raw == nil then
            return nil,"ModStorage:list returned nil"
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

local function readPackFile(filename)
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

    local ms,msErr=resolveModStorage("reader")
    if msErr then return nil,msErr end
    if ms then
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
            if type(ex)~="boolean" then return nil,"cannot verify pack path" end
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

    local ms,msErr=resolveModStorage("exists")
    if msErr then return nil,msErr end
    if ms then
        local relPath = Storage.MOD_STORAGE_PACKS_DIR .. "/" .. filename
        local okEx, ex = pcall(function() return ms:exists(relPath) end)
        if not okEx then
            return nil, "ModStorage:exists failed: " .. tostring(ex)
        end
        if type(ex)~="boolean" then return nil,"cannot verify pack path" end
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

    local ms,msErr=resolveModStorage("writer",true)
    if msErr then return false,msErr end
    if ms then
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

-- Three previous revisions per local filename, outside the active packs
-- directory. A failed backup must never be followed by an overwrite.
local function historyIO(path, value, limit)
    if customBackend then
        local fn = customBackend.readHistory
        if value then fn = customBackend.writeHistory end
        if fn then return fn(path, value) end
        if customBackend.writeHistory or customBackend.readHistory then return nil, "incomplete history backend" end
        -- Test/in-memory backends have the same lifetime as their pack data.
        customBackend.history = customBackend.history or {}
        if value then customBackend.history[path] = value; return true end
        return customBackend.history[path]
    end
    local ms,msErr=resolveModStorage(nil,true)
    if msErr then return nil,msErr end
    if ms then
        if value then return writeAllToWriter(ms:writer(path), value) end
        local exists=ms:exists(path)
        if exists==false then return nil end
        if exists~=true then return nil,"cannot verify history" end
        return readAllFromReader(ms:reader(path),limit)
    end
    local legacy = "CustomMapLabels_Packs/" .. path
    if value then return writeAllToWriter(getFileWriter(legacy, true, false),value) end
    if cacheFileExists and not cacheFileExists(legacy) then return nil end
    local reader = getFileReader(legacy,false)
    if not reader and not cacheFileExists then return nil, "cannot verify history" end
    return readAllFromReader(reader,limit)
end

local function history(filename, slot, value)
    if not Storage.isSafePackFilename(filename) or (slot ~= 1 and slot ~= 2 and slot ~= 3) then
        return nil, "invalid history path"
    end
    local path = "history/" .. slot .. "_" .. filename
    local ok, res, err = pcall(historyIO, path, value, Schema.LIMITS.MAX_GUIDE_CHARS)
    if not ok then return nil, tostring(res) end
    if err then return nil, err end
    if value then
        if not res then return nil, "backup write failed" end
        local check, checkErr = history(filename, slot)
        if check ~= value then return nil, checkErr or "backup verification failed" end
        return true
    end
    if res ~= nil then
        if type(res) ~= "string" or #res > Schema.LIMITS.MAX_GUIDE_CHARS then return nil, "bad backup" end
        return Storage.normalizeNewlines(res)
    end
end

function Storage.readHistory(filename, slot)
    return history(filename, slot)
end

local function archiveBeforeWrite(filename, previous)
    local toWrite = {previous}
    for slot = 1, 2 do
        local old, err = history(filename,slot)
        if err then return false, err end
        if not old then break end
        if slot == 1 and old == previous then return true end
        toWrite[#toWrite+1] = old
    end
    for slot = #toWrite, 1, -1 do
        local ok, err = history(filename,slot,toWrite[slot])
        if not ok then return false, err end
    end
    return true
end

-- The file in packs/ is a strict local commit record. Alternating guide
-- candidates live outside the directory scanner, so an interrupted candidate
-- write cannot activate half a guide. A torn record can only select the prior
-- verified archive, never an uncommitted candidate. No path comes from JSON.
local records={a='{"cmlGuideSlot":"a"}',b='{"cmlGuideSlot":"b"}'}
local function guideIO(filename,slot,value)
    local path="guides/"..slot.."_"..filename
    local limit=slot=="pending" and 64 or Schema.LIMITS.MAX_GUIDE_CHARS
    local ok,res,err=pcall(historyIO,path,value,limit)
    if not ok then return nil,tostring(res) end
    if err then return nil,err end
    if value then
        if not res then return nil,"guide candidate write failed" end
        local check,why=guideIO(filename,slot)
        if check~=value then return nil,why or "guide candidate verification failed" end
        return true
    end
    if res~=nil and (type(res)~="string" or #res>limit) then return nil,"invalid guide candidate" end
    return res and Storage.normalizeNewlines(res)
end
local function slotOf(raw)
    if raw==records.a then return "a" end
    if raw==records.b then return "b" end
end
function Storage.readPack(filename)
    local raw,err=readPackFile(filename)
    if not raw then return nil,err end
    local slot=slotOf(raw)
    if slot then
        local content,why=guideIO(filename,slot)
        if not content then return nil,why or "guide candidate missing" end
        return content
    end
    if #raw<#records.a and (raw==records.a:sub(1,#raw) or raw==records.b:sub(1,#raw)) then
        local pending=guideIO(filename,"pending")
        if slotOf(pending) and raw==pending:sub(1,#raw) then return history(filename,1) end
    end
    return raw
end
local function commitGuide(filename,content,backup,check)
    local previous=backup and readPackFile(filename) or nil
    if backup and not previous then return false,"cannot verify guide record" end
    local slot=slotOf(previous)=="a" and "b" or "a"
    local record=records[slot]
    local ok,why=guideIO(filename,slot,content)
    if not ok then return false,why end
    if backup then
        ok,why=guideIO(filename,"pending",record)
        if not ok then return false,why end
    end
    if check then
        ok,why=check()
        if not ok then return false,why end
    end
    if backup then
        local live=Storage.readPack(filename)
        if not live or Storage.normalizeNewlines(live)~=backup or readPackFile(filename)~=previous then
            return false,"source changed during guide staging"
        end
    elseif Storage.packExists(filename)~=false then return false,"guide target already exists" end
    ok,why=writePackRawOnly(filename,record)
    if ok then ok,why=verifyPackReadBack(filename,content) end
    if not ok then
        local current=readPackFile(filename)
        if current and current==record:sub(1,#current) then
            if previous then writePackRawOnly(filename,previous) else Storage.deletePack(filename) end
        end
        return false,why
    end
    -- Until the manager verifies a fresh scan, keep the previous record
    -- recoverable. Never undo a subsequent external replacement.
    local function finish(accepted)
        if not accepted then
            if readPackFile(filename)~=record or Storage.readPack(filename)~=content then return false end
            if not previous then return Storage.deletePack(filename) end
            if not writePackRawOnly(filename,previous) or Storage.readPack(filename)~=backup then return false end
        end
        if backup and (accepted or slotOf(previous) or #previous>=#record) then guideIO(filename,"pending","done") end
        return true
    end
    return true,nil,finish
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
    if #normalized > (opts.guide and Schema.LIMITS.MAX_GUIDE_CHARS or Schema.LIMITS.MAX_FILE_CHARS) then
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
        if backup ~= normalized then
            local saved, why = archiveBeforeWrite(filename, backup)
            if not saved then return false, "history: " .. tostring(why) end
            local live, liveErr = Storage.readPack(filename)
            if liveErr or not live or Storage.normalizeNewlines(live) ~= backup then
                return false, "source changed during backup"
            end
        end
    end

    if opts.guide or opts.previousGuide then
        if backup==normalized then return true end
        return commitGuide(filename,normalized,backup,opts.checkCommit)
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
        if res ~= true then
            return false, err or "deletePack did not confirm deletion"
        end
        return true, nil
    end

    local ms,msErr=resolveModStorage("delete")
    if msErr then return false,msErr end
    if ms then
        local relPath = Storage.MOD_STORAGE_PACKS_DIR .. "/" .. filename
        local ok, deleted = pcall(function()
            return ms:delete(relPath)
        end)
        if not ok then
            return false, "ModStorage:delete failed: " .. tostring(deleted)
        end
        if deleted ~= true then
            return false, "ModStorage:delete returned false for " .. filename
        end
        return true, nil
    end

    return false, "pack deletion requires Build 42 ModStorage API"
end

-- A missing file is normal. An existing file with a null reader is an
-- I/O failure in B42. Never turn that into an empty lock or preferences.
local function readOptional(ms,path,label,limit)
    local ok,exists=pcall(function() return ms:exists(path) end)
    if not ok or type(exists)~="boolean" then return nil,"cannot check "..label end
    if not exists then return nil end
    local opened,reader=pcall(function() return ms:reader(path) end)
    if not opened or not reader then return nil,"cannot read "..label.." (IOException)" end
    return readAllFromReader(reader,limit)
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

    local ms,msErr=resolveModStorage("reader",true)
    if msErr then return nil,msErr end
    if ms then return readOptional(ms,Storage.MOD_STORAGE_STATES_FILE,"states",Schema.LIMITS.MAX_FILE_CHARS) end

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
            local cleanHistory = {}
            if type(entry.hideHistoricalBySave) == "table" and entry.hideHistoricalBySave ~= Json.null then
                for saveKey, hidden in pairs(entry.hideHistoricalBySave) do
                    if type(saveKey) == "string" and saveKey ~= "" and hidden == true then
                        cleanHistory[saveKey] = true
                    end
                end
            end
            out[packId] = {
                enabled = entry.enabled == true,
                source = src,
                sourceId = srcId,
                regions = cleanRegions,
                hideHistoricalBySave = cleanHistory,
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
    if raw==nil then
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

local writeStatesEncoded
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
            if type(entry.hideHistoricalBySave) == "table" then
                local hist = Json.object({})
                local hasHist = false
                for saveKey, hidden in pairs(entry.hideHistoricalBySave) do
                    if type(saveKey) == "string" and saveKey ~= "" and hidden == true then
                        hist[saveKey] = true
                        hasHist = true
                    end
                end
                if hasHist then
                    item.hideHistoricalBySave = hist
                end
            end
            payload[packId] = item
        end
    end

    local encoded, encErr = Json.encode(payload)
    if not encoded then
        return false, "failed to encode states: " .. tostring(encErr)
    end
    return writeStatesEncoded(encoded)
end

writeStatesEncoded = function(encoded)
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

    local ms,msErr=resolveModStorage("writer",true)
    if msErr then return false,msErr end
    if ms then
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
        return verifyStatesReadBack(encoded)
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

-- B42 reads through to Lua/packs when a local file is deleted. A different
-- pack ID at the same path can have its own dormant enablement. Remove only
-- file bindings for that path, preserving unrelated fields and the original
-- text for a conditional rollback. Missing and unreadable are distinct.
function Storage.prepareDeleteBindings(filename)
    if not Storage.isSafePackFilename(filename) then return nil end
    local before,err=readStatesRaw()
    if err then return nil end
    local after=before
    if before then
        local doc=Json.decode(before,{maxDepth=16,maxLength=Schema.LIMITS.MAX_FILE_CHARS})
        if type(doc)~="table" or doc==Json.null or Json.getContainerType(doc)~="object" then return nil end
        local remove={}
        for id,binding in pairs(doc) do
            if type(binding)=="table" and binding.source=="file" and type(binding.sourceId)=="string"
                and binding.sourceId:lower()==filename:lower() then
                remove[#remove+1]=id
            end
        end
        if #remove>0 then
            for _,id in ipairs(remove) do doc[id]=nil end
            after=Json.encode(doc,{maxDepth=16})
            if not after or #after>Schema.LIMITS.MAX_FILE_CHARS then return nil end
        end
    end
    local function matches(expected)
        local raw,problem=readStatesRaw()
        return not problem and raw==expected
    end
    local attempted=false
    return {
        clear=function()
            if before==after then return true end
            if not matches(before) then return false end
            attempted=true
            return writeStatesEncoded(after)
        end,
        current=function() return matches(after) end,
        restore=function()
            return not attempted or matches(before) or (matches(after) and writeStatesEncoded(before))
        end,
    }
end

-- =========================================================================
-- P3.5b: Dedicated Editing Lock Persistence (editing_lock.json)
-- Kept separate from pack_states.json so large region baselines never bloat
-- toggle states and existing pack_states.json parsers stay 100% compatible.
-- =========================================================================

local function readEditingLockRaw()
    local maxChars = MAX_EDITING_LOCK_CHARS
    if customBackend then
        if type(customBackend.readEditingLock) == "function" then
            local ok, content, err = pcall(customBackend.readEditingLock)
            if not ok then
                return nil, "readEditingLock failed: " .. tostring(content)
            end
            return content, err
        end
        return customEditingLockRaw, nil
    end

    local ms,msErr=resolveModStorage("reader",true)
    if msErr then return nil,msErr end
    if ms then return readOptional(ms,Storage.MOD_STORAGE_EDITING_LOCK_FILE,"editing_lock",maxChars) end

    if type(getFileReader) == "function" then
        local ok, reader = pcall(getFileReader, Storage.LEGACY_EDITING_LOCK_FILE, false)
        if not ok then
            return nil, "getFileReader(editing_lock) failed: " .. tostring(reader)
        end
        if not reader then
            return nil, nil
        end
        return readAllFromReader(reader, maxChars)
    end

    return nil, nil
end

local function isEmptyJsonObject(tbl)
    if type(tbl) ~= "table" or tbl == Json.null then
        return true
    end
    for _ in pairs(tbl) do
        return false
    end
    return true
end

local VALID_EDIT_PHASES = {
    PREPARING = true,
    EDITING = true,
    SAVING = true,
    SAVE_CLEANUP_PENDING = true,
    DISCARD_CLEANUP_PENDING = true,
    ROLLBACK_CLEANUP_PENDING = true,
}

local CLEANUP_PENDING_PHASES = {
    SAVE_CLEANUP_PENDING = true,
    DISCARD_CLEANUP_PENDING = true,
    ROLLBACK_CLEANUP_PENDING = true,
}

local function isFiniteNum(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function isDenseArray(arr)
    if type(arr) ~= "table" or arr == Json.null or Json.getContainerType(arr) == "object" then
        return false
    end
    local count = 0
    for k, _ in pairs(arr) do
        if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
            return false
        end
        count = count + 1
    end
    return count == #arr
end

local function validateStringArray(arr, name)
    if not isDenseArray(arr) then
        return false, "editing_lock " .. name .. " must be a dense string array"
    end
    for i = 1, #arr do
        if type(arr[i]) ~= "string" or arr[i] == "" then
            return false, "editing_lock " .. name .. "[" .. tostring(i) .. "] must be a non-empty string"
        end
    end
    return true, nil
end

local function validateEditingSymbolElement(s, label)
    if type(s) ~= "table" or s == Json.null or Json.getContainerType(s) == "array" then
        return false, label .. " must be an object"
    end
    if s.kind ~= "text" and s.kind ~= "texture" then
        return false, label .. " has invalid kind"
    end
    if not isFiniteNum(s.x) or not isFiniteNum(s.y) then
        return false, label .. " has invalid coordinates"
    end
    if s.scale ~= nil and (not isFiniteNum(s.scale) or s.scale <= 0 or s.scale > 50) then
        return false, label .. " has invalid scale"
    end
    if s.rotation ~= nil and not isFiniteNum(s.rotation) then
        return false, label .. " has invalid rotation"
    end
    if s.anchorX ~= nil and not isFiniteNum(s.anchorX) then
        return false, label .. " has invalid anchorX"
    end
    if s.anchorY ~= nil and not isFiniteNum(s.anchorY) then
        return false, label .. " has invalid anchorY"
    end
    if s.r ~= nil and (not isFiniteNum(s.r) or s.r < 0 or s.r > 1) then
        return false, label .. " has invalid r"
    end
    if s.g ~= nil and (not isFiniteNum(s.g) or s.g < 0 or s.g > 1) then
        return false, label .. " has invalid g"
    end
    if s.b ~= nil and (not isFiniteNum(s.b) or s.b < 0 or s.b > 1) then
        return false, label .. " has invalid b"
    end
    if s.a ~= nil and (not isFiniteNum(s.a) or s.a < 0 or s.a > 1) then
        return false, label .. " has invalid a"
    end
    if s.hasColor ~= nil and type(s.hasColor) ~= "boolean" then
        return false, label .. " has invalid hasColor"
    end
    if s.matchPerspective ~= nil and type(s.matchPerspective) ~= "boolean" then
        return false, label .. " has invalid matchPerspective"
    end
    if s.applyZoom ~= nil and type(s.applyZoom) ~= "boolean" then
        return false, label .. " has invalid applyZoom"
    end
    if s.minZoom ~= nil and (not isFiniteNum(s.minZoom) or s.minZoom < 0 or s.minZoom > 32) then
        return false, label .. " has invalid minZoom"
    end
    if s.maxZoom ~= nil and (not isFiniteNum(s.maxZoom) or s.maxZoom < 0 or s.maxZoom > 32) then
        return false, label .. " has invalid maxZoom"
    end
    if s.minZoom ~= nil and s.maxZoom ~= nil and s.minZoom > s.maxZoom then
        return false, label .. " has minZoom > maxZoom"
    end
    if s.kind == "text" then
        if type(s.text) ~= "string" or s.text == "" then
            return false, label .. " missing non-empty text"
        end
        if s.layerID ~= nil and (type(s.layerID) ~= "string" or s.layerID == "") then
            return false, label .. " has invalid layerID"
        end
    else
        if type(s.symbolId) ~= "string" or s.symbolId == "" then
            return false, label .. " missing non-empty symbolId"
        end
    end
    return true, nil
end

local function validatePendingSaveMeta(meta, lock)
    if type(meta) ~= "table" or meta == Json.null or Json.getContainerType(meta) == "array" then
        return false, "editing_lock pendingSaveMeta must be an object"
    end
    if type(meta.targetPackId) ~= "string" or meta.targetPackId == "" then
        return false, "editing_lock pendingSaveMeta missing valid targetPackId"
    end
    if meta.targetPackId ~= lock.targetPackId then
        return false, "editing_lock pendingSaveMeta targetPackId mismatch"
    end
    if type(meta.expectedVersion) ~= "string" or meta.expectedVersion == "" then
        return false, "editing_lock pendingSaveMeta missing valid expectedVersion"
    end
    if type(meta.expectedJson) ~= "string" or meta.expectedJson == "" then
        return false, "editing_lock pendingSaveMeta missing valid expectedJson"
    end
    -- Older API forks had no reserved filename. Permit reading the lock for
    -- explicit keep-notes recovery only. Never guess a file to overwrite.
    local legacyFork = lock.source == "api" and meta.expectedFilename == ""
    if type(meta.expectedFilename) ~= "string" or (not legacyFork and not Storage.isSafePackFilename(meta.expectedFilename))
        or (lock.source == "file" and (lock.sourceId ~= meta.expectedFilename or lock.packId ~= meta.targetPackId)) then
        return false, "editing_lock pendingSaveMeta invalid expectedFilename"
    end
    if lock.source == "api" then
        local stem = Storage.sanitizePackFilename(lock.targetPackId)
        local suffix = meta.expectedFilename:match("_(%d+)[.]json$")
        local n = suffix and tonumber(suffix)
        local alternate = n and n >= 2 and n <= 99
            and Storage.sanitizePackFilename(lock.targetPackId, "_" .. tostring(n))
        if lock.targetPackId ~= lock.packId .. "_local"
            or (not legacyFork and meta.expectedFilename ~= stem and meta.expectedFilename ~= alternate) then
            return false, "editing_lock pendingSaveMeta invalid local fork"
        end
    end
    local raw = Json.decode(meta.expectedJson, {
        maxDepth = Schema.LIMITS.MAX_JSON_DEPTH, maxLength = Schema.LIMITS.MAX_FILE_CHARS,
    })
    local pack = raw and Schema.validatePack(raw)
    if not pack or pack.packId ~= meta.targetPackId or pack.version ~= meta.expectedVersion
        or raw.version ~= meta.expectedVersion or not pack.regionsById[lock.regionId] then
        return false, "editing_lock pendingSaveMeta invalid pack, ID or version"
    end
    return true, nil
end

local function validateEditingSymbolArray(arr, name)
    if type(arr) ~= "table" or arr == Json.null or Json.getContainerType(arr) == "object" then
        return false, "editing_lock missing " .. name .. " array"
    end
    local count = 0
    for k, v in pairs(arr) do
        if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
            return false, "editing_lock " .. name .. " must be a dense array"
        end
        count = count + 1
    end
    if count ~= #arr then
        return false, "editing_lock " .. name .. " contains holes"
    end
    for i = 1, #arr do
        local okEl, elErr = validateEditingSymbolElement(arr[i], name .. "[" .. tostring(i) .. "]")
        if not okEl then
            return false, elErr
        end
    end
    return true, nil
end

local function validateFpsObject(tbl, name)
    if type(tbl) ~= "table" or tbl == Json.null or Json.getContainerType(tbl) == "array" then
        return false, "editing_lock missing valid " .. name .. " object"
    end
    for k, v in pairs(tbl) do
        -- B4: counts MUST be positive integers (>= 1); count 0 is corrupted!
        if type(k) ~= "string" or k == "" or type(v) ~= "number" or v < 1 or math.floor(v) ~= v then
            return false, "editing_lock has invalid " .. name .. " entry"
        end
    end
    return true, nil
end

local function validateEditingLockShape(decoded)
    if type(decoded) ~= "table" or decoded == Json.null or Json.getContainerType(decoded) == "array" then
        return nil, "editing_lock root must be a JSON object"
    end
    if isEmptyJsonObject(decoded) then
        return nil, nil -- Cleared lock
    end
    if type(decoded.sessionId) ~= "string" or decoded.sessionId == "" then
        return nil, "editing_lock missing valid sessionId"
    end
    if type(decoded.phase) ~= "string" or not VALID_EDIT_PHASES[decoded.phase] then
        return nil, "editing_lock missing valid phase"
    end
    if type(decoded.saveContext) ~= "table" or decoded.saveContext == Json.null
        or Json.getContainerType(decoded.saveContext) == "array"
        or type(decoded.saveContext.saveName) ~= "string"
        or type(decoded.saveContext.serverKey) ~= "string"
        or type(decoded.saveContext.characterKey) ~= "string"
    then
        return nil, "editing_lock missing valid saveContext"
    end
    if type(decoded.packId) ~= "string" or decoded.packId == "" then
        return nil, "editing_lock missing valid packId"
    end
    if type(decoded.targetPackId) ~= "string" or decoded.targetPackId == "" then
        return nil, "editing_lock missing valid targetPackId"
    end
    if type(decoded.regionId) ~= "string" or decoded.regionId == "" then
        return nil, "editing_lock missing valid regionId"
    end
    if decoded.source ~= "file" and decoded.source ~= "api" then
        return nil, "editing_lock invalid source"
    end
    if decoded.source == "file" then
        if type(decoded.sourceId) ~= "string" or decoded.sourceId == "" then
            return nil, "editing_lock file source missing sourceId"
        end
        if type(decoded.rawSnapshot) ~= "string" or decoded.rawSnapshot == "" then
            return nil, "editing_lock file source missing rawSnapshot"
        end
    end
    -- Optional provenance retained when a read-only guide is derived into a
    -- local standard pack.  Older locks remain valid without these fields.
    for _, name in ipairs({ "originalSource", "originalSourceId", "originalRawSnapshot" }) do
        if decoded[name] ~= nil and type(decoded[name]) ~= "string" then
            return nil, "editing_lock invalid " .. name
        end
    end
    if type(decoded.editBounds) ~= "table" or decoded.editBounds == Json.null
        or not isFiniteNum(decoded.editBounds.x1)
        or not isFiniteNum(decoded.editBounds.y1)
        or not isFiniteNum(decoded.editBounds.x2)
        or not isFiniteNum(decoded.editBounds.y2)
        or decoded.editBounds.x1 > decoded.editBounds.x2
        or decoded.editBounds.y1 > decoded.editBounds.y2
    then
        return nil, "editing_lock missing valid editBounds"
    end
    local okBase, baseErr = validateEditingSymbolArray(decoded.baselineSymbols, "baselineSymbols")
    if not okBase then
        return nil, baseErr
    end
    local okPres, presErr = validateEditingSymbolArray(decoded.preservedMissingSymbols, "preservedMissingSymbols")
    if not okPres then
        return nil, presErr
    end
    local okFps, fpsErr = validateFpsObject(decoded.preExistingFps, "preExistingFps")
    if not okFps then
        return nil, fpsErr
    end
    -- I3: outsidePersonalFps is REQUIRED on all editing locks (cannot be omitted or nil)
    local okOut, outErr = validateFpsObject(decoded.outsidePersonalFps, "outsidePersonalFps")
    if not okOut then
        return nil, outErr
    end
    if decoded.cleanupInProgress ~= nil and (type(decoded.cleanupInProgress) ~= "boolean"
        or (decoded.cleanupInProgress and not CLEANUP_PENDING_PHASES[decoded.phase])) then
        return nil, "editing_lock invalid cleanup progress"
    end
    if CLEANUP_PENDING_PHASES[decoded.phase] or decoded.phase == "SAVING" then
        local okTargets, targetsErr = validateStringArray(decoded.cleanupTargets, "cleanupTargets")
        if not okTargets then
            return nil, targetsErr
        end
    elseif decoded.cleanupTargets ~= nil then
        local okTargets, targetsErr = validateStringArray(decoded.cleanupTargets, "cleanupTargets")
        if not okTargets then
            return nil, targetsErr
        end
    end
    if decoded.phase == "SAVING" or decoded.pendingSaveMeta ~= nil then
        if decoded.phase ~= "SAVING" and decoded.phase ~= "SAVE_CLEANUP_PENDING" then
            return nil, "editing_lock unexpected pendingSaveMeta"
        end
        local okMeta, metaErr = validatePendingSaveMeta(decoded.pendingSaveMeta, decoded)
        if not okMeta then
            return nil, metaErr
        end
    end
    return decoded, nil
end

-- Returns (lockObjOrNil, errOrNil, statusKind)
-- statusKind: "ok" (active lock) | "missing" (none / cleared) | "corrupted" | "io_error"
function Storage.loadEditingLock()
    local raw, readErr = readEditingLockRaw()
    if readErr then
        return nil, readErr, "io_error"
    end
    if raw==nil then
        return nil, nil, "missing"
    end
    local decoded, decErr = Json.decode(raw, {
        maxDepth = 20,
        maxLength = MAX_EDITING_LOCK_CHARS,
    })
    if not decoded then
        return nil, "corrupted editing_lock.json: " .. tostring(decErr), "corrupted"
    end
    local valid, valErr = validateEditingLockShape(decoded)
    if valErr then
        return nil, "invalid editing_lock.json: " .. tostring(valErr), "corrupted"
    end
    if not valid then
        return nil, nil, "missing"
    end
    return valid, nil, "ok"
end

local function verifyEditingLockReadBack(expectedEncoded)
    local rb, rbErr = readEditingLockRaw()
    if rbErr then
        return false, "editing_lock write verification read-back failed: " .. tostring(rbErr)
    end
    if expectedEncoded == "{}" then
        if rb == nil or Storage.normalizeNewlines(rb) == "{}" then
            return true, nil
        end
        return false, "editing_lock clear verification failed (file still non-empty)"
    end
    if Storage.normalizeNewlines(rb) ~= expectedEncoded then
        return false, "editing_lock write verification failed (read-back mismatch)"
    end
    return true, nil
end

local function serializeEditingLockDto(lockObj)
    local eb = lockObj.editBounds or {}
    local boundsDto = Json.object({
        x1 = eb.x1 or 0,
        y1 = eb.y1 or 0,
        x2 = eb.x2 or 0,
        y2 = eb.y2 or 0,
    })

    local function encodeNameObj(n)
        if type(n) == "table" then
            return Json.object({
                en = tostring(n.en or n.cn or ""),
                cn = tostring(n.cn or n.en or ""),
            })
        end
        local s = tostring(n or "")
        return Json.object({ en = s, cn = s })
    end

    local function encodeSymbolList(list)
        local arr = Json.array()
        if type(list) == "table" then
            for i = 1, #list do
                local s = list[i]
                if type(s) == "table" then
                    local symObj = Json.object({
                        kind = tostring(s.kind or "text"),
                        x = s.x or 0,
                        y = s.y or 0,
                        r = s.r or 0,
                        g = s.g or 0,
                        b = s.b or 0,
                        a = (s.a ~= nil) and s.a or 1,
                        hasColor = s.hasColor ~= false,
                        scale = s.scale or 1.0,
                        rotation = s.rotation or 0.0,
                        anchorX = (s.anchorX ~= nil) and s.anchorX or 0.5,
                        anchorY = (s.anchorY ~= nil) and s.anchorY or 0.5,
                        matchPerspective = s.matchPerspective == true,
                        applyZoom = s.applyZoom ~= false,
                        minZoom = s.minZoom or 0.0,
                        maxZoom = (s.maxZoom ~= nil) and s.maxZoom or 24.0,
                    })
                    if s.kind == "text" then
                        symObj.text = tostring(s.text or "")
                        symObj.layerID = tostring(s.layerID or "text-note")
                    else
                        symObj.symbolId = tostring(s.symbolId or "")
                    end
                    arr[#arr + 1] = symObj
                end
            end
        end
        return arr
    end

    local preFpsDto = Json.object({})
    if type(lockObj.preExistingFps) == "table" then
        for k, v in pairs(lockObj.preExistingFps) do
            if type(k) == "string" and k ~= "" and type(v) == "number" and v >= 1 then
                preFpsDto[k] = math.floor(v)
            end
        end
    end

    local outsideFpsDto = Json.object({})
    if type(lockObj.outsidePersonalFps) == "table" then
        for k, v in pairs(lockObj.outsidePersonalFps) do
            if type(k) == "string" and k ~= "" and type(v) == "number" and v >= 1 then
                outsideFpsDto[k] = math.floor(v)
            end
        end
    end

    local cleanupTargetsArr = Json.array()
    if type(lockObj.cleanupTargets) == "table" then
        for i = 1, #lockObj.cleanupTargets do
            if type(lockObj.cleanupTargets[i]) == "string" and lockObj.cleanupTargets[i] ~= "" then
                cleanupTargetsArr[#cleanupTargetsArr + 1] = lockObj.cleanupTargets[i]
            end
        end
    end

    local scope = lockObj.regionScope or {}
    local modIdsArr = Json.array()
    if type(scope.modIds) == "table" then
        for i = 1, #scope.modIds do
            if type(scope.modIds[i]) == "string" and scope.modIds[i] ~= "" then
                modIdsArr[#modIdsArr + 1] = scope.modIds[i]
            end
        end
    end
    local scopeDto = Json.object({
        type = scope.type or "vanilla",
        modIds = modIdsArr,
    })
    if type(scope.workshopId) == "string" and scope.workshopId ~= "" then
        scopeDto.workshopId = scope.workshopId
    end
    if type(scope.center) == "table" and type(scope.center.x) == "number" and type(scope.center.y) == "number" then
        scopeDto.center = Json.object({ x = scope.center.x, y = scope.center.y })
    end

    local ctx = lockObj.saveContext or {}
    local saveCtxDto = Json.object({
        saveName = tostring(ctx.saveName or ""),
        serverKey = tostring(ctx.serverKey or ""),
        characterKey = tostring(ctx.characterKey or ""),
    })

    local dto = Json.object({
        sessionId = tostring(lockObj.sessionId),
        phase = tostring(lockObj.phase or "PREPARING"),
        saveContext = saveCtxDto,
        packId = tostring(lockObj.packId),
        targetPackId = tostring(lockObj.targetPackId or lockObj.packId),
        regionId = tostring(lockObj.regionId),
        source = tostring(lockObj.source or "file"),
        sourceId = tostring(lockObj.sourceId or ""),
        originalSource = tostring(lockObj.originalSource or ""),
        originalSourceId = tostring(lockObj.originalSourceId or ""),
        originalRawSnapshot = tostring(lockObj.originalRawSnapshot or ""),
        version = tostring(lockObj.version or "1.0.0"),
        rawSnapshot = tostring(lockObj.rawSnapshot or ""),
        author = tostring(lockObj.author or ""),
        packName = encodeNameObj(lockObj.packName),
        regionName = encodeNameObj(lockObj.regionName),
        regionScope = scopeDto,
        editBounds = boundsDto,
        baselineSymbols = encodeSymbolList(lockObj.baselineSymbols),
        preservedMissingSymbols = encodeSymbolList(lockObj.preservedMissingSymbols),
        preExistingFps = preFpsDto,
        outsidePersonalFps = outsideFpsDto,
        cleanupTargets = cleanupTargetsArr,
        cleanupInProgress = lockObj.cleanupInProgress == true,
    })
    if type(lockObj.pendingSaveMeta) == "table" then
        dto.pendingSaveMeta = Json.object({
            targetPackId = tostring(lockObj.pendingSaveMeta.targetPackId or ""),
            expectedVersion = tostring(lockObj.pendingSaveMeta.expectedVersion or ""),
            expectedJson = tostring(lockObj.pendingSaveMeta.expectedJson or ""),
            expectedFilename = tostring(lockObj.pendingSaveMeta.expectedFilename or ""),
        })
    end
    return dto
end

function Storage.saveEditingLock(lockObj)
    local encoded
    if lockObj == nil then
        encoded = "{}"
    else
        if type(lockObj) ~= "table" then
            return false, "editingLock must be a table or nil"
        end
        local valid, valErr = validateEditingLockShape(lockObj)
        if not valid then
            return false, valErr or "invalid editingLock object"
        end
        local dto = serializeEditingLockDto(lockObj)
        local enc, encErr = Json.encode(dto)
        if not enc then
            return false, "failed to encode editingLock: " .. tostring(encErr)
        end
        if #enc > MAX_EDITING_LOCK_CHARS then
            return false, "editingLock exceeds max size limit"
        end
        encoded = Storage.normalizeNewlines(enc)
    end

    if customBackend then
        if type(customBackend.writeEditingLock) == "function" then
            local ok, res, err = pcall(customBackend.writeEditingLock, encoded)
            if not ok then
                return false, "writeEditingLock failed: " .. tostring(res)
            end
            if res == false then
                return false, err or "writeEditingLock returned false"
            end
            if type(customBackend.readEditingLock) == "function" and not customBackend.skipReadBack then
                return verifyEditingLockReadBack(encoded)
            end
            return true, nil
        end
        customEditingLockRaw = encoded
        return true, nil
    end

    local ms,msErr=resolveModStorage("writer",true)
    if msErr then return false,msErr end
    if ms then
        if lockObj == nil and ms.delete then
            local okDel, deleted = pcall(function()
                return ms:delete(Storage.MOD_STORAGE_EDITING_LOCK_FILE)
            end)
            if okDel and deleted==true then return verifyEditingLockReadBack("{}") end
        end
        local ok,writer=pcall(function() return ms:writer(Storage.MOD_STORAGE_EDITING_LOCK_FILE) end)
        if not ok then return false,"ModStorage:writer(editing_lock) failed: "..tostring(writer) end
        local written,err=writeAllToWriter(writer,encoded)
        if not written then return false,err end
        return verifyEditingLockReadBack(encoded)
    end

    if type(getFileWriter) == "function" then
        local ok, writer = pcall(getFileWriter, Storage.LEGACY_EDITING_LOCK_FILE, true, false)
        if not ok then
            return false, "getFileWriter(editing_lock) failed: " .. tostring(writer)
        end
        local wOk, wErr = writeAllToWriter(writer, encoded)
        if not wOk then
            return false, wErr
        end
        if type(getFileReader) == "function" then
            return verifyEditingLockReadBack(encoded)
        end
        return true, nil
    end

    return false, "no file writer API available"
end

-- Only a numeric lookup token crosses the path boundary. ModStorage
-- availability errors must never redirect a write into another backend.
local function coverageIO(token,backup,value)
    if type(token)~="string" or #token>24 or not token:match("^[0-9]+_[0-9]+$") then
        return nil,"bad coverage key"
    end
    local path="coverage/" .. token .. (backup and ".bak.json" or ".json")
    if customBackend then
        if customBackend.readCoverage or customBackend.writeCoverage then
            if value then return customBackend.writeCoverage(path,value) end
            return customBackend.readCoverage(path)
        end
        customBackend.coverage=customBackend.coverage or {}
        if value then customBackend.coverage[path]=value; return true end
        return customBackend.coverage[path]
    end
    local ms,msErr=resolveModStorage(nil,true)
    if msErr then return nil,msErr end
    if not ms then return nil,"no ModStorage" end
    if value then return writeAllToWriter(ms:writer(path),value) end
    local exists=ms:exists(path)
    if exists==false then return nil end
    if exists~=true then return nil,"cannot check coverage file" end
    return readAllFromReader(ms:reader(path),Json.DEFAULT_MAX_LENGTH)
end

function Storage.coverageFile(token,backup,value)
    local ok,result,err=pcall(coverageIO,token,backup,value)
    if not ok then return nil,tostring(result) end
    return result,err
end

-- A separate preferences file never participates in pack enumeration.
local function paletteIO(text)
    if customBackend then
        if text then customBackend.palette=text; return true end
        return customBackend.palette
    end
    local ms,msErr=resolveModStorage(nil,true)
    if msErr then return nil,msErr end
    if not ms then return nil,"no ModStorage" end
    local file="style_colors.json"
    if text then return writeAllToWriter(ms:writer(file),text) end
    local exists=ms:exists(file)
    if exists==false then return nil end
    if exists~=true then return nil,"no storage status" end
    return readAllFromReader(ms:reader(file),2048)
end

function Storage.palette(text)
    local ok,result,err=pcall(paletteIO,text)
    if not ok then return nil,tostring(result) end
    return result,err
end

-- Icon browser preferences are deliberately kept outside packs and state
-- enumeration.  This uses the same ModStorage backend as the palette, while
-- remaining harmless in headless tests where no storage API is available.
local function iconPrefsIO(text)
    if customBackend then
        if text then customBackend.iconPrefs=text; return true end
        return customBackend.iconPrefs
    end
    local ms,msErr=resolveModStorage(nil,true)
    if msErr then return nil,msErr end
    if not ms then return nil,"no ModStorage" end
    local file="icon_prefs.json"
    if text then return writeAllToWriter(ms:writer(file),text) end
    local exists=ms:exists(file)
    if exists==false then return nil end
    if exists~=true then return nil,"no storage status" end
    return readAllFromReader(ms:reader(file),32768)
end

function Storage.iconPrefs(text)
    local ok,result,err=pcall(iconPrefsIO,text)
    if not ok then return nil,tostring(result) end
    return result,err
end

-- Migration journals live beside other per-save state and never participate
-- in pack enumeration.  The relative path is validated by the caller and is
-- kept below the mod-storage root on every backend.
local function migrationIO(path, text)
    if type(path) ~= "string" or path == "" or path:find("%.%.", 1, false)
        or path:find("^[\\/]", 1, false) or path:find("[\\]", 1, false) then
        return nil, "unsafe migration path"
    end
    if customBackend then
        customBackend.migrations = customBackend.migrations or {}
        if text ~= nil then
            customBackend.migrations[path] = text
            return true
        end
        return customBackend.migrations[path]
    end
    local ms, msErr = resolveModStorage(nil, true)
    if msErr then return nil, msErr end
    if not ms then return nil, "no ModStorage" end
    if text ~= nil then
        local ok, writer = pcall(function() return ms:writer(path) end)
        if not ok or not writer then return nil, "migration writer unavailable" end
        return writeAllToWriter(writer, text)
    end
    local exists = ms:exists(path)
    if exists == false then return nil end
    if exists ~= true then return nil, "cannot check migration file" end
    return readAllFromReader(ms:reader(path), Schema.LIMITS.MAX_FILE_CHARS)
end

function Storage.migrationFile(path, text)
    local ok, result, err = pcall(migrationIO, path, text)
    if not ok then return nil, tostring(result) end
    if err then return nil, err end
    return result
end

function Storage.listMigrationFiles(saveHash)
    local prefix = "migrations/" .. tostring(saveHash or "default") .. "/"
    if customBackend then
        local out = {}
        for path in pairs(customBackend.migrations or {}) do
            if path:sub(1, #prefix) == prefix then out[#out + 1] = path end
        end
        table.sort(out)
        return out
    end
    local ms, msErr = resolveModStorage("list")
    if msErr then return nil, msErr end
    if not ms then return nil, "no ModStorage" end
    local ok, raw = pcall(function() return ms:list(prefix) end)
    if not ok or raw == nil then return nil, "migration list failed" end
    local out = {}
    local sizeOk, n = pcall(function() return raw:size() end)
    if sizeOk and type(n) == "number" then
        for i = 0, n - 1 do
            local item = raw:get(i)
            if type(item) == "string" then
                local clean = item:gsub("^migrations[/\\]", "migrations/")
                if clean:sub(1, #prefix) == prefix then out[#out + 1] = clean end
            end
        end
    elseif type(raw) == "table" then
        for _, item in ipairs(raw) do
            if type(item) == "string" and item:sub(1, #prefix) == prefix then out[#out + 1] = item end
        end
    end
    table.sort(out)
    return out
end

CML.Storage = Storage
return Storage
