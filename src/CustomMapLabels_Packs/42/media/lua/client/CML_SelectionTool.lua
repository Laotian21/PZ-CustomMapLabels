local uiText=require("CML_GlyphFallback").translate
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Visibility = require("CML_MapVisibility")
-- CustomMapLabels_Packs P3b + P3c -- Interactive Area Selection Overlay, Toolbar & Export Pack Modal
-- Features:
--   * Explicit gesture lifecycle (rect / pen / pan + Space temp-pan + locked Shift/Alt modifiers at MouseDown)
--   * Isometric-safe world-space shape rendering via ISUIElement:drawLine + live symbol:renderOutline
--   * Pure-Lua snapshot cache (NEVER retains Java WorldMapBaseSymbolV2 across frames; verifies fingerprint on render)
--   * Export modal with ISTextEntryBox onOtherKey ESC handling, auto-detected scope/town/mod attribution,
--     pure Clipboard JSON export (independent of local disk), and frozen-snapshot local overwrite confirmation
-- Pure ASCII source code. All user-facing Chinese/English labels come from Translate/{CN,EN}/UI.json via getText().

local Exporter = require("CML_PackExporter")
local ExportSources=require("CML_ExportSources")
local ConflictUI = require("CML_ConflictUI")
local Engine = require("CML_Engine")
local SymbolTracker = require("CML_SymbolTracker")
local UIUtil = require("CML_Packs_UIUtil")
local Pan = require("CML_MapPan")
local Areas = require("CML_CoverageAreas")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local SelectionTool = CML.SelectionTool or {}

SelectionTool.CLOSE_VERTEX_RADIUS_PX = 14
SelectionTool.MIN_DRAG_PX = 4
SelectionTool.SCAN_THROTTLE_MS = 120
SelectionTool.ESC_DEBOUNCE_MS = 120

local function tr(key, ...)
    if type(getText) == "function" then
        local ok, val = pcall((key=="UI_CML_Export_FullMapName" or key=="UI_CML_Export_OtherAreas") and getText or uiText, key, ...)
        if ok and type(val) == "string" then
            return val
        end
    end
    return key
end

local function nowMs()
    if type(getTimestampMs) == "function" then
        local ok, ms = pcall(getTimestampMs)
        if ok and type(ms) == "number" then
            return ms
        end
    end
    return math.floor((os.clock and os.clock() or 0) * 1000)
end

local getFontHeight = UIUtil.getFontHeight
local calcButtonWidth = UIUtil.calcButtonWidth
local truncateText = UIUtil.truncateText
local layoutButtonRows = UIUtil.layoutButtonRows

local function isSpaceHeld()
    if type(isKeyDown) == "function" and Keyboard and Keyboard.KEY_SPACE then
        local ok, down = pcall(isKeyDown, Keyboard.KEY_SPACE)
        if ok and down == true then
            return true
        end
    end
    return false
end

local function readModifierMode()
    local alt = type(isAltKeyDown) == "function" and isAltKeyDown() == true
    if alt then
        return "sub"
    end
    local shift = type(isShiftKeyDown) == "function" and isShiftKeyDown() == true
    if shift then
        return "add"
    end
    return "replace"
end

local function getSession(mapUI)
    return mapUI and mapUI._cmlSelectionSession or nil
end

local function ensureSession(mapUI)
    if not mapUI then
        return nil
    end
    if not mapUI._cmlSelectionSession then
        mapUI._cmlSelectionSession = {
            active = false,
            mode = "rect",        -- "rect" | "pen" | "pan"
            dragOwner = nil,      -- nil | "rect" | "pan"
            dragMod = "replace",  -- "replace" | "add" | "sub"
            dragStartUiX = 0,
            dragStartUiY = 0,
            dragStartWorld = nil,
            dragCurWorld = nil,
            penVertices = {},
            penMod = "replace",
            rightDownConsumed = false,
            ops = {},
            revision = 1,
            cachedScan = nil,
            cachedRev = -1,
            cachedSymCount = -1,
            cachedScanMs = 0,
            statusMsg = "",
            statusIsError = false,
            toolbar = nil,
            exportModal = nil,
            lastEscCloseMs = -10000,
        }
    end
    return mapUI._cmlSelectionSession
end

function SelectionTool.isActive(mapUI)
    local s = getSession(mapUI)
    return s ~= nil and s.active == true
end

function SelectionTool.isEditingAreas(mapUI)
    local s=getSession(mapUI)
    return s~=nil and s.active==true and s.area~=nil
end

function SelectionTool.isExportModalOpen(mapUI)
    local s = getSession(mapUI)
    if not s then return false end
    local modal=s.exportModal
    return s.sharing==true or (modal~=nil and
        (ConflictUI.isOpen(modal) or ConflictUI.isLocating(modal) or modal:isVisible()==true))
end

function SelectionTool.hasReview(mapUI)
    local s=getSession(mapUI)
    local modal=s and s.exportModal
    return modal~=nil and (ConflictUI.isOpen(modal) or ConflictUI.isLocating(modal))
end

local function canvasBusy(ui)
    return CML.isCanvasEditing and CML.isCanvasEditing(ui)
end

-- Rebuild bounds as well as vertices. The live selection, v1 snapshot and
-- canvas dialog must never share mutable geometry.
local function snapshotOps(ops,addOnly)
    if type(ops)~="table" or #ops==0 or #ops>Exporter.MAX_OPS then return nil end
    for k in pairs(ops) do
        if type(k)~="number" or k<1 or k>#ops or k~=math.floor(k) then return nil end
    end
    local copy={}
    for i=1,#ops do
        local op=ops[i]
        if type(op)~="table" or (addOnly and op.mode~="add") then return nil end
        if op.kind=="rect" and type(op.rect)=="table" then
            local r=op.rect
            if r.x1==r.x2 or r.y1==r.y2 then return nil end
            copy[i]=Exporter.makeRectOp(op.mode,r.x1,r.y1,r.x2,r.y2)
        elseif op.kind=="poly" then copy[i]=Exporter.makePolyOp(op.mode,op.points) end
        if not copy[i] then return nil end
    end
    return copy
end

function SelectionTool.hasActivePenDraft(mapUI)
    local s = getSession(mapUI)
    return s ~= nil and s.active == true and s.penVertices ~= nil and #s.penVertices > 0
end

function SelectionTool.shouldBlockMapRightClick(mapUI)
    return (mapUI and (mapUI._cmlStyle~=nil or mapUI._cmlDesk~=nil)) or SelectionTool.isExportModalOpen(mapUI) or SelectionTool.isActive(mapUI)
end

local function setSessionStatus(session, msg, isErr)
    session.statusMsg = msg or ""
    session.statusIsError = isErr == true
end

local function invalidateScanCache(session)
    session.revision = session.revision + 1
    session.cachedRev = -1
end

local function clearDragState(session)
    session.middlePan = nil
    session.dragOwner = nil
    session.dragStartWorld = nil
    session.dragCurWorld = nil
    session.rightDownConsumed = false
end

-- Visibility is independent of ownership. Preserve the area transaction,
-- committed geometry, pen draft and modal. Drop only an in-flight gesture.
local function suspended(mapUI)
    local s=getSession(mapUI)
    if not s or not s.active or not (Visibility.paused(mapUI) or Visibility.hidden(s.toolbar)) then
        return false
    end
    clearDragState(s)
    Pan.reset(s)
    return not SelectionTool.isExportModalOpen(mapUI)
end

local function commitOp(session, modMode, op)
    if not op then
        return false
    end
    if session.area and op.kind=="rect" and (op.rect.x1==op.rect.x2 or op.rect.y1==op.rect.y2) then
        setSessionStatus(session,tr("UI_CML_Area_Empty"),true)
        return false
    end
    if modMode == "replace" then
        session.ops = { op }
    else
        if #session.ops >= Exporter.MAX_OPS then
            setSessionStatus(session, tr("UI_CML_Export_MaxOps", Exporter.MAX_OPS), true)
            return false
        end
        session.ops[#session.ops + 1] = op
    end
    invalidateScanCache(session)
    setSessionStatus(session, "", false)
    return true
end

local function getLiveSymCount(mapUI)
    local symAPI = Engine._resolveMapSymbolsAPI(mapUI)
    if not symAPI then
        return nil, -1
    end
    local ok, cnt = pcall(function() return symAPI:getSymbolCount() end)
    return symAPI, (ok and type(cnt) == "number") and cnt or -1
end

local function refreshScanIfNeeded(mapUI, session, force,freeze)
    if session.area then
        if force then Areas.refresh(session) end
        return nil
    end
    local symAPI, cnt = getLiveSymCount(mapUI)
    if not symAPI then
        return nil
    end
    local t = nowMs()
    local need = force
        or session.cachedScan == nil
        or session.cachedRev ~= session.revision
        or session.cachedSymCount ~= cnt
        or session.cachedApi ~= symAPI
    if freeze then
        return Exporter.scanSymbols(symAPI,session.ops,{includeShared=false,skipFingerprint=true})
    end
    if not need then
        if session.cachedScan.pending then
            Exporter.previewStep(symAPI,session.ops,cnt,session.cachedScan,nowMs)
        end
        return session.cachedScan
    end
    if not force and session.dragOwner == "rect" and (t - (session.cachedScanMs or 0)) < SelectionTool.SCAN_THROTTLE_MS then
        return session.cachedScan
    end
    local scan
    if cnt>48 and #session.ops>0 then
        scan=Exporter.previewStep(symAPI,session.ops,cnt,nil,nowMs)
    else
        scan=Exporter.scanSymbols(symAPI,session.ops,{includeShared=false})
        scan.dense=scan.matchedTotal>Exporter.OUTLINE_LIMIT
    end
    session.cachedScan = scan
    session.cachedRev = session.revision
    session.cachedSymCount = cnt
    session.cachedApi = symAPI
    session.cachedScanMs = t
    return scan
end

local function syncToolbarState(mapUI)
    local s = getSession(mapUI)
    if not s or not s.toolbar then
        return
    end
    local tb = s.toolbar
    if tb.syncButtons then
        tb:syncButtons()
    end
end

local ExportForm = require("CML_ExportForm").bind({
    cml = CML,
    tr = tr,
    nowMs = nowMs,
    getSession = getSession,
    canvasBusy = canvasBusy,
    snapshotOps = snapshotOps,
    clearDragState = clearDragState,
})

-- =========================================================================
-- 2. Floating Top Selection Toolbar (Rect / Pen / Pan / Close / Undo / Clear / Export / Exit)
-- =========================================================================

local SelectionToolbar = nil

local Assets=require("CML_ThemeAssets")
local slots={}
-- Register before starting a session. Commands own their mode and gestures.
-- Each slot is scoped to selection or coverage; unavailable commands take no space.
function SelectionTool.registerToolSlot(id,def)
    if type(id)~="string" or id=="" or type(def)~="table" or type(def.action)~="function"
        or type(def.key)~="string" or def.key=="" or type(def.mode)~="string" or def.mode==""
        or (def.available~=nil and type(def.available)~="function")
        or (def.selected~=nil and type(def.selected)~="function") then return false end
    for _,entry in ipairs(slots) do if entry.id==id then return false end end
    slots[#slots+1]={id=id,def=def}
    return true
end
-- Other owners (e.g. a future drawing board) can query their own tools without
-- opening a selection, touching native symbols or starting a scan.
function SelectionTool.toolSlotsFor(mode,mapUI,session)
    local list={}
    for _,entry in ipairs(slots) do
        local d=entry.def
        if d.mode==mode and (not d.available or d.available(mapUI,session)) then list[#list+1]=entry end
    end
    return list
end
SelectionTool.registerToolSlot("nativeImport",{
    mode="selection",key="UI_CML_Sel_ImportNative",icon="download",
    available=function() return type(CML.openCanvas)=="function" end,
    action=function(ui,s)
        if #s.penVertices>0 or s.dragOwner or s.middlePan or SelectionTool.isExportModalOpen(ui) then return end
        local NativeUI=require("CML_NativeImportUI")
        local predicate=nil
        if type(s.ops)=="table" and #s.ops>0 then
            local Exporter=require("CML_PackExporter")
            predicate=function(sym)
                local ok,x,y=pcall(function() return sym:getWorldX(),sym:getWorldY() end)
                return ok and Exporter.containsPoint(s.ops,x,y)
            end
        end
        local refs,skipped=NativeUI.scan(ui,predicate)
        SelectionTool.stop(ui)
        local ok=CML.openCanvas(ui)
        if ok==false then return end
        local bar=ui._cmlCanvasToolbar
        if bar then NativeUI.open(bar,refs,skipped) end
    end,
})
local function toolbarDefs(mapUI,s)
    local defs={
        {key="UI_CML_Sel_ModeRect",icon="rect",help="UI_CML_Sel_HelpRect",mode="rect"},
        {key="UI_CML_Sel_ModePen",icon="pencil",help="UI_CML_Sel_HelpPen",mode="pen"},
        {key="UI_CML_Sel_ModePan",help="UI_CML_Sel_HelpPan",mode="pan"},
        {key="UI_CML_Sel_ClosePoly",icon="check",help="UI_CML_Sel_HelpClose"},
        {key="UI_CML_Sel_Undo",icon="undo",help="UI_CML_Sel_HelpUndo"},
    }
    if s.area then
        defs[6]={key="UI_CML_Area_Reset",icon="refresh",role="danger"}
        defs[7]={key="UI_CML_Area_Keep",brush="add"}
        defs[8]={key="UI_CML_Area_Hide",brush="sub"}
        defs[9]={key="UI_CML_Coverage_KeepWins",alt="UI_CML_Coverage_LastWins",help="UI_CML_Area_PriorityHelp"}
        defs[10]={key="UI_CML_Area_Apply"}
        defs[11]={key="UI_CML_Area_Save",alt="UI_CML_Area_ConfirmReset",role="primary"}
        defs[12]={key="UI_CML_Area_Cancel",icon="close"}
    else
        defs[6]={key="UI_CML_Sel_Clear",icon="trash",help="UI_CML_Sel_HelpClear",role="danger"}
        defs[7]={key="UI_CML_Sel_Export",help="UI_CML_Sel_HelpExport",role="primary"}
        defs[8]={key="UI_CML_Sel_Exit",icon="close",help="UI_CML_Sel_HelpExit"}
        if CML.openCanvasShare then
            defs[9]={key="UI_CML_Mix_PersonalChip",source="native"}
            defs[10]={key="UI_CML_Mix_CanvasChip",source="canvas"}
            defs[11]={key="UI_CML_Mix_PackChip",source="pack"}
            defs[7].total=true
        end
    end
    local mode=s.area and "coverage" or "selection"
    for _,entry in ipairs(SelectionTool.toolSlotsFor(mode,mapUI,s)) do
        local d=entry.def
        defs[#defs+1]={key=d.key,help=d.help,icon=d.icon,slot=entry}
    end
    return defs
end
-- B42 loads the PNGs asynchronously. Only retry missing slots, and never
-- move the controls under a pointer or while a gesture owns the map.
local function busyToolbar(bar)
    local s=bar.session
    return s.dragOwner or s.middlePan or s.exportModal or (bar.isMouseOver and bar:isMouseOver())
        or (isMouseButtonDown and isMouseButtonDown(0))
end
local function iconsArrived(bar,m)
    if not m.retryAt then return false end
    local now=nowMs()
    if now<m.retryAt then return false end
    if busyToolbar(bar) then
        m.retryAt=now+250
        return false
    end
    m.attempt=m.attempt+1
    m.retryAt=m.attempt<4 and now+250*2^m.attempt or nil
    for i,d in ipairs(m.defs) do
        if d.icon and not m.icons[i] and not d.failed and Assets.iconReady(d.icon,m.size) then return true end
    end
    return false
end
local function hintY(m,height)
    if m.pauseTop and m.statusY<m.pauseBottom and m.statusY+height>m.pauseTop then return m.pauseBottom end
    return m.statusY
end
-- Split a row across the two clear spans when it fits. Do not shrink a
-- translated button just to keep it beside the native pause message.
local function splitPauseRow(positions,first,edge,width,half,pad)
    local left=math.floor(width/2)-half
    local y,cut=positions[first].y,first
    while positions[cut] and positions[cut].y==y and positions[cut].x+positions[cut].w<=left do
        cut=cut+1
    end
    if not positions[cut] or positions[cut].y~=y then return true end
    local dx=width-left-positions[cut].x
    if edge+dx>width-pad then return false end
    while positions[cut] and positions[cut].y==y do
        positions[cut].x=positions[cut].x+dx
        cut=cut+1
    end
    return true
end
local function computeToolbarMetrics(mapUI,defs)
    local mapWidth=mapUI.width or 1280
    local fontH=getFontHeight(UIFont.Small)
    local btnH=math.max(32,fontH+12,Theme.density().controlHeight)
    local pad,gap=8,4
    local maxW=math.max(40,mapWidth-24)
    local inner=math.max(1,maxW-2*pad)
    local specs,icons,pending={},{},false
    local size=fontH>=26 and 32 or 24
    for i,d in ipairs(defs) do
        icons[i]=not d.failed and Assets.iconReady(d.icon,size)
        if d.icon and not d.failed and not icons[i] then pending=true end
        local prefix=(d.mode or d.brush or (d.slot and d.slot.def.selected) or (Theme.isClassic() and d.source)) and "* " or ""
        local suffix=(d.source or d.total) and " 88888" or ""
        local w=icons[i] and btnH or calcButtonWidth(prefix..tr(d.key)..suffix,btnH,18)
        if d.alt then w=math.max(w,calcButtonWidth(tr(d.alt),btnH,18)) end
        specs[i]={w=math.min(w,inner)}
    end
    local positions,height=layoutButtonRows(specs,pad,pad,inner,btnH,gap,gap)
    -- Keep sources together when they need a second row. A long outline
    -- command should travel with them, never sit alone on a new row.
    if defs[9] and defs[9].source and positions[#defs].y~=positions[1].y then
        local tail,total={},-gap
        for i=9,#defs do
            tail[#tail+1]=specs[i]
            total=total+specs[i].w+gap
        end
        if total<=inner then
            local y=positions[8].y+btnH+gap
            local last=layoutButtonRows(tail,pad,y,inner,btnH,gap,gap)
            for i,pos in ipairs(last) do positions[i+8]=pos end
            height=y+btnH-pad
        elseif #defs>=12 and positions[12].y>positions[11].y
            and specs[11].w+gap+specs[12].w<=inner and #defs==12 then
            local y=positions[12].y
            positions[11].x,positions[11].y=pad,y
            positions[12].x=pad+specs[11].w+gap
        end
    end
    local edges,w={},math.min(420,maxW)
    for _,pos in ipairs(positions) do
        edges[pos.y]=pos.x+pos.w
        w=math.max(w,edges[pos.y]+pad)
    end
    local top,bottom,half=UIUtil.pauseBand(mapUI,fontH)
    if top then top,bottom=top-12,bottom-12 end
    local shift,last=0,nil
    for i,pos in ipairs(positions) do
        if top and last~=pos.y and pos.y+shift<bottom and pos.y+shift+btnH>top then
            if splitPauseRow(positions,i,edges[pos.y],maxW,half+pad,pad) then
                w,edges[pos.y]=maxW,maxW-pad
            else
                shift=bottom-pos.y
            end
        end
        last=pos.y
        pos.offset=edges[pos.y]
        pos.y=pos.y+shift
    end
    for _,pos in ipairs(positions) do pos.x=pos.x+math.floor((w-pad-pos.offset)/2) end
    local m={mapWidth=mapWidth,mapHeight=mapUI.height,revision=Theme.revision(),fontH=fontH,w=w,
        padX=pad,statusY=pad+height+shift+6,placements=positions,icons=icons,size=size,defs=defs,
        pauseTop=top,pauseBottom=bottom}
    m.h=hintY(m,fontH+3)+fontH+3+pad
    if pending and not Theme.isClassic() and getTexture then m.retryAt,m.attempt=nowMs()+250,0 end
    return m
end
local function setBounds(widget,x,y,w,h)
    widget:setX(x)
    widget:setY(y)
    if widget.setWidth then widget:setWidth(w) else widget.width=w end
    if widget.setHeight then widget:setHeight(h) else widget.height=h end
end
local function drawToolButton(b)
    local bar=b.target
    local m=bar.metrics
    if m.icons[b.slotIndex] then
        local size=m.size
        local c=b.textColor
        if b.enable==false or b.enabled==false then c={r=c.r,g=c.g,b=c.b,a=.4} end
        if not Assets.drawIcon(b,b.toolDef.icon,math.floor((b.width-size)/2),math.floor((b.height-size)/2),size,c) then
            b.toolDef.failed=true
            m.icons[b.slotIndex]=false
            bar.needsLayout=true
            -- Keep the old hit box until idle, even if an ellipsis cannot fit.
            local title=tr(b.toolDef.key)
            local short=truncateText(UIFont.Small,title,b.width-10)
            if short=="" or short=="..." then
                local first=UIUtil.splitChars(title)[1]
                if first and UIUtil.measureTextWidth(UIFont.Small,first)<=b.width-10 then short=first
                elseif UIUtil.measureTextWidth(UIFont.Small,"?")<=b.width-10 then short="?" end
            end
            b.lossTitle=short
            b:setTitle(short)
        end
    end
    b.nativeRender(b)
    if b.activeTool and not Theme.isClassic() then
        local accent=Theme.current().colors.accent
        b:drawRect(6,b.height-4,b.width-12,2,1,accent.r,accent.g,accent.b)
    end
end

local function buildToolbarClass()
    if SelectionToolbar then
        return SelectionToolbar
    end
    if not ISPanel or not ISButton then
        return nil
    end

    SelectionToolbar = ISPanel:derive("CML_SelectionToolbar")

    function SelectionToolbar:new(x, y, width, height, mapUI, session, metrics)
        local o = ISPanel:new(x, y, width, height)
        setmetatable(o, self)
        self.__index = self
        o.mapUI = mapUI
        o.session = session
        o.metrics = metrics
        o.buttons={}
        o.toolSlots={}
        Controls.window(o)
        o.backgroundColor=Theme.copy(Theme.data.presets.classic_vanilla.colors.content2)
        o.borderColor=Theme.copy(Theme.data.presets.classic_vanilla.colors.borderStrong)
        return o
    end

    function SelectionToolbar:createChildren()
        ISPanel.createChildren(self)
        local m = self.metrics
        local function addBtn(idx,fn)
            local p,d=m.placements[idx],m.defs[idx]
            local title=tr(d.key)
            local function run(t)
                if not t.session.active or t.session.toolbar~=t or suspended(t.mapUI)
                    or SelectionTool.isExportModalOpen(t.mapUI) then return end
                fn(t)
            end
            local b = ISButton:new(p.x, p.y, p.w, p.h, "", self, run)
            b.slotIndex,b.toolDef=idx,d
            self.buttons[idx]=b
            b.nativeRender,b.render=b.render,drawToolButton
            if b.setTooltip then b:setTooltip(d.help and (title.." - "..tr(d.help)) or title) end
            b:initialise()
            self:addChild(b)
            return b
        end

        self.rectBtn = addBtn(1,function(t) SelectionTool.setMode(t.mapUI, "rect") end)
        self.penBtn = addBtn(2,function(t) SelectionTool.setMode(t.mapUI, "pen") end)
        self.panBtn = addBtn(3,function(t) SelectionTool.setMode(t.mapUI, "pan") end)
        self.closePolyBtn = addBtn(4,function(t) SelectionTool.finalizePenPolygon(t.mapUI) end)
        self.undoBtn = addBtn(5,function(t) SelectionTool.undo(t.mapUI) end)
        if self.session.area then
            self.clearBtn = addBtn(6,function(t) SelectionTool.clear(t.mapUI) end)
            self.keepBtn = addBtn(7,function(t) t:setBrush("add") end)
            self.hideBtn = addBtn(8,function(t) t:setBrush("sub") end)
            self.priorityBtn=addBtn(9,function(t)
                if Areas.togglePriority(t.session) then
                    setSessionStatus(t.session,"",false)
                    t:syncButtons()
                end
            end)
            self.applyBtn = addBtn(10,function(t) SelectionTool.applyAreas(t.mapUI) end)
            self.saveBtn = addBtn(11,function(t) SelectionTool.applyAreas(t.mapUI,true) end)
            if not self.session.area.canSave and self.saveBtn.setTooltip then
                self.saveBtn:setTooltip(tr("UI_CML_Coverage_" .. (self.session.area.snapshot.error or "AreaReview")))
            end
            self.exitBtn = addBtn(12,function(t) SelectionTool.stop(t.mapUI) end)
        else
            self.clearBtn = addBtn(6,function(t) SelectionTool.clear(t.mapUI) end)
            self.exportBtn = addBtn(7,function(t) SelectionTool.openExportModal(t.mapUI,true) end)
            self.exitBtn = addBtn(8,function(t) SelectionTool.stop(t.mapUI) end)
            self.sourceButtons={}
            for i,d in ipairs(m.defs) do
                local source=d.source
                if source then
                    self.sourceButtons[source]=addBtn(i,function(t)
                        if t.session.dragOwner or t.session.middlePan then return end
                        local state=ExportSources.update(t.mapUI,t.session,true)
                        state[source]=not state[source]
                        t:syncButtons()
                    end)
                end
            end
        end

        for i,d in ipairs(m.defs) do
            local slot=d.slot
            if slot then
                self.toolSlots[slot.id]=addBtn(i,function(t)
                    if not t.session.dragOwner and not t.session.middlePan then slot.def.action(t.mapUI,t.session) end
                end)
            end
        end
        self:syncButtons()
    end

    function SelectionToolbar:setBrush(mode)
        local s=self.session
        if s.dragOwner or #s.penVertices>0 then return end
        s.area.brush=mode
        setSessionStatus(s,"",false)
        self:syncButtons()
    end

    function SelectionToolbar:syncButtons()
        local s = self.session
        if not s then return end
        local m=self.metrics
        local width=self.mapUI.width or 1280
        if m.mapWidth~=width or m.mapHeight~=self.mapUI.height
            or m.fontH~=getFontHeight(UIFont.Small) or m.revision~=Theme.revision()
            or (m.pauseTop~=nil)~=UIUtil.pauseVisible()
            or (self.needsLayout and not busyToolbar(self)) or iconsArrived(self,m) then
            m=computeToolbarMetrics(self.mapUI,m.defs)
            self.metrics,self.needsLayout=m,nil
            setBounds(self,math.floor((width-m.w)/2),12,m.w,m.h)
            for i,b in ipairs(self.buttons) do
                local pos=m.placements[i]
                setBounds(b,pos.x,pos.y,pos.w,pos.h)
                b.toolKey,b.lossTitle=nil,nil
            end
        end
        local sources=not s.area and CML.openCanvasShare and ExportSources.update(self.mapUI,s)
        for i,b in ipairs(self.buttons) do
            local d=b.toolDef
            local active=(d.mode and s.mode==d.mode) or (d.brush and s.area.brush==d.brush)
                or (d.source and sources and sources[d.source])
                or (d.slot and d.slot.def.selected and d.slot.def.selected(self.mapUI,s)) or false
            local key=d.key
            if b==self.priorityBtn and s.area.priority=="last" then key=d.alt end
            if b==self.saveBtn and s.area.confirmReset then key=d.alt end
            local count=sources and (d.source and sources.counts[d.source] or d.total and ExportSources.total(sources))
            if sources and sources.pending and (d.source=="native" or d.total) then count="..." end
            if b.activeTool~=active or b.toolKey~=key or b.sourceCount~=count or (d.source=="pack" and b.packLabel~=sources.label) then
                b.sourceCount,b.packLabel=count,sources and sources.label
                b.activeTool,b.toolKey=active,key
                UIUtil.paint(b,active and "selected" or d.role or "light")
                local title=(active and Theme.isClassic() and "* " or "")..tr(key)
                if count then
                    title=title.." "..count
                    if b.setTooltip then b:setTooltip(title..(d.source=="pack" and sources.label and " / "..sources.label or "")) end
                end
                b:setTitle(b.lossTitle or (m.icons[i] and "" or truncateText(UIFont.Small,title,b.width-10)))
                if b==self.saveBtn and s.area.canSave and b.setTooltip then b:setTooltip(tr(key)) end
                if b==self.priorityBtn and b.setTooltip then b:setTooltip(tr(key).." - "..tr(d.help)) end
            end
        end
        if self.closePolyBtn then self.closePolyBtn:setEnable(#(s.penVertices or {}) >= 3) end
        if s.area then
            local free=#s.penVertices==0 and not s.dragOwner
            self.keepBtn:setEnable(free)
            self.hideBtn:setEnable(free)
            self.priorityBtn:setEnable(free)
            local ready=free and s.area.preview~=nil and (#s.ops>0 or s.area.initialCount>0 or s.area.target.saved)
            self.applyBtn:setEnable(ready)
            self.saveBtn:setEnable(ready and s.area.canSave)
        end
        if self.undoBtn then self.undoBtn:setEnable(#s.penVertices>0 or #s.ops>0 or (s.area~=nil and #s.area.history>0)) end
        if self.clearBtn then self.clearBtn:setEnable(#(s.penVertices or {})>0 or #(s.ops or {})>0
            or (s.area~=nil and s.area.priority=="last")) end
        -- I2: Allow opening Export Modal whenever a valid selection area exists (#ops > 0),
        -- even if default non-shared scan matched 0 symbols (e.g. player only drew shared notes!).
        if self.exportBtn then self.exportBtn:setEnable(#(s.ops or {}) > 0) end
        if self.toolSlots.canvasOutline then
            self.toolSlots.canvasOutline:setEnable(#s.ops>0 and #s.penVertices==0 and not s.dragOwner and not s.middlePan)
        end
    end

    function SelectionToolbar:render()
        ISPanel.render(self)
        local s = self.session
        if not s then return end
        local scan = s.cachedScan
        local tCnt = scan and scan.textCount or 0
        local iCnt = scan and scan.textureCount or 0
        local cCnt = scan and #(scan.customIcons or {}) or 0
        local hint
        if s.area and s.area.error then
            hint = tr(s.area.error)
        elseif s.area and s.area.confirmReset then
            hint = tr("UI_CML_Area_ResetWarning") .. "  /  " .. (s.area.name or s.area.target.dir)
        elseif s.statusMsg and s.statusMsg ~= "" then
            hint = s.statusMsg
        elseif s.area then
            local p=s.area.preview
            hint=tr("UI_CML_Area_Preview",p and p.show or 0,p and p.hide or 0,#s.ops) .. "  /  " .. (s.area.name or s.area.target.dir)
            if p and p.cursor then hint=hint.."  /  "..tr("UI_CML_Area_Cursor_"..p.cursor) end
        else
            hint = tr(s.exportSources and "UI_CML_Mix_Status" or "UI_CML_Sel_StatusBar", tCnt, iCnt, cCnt)
            if scan and scan.pending then
                hint=tr("UI_CML_Sel_Scanning",scan.cursor,scan.total,scan.matchedTotal)
            elseif scan and scan.readErrorCount>0 then
                hint=tr("UI_CML_Sel_Unreadable",scan.readErrorCount)
            elseif scan and scan.dense then
                hint=tr("UI_CML_Sel_Dense",tCnt,iCnt,cCnt)
            end
        end
        local colors=Theme.current().colors
        local c=(s.statusIsError or (s.area and s.area.error)) and colors.danger or colors.fgPrimary
        local r,g,b=c.r,c.g,c.b
        local padX = (self.metrics and self.metrics.padX) or 10
        local lines = UIUtil.hudLines(self,"hintLayout",hint,self.width-padX*2)
        local statusY = hintY(self.metrics,lines.height)
        UIUtil.fitHud(self,statusY+lines.height+padX)
        UIUtil.drawLines(self,lines,padX,statusY,r,g,b)
    end

    return SelectionToolbar
end

-- =========================================================================
-- 3. Public Selection Mode Controls
-- =========================================================================

function SelectionTool.setMode(mapUI, mode)
    local s = getSession(mapUI)
    if not s or not s.active or SelectionTool.isExportModalOpen(mapUI) then
        return false
    end
    if mode ~= "rect" and mode ~= "pen" and mode ~= "pan" then
        return false
    end
    clearDragState(s)
    if mode ~= "pen" then
        s.penVertices = {}
    end
    s.mode = mode
    setSessionStatus(s, "", false)
    syncToolbarState(mapUI)
    return true
end

function SelectionTool.startAreas(mapUI,x,y)
    if not mapUI or canvasBusy(mapUI) or SelectionTool.isActive(mapUI) or SelectionTool.isExportModalOpen(mapUI)
        or not buildToolbarClass() then return false end
    local area=Areas.begin(x,y)
    if not area then return false end
    return SelectionTool.start(mapUI,area)
end

function SelectionTool.applyAreas(mapUI,persist)
    local s=getSession(mapUI)
    if not s or not s.active or not s.area or not s.area.preview or #s.penVertices>0 or s.dragOwner
        or (#s.ops==0 and s.area.initialCount==0 and not s.area.target.saved) then
        return false
    end
    if persist and s.area.target.saved and #s.ops==0 and s.area.confirmReset~=s.area.preview then
        s.area.confirmReset=s.area.preview
        s.area.error=nil
        syncToolbarState(mapUI)
        return false
    end
    s.area.confirmReset=nil
    local ok,err
    if not (CML.PackEditor and CML.PackEditor.isEditing()) then ok,err=Areas.apply(s,persist) end
    if not ok then
        s.area.error="UI_CML_Area_" .. (err or "Stale")
        if not err or err=="Stale" then s.area.preview=nil end
        syncToolbarState(mapUI)
        return false
    end
    SelectionTool.stop(mapUI)
    return true
end

function SelectionTool.start(mapUI,area,initialOps)
    mapUI = mapUI or ISWorldMap_instance
    if not mapUI or canvasBusy(mapUI) or mapUI._cmlAuthorStyle or mapUI._cmlDesk or mapUI._cmlStyle then
        return false
    end
    if CML.PackEditor and CML.PackEditor.isEditing() then
        return false
    end
    if SelectionTool.isActive(mapUI) or SelectionTool.isExportModalOpen(mapUI) then return false end
    if mapUI._cmlTextDiagnostics then mapUI._cmlTextDiagnostics:close() end
    if mapUI._cmlCoverage then mapUI._cmlCoverage:close() end
    -- Cleanly deactivate any active vanilla symbol drawing tool so tools never fight (I2)
    if mapUI.symbolsUI and mapUI.symbolsUI.currentTool then
        if type(mapUI.symbolsUI.setCurrentTool) == "function" then
            pcall(function() mapUI.symbolsUI:setCurrentTool(nil) end)
        else
            mapUI.symbolsUI.currentTool = nil
        end
    end
    -- Hide PackManagerWindow so map canvas is unobstructed
    if mapUI._cmlPackManagerWin and mapUI._cmlPackManagerWin:isVisible() then
        mapUI._cmlPackManagerWin:close()
    end
    -- Clear any stale quick-pin click rects & hover state immediately (I2, I3)
    mapUI._cmlQuickPinRects = {}
    mapUI._cmlMouseOverPin = nil
    mapUI._cmlExpandedPinKey = nil
    mapUI._cmlExpandedPinRect = nil
    mapUI._cmlExpandedPinAnchor = nil

    -- Area rules never reuse the export selection or its cached player scan.
    local previous=getSession(mapUI)
    if area then mapUI._cmlSelectionSession=nil end
    local s = ensureSession(mapUI)
    if area then
        s.area=area
        area.previous=previous
        area.initialCount=#area.initial
        s.ops=area.initial
        area.initial=nil
    elseif initialOps then
        s.ops=initialOps
        invalidateScanCache(s)
    end
    s.active = true
    s.mode = "rect"
    clearDragState(s)
    Pan.reset(s)
    s.penVertices = {}
    setSessionStatus(s, "", false)

    local TbCls = buildToolbarClass()
    if TbCls and not s.toolbar then
        local metrics = computeToolbarMetrics(mapUI,toolbarDefs(mapUI,s))
        local x = math.max(12, math.floor(((mapUI.width or 1280) - metrics.w) / 2))
        local y = 12
        local tb = TbCls:new(x, y, metrics.w, metrics.h, mapUI, s, metrics)
        tb:initialise()
        mapUI:addChild(tb)
        s.toolbar = tb
    elseif s.toolbar and s.toolbar.setVisible then
        s.toolbar:setVisible(true)
    end

    refreshScanIfNeeded(mapUI, s, true)
    syncToolbarState(mapUI)
    return true
end

function SelectionTool.startWithRegion(mapUI,region)
    local ops=snapshotOps(type(region)=="table" and region.ops,true)
    if not ops then return false,"UI_CML_CanvasShareUI_InvalidRegion" end
    if not SelectionTool.start(mapUI,nil,ops) then return false,"UI_CML_CanvasShareUI_Unavailable" end
    return true
end

function SelectionTool.stop(mapUI)
    local s = getSession(mapUI)
    if not s then
        return false
    end
    s.escapeTarget = nil
    if s.exportModal then
        s.exportModal:close()
    end
    clearDragState(s)
    s.penVertices = {}
    s.active = false
    s.cachedScan,s.cachedApi=nil,nil
    s.exportSources=nil
    if s.toolbar then
        s.toolbar:setVisible(false)
        if mapUI and mapUI.removeChild then
            pcall(function() mapUI:removeChild(s.toolbar) end)
        end
        s.toolbar = nil
    end
    if s.area then mapUI._cmlSelectionSession=s.area.previous end
    return true
end

function SelectionTool.undo(mapUI)
    local s = getSession(mapUI)
    if not s or not s.active or SelectionTool.isExportModalOpen(mapUI) then
        return false
    end
    if #s.penVertices > 0 then
        s.penVertices[#s.penVertices] = nil
        syncToolbarState(mapUI)
        return true
    end
    if s.area or #s.ops > 0 then
        if s.area then
            if not Areas.undo(s) then return false end
            setSessionStatus(s,"",false)
        else
            s.ops[#s.ops] = nil
        end
        invalidateScanCache(s)
        refreshScanIfNeeded(mapUI, s, true)
        syncToolbarState(mapUI)
        return true
    end
    return false
end

function SelectionTool.clear(mapUI)
    local s = getSession(mapUI)
    if not s or not s.active or SelectionTool.isExportModalOpen(mapUI) then
        return false
    end
    clearDragState(s)
    s.penVertices = {}
    if s.area then Areas.reset(s) else s.ops = {} end
    invalidateScanCache(s)
    refreshScanIfNeeded(mapUI, s, true)
    setSessionStatus(s, "", false)
    syncToolbarState(mapUI)
    return true
end

function SelectionTool.finalizePenPolygon(mapUI, overrideMod)
    local s = getSession(mapUI)
    if not s or not s.active or SelectionTool.isExportModalOpen(mapUI) then
        return false, "selection mode not active"
    end
    if #s.penVertices < 3 then
        setSessionStatus(s, tr("UI_CML_Sel_ErrPolyMin"), true)
        return false, "need at least 3 vertices"
    end
    local modMode = overrideMod or s.penMod or "replace"
    local opMode = (modMode == "sub") and "sub" or "add"
    local op, err = Exporter.makePolyOp(opMode, s.penVertices)
    if not op then
        setSessionStatus(s, tr("UI_CML_Sel_ErrPolyInvalid", tostring(err)), true)
        return false, err
    end
    s.penVertices = {}
    local ok = commitOp(s, modMode, op)
    refreshScanIfNeeded(mapUI, s, true)
    syncToolbarState(mapUI)
    return ok, nil
end

function SelectionTool.openExportModal(mapUI,automatic)
    local s = getSession(mapUI)
    if not s or not s.active or s.area or SelectionTool.isExportModalOpen(mapUI) or canvasBusy(mapUI) then
        return nil
    end
    if #(s.ops or {}) == 0 then
        setSessionStatus(s, tr("UI_CML_Export_ErrEmpty"), true)
        return nil
    end
    -- B4 & I2: Always re-scan fresh right before opening Export Modal (allow opening even with 0 non-shared matches
    -- so users who only drew shared notes can toggle "Include My Shared Notes" inside the modal!).
    local freshScan = refreshScanIfNeeded(mapUI, s, true,true)
    if not freshScan then
        if CML.openCanvasShare and not s.exportModal then
            local ok,err=ExportForm.shareCanvas(mapUI,s,nil,s.ops)
            if ok then return true end
            setSessionStatus(s,tr(err or "UI_CML_CanvasShareUI_Unavailable"),true)
            return nil
        end
        setSessionStatus(s, tr("UI_CML_Export_ErrScanFailed", "symbols API unavailable"), true)
        return nil
    end
    local ModalCls = ExportForm.buildClass()
    if not ModalCls then
        return nil
    end
    if s.exportModal then
        s.exportModal:close()
    end
    local sw = (getCore and getCore():getScreenWidth()) or (mapUI.width or 1280)
    local sh = (getCore and getCore():getScreenHeight()) or (mapUI.height or 720)
    local metrics = ExportForm.metrics(sw, sh, false)
    local mw = metrics.mw
    local mh = metrics.mh
    local mx = math.max(12, math.floor((sw - mw) / 2))
    local my = math.max(12, math.floor((sh - mh) / 2))
    local modal = ModalCls:new(mx, my, mw, mh, mapUI, s, freshScan, metrics, { fullMap = false })
    modal:initialise()
    modal:addToUIManager()
    if modal.bringToTop then
        modal:bringToTop()
    end
    s.exportModal = modal
    if automatic and CML.openCanvasShare then modal:openSelectionReview() end
    return modal
end

-- P3.5a: Opens Export Pack Modal directly for ALL player-drawn symbols on the whole map (no area selection needed!)
function SelectionTool.openFullMapExportModal(mapUI)
    mapUI = mapUI or ISWorldMap_instance
    if not mapUI or canvasBusy(mapUI) or mapUI._cmlAuthorStyle or mapUI._cmlDesk or mapUI._cmlStyle
        or SelectionTool.isActive(mapUI) or SelectionTool.isExportModalOpen(mapUI) then
        return nil
    end
    if CML.PackEditor and CML.PackEditor.isEditing() then
        return nil
    end
    if mapUI._cmlTextDiagnostics then mapUI._cmlTextDiagnostics:close() end
    if mapUI._cmlCoverage then mapUI._cmlCoverage:close() end
    -- Deactivate vanilla drawing tool & close PackManagerWindow cleanly
    if mapUI.symbolsUI and mapUI.symbolsUI.currentTool then
        if type(mapUI.symbolsUI.setCurrentTool) == "function" then
            pcall(function() mapUI.symbolsUI:setCurrentTool(nil) end)
        else
            mapUI.symbolsUI.currentTool = nil
        end
    end
    if mapUI._cmlPackManagerWin and mapUI._cmlPackManagerWin:isVisible() then
        mapUI._cmlPackManagerWin:close()
    end
    mapUI._cmlQuickPinRects = {}
    mapUI._cmlMouseOverPin = nil
    mapUI._cmlExpandedPinKey = nil
    mapUI._cmlExpandedPinRect = nil
    mapUI._cmlExpandedPinAnchor = nil

    local symAPI = Engine._resolveMapSymbolsAPI(mapUI)
    if not symAPI then
        if CML.openCanvasShare and ExportForm.shareCanvas(mapUI,ensureSession(mapUI),nil,nil) then return true end
        return nil
    end
    local freshScan = Exporter.scanSymbols(symAPI, nil, { fullMap = true, includeShared = false, skipFingerprint = true })
    if not freshScan then
        return nil
    end
    local ModalCls = ExportForm.buildClass()
    if not ModalCls then
        return nil
    end

    local s = ensureSession(mapUI)
    if s.exportModal then
        s.exportModal:close()
    end

    local sw = (getCore and getCore():getScreenWidth()) or (mapUI.width or 1280)
    local sh = (getCore and getCore():getScreenHeight()) or (mapUI.height or 720)
    local metrics = ExportForm.metrics(sw, sh, true)
    local mw = metrics.mw
    local mh = metrics.mh
    local mx = math.max(12, math.floor((sw - mw) / 2))
    local my = math.max(12, math.floor((sh - mh) / 2))
    local modal = ModalCls:new(mx, my, mw, mh, mapUI, s, freshScan, metrics, { fullMap = true })
    modal:initialise()
    modal:addToUIManager()
    if modal.bringToTop then
        modal:bringToTop()
    end
    s.exportModal = modal
    return modal
end

-- =========================================================================
-- 4. Overlay Drawing & Live Symbol Outline Rendering (Isometric-Safe)
-- =========================================================================

local function drawWorldLine(mapUI, mapAPI, wx1, wy1, wx2, wy2, a, r, g, b)
    local sx1 = mapAPI:worldToUIX(wx1, wy1)
    local sy1 = mapAPI:worldToUIY(wx1, wy1)
    local sx2 = mapAPI:worldToUIX(wx2, wy2)
    local sy2 = mapAPI:worldToUIY(wx2, wy2)
    if type(sx1) ~= "number" or type(sy1) ~= "number" or type(sx2) ~= "number" or type(sy2) ~= "number" then
        return
    end
    if type(mapUI.drawLine) == "function" then
        mapUI:drawLine(nil, sx1, sy1, sx2, sy2, 2.0, a, r, g, b)
    elseif type(mapUI.drawLine2) == "function" then
        mapUI:drawLine2(sx1, sy1, sx2, sy2, a, r, g, b)
    end
end

local function drawWorldRect(mapUI, mapAPI, x1, y1, x2, y2, a, r, g, b)
    drawWorldLine(mapUI, mapAPI, x1, y1, x2, y1, a, r, g, b)
    drawWorldLine(mapUI, mapAPI, x2, y1, x2, y2, a, r, g, b)
    drawWorldLine(mapUI, mapAPI, x2, y2, x1, y2, a, r, g, b)
    drawWorldLine(mapUI, mapAPI, x1, y2, x1, y1, a, r, g, b)
end

local function drawWorldPoly(mapUI, mapAPI, pts, a, r, g, b)
    local n = #pts
    if n < 2 then return end
    for i = 1, n do
        local p1 = pts[i]
        local p2 = pts[(i % n) + 1]
        drawWorldLine(mapUI, mapAPI, p1.x, p1.y, p2.x, p2.y, a, r, g, b)
    end
end

local function isPointOverToolbar(session, x, y)
    local tb = session and session.toolbar
    if not tb or not tb:isVisible() then
        return false
    end
    return x >= tb.x and y >= tb.y and x < (tb.x + tb.width) and y < (tb.y + tb.height)
end

function SelectionTool.render(mapUI)
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    if not s or not s.active then
        return
    end
    local mapAPI = mapUI.mapAPI
    if not mapAPI or type(mapAPI.worldToUIX) ~= "function" or type(mapAPI.worldToUIY) ~= "function" then
        return
    end

    Pan.update(mapUI,s,s.dragOwner or SelectionTool.isExportModalOpen(mapUI),isPointOverToolbar)
    -- Java map lines overlay child panels. Keep the selection intact but
    -- suppress its contour while the source/downgrade review owns the map.
    if s.sharing then return end
    -- 1. Render committed selection shapes
    for i = 1, #s.ops do
        local op = s.ops[i]
        local r, g, b = 0.25, 0.92, 0.72
        if op.mode == "sub" then
            r, g, b = 1.0, 0.35, 0.35
        end
        if op.kind == "rect" then
            drawWorldRect(mapUI, mapAPI, op.rect.x1, op.rect.y1, op.rect.x2, op.rect.y2, 0.95, r, g, b)
        elseif op.kind == "poly" then
            drawWorldPoly(mapUI, mapAPI, op.points, 0.95, r, g, b)
        end
    end

    -- 2. Render live rubber-band rectangle drag
    if s.dragOwner == "rect" and s.dragStartWorld and s.dragCurWorld then
        local r, g, b = 0.35, 0.85, 1.0
        if s.dragMod == "sub" then
            r, g, b = 1.0, 0.45, 0.35
        end
        drawWorldRect(
            mapUI, mapAPI,
            s.dragStartWorld.x, s.dragStartWorld.y,
            s.dragCurWorld.x, s.dragCurWorld.y,
            0.95, r, g, b
        )
    end

    -- 3. Render in-progress Pen polygon draft + start-vertex snap marker
    if #s.penVertices > 0 then
        local r, g, b = 0.95, 0.85, 0.25
        if s.penMod == "sub" then
            r, g, b = 1.0, 0.4, 0.35
        end
        for i = 1, #s.penVertices - 1 do
            local p1 = s.penVertices[i]
            local p2 = s.penVertices[i + 1]
            drawWorldLine(mapUI, mapAPI, p1.x, p1.y, p2.x, p2.y, 0.95, r, g, b)
        end
        if not SelectionTool.isExportModalOpen(mapUI) and type(mapAPI.uiToWorldX) == "function" then
            local mx = mapUI.getMouseX and mapUI:getMouseX() or -9999
            local my = mapUI.getMouseY and mapUI:getMouseY() or -9999
            local curWx = mapAPI:uiToWorldX(mx, my)
            local curWy = mapAPI:uiToWorldY(mx, my)
            local lastP = s.penVertices[#s.penVertices]
            if curWx and curWy and lastP then
                drawWorldLine(mapUI, mapAPI, lastP.x, lastP.y, curWx, curWy, 0.75, r, g, b)
            end
        end
        -- Draw vertex markers (highlight start vertex larger when >= 3 vertices to hint click-to-close)
        for i = 1, #s.penVertices do
            local p = s.penVertices[i]
            local sx = mapAPI:worldToUIX(p.x, p.y)
            local sy = mapAPI:worldToUIY(p.x, p.y)
            if type(sx) == "number" and type(sy) == "number" and mapUI.drawRect then
                local sz = (i == 1 and #s.penVertices >= 3) and 8 or 5
                local half = math.floor(sz / 2)
                mapUI:drawRect(sx - half, sy - half, sz, sz, 0.95, r, g, b)
            end
        end
    end

    if s.area then
        Areas.render(mapUI,mapAPI,s)
        return
    end

    -- 4. Highlight matched symbols via viewport culling + live index & fingerprint verification (B4, Nit 2)
    local scan = refreshScanIfNeeded(mapUI, s, false)
    if scan and #scan.items > 0 and not SelectionTool.isExportModalOpen(mapUI) then
        local symAPI, symCount = getLiveSymCount(mapUI)
        if symAPI then
            local viewW = mapUI.width or 1920
            local viewH = mapUI.height or 1080
            local margin = 120
            local stale = false
            for i = 1, #scan.items do
                local item = scan.items[i]
                local sx = mapAPI:worldToUIX(item.x, item.y)
                local sy = mapAPI:worldToUIY(item.x, item.y)
                local onScreen = type(sx) == "number" and type(sy) == "number"
                    and sx >= -margin and sx <= (viewW + margin)
                    and sy >= -margin and sy <= (viewH + margin)
                if onScreen and scan.dense then
                    if mapUI.drawRect then mapUI:drawRect(sx-2,sy-2,4,4,0.88,0.2,0.95,0.55) end
                elseif onScreen then
                    if item.index >= 0 and item.index < symCount then
                        local okS, sym = pcall(function() return symAPI:getSymbolByIndex(item.index) end)
                        if okS and sym then
                            local fp, okFp = SymbolTracker.buildFingerprint(sym)
                            if okFp and item.fp and fp == item.fp then
                                if type(sym.renderOutline) == "function" then
                                    pcall(function() sym:renderOutline(0.2, 0.95, 0.55, 1.0, 2.0) end)
                                end
                            else
                                stale = true
                            end
                        else
                            stale = true
                        end
                    else
                        stale = true
                    end
                end
            end
            if stale then
                invalidateScanCache(s)
            end
        end
    end
    -- 5. Highlight matched canvas objects when the Canvas export source is active.
    if not SelectionTool.isExportModalOpen(mapUI) and s.exportSources and s.exportSources.canvas
        and type(s.exportSources.canvasSelected)=="table" and #s.exportSources.canvasSelected>0 then
        local CanvasRenderer=require("CML_CanvasRenderer")
        local cache=mapUI._cmlCanvasCache
        local doc=s.exportSources.doc
        local dx=(cache and cache.shiftX) or 0
        local dy=(cache and cache.shiftY) or 0
        local viewW=mapUI.width or 1920
        local viewH=mapUI.height or 1080
        for _,item in ipairs(s.exportSources.canvasSelected) do
            local x1,y1,x2,y2
            local r=cache and cache.doc==doc and cache.objects and cache.objects[item]
            if r and r.projected and r.x1 and r.y1 and r.x2 and r.y2 then
                x1,y1,x2,y2=r.x1+dx,r.y1+dy,r.x2+dx,r.y2+dy
            elseif doc then
                x1,y1,x2,y2=CanvasRenderer.itemBounds(mapUI,item,doc)
            end
            if x1 and y1 and x2 and y2 and x2>=-40 and y2>=-40 and x1<=viewW+40 and y1<=viewH+40 then
                local bx,by=math.floor(x1-3),math.floor(y1-3)
                local bw,bh=math.max(8,math.ceil(x2-x1+6)),math.max(8,math.ceil(y2-y1+6))
                if mapUI.drawRect then mapUI:drawRect(bx,by,bw,bh,0.10,0.98,0.72,0.18) end
                if mapUI.drawRectBorder then
                    mapUI:drawRectBorder(bx,by,bw,bh,0.95,0.98,0.72,0.18)
                    mapUI:drawRectBorder(bx-1,by-1,bw+2,bh+2,0.75,0.98,0.72,0.18)
                end
            end
        end
    end
    syncToolbarState(mapUI)
end

-- =========================================================================
-- 5. ISWorldMap Event Handlers (Mouse / Wheel / Keys / Close)
-- =========================================================================

function SelectionTool.onWorldMapMouseDown(mapUI, x, y)
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    -- Modal lock while ExportPackWindow is open (works in BOTH area-selection and standalone full-map export!)
    if SelectionTool.isExportModalOpen(mapUI) then
        local target=not s.sharing and s.exportModal and ConflictUI.frontTarget(s.exportModal)
        if target and target.bringToTop then target:bringToTop() end
        return true
    end
    if not s or not s.active then
        return false
    end
    if s.middlePan then return true end
    if isPointOverToolbar(s, x, y) then
        return false
    end

    -- Pan mode OR Space held -> pass through to ISWorldMap native drag & lock dragOwner="pan"!
    if s.mode == "pan" or isSpaceHeld() then
        s.dragOwner = "pan"
        return false
    end

    local mapAPI = mapUI.mapAPI
    if not mapAPI or type(mapAPI.uiToWorldX) ~= "function" then
        return true
    end
    local wx = mapAPI:uiToWorldX(x, y)
    local wy = mapAPI:uiToWorldY(x, y)
    local modMode = s.area and s.area.brush or readModifierMode()

    if s.mode == "rect" then
        s.dragOwner = "rect"
        s.dragMod = modMode
        s.dragStartUiX = x
        s.dragStartUiY = y
        s.dragStartWorld = { x = wx, y = wy }
        s.dragCurWorld = { x = wx, y = wy }
        return true
    elseif s.mode == "pen" then
        if #s.penVertices == 0 then
            s.penMod = modMode
        elseif #s.penVertices >= 3 and type(mapAPI.worldToUIX) == "function" then
            local fx = mapAPI:worldToUIX(s.penVertices[1].x, s.penVertices[1].y)
            local fy = mapAPI:worldToUIY(s.penVertices[1].x, s.penVertices[1].y)
            if type(fx) == "number" and type(fy) == "number" then
                local dx = x - fx
                local dy = y - fy
                if (dx * dx + dy * dy) <= (SelectionTool.CLOSE_VERTEX_RADIUS_PX * SelectionTool.CLOSE_VERTEX_RADIUS_PX) then
                    SelectionTool.finalizePenPolygon(mapUI)
                    return true
                end
            end
        end
        if #s.penVertices >= Exporter.MAX_POLY_VERTICES then
            setSessionStatus(s, tr("UI_CML_Sel_ErrPolyMax", Exporter.MAX_POLY_VERTICES), true)
            return true
        end
        s.penVertices[#s.penVertices + 1] = { x = wx, y = wy }
        setSessionStatus(s, "", false)
        syncToolbarState(mapUI)
        return true
    end
    return false
end

function SelectionTool.onWorldMapMouseMove(mapUI)
    if suspended(mapUI) then return false end
    if SelectionTool.isExportModalOpen(mapUI) then
        return true
    end
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    if s.dragOwner == "pan" then
        return false -- Let ISWorldMap native drag continue even if Space is released mid-drag!
    end
    if s.dragOwner == "rect" and mapUI.mapAPI and type(mapUI.mapAPI.uiToWorldX) == "function" then
        -- I1: Always use getMouseX()/getMouseY(), NEVER dx/dy!
        local mx = mapUI.getMouseX and mapUI:getMouseX() or 0
        local my = mapUI.getMouseY and mapUI:getMouseY() or 0
        s.dragCurWorld = {
            x = mapUI.mapAPI:uiToWorldX(mx, my),
            y = mapUI.mapAPI:uiToWorldY(mx, my),
        }
        return true
    end
    return false
end

function SelectionTool.onWorldMapMouseUp(mapUI, x, y, isOutside)
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    if SelectionTool.isExportModalOpen(mapUI) then
        if s then clearDragState(s) end
        return true
    end
    if not s or not s.active then
        return false
    end
    if s.dragOwner == "pan" then
        s.dragOwner = nil
        return false
    end
    if s.dragOwner == "rect" then
        local startW = s.dragStartWorld
        local endW = s.dragCurWorld
        local modMode = s.dragMod
        local sx, sy = s.dragStartUiX, s.dragStartUiY
        clearDragState(s)

        if not isOutside and mapUI.mapAPI and type(mapUI.mapAPI.uiToWorldX) == "function" then
            if type(x) == "number" and type(y) == "number" then
                endW = {
                    x = mapUI.mapAPI:uiToWorldX(x, y),
                    y = mapUI.mapAPI:uiToWorldY(x, y),
                }
            end
        end

        local curUiX = (not isOutside and type(x) == "number") and x or (mapUI.getMouseX and mapUI:getMouseX() or sx)
        local curUiY = (not isOutside and type(y) == "number") and y or (mapUI.getMouseY and mapUI:getMouseY() or sy)
        local movedEnough = math.abs(curUiX - sx) >= SelectionTool.MIN_DRAG_PX
            or math.abs(curUiY - sy) >= SelectionTool.MIN_DRAG_PX

        if movedEnough and startW and endW then
            local opMode = (modMode == "sub") and "sub" or "add"
            local op = Exporter.makeRectOp(opMode, startW.x, startW.y, endW.x, endW.y)
            if op then
                commitOp(s, modMode, op)
                refreshScanIfNeeded(mapUI, s, true)
                syncToolbarState(mapUI)
            end
        end
        return true
    end
    return false
end

function SelectionTool.onWorldMapMouseWheel(mapUI)
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    return SelectionTool.isExportModalOpen(mapUI) or (s ~= nil and s.middlePan ~= nil)
end

function SelectionTool.onWorldMapRightMouseDown(mapUI)
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    if SelectionTool.isExportModalOpen(mapUI) then
        if s then s.rightDownConsumed = true end
        return true
    end
    if not s or not s.active then
        return false
    end
    -- B3: Consume RightMouseDown/Up as a matched pair while Selection Mode is active!
    s.rightDownConsumed = true
    return true
end

function SelectionTool.onWorldMapRightMouseUp(mapUI)
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    if SelectionTool.isExportModalOpen(mapUI) then
        if s then s.rightDownConsumed = false end
        return true
    end
    if not s or not s.active then
        return false
    end
    local wasConsumed = s.rightDownConsumed
    s.rightDownConsumed = false
    if s.middlePan then return true end
    if s.mode == "pen" and #s.penVertices > 0 then
        SelectionTool.undo(mapUI)
        return true
    end
    return wasConsumed or true
end

local function isBoundMapToggleKey(key)
    if type(getCore) ~= "function" or not KeybindId then
        return false
    end
    local okCore, core = pcall(getCore)
    if not okCore or not core or type(core.isKey) ~= "function" then
        return false
    end
    if KeybindId.MAP then
        local okM, hitM = pcall(function() return core:isKey(KeybindId.MAP, key) end)
        if okM and hitM == true then
            return true
        end
    end
    if KeybindId.TOGGLE_UI then
        local okU, hitU = pcall(function() return core:isKey(KeybindId.TOGGLE_UI, key) end)
        if okU and hitU == true then
            return true
        end
    end
    return false
end

function SelectionTool.isKeyConsumed(mapUI, key)
    if suspended(mapUI) then return false end
    local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
    local spaceCode = (Keyboard and Keyboard.KEY_SPACE) or 57
    local retCode = (Keyboard and Keyboard.KEY_RETURN) or 28
    local backCode = (Keyboard and Keyboard.KEY_BACK) or 14
    local cCode = (Keyboard and Keyboard.KEY_C) or 46
    local sCode = (Keyboard and Keyboard.KEY_S) or 31

    if SelectionTool.isExportModalOpen(mapUI) then
        if SelectionTool.hasReview(mapUI) then return true end
        -- I4: Also consume actual bound Map / Toggle UI keys (e.g. M) so pressing M never closes map & loses form!
        return key == escCode or key == cCode or key == sCode or key == spaceCode or isBoundMapToggleKey(key)
    end
    local s = getSession(mapUI)
    if not s then
        return false
    end
    -- Consume debounced ESC even for standalone full-map export modal so same-tap ESC never closes ISWorldMap!
    if key == escCode and (nowMs() - (s.lastEscCloseMs or -10000)) <= SelectionTool.ESC_DEBOUNCE_MS then
        return true
    end
    if not s.active then
        return false
    end
    return key == escCode or key == spaceCode or key == retCode or key == backCode
end

-- Returns true if keyPress should be blocked from reaching ISWorldMap (does NOT close on press!)
function SelectionTool.onKeyPress(mapUI, key)
    if suspended(mapUI) then return false end
    if SelectionTool.isExportModalOpen(mapUI) then
        local s=getSession(mapUI)
        if key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) and not s.sharing and not s.escapeTarget then
            s.escapeTarget=ConflictUI.frontTarget(s.exportModal)
        end
        return true
    end
    local s = getSession(mapUI)
    if not s or not s.active then
        return false
    end
    local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
    local retCode = (Keyboard and Keyboard.KEY_RETURN) or 28
    local backCode = (Keyboard and Keyboard.KEY_BACK) or 14
    local spaceCode = (Keyboard and Keyboard.KEY_SPACE) or 57
    if key == escCode or key == retCode or key == backCode or key == spaceCode then
        return true
    end
    return false
end

-- Handles one-layer ESC & Pen shortcuts cleanly on onKeyRelease (B2: debounced against textbox onOtherKey ESC!)
function SelectionTool.onKeyRelease(mapUI, key)
    if suspended(mapUI) then return false end
    local s = getSession(mapUI)
    if not s then
        return false
    end
    local escCode = (Keyboard and Keyboard.KEY_ESCAPE) or 1
    if key==escCode then
        local target=s.escapeTarget
        s.escapeTarget=nil
        -- A button may have dismissed this layer between press and release.
        if target and (not s.exportModal or target~=ConflictUI.frontTarget(s.exportModal)) then return true end
    end
    if s.sharing then return true end
    local retCode = (Keyboard and Keyboard.KEY_RETURN) or 28
    local backCode = (Keyboard and Keyboard.KEY_BACK) or 14

    if SelectionTool.isExportModalOpen(mapUI) then
        if key == escCode then
            local modal=s.exportModal
            local at=modal.fieldEscapeAt
            modal.fieldEscapeAt=nil
            if not at or nowMs()-at>SelectionTool.ESC_DEBOUNCE_MS then modal:handleEscape() end
        end
        return true -- Block ALL map hotkeys (C/S/ESC) while ExportPackWindow is open!
    end

    -- B2: If ExportPackWindow was JUST closed by ISTextEntryBox:onOtherKey(ESC) in the same tap, consume without closing next layer!
    if key == escCode and (nowMs() - (s.lastEscCloseMs or -10000)) <= SelectionTool.ESC_DEBOUNCE_MS then
        return true
    end

    if not s.active then
        return false
    end

    if key == escCode then
        if #s.penVertices > 0 then
            s.penVertices = {}
            setSessionStatus(s, "", false)
            syncToolbarState(mapUI)
            return true
        end
        SelectionTool.stop(mapUI)
        return true
    end

    if s.mode == "pen" and key == retCode and #s.penVertices >= 3 then
        SelectionTool.finalizePenPolygon(mapUI)
        return true
    end
    if s.mode == "pen" and key == backCode and #s.penVertices > 0 then
        SelectionTool.undo(mapUI)
        return true
    end
    return false
end

function SelectionTool.closeForWorldMap(mapUI)
    SelectionTool.stop(mapUI)
    if mapUI then
        mapUI._cmlSelectionSession = nil
    end
end

CML.SelectionTool = SelectionTool
CML.startAreaExport = SelectionTool.start
CML.startCoverageAreas = SelectionTool.startAreas
CML.openFullMapExport = SelectionTool.openFullMapExportModal
CML.shouldBlockMapRightClick = SelectionTool.shouldBlockMapRightClick

return SelectionTool
