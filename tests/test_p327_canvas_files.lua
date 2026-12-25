-- Regression suite for local canvas export/import files (canvas_exports/*.json)
-- and read-only cross-save canvas import (canvas/*.scope.a/.b), including
-- strict isolation from Label Packs.
if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;" .. package.path
end

UIFont = { Small = "Small", Medium = "Medium", Large = "Large" }
Keyboard = { KEY_ESCAPE = 1 }
local clip = ""
Clipboard = {
    getClipboard = function() return clip end,
    setClipboard = function(t) clip = tostring(t or ""); return true end,
}

local currentSave = "Sandbox/OldSave"
local mpClient = false
local mpUser = "alice"
local mpSteam = false
local stamp = 1700000000000
getCurrentSaveName = function() return currentSave end
isClient = function() return mpClient end
getClientUsername = function() return mpUser end
getSteamModeActive = function() return mpSteam end
getTimestampMs = function() stamp = stamp + 1000; return stamp end

local memFiles = {}
local writeLog = {}
local function makeStorage()
    return {
        exists = function(_, p) return memFiles[p] ~= nil end,
        list = function(_, dir)
            local prefix = dir .. "/"
            local out = {}
            for k in pairs(memFiles) do
                if k:sub(1, #prefix) == prefix then
                    out[#out + 1] = k:sub(#prefix + 1)
                end
            end
            table.sort(out)
            return out
        end,
        reader = function(_, p)
            local raw = memFiles[p]
            if raw == nil then return nil end
            local lines = {}
            for line in (raw .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
            local idx = 0
            return {
                readLine = function()
                    idx = idx + 1
                    return lines[idx]
                end,
                close = function() end,
            }
        end,
        writer = function(_, p)
            return {
                write = function(_, s)
                    writeLog[#writeLog + 1] = p
                    memFiles[p] = s
                end,
                close = function() return true end,
            }
        end,
        delete = function(_, p)
            memFiles[p] = nil
            return true
        end,
    }
end
getModStorage = makeStorage

local function makeWidgetBase()
    local cls = {}
    cls.__index = cls
    function cls:new(x, y, w, h, title, target, onclick)
        return setmetatable({
            x = x or 0, y = y or 0, width = w or 1, height = h or 1,
            title = title or "", target = target, onclick = onclick,
            children = {}, visible = true, enable = true, yScroll = 0,
        }, self)
    end
    function cls:initialise() end
    function cls:instantiate() end
    function cls:addChild(c) self.children[#self.children + 1] = c end
    function cls:removeChild(c)
        for i = #self.children, 1, -1 do
            if self.children[i] == c then table.remove(self.children, i) end
        end
    end
    function cls:setX(v) self.x = v end
    function cls:setY(v) self.y = v end
    function cls:setWidth(v) self.width = v end
    function cls:setHeight(v) self.height = v end
    function cls:setVisible(v) self.visible = v == true end
    function cls:isVisible() return self.visible ~= false end
    function cls:setEnable(v) self.enable = v ~= false end
    function cls:setTitle(t) self.title = t end
    function cls:setYScroll(v) self.yScroll = v end
    function cls:getYScroll() return self.yScroll or 0 end
    function cls:addScrollBars() end
    function cls:setScrollChildren() end
    function cls:setScrollHeight() end
    function cls:bringToTop() end
    function cls:drawRect() end
    function cls:drawRectBorder() end
    function cls:drawText() end
    function cls:click() if self.onclick then self.onclick(self.target, self) end end
    return cls
end

ISPanel = makeWidgetBase()
ISButton = makeWidgetBase()

getText = function(k, ...)
    local s = tostring(k)
    local args = { ... }
    for i = 1, #args do s = s .. ":" .. tostring(args[i]) end
    return s
end
getTextManager = function()
    return {
        getFontHeight = function() return 16 end,
        MeasureStringX = function(_, _, s) return #tostring(s or "") * 8 end,
    }
end

local Theme = require("CML_Theme")
assert(Theme.setPreset("obsidian"))
local Store = require("CML_CanvasStore")
local Controller = require("CML_CanvasController")
local Model = require("CML_CanvasModel")
local Export = require("CML_CanvasExport")
local Share = require("CML_CanvasShare")
local ShareUI = require("CML_CanvasShareUI")
local CanvasFiles = require("CML_CanvasFiles")
local Runtime = require("CML_CanvasRuntime")

-- 1. Filename safety & sanitization.
assert(not CanvasFiles.isSafeFilename("../escape.json"))
assert(not CanvasFiles.isSafeFilename("CON.json"))
assert(not CanvasFiles.isSafeFilename("sub/file.json"))
assert(not CanvasFiles.isSafeFilename("notes.txt"))
assert(CanvasFiles.isSafeFilename("my_board_1.json"))
assert(CanvasFiles.sanitizeName("CON") == "cml_CON.json")
assert(CanvasFiles.sanitizeName("My Save / #1.json") == "My_Save_1.json")

-- 2. Populate OldSave (2 marks across 2 layers), EmptySave (0 marks), and a corrupt scope file.
currentSave = "Sandbox/OldSave"
local oldSession = assert(Store.openCurrent())
local oldCtrl = assert(Controller.new(oldSession.doc))
assert(oldCtrl:addLayer("layer_loot", "Loot Layer"))
assert(oldCtrl:create({ kind = "text", x = 100, y = 200, text = "Old Base" }))
assert(oldCtrl:setActiveLayer("layer_loot"))
assert(oldCtrl:create({ kind = "text", x = 300, y = 400, text = "Loot Stash" }))
assert(Store.saveCurrent(oldSession))
local oldBaseKey = oldSession.route.base
Store.releaseCurrent(oldSession)

currentSave = "Sandbox/EmptySave"
local emptySession = assert(Store.openCurrent())
assert(Store.saveCurrent(emptySession))
Store.releaseCurrent(emptySession)

-- Drop a corrupt scope file and a standard Label Pack JSON into canvas_exports to verify strict isolation.
memFiles["canvas/world_999_999.scope.a"] = "{corrupt json"
local fakeLabelPack = '{"schemaVersion":1,"packId":"some_pack","name":"Fake Pack","author":"x","version":"1.0","defaultEnabled":false,"regions":[]}'
memFiles["canvas_exports/accidental_label_pack.json"] = fakeLabelPack

-- Switch to a brand new save: NewSave.
currentSave = "Sandbox/NewSave"
local map = ISPanel:new(0, 0, 1280, 760)
map.mapAPI = {
    getZoomF = function() return 16 end,
    getCenterWorldX = function() return 200 end,
    getCenterWorldY = function() return 200 end,
    centerOn = function() return true end,
    worldToUIX = function(_, x) return x end,
    worldToUIY = function(_, _, y) return y end,
}
assert(Runtime.open(map))
local st = assert(map._cmlCanvasRuntime)

-- 3. Verify listOtherSaves skips currentSave, skips EmptySave, survives corrupt file, and never writes to canvas/.
local writesBeforeScan = #writeLog
local saves = assert(CanvasFiles.listOtherSaves())
assert(#writeLog == writesBeforeScan, "scanning other saves must be strictly read-only")
assert(#saves == 1, "expected exactly 1 non-empty other save, got " .. tostring(#saves))
assert(saves[1].world == "OldSave" and saves[1].itemCount == 2 and saves[1].layerCount == 2 and not saves[1].isMultiplayer)
assert("canvas/" .. saves[1].base == oldBaseKey)

-- 4. Verify saveExport rejects Label Pack payloads and combined packJson payloads.
local okBadPack = CanvasFiles.saveExport(fakeLabelPack, "bad.json")
assert(not okBadPack, "saveExport must reject standard Label Pack JSON")

-- 5. Export from OldSave via ShareUI ExportFile button -> verify empty guard, then layer toggle + export + CopyFolder.
assert(Runtime.close(map, true))
currentSave = "Sandbox/OldSave"
assert(Runtime.open(map))
local okOpenExp, expWin = ShareUI.open(map, map._cmlCanvasRuntime, {})
assert(okOpenExp and expWin)
assert(expWin.buttons.ExportFile and expWin.buttons.CopyFolder)
expWin.buttons.CopyFolder:click()
assert(clip == CanvasFiles.exportFolderHint(), "CopyFolder must copy canvas_exports path hint")
-- Without layers checked, ExportFile must cleanly reject empty export.
expWin.buttons.ExportFile:click()
assert(expWin.error == true and not expWin.lastExportFile, "ExportFile must refuse when no layers are selected")
-- Select both layers and export.
assert(expWin.buttons["layer:default"] and expWin.buttons["layer:layer_loot"])
expWin.buttons["layer:default"]:click()
expWin.buttons["layer:layer_loot"]:click()
expWin.buttons.ExportFile:click()
local exportedName = assert(expWin.lastExportFile, "ExportFile must write local export JSON")
assert(memFiles["canvas_exports/" .. exportedName] ~= nil)
ShareUI.close(map)
assert(Runtime.close(map, true))

-- 6. Switch to NewSave -> Import from Local File via ShareUI [Local Files] tab.
currentSave = "Sandbox/NewSave"
assert(Runtime.open(map))
local okOpenImp, impWin = ShareUI.open(map, map._cmlCanvasRuntime, { import = true })
assert(okOpenImp and impWin)
assert(impWin.buttons["importSrc:clipboard"] and impWin.buttons["importSrc:file"] and impWin.buttons["importSrc:save"])
impWin.buttons["importSrc:file"]:click()
assert(impWin.importSource == "file")
-- Misplaced label pack must be marked invalid (not_canvas) and have no selectable button.
assert(not impWin.buttons["file:accidental_label_pack.json"], "Label Pack in canvas_exports must never be selectable")
local fileBtn = assert(impWin.buttons["file:" .. exportedName], "exported canvas file must be listed")
fileBtn:click()
assert(impWin.decoded and impWin.decoded.packJson == nil and impWin.report and impWin.report.added == 2)
impWin.buttons.Apply:click()
assert(not ShareUI.isOpen(map), "Apply must import local file and close ShareUI")
assert(#map._cmlCanvasRuntime.controller.doc.items == 2, "NewSave must receive all 2 marks from local export file")

-- 7. Delete the local export file via 2-step confirmation button inside ShareUI.
local okOpenImp2, impWin2 = ShareUI.open(map, map._cmlCanvasRuntime, { import = true })
assert(okOpenImp2 and impWin2)
impWin2.buttons["importSrc:file"]:click()
impWin2.buttons["file:" .. exportedName]:click()
assert(impWin2.buttons.DeleteExportFile)
impWin2.buttons.DeleteExportFile:click() -- step 1: arm confirmation
assert(impWin2.confirmDeleteFile == exportedName and memFiles["canvas_exports/" .. exportedName] ~= nil)
impWin2.buttons.DeleteExportFile:click() -- step 2: execute delete
assert(memFiles["canvas_exports/" .. exportedName] == nil, "confirmed delete must remove export file")

-- 8. Switch to [Other Saves] tab -> import from OldSave using merge mode, then verify deduplication.
impWin2.buttons["importSrc:save"]:click()
assert(impWin2.importSource == "save")
local saveBtn = assert(impWin2.buttons["save:" .. saves[1].base], "OldSave must appear in Other Saves list")
saveBtn:click()
assert(impWin2.decoded and impWin2.decoded.packJson == nil and impWin2.report)
-- Switch to merge mode and apply.
impWin2.buttons.merge:click()
local beforeItems = #map._cmlCanvasRuntime.controller.doc.items
impWin2.buttons.Apply:click()
assert(not ShareUI.isOpen(map))
assert(#map._cmlCanvasRuntime.controller.doc.items >= beforeItems)
-- Open Other Saves again with merge mode -> receipts must deduplicate (0 added, 2 unchanged)!
local okOpenImp3, impWin3 = ShareUI.open(map, map._cmlCanvasRuntime, { import = true })
assert(okOpenImp3 and impWin3)
impWin3.buttons["importSrc:save"]:click()
impWin3.buttons["save:" .. saves[1].base]:click()
impWin3.buttons.merge:click()
assert(impWin3.report and impWin3.report.added == 0 and impWin3.report.unchanged == 2, "re-importing same other save via merge must deduplicate via receipts")
ShareUI.close(map)
assert(Runtime.close(map, true))

print("p327_canvas_files: ok")
