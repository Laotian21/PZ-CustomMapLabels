local uiText=require("CML_GlyphFallback").translate
local MapVisibility = require("CML_MapVisibility")
-- CustomMapLabels v3.0 Core -- Optional World Map Right-Click Coordinate Picker, Symbol Inspector & Author Big-Label Workbench
-- Strictly self-contained inside CustomMapLabels core (NEVER requires CustomMapLabels_Packs modules).
-- Pure ASCII source code.

local Options = require("CML_Options")
local Engine = require("CML_Engine")
local Coverage = require("CML_Coverage")
local Registry = require("CML_Registry")
local ModIndex = require("CML_ModIndex")
local AuthorStyle = require("CML_AuthorStyle")
local Picker=require("CML_MapPicker")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local DebugTool = CML.DebugTool or {}
DebugTool._installed = DebugTool._installed or false
DebugTool.DRAFT_DIR = "drafts"
DebugTool.DRAFT_FILENAME = "draft_mod_labels.json"
DebugTool.LEGACY_DRAFT_PATH = "CustomMapLabels/draft_mod_labels.json"
local Templates=require("CML_AuthorTemplates")
local Layout=require("CML_TextLayout")
DebugTool.TEMPLATE_ORDER = Templates.order

local INSPECT_RADIUS = 350
local HUGE = math.huge or (1 / 0)
local draftFileSeq = 0

local customDraftBackend = nil

function DebugTool.setDraftStorageBackend(backend)
    customDraftBackend = backend
end

function DebugTool.resetDraftStorageBackend()
    customDraftBackend = nil
end

-- Runtime string encoding detection (Kahlua2 Java UTF-16 vs standard Lua 5.1 UTF-8)
local IS_UTF16_STRING = false
do
    local ok, ch = pcall(string.char, 0x4E2D)
    if ok and type(ch) == "string" and #ch == 1 and string.byte(ch, 1) == 0x4E2D then
        IS_UTF16_STRING = true
    end
end

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= HUGE and n ~= -HUGE
end

local function trimStr(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function tr(key, ...)
    if type(getText) == "function" then
        local ok, val = pcall(uiText, key, ...)
        if ok and type(val) == "string" then
            return val
        end
    end
    return key
end

local function copyToClipboard(text)
    if Clipboard and type(Clipboard.setClipboard) == "function" then
        pcall(Clipboard.setClipboard, text)
    end
    print("[CustomMapLabels][Debug] Copied:\n" .. tostring(text))
end

-- Dual-runtime pure-ASCII JSON string escaper (encodes all non-ASCII code points as \uXXXX so
-- Chinese text written by Kahlua2 / Lua 5.1 is 100% lossless across Windows code pages).
function DebugTool.escapeJsonString(s)
    if type(s) ~= "string" then
        return '""'
    end
    local out = { '"' }
    local len = #s
    local i = 1
    while i <= len do
        local c = string.byte(s, i)
        if c == 34 then
            out[#out + 1] = '\\"'
            i = i + 1
        elseif c == 92 then
            out[#out + 1] = "\\\\"
            i = i + 1
        elseif c == 8 then
            out[#out + 1] = "\\b"
            i = i + 1
        elseif c == 12 then
            out[#out + 1] = "\\f"
            i = i + 1
        elseif c == 10 then
            out[#out + 1] = "\\n"
            i = i + 1
        elseif c == 13 then
            out[#out + 1] = "\\r"
            i = i + 1
        elseif c == 9 then
            out[#out + 1] = "\\t"
            i = i + 1
        elseif c < 32 then
            out[#out + 1] = string.format("\\u%04x", c)
            i = i + 1
        elseif c < 128 then
            out[#out + 1] = string.char(c)
            i = i + 1
        elseif IS_UTF16_STRING then
            -- N2: Validate UTF-16 surrogate pairs so lone surrogates never produce invalid UTF-8 downstream!
            if c >= 0xD800 and c <= 0xDBFF then
                local lo = (i + 1 <= len) and string.byte(s, i + 1) or nil
                if lo and lo >= 0xDC00 and lo <= 0xDFFF then
                    out[#out + 1] = string.format("\\u%04x\\u%04x", c, lo)
                    i = i + 2
                else
                    out[#out + 1] = "\\ufffd"
                    i = i + 1
                end
            elseif c >= 0xDC00 and c <= 0xDFFF then
                out[#out + 1] = "\\ufffd"
                i = i + 1
            else
                out[#out + 1] = string.format("\\u%04x", c)
                i = i + 1
            end
        else
            -- Standard Lua 5.1 UTF-8 decoding -> \uXXXX (or surrogate pair for > U+FFFF)
            local cp = nil
            local step = 1
            if c >= 0xC2 and c <= 0xDF and i + 1 <= len then
                local b2 = string.byte(s, i + 1)
                if b2 >= 0x80 and b2 <= 0xBF then
                    cp = (c - 0xC0) * 64 + (b2 - 0x80)
                    step = 2
                end
            elseif c >= 0xE0 and c <= 0xEF and i + 2 <= len then
                local b2 = string.byte(s, i + 1)
                local b3 = string.byte(s, i + 2)
                if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then
                    cp = (c - 0xE0) * 4096 + (b2 - 0x80) * 64 + (b3 - 0x80)
                    step = 3
                end
            elseif c >= 0xF0 and c <= 0xF4 and i + 3 <= len then
                local b2 = string.byte(s, i + 1)
                local b3 = string.byte(s, i + 2)
                local b4 = string.byte(s, i + 3)
                if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                    cp = (c - 0xF0) * 262144 + (b2 - 0x80) * 4096 + (b3 - 0x80) * 64 + (b4 - 0x80)
                    step = 4
                end
            end
            if cp then
                if cp >= 0xD800 and cp <= 0xDFFF then
                    out[#out + 1] = "\\ufffd"
                elseif cp <= 0xFFFF then
                    out[#out + 1] = string.format("\\u%04x", cp)
                elseif cp <= 0x10FFFF then
                    local u = cp - 0x10000
                    local hi = 0xD800 + math.floor(u / 1024)
                    local lo = 0xDC00 + (u % 1024)
                    out[#out + 1] = string.format("\\u%04x\\u%04x", hi, lo)
                else
                    out[#out + 1] = "\\ufffd"
                end
            else
                out[#out + 1] = "\\ufffd"
            end
            i = i + step
        end
    end
    out[#out + 1] = '"'
    return table.concat(out)
end

function DebugTool.formatJsonSnippet(worldX, worldY, zoom)
    local x = math.floor(worldX + 0.5)
    local y = math.floor(worldY + 0.5)
    return string.format(
        '{\n  "key": "MapLabel_TODO",\n  "x": %d,\n  "y": %d,\n  "type": "Town",\n  "scale": 3.0,\n  "text": { "en": "TODO", "cn": "TODO" }\n}',
        x, y
    )
end

function DebugTool.formatLuaSnippet(worldX, worldY)
    local x = math.floor(worldX + 0.5)
    local y = math.floor(worldY + 0.5)
    return string.format(
        '{ key = "MapLabel_TODO", x = %d, y = %d, type = "Town", scale = 3.0 },',
        x, y
    )
end

function DebugTool.sanitizeLogicalId(raw)
    local s = trimStr(raw):lower():gsub("[^a-z0-9]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    if s == "" then
        return "new_map_mod"
    end
    if #s > 48 then
        s = s:sub(1, 48):gsub("_+$", "")
    end
    return s
end

function DebugTool.suggestLabelKey(raw)
    local base = trimStr(raw)
    base = base:gsub("^MapLabel_", "")
    local parts = {}
    for word in base:gmatch("[A-Za-z0-9]+") do
        parts[#parts + 1] = word:sub(1, 1):upper() .. word:sub(2)
    end
    local joined = table.concat(parts, "_")
    if joined == "" then
        joined = "NewLocation"
    end
    if #joined > 48 then
        joined = joined:sub(1, 48)
    end
    return "MapLabel_" .. joined
end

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

-- Discovers currently activated mods, highlighting uncataloged ([NEW]) mods first for quick authoring.
function DebugTool.getActivatedModCandidates()
    local catalogByNorm,exact = {},{}
    for _, me in ipairs(Registry.mods or {}) do
        for _, mid in ipairs(me.modIds or {}) do
            local norm = ModIndex.normalizeModId(mid)
            local id=Registry.trimLeadingSlash(mid)
            local entries=exact[id] or {}
            exact[id]=entries
            if entries[#entries]~=me then entries[#entries+1]=me end
            if norm ~= "" then
                if catalogByNorm[norm]==nil then catalogByNorm[norm]=me
                elseif catalogByNorm[norm]~=me then catalogByNorm[norm]=false end
            end
        end
    end

    local out = {}
    local seen = {}
    if type(getActivatedMods) ~= "function" then
        return out
    end
    local okList, listObj = pcall(getActivatedMods)
    if not okList or not listObj then
        return out
    end
    local okSz, sz = safeCall(listObj, "size")
    if not okSz or type(sz) ~= "number" then
        return out
    end

    local active=ModIndex.build(listObj)
    for i = 0, sz - 1 do
        local okGet, rawId = pcall(function() return listObj:get(i) end)
        if okGet and type(rawId) == "string" and rawId ~= "" then
            local cleanId = Registry.trimLeadingSlash(rawId)
            local norm = ModIndex.normalizeModId(cleanId)
            if cleanId ~= "" and not seen[cleanId]
                and norm ~= "custommaplabels" and norm ~= "custommaplabelspacks"
            then
                seen[cleanId] = true
                local name = cleanId
                local workshopId = ""
                if type(getModInfoByID) == "function" then
                    local okInfo, info = pcall(getModInfoByID, rawId)
                    if not okInfo or not info then
                        okInfo, info = pcall(getModInfoByID, cleanId)
                    end
                    if okInfo and info then
                        local okN, n = safeCall(info, "getName")
                        if okN and type(n) == "string" and n ~= "" then name = n end
                        local okW, w = safeCall(info, "getWorkshopID")
                        if okW and type(w) == "string" and w:find("^[0-9]+$") then workshopId = w end
                    end
                end
                local matches=exact[cleanId]
                local fallback=active.complete and active.normalizedCount[norm]==1 and catalogByNorm[norm]
                local function addCandidate(existing)
                    out[#out+1]={
                        modId=cleanId,name=name,
                        workshopId=(existing and existing.workshopId and existing.workshopId~="") and existing.workshopId or workshopId,
                        isCataloged=existing~=nil,
                        isMap=existing~=nil or CML.MapIndex.hasMapData(rawId),
                        logicalId=existing and existing.id or DebugTool.sanitizeLogicalId(cleanId),
                    }
                end
                if matches then
                    for _,entry in ipairs(matches) do addCandidate(entry) end
                else addCandidate(fallback or nil) end
            end
        end
    end

    table.sort(out, function(a, b)
        if a.isCataloged ~= b.isCataloged then
            return not a.isCataloged -- [NEW] uncataloged mods first
        end
        if a.modId==b.modId then return a.logicalId<b.logicalId end
        return a.modId:lower() < b.modId:lower()
    end)
    return out
end

-- =========================================================================
-- Draft JSON Serialization & ModStorage Persistence (draft_mod_labels.json)
-- =========================================================================

local function readLabelName(label, lang)
    local draft = Engine._draftTranslations[label.key] or Engine.buildNames[label.key]
    if draft and draft[lang] then return draft[lang] end
    if label.text and label.text[lang] then return label.text[lang] end
    local field = "UI_CML_Author_" .. lang .. "_" .. label.key
    local value = getTextOrNull and getTextOrNull(field)
    if value and value ~= field then return value end
    return (getTextOrNull and getTextOrNull(label.key)) or ""
end

local function makeLabelRow(scope, id, label, source, displayKey)
    local props = Registry.buildLabelProps(label)
    return {
        scope = scope, id = id, source = source, key = label.key, rawLabel = label,
        x = label.x, y = label.y, scale = props.scale, type = label.type or "POI",
        textCn = readLabelName(displayKey or label, "cn"),
        textEn = readLabelName(displayKey or label, "en"),
        minZoom = props.minZoom, maxZoom = props.maxZoom,
    }
end

function DebugTool.listMapLabels(scope, x, y, owner)
    local rows = {}
    local function add(row)
        local dx, dy = row.x - x, row.y - y
        row.dist = dx * dx + dy * dy
        rows[#rows + 1] = row
    end
    if scope == "mod" then
        local active = Engine.buildActivatedModsIndex()
        for _, entry in ipairs(Registry.mods) do
            if (not owner or owner == entry.id) and Engine.isAnyModIdActivated(entry.modIds, active) then
                for _, label in ipairs(entry.labels) do
                    add(makeLabelRow(scope, entry.id, label, entry.modIds[1]))
                end
            end
        end
    elseif scope == "extra" then
        for _, group in ipairs(Registry.vanillaGroups) do
            for _, label in ipairs(group.labels) do
                add(makeLabelRow(scope, group.id, label, group.id))
            end
        end
    elseif scope == "vanilla" then
        for id, orig in pairs(Engine.activeSites) do
            local site = Engine.vanillaSites[id]
            local label = site.override or {
                key = "MapLabel_CML_Vanilla_" .. id, x = orig.x, y = orig.y,
                type = Templates.fromLayer(site.layerID), scale = orig.scale,
            }
            local sourceLabel = not site.override and { key = site.sourceKey } or nil
            local row = makeLabelRow(scope, id, label, site.sourceKey, sourceLabel)
            row.type=Templates.fromLayer(site.layerID)
            row.minZoom, row.maxZoom = label.minZoom or orig.minZoom, label.maxZoom or orig.maxZoom
            add(row)
        end
    end
    table.sort(rows, function(a,b)
        if a.dist ~= b.dist then return a.dist < b.dist end
        if a.id ~= b.id then return a.id < b.id end
        return a.key < b.key
    end)
    return rows
end

local function encodeStyleFields(lbl)
    local out={}
    for _,k in ipairs(AuthorStyle.fields) do
        if lbl[k]~=nil then out[#out+1]=',"'..k..'":'..tostring(lbl[k]) end
    end
    return table.concat(out)
end

local function encodeDraftSingleLine(rec)
    local esc = DebugTool.escapeJsonString
    local modIdsParts = {}
    for i = 1, #rec.modIds do
        modIdsParts[i] = esc(rec.modIds[i])
    end
    local lbl = rec.label
    local parts = {
        '{"id":', esc(rec.id),
        ',"scope":', esc(rec.scope or "mod"),
        ',"name":{"en":', esc(rec.name.en), ',"cn":', esc(rec.name.cn), '}',
        ',"workshopId":', esc(rec.workshopId or ""),
        ',"modIds":[', table.concat(modIdsParts, ","), ']',
        ',"label":{"key":', esc(lbl.key),
        ',"x":', tostring(lbl.x),
        ',"y":', tostring(lbl.y),
        ',"type":', esc(lbl.type),
        ',"scale":', tostring(lbl.scale), encodeStyleFields(lbl),
        ',"text":{"en":', esc(lbl.text.en), ',"cn":', esc(lbl.text.cn), '}}}',
    }
    return table.concat(parts)
end

function DebugTool.formatModEntryJson(rec)
    if rec.scope and rec.scope ~= "mod" then return encodeDraftSingleLine(rec) end
    local esc = DebugTool.escapeJsonString
    local lbl = rec.label
    local modIdsParts = {}
    for i = 1, #rec.modIds do
        modIdsParts[i] = esc(rec.modIds[i])
    end
    return table.concat({
        "{\n",
        '  "id": ', esc(rec.id), ",\n",
        '  "name": { "en": ', esc(rec.name.en), ', "cn": ', esc(rec.name.cn), " },\n",
        '  "workshopId": ', esc(rec.workshopId or ""), ",\n",
        '  "modIds": [ ', table.concat(modIdsParts, ", "), " ],\n",
        '  "labels": [\n',
        "    {\n",
        '      "key": ', esc(lbl.key), ",\n",
        '      "x": ', tostring(lbl.x), ",\n",
        '      "y": ', tostring(lbl.y), ",\n",
        '      "type": ', esc(lbl.type), ",\n",
        '      "scale": ', tostring(lbl.scale), encodeStyleFields(lbl), ",\n",
        '      "text": { "en": ', esc(lbl.text.en), ', "cn": ', esc(lbl.text.cn), " }\n",
        "    }\n",
        "  ]\n",
        "}",
    })
end

local function normalizeDraftNewlines(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("\n+$", ""))
end

-- B5: Strictly distinguish missing file vs IOException (exists=true & reader=nil MUST fail closed as io_error!).
local function readDraftFileRaw()
    if customDraftBackend then
        if type(customDraftBackend.read) == "function" then
            local ok, content, err = pcall(customDraftBackend.read)
            if not ok then return nil, tostring(content), "io_error" end
            if err then return nil, tostring(err), "io_error" end
            if content == nil then return nil, nil, "missing" end
            return content, nil, "ok"
        end
        return nil, nil, "missing"
    end

    if type(getModStorage) == "function" then
        local okMs, ms = pcall(getModStorage)
        if not okMs or not ms or not ms.reader or not ms.exists then
            return nil,"ModStorage unavailable","io_error"
        end
        local okEx,ex=pcall(function() return ms:exists(DebugTool.DRAFT_FILENAME) end)
        if not okEx or type(ex)~="boolean" then return nil,"unknown draft file status","io_error" end
        if not ex then return nil,nil,"missing" end
        local okRd,reader=pcall(function() return ms:reader(DebugTool.DRAFT_FILENAME) end)
        if not okRd or not reader then return nil,"cannot read existing drafts (IOException)","io_error" end
        local lines = {}
        local okLoop, errLoop = pcall(function()
            while true do
                local line = reader:readLine()
                if line == nil then break end
                lines[#lines + 1] = line
            end
        end)
        pcall(function() if reader.close then reader:close() end end)
        if not okLoop then
            return nil, tostring(errLoop), "io_error"
        end
        return table.concat(lines, "\n"), nil, "ok"
    end

    if type(getFileReader) == "function" then
        local okRd, reader = pcall(getFileReader, DebugTool.LEGACY_DRAFT_PATH, false)
        if not okRd then
            return nil, "getFileReader(drafts) failed: " .. tostring(reader), "io_error"
        end
        if not reader then
            return nil, nil, "missing"
        end
        local lines = {}
        local okLoop, errLoop = pcall(function()
            while true do
                local line = reader:readLine()
                if line == nil then break end
                lines[#lines + 1] = line
            end
        end)
        pcall(function() if reader.close then reader:close() end end)
        if not okLoop then
            return nil, tostring(errLoop), "io_error"
        end
        return table.concat(lines, "\n"), nil, "ok"
    end

    return nil, nil, "missing"
end

local function writeDraftFileRaw(content)
    local function verifyReadBack()
        if customDraftBackend and (type(customDraftBackend.read) ~= "function" or customDraftBackend.skipReadBack) then
            return true, nil
        end
        local rb, rbErr, rbKind = readDraftFileRaw()
        if rbKind == "io_error" or rbErr then
            return false, "draft write read-back failed: " .. tostring(rbErr)
        end
        if normalizeDraftNewlines(rb) ~= normalizeDraftNewlines(content) then
            return false, "draft write verification failed (read-back mismatch)"
        end
        return true, nil
    end

    if customDraftBackend then
        if type(customDraftBackend.write) ~= "function" then
            return false, "draft backend has no write()"
        end
        local ok, res, err = pcall(customDraftBackend.write, content)
        if not ok then return false, tostring(res) end
        if res == false then return false, err or "write returned false" end
        return verifyReadBack()
    end

    if type(getModStorage) == "function" then
        local okMs, ms = pcall(getModStorage)
        if okMs and ms and ms.writer then
            local okWr, writer = pcall(function() return ms:writer(DebugTool.DRAFT_FILENAME) end)
            if not okWr or not writer then
                return false, "ModStorage:writer failed: " .. tostring(writer)
            end
            local okW, wErr = pcall(function() writer:write(content) end)
            local okC, cErr = pcall(function() if writer.close then writer:close() end end)
            if not okW then return false, tostring(wErr) end
            if not okC then return false, tostring(cErr) end
            if ms.reader then
                return verifyReadBack()
            end
            return true, nil
        end
    end

    if type(getFileWriter) == "function" then
        local okWr, writer = pcall(getFileWriter, DebugTool.LEGACY_DRAFT_PATH, true, false)
        if not okWr or not writer then
            return false, "getFileWriter failed: " .. tostring(writer)
        end
        local okW, wErr = pcall(function() writer:write(content) end)
        local okC, cErr = pcall(function() if writer.close then writer:close() end end)
        if not okW then return false, tostring(wErr) end
        if not okC then return false, tostring(cErr) end
        if type(getFileReader) == "function" then
            return verifyReadBack()
        end
        return true, nil
    end

    return false, "no file writer API available"
end

-- I4: Strict line validator for legacy single-file fallback - rejects ANY truncated/malformed line instead of silently dropping!
local function extractExistingDraftLines(rawText)
    local out = {}
    if type(rawText) ~= "string" then
        return out, nil
    end
    local stripped = trimStr(rawText)
    if stripped == "" or stripped == "[]" then
        return out, nil
    end
    for line in (rawText .. "\n"):gmatch("([^\r\n]*)\r?\n") do
        local t = trimStr(line)
        if t ~= "" and t ~= "[" and t ~= "]" then
            local clean = t:gsub(",$", "")
            if clean:sub(1, 1) == "{" and clean:sub(-1) == "}" then
                out[#out + 1] = clean
            else
                return nil, "existing draft file contains truncated or corrupted line; refusing to overwrite"
            end
        end
    end
    if #out == 0 then
        return nil, "existing draft file is non-empty and unrecognized; refusing to overwrite"
    end
    return out, nil
end

-- I4: Write each draft to an independent unique file under ModStorage/drafts/draft_<ts>_<seq>.json,
-- verify full read-back BEFORE writing the companion .ready marker so Python NEVER consumes a draft
-- while Lua is still writing or verifying it!
local function writeIndependentModStorageDraft(singleLineJson)
    if customDraftBackend or type(getModStorage) ~= "function" then
        return nil, nil -- Not applicable; caller falls back to legacy/custom single-file queue
    end
    local okMs, ms = pcall(getModStorage)
    if not okMs or not ms or not ms.writer or not ms.reader or not ms.exists then
        return false,"ModStorage unavailable"
    end

    local ts = (type(getTimestampMs) == "function") and (select(2, pcall(getTimestampMs)) or 0) or math.floor((os.clock and os.clock() or 0) * 1000)
    local basePath, relPath, readyPath
    for _ = 1, 64 do
        draftFileSeq = draftFileSeq + 1
        basePath = DebugTool.DRAFT_DIR .. "/draft_" .. tostring(ts) .. "_" .. tostring(draftFileSeq)
        relPath = basePath .. ".json"
        readyPath = basePath .. ".ready"
        local ok,e1,e2=pcall(function() return ms:exists(relPath),ms:exists(readyPath) end)
        if not ok or type(e1)~="boolean" or type(e2)~="boolean" then
            return false,"cannot verify draft filename"
        end
        if not e1 and not e2 then break end
        relPath=nil
    end
    if not relPath then return false,"no unused draft filename" end

    local content = "[\n  " .. singleLineJson .. "\n]\n"
    local normalizedContent = normalizeDraftNewlines(content)
    local okWr, writer = pcall(function() return ms:writer(relPath) end)
    if not okWr or not writer then
        return false, "ModStorage:writer(" .. relPath .. ") failed: " .. tostring(writer)
    end
    local okW, wErr = pcall(function() writer:write(content) end)
    local okC, cErr = pcall(function() if writer.close then writer:close() end end)
    if not okW then return false, tostring(wErr) end
    if not okC then return false, tostring(cErr) end

    if ms.reader then
        local okRd, reader = pcall(function() return ms:reader(relPath) end)
        if not okRd or not reader then
            return false, "draft write read-back failed for " .. relPath
        end
        local rbLines = {}
        local okLoop, errLoop = pcall(function()
            while true do
                local line = reader:readLine()
                if line == nil then break end
                rbLines[#rbLines + 1] = line
            end
        end)
        pcall(function() if reader.close then reader:close() end end)
        if not okLoop then
            return false, "draft read-back error: " .. tostring(errLoop)
        end
        if normalizeDraftNewlines(table.concat(rbLines, "\n")) ~= normalizedContent then
            return false, "draft write read-back mismatch for " .. relPath
        end
    end

    -- Write companion .ready marker ONLY AFTER payload write and read-back verification succeeded!
    local readyPayload = "ready:" .. tostring(#normalizedContent) .. "\n"
    local okRWr, rWriter = pcall(function() return ms:writer(readyPath) end)
    if not okRWr or not rWriter then
        return false, "ModStorage:writer(" .. readyPath .. ") failed: " .. tostring(rWriter)
    end
    local okRW, rwErr = pcall(function() rWriter:write(readyPayload) end)
    local okRC, rcErr = pcall(function() if rWriter.close then rWriter:close() end end)
    if not okRW then return false, tostring(rwErr) end
    if not okRC then return false, tostring(rcErr) end

    if ms.reader then
        local okRRd, rReader = pcall(function() return ms:reader(readyPath) end)
        if not okRRd or not rReader then
            return false, "draft ready-marker read-back failed for " .. readyPath
        end
        local rLines = {}
        local okRLoop, errRLoop = pcall(function()
            while true do
                local line = rReader:readLine()
                if line == nil then break end
                rLines[#rLines + 1] = line
            end
        end)
        pcall(function() if rReader.close then rReader:close() end end)
        if not okRLoop then
            return false, "draft ready-marker read-back error: " .. tostring(errRLoop)
        end
        if normalizeDraftNewlines(table.concat(rLines, "\n")) ~= normalizeDraftNewlines(readyPayload) then
            return false, "draft ready-marker read-back mismatch for " .. readyPath
        end
    end
    return true, nil, relPath
end

-- Coordinates and the empty-name fallback are useful for preview only.
-- Keep genuine names such as NewAlbany and bound legacy records editable.
local function placeholderKey(key)
    key=trimStr(key):lower():gsub("^maplabel_","")
    return key=="" or key=="newlocation" or key:match("^newlocation_%d+$")
        or key:match("^new_%d+_%d+$") or key:match("^new_%d+_%d+_%d+$")
end

function DebugTool.validateDraftInput(draft,preview)
    if type(draft) ~= "table" then
        return nil, "draft input must be a table"
    end
    local logicalId = trimStr(draft.id)
    if logicalId == "" or not logicalId:find("^[A-Za-z0-9_%-]+$") or #logicalId > 64 then
        return nil, "Logical ID must be ASCII letters/digits/_/- (1..64 chars)"
    end
    local modId = Registry.trimLeadingSlash(trimStr(draft.modId))
    local scope = draft.scope or "mod"
    if scope ~= "mod" and scope ~= "extra" and scope ~= "vanilla" then return nil, "Unknown scope" end
    if scope == "mod" and modId == "" then
        return nil, "Mod ID is required"
    end
    local workshopId = trimStr(draft.workshopId or "")
    if workshopId ~= "" and not workshopId:find("^[0-9]+$") then
        return nil, "Workshop ID must be numeric digits only (or blank)"
    end
    local key = trimStr(draft.key)
    if not preview and draft.createNew and placeholderKey(key) then
        return nil,tr("UI_CML_Draft_ReplacePlaceholder")
    end
    if key == "" then
        return nil, "Label Key is required"
    end
    if not key:find("^MapLabel_") then
        key = "MapLabel_" .. key
    end
    if not key:find("^MapLabel_[A-Za-z0-9_]+$") or #key > 80 then
        return nil, "Label Key must be ASCII letters/digits/_"
    end
    if draft.createNew then
        local exact, lower = Registry.getAllManagedKeys()
        if exact[key] or lower[key:lower()] or Registry.isRewriteKey(key) or key:find("^MapLabel_CML_Vanilla_") then
            return nil, tr("UI_CML_Draft_KeyUsed")
        end
        for _, site in pairs(Engine.vanillaSites) do
            if site.sourceKey == key then return nil, tr("UI_CML_Draft_KeyUsed") end
        end
    end
    if scope == "vanilla" then
        if not Engine.activeSites[logicalId] or key ~= "MapLabel_CML_Vanilla_" .. logicalId then
            return nil, tr("UI_CML_Draft_Locked")
        end
    elseif scope == "extra" then
        local group = Registry.vanillaGroups[Registry.vanillaGroupsById[logicalId]]
        local exists = false
        for _, item in ipairs(group and group.labels or {}) do
            if item.key == key then exists = true end
        end
        if not exists then return nil, tr("UI_CML_Draft_Locked") end
    end
    local xNum = tonumber(draft.x)
    local yNum = tonumber(draft.y)
    if not isFinite(xNum) or not isFinite(yNum) or math.abs(xNum) > 100000 or math.abs(yNum) > 100000 then
        return nil, "World coordinates x and y must be valid numbers"
    end
    local tplType = trimStr(draft.type or "Town")
    if not Registry.resolveTemplate(tplType) then
        return nil, "Unknown template type: " .. tostring(tplType)
    end
    local tpl = Registry.resolveTemplate(tplType)
    local scaleNum = tonumber(draft.scale)
    if not isFinite(scaleNum) or scaleNum <= 0 or scaleNum > 50 then
        if draft.scale ~= nil then return nil, tr("UI_CML_Draft_InvalidScale") end
        scaleNum = (tpl and tpl.scale) or 3.0
    end
    local textCn = trimStr(draft.textCn or "")
    local textEn = trimStr(draft.textEn or "")
    if textCn == "" and textEn == "" then
        return nil, "At least one of Chinese Name or English Name is required"
    end
    if textEn == "" then textEn = textCn end
    if textCn == "" then textCn = textEn end

    local modNameEn = trimStr(draft.modNameEn or "")
    local modNameCn = trimStr(draft.modNameCn or "")
    if modNameEn == "" then modNameEn = textEn end
    if modNameCn == "" then modNameCn = textCn end

    local rec = {
        id = logicalId,
        scope = scope,
        name = { en = modNameEn, cn = modNameCn },
        workshopId = workshopId,
        modIds = scope == "mod" and { modId } or {},
        label = {
            key = key,
            x = math.floor(xNum + 0.5),
            y = math.floor(yNum + 0.5),
            type = tplType,
            scale = scaleNum,
            text = { en = textEn, cn = textCn },
        },
    }
    if not AuthorStyle.validate(rec.label,draft.style) then return nil,tr("UI_CML_AStyle_Invalid") end
    return rec,nil
end

local function mergeLabel(old, edit)
    local result = {}
    for k, v in pairs(old) do result[k] = v end
    for k, v in pairs(edit) do result[k] = v end
    return result
end

local function updateModPreview(rec)
    local existingIdx = Registry.modsById[rec.id]
    local existing = existingIdx and Registry.mods[existingIdx] or nil

    local mergedModIds = {}
    local seenMod = {}
    local function addModId(m)
        local clean = Registry.trimLeadingSlash(m)
        if clean ~= "" and not seenMod[clean] then
            seenMod[clean] = true
            mergedModIds[#mergedModIds + 1] = clean
        end
    end
    if existing then
        for _, m in ipairs(existing.modIds or {}) do addModId(m) end
    end
    for _, m in ipairs(rec.modIds or {}) do addModId(m) end

    local mergedLabels = {}
    local replaced = false
    if existing then
        for _, lbl in ipairs(existing.labels or {}) do
            if lbl.key == rec.label.key then
                mergedLabels[#mergedLabels + 1] = mergeLabel(lbl, rec.label)
                replaced = true
            else
                mergedLabels[#mergedLabels + 1] = lbl
            end
        end
    end
    if not replaced then
        mergedLabels[#mergedLabels + 1] = mergeLabel({},rec.label)
    end

    Registry.previewMod({
        id = rec.id,
        workshopId = (rec.workshopId ~= "" and rec.workshopId) or (existing and existing.workshopId) or "",
        modIds = mergedModIds,
        labels = mergedLabels,
    })
end

local function registerDraftLivePreview(rec, mapUI)
    if rec.scope == "vanilla" then
        local site=Engine.vanillaSites[rec.id]
        site.override=mergeLabel(site.override or {},rec.label)
    elseif rec.scope == "extra" then
        local group = Registry.vanillaGroups[Registry.vanillaGroupsById[rec.id]]
        for i, label in ipairs(group.labels) do
            if label.key == rec.label.key then group.labels[i] = mergeLabel(label, rec.label) end
        end
    else
        updateModPreview(rec)
    end
    Engine.setDraftTranslation(rec.label.key, rec.label.text.cn, rec.label.text.en)

    local targetMap = mapUI or ISWorldMap_instance
    if targetMap then
        return Engine.sync(targetMap)
    end
end

local function persistDraft(singleLine)

    -- Prefer independent per-draft file under ModStorage/drafts/ (zero shared-file race with Python watcher!)
    -- If legacy draft_mod_labels.json exists and fails to read (IOException), still fail closed cleanly (B5).
    local prevRaw, readErr, readKind = readDraftFileRaw()
    if readKind == "io_error" or readErr then
        return false, "failed to read existing drafts: " .. tostring(readErr), nil
    end

    local indOk, indErr = writeIndependentModStorageDraft(singleLine)
    if indOk == false then
        return false, "failed to write draft file: " .. tostring(indErr), nil
    end
    if indOk == nil then
        -- Custom test backend or legacy fallback (no ModStorage): append to single queue file with strict validation
        local lines, parseErr = extractExistingDraftLines(prevRaw)
        if not lines then
            return false, parseErr, nil
        end
        lines[#lines + 1] = singleLine
        local newContent = "[\n  " .. table.concat(lines, ",\n  ") .. "\n]\n"

        local wOk, wErr = writeDraftFileRaw(newContent)
        if not wOk then
            return false, "failed to write draft file: " .. tostring(wErr), nil
        end
    end

    return true
end

-- Validates, persists to atomic ModStorage drafts/draft_<ts>_<seq>.json (or fallback queue),
-- and renders live WYSIWYG preview on mapUI immediately!
function DebugTool.saveModLabelDraft(draft, mapUI)
    local rec, valErr = DebugTool.validateDraftInput(draft)
    if not rec then
        return false, valErr, nil
    end

    -- Validate the effective range after merging sparse fields. Keep old
    -- records readable so they can be corrected in the range editor.
    local raw=draft.boundLabel or {}
    local lo,hi=Templates.bounds(rec.label.type)
    if not Templates.valid(rec.label.type,rec.label.minZoom or raw.minZoom or lo,
            rec.label.maxZoom or raw.maxZoom or hi) then
        return false,tr("UI_CML_AStyle_Outside"),nil
    end
    local singleLine = encodeDraftSingleLine(rec)
    local ok,err=persistDraft(singleLine)
    if not ok then return false,err,nil end
    local synced = registerDraftLivePreview(rec, mapUI)
    return true, nil, rec, synced
end

-- =========================================================================
-- Symbol Inspector (Console)
-- =========================================================================

function DebugTool.inspectNearbySymbols(mapUI, worldX, worldY)
    if not mapUI or not mapUI.javaObject then
        return
    end
    local mapAPI = mapUI.javaObject:getAPIv3()
    if not mapAPI then
        return
    end
    local symAPI = mapAPI:getSymbolsAPIv2()
    if not symAPI then
        return
    end

    local zoom = mapAPI.getZoomF and mapAPI:getZoomF() or 0
    print(string.format(
        "[CustomMapLabels][Debug] Inspecting symbols within %d tiles of (x=%d, y=%d, zoom=%.2f):",
        INSPECT_RADIUS, math.floor(worldX + 0.5), math.floor(worldY + 0.5), zoom
    ))

    local found = 0
    for i = 0, symAPI:getSymbolCount() - 1 do
        local sym = symAPI:getSymbolByIndex(i)
        if sym and ((sym.isText and sym:isText()) or (sym.isTexture and sym:isTexture())) then
            local sx = sym:getWorldX()
            local sy = sym:getWorldY()
            local dx = sx - worldX
            local dy = sy - worldY
            if (dx * dx + dy * dy) <= (INSPECT_RADIUS * INSPECT_RADIUS) then
                found = found + 1
                local isShared = (sym.isShared and sym:isShared()) or false
                if sym.isTexture and sym:isTexture() then
                    print(string.format(
                        "  #%d [TEX] symbolId=%q pos=(%d,%d) scale=%.3f rot=%.1f zoom=[%.1f..%.1f] user=%s shared=%s",
                        i,
                        tostring(sym:getSymbolID()),
                        math.floor(sx + 0.5),
                        math.floor(sy + 0.5),
                        sym:getScale(),
                        sym:getRotation(),
                        sym:getMinZoom(),
                        sym:getMaxZoom(),
                        tostring(sym:isUserDefined()),
                        tostring(isShared)
                    ))
                else
                    print(string.format(
                        "  #%d [TXT] key=%q text=%q layer=%q pos=(%d,%d) scale=%.3f rot=%.1f zoom=[%.1f..%.1f] user=%s shared=%s",
                        i,
                        tostring(sym:getUntranslatedText()),
                        tostring(sym.getTranslatedText and sym:getTranslatedText() or nil),
                        tostring(sym:getLayerID()),
                        math.floor(sx + 0.5),
                        math.floor(sy + 0.5),
                        sym:getScale(),
                        sym:getRotation(),
                        sym:getMinZoom(),
                        sym:getMaxZoom(),
                        tostring(sym:isUserDefined()),
                        tostring(isShared)
                    ))
                end
            end
        end
    end

    if found == 0 then
        print("[CustomMapLabels][Debug] No symbols found within radius.")
    end
end

-- =========================================================================
-- In-Game Author Big-Label Workbench Window (CML_ModLabelDraftWindow)
-- =========================================================================

local getCoreFontHeight=Layout.getFontHeight
local measureCoreTextW=Layout.measureTextWidth

-- Fit once per list refresh. Cut only at complete Unicode characters.
local function fitListLine(font, text, width)
    if measureCoreTextW(font, text) <= width then return text end
    local suffix = "..."
    if measureCoreTextW(font, suffix) > width then return "" end
    local lo, hi, best = 0, #text, ""
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local cut = mid
        if IS_UTF16_STRING then
            local b = cut > 0 and text:byte(cut) or 0
            if b >= 0xD800 and b <= 0xDBFF then cut = cut - 1 end
        else
            while cut > 0 and cut < #text do
                local b = text:byte(cut + 1)
                if b < 128 or b >= 192 then break end
                cut = cut - 1
            end
        end
        local prefix = text:sub(1, cut)
        if measureCoreTextW(font, prefix .. suffix) <= width then
            best, lo = prefix, mid + 1
        else
            hi = mid - 1
        end
    end
    return best .. suffix
end

local function nowCoreMs()
    if type(getTimestampMs) == "function" then
        local ok, ms = pcall(getTimestampMs)
        if ok and type(ms) == "number" then
            return ms
        end
    end
    return math.floor((os.clock and os.clock() or 0) * 1000)
end

local buildDraftWindowClass = require("CML_WorkbenchWindow").bind(DebugTool, {
    cml = CML,
    tr = tr,
    isFinite = isFinite,
    trimStr = trimStr,
    copyToClipboard = copyToClipboard,
    readLabelName = readLabelName,
    placeholderKey = placeholderKey,
    encodeDraftSingleLine = encodeDraftSingleLine,
    persistDraft = persistDraft,
    fitListLine = fitListLine,
    nowCoreMs = nowCoreMs,
})

function DebugTool.pickCoverage(ui)
    return Picker.inspect(ui,getCoreFontHeight(UIFont.Small),fitListLine,measureCoreTextW,function(map,x,y)
        local w=map._cmlCoverage
        if not w then return DebugTool.openCoverage(map,x,y) end
        w.wx,w.wy,w.report,w.group=x,y,nil,nil
        w.title=tr("UI_CML_Coverage_Title")
        w:refresh()
        w:bringToTop()
    end)
end

function DebugTool.openCoverage(ui,x,y)
    if not ui or ui._cmlDraftWindow or ui._cmlPackManagerWin then return nil end
    return Coverage.open(ui,x,y,fitListLine)
end

function DebugTool.openDiagnostics(ui)
    if not ui or ui._cmlDraftWindow or ui._cmlPackManagerWin then return nil end
    return Coverage.open(ui,nil,nil,fitListLine,true)
end

function DebugTool.openModLabelWorkbench(mapUI, worldX, worldY, preferencesOnly)
    local targetMap = mapUI or ISWorldMap_instance
    local previous=targetMap and targetMap._cmlDraftWindow
    if previous and previous.mayLeaveForm and not previous:mayLeaveForm() then return nil end
    if targetMap and targetMap._cmlTextDiagnostics then targetMap._cmlTextDiagnostics:close() end
    if targetMap and targetMap._cmlCoverage then targetMap._cmlCoverage:close() end
    if targetMap and targetMap._cmlDraftWindow then
        targetMap._cmlDraftWindow:close()
    end
    local Cls = buildDraftWindowClass()
    if not Cls then
        return nil
    end
    local fontH = getCoreFontHeight(UIFont and UIFont.Small)
    local rowGap = math.max(26, fontH + 10) + 8
    local sw = (getCore and getCore():getScreenWidth()) or (targetMap and targetMap.width) or 1280
    local sh = (getCore and getCore():getScreenHeight()) or (targetMap and targetMap.height) or 720
    local w = math.min(sw - 40, math.max(preferencesOnly and 610 or 690, fontH * 34))
    local h = math.min(sh - 40, math.max(410, math.max(24, fontH + 8) + 10 * rowGap + fontH * 2 + 86))
    if not preferencesOnly then h=math.min(sh-40,h+76) end
    local x = math.max(16, sw-w-16)
    local y
    y,h=Layout.mapPanelBounds({height=sh},fontH,h,math.max(330,rowGap*6+fontH*4))
    y=math.max(16,y)
    if preferencesOnly and not ISScrollingListBox then return nil end
    local win = Cls:new(x, y, w, h, targetMap, worldX, worldY, preferencesOnly)
    win.preferencesOnly=preferencesOnly==true
    win:initialise()
    win:addToUIManager()
    if win.setAlwaysOnTop then win:setAlwaysOnTop(true) end
    if win.bringToTop then win:bringToTop() end
    if targetMap then
        targetMap._cmlDraftWindow = win
    end
    return win
end

function DebugTool.hasOpenWorkbench(mapUI)
    local target = mapUI or ISWorldMap_instance
    if target and target._cmlAuthorStyle then return true end
    return target ~= nil and target._cmlDraftWindow ~= nil and target._cmlDraftWindow:isVisible() == true
end

function DebugTool.handleEscapeKey(mapUI)
    local target = mapUI or ISWorldMap_instance
    if target and target._cmlAuthorStyle then target._cmlAuthorStyle:finish(false); return true end
    if target and target._cmlDraftWindow and target._cmlDraftWindow:isVisible() then
        return target._cmlDraftWindow:handleEscape()
    end
    return false
end

local function editingLocalLabel(ui)
    local w=ui._cmlDraftWindow
    return w and w.preferencesOnly and not w.browsing and w:isVisible()
end

local function isRecentWorkbenchEsc(mapUI)
    return mapUI ~= nil and mapUI._cmlDraftEscCloseMs ~= nil and (nowCoreMs() - mapUI._cmlDraftEscCloseMs) <= 120
end

-- =========================================================================
-- World Map Right-Click Submenu & Layered ESC Hook (I5)
-- =========================================================================

function DebugTool.install()
    if CML._debugToolInstalled then
        return true
    end
    if not ISWorldMap or type(ISWorldMap.onRightMouseUp) ~= "function" then
        return false
    end

    AuthorStyle.install(ISWorldMap)
    local origOnRightMouseUp = ISWorldMap.onRightMouseUp
    function ISWorldMap:onRightMouseUp(x, y, ...)
        if MapVisibility.paused(self) then return origOnRightMouseUp(self,x,y,...) end
        if self._cmlAuthorStyle then
            if self._cmlAuthorStyle.pickOnly then self._cmlAuthorStyle:finish(false) end
            return true
        end
        if type(CML.shouldBlockMapRightClick) == "function" and CML.shouldBlockMapRightClick(self) then
            -- Delegate to origOnRightMouseUp so inner selection hooks (if installed before DebugTool)
            -- still process Pen right-click undo, while DebugTool never opens its context menu (P3.1 I1).
            return origOnRightMouseUp(self, x, y, ...) or true
        end
        local isPrivileged = (getDebug and getDebug())
            or (isClient and isClient() and getAccessLevel and getAccessLevel() == "admin")
        local handled = origOnRightMouseUp(self, x, y, ...)

        -- In normal mode, origOnRightMouseUp only returns true when symbolsUI handled a symbol click
        if not isPrivileged and handled then
            return true
        end

        -- Allow inspection without enabling author tools. Preserve vanilla
        -- symbol clicks, active drawing tools and privileged context menus.
        if not handled and not isPrivileged and self.mapAPI and isShiftKeyDown and isShiftKeyDown()
            and not (self.symbolsUI and self.symbolsUI.currentTool)
            and not (MainScreen and MainScreen.instance and not MainScreen.instance.inGame) then
            local api = self.mapAPI
            if DebugTool.openCoverage(self,api:uiToWorldX(x,y),api:uiToWorldY(x,y)) then return true end
        end

        local enabled = Options.isDebugPickerEnabled() or (getDebug and getDebug())
        if not enabled then
            return handled
        end

        if not self.mapAPI or not ISContextMenu then
            return handled
        end
        if MainScreen and MainScreen.instance and not MainScreen.instance.inGame then
            return handled
        end

        local playerNum = self.playerNum or 0
        local context = ISContextMenu.get(playerNum, x + self:getAbsoluteX(), y + self:getAbsoluteY())
        if not context then
            return handled
        end

        local worldX = self.mapAPI:uiToWorldX(x, y)
        local worldY = self.mapAPI:uiToWorldY(x, y)
        local zoom = self.mapAPI.getZoomF and self.mapAPI:getZoomF() or 0
        local ix = math.floor(worldX + 0.5)
        local iy = math.floor(worldY + 0.5)
        local zoomStr = string.format("%.1f", zoom)

        local rootOpt = context:addOption(uiText("UI_CML_Debug_MenuTitle"))
        local sub = ISContextMenu:getNew(context)
        context:addSubMenu(rootOpt, sub)
        CML.MapIndex.addMenu(sub, self, worldX, worldY)
        sub:addOption(uiText("UI_CML_Coverage_Title"),self,function()
            DebugTool.openCoverage(self,worldX,worldY)
        end)

        sub:addOption(
            uiText("UI_CML_Debug_AddModLabel"),
            self,
            function()
                DebugTool.openModLabelWorkbench(self, worldX, worldY)
            end
        )

        sub:addOption(
            uiText("UI_CML_Debug_CopyJson", ix, iy, zoomStr),
            self,
            function()
                copyToClipboard(DebugTool.formatJsonSnippet(worldX, worldY, zoom))
            end
        )

        sub:addOption(
            uiText("UI_CML_Debug_CopyLua", ix, iy),
            self,
            function()
                copyToClipboard(DebugTool.formatLuaSnippet(worldX, worldY))
            end
        )

        sub:addOption(
            uiText("UI_CML_Debug_InspectNearby"),
            self,
            function()
                DebugTool.inspectNearbySymbols(self, worldX, worldY)
            end
        )

        sub:addOption(
            uiText("UI_CML_Debug_ForceSync"),
            self,
            function()
                Engine.reloadAll(self)
            end
        )

        if type(CML.openPackManager) == "function" then
            sub:addOption(
                uiText("UI_CML_Packs_Title"),
                self,
                function()
                    CML.openPackManager(self)
                end
            )
        end

        if type(CML.startAreaExport) == "function" then
            sub:addOption(
                uiText("UI_CML_Btn_ExportArea"),
                self,
                function()
                    CML.startAreaExport(self)
                end
            )
        end

        return true
    end

    if type(ISWorldMap.close) == "function" then
        local origClose = ISWorldMap.close
        function ISWorldMap:close(...)
            if self._cmlAuthorStyle and self._cmlAuthorStyle.pickOnly then self._cmlAuthorStyle:finish(false,true) end
            if self._cmlTextDiagnostics then self._cmlTextDiagnostics:close() end
            if self._cmlCoverage then self._cmlCoverage:close() end
            if self._cmlDraftWindow then
                self._cmlDraftWindow:close()
            end
            return origClose(self, ...)
        end
    end

    -- I5: Layered ESC handling so pressing ESC (focused or unfocused) closes ONLY the Author Workbench, never ISWorldMap!
    if type(ISWorldMap.isKeyConsumed) == "function" then
        local origIsKeyConsumed = ISWorldMap.isKeyConsumed
        function ISWorldMap:isKeyConsumed(key, ...)
            local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
            if key == escCode and (self._cmlTextDiagnostics or self._cmlCoverage or DebugTool.hasOpenWorkbench(self) or isRecentWorkbenchEsc(self)) then
                return true
            end
            if self._cmlAuthorStyle or editingLocalLabel(self) then return true end
            return origIsKeyConsumed(self, key, ...)
        end
    end

    local hasOnKeyRelease = (type(ISWorldMap.onKeyRelease) == "function")
    if type(ISWorldMap.onKeyPress) == "function" then
        local origOnKeyPress = ISWorldMap.onKeyPress
        function ISWorldMap:onKeyPress(key, ...)
            local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
            if key == escCode then
                if self._cmlAuthorStyle and self._cmlAuthorStyle.pickOnly then
                    if not hasOnKeyRelease then self._cmlAuthorStyle:finish(false) end
                    return true
                end
                if self._cmlTextDiagnostics then
                    if not hasOnKeyRelease then self._cmlTextDiagnostics:handleEscape() end
                    return true
                end
                if self._cmlCoverage then
                    if not hasOnKeyRelease then self._cmlCoverage:handleEscape() end
                    return true
                end
                if DebugTool.hasOpenWorkbench(self) then
                    if not hasOnKeyRelease then
                        DebugTool.handleEscapeKey(self)
                    end
                    return true
                elseif isRecentWorkbenchEsc(self) then
                    return true
                end
            end
            if self._cmlAuthorStyle or editingLocalLabel(self) then return true end
            return origOnKeyPress(self, key, ...)
        end
    end

    if hasOnKeyRelease then
        local origOnKeyRelease = ISWorldMap.onKeyRelease
        function ISWorldMap:onKeyRelease(key, ...)
            local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
            if key == escCode then
                if self._cmlAuthorStyle and self._cmlAuthorStyle.pickOnly then
                    self._cmlAuthorStyle:finish(false)
                    return true
                end
                if self._cmlAuthorEsc then
                    self._cmlAuthorEsc=nil
                    if isRecentWorkbenchEsc(self) then return true end
                end
                if self._cmlTextDiagnostics then return self._cmlTextDiagnostics:handleEscape() end
                if self._cmlCoverage then
                    self._cmlCoverage:handleEscape()
                    return true
                end
                if DebugTool.hasOpenWorkbench(self) then
                    DebugTool.handleEscapeKey(self)
                    return true
                elseif isRecentWorkbenchEsc(self) then
                    return true
                end
            end
            if self._cmlAuthorStyle or editingLocalLabel(self) then return true end
            return origOnKeyRelease(self, key, ...)
        end
    end

    CML._debugToolInstalled = true
    DebugTool._installed = true
    return true
end

CML.DebugTool = DebugTool

DebugTool.install()
if Events and Events.OnGameBoot and not CML._debugToolEventsRegistered then
    Events.OnGameBoot.Add(DebugTool.install)
    CML._debugToolEventsRegistered = true
end

return DebugTool
