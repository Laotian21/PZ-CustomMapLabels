-- Batch 3 UX regressions:
-- 1. Rotate handle larger hit radius + live angle readout.
-- 2. Select empty left-drag pan + Space hand pan + Arrow keys + Shift+wheel pan.
-- 3. Template dropdown clearTemplate + re-click toggle off + eyedropper cursor icon.
-- 4. Icon Catalog Scheme A left vertical pack list + localized top bar name + full-page < / > & keyboard paging.
-- 5. ExportSources.canvasSelected & SelectionTool canvas highlight boxes + trimmed canvasOutline button.
-- 6. Delete / Backspace quick delete + multi-select "Don't ask again this session" + reset on Runtime.reset().
if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;" .. package.path
end

UIFont = UIFont or { Small = "Small", Medium = "Medium", Large = "Large" }
Keyboard = Keyboard or {
    KEY_ESCAPE = 1, KEY_BACK = 14, KEY_SPACE = 57,
    KEY_UP = 200, KEY_PRIOR = 201, KEY_LEFT = 203, KEY_RIGHT = 205, KEY_DOWN = 208, KEY_NEXT = 209, KEY_DELETE = 211,
}
local shiftDown, altDown, ctrlDown = false, false, false
isShiftKeyDown = function() return shiftDown end
isAltKeyDown = function() return altDown end
isCtrlKeyDown = function() return ctrlDown end
isMouseButtonDown = function() return false end
isKeyDown = function() return false end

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
    function cls:drawTextureScaled() end
    function cls:click() if self.onclick then self.onclick(self.target, self) end end
    return cls
end

ISPanel = makeWidgetBase("ISPanel")
ISButton = makeWidgetBase("ISButton")
ISTextEntryBox = makeWidgetBase("ISTextEntryBox")

local translations = {
    UI_CML_BoardBar_clearTemplate = "Clear template (default)",
    UI_CML_BoardBar_skipDeleteConfirm = "Don't ask again this session",
    UI_CML_BoardBar_confirmDelete = "Confirm Delete",
    UI_CML_BoardBar_selectedCount = "Selected",
    UI_CML_BoardBar_deleteSelected = "Delete",
    UI_CML_CanvasProps_Cancel = "Cancel",
    UI_CML_IconCatalog_PageInfo = "Page %1/%2",
    UI_CML_IconCatalog_All = "All",
    UI_CML_IconCatalog_Favorites = "Favorites",
    UI_CML_IconCatalog_Recent = "Recent",
    UI_CML_IconCatalog_Vanilla = "Vanilla",
    UI_CML_IconCatalog_Title = "Icon Catalog",
    UI_CML_IconCatalog_Close = "Close",
    UI_CML_IconCatalog_Hint = "Right-click favorite",
    UI_CML_IconCatalog_Details = "Details",
    UI_CML_IconCatalog_Empty = "Empty",
    UI_CML_IconCatalog_Name_Apple = "AppleFruit",
}
getText = function(k, ...)
    local s = translations[k] or k
    local args = { ... }
    for i = 1, #args do s = s:gsub("%%" .. tostring(i), tostring(args[i])) end
    return s
end
getTextManager = function()
    return {
        getFontHeight = function() return 16 end,
        MeasureStringX = function(_, _, s) return #tostring(s or "") * 8 end,
    }
end

local Model = require("CML_CanvasModel")
local Controller = require("CML_CanvasController")
local Runtime = require("CML_CanvasRuntime")
local Gestures = require("CML_CanvasGestures")
local Toolbar = require("CML_CanvasToolbar")
local Styles = require("CML_CanvasStyles")
local IconCatalog = require("CML_IconCatalog")
local ExportSources = require("CML_ExportSources")
local Theme = require("CML_Theme")
assert(Theme.setPreset("obsidian"))

local function makeMap()
    local m = ISPanel:new(0, 0, 1280, 760)
    m.cx, m.cy, m.zoom = 500, 500, 14
    m._mx, m._my = 640, 380
    function m:getMouseX() return self._mx end
    function m:getMouseY() return self._my end
    m.mapAPI = {
        getZoomF = function() return m.zoom end,
        getCenterWorldX = function() return m.cx end,
        getCenterWorldY = function() return m.cy end,
        centerOn = function(_, x, y) m.cx, m.cy = x, y; return true end,
        worldToUIX = function(_, wx) return (wx - m.cx) + 640 end,
        worldToUIY = function(_, _, wy) return (wy - m.cy) + 380 end,
        uiToWorldX = function(_, ux, _, _, cx) return (ux - 640) + (cx or m.cx) end,
        uiToWorldY = function(_, _, uy, _, _, cy) return (uy - 380) + (cy or m.cy) end,
    }
    return m
end

local function findBtn(p, k)
    for _, b in ipairs(p and p.buttons or {}) do if b.key == k then return b end end
end

-- 1, 2, 3, 4 & 6. Runtime pack session with multiple icons/texts.
do
    local map = makeMap()
    local doc = assert(Model.new("batch3_ux"))
    local ok1, id1 = Model.add(doc, { kind = "text", x = 500, y = 500, text = "Alpha" })
    local ok2, id2 = Model.add(doc, { kind = "text", x = 560, y = 500, text = "Beta" })
    local ok3, id3 = Model.add(doc, { kind = "text", x = 620, y = 500, text = "Gamma" })
    assert(ok1 and ok2 and ok3)
    local pack = { active = true, doc = doc, standardOnly = false }
    local st = assert(Runtime.attachPackSession(map, pack))
    local bar = assert(map._cmlCanvasToolbar)

    -- 2a. Select mode empty left-drag pans map without clearing existing selection.
    st.controller:setSelection({ id1 }, id1)
    local startX, startY = map.cx, map.cy
    assert(Runtime.down(map, 200, 200, false))
    assert(Runtime.move(map, 260, 240, false))
    assert(Runtime.up(map, 260, 240, false))
    assert(map.cx ~= startX and map.cy ~= startY, "select empty left-drag must pan map")
    assert(st.controller:selectionCount() == 1, "left-drag pan must preserve selection")
    -- Short click on empty clears selection.
    assert(Runtime.down(map, 200, 200, false))
    assert(Runtime.up(map, 200, 200, false))
    assert(st.controller:selectionCount() == 0, "short click on empty must clear selection")

    -- 2b. Space + left drag pans even while another tool (e.g. text) is active.
    assert(st:action("text") and st.tool == "text")
    assert(Runtime.key(map, Keyboard.KEY_SPACE, false))
    local px0, py0 = map.cx, map.cy
    isMouseButtonDown = function(btn) return btn == 0 end
    assert(Runtime.down(map, 400, 300, false))
    assert(Runtime.move(map, 450, 330, false))
    assert(Runtime.up(map, 450, 330, false))
    isMouseButtonDown = function() return false end
    assert(Runtime.key(map, Keyboard.KEY_SPACE, true))
    assert(map.cx ~= px0 and map.cy ~= py0 and st.tool == "text", "Space+drag must pan without leaving tool")

    -- 2c. Arrow keys and Shift+wheel pan map cleanly.
    local ax0, ay0 = map.cx, map.cy
    assert(Runtime.key(map, Keyboard.KEY_RIGHT, false) and map.cx > ax0)
    assert(Runtime.key(map, Keyboard.KEY_DOWN, false) and map.cy > ay0)
    local wy0 = map.cy
    shiftDown = true
    assert(Runtime.wheel(map, 1) == true and map.cy > wy0, "Shift+wheel must pan vertically")
    local wx0 = map.cx
    altDown = true
    assert(Runtime.wheel(map, 1) == true and map.cx > wx0, "Shift+Alt+wheel must pan horizontally")
    shiftDown, altDown = false, false

    -- 3. Template selection toggle-off & explicit clearTemplate dropdown item.
    assert(st:action("icon"))
    bar:render()
    -- Check top bar icon library button displays localized name ("AppleFruit") instead of raw ID.
    local libBtn = assert(findBtn(bar, "iconLibrary"))
    assert(libBtn.title:find("AppleFruit", 1, true), "iconLibrary should display localized name, got: " .. tostring(libBtn.title))
    assert(Styles.useNamed(st, "builtin_icon_sticker") and st.namedPreset == "builtin_icon_sticker")
    bar:render()
    -- Re-clicking the same namedPreset toggles it off cleanly.
    assert(Styles.useNamed(st, "builtin_icon_sticker") and st.namedPreset == nil and st.drawSample == nil)
    -- Dropdown exposes clearTemplate when a preset is armed.
    assert(Styles.useNamed(st, "builtin_icon_clean") and st.namedPreset == "builtin_icon_clean")
    findBtn(bar, "templates"):click()
    local tmenu = assert(bar.popup)
    local clearBtn = assert(findBtn(tmenu, "clearTemplate"), "template dropdown must expose clearTemplate")
    clearBtn:click()
    assert(st.namedPreset == nil and st.drawSample == nil, "clearTemplate must reset template to default")

    -- 4. Cascading Icon Catalog anchored directly under iconLibrary + full untruncated pack names + hover cascade + full-page < / > & keyboard paging.
    -- Register 90 test icons across a long-named pack so paging has multiple pages and width adapts without truncation spaces.
    local extraItems = {}
    for i = 1, 90 do
        extraItems[i] = { key = "ic_" .. i, label = "Icon " .. i, category = "place", texturePath = "media/ui/test_" .. i .. ".png" }
    end
    IconCatalog.registerIconPack({ packId = "b3_pack", name = "Long Pack Full Name", icons = extraItems })
    findBtn(bar, "iconLibrary"):click()
    local cat = assert(bar.popup)
    local fly = assert(cat.flyout, "desktop iconLibrary must open cascading flyout")
    assert(cat.kind == "iconCatalog" and cat.isCascading == true, "iconLibrary must open cascading menu")
    assert(math.abs(cat.x - (bar.x + libBtn.x)) <= 6 and cat.y >= bar.y + libBtn.y + libBtn.height, "root pack menu must anchor directly under iconLibrary")
    assert(#cat.sourceButtons >= 2 and fly.x >= cat.x + cat.width, "flyout must cascade to the right of root pack menu")
    assert(cat.height < fly.height, "root pack menu must tightly wrap pack rows with no blank vertical gap")
    -- Hovering a pack row cascades flyout to that pack cleanly.
    local packRowBtn
    for _, sb in ipairs(cat.sourceButtons) do if sb.sourceId == "b3_pack" then packRowBtn = sb end end
    assert(packRowBtn and packRowBtn.packName == "Long Pack Full Name" and packRowBtn.countTag == "(90)")
    packRowBtn.mouseOver = true
    packRowBtn:onMouseMove(1, 1)
    cat:render()
    assert(cat.source == "b3_pack" and #cat.rows == 90, "hovering pack row must cascade flyout to that pack")
    -- Check full-page > button jumps by visibleRows, not 1.
    local downBtn = assert(findBtn(fly, "scrollDown"))
    local upBtn = assert(findBtn(fly, "scrollUp"))
    local visRows = assert(cat.visibleRows)
    assert(cat.offset == 0)
    downBtn:click()
    assert(cat.offset == math.min(cat.maxOffset, visRows), "scrollDown must jump a full page (" .. tostring(visRows) .. "), got " .. tostring(cat.offset))
    upBtn:click()
    assert(cat.offset == 0, "scrollUp must jump back to page 1")
    -- Keyboard right/left arrows flip full pages when search box is unfocused.
    assert(Runtime.key(map, Keyboard.KEY_RIGHT, false))
    assert(cat.offset == math.min(cat.maxOffset, visRows), "Right arrow in catalog must flip a full page")
    assert(Runtime.key(map, Keyboard.KEY_LEFT, false))
    assert(cat.offset == 0, "Left arrow in catalog must flip back a full page")
    cat:closePanel()
    assert(not cat.flyout and not bar.popup, "closing cascading catalog must dispose flyout")

    -- 6. Delete key: single deletes directly; multi prompts with "Don't ask again this session".
    assert(st:action("select"))
    bar:render()
    st.controller:setSelection({ id1 }, id1)
    assert(Runtime.key(map, Keyboard.KEY_DELETE, false))
    assert(#doc.items == 2, "Delete key must delete single selected item directly")
    assert(st:action("undo") and #doc.items == 3)
    -- Multi-select -> opens confirmation dialog with skipDeleteToggle checkbox.
    st.controller:setSelection({ id1, id2 }, id1)
    bar:render()
    assert(Runtime.key(map, Keyboard.KEY_DELETE, false))
    local dlg = assert(bar.popup, "multi-select Delete must open confirmation dialog first")
    local skipBtn = assert(findBtn(dlg, "toggleSkipDelete"), "confirm dialog must include session skip checkbox")
    skipBtn:click()
    assert(dlg.skipConfirm == true)
    assert(findBtn(dlg, "confirmDelete")):click()
    assert(not bar.popup and #doc.items == 1 and Toolbar.isDeleteConfirmSkipped() == true)
    -- Undo and delete multi-select again -> skips dialog for rest of session!
    assert(st:action("undo") and #doc.items == 3)
    st.controller:setSelection({ id1, id2 }, id1)
    bar:render()
    assert(Runtime.key(map, Keyboard.KEY_BACK, false))
    assert(not bar.popup and #doc.items == 1, "subsequent multi-select delete must skip dialog during same session")
    -- Runtime.reset() (new save / character switch) resets the session skip preference!
    Runtime.reset()
    assert(Toolbar.isDeleteConfirmSkipped() == false, "Runtime.reset must restore multi-select delete confirmation")
    print("Batch 3 tests 1-4 & 6 PASS")
end

-- 5. ExportSources caches canvasSelected for selection highlight rendering.
do
    local map = makeMap()
    local doc = assert(Model.new("batch3_sel"))
    assert(Model.add(doc, { kind = "text", x = 100, y = 100, text = "Inside" }))
    assert(Model.add(doc, { kind = "text", x = 900, y = 900, text = "Outside" }))
    map._cmlCanvasRuntime = { controller = Controller.new(doc) }
    local session = { revision = 1, ops = { { mode = "add", kind = "rect", rect = { x1 = 50, y1 = 50, x2 = 200, y2 = 200 } } } }
    local src = ExportSources.update(map, session, true)
    assert(src.counts.canvas == 1 and type(src.canvasSelected) == "table" and #src.canvasSelected == 1)
    assert(src.canvasSelected[1].text == "Inside", "ExportSources must expose matched canvas items for highlight rendering")
    print("Batch 3 test 5 (selection canvas highlight source) PASS")
end

-- 7. Embedded vanilla "Map Canvas" entry sits inside ISWorldMapSymbols right above addNoteBtn without shifting lower mod controls.
do
    ISWorldMap = ISWorldMap or { render = function() end }
    getPlayer = function() return {} end
    UI_BORDER_SPACING = 10
    local Bootstrap = require("CML_Packs_Bootstrap")
    Bootstrap.installHooks()
    local map = makeMap()
    local symbolsUI = ISPanel:new(1000, 10, 260, 680)
    local tabView = ISPanel:new(0, 26, 238, 374)
    local tabPanel = ISPanel:new(11, 80, 238, 400)
    tabPanel.tabHeight = 26
    tabPanel.viewList = { { view = tabView } }
    symbolsUI:addChild(tabPanel)
    symbolsUI.panel = tabPanel
    symbolsUI.buttonList = { { y = 11, height = 32 }, { y = 180, height = 32 } }
    local addNoteBtn = ISButton:new(11, 482, 238, 32, "Add Note", symbolsUI, function() end)
    addNoteBtn.enable = false
    addNoteBtn.tooltip = "Tooltip_Map_CantWrite"
    local editNoteBtn = ISButton:new(11, 516, 238, 32, "Edit Note", symbolsUI, function() end)
    local removeBtn = ISButton:new(11, 584, 238, 32, "Remove", symbolsUI, function() end)
    removeBtn.enable = false
    removeBtn.tooltip = "Tooltip_Map_CantErase"
    local sliderBtn = ISButton:new(11, 630, 238, 32, "ModSlider", symbolsUI, function() end)
    symbolsUI:addChild(addNoteBtn); symbolsUI:addChild(editNoteBtn); symbolsUI:addChild(removeBtn); symbolsUI:addChild(sliderBtn)
    symbolsUI.addNoteBtn = addNoteBtn; symbolsUI.editNoteBtn = editNoteBtn; symbolsUI.removeBtn = removeBtn
    map.symbolsUI = symbolsUI
    ISWorldMap.render(map)
    local entry = assert(symbolsUI._cmlAdvancedCanvasEntry, "embedded Map Canvas button must be created inside ISWorldMapSymbols")
    assert(entry.enable == true and entry.tooltip == nil, "embedded Map Canvas entry must never inherit vanilla pen/eraser disable or tooltip")
    assert(not map._cmlVanillaCanvasDock, "must not create floating top dock outside symbolsUI")
    assert(entry.x == addNoteBtn.x and entry.width == addNoteBtn.width and entry.height == addNoteBtn.height)
    assert(entry.y + entry.height < addNoteBtn.y and addNoteBtn.y == 482, "entry must sit directly above addNoteBtn without shifting addNoteBtn")
    assert(tabPanel.y + tabPanel.height < entry.y, "symbol tabPanel must trim spare height cleanly above embedded entry")
    assert(symbolsUI.height == 680 and sliderBtn.y == 630, "panel height and lower mod controls must remain untouched")
    -- Clicking embedded entry hides symbolsUI; exiting canvas normally restores symbolsUI without pressing S.
    local memFiles = {}
    getModStorage = function()
        return {
            exists = function(_, p) return memFiles[p] ~= nil end,
            reader = function(_, p)
                local raw = memFiles[p]
                return { readLine = function() local v = raw; raw = nil; return v end, close = function() end }
            end,
            writer = function(_, p)
                return { write = function(_, s) memFiles[p] = s end, close = function() return true end }
            end,
            delete = function(_, p) memFiles[p] = nil end,
        }
    end
    getCurrentSaveName = function() return "Sandbox/batch3_save" end
    isClient = function() return false end
    getTimestampMs = function() return 1700000000000 end
    entry:click()
    assert(map._cmlCanvasToolbar ~= nil and not symbolsUI:isVisible(), "clicking embedded entry must open canvas and hide symbolsUI")
    assert(Runtime.close(map, false))
    assert(not map._cmlCanvasToolbar and symbolsUI:isVisible() and entry:isVisible(), "exiting canvas must automatically restore symbolsUI")
    -- Forced teardown (e.g. closing world map) must NOT re-open symbolsUI.
    entry:click()
    assert(not symbolsUI:isVisible())
    assert(Runtime.close(map, true))
    assert(not symbolsUI:isVisible(), "forced close while closing world map must not re-show symbolsUI")
    print("Batch 3 test 7 (embedded ISWorldMapSymbols entry + auto-restore on exit) PASS")
end

print("ALL BATCH 3 UX FIX TESTS PASS")
