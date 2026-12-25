-- CustomMapLabels P3.15c.5 -- theme and preference storage
-- Pure ASCII source. This module has no UI or map dependency.

local Json = require("CML_JsonCodec")
local ThemeData = require("CML_ThemeData")
local Registry = require("CML_ThemeRegistry")

local Store = {}
local PREFS_PATH = "theme_preferences.json"
local THEME_DIR = "themes/"
local FORMAT = "CML_THEME_V1"
local SLOT_FORMAT = "CML_THEME_SLOT_V2"
local PREFS_FORMAT = "CML_PREFS_V2"
local MAX_SIZE = 8192
local official = {}

local validateTheme
local DEFAULT_PREFS = {
    haloCategories=ThemeData.categories, custom=false, unifiedFont="native", mapShadow=false, modernNotes=false, modernPackText=false,
    splitModAndVanilla=true, haloThicknessPreset="standard", sourceProfiles=ThemeData.defaultProfiles,
    matchPerspective=true, matchPerspectiveCategories=ThemeData.perspectiveCategories,
    uiMode = ThemeData.defaultUiMode, modernTheme = ThemeData.defaultModernTheme, density = "standard",
    bigLabelStyle = "follow", onboarded = false, showBilingualSubtitle = false,
}
for _,key in ipairs(ThemeData.fontSources) do DEFAULT_PREFS[key]="follow" end
local VALID_MODES = { modern = true, classic = true }
local VALID_DENSITY = { compact = true, standard = true, comfortable = true }
local VALID_FONT = { vanilla = true, noto_sans = true, wenkai = true, signage = true }
local PREF_KEYS = { haloCategories=true, custom=true, uiMode=true, modernTheme=true, density=true, bigLabelStyle=true, onboarded=true, showBilingualSubtitle=true }
local THEME_KEYS = { haloCategories=true, format=true, basePreset=true, community=true, accent=true, panelOpacity=true, radiusPanel=true, useBgTexture=true, useNinePatch=true, customFrame=true, frameFillColor=true, frameBorderColor=true, density=true, fontProfile=true, bigLabelStyle=true, showBilingualSubtitle=true }
for _, key in ipairs({"unifiedFont", "mapShadow", "modernNotes", "modernPackText", "splitModAndVanilla", "haloThicknessPreset", "sourceProfiles", "matchPerspective", "matchPerspectiveCategories"}) do
    PREF_KEYS[key], THEME_KEYS[key] = true, true
end
for _, key in ipairs(ThemeData.fontSources) do
    PREF_KEYS[key], THEME_KEYS[key] = true, true
end
local function validStyle(v)
    for _,key in ipairs(ThemeData.fontSources) do
        if v[key]~=nil and not ThemeData.validFontSource(v[key]) then return false end
    end
    return (v.unifiedFont==nil or ThemeData.validFont(v.unifiedFont))
        and (v.mapShadow==nil or type(v.mapShadow)=="boolean")
        and (v.modernNotes==nil or type(v.modernNotes)=="boolean")
        and (v.modernPackText==nil or type(v.modernPackText)=="boolean")
        and (v.splitModAndVanilla == nil or type(v.splitModAndVanilla) == "boolean")
        and (v.haloThicknessPreset == nil or ThemeData.validThickness(v.haloThicknessPreset))
        and (v.sourceProfiles == nil or ThemeData.validProfiles(v.sourceProfiles))
        and (v.matchPerspective == nil or type(v.matchPerspective) == "boolean")
        and (v.matchPerspectiveCategories == nil or ThemeData.validPerspectiveCategories(v.matchPerspectiveCategories))
end
local function clone(v, seen)
    if type(v) ~= "table" then return v end
    seen = seen or {}
    if seen[v] then return seen[v] end
    local out = {}
    seen[v] = out
    for k, x in pairs(v) do out[clone(k, seen)] = clone(x, seen) end
    return out
end
local function isObject(t) return Json.getContainerType(t) == "object" or (type(t) == "table" and Json.getContainerType(t) == nil) end
local function finite(n) return type(n) == "number" and n == n and n < math.huge and n > -math.huge end
local function validAccent(v)
    if type(v) ~= "string" or #v ~= 7 or string.sub(v,1,1) ~= "#" then return false end
    for i=2,7 do
        local n=string.byte(v,i)
        if not n or not ((n>=48 and n<=57) or (n>=65 and n<=70) or (n>=97 and n<=102)) then return false end
    end
    return true
end
local function readStore()
    if type(getModStorage) ~= "function" then return nil, "ModStorage unavailable" end
    local ok, s = pcall(getModStorage)
    if not ok or not s or type(s.reader) ~= "function" or type(s.writer) ~= "function" or type(s.exists) ~= "function" then
        return nil, "ModStorage unavailable"
    end
    return s
end
local function inspect(s, path)
    local ok, exists = pcall(function() return s:exists(path) end)
    if not ok or type(exists) ~= "boolean" then return nil, "cannot inspect " .. path end
    return exists
end
-- nil means absent (or an I/O error with a reason). false means damaged
-- content. Never mistake an inaccessible file for an empty or reusable slot.
local function readRaw(s, path)
    local exists, err = inspect(s, path)
    if not exists then return nil, err end
    local opened, r = pcall(function() return s:reader(path) end)
    if not opened or not r then return nil, "cannot read " .. path end
    local ok, raw, tail = pcall(function() return r:readLine(), r:readLine() end)
    local closed, result = pcall(function() return r:close() end)
    if not ok or not closed or result == false then return nil, "cannot read " .. path end
    if type(raw) ~= "string" or tail ~= nil or #raw > MAX_SIZE then return false end
    return raw
end
local function writeChecked(s, path, raw)
    local ok, w = pcall(function() return s:writer(path) end)
    if not ok or not w then return false, "cannot write " .. path end
    local wrote, result = pcall(function() return w:write(raw) end)
    local closed, closeResult = pcall(function() return w:close() end)
    if not closed or not wrote or result == false or closeResult == false then return false, "write failed: " .. path end
    if readRaw(s,path) ~= raw then return false, "readback failed" end
    return true
end
local function completeTheme(dto)
    local out = clone(dto)
    -- fontProfile was metadata in V1. Keep it verbatim without guessing a face.
    -- Old note and pack rendering used the map label face. Pin that face
    -- when reading old documents so later font edits remain independent.
    local legacy=not ThemeData.hasUnifiedFonts(out)
    out.unifiedFont=out.unifiedFont or "native"
    if legacy then
        out.uiFont=out.uiFont or "native"
        out.mapFont=out.mapFont or "native"
        out.canvasFont=out.canvasFont or "native"
        out.notesFont,out.packFont=out.mapFont,out.mapFont
    else
        for _,key in ipairs(ThemeData.fontSources) do out[key]=out[key] or "follow" end
    end
    if out.mapShadow==nil then out.mapShadow=false end
    if out.modernNotes==nil then out.modernNotes=false end
    if out.modernPackText==nil then out.modernPackText=false end
    if out.splitModAndVanilla == nil then out.splitModAndVanilla = true end
    if out.haloThicknessPreset == nil then out.haloThicknessPreset = "standard" end
    if out.sourceProfiles == nil then out.sourceProfiles = clone(ThemeData.defaultProfiles) end
    if out.showBilingualSubtitle == nil then out.showBilingualSubtitle = false end
    if out.matchPerspective == nil then out.matchPerspective = true end
    if out.matchPerspectiveCategories == nil then out.matchPerspectiveCategories = clone(ThemeData.perspectiveCategories) end
    return out
end
local MAX_GENERATION = 999999999
local function readSnapshot(s, base, kind, validator, decodeLegacy)
    local active, damaged, slots = nil, false, {}
    for _, suffix in ipairs({".a", ".b"}) do
        local raw, err = readRaw(s, base .. suffix)
        if err then return nil, err end
        slots[suffix] = raw
        if raw ~= nil then
            local doc = raw and Json.decode(raw, {maxDepth=8})
            if not isObject(doc) or doc.format ~= kind or not finite(doc.generation)
                or doc.generation < 1 or doc.generation > MAX_GENERATION or doc.generation ~= math.floor(doc.generation)
                or not validator(doc.payload) or doc.payload.splitModAndVanilla == nil
                or doc.payload.haloThicknessPreset == nil or doc.payload.sourceProfiles == nil then
                damaged = true
            elseif active and doc.generation == active.generation and raw ~= active.raw then
                return nil, "conflicting snapshots"
            elseif not active or doc.generation > active.generation then
                active = {raw=raw, payload=doc.payload, generation=doc.generation, suffix=suffix}
            end
        end
    end
    if not active then
        -- A legacy file can be much older than either generation. Never
        -- silently promote it after a damaged migration or a newer save.
        if damaged then return nil, "invalid stored document" end
        local raw, err = readRaw(s, base)
        if err then return nil, err end
        local payload = raw and decodeLegacy(raw)
        if not payload and raw ~= nil then return nil, "invalid stored document" end
        active = {raw=raw or false, payload=payload, generation=0}
    end
    local target = active.suffix == ".a" and ".b" or ".a"
    active.target, active.previous = base .. target, slots[target]
    active.base, active.slots = base, slots
    return active
end
local function commit(s, kind, current, payload, expected)
    if expected ~= nil and current.raw ~= expected then return false, "slot changed" end
    if current.generation > 0 and Json.encode(current.payload) == Json.encode(payload) then return true end
    if current.generation >= MAX_GENERATION then return false, "generation exhausted" end
    local raw = Json.encode({format=kind,generation=current.generation+1,payload=payload})
    if not raw or #raw > MAX_SIZE then return false, "cannot encode snapshot" end
    -- Detect changes since the initial scan, including a previously absent
    -- peer becoming current. ModStorage does not offer an atomic file CAS.
    for _, suffix in ipairs({".a", ".b"}) do
        local now, problem = readRaw(s, current.base .. suffix)
        if problem or now ~= current.slots[suffix] then return false, problem or "slot changed" end
    end
    if current.generation == 0 then
        local legacy, problem = readRaw(s, current.base)
        if problem or (legacy or false) ~= current.raw then return false, problem or "slot changed" end
    end
    local path = current.target
    local saved, err = writeChecked(s, path, raw)
    if saved then return true end
    -- close/readback can fail after the entire new generation reached disk.
    -- Roll back only our own output, never an unrelated external replacement.
    local actual, problem = readRaw(s, path)
    if problem then return false, err .. " (unverified)" end
    if actual ~= current.previous and (actual == raw or actual == false or
        (actual and string.sub(raw, 1, #actual) == actual)) then
        local restored
        if current.previous then
            restored = writeChecked(s, path, current.previous)
        elseif type(s.delete) == "function" then
            restored = pcall(function() s:delete(path) end) and inspect(s, path) == false
        elseif current.generation > 0 then
            restored = writeChecked(s, path, current.raw)
        end
        if not restored then return false, err .. " (restore failed)" end
    end
    return false, err
end
local function presetIds()
    local p = ThemeData and ThemeData.presets
    if type(p) == "table" then for id in pairs(p) do official[id] = true end end
    official.classic_vanilla, official.obsidian = true, true
end
presetIds()
local function validPrefs(p, migrating)
    if not isObject(p) or not validStyle(p) or not VALID_MODES[p.uiMode] or type(p.modernTheme) ~= "string" or #p.modernTheme > 80
        or not VALID_DENSITY[p.density] or not ThemeData.validLabelStyle(p.bigLabelStyle) or type(p.onboarded) ~= "boolean"
        or (p.showBilingualSubtitle ~= nil and type(p.showBilingualSubtitle) ~= "boolean") then return false end
    if p.haloCategories~=nil and not ThemeData.validCategories(p.haloCategories) then return false end
    if p.custom~=nil and p.custom~=false and (not validateTheme(p.custom) or p.custom.basePreset~=p.modernTheme) then return false end
    for k in pairs(p) do if not PREF_KEYS[k] then return false end end
    if not official[p.modernTheme] and (not migrating or not p.modernTheme:match("^[A-Za-z0-9_%-]+$")) then return false end
    if p.modernTheme == "classic_vanilla" and (not migrating or p.uiMode == "modern") then return false end
    return true
end
-- This local editing preference is independent of Studio drafts, presets and
-- share codes. Toggling it must never overwrite a newer theme snapshot.
local canvasModePath="canvas_toolbar_icons.txt"
function Store.canvasIcons(value)
    local s,err=readStore()
    if not s then return false,err end
    if value==nil then return readRaw(s,canvasModePath)=="1" end
    if type(value)~="boolean" then return false,"invalid toolbar mode" end
    return writeChecked(s,canvasModePath,value and "1" or "0")
end
function Store.defaults() return clone(DEFAULT_PREFS) end
local function readPrefs(s)
    return readSnapshot(s, PREFS_PATH, PREFS_FORMAT, validPrefs, function(raw)
        local doc = Json.decode(raw, {maxDepth=6})
        if validPrefs(doc, true) then return doc end
    end)
end
function Store.load()
    local s, err = readStore()
    if not s then return Store.defaults(), err end
    local current, problem = readPrefs(s)
    if not current or not current.payload then return Store.defaults(), problem end
    -- Migrate in memory. The legacy document stays untouched even on save.
    local doc = completeTheme(current.payload)
    if doc.modernTheme=="classic_vanilla" or not official[doc.modernTheme] then doc.modernTheme=DEFAULT_PREFS.modernTheme end
    doc.haloCategories=doc.haloCategories or clone(ThemeData.categories)
    doc.custom=doc.custom or false
    return doc
end
function Store.save(prefs)
    if not validPrefs(prefs) then return false, "invalid preferences" end
    local s, err = readStore()
    if not s then return false, err end
    local current, problem = readPrefs(s)
    if not current then return false, problem end
    return commit(s, PREFS_FORMAT, current, completeTheme(prefs))
end
validateTheme=function(dto)
    if not isObject(dto) or dto.format ~= nil and dto.format ~= FORMAT then return false, "invalid theme format" end
    for k in pairs(dto) do if not THEME_KEYS[k] then return false, "unknown theme field: " .. tostring(k) end end
    if type(dto.basePreset) ~= "string" or #dto.basePreset > 80 then return false, "basePreset required" end
    if dto.haloCategories~=nil and not ThemeData.validCategories(dto.haloCategories) then return false,"invalid categories" end
    if dto.basePreset=="classic_vanilla" or official[dto.basePreset] == nil then return false, "unknown base preset" end
    -- Validate the requested identity only. Discovery can happen after load,
    -- and disabling a provider must not invalidate either snapshot generation.
    if dto.community ~= nil and not Registry.validateReference(dto.community) then return false, "invalid community reference" end
    if dto.accent ~= nil and not validAccent(dto.accent) then return false, "invalid accent" end
    if dto.panelOpacity ~= nil and (not finite(dto.panelOpacity) or dto.panelOpacity < 0 or dto.panelOpacity > 1) then return false, "invalid opacity" end
    if dto.radiusPanel ~= nil and (not finite(dto.radiusPanel) or dto.radiusPanel < 0 or dto.radiusPanel > 64 or dto.radiusPanel ~= math.floor(dto.radiusPanel)) then return false, "invalid radius" end
    if dto.useBgTexture ~= nil and type(dto.useBgTexture) ~= "boolean" then return false, "invalid texture flag" end
    if dto.useNinePatch ~= nil and type(dto.useNinePatch) ~= "boolean" then return false, "invalid nine-patch flag" end
    if dto.customFrame ~= nil and type(dto.customFrame) ~= "boolean" then return false, "invalid custom frame flag" end
    if dto.frameFillColor ~= nil and not validAccent(dto.frameFillColor) then return false, "invalid frame fill color" end
    if dto.frameBorderColor ~= nil and not validAccent(dto.frameBorderColor) then return false, "invalid frame border color" end
    if dto.density ~= nil and not VALID_DENSITY[dto.density] then return false, "invalid density" end
    if dto.fontProfile ~= nil and not VALID_FONT[dto.fontProfile] then return false, "invalid font profile" end
    if dto.bigLabelStyle ~= nil and not ThemeData.validLabelStyle(dto.bigLabelStyle) then return false, "invalid label style" end
    if dto.showBilingualSubtitle ~= nil and type(dto.showBilingualSubtitle) ~= "boolean" then return false, "invalid subtitle flag" end
    if not validStyle(dto) then return false, "invalid label style settings" end
    return true
end
function Store.encodeTheme(dto)
    local ok, err = validateTheme(dto)
    if not ok then return nil, err end
    local out = completeTheme(dto)
    out.format = FORMAT
    local raw = Json.encode(out)
    if not raw or #raw > MAX_SIZE then return nil, "cannot encode theme" end
    return raw
end
function Store.decodeTheme(raw)
    if type(raw) ~= "string" or #raw > MAX_SIZE then return nil, "invalid theme input" end
    local ok, doc = pcall(Json.decode, raw, { maxDepth = 6 })
    if not ok then return nil, tostring(doc) end
    if not isObject(doc) or doc.format ~= FORMAT then return nil, "invalid theme format" end
    local valid, err = validateTheme(doc)
    if not valid then return nil, err end
    doc.format = nil
    return completeTheme(doc)
end
local function themePath(id)
    if type(id) ~= "string" or #id > 64 or not id:match("^[A-Za-z0-9_%-]+$") then return nil, "invalid theme id" end
    if official[id:lower()] then return nil, "official theme id is reserved" end
    return THEME_DIR .. id .. ".json"
end
local function readTheme(id)
    local path, problem = themePath(id)
    if not path then return nil, problem end
    local s, err = readStore()
    if not s then return nil, err end
    local current, why = readSnapshot(s, path, SLOT_FORMAT, validateTheme, Store.decodeTheme)
    return current, why, s
end
-- Bind confirmation to the exact current generation, including an empty slot.
function Store.snapshotTheme(id)
    local current, err = readTheme(id)
    if not current then return nil, err end
    return current.raw
end
function Store.saveTheme(id, dto, expected)
    local valid, err = validateTheme(dto)
    if not valid then return false, err end
    local current, why, s = readTheme(id)
    if not current then return false, why end
    local payload = completeTheme(dto)
    payload.format = nil
    return commit(s, SLOT_FORMAT, current, payload, expected)
end
function Store.loadTheme(id)
    local current, err = readTheme(id)
    if not current or not current.payload then return nil, err or "theme not found" end
    return completeTheme(current.payload),nil,current.raw
end
function Store.existsTheme(id)
    local raw, err = Store.snapshotTheme(id)
    if err then return nil, err end
    return raw ~= false
end
local function lum(c)
    local function channel(v) if v<=.04045 then return v/12.92 end;return ((v+.055)/1.055)^2.4 end
    return .2126*channel(c.r)+.7152*channel(c.g)+.0722*channel(c.b)
end
local function contrast(x,y)
    return (math.max(x,y)+.05)/(math.min(x,y)+.05)
end
function Store.contrastWarnings(dto)
    local ok,err=validateTheme(dto)
    if not ok then return nil,err end
    local p=dto.community and Registry.resolve(dto.community,dto.basePreset) or ThemeData.presets[dto.basePreset]
    local c=p.colors
    local alpha=dto.panelOpacity or p.panelOpacity
    local accent=dto.accent and ThemeData.color(dto.accent) or c.accent
    local warnings={}
    -- The possible surface luminance spans the blends over black and white.
    -- A foreground inside that range can disappear over a mid-tone map tile.
    local bg=c.content2
    local function surface(base)
        local offset=base*(1-alpha)
        return lum({r=bg.r*alpha+offset,g=bg.g*alpha+offset,b=bg.b*alpha+offset})
    end
    local low,high=surface(0),surface(1)
    local function minimum(x) return contrast(x,math.max(low,math.min(x,high))) end
    if minimum(lum(c.fgPrimary))<4.5 then warnings[#warnings+1]="UI_CML_ThemeWarn_LowPanelOpacity" end
    local fg=dto.accent and ThemeData.accentForeground(accent) or c.accentFg
    if contrast(lum(accent),lum(c.content4))<3 or minimum(lum(accent))<3 or contrast(lum(fg),lum(accent))<4.5 then
        warnings[#warnings+1]="UI_CML_ThemeWarn_LowAccentContrast"
    end
    if dto.bigLabelStyle~="vanilla_print" and dto.bigLabelStyle~="modern_clean" and dto.haloThicknessPreset~="none" then
        local profiles=dto.sourceProfiles or ThemeData.defaultProfiles
        for _,id in ipairs({"vanilla","mod"}) do
            local track=profiles[id]
            if not track.followMapColor and (id=="vanilla" or dto.splitModAndVanilla~=false) then
                local ink=ThemeData.color(track.textColor)
                local halo=ThemeData.labelEdge(ink.r,ink.g,ink.b,ThemeData.color(track.haloColor))
                if contrast(lum(ink),lum(halo))<3 then
                    warnings[#warnings+1]="UI_CML_ThemeWarn_LowLabelContrast"
                    break
                end
            end
        end
    end
    return warnings
end
Store.validateTheme=validateTheme
Store.PREFS_PATH, Store.THEME_DIR, Store.FORMAT = PREFS_PATH, THEME_DIR, FORMAT
Store.SLOT_FORMAT, Store.PREFS_FORMAT = SLOT_FORMAT, PREFS_FORMAT
return Store
