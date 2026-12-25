-- Restricted canvas facade for isolated label-pack drafts.
-- It edits only session-owned userDefined symbols inside the active pack lock
-- and never touches player personal notes or personal canvas layers.
local Engine = require("CML_Engine")
local Exporter = require("CML_PackExporter")
local Toolbar = require("CML_CanvasToolbar")
local Props = require("CML_CanvasProperties")
local Visibility = require("CML_MapVisibility")
local IconCatalog = require("CML_IconCatalog")
local Projection = require("CML_CanvasProjection")
local Scale = require("CML_CanvasScale")
local translate = require("CML_GlyphFallback").translate

local PackCanvas = {}
local State = {}
State.__index = State

local function tr(key, ...)
    if type(getText) == "function" then
        local ok, value = pcall(translate, key, ...)
        if ok and type(value) == "string" and value ~= key then return value end
    end
    return key
end

local function nowMs()
    if type(getTimestampMs) == "function" then
        local ok, ms = pcall(getTimestampMs)
        if ok and type(ms) == "number" then return ms end
    end
    if os and type(os.clock) == "function" then
        return math.floor(os.clock() * 1000)
    end
    return 0
end

local function finite(n)
    return type(n) == "number" and n == n and math.abs(n) < math.huge
end

local function copySnapshot(s)
    if type(s) ~= "table" then return s end
    local out = {}
    for k, v in pairs(s) do out[k] = v end
    return out
end

local function call(obj, name, ...)
    if not obj or type(obj[name]) ~= "function" then return false end
    local ok = pcall(obj[name], obj, ...)
    return ok
end

local function isRecoveryLock(lock)
    if type(lock) ~= "table" then return true end
    local phase = tostring(lock.phase or "")
    return lock.needsRecovery == true
        or phase == "SAVING"
        or phase == "PREPARING"
        or phase:sub(-16) == "_CLEANUP_PENDING"
end

local function pointInWidget(w, x, y)
    if not w or Visibility.hidden(w) then return false end
    local wx = w.getX and w:getX() or w.x
    local wy = w.getY and w:getY() or w.y
    local ww = w.getWidth and w:getWidth() or w.width
    local wh = w.getHeight and w:getHeight() or w.height
    if type(wx) ~= "number" or type(wy) ~= "number" or type(ww) ~= "number" or type(wh) ~= "number" then
        return false
    end
    return x >= wx and y >= wy and x < wx + ww and y < wy + wh
end

local function snapshot(state, sym, index)
    local ok, snap = pcall(Exporter.extractSymbolSnapshot, state.api, sym, index, { includeShared = false, keepRawColor = true })
    if ok and snap then return snap end
end

function State:activeLock()
    if self.editor and type(self.editor.getActiveLock) == "function" then
        return self.editor.getActiveLock()
    end
    return nil
end

function State:lockSummary()
    if self.editor and type(self.editor.getActiveLockSummary) == "function" then
        return self.editor.getActiveLockSummary()
    end
    return self:activeLock()
end

function State:canEdit()
    local lock = self:lockSummary()
    if lock then
        self.recovery = isRecoveryLock(lock)
    end
    if self.recovery then return false end
    if lock and lock.phase ~= "EDITING" then return false end
    if not self.ui or self.ui._cmlPackDiffReview or self.ui._cmlPackIconBar then return false end
    return true
end

function State:hitsUi(x, y)
    local ui = self.ui
    if not ui or type(x) ~= "number" or type(y) ~= "number" then return false end
    for _, key in ipairs({
        "_cmlPackDiffReview", "_cmlEditBanner", "_cmlPackCanvasToolbar", "_cmlPackProps",
        "buttonPanel", "symbolsUI", "keyUI", "_cmlPacksBtn", "optionsUI", "stashMapUI",
    }) do
        if pointInWidget(ui[key], x, y) then return true end
    end
    local iconBar = ui._cmlPackIconBar
    if iconBar and pointInWidget(iconBar.popup, x, y) then return true end
    return false
end

function State:findSymbolIndex(targetSym)
    if not targetSym or not self.api then return nil end
    local okTotal, total = pcall(function()
        return self.api.getSymbolCount and self.api:getSymbolCount() or 0
    end)
    if not okTotal or type(total) ~= "number" or total < 0 then return nil end
    for i = total - 1, 0, -1 do
        local okAt, current = pcall(self.api.getSymbolByIndex, self.api, i)
        if okAt and current == targetSym then return i end
    end
    return nil
end

function State:refreshOwned()
    local lock = self:activeLock()
    self.recovery = lock ~= nil and isRecoveryLock(lock) or self.recovery
    if not lock or not self.api then
        self.entries = {}
        if self.selected and not self.selected.deleted then
            self.selected = nil
            Props.closePack(self.ui)
        end
        return self.entries
    end

    local prevBySym = {}
    for _, e in ipairs(self.entries or {}) do
        if e.sym then prevBySym[e.sym] = e end
    end
    if self.selected and self.selected.sym then prevBySym[self.selected.sym] = self.selected end

    local liveRefs = self.editor.getActiveDraftRefs and self.editor.getActiveDraftRefs(self.api) or nil
    local wanted = nil
    local preExisting = nil
    if not liveRefs then
        wanted = {}
        for _, snap in ipairs(lock.baselineSymbols or {}) do
            local key = self.editor.buildSnapshotKey(snap)
            wanted[key] = (wanted[key] or 0) + 1
        end
        preExisting = {}
        for k, c in pairs(lock.preExistingFps or {}) do
            preExisting[k] = c
        end
    end

    local entries = {}
    local okTotal, total = pcall(function()
        return self.api.getSymbolCount and self.api:getSymbolCount() or 0
    end)
    if not okTotal or type(total) ~= "number" or total < 0 then
        self.entries = {}
        return self.entries
    end

    for i = 0, total - 1 do
        local okSym, sym = pcall(self.api.getSymbolByIndex, self.api, i)
        if not okSym then sym = nil end
        local okUser, user = false, false
        if sym and type(sym.isUserDefined) == "function" then
            okUser, user = pcall(sym.isUserDefined, sym)
        end
        user = okUser and user == true
        local owned = false
        local snap, key = nil, nil
        if user then
            if liveRefs then
                if liveRefs[sym] then
                    snap = snapshot(self, sym, i)
                    if snap then
                        key = self.editor.buildSnapshotKey(snap)
                        owned = true
                    end
                end
            else
                snap = snapshot(self, sym, i)
                key = snap and self.editor.buildSnapshotKey(snap) or nil
                if key then
                    if (preExisting[key] or 0) > 0 then
                        preExisting[key] = preExisting[key] - 1
                    elseif (wanted[key] or 0) > 0 then
                        wanted[key] = wanted[key] - 1
                        owned = true
                    elseif prevBySym[sym] then
                        owned = true
                    end
                end
            end
        end
        if owned and snap then
            local entry = prevBySym[sym]
            if entry then
                entry.index = i
                entry.snap = snap
                entry.key = key
                entry.deleted = false
            else
                entry = { sym = sym, index = i, snap = snap, key = key, revision = 1, deleted = false }
            end
            entries[#entries + 1] = entry
        end
    end

    -- Keep soft-deleted draft records out of the visible list.  The selected
    -- entry remains bound separately, so undo/restore still targets the exact
    -- session object without making a deleted row look live.
    self.deletedEntries = self.deletedEntries or {}
    for _, e in ipairs(self.entries or {}) do
        if e.deleted then self.deletedEntries[e] = true end
    end
    self.entries = entries
    if self.selected and not self.selected.deleted then
        local found = false
        for _, e in ipairs(entries) do
            if e == self.selected then found = true; break end
        end
        if not found then
            self.selected = nil
            Props.closePack(self.ui)
        end
    end
    return entries
end

function State:entryFor(symOrEntry)
    if not symOrEntry then return nil end
    if self.selected == symOrEntry then return self.selected end
    for _, e in ipairs(self.entries or {}) do
        if e == symOrEntry or e.sym == symOrEntry then return e end
    end
    return nil
end

function State:worldAt(x, y)
    local api = self.ui and self.ui.mapAPI
    if not api or type(api.uiToWorldX) ~= "function" or type(api.uiToWorldY) ~= "function" then return nil end
    local wx, wy = api:uiToWorldX(x, y), api:uiToWorldY(x, y)
    if not finite(wx) or not finite(wy) then return nil end
    return wx, wy
end

function State:screenOf(snap)
    local api = self.ui and self.ui.mapAPI
    if not api or not snap or type(api.worldToUIX) ~= "function" or type(api.worldToUIY) ~= "function" then return nil end
    local sx, sy = api:worldToUIX(snap.x, snap.y), api:worldToUIY(snap.x, snap.y)
    if not finite(sx) or not finite(sy) then return nil end
    return sx, sy
end

function State:pick(x, y)
    local best, dist = nil, 24 * 24
    for _, e in ipairs(self.entries or {}) do
        if not e.deleted then
            local sx, sy = self:screenOf(e.snap)
            if sx and sy then
                local dx, dy = sx - x, sy - y
                local d = dx * dx + dy * dy
                if d < dist then best, dist = e, d end
            end
        end
    end
    return best
end

function State:pushUndo(op)
    self.undo[#self.undo + 1] = op
    self.redo = {}
end

function State:applySnapshot(sym, snap)
    if not sym or not snap then return false end
    local ok = pcall(Engine.applySymbolProps, sym, {
        x = snap.x, y = snap.y, r = snap.r or 0, g = snap.g or 0, b = snap.b or 0, a = snap.a or 1,
        scale = snap.scale or 1, rotation = snap.rotation or 0,
        anchorX = snap.anchorX or 0.5, anchorY = snap.anchorY or 0.5,
        matchPerspective = snap.matchPerspective == true, applyZoom = snap.applyZoom ~= false,
        minZoom = snap.minZoom or 0, maxZoom = snap.maxZoom or 24, userDefined = true,
    })
    if not ok then return false end
    if finite(snap.x) and finite(snap.y) and type(sym.setPosition) == "function" then
        if not pcall(sym.setPosition, sym, snap.x, snap.y) then return false end
    end
    if snap.kind == "text" and snap.text ~= nil and type(sym.setTranslatedText) == "function" then
        if not pcall(sym.setTranslatedText, sym, snap.text) then return false end
    end
    return true
end

function State:spawn(snap)
    if not snap or not self.api then return nil end
    local ok, sym = pcall(function()
        if snap.kind == "text" then
            return self.api:addTranslatedText(snap.text or "", snap.layerID or "text-note", snap.x, snap.y)
        end
        return self.api:addTexture(snap.symbolId, snap.x, snap.y)
    end)
    if not ok or not sym then return nil end
    call(sym, "setUserDefined", true)
    if not self:applySnapshot(sym, snap) then
        local idx = self:findSymbolIndex(sym)
        if idx ~= nil and type(self.api.removeSymbolByIndex) == "function" then
            pcall(self.api.removeSymbolByIndex, self.api, idx)
        end
        return nil
    end
    if self.editor and type(self.editor.registerDraftRef) == "function" then
        self.editor.registerDraftRef(self.api, sym)
    end
    return sym
end

function State:removeSymbol(sym)
    if not sym or not self.api or type(self.api.removeSymbolByIndex) ~= "function" then return false end
    local idx = self:findSymbolIndex(sym)
    if idx == nil then return false end
    local ok = pcall(self.api.removeSymbolByIndex, self.api, idx)
    if ok and self.editor and type(self.editor.unregisterDraftRef) == "function" then
        self.editor.unregisterDraftRef(self.api, sym)
    end
    return ok
end

function State:changed()
    local banner = self.ui and self.ui._cmlEditBanner
    if banner and type(banner.markChanged) == "function" then banner:markChanged() end
    if self.editor and type(self.editor.syncBanner) == "function" then self.editor.syncBanner(self.ui) end
    if Engine.markDirty then Engine.markDirty(false) end
end

function State:setTool(tool)
    if not self:canEdit() then return false end
    if tool == "line" or tool == "shape" or tool == "pencil" or tool == "rich" or tool == "callout" then
        self.statusKey = "UI_CML_Pack_UnsupportedReason"
        return false
    end
    self.tool = tool
    return true
end

function State:applyEntrySnapshot(entry, targetSnap)
    if not entry or not entry.sym or not targetSnap then return false end
    if targetSnap.kind == "texture" and entry.snap and targetSnap.symbolId ~= entry.snap.symbolId then
        local replacement = self:spawn(targetSnap)
        if not replacement then return false end
        local oldSym = entry.sym
        if not self:removeSymbol(oldSym) then
            self:removeSymbol(replacement)
            return false
        end
        entry.sym = replacement
    elseif not self:applySnapshot(entry.sym, targetSnap) then
        return false
    end
    entry.snap = copySnapshot(targetSnap)
    entry.revision = (entry.revision or 1) + 1
    return true
end

function State:edit(entry, patch)
    if not self:canEdit() or not entry or entry.deleted or not entry.sym or type(patch) ~= "table" then
        return false, "UI_CML_CanvasProps_Invalid"
    end
    local before = copySnapshot(entry.snap)
    local after = copySnapshot(entry.snap)
    for k, v in pairs(patch) do after[k] = v end
    if not self:applyEntrySnapshot(entry, after) then
        return false, "UI_CML_CanvasProps_Invalid"
    end
    self:pushUndo({ kind = "edit", entry = entry, before = before, after = copySnapshot(entry.snap) })
    self:refreshOwned()
    self:changed()
    return true
end

function State:down(x, y, outside)
    self.cursor = { x = x, y = y }
    if outside or self:hitsUi(x, y) then return false end
    if self.ui and (self.ui._cmlPackDiffReview or self.ui._cmlPackIconBar) then return true end
    if not self:canEdit() then return false end
    if self.tool == "select" then
        local e = self:pick(x, y)
        if not e then
            if self.selected then
                if Props.packIsOpen(self.ui) then
                    if not Props.flushPack(self.ui) then return true end
                    Props.closePack(self.ui)
                end
                self.selected = nil
            end
            return false
        end
        local previous = self.selected
        if previous and previous ~= e and Props.packIsOpen(self.ui) then
            if not Props.flushPack(self.ui) then return true end
        end
        self.selected = e
        local now = nowMs()
        local isDouble = self.lastClick and self.lastClick.entry == e
            and (now - self.lastClick.at) <= 420
            and math.abs(self.lastClick.x - x) <= 10 and math.abs(self.lastClick.y - y) <= 10
        self.lastClick = { entry = e, at = now, x = x, y = y }
        if isDouble or Props.packIsOpen(self.ui) then
            self:openInspector()
        end
        if not e.deleted then
            self.drag = { entry = e, before = copySnapshot(e.snap), moved = false }
        end
        return true
    end
    if self.tool == "text" or self.tool == "icon" then
        local wx, wy = self:worldAt(x, y)
        if not wx then return true end
        if Props.packIsOpen(self.ui) then
            Props.flushPack(self.ui)
            Props.closePack(self.ui)
        end
        local snap = self.tool == "text"
            and { kind = "text", text = tr("UI_CML_Pack_NewLabel"), layerID = "text-note", x = wx, y = wy, scale = 1, rotation = 0, matchPerspective = true, r = 0.92, g = 0.28, b = 0.22, a = 1 }
            or { kind = "texture", symbolId = self.iconSymbolId or "Apple", x = wx, y = wy,
                scale = self.iconScale or 1, rotation = 0, matchPerspective = self.iconPerspective ~= false,
                r = (self.iconColor and self.iconColor.r) or 0.95,
                g = (self.iconColor and self.iconColor.g) or 0.62,
                b = (self.iconColor and self.iconColor.b) or 0.18,
                a = (self.iconColor and self.iconColor.a) or 1 }
        local sym = self:spawn(snap)
        if sym then
            self:refreshOwned()
            local created = self:entryFor(sym)
            if created then
                self.selected = created
                self:pushUndo({ kind = "add", entry = created, snap = copySnapshot(created.snap) })
                self:changed()
            end
        end
        if self.tool ~= "icon" then self.tool = "select" end
        return true
    end
    return false
end

function State:move(x, y, outside)
    self.cursor = { x = x, y = y }
    if not self.drag then return false end
    if not self:canEdit() then self.drag = nil; return false end
    local wx, wy = self:worldAt(x, y)
    if not wx then return true end
    local e = self.drag.entry
    if e and e.sym and not e.deleted and type(e.sym.setPosition) == "function" then
        local ok = pcall(e.sym.setPosition, e.sym, wx, wy)
        if ok then
            e.snap.x, e.snap.y = wx, wy
            self.drag.moved = true
        end
    end
    return true
end

function State:up(x, y, outside)
    self.cursor = { x = x, y = y }
    if not self.drag then return false end
    local drag = self.drag
    self.drag = nil
    if drag.moved and drag.entry then
        local e = drag.entry
        e.revision = (e.revision or 1) + 1
        self:pushUndo({ kind = "move", entry = e, before = drag.before, after = copySnapshot(e.snap) })
        self:changed()
    end
    return true
end

function State:deleteSelected()
    if not self:canEdit() or not self.selected or self.selected.deleted then return false end
    local e = self.selected
    if not e.sym then return false end
    local snap = copySnapshot(e.snap)
    if not self:removeSymbol(e.sym) then return false end
    e.sym = nil
    e.deleted = true
    e.revision = (e.revision or 1) + 1
    self:pushUndo({ kind = "delete", entry = e, snap = snap })
    self:refreshOwned()
    self:changed()
    return true
end

function State:restoreSelected()
    if not self:canEdit() or not self.selected or not self.selected.deleted then return false end
    local e = self.selected
    local sym = self:spawn(e.snap)
    if not sym then return false end
    e.sym = sym
    e.deleted = false
    e.revision = (e.revision or 1) + 1
    self:pushUndo({ kind = "restore", entry = e, snap = copySnapshot(e.snap) })
    self:refreshOwned()
    self:changed()
    return true
end

function State:alignGrid()
    if not self:canEdit() or not self.selected or self.selected.deleted then return false end
    local e = self.selected
    if not e.sym or type(e.sym.setPosition) ~= "function" then return false end
    local before = copySnapshot(e.snap)
    local step = 10
    local x = math.floor(e.snap.x / step + 0.5) * step
    local y = math.floor(e.snap.y / step + 0.5) * step
    if x == e.snap.x and y == e.snap.y then return true end
    local ok = pcall(e.sym.setPosition, e.sym, x, y)
    if not ok then return false end
    e.snap.x, e.snap.y = x, y
    e.revision = (e.revision or 1) + 1
    self:pushUndo({ kind = "move", entry = e, before = before, after = copySnapshot(e.snap) })
    self:changed()
    return true
end

function State:undoAction(op, reverse)
    local e = op.entry
    if op.kind == "move" then
        local p = reverse and op.before or op.after
        if e and e.sym and e.sym.setPosition and p and finite(p.x) and finite(p.y) then
            local ok = pcall(e.sym.setPosition, e.sym, p.x, p.y)
            if ok then
                e.snap.x, e.snap.y = p.x, p.y
                e.revision = (e.revision or 1) + 1
                return true
            end
        end
        return false
    elseif op.kind == "edit" then
        local target = reverse and op.before or op.after
        return e ~= nil and self:applyEntrySnapshot(e, target)
    elseif op.kind == "add" then
        if reverse then
            if not e or not e.sym or not self:removeSymbol(e.sym) then return false end
            e.sym = nil
            e.deleted = true
            e.revision = (e.revision or 1) + 1
            return true
        end
        local sym = self:spawn(op.snap)
        if not sym then return false end
        if e then
            e.sym = sym
            e.deleted = false
            e.snap = copySnapshot(op.snap)
            e.revision = (e.revision or 1) + 1
        end
        return true
    elseif op.kind == "delete" then
        if reverse then
            local sym = self:spawn(op.snap)
            if not sym then return false end
            if e then
                e.sym = sym
                e.deleted = false
                e.snap = copySnapshot(op.snap)
                e.revision = (e.revision or 1) + 1
            end
            return true
        end
        if not e or not e.sym or not self:removeSymbol(e.sym) then return false end
        e.sym = nil
        e.deleted = true
        e.revision = (e.revision or 1) + 1
        return true
    elseif op.kind == "restore" then
        if reverse then
            if not e or not e.sym or not self:removeSymbol(e.sym) then return false end
            e.sym = nil
            e.deleted = true
            e.revision = (e.revision or 1) + 1
            return true
        end
        local sym = self:spawn(op.snap)
        if not sym then return false end
        if e then
            e.sym = sym
            e.deleted = false
            e.snap = copySnapshot(op.snap)
            e.revision = (e.revision or 1) + 1
        end
        return true
    end
    return false
end

function State:openInspector()
    if not self:canEdit() then return false end
    local e = self.selected or (self.entries and self.entries[1])
    if not e then return false end
    self.selected = e
    return Props.openPack(self.ui, self, e, function() self:changed() end)
end

function State:openIcons(entry)
    if not self:canEdit() then return nil end
    return Toolbar.openPackIcons(self.ui, self, function(id)
        if entry and not entry.deleted and entry.sym then
            return self:edit(entry, { symbolId = id })
        end
        self.iconSymbolId = id
        self.tool = "icon"
        return true
    end)
end

function State:action(key, arg)
    if key == "select" or key == "text" then return self:setTool(key) end
    if key == "icon" or key == "iconSymbol" then
        if type(arg) == "string" and arg ~= "" then self.iconSymbolId = arg end
        return self:setTool("icon")
    end
    if key == "iconScale" then
        self.iconScale = (self.iconScale or 1) >= 2 and .5 or (self.iconScale or 1) + .5
        return true
    end
    if key == "iconPerspective" then
        self.iconPerspective = not (self.iconPerspective == true)
        return true
    end
    if key == "iconColor" then
        if arg == nil then self.iconColor = nil; return true end
        if type(arg) ~= "table" then return false end
        self.iconColor = { r = arg.r, g = arg.g, b = arg.b, a = arg.a or 1 }
        return true
    end
    if key == "inspect" then return self:openInspector() end
    if key == "delete" then
        if self.selected and self.selected.deleted then return self:restoreSelected() end
        return self:deleteSelected()
    end
    if key == "align" then return self:alignGrid() end
    if key == "undo" or key == "redo" then
        if not self:canEdit() then return false end
        local src = key == "undo" and self.undo or self.redo
        local dst = key == "undo" and self.redo or self.undo
        local op = table.remove(src)
        if not op then return false end
        if self:undoAction(op, key == "undo") then
            dst[#dst + 1] = op
            self:refreshOwned()
            self:changed()
            return true
        end
        src[#src + 1] = op
    end
    return false
end

function State:draw()
    if not self.ui or self.ui._cmlPackDiffReview or self.ui._cmlPackGuidePreview then return end
    if self.tool == "icon" and self.cursor and not self.drag and not self.ui._cmlPackIconBar then
        local tint = self.iconColor or { r = .95, g = .62, b = .18, a = 1 }
        local drawn = false
        local scaleVal = self.iconScale or 1
        if self.iconPerspective ~= false and Projection and Projection.available(self.ui) then
            local ws = Scale and Scale.current(self.ui)
            if ws then
                local r = {
                    item = { kind = "icon", symbolId = self.iconSymbolId or "Apple",
                        style = { scale = scaleVal, matchPerspective = true, anchorX = .5, anchorY = .5 } },
                    ink = { r = tint.r or .95, g = tint.g or .62, b = tint.b or .18, a = math.min(tint.a or 1, .72) },
                    ratio = ws,
                }
                local ok = pcall(Projection.prepare, self.ui, r, self.cursor.x, self.cursor.y, ws)
                if ok and r.projection and not r.failure then
                    pcall(Projection.draw, self.ui, r.projection, 0, 0, {})
                    drawn = true
                end
            end
        end
        if not drawn then
            local v = IconCatalog.get(self.iconSymbolId or "Apple")
            local tex = v and v.texturePath and getTexture and getTexture(v.texturePath)
            if tex and self.ui.drawTextureScaled then
                local size = math.max(20, math.min(96, (v.width or 32) * 0.75 * scaleVal))
                self.ui:drawTextureScaled(tex, self.cursor.x - size * .5, self.cursor.y - size * .5, size, size,
                    .72, tint.r or .95, tint.g or .62, tint.b or .18)
            elseif self.ui.drawRectBorder then
                local size = 14 * scaleVal
                self.ui:drawRectBorder(self.cursor.x - size, self.cursor.y - size, size * 2, size * 2, .7,
                    tint.r or .95, tint.g or .62, tint.b or .18)
            end
        end
    end
    local e = self.selected
    if not e or not e.snap then return end
    local sx, sy = self:screenOf(e.snap)
    if not sx or not sy then return end
    local r, g, b = 0.22, 0.75, 1.0
    if e.deleted then r, g, b = 0.94, 0.32, 0.32 end
    if type(self.ui.drawRect) == "function" then
        self.ui:drawRect(sx - 16, sy - 16, 32, 32, 0.14, r, g, b)
    end
    if type(self.ui.drawRectBorder) == "function" then
        self.ui:drawRectBorder(sx - 16, sy - 16, 32, 32, 0.95, r, g, b)
    end
end

function State:close()
    self.drag = nil
    if self.editor and type(self.editor.setCanvasManaged) == "function" then
        self.editor.setCanvasManaged(self.api, false)
    end
    Props.closePack(self.ui)
    Toolbar.closePack(self.ui)
    if self.ui then self.ui._cmlPackCanvas = nil end
end

function PackCanvas.open(ui, editor)
    if not ui or not editor then return nil end
    local old = ui._cmlPackCanvas
    if old then
        old:refreshOwned()
        return old
    end
    local api = Engine._resolveMapSymbolsAPI(ui)
    if not api then return nil end
    local lock = editor.getActiveLockSummary and editor.getActiveLockSummary() or (editor.getActiveLock and editor.getActiveLock() or nil)
    local recovery = lock ~= nil and isRecoveryLock(lock) or false
    local s = setmetatable({
        ui = ui, editor = editor, api = api, tool = "select",
        undo = {}, redo = {}, iconSymbolId = "Apple", iconScale = 1, iconPerspective = true, recovery = recovery,
    }, State)
    ui._cmlPackCanvas = s
    if type(editor.setCanvasManaged) == "function" then
        editor.setCanvasManaged(api, true)
    end
    s:refreshOwned()
    Toolbar.openPack(ui, s)
    return s
end

function PackCanvas.close(ui)
    if ui and ui._cmlPackCanvas then ui._cmlPackCanvas:close() end
end

function PackCanvas.isEditing(ui) return ui ~= nil and ui._cmlPackCanvas ~= nil end
function PackCanvas.down(ui, x, y, outside) return ui and ui._cmlPackCanvas and ui._cmlPackCanvas:down(x, y, outside) or false end
function PackCanvas.move(ui, x, y, outside) return ui and ui._cmlPackCanvas and ui._cmlPackCanvas:move(x, y, outside) or false end
function PackCanvas.up(ui, x, y, outside) return ui and ui._cmlPackCanvas and ui._cmlPackCanvas:up(x, y, outside) or false end

function PackCanvas.consumesEscape(ui)
    local s = ui and ui._cmlPackCanvas
    if not s then return false end
    return ui._cmlPackDiffReview ~= nil or ui._cmlPackIconBar ~= nil
        or Props.packIsOpen(ui) or s.drag ~= nil or s.tool ~= "select"
end

function PackCanvas.key(ui, key, release)
    local s = ui and ui._cmlPackCanvas
    if not s then return false end
    local esc = (Keyboard and Keyboard.KEY_ESCAPE) or 1
    if key ~= esc then return false end
    if ui._cmlPackDiffReview then
        if release and ui._cmlEditBanner then
            require("CML_PackDiffReview").close(ui._cmlEditBanner)
        end
        return true
    end
    if ui._cmlPackIconBar then
        if release then Toolbar.closePackIcons(ui) end
        return true
    end
    if Props.packIsOpen(ui) then
        if release then
            local p = ui._cmlPackProps
            if Props.flushPack(ui) or (p and p.entry ~= s.selected) then Props.closePack(ui) end
        end
        return true
    end
    if s.drag then
        if release then s:up() end
        return true
    end
    if s.tool ~= "select" then
        if release then s.tool = "select" end
        return true
    end
    return false
end

function PackCanvas.render(ui)
    if ui and ui._cmlPackCanvas then
        ui._cmlPackCanvas:draw()
        return true
    end
    return false
end

return PackCanvas
