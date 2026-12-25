-- Batch 2 UX regressions:
-- 1. Viewport culling for text/icon marks + bottom overview banner placement.
-- 2. Multi-stage right-click return back to select tool.
-- 3. Standard-mode pack whole-item eraser + icon/shape eraser hit detection.
-- 4. PackSession editBounds overlay + out-of-bounds auto-centering.
-- 5. PackDiffReview default-value diff normalization + 2-step discard exit.
if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;" .. package.path
end

UIFont = UIFont or { Small = "Small", Medium = "Medium", Large = "Large" }
Keyboard = Keyboard or { KEY_ESCAPE = 1 }
local origGetText = getText
local origGetTimestampMs = getTimestampMs
local origGetTextManager = getTextManager
local origISPanel = ISPanel
local origISButton = ISButton
local origISTextEntryBox = ISTextEntryBox

local function makeWidgetBase(kind)
    local cls = { __kind = kind }
    cls.__index = cls
    function cls:new(x, y, w, h, title, target, onclick)
        return setmetatable({
            x = x or 0, y = y or 0, width = w or 1, height = h or 1,
            title = title or "", target = target, onclick = onclick,
            children = {}, visible = true, enable = true,
            backgroundColor = { r = 0, g = 0, b = 0, a = 1 },
            borderColor = { r = 1, g = 1, b = 1, a = 1 },
        }, self)
    end
    function cls:derive(name)
        local sub = setmetatable({ __name = name }, { __index = self })
        sub.__index = sub
        return sub
    end
    function cls:initialise() end
    function cls:instantiate() end
    function cls:createChildren() end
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
    function cls:getX() return self.x end
    function cls:getY() return self.y end
    function cls:getWidth() return self.width end
    function cls:getHeight() return self.height end
    function cls:setVisible(v) self.visible = v == true end
    function cls:isVisible() return self.visible ~= false end
    function cls:setEnable(v) self.enable = v ~= false; self.enabled = self.enable end
    function cls:setTitle(t) self.title = t end
    function cls:bringToTop() end
    function cls:setText(t) self.text = t end
    function cls:getText() return self.text or "" end
    function cls:getInternalText() return self.text or "" end
    function cls:unfocus() self.focused = false end
    function cls:isFocused() return self.focused == true end
    function cls:drawRect() end
    function cls:drawRectBorder() end
    function cls:drawText() end
    function cls:drawTextZoomed() end
    function cls:drawLine() end
    function cls:drawPolygon() end
    return cls
end

ISPanel = makeWidgetBase("ISPanel")
ISButton = makeWidgetBase("ISButton")
ISTextEntryBox = makeWidgetBase("ISTextEntryBox")

local translations = {
    UI_CML_Canvas_Rebuilding = "Rebuilding canvas...",
    UI_CML_Canvas_Overview = "Overview mode",
    UI_CML_Edit_ReviewTitle = "Review changes",
    UI_CML_Edit_Btn_DiscardExit = "Discard & Exit",
    UI_CML_Edit_Btn_ConfirmDiscardExit = "Confirm Discard?",
    UI_CML_Edit_DiscardExitHint = "Click again to discard all edits.",
    UI_CML_Edit_ContinueEditing = "Continue Editing",
    UI_CML_Edit_Btn_ConfirmSave = "Save",
    UI_CML_Edit_Before = "Before",
    UI_CML_Edit_After = "After",
    UI_CML_Edit_TargetOverwrite = "Overwrite %1",
    UI_CML_Edit_TargetDerived = "Derived %1",
    UI_CML_Edit_Added = "Added %1",
    UI_CML_Edit_Modified = "Modified %1",
    UI_CML_Edit_Deleted = "Deleted %1",
    UI_CML_Edit_NoChanges = "No changes",
    UI_CML_ExportReview_FieldScale = "Scale",
    UI_CML_ExportReview_FieldDirection = "Rotation",
    UI_CML_ExportReview_FieldLayer = "Layer",
    UI_CML_ExportReview_FieldX = "AnchorX",
    UI_CML_ExportReview_FieldY = "AnchorY",
    UI_CML_ExportReview_FieldPerspective = "Perspective",
    UI_CML_ExportReview_FieldZoom = "Zoom",
    UI_CML_ExportReview_FieldMinZoom = "MinZoom",
    UI_CML_ExportReview_FieldMaxZoom = "MaxZoom",
    UI_CML_ExportReview_FieldRed = "R",
    UI_CML_ExportReview_FieldGreen = "G",
    UI_CML_ExportReview_FieldBlue = "B",
    UI_CML_ExportReview_FieldAlpha = "A",
    UI_CML_ExportReview_True = "Yes",
    UI_CML_ExportReview_False = "No",
    UI_CML_Pack_EditBoundsTag = "Editing region: %1",
}
getText = function(key, ...)
    local s = translations[key] or key
    local args = { ... }
    for i = 1, #args do
        s = s:gsub("%%" .. tostring(i), tostring(args[i]))
    end
    return s
end
getTextManager = function()
    return {
        getFontHeight = function() return 16 end,
        MeasureStringX = function(_, _, s) return #tostring(s or "") * 8 end,
    }
end

local Model = require("CML_CanvasModel")
local Renderer = require("CML_CanvasRenderer")
local Stroke = require("CML_CanvasStroke")
local Controller = require("CML_CanvasController")
local Runtime = require("CML_CanvasRuntime")
local Gestures = require("CML_CanvasGestures")
local Toolbar = require("CML_CanvasToolbar")
local PackManager = require("CML_PackManager")
local Session = require("CML_PackSession")
local Review = require("CML_PackDiffReview")
local Storage = require("CML_Storage")
local Json = require("CML_Json")

-- 1. Viewport culling for 311 text/icon items + bottom overview pill placement.
do
    local zoom, cx, cy = 14, 10000, 10000
    local projectedCalls = 0
    local simMs = 0
    local textDraws = {}
    local ui = {
        width = 1280, height = 720,
        mapAPI = {
            getZoomF = function() return zoom end,
            worldToUIX = function(_, wx) projectedCalls = projectedCalls + 1; simMs = simMs + 0.25; return (wx - cx) * 2 + 640 end,
            worldToUIY = function(_, _, wy) return (wy - cy) * 2 + 360 end,
            uiToWorldX = function(_, ux) return (ux - 640) / 2 + cx end,
            uiToWorldY = function(_, _, uy) return (uy - 360) / 2 + cy end,
        },
        setStencilRect = function() end,
        clearStencilRect = function() end,
        drawPolygon = function() end,
        drawRect = function() end,
        drawRectBorder = function() end,
        drawTextZoomed = function(_, text, x, y) textDraws[#textDraws + 1] = { text = text, x = x, y = y } end,
    }
    local doc = assert(Model.new("batch2_cull"))
    for i = 1, 20 do
        assert(Model.add(doc, { kind = "text", x = 10000 + i * 5, y = 10000 + i * 5, text = "Near" .. i }))
    end
    for i = 1, 500 do
        assert(Model.add(doc, { kind = "text", x = 15000 + i * 20, y = 15000 + i * 10, text = "Far" .. i }))
    end
    getTimestampMs = function() return simMs end
    projectedCalls = 0
    simMs = 0
    local drawn = Renderer.draw(ui, doc)
    assert(drawn == 20, "expected 20 near items drawn, got " .. tostring(drawn))
    assert(not Renderer.isOverview(ui, doc), "520 items with 20 in view must not drop to overview")
    assert(projectedCalls < 120, "offscreen text items must be culled before projection, got " .. tostring(projectedCalls))

    -- Mega-board overview banner must sit near bottom, never dead center (360).
    local mega = { items = {}, revision = 1 }
    for i = 1, 3000 do
        mega.items[i] = { kind = "text", x = 10000 + (i % 60), y = 10000 + math.floor(i / 60), text = "M" }
    end
    textDraws = {}
    zoom = 16
    Renderer.draw(ui, mega)
    assert(Renderer.isOverview(ui, mega))
    local foundBanner = false
    for _, t in ipairs(textDraws) do
        if t.text == "Overview mode" then
            foundBanner = true
            assert(t.y > ui.height - 100, "overview banner should sit near bottom, got y=" .. tostring(t.y))
        end
    end
    assert(foundBanner, "expected overview banner drawTextZoomed call")
    getTimestampMs = origGetTimestampMs
    print("Batch 2 test 1 (viewport culling & bottom banner) PASS")
end

-- 2. Stroke.hitsRecord must handle icon shapes/boxes without crashing on nil r.points.
do
    local rotatedIcon = {
        item = { kind = "icon", symbolId = "Apple" },
        shape = { { x = 100, y = 100 }, { x = 120, y = 100 }, { x = 120, y = 120 }, { x = 100, y = 120 } },
        x1 = 100, y1 = 100, x2 = 120, y2 = 120, width = 2,
    }
    assert(Stroke.hitsRecord(rotatedIcon, { x = 110, y = 110 }, { x = 110, y = 110 }, 6) == true)
    assert(Stroke.hitsRecord(rotatedIcon, { x = 200, y = 200 }, { x = 210, y = 210 }, 6) == false)
    local boxIcon = {
        item = { kind = "icon", symbolId = "Apple" },
        x1 = 50, y1 = 50, x2 = 70, y2 = 70, width = 2,
    }
    assert(Stroke.hitsRecord(boxIcon, { x = 47, y = 60 }, { x = 47, y = 60 }, 5) == true)
    assert(Stroke.hitsRecord(boxIcon, { x = 10, y = 10 }, { x = 20, y = 20 }, 4) == false)
    print("Batch 2 test 2 (icon eraser hitsRecord) PASS")
end

-- 3, 4 & 5. Multi-stage right-click, standard-mode whole eraser, editBounds overlay + center,
-- DiffReview default normalization + 2-step discard exit.
do
    local files = {}
    local origList, origRead, origWrite = Storage.listPacks, Storage.readPack, Storage.writePack
    local origReadStates, origWriteStates = Storage.readStates, Storage.writeStates
    local origReadLock, origWriteLock = Storage.readEditingLock, Storage.writeEditingLock
    Storage.listPacks = function()
        local out = {}; for k in pairs(files) do out[#out + 1] = k end; table.sort(out); return out, nil
    end
    Storage.readPack = function(n) return files[n], files[n] and nil or "missing" end
    Storage.writePack = function(n, c) files[n] = c; return true, nil end
    Storage.readStates = function() return nil, nil end
    Storage.writeStates = function() return true, nil end
    Storage.readEditingLock = function() return nil, nil end
    Storage.writeEditingLock = function() return true, nil end

    -- Simulate legacy JSON omitting default fields (rotation, anchorX/Y, matchPerspective, applyZoom, minZoom, maxZoom).
    local packId = "batch2_legacy_pack"
    files[packId .. ".json"] = assert(Json.encode({
        schemaVersion = 1, packId = packId, name = { en = "Legacy Pack", cn = "Legacy Pack" },
        author = "QA", version = "1.0.0", defaultEnabled = true, requiredIconMods = Json.array({}),
        regions = {{
            id = "muldraugh", name = { en = "Muldraugh", cn = "Muldraugh" }, defaultEnabled = true,
            scope = { type = "vanilla", modIds = Json.array({}) },
            symbols = {
                { id = "s1", kind = "texture", symbolId = "Chicken", x = 10617.44, y = 9875.56, r = 1, g = 1, b = 1, a = 1, scale = 1 },
                { id = "s2", kind = "text", text = "Market", x = 10660, y = 9900, r = 1, g = 1, b = 1, a = 1, scale = 1 },
            },
        }},
    }))
    PackManager.reset()
    assert(PackManager.reload())

    local camX, camY = 1000, 1000 -- Far outside Muldraugh bounds.
    local linesDrawn, rectsDrawn, textsDrawn = 0, 0, 0
    local map = ISPanel:new(0, 0, 1280, 760)
    map.mapAPI = {
        getZoomF = function() return 14 end,
        centerOn = function(_, x, y) camX, camY = x, y end,
        worldToUIX = function(_, wx) return (wx - camX) + 640 end,
        worldToUIY = function(_, _, wy) return (wy - camY) + 380 end,
        uiToWorldX = function(_, ux) return (ux - 640) + camX end,
        uiToWorldY = function(_, _, uy) return (uy - 380) + camY end,
    }
    function map:drawLine() linesDrawn = linesDrawn + 1 end
    function map:drawRect() rectsDrawn = rectsDrawn + 1 end
    function map:drawTextZoomed() textsDrawn = textsDrawn + 1 end
    function map:setStencilRect() end
    function map:clearStencilRect() end

    local sess = assert(Session.open(map, packId, "muldraugh", { expectedSource = "file" }))
    assert(sess.standardOnly == true)
    assert(sess.editBounds ~= nil and sess.editBounds.x1 < 10617 and sess.editBounds.x2 > 10660)
    -- Camera started at (1000,1000) outside bounds -> must auto-center inside bounds.
    assert(camX >= sess.editBounds.x1 and camX <= sess.editBounds.x2 and camY >= sess.editBounds.y1 and camY <= sess.editBounds.y2,
        "opening pack session outside bounds must auto-center")

    -- Render overlay must draw 4 amber border edges + region tag.
    Session.renderOverlay(map)
    assert(linesDrawn == 4 and rectsDrawn >= 1 and textsDrawn >= 1,
        "editBounds overlay should draw 4 border lines and region tag")

    local st = sess.state
    -- Standard mode must allow eraser and force whole-item mode.
    assert(st:action("eraser") == true and st.tool == "eraser")
    assert(Gestures.eraserWhole(st) == true)
    st:action("whole")
    assert(st.whole == true and Gestures.eraserWhole(st) == true, "standard mode keeps eraser in whole-item mode")

    -- Actually erase the text symbol on map using eraser controller path, then undo it.
    local beforeCount = #st.controller.doc.items
    local textItem = st.controller.doc.items[2]
    local tx = map.mapAPI:worldToUIX(textItem.x, textItem.y)
    local ty = map.mapAPI:worldToUIY(textItem.x, textItem.y)
    assert(st.controller:beginEraser(tx, ty, { ui = map, radius = 16, whole = true, layerId = "default", zoom = 14, worldScale = 1,
        project = function(wx, wy) return map.mapAPI:worldToUIX(wx, wy), map.mapAPI:worldToUIY(wx, wy) end }))
    assert(st.controller:finishEraser())
    assert(#st.controller.doc.items == beforeCount - 1, "standard mode eraser must erase text symbol")
    assert(st:action("undo") and #st.controller.doc.items == beforeCount, "erased symbol must restore via undo")

    -- Multi-stage right-click return back to select:
    -- 3a. stylePick -> cancelled.
    st.stylePick = { reopen = false }
    assert(Runtime.right(map, 640, 380, true) and st.stylePick == nil)
    -- 3b. notePick -> cancelled.
    st.notePick = true
    assert(Runtime.right(map, 640, 380, true) and st.notePick == nil)
    -- 3c. eraser tool -> returns to select tool.
    assert(st:action("eraser") and st.tool == "eraser")
    assert(Runtime.right(map, 640, 380, true) and st.tool == "select")
    -- 3d. text tool -> returns to select tool.
    assert(st:action("text") and st.tool == "text")
    assert(Runtime.right(map, 640, 380, true) and st.tool == "select")
    -- 3e. select + multi -> exits multi first, keeping selection; next right-click clears selection.
    st.controller:setSelection({ st.controller.doc.items[1].id }, st.controller.doc.items[1].id)
    st.multi = true
    assert(Runtime.right(map, 640, 380, true) and st.tool == "select" and st.multi == false and st.controller:selectionCount() == 1)
    assert(Runtime.right(map, 640, 380, true) and st.tool == "select" and st.controller:selectionCount() == 0)
    assert(Session.isEditing(map), "right-click on idle select must never close session")

    -- 5. Move only coordinates of legacy Chicken symbol -> DiffReview must not show nil-vs-default noise!
    st.controller.doc.items[1].x = 10620.03
    st.controller.doc.items[1].y = 9876.33
    st:changed()
    assert(Session.requestSave(map) == true)
    local panel = assert(map._cmlPackDiffReview)
    local foundModifiedRow = false
    for _, row in ipairs(panel.rows or {}) do
        if row.right and row.left:find("Chicken", 1, true) then
            foundModifiedRow = true
            assert(not row.left:find("Rotation", 1, true), "legacy omitted rotation must not appear as diff: " .. row.left)
            assert(not row.left:find("AnchorX", 1, true), "legacy omitted anchorX must not appear as diff: " .. row.left)
            assert(not row.left:find("MaxZoom", 1, true), "legacy omitted maxZoom must not appear as diff: " .. row.left)
            assert(not row.left:find("Perspective", 1, true), "legacy omitted perspective must not appear as diff: " .. row.left)
        end
    end
    assert(foundModifiedRow, "expected modified Chicken row in diff review")

    -- Overlay must hide while DiffReview is open.
    linesDrawn = 0
    Session.renderOverlay(map)
    assert(linesDrawn == 0, "editBounds overlay must hide while diff review is open")

    -- Two-step Discard & Exit button on DiffReview.
    assert(panel.discardBtn ~= nil, "diff review must expose Discard & Exit button")
    assert(panel.discardBtn.title == "Discard & Exit")
    panel.discardBtn.onclick(panel, panel.discardBtn)
    assert(panel.discardConfirmed == true and panel.discardBtn.title == "Confirm Discard?", "first click arms confirm")
    assert(Session.isEditing(map), "first click must not discard yet")
    panel.discardBtn.onclick(panel, panel.discardBtn)
    assert(not Session.isEditing(map) and map._cmlPackDiffReview == nil, "second click discards and exits session")
    assert(PackManager.getSessionHiddenRegion(map) == nil, "discard exit restores hidden pack region")

    -- Toolbar More menu discardPack on clean session exits immediately.
    local sess2 = assert(Session.open(map, packId, "muldraugh", { expectedSource = "file" }))
    local bar = assert(map._cmlCanvasToolbar)
    local hasDiscardMore = false
    for _, cmd in ipairs(bar.more or {}) do
        if cmd.key == "discardPack" then hasDiscardMore = true; break end
    end
    assert(hasDiscardMore, "pack toolbar More menu must include discardPack")
    assert(sess2.state:action("discardPack") == true and not Session.isEditing(map), "clean discardPack exits directly")

    Storage.listPacks, Storage.readPack, Storage.writePack = origList, origRead, origWrite
    Storage.readStates, Storage.writeStates = origReadStates, origWriteStates
    Storage.readEditingLock, Storage.writeEditingLock = origReadLock, origWriteLock
    PackManager.reset()
    print("Batch 2 tests 3, 4 & 5 (right-click, eraser, overlay, diff norm & discard exit) PASS")
end

getText = origGetText
getTimestampMs = origGetTimestampMs
getTextManager = origGetTextManager
ISPanel = origISPanel
ISButton = origISButton
ISTextEntryBox = origISTextEntryBox
print("ALL BATCH 2 UX FIX TESTS PASS")
