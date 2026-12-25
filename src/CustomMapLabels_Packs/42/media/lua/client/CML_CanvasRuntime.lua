-- Native note changes are isolated in the explicit confirmation dialog.
local Store=require("CML_CanvasStore")
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local Import=require("CML_CanvasImport")
local Renderer=require("CML_CanvasRenderer")
local Gestures=require("CML_CanvasGestures")
local Scale=require("CML_CanvasScale")
local Geo=require("CML_CanvasGeometry")
local Regions=require("CML_CanvasRegions")
local Toolbar=require("CML_CanvasToolbar")
local Props=require("CML_CanvasProperties")
local History=require("CML_CanvasHistory")
local Styles=require("CML_CanvasStyles")
local ShareUI=require("CML_CanvasShareUI")
local Pan=require("CML_MapPan")
local Visibility=require("CML_MapVisibility")
local IconCatalog=require("CML_IconCatalog")
local PackCanvas=require("CML_PackSession")
local Assets=require("CML_ThemeAssets")
local Layout=require("CML_TextLayout")
local Runtime={}
local State={};State.__index=State
local maps=setmetatable({},{__mode="k"})
local recovery={}
local unavailable="UI_CML_Canvas_Unavailable"
local errors={ ["too few units"]="FewUnits", ["hidden selection"]="HiddenSelection", ["no overlap"]="NoOverlap",["hidden group member"]="HiddenGroup",["incomplete group"]="IncompleteGroup", ["dense overview"]="Overview", ["unfinished"]="Unfinished",["layer unavailable"]="Layer",["point budget"]="Limit",["stale gesture"]="Cancelled",
    ["projection unavailable"]="ProjectionUnavailable",["number limit"]="NumberLimit",
    ["short path"]="PathShort",["invalid path"]="PathInvalid" }
local function dialog(u)
    return Props.isOpen(u) or ShareUI.isOpen(u) or u._cmlPackDiffReview~=nil
end
local function iconCatalogNonModal(u)
    local bar=u and u._cmlCanvasToolbar
    local p=bar and bar.popup
    return p and p.kind=="iconCatalog" and not bar._packMode
end
local blocked
local function stylePickHit(s,x,y,outside)
    if not s or not s.stylePick or not x or not y then return nil,nil end
    if outside then return nil,nil end
    if blocked(s,x,y) then return nil,nil end
    if Renderer.hitTestReadOnly then
        return Renderer.hitTestReadOnly(s.ui,s.controller.doc,x,y,4)
    end
    return Renderer.hitTest(s.ui,s.controller.doc,x,y,4),nil
end
local function finishStylePick(s,item)
    local pick=s.stylePick
    s.stylePick,s.stylePickHover,s.stylePickBox=nil,nil,nil
    if not item then
        s.statusKey="UI_CML_CanvasStyles_PickUnavailable"
        return false
    end
    local sample=Styles.fromStyle(item.kind,item.style)
    if not sample then
        s.statusKey="UI_CML_CanvasStyles_PickUnavailable"
        return false
    end
    s.styleSample=sample
    if Styles.applyDrawSample then Styles.applyDrawSample(s,sample)
    else
        if Styles.clearQuick then Styles.clearQuick(s) end
        s.drawSample=sample
    end
    s.statusKey="UI_CML_CanvasStyles_Picked"
    if pick and pick.reopen and s.ui._cmlCanvasToolbar then
        if pick.reopen=="named" then
            require("CML_CanvasPresetUI").open(s.ui._cmlCanvasToolbar,sample,false,true)
        else
            Styles.open(s.ui._cmlCanvasToolbar)
        end
    end
    return true
end
local function modal(u)
    return dialog(u) or (u._cmlCanvasToolbar and u._cmlCanvasToolbar.popup~=nil and not iconCatalogNonModal(u)) or false
end
-- A single-object inspector owns its controls, but the rest of the map
-- still accepts navigation and a narrowly scoped move of the inspected mark.
local function mapBusy(u)
    if ShareUI.isOpen(u) or (u._cmlCanvasToolbar and u._cmlCanvasToolbar.popup and not iconCatalogNonModal(u)) then return true end
    return Props.isOpen(u) and (not Props.mapBlocked or Props.mapBlocked(u) or Props.mapActive(u)) or false
end
local function draggedSlider(u)
    local bar=u._cmlCanvasToolbar
    local slider=bar and bar.slider
    if slider and slider.dragging then return slider end
end
local function stopSlider(u)
    local slider=draggedSlider(u)
    if slider then slider:stopDrag() end
end
function Runtime.isEditing(u) return u~=nil and (u._cmlCanvasToolbar~=nil or u._cmlPackSession~=nil or modal(u)) end
local function paused(u)
    return Visibility.paused(u) or Visibility.hidden(u._cmlCanvasToolbar) or Visibility.hidden(u)
end
local function capture(s,on)
    if s.captured==on then return end
    if not on and not s.captured then return end
    s.captured=on
    if s.ui.setCapture then s.ui:setCapture(on) end
end
local function cancel(s)
    capture(s,false);s.middlePan=nil;s.leftPan=nil
    return Gestures.cancel(s)
end
local function interrupt(s)
    if Props.mapActive and Props.mapActive(s.ui) then Props.mapCancel(s.ui) end
    capture(s,false);Pan.reset(s);s.leftPan=nil
    return Gestures.interrupt(s)
end
local function axis(a,b,x,w,t0,t1)
    if b==a then if a>=x and a<=x+w then return t0,t1 end;return nil end
    local l,h=(x-a)/(b-a),(x+w-a)/(b-a)
    return math.max(t0,math.min(l,h)),math.min(t1,math.max(l,h))
end
local function crosses(w,x,y,a,b,inset)
    if not w or not w.x or not w.y or not w.width or not w.height or w.width<=0 or w.height<=0 or Visibility.hidden(w) then return false end
    local l,h=axis(x,a,w.x,w.width-(inset or 0),0,1)
    if not l or l>h then return false end
    l,h=axis(y,b,w.y,w.height-(inset or 0),l,h)
    return l and l<=h
end
local panels={"buttonPanel","symbolsUI","keyUI","_cmlPacksBtn","_cmlVanillaCanvasDock","optionsUI","stashMapUI","_cmlCanvasProps"}
function State:segmentBlocked(x,y,a,b)
    local bar=self.ui._cmlCanvasToolbar
    if bar and not Visibility.hidden(bar) then
        if bar.hitRects then
            for _,rect in ipairs(bar:hitRects()) do
                -- Match the half-open right and bottom edges of Toolbar.contains.
                if crosses(rect,x-bar.x,y-bar.y,a-bar.x,b-bar.y,1e-7) then return true end
            end
        elseif crosses(bar,x,y,a,b) then return true end
    end
    for _,key in ipairs(panels) do if crosses(self.ui[key],x,y,a,b) then return true end end
    return false
end
blocked=function(s,x,y)
    return type(x)~="number" or type(y)~="number" or s:segmentBlocked(x,y,x,y)
end
local conflict="UI_CML_Canvas_Conflict"
function State:cancelReload()
    if not self.reload then return false end
    self.reload,self.statusKey=nil,conflict
    return true
end
function State:changed()
    self:cancelReload()
    self.dirty,self.statusKey=true,nil
    if self.packSession then self.packSession.dirty=true end
    if self.session.links or self.session.linkIndex then require("CML_Engine").markDirty(false) end
    Renderer.invalidate(self.ui)
end
function State:fail(reason)
    self.statusKey="UI_CML_Canvas_"..(errors[reason] or "Invalid")
    return false,self.statusKey
end
function State:save()
    if self.packSession then
        require("CML_PackSession").requestSave(self.ui)
        -- The review is a pending confirmation, so the map must remain open
        -- until its accept callback commits and detaches the session.
        return false,"pack save review pending"
    end
    self:cancelReload()
    local ok,why=not self.controller.gesture and Store.isCurrent(self.session)
    if ok and self.dirty then ok,why=Store.saveCurrent(self.session) end
    self.statusKey=ok and "UI_CML_Canvas_Saved" or "UI_CML_Canvas_SaveFailed"
    if why=="canvas backup failed" or why=="canvas backup unavailable" then self.statusKey="UI_CML_Canvas_BackupFailed" end
    if why=="canvas changed on disk" then self.conflict,self.statusKey=true,conflict end
    if ok and self.dirty then self.dirty,self.conflict=false,nil
    elseif ok and self.conflict then self.statusKey=conflict end
    -- Keep the result independent from the transient status used by later
    -- commands.  The toolbar uses the attempt counter to notice repeated
    -- saves that produce the same feedback key.
    self.saveAttempt=(self.saveAttempt or 0)+1
    self.saveStatusKey=self.statusKey
    return ok,self.statusKey
end
local function boundController(session)
    local c=session and Controller.new(session.doc)
    if c and Import.bind(c) then c.noteSession=session;return c end
    Store.releaseCurrent(session)
end
function State:canRestore()
    if self.packSession then return false end
    return not self.conflict and not self.dirty and Store.hasV1Backup(self.session)
end
local function restoreBoard(s,ticket)
    if not ticket or ticket.session~=s.session or ticket.controller~=s.controller
        or ticket.revision~=s.controller.doc.revision or ticket.generation~=s.session.generation
        or not s:canRestore() or not s:validateContext() then return false end
    local ok,why=Store.restoreV1(s.session,true)
    if not ok then
        s.statusKey="UI_CML_Canvas_RestoreFailed"
        if why=="canvas changed on disk" then s.conflict,s.statusKey=true,conflict end
        return false,s.statusKey
    end
    -- No draft survives a confirmed rollback. Drop both history stacks and
    -- the previous receipts before opening a fresh, independently read board.
    local ui=s.ui
    Runtime.close(ui,true)
    if not Runtime.open(ui) then return false,unavailable end
    ui._cmlCanvasRuntime.statusKey="UI_CML_Canvas_Restored"
    return true
end
function State:reloadDisk(confirm)
    if self.packSession then return false end
    local pending=self.reload
    self:cancelReload()
    if not self.conflict or (confirm and not pending) or not Store.isCurrent(self.session) then return false end
    local fresh=Store.openCurrent()
    local raw=Model.encode(self.controller.doc)
    -- openCurrent also creates a blank document when both files disappear.
    -- Only a validated, persisted snapshot is a safe replacement.
    if not fresh or not fresh.active or not raw or not Store.isCurrent(self.session) then
        Store.releaseCurrent(fresh)
        self.statusKey="UI_CML_Canvas_ReloadFailed";return false,self.statusKey
    end
    if not confirm then
        self.reload={session=self.session,raw=raw,files=fresh.files}
        Store.releaseCurrent(fresh)
        self.statusKey="UI_CML_Canvas_ConfirmReload";return true
    end
    if pending.session~=self.session or pending.raw~=raw or pending.files[1]~=fresh.files[1] or pending.files[2]~=fresh.files[2] then
        Store.releaseCurrent(fresh)
        return false,self.statusKey
    end
    local c=boundController(fresh)
    if not c then self.statusKey="UI_CML_Canvas_ReloadFailed";return false,self.statusKey end
    self.session.nativeRefs,self.session.linkIndex,self.noteTicket=nil,nil,nil
    Store.releaseCurrent(self.session)
    self.session,self.controller,self.tool,self.multi=fresh,c,"select",false
    self.dirty,self.conflict,self.statusKey=false,nil,nil
    self.saveStatusKey=nil
    Renderer.invalidate(self.ui)
    return true
end
function State:validateContext()
    if self.packSession then
        return self.ui and self.ui._cmlPackSession==self.packSession and self.packSession.active==true
    end
    local u=self.ui
    if not u or u._cmlCanvasRuntime~=self then return false end
    if Store.isCurrent(self.session) then return true end
    Runtime.close(u,true);return false
end
function State:previewShare(decoded,mode,region) return Import.preview(self.controller,decoded,mode,region) end
function State:importShare(decoded,mode,region)
    self:cancelReload()
    local n=self.session.generation
    local ok,report=Import.apply(self.controller,decoded,mode,region)
    if ok and n~=self.session.generation then
        self.session.nativeRefs,self.session.linkIndex,self.noteTicket=nil,nil,nil
        self.dirty,self.conflict=false,nil;Renderer.invalidate(self.ui)
        self.statusKey="UI_CML_Canvas_Saved"
    elseif not ok and report=="canvas changed on disk" then
        self.conflict,self.statusKey=true,conflict
    end
    return ok,report
end
function State:openText(draft)
    self:cancelReload()
    self.middlePan=nil
    local ok,err=Props.open(self.ui,self.controller,function(changed)
        self.modal=false
        capture(self,false)
        if changed then self:changed() end
    end,draft)
    self.modal=ok
    if ok then
        local form=self.ui._cmlCanvasProps
        form.validate=function() return self:validateContext() end
        form.onChange=function() self:changed();self.pick=nil;self.vertex=nil end
    else self.statusKey=err end
    return ok,err
end
function State:editSelectedText() return self:openText() end
function State:beforeLayers()
    self:cancelReload()
    if Gestures.pending(self) then return self:fail("unfinished") end
    cancel(self);return true
end
-- Grid and snap belong to the current editor, not the shared document or undo stack.
local gridSteps={[1]=true,[2]=true,[5]=true,[10]=true,[25]=true,[50]=true,[100]=true}
local function arrangementReady(s)
    local u=s.ui
    if not u or u._cmlCanvasRuntime~=s or not u._cmlCanvasToolbar or paused(u) or s.middlePan
        or s.modal or Props.isOpen(u) or ShareUI.isOpen(u) then return false end
    if Gestures.pending(s) or s.controller.gesture then return s:fail("unfinished") end
    if not s:validateContext() then return false end
    s:cancelReload();s.statusKey=nil
    return true
end
function State:configureGrid(key,arg)
    if not arrangementReady(self) then return false end
    if key=="gridStep" and gridSteps[arg] then self.gridStep=arg
    elseif key=="grid" then self.grid=not self.grid
    elseif key=="snap" then self.snap=not self.snap
    else return self:fail("invalid grid") end
    return true
end
function State:arrangeSelection(mode)
    if not arrangementReady(self) then return false end
    local ok,n=self.controller:arrangeSelection(mode)
    if not ok then return self:fail(n) end
    if n>0 then self:changed();self.pick=nil;self.vertex=nil end
    return true,n
end
local tools={select=true,marquee=true,text=true,note=true,number=true,callout=true,guideList=true,bracketNote=true,verticalShop=true,icon=true,line=true,arrow=true,polyline=true,polygon=true,rect=true,
    square=true,circle=true,ellipse=true,triangle=true,regular=true,freehand=true,eraser=true}
function State:action(key,arg)
    self.notePick=nil
    self.stylePick,self.stylePickHover,self.stylePickBox=nil,nil,nil
    local c,u=self.controller,self.ui
    if self.packSession then
        if key=="upgradePack" then
            if not self.upgradePending then
                self.upgradePending=true
                self.statusKey="UI_CML_Pack_UpgradeConfirm"
                return false
            end
            self.upgradePending=nil
            return require("CML_PackSession").upgrade(u)
        end
        if key=="discardPack" then
            if arg==true or (not self.dirty and not self.packSession.dirty) then
                return require("CML_PackSession").discard(u,true)
            end
            return false
        end
        if self.standardOnly and (key=="lines" or key=="shapes" or key=="line" or key=="arrow" or key=="polyline" or key=="polygon"
            or key=="rect" or key=="square" or key=="circle" or key=="ellipse" or key=="triangle"
            or key=="regular" or key=="freehand") then
            self.statusKey="UI_CML_Pack_StandardOnly";return false
        end
    end
    if key~="discard" then self:cancelReload() end
    if key=="changed" then self:changed();return true end
    if u._cmlCanvasRuntime~=self or modal(u) or Gestures.active(self) or paused(u) then return false end
    if self.deferred then
        Gestures.flushClick(self,true)
        if modal(u) or u._cmlCanvasRuntime~=self then return false end
    end
    if key=="closePath" then
        if self.tool~="polyline" and self.tool~="polygon" then return false end
        return Gestures.finish(self,true)
    end
    if key=="finish" then return Gestures.finish(self) end
    if key=="back" then return Gestures.back(self) end
    if key=="smartSnap" or key=="guides" or key=="measure" then
        self[key]=not self[key]
        require("CML_CanvasAssist").clear(self)
        return true
    end
    if self.pen then
        if not tools[key] or key==self.tool then return self:fail("unfinished") end
        if self.middlePan or c.gesture or not self:validateContext() then return self:fail("unfinished") end
        if not Gestures.finish(self,false,true) then return false,self.statusKey end
    end
    if key=="deleteSelected" and (self.middlePan or c.gesture) then return false end
    if key=="close" then return Runtime.close(u) end
    if key=="resetFonts" then
        if not arg or arg.controller~=c or arg.doc~=c.doc or arg.session~=self.session or self.conflict
            or arg.revision~=c.doc.revision or not arg.count or arg.count<1 or not arrangementReady(self) then return false end
        local ok,n=c:resetTextFontsToFollow(arg.count)
        if not ok then return self:fail(n) end
        self:changed();return true,n
    end
    if key=="restoreV1" then return restoreBoard(self,arg) end
    if key=="reload" or key=="discard" then
        cancel(self);return self:reloadDisk(key=="discard")
    end
    cancel(self);self.statusKey=nil
    if key~="cycle" then self.pick=nil end
    if tools[key] then
        if self.namedPreset and (key=="guideList" or key=="bracketNote" or key=="verticalShop") then
            self.namedPreset,self.namedPresetName,self.drawSample=nil,nil,nil
        end
        self.tool=key
        if key~="marquee" then self.multi=false end
    elseif key=="multi" then self.tool="select";self.multi=not self.multi
    elseif key=="deleteSelected" then
        if not arg or arg.controller~=c or arg.selection~=c:selectionSet() or arg.revision~=c.doc.revision
            or arg.tool~=self.tool or (self.tool~="select" and self.tool~="marquee")
            or not u._cmlCanvasToolbar or not self:validateContext() then return false end
        local count=c:selectionCount()
        if count==0 or (count>1 and not arg.confirmed) then return false end
        local api=u.mapAPI
        local ok,zoom=pcall(function() return api:getZoomF() end)
        if not ok or type(zoom)~="number" or not (math.abs(zoom)<math.huge) then return self:fail("hidden selection") end
        for _,item in ipairs(c.doc.items) do
            if arg.selection[item.id] and not Geo.isMapVisible(item,zoom) then return self:fail("hidden selection") end
        end
        if not c:deleteSelected() then return self:fail("layer unavailable") end
        self:changed();return true
    elseif key=="duplicateSelection" then
        if not arg or arg.controller~=c or arg.revision~=c.doc.revision or arg.selection~=c:selectionSet()
            or self.middlePan or c.gesture or not self:validateContext() then return false end
        local ok,why=c:batchDuplicate(5,5)
        if not ok then return self:fail(why) end
        self.tool,self.multi,self.vertex="select",false,nil
        self:changed()
    elseif key=="clearSelection" then c:clearSelection();self.multi=false;self.tool="select"
    elseif key=="cycle" then return Gestures.cycle(self)
    elseif key=="arrange" then return self:arrangeSelection(arg)
    elseif key=="grid" or key=="snap" or key=="gridStep" then return self:configureGrid(key,arg)
    elseif key=="group" or key=="ungroup" or key=="lockItems" then
        local ok,n
        if key=="group" then ok,n=c:groupSelected()
        elseif key=="ungroup" then ok,n=c:ungroupSelected()
        else ok,n=c:setItemsLocked(c:selectionIds(),true) end
        if not ok then return self:fail(n) end
        if n>0 then self:changed() end
        self.multi=false;self.tool="select"
        if key=="lockItems" then self.statusKey="UI_CML_Canvas_ItemLocked" end
        return true
    elseif key=="properties" then return self:openText()
    elseif key=="newDraft" then return Gestures.newDraft(self)
    elseif key=="iconSymbol" or key=="iconRecent" then
        local icon=type(arg)=="string" and IconCatalog.get(arg) or nil
        if not icon then return false end
        if self.standardOnly and icon.packId then
            self.statusKey="UI_CML_Pack_StandardOnly"
            return false
        end
        self.iconSymbolId=arg
        IconCatalog.noteRecent(arg)
        return true
    elseif key=="iconScale" then
        self.iconScale=(self.iconScale or 1)>=2 and .5 or (self.iconScale or 1)+.5
        return true
    elseif key=="iconPerspective" then
        self.iconPerspective=not self.iconPerspective;return true
    elseif key=="namedPreset" then
        return Styles.useNamed and Styles.useNamed(self,arg) or false
    elseif key=="clearTemplate" then
        return Styles.clearTemplate and Styles.clearTemplate(self) or false
    elseif key=="shapeFill" then self.shapeFill=not Styles.quick(self,key)
    elseif key=="shapeWidth" or key=="nextTextSize" then
        local lo,hi=key=="shapeWidth" and .1 or 4,key=="shapeWidth" and 128 or 256
        if type(arg)~="number" or not (arg>=lo and arg<=hi) then return false end
        self[key]=arg
    elseif key=="save" then return self:save()
    elseif key=="undo" or key=="redo" then
        if not self:validateContext() then return false end
        local ok=History.navigate(c,key)
        if ok then self:changed();self.vertex=nil end
        return ok
    elseif key=="share" or key=="import" then return Runtime.openShare(u,{import=key=="import"})
    elseif key=="region" then
        local region=c:selectionCount()==1 and Regions.fromItem(c:selected())
        if not region then self.statusKey="UI_CML_Canvas_Frame";return false,self.statusKey end
        if not Runtime.close(u) then return false,self.statusKey end
        local selection=require("CML_SelectionTool")
        local ok,err=selection.startWithRegion(u,region)
        if not ok then Runtime.open(u);self.statusKey=err end
        return ok,err
    elseif key=="whole" then
        if self.standardOnly then self.whole=true
        else self.whole=not self.whole end
    elseif key=="selectedOnly" then self.selectedOnly=not self.selectedOnly
    elseif key=="radius" then self.radius=math.max(1,math.min(128,self.radius+arg))
    elseif key=="pencilWidth" or key=="eraserRadius" then
        if type(arg)~="number" or not (arg>=1 and arg<=128) then return false end
        if key=="pencilWidth" then self.pencilWidth=math.floor(arg*100+.5)/100
        else self.radius=math.floor(arg+.5) end
    elseif key=="iconColor" or key=="pencilColor" or key=="shapeFillColor" or key=="shapeStrokeColor" or key=="nextTextColor" then
        if arg==nil then self[key]=nil;return true end
        if type(arg)~="table" then return false end
        local color={r=arg.r,g=arg.g,b=arg.b,a=arg.a or 1}
        for _,channel in ipairs({"r","g","b","a"}) do
            local v=color[channel]
            if type(v)~="number" or not (v>=0 and v<=1) then return false end
        end
        self[key]=color
    elseif key=="sides" then
        if type(arg)~="number" or not (math.abs(arg)<math.huge) or arg~=math.floor(arg) then return false end
        self.sides=math.max(3,math.min(128,self.sides+arg))
    elseif key=="locate" then
        for _,v in ipairs(c.doc.items) do
            if v.id==arg and c:layerVisible(v.layerId) then
                local x,y,a,b=Geo.bounds(v)
                if x and u.mapAPI.centerOn then u.mapAPI:centerOn((x+a)/2,(y+b)/2) end
                if not c:setSelection({v.id},v.id) then c:clearSelection();return self:fail("layer unavailable") end
                self.multi=false;self.tool="select"
                local style=v.style or {}
                local z=u.mapAPI.getZoomF and u.mapAPI:getZoomF() or 0
                self.pick=nil
                if c:layerLocked(v.layerId) then self.statusKey="UI_CML_Canvas_LocateLocked"
                elseif v.locked then self.statusKey="UI_CML_Canvas_ItemLocked"
                elseif style.visible==false then self.statusKey="UI_CML_Canvas_LocateHidden"
                elseif z<(style.minZoom or 0) or z>(style.maxZoom or 24) then self.statusKey="UI_CML_Canvas_LocateZoom" end
                return true
            end
        end
        return false
    else return false end
    return true
end
local function detach(u)
    local s=u._cmlCanvasRuntime
    if s then
        cancel(s)
        s.session.nativeRefs,s.session.linkIndex,s.noteTicket=nil,nil,nil
        if s.dirty then recovery[#recovery+1]=s
        else Store.releaseCurrent(s.session) end
        s.ui=nil
    end
    u._cmlCanvasRuntime,u._cmlCanvasReadFailed=nil,nil
    require("CML_MapSources").detach(u)
    Renderer.invalidate(u);u._cmlOverviewDoc=nil;maps[u]=nil
end
local function ensure(u,retry)
    if not u or not u.mapAPI then return nil,unavailable end
    local s=u._cmlCanvasRuntime
    if s then
        if s.packSession then return s end
        if (not retry and Store.isViewing(s.session)) or (retry and Store.isCurrent(s.session)) then return s end
        Runtime.close(u,true)
    end
    if u._cmlCanvasReadFailed and not retry then return nil,unavailable end
    maps[u]=true
    for index,draft in ipairs(recovery) do
        if Store.isCurrent(draft.session) then
            table.remove(recovery,index);draft.ui=u;u._cmlCanvasRuntime=draft;u._cmlCanvasReadFailed=nil;return draft
        end
    end
    local session,why=Store.openCurrent()
    if not session and why=="canvas context unavailable" then return nil,unavailable end
    local c=boundController(session)
    if not c then u._cmlCanvasReadFailed=true;return nil,unavailable end
    s=setmetatable({ui=u,session=session,controller=c,tool="select",iconSymbolId="Apple",iconScale=1,iconPerspective=true,radius=8,sides=6,grid=false,snap=false,gridStep=10,
        smartSnap=true,guides=true,measure=true,whole=false,selectedOnly=false,dirty=false,
        saveAttempt=0},State)
    u._cmlCanvasReadFailed=nil;u._cmlCanvasRuntime=s
    return s
end
-- B42 caches the close callback in the native child button.
-- Both the button and focused joypad B use canUserClose before teardown.
local function restoreClose(u)
    local binding=u._cmlCanvasClose
    if not binding then return end
    u._cmlCanvasClose=nil
    if binding.button.onclick==binding.callback then binding.button.onclick=binding.original end
end
function Runtime.canUserClose(u)
    if not Runtime.isEditing(u) then return true end
    local s=u._cmlCanvasRuntime
    if not s then return false end
    s:cancelReload()
    if modal(u) or Gestures.pending(s) then return s:fail("unfinished") end
    return not s.dirty or s:save()
end
function Runtime.restoreCloseBinding(u)
    if u then restoreClose(u) end
end
local function guardClose(u)
    local button=u.closeBtn
    local bound=u._cmlCanvasClose
    if bound and bound.button==button then return end
    restoreClose(u)
    if not button or type(button.onclick)~="function" then return end
    local binding={button=button,original=button.onclick}
    binding.callback=function(target,clicked,...)
        if u._cmlCanvasClose==binding and not Runtime.canUserClose(u) then return false end
        return binding.original(target,clicked,...)
    end
    button.onclick=binding.callback;u._cmlCanvasClose=binding
end
function Runtime.open(u)
    if not u or paused(u) or modal(u) then return false,unavailable end
    local s,err=ensure(u,true);if not s then return false,err end
    if not u._cmlCanvasToolbar then
        Pan.reset(s)
        Toolbar.open(u,s)
    end
    guardClose(u)
    return true
end

-- Attach a pack document to the same controller, gesture, toolbar, inspector,
-- history and renderer used by the personal canvas.  Pack sessions bypass the
-- canvas storage backend and are owned by CML_PackSession instead.
function Runtime.attachPackSession(u, pack)
    if not u or not pack or not pack.doc then return nil,"invalid pack session" end
    if u._cmlCanvasRuntime or u._cmlPackSession then Runtime.close(u,true) end
    local c=Controller.new(pack.doc)
    if not c then return nil,"invalid pack document" end
    local s=setmetatable({ui=u,session=pack,packSession=pack,controller=c,tool="select",
        iconSymbolId="Apple",iconScale=1,iconPerspective=true,radius=8,sides=6,grid=false,snap=false,gridStep=10,
        smartSnap=true,guides=true,measure=true,whole=pack.standardOnly==true,selectedOnly=false,dirty=false,saveAttempt=0,
        standardOnly=pack.standardOnly,packMode=pack.standardOnly and "standard" or "guide"},State)
    pack.state=s
    u._cmlPackSession=pack
    u._cmlCanvasRuntime=s
    maps[u]=true
    Toolbar.open(u,s)
    guardClose(u)
    return s
end
function Runtime.openShare(u,opts)
    if not u or paused(u) or modal(u) then return false,unavailable end
    local s,err=ensure(u,true);if not s then return false,err end
    if Gestures.pending(s) then return false,unavailable end
    s:cancelReload()
    cancel(s)
    local frozen={};for k,v in pairs(opts or {}) do frozen[k]=v end
    local onClose=frozen.onClose
    frozen.onClose=function()
        s.modal=false
        if not u._cmlCanvasToolbar then restoreClose(u) end
        if onClose then onClose() end
    end
    local ok,w=ShareUI.open(u,s,frozen);s.modal=ok
    if not ok then s.statusKey=w else guardClose(u) end
    return ok,w
end
function Runtime.copySelection(u,region)
    local draft=Regions.toItem(region)
    if not draft then return false,"UI_CML_Canvas_Frame" end
    if Runtime.isEditing(u) then return false,unavailable end
    local ok,err=Runtime.open(u);if not ok then return false,err end
    local s=u._cmlCanvasRuntime
    draft.style=Gestures.creationStyle(draft.kind,s.style,Scale.current(u))
    if not s.controller:create(draft) then restoreClose(u);Toolbar.close(u);return false,"UI_CML_Canvas_Layer" end
    s:changed();s.tool="select";return true
end
local DialogFrame=require("CML_DialogFrame")
local function restoreHiddenSymbols(u,force)
    local restore=u and u._cmlRestoreSymbolsOnCanvasClose
    if u then u._cmlRestoreSymbolsOnCanvasClose=nil end
    if restore and not force and not u._cmlClosingMap and (not u.isVisible or u:isVisible()) then
        local sym=u.symbolsUI
        if sym and sym.setVisible then sym:setVisible(true) end
        if sym and sym._cmlAdvancedCanvasEntry and sym._cmlAdvancedCanvasEntry.setVisible then
            sym._cmlAdvancedCanvasEntry:setVisible(true)
        end
    end
end
function Runtime.close(u,force)
    if not u then return false end
    if u._cmlPackSession then
        local ok=PackCanvas.close(u,force)
        if ok then restoreClose(u);restoreHiddenSymbols(u,force) end
        if force then DialogFrame.clearSession(u) end
        return ok
    end
    local s=u._cmlCanvasRuntime
    if Props.mapActive and Props.mapActive(u) then Props.mapCancel(u) end
    ShareUI.close(u);Props.close(u)
    if not s then
        restoreClose(u);Toolbar.close(u);u._cmlCanvasReadFailed=nil
        restoreHiddenSymbols(u,force)
        if force then maps[u]=nil;DialogFrame.clearSession(u) end
        return true
    end
    s:cancelReload()
    cancel(s)
    local ok=not s.dirty or s:save()
    if not ok and not force then return false,s.statusKey end
    restoreClose(u);Toolbar.close(u);s.modal=false;s.middleHeld=false;s.notePick=nil;s.stylePick=nil;s.stylePickHover=nil;s.stylePickBox=nil
    restoreHiddenSymbols(u,force)
    if force then detach(u);DialogFrame.clearSession(u) end
    return ok,s.statusKey
end
function Runtime.reset()
    local pending={};for u in pairs(maps) do pending[#pending+1]=u end
    for _,u in ipairs(pending) do Runtime.close(u,true) end
    if Toolbar.resetSessionPrefs then Toolbar.resetSessionPrefs() end
    Store.clearReopenCache()
end
local function input(u)
    if not Runtime.isEditing(u) then return nil end
    local s=u._cmlCanvasRuntime
    if not s then return nil end
    if not s.packSession and not Store.isViewing(s.session) then Runtime.close(u,true);return nil end
    if paused(u) then stopSlider(u);interrupt(s);return nil end
    return s
end
local function gestureInput(s)
    if dialog(s.ui) then return false end
    local bar=s.ui._cmlCanvasToolbar
    if not bar or not bar.popup or iconCatalogNonModal(s.ui) then return true end
    local d=s.drag
    return d and (d.tool=="freehand" or d.tool=="eraser")
end
function Runtime.down(u,x,y,outside)
    local s=input(u);if not s then return false end
    -- B42 reports the child's consumed down to its parent as an outside
    -- down, synchronously. Only acknowledge that callback once per press.
    local slider=draggedSlider(u)
    if outside and slider and slider.parentDown and not modal(u) then
        slider:checkDrag()
        return true
    end
    -- A new press can precede the render check for a missed release.
    stopSlider(u)
    if Gestures.active(s) or (Props.mapActive and Props.mapActive(u)) then interrupt(s) end
    local bar=u._cmlCanvasToolbar
    if bar and bar.commitInput and (outside or not x or not y or not Toolbar.contains(u,x,y)) then bar:commitInput() end
    if Toolbar.outsideDown and Toolbar.outsideDown(u,x,y) then return true end
    if s.stylePick and not outside and not blocked(s,x,y) then
        local hit=stylePickHit(s,x,y,outside)
        finishStylePick(s,hit)
        return true
    end
    if s.reload and (outside or not x or not y or not Toolbar.contains(u,x,y)) then s:cancelReload() end
    if s.middlePan or (isMouseButtonDown and isMouseButtonDown(2)) then return true end
    if s.packSession then
        if not s:validateContext() then Runtime.close(u,true);return true end
    elseif not Store.isCurrent(s.session) then Runtime.close(u,true);return true end
    if Props.isOpen(u) then
        if not outside and not mapBusy(u) and not blocked(s,x,y) and Props.mapDown(u,x,y,false) then capture(s,true) end
        return true
    end
    if modal(u) then return true end
    local spaceKey=(Keyboard and Keyboard.KEY_SPACE) or 57
    if not outside and not blocked(s,x,y) and (s.spaceHeld or (isKeyDown and isKeyDown(spaceKey))) then
        local lp=Pan.begin(u.mapAPI,x,y)
        if lp then s.leftPan=lp;capture(s,true);return true end
    end
    if s.notePick and not outside and not blocked(s,x,y) then
        require("CML_NoteBridgeUI").pick(u._cmlCanvasToolbar,x,y)
        return true
    end
    if Gestures.down(s,x,y,outside or blocked(s,x,y)) then capture(s,true) end
    return true
end
function Runtime.move(u,x,y,outside)
    local s=input(u);if not s then return false end
    if s.leftPan then
        if (isMouseButtonDown and not isMouseButtonDown(0)) or not Pan.move(u.mapAPI,s.leftPan,x,y) then
            s.leftPan=nil;capture(s,false)
        end
        return true
    end
    if s.stylePick then
        s.stylePickHover,s.stylePickBox=stylePickHit(s,x,y,outside)
        return true
    end
    local slider=draggedSlider(u)
    if slider then slider:onMouseMove();return true end
    if Props.mapActive and Props.mapActive(u) then
        Props.mapMove(u,x,y,outside or blocked(s,x,y))
        if not Props.mapActive(u) then capture(s,false) end
        return true
    end
    if gestureInput(s) then
        if s.middlePan or (isMouseButtonDown and isMouseButtonDown(2)) then Gestures.navigate(s,x,y)
        else Gestures.move(s,x,y,outside or blocked(s,x,y)) end
    elseif Gestures.active(s) then interrupt(s) end
    if not Gestures.active(s) then capture(s,false) end
    return true
end
function Runtime.up(u,x,y,outside)
    local s=input(u);if not s then return false end
    if s.leftPan then s.leftPan=nil;capture(s,false);return true end
    if draggedSlider(u) then stopSlider(u);return true end
    capture(s,false)
    if Props.mapActive and Props.mapActive(u) then
        Props.mapUp(u,x,y,outside or blocked(s,x,y))
        return true
    end
    if gestureInput(s) then
        if s.middlePan or (isMouseButtonDown and isMouseButtonDown(2)) then Gestures.navigate(s,x,y) end
        Gestures.up(s,x,y,outside or blocked(s,x,y))
    elseif Gestures.active(s) then interrupt(s) end
    return true
end
function Runtime.wheel(u,del)
    local s=input(u)
    if not s then return false end
    s:cancelReload()
    if draggedSlider(u)~=nil or mapBusy(u) or s.middlePan~=nil or s.leftPan~=nil
        or (u.getMouseX and u.getMouseY and blocked(s,u:getMouseX(),u:getMouseY())) then
        return true
    end
    if type(del)=="number" and del~=0 and isShiftKeyDown and isShiftKeyDown() then
        local horiz=(isAltKeyDown and isAltKeyDown()) or (isCtrlKeyDown and isCtrlKeyDown())
        local step=del*90
        if horiz then Pan.step(u.mapAPI,step,0) else Pan.step(u.mapAPI,0,step) end
        return true
    end
    return false
end
function Runtime.right(u,x,y,down)
    local s=input(u)
    if not s then return false end
    s:cancelReload()
    if not down then return true end
    if s.stylePick then
        s.stylePick,s.stylePickHover,s.stylePickBox=nil,nil,nil
        s.statusKey="UI_CML_CanvasStyles_PickCancelled"
        return true
    end
    if s.notePick then
        s.notePick,s.statusKey=nil,nil
        return true
    end
    if modal(u) or s.middlePan or not s:validateContext() then return true end
    if s.pen then
        Gestures.rightDown(s,x,y,blocked(s,x,y))
        return true
    end
    if blocked(s,x,y) then return true end
    if Gestures.active(s) then
        interrupt(s)
        return true
    end
    if s.tool~="select" then
        local wasIcon=s.tool=="icon"
        cancel(s)
        if iconCatalogNonModal(u) and u._cmlCanvasToolbar and u._cmlCanvasToolbar.popup then
            u._cmlCanvasToolbar.popup:closePanel()
        end
        s.tool="select";s.multi=false;s.cursor=nil
        if wasIcon then s.statusKey="UI_CML_Canvas_IconCancelled" end
        return true
    end
    if s.multi then
        s.multi=false
        return true
    end
    if s.controller:selectionCount()>0 then
        s.controller:clearSelection()
        s.pick=nil;s.vertex=nil
        return true
    end
    return true
end
function Runtime.consumesKey(u,key)
    return input(u)~=nil
end
function Runtime.key(u,key,release)
    local s=input(u);if not s then return false end
    local bar=u._cmlCanvasToolbar
    if not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1)
        and bar and bar.cancelInput and bar:cancelInput() then
        bar.consume=key
        return true
    end
    if draggedSlider(u) then
        if not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
            stopSlider(u);bar.consume=key
        end
        return true
    end
    if not release and s:cancelReload() then return true end
    if s.notePick and not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
        s.notePick,s.statusKey=nil,nil;return true
    end
    if s.stylePick and not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
        s.stylePick,s.stylePickHover,s.stylePickBox=nil,nil,nil
        s.statusKey="UI_CML_CanvasStyles_PickCancelled"
        return true
    end
    if Props.mapActive and Props.mapActive(u) then
        if not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
            Props.mapCancel(u);capture(s,false)
        end
        return true
    end
    if ShareUI.key(u,key,release) or Props.key(u,key,release) or Toolbar.key(u,key,release) then return true end
    local history=History.shortcut(key,release)
    if history then
        if not s.middlePan and not Gestures.pending(s) then s:action(history) end
        return true
    end
    local spaceKey=(Keyboard and Keyboard.KEY_SPACE) or 57
    if key==spaceKey then
        s.spaceHeld=not release
        if release and s.leftPan and (not isMouseButtonDown or not isMouseButtonDown(0)) then
            s.leftPan=nil;capture(s,false)
        end
        return true
    end
    if not release and not s.middlePan and not s.leftPan and not Gestures.active(s) then
        local upKey=(Keyboard and Keyboard.KEY_UP) or 200
        local downKey=(Keyboard and Keyboard.KEY_DOWN) or 208
        local leftKey=(Keyboard and Keyboard.KEY_LEFT) or 203
        local rightKey=(Keyboard and Keyboard.KEY_RIGHT) or 205
        local dx,dy=0,0
        if key==upKey then dy=-1
        elseif key==downKey then dy=1
        elseif key==leftKey then dx=-1
        elseif key==rightKey then dx=1 end
        if dx~=0 or dy~=0 then
            local step=(isShiftKeyDown and isShiftKeyDown()) and 200 or 90
            Pan.step(u.mapAPI,dx*step,dy*step)
            return true
        end
        local delKey=(Keyboard and Keyboard.KEY_DELETE) or 211
        local backKey=(Keyboard and Keyboard.KEY_BACK) or 14
        if key==delKey or key==backKey then
            if s.pen and key==backKey then
                s:action("back")
                return true
            end
            if not s.pen and (s.tool=="select" or s.tool=="marquee") and s.controller:selectionCount()>0
                and Toolbar.triggerDelete then
                Toolbar.triggerDelete(u)
                return true
            end
        end
    end
    if not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
        if Gestures.active(s) then interrupt(s)
        elseif Gestures.pending(s) then cancel(s)
        elseif s.multi or s.tool=="marquee" then s.multi=false;s.tool="select"
        elseif s.controller:selectionCount()>1 then s.controller:clearSelection()
        else Runtime.close(u) end
    end
    return true
end
function Runtime.render(u)
    local s=ensure(u,false);if not s then return false end
    require("CML_MapSources").beforeDraw(u)
    if Runtime.isEditing(u) and (not u._cmlCanvasClose or u._cmlCanvasClose.button~=u.closeBtn) then guardClose(u) end
    if not u._cmlCanvasToolbar then
        if #s.controller.doc.items>0 then Renderer.draw(u,s.controller.doc,{onFailure=u._cmlSourceFailure}) end
        return true
    end
    if paused(u) then stopSlider(u);s:cancelReload();interrupt(s);return false end
    local released=isMouseButtonDown and not isMouseButtonDown(0)
    if released or modal(u) then stopSlider(u) end
    if Props.mapActive and Props.mapActive(u) and (released or Props.mapBlocked(u)) then
        Props.mapCancel(u);capture(s,false)
    end
    if Gestures.active(s) and (released or not gestureInput(s)) then interrupt(s) end
    if s.deferred and modal(u) then s.deferred=nil end
    local wasPanning=s.middlePan
    Pan.update(u,s,draggedSlider(u)~=nil or mapBusy(u),blocked)
    if (wasPanning or s.middlePan) and Gestures.active(s) then
        Gestures.navigate(s,u:getMouseX(),u:getMouseY())
    end
    if s.middlePan then s:cancelReload() end
    Gestures.draw(s)
    if s.stylePick then
        if s.stylePickBox and u.drawRectBorder then
            local box=s.stylePickBox
            u:drawRectBorder(box.x1-3,box.y1-3,box.x2-box.x1+6,box.y2-box.y1+6,1,.2,.85,1)
        end
        local mx=u.getMouseX and u:getMouseX()
        local my=u.getMouseY and u:getMouseY()
        if type(mx)=="number" and type(my)=="number" and not blocked(s,mx,my) and u.drawRect then
            -- Precision crosshair + eyedropper cursor icon at pointer.
            u:drawRect(mx-9,my-1,6,3,.95,.05,.06,.08);u:drawRect(mx+4,my-1,6,3,.95,.05,.06,.08)
            u:drawRect(mx-1,my-9,3,6,.95,.05,.06,.08);u:drawRect(mx-1,my+4,3,6,.95,.05,.06,.08)
            u:drawRect(mx-8,my,5,1,1,1,.92,.52);u:drawRect(mx+4,my,5,1,1,1,.92,.52)
            u:drawRect(mx,my-8,1,5,1,1,.92,.52);u:drawRect(mx,my+4,1,5,1,1,.92,.52)
            local ix,iy=math.max(2,math.min(u.width-20,math.floor(mx+4))),math.max(2,math.min(u.height-20,math.floor(my-20)))
            u:drawRect(ix-2,iy-2,20,20,.88,.08,.1,.14)
            if u.drawRectBorder then u:drawRectBorder(ix-2,iy-2,20,20,.95,.96,.72,.22) end
            if not Assets.drawIcon(u,"eyedropper",ix,iy,16,{r=1,g=.88,b=.42,a=1}) then
                u:drawRect(ix+3,iy+11,4,4,1,1,.88,.42)
                u:drawRect(ix+7,iy+5,5,5,1,1,.88,.42)
            end
            if s.stylePickHover and UIFont and (u.drawTextZoomed or u.drawText) then
                local item=s.stylePickHover
                local ink=Renderer.styleInk(item.style or {},item.kind=="text" or item.kind=="note" or item.kind=="icon")
                local font=UIFont.Small
                local tag=item.kind=="icon" and (item.symbolId or "icon") or (item.text and item.text:gsub("%c"," "):sub(1,14) or item.kind)
                local tw=Layout.measureTextWidth(font,tag)
                local th=Layout.getFontHeight(font)
                local bw,bh=tw+30,math.max(22,th+6)
                local bx=math.max(6,math.min(u.width-bw-6,math.floor(mx+14)))
                local by=math.max(6,math.min(u.height-bh-6,math.floor(my+14)))
                u:drawRect(bx,by,bw,bh,.92,.08,.1,.14)
                if u.drawRectBorder then u:drawRectBorder(bx,by,bw,bh,.85,.2,.85,1) end
                u:drawRect(bx+6,by+math.floor((bh-12)/2),12,12,ink.a or 1,ink.r or 1,ink.g or 1,ink.b or 1)
                if u.drawRectBorder then u:drawRectBorder(bx+5,by+math.floor((bh-12)/2)-1,14,14,.9,1,1,1) end
                if u.drawTextZoomed then u:drawTextZoomed(tag,bx+24,by+math.floor((bh-th)/2),1,.95,.96,.98,1,font)
                else u:drawText(tag,bx+24,by+math.floor((bh-th)/2),.95,.96,.98,1,font) end
            end
        end
    end
    if not s.leftPan and not Gestures.active(s) and not (Props.mapActive and Props.mapActive(u)) then capture(s,false) end
    return true
end
return Runtime
