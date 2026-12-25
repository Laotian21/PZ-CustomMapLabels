local uiText=require("CML_GlyphFallback").translate
-- Map-local controls. The controller owns all document and history changes.
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Assets=require("CML_ThemeAssets")
local Util=require("CML_Packs_UIUtil")
local Layers=require("CML_CanvasLayers")
local History=require("CML_CanvasHistory")
local Annotations=require("CML_CanvasAnnotations")
local Styles=require("CML_CanvasStyles")
local Frame=require("CML_DialogFrame")
local Inline=require("CML_CanvasToolbarControls")
local Menu=require("CML_CanvasToolbarMenu")
local Icons=require("CML_IconCatalogUI")
local Toolbar={}
local skipDeleteConfirm=false
function Toolbar.resetSessionPrefs() skipDeleteConfirm=false end
function Toolbar.isDeleteConfirmSkipped() return skipDeleteConfirm==true end
local popupIcons={add="plus",rename="edit",remove="trash",locate="search",dismiss="check",assign="layers",
    ConfirmWrite="edit",ConfirmNew="plus",copy="copy",Duplicate="copy",Edit="edit",Pick="select",Review="search"}
local families={
    {name="select", "select","marquee"},
    {name="text", "text","note","callout","guideList","bracketNote","verticalShop","number"},
    {name="lines", "line","arrow","polyline"},
    {name="shapes", "rect","square","circle","ellipse","triangle","polygon","regular"},
    {name="freehand", "freehand"},
    {name="eraser", "eraser"},
    {name="icon", "icon"}
}
local function tr(k) return uiText("UI_CML_BoardBar_"..k) end
local function layerName(l) return l.name or (l.nameKey and uiText(l.nameKey)) or l.id end
local function bounds(w,x,y,width,height)
    w:setX(x);w:setY(y);w:setWidth(width);w:setHeight(height)
end
local function line(panel,text,y,limit,x)
    local c=Theme.current().colors.fgPrimary
    local shown=Util.truncateText(UIFont.Small,text,limit or panel.width-16)
    panel:drawText(shown,x or 8,y,c.r,c.g,c.b,1,UIFont.Small)
end
local function swallow() return true end
local function panel(map)
    local p=ISPanel:new(0,0,1,1)
    p:initialise()
    p.buttons={}
    p.onMouseDown,p.onMouseUp,p.onRightMouseDown,p.onRightMouseUp,p.onMouseWheel=swallow,swallow,swallow,swallow,swallow
    Controls.window(p)
    map:addChild(p)
    return p
end
local function clear(p)
    Util.dismissButtonHints(p.buttons)
    for _,b in ipairs(p.buttons) do b._cmlDetached=true;p:removeChild(b) end
    p.buttons={}
end
local panels={noteBridge=true,layers=true,objects=true,arrange=true,more=true,tools=true,styles=true,tutorial=true,
    templates=true,annotations=true,textTypes=true,shapePicker=true}
local iconCatalogLive={iconRecent=true,iconSwatch=true,iconScale=true,iconPerspective=true,undo=true,redo=true,save=true}
local function switchable(p)
    if not p.kind or p.dragging or p.pending then return false end
    if p.entry then
        local text=p.entry.getInternalText and p.entry:getInternalText() or p.entry:getText() or ""
        if p.kind=="layers" then
            local l=Layers.find(p.bar.state.controller.doc,p.layerId)
            return l and text==layerName(l)
        end
        -- A search filter and checked object rows are not pending edits.
        return p.kind=="objects" or (text=="" and (p.count or 0)==0)
    end
    return true
end
local function click(owner,b)
    local bar=owner.bar or owner
    if bar.map._cmlCanvasToolbar~=bar or bar.state.controller.gesture then return end
    if owner~=bar and owner~=bar.popup and not (bar.popup and bar.popup.flyout==owner) then return end
    if owner.dragging or b._cmlDetached or b.enable==false or b.enabled==false then return end
    if b.key=="discard" and b.confirmation~=bar.state.reload then return end
    if bar.state.validateContext and not bar.state:validateContext() then return end
    if owner==bar and bar.slider and bar.slider.dragging then return end
    if owner==bar then bar:commitInput() end
    local form=bar.map._cmlCanvasProps
    if form then
        -- Only a live single-item form can be dismissed this way. Keep new
        -- text, pending batch changes and the color picker in their own flow.
        if owner~=bar or not form.live or form.picker or form.presetDialog or form.dragging or form.mapDrag then return end
        if b.key=="undo" or b.key=="redo" then form:history(b.key)
        elseif b.key=="properties" and form:flushFields() then
            require("CML_CanvasProperties").close(bar.map)
        end
        return
    end
    if bar.state.modal then return end
    if owner==bar and bar.popup then
        if bar.popup.kind=="iconCatalog" and not bar._packMode then
            if bar.popup.dragging or bar.popup.resizing or (bar.popup.flyout and bar.popup.flyout.resizing) then return end
            if b.key=="iconLibrary" then bar.popup:closePanel();return end
            if not iconCatalogLive[b.key] then bar.popup:closePanel() end
        else
            if bar.popup.dropdown then bar.popup:closePanel();return end
            if not switchable(bar.popup) then return end
            local same=bar.popup.kind==b.key
            if not panels[b.key] then return end
            bar.popup:closePanel()
            if same then return end
        end
    end
    owner:dispatch(b.key,b.arg)
end
-- Reserve the dirty indicator even on a clean board so saving cannot
-- move the surrounding buttons or push the last letter under the dot.
local layerMarkerSpace=12
local function button(p,key,title,x,y,w,h,role,arg,enabled)
    local shown=Util.truncateText(UIFont.Small,title,w-14-(key=="layers" and layerMarkerSpace or 0))
    local b=ISButton:new(x,y,w,h,shown,p,click)
    b.key,b.arg=key,arg
    b:initialise();p:addChild(b)
    Util.captionHint(b,shown,title)
    if enabled==false then b:setEnable(false) end
    local icon=p.bar and popupIcons[key]
    if key=="visible" then icon=role=="selected" and "eye" or "eye_off" end
    if key=="locked" then icon=role=="selected" and "unlock" or "lock" end
    if key=="dismiss" and role~="primary" then icon=nil end
    Controls.paint(b,role or "flat",icon and {icon=icon} or nil)
    p.buttons[#p.buttons+1]=b
    return b
end
local function popupBounds(p,w,h)
    local bar=p.bar
    p:setWidth(w);p:setHeight(h)
    Util.placeMapPanel(p,bar.map,bar.fontH,p.moved and p.x or math.floor((bar.map.width-w)/2),p.moved and p.y)
end
local dismiss
local function movable(p,title)
    Util.dismissButtonHints(p.bar.buttons)
    p.popupBounds=popupBounds
    if panels[title] then p.kind=title end
    function p:closePanel() if self.bar.popup==self then dismiss(self.bar) end end
    local map=p.bar.map
    local function header() return math.max(32,p.bar.fontH+12) end
    Util.dragMapPanel(p,map,header,function() return p.bar.popup==p end,title)
    Frame.attachPopup(p,{key="canvas."..title,session=map,space="map",placement="free",
        getTitle=function() return tr(title)..(p.headingExtra or "") end,
        onClose=function() p:closePanel() end,
        getAvoidRects=function()
            local rect=p.bar.avoidRect and p.bar:avoidRect()
            if rect then return {rect} end
        end})
    function p:drawGrip(extra)
        self:checkDrag()
        self.headingExtra=extra
    end
end
local function dispose(map,p)
    Util.dismissButtonHints(p.buttons)
    if p._cmlFrame then Frame.dispose(p,"dismiss") elseif p.releasePopup then p:releasePopup() end
    if p.entry then p.entry:unfocus() end
    p:setVisible(false);map:removeChild(p)
end
dismiss=function(bar)
    if bar.popup and (bar.popup.palette or bar.popup.namedLibrary or bar.popup.kind=="iconCatalog") then bar.popup:closePanel();return end
    if bar.popup then dispose(bar.map,bar.popup);bar.popup=nil end
end
local function wrap(i,n) return ((i-1)%n)+1 end
local function findObjects(p)
    local c=p.bar.state.controller
    p.objects={}
    for _,item in ipairs(c.doc.items) do
        if (item.layerId or "default")==p.layerId then
            p.objects[#p.objects+1]=item
            if c.selectedId==item.id then p.objectIndex=#p.objects end
        end
    end
    p.objectIndex=math.max(1,math.min(p.objectIndex or 1,#p.objects))
end
local function browse(p,layer)
    p.layerId=layer.id;p.objectIndex=1;p.message=nil
    p.entry:unfocus();p.entry:setText(layerName(layer))
    findObjects(p)
end
local function popupAction(p,key,arg)
    local bar=p.bar
    local c=bar.state.controller
    local doc=c.doc
    local l,index=Layers.find(doc,p.layerId)
    if key=="dismiss" then dismiss(bar);return end
    if not l then dismiss(bar);return end
    p.message=nil
    local ok
    local revision=doc.revision
    if key=="browse" then browse(p,doc.layers[wrap(index+arg,#doc.layers)])
    elseif key=="object" then p.objectIndex=wrap(p.objectIndex+arg,#p.objects)
    elseif key=="locate" then
        local item=p.objects[p.objectIndex]
        if item then dismiss(bar);bar.state:action("locate",item.id) end
        return
    elseif key=="use" then ok=c:setActiveLayer(l.id)
    elseif key=="assign" then
        if c:selectionCount()>1 then ok=c:batchEdit({layerId=l.id})
        else ok=c:assignSelectedToLayer(l.id) end
    elseif key=="visible" then ok=c:updateLayer(l.id,{visible=l.visible==false})
    elseif key=="locked" then ok=c:updateLayer(l.id,{locked=not l.locked})
    elseif key=="move" then ok=c:moveLayer(l.id,index+arg)
    elseif key=="remove" then ok=c:removeLayer(l.id)
    elseif key=="rename" or key=="add" then
        local name=p.entry:getText()
        if not name or #name>128 or not name:find("%S") or name:find("%c") then p.message=tr("invalidName");return end
        if key=="rename" then
            if name==layerName(l) then return end
            ok=c:updateLayer(l.id,{name=name})
        else
            -- Reusing a removed layer ID would redirect later source merges.
            local n,id=doc.revision
            repeat n=n+1;id="layer_r"..string.format("%.0f",n) until not Layers.find(doc,id)
            if name==layerName(l) then name=getText("UI_CML_BoardBar_layer").." "..(#doc.layers+1) end
            ok=c:addLayer(id,name)
        end
    end
    if ok==false then p.message=tr("unavailable")
    elseif ok then
        if key=="add" or key=="remove" then browse(p,Layers.find(doc,c.activeLayerId)) end
        findObjects(p)
        if revision~=doc.revision then bar.state:action("changed") end
    end
    if bar.popup==p then p:layout() end
end
local function popupLayout(p)
    clear(p)
    local bar=p.bar
    local map,c=bar.map,bar.state.controller
    local l,index=Layers.find(c.doc,p.layerId)
    if not l then dismiss(bar);return end
    local h=bar.row
    local w=math.min(680,map.width-16)
    local start=Frame.titleHeight(p)+5
    local _,room=Util.canvasPanelRoom(map,bar.fontH)
    local step=math.min(h+4,math.max(bar.fontH+10,math.floor((room-bar.fontH-start-8)/7)))
    h=step-4
    local height=7*step+bar.fontH+start+8
    if height>map.height then
        step=math.floor((map.height-bar.fontH-start-8)/7)
        if step<bar.fontH+6 then dismiss(bar);return end
        h=step-4;height=7*step+bar.fontH+start+8
    end
    popupBounds(p,w,height)
    local inner=w-16
    local function cell(row,col,cols,key,title,role,arg,enabled)
        local size=(inner+4)/cols
        local x=math.floor((col-1)*size)
        local width=math.floor(col*size)-x-4
        button(p,key,title,8+x,start+row*step,width,h,role,arg,enabled)
    end
    local active=c.activeLayerId==l.id
    cell(0,1,3,"browse","<",nil,-1,#c.doc.layers>1)
    cell(0,2,3,"use",index.."/"..#c.doc.layers,active and "selected" or "flat",nil,false)
    cell(0,3,3,"browse",">",nil,1,#c.doc.layers>1)
    cell(6,3,3,"dismiss",tr("done"),"primary")
    bounds(p.entry,8,start+step,inner,h)
    cell(2,1,3,"add",tr("add"),nil,nil,#c.doc.layers<256)
    cell(2,2,3,"rename",tr("rename"))
    cell(2,3,3,"use",tr(active and "active" or "use"),active and "selected" or "primary",nil,not active)
    cell(3,1,3,"visible",tr(l.visible==false and "show" or "hide"),l.visible==false and "selected" or "flat")
    cell(3,2,3,"locked",tr(l.locked and "unlock" or "lock"),l.locked and "selected" or "flat")
    cell(3,3,3,"remove",tr("remove"),"danger",nil,l.id~="default" and not l.locked and #p.objects==0)
    cell(4,1,3,"move",tr("raise"),nil,1,index<#c.doc.layers)
    cell(4,2,3,"move",tr("lower"),nil,-1,index>1)
    local assign=false
    if c:editable(l.id) then
        local checked={}
        for _,item in ipairs(c.doc.items) do
            if c:isSelected(item.id) then
                local source=item.layerId or "default"
                if item.locked or (not checked[source] and not c:editable(source)) then assign=false;break end
                checked[source]=true
                if source~=l.id then assign=true end
            end
        end
    end
    cell(4,3,3,"assign",tr("assign"),nil,nil,assign)
    local count=#p.objects
    cell(5,1,3,"object","<",nil,-1,count>1)
    cell(5,2,3,"locate",tr("locate"),"primary",nil,count>0 and l.visible~=false)
    cell(5,3,3,"object",">",nil,1,count>1)
    p.objectY=start+6*step
    p.statusY=p.objectY+bar.fontH+3
    p.detailWidth=math.floor((inner+4)*2/3)-8
end
local function showLayers(bar)
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    local p=panel(bar.map)
    bar.popup=p;p.bar=bar;p.layout=popupLayout;p.dispatch=popupAction
    movable(p,"layers")
    local entry=ISTextEntryBox:new("",8,8,100,bar.row)
    entry:initialise();entry:instantiate();p:addChild(entry);p.entry=entry
    entry.onOtherKey=function(_,key)
        if bar.popup~=p or key~=((Keyboard and Keyboard.KEY_ESCAPE) or 1) then return end
        -- Text input consumes ESC in Core. No map key release follows.
        dismiss(bar)
    end
    if entry.setMaxTextLength then entry:setMaxTextLength(128) end
    local c=bar.state.controller
    browse(p,Layers.find(c.doc,c.activeLayerId) or c.doc.layers[1])
    p:layout()
    function p:render()
        self:drawGrip()
        local item=self.objects[self.objectIndex]
        local label=tr("empty")
        if item then
            local locked=item.locked or c:layerLocked(item.layerId)
            label=self.objectIndex.."/"..#self.objects.."  "..(locked and (uiText("UI_CML_CanvasObjects_Locked").."  ") or "")
                ..tr(Annotations.tool(item)).."  "..(item.text or item.id):gsub("%c"," ")
        end
        line(self,label,self.objectY,self.detailWidth)
        local l=Layers.find(c.doc,self.layerId)
        line(self,self.message or (l and (tr("layer").."  "..layerName(l)) or ""),self.statusY,self.detailWidth)
    end
end
local gridSteps={1,2,5,10,25,50,100}
local function arrangeLayout(p)
    clear(p)
    local bar,s=p.bar,p.bar.state
    local c,map=s.controller,bar.map
    if p.selection~=c:selectionSet() or p.revision~=c.doc.revision then
        p.selection,p.revision=c:selectionSet(),c.doc.revision
        p.units=c:arrangementUnitCount()
    end
    local n=p.units
    local h,fh=bar.row,bar.fontH
    local maxW,preferred=Util.canvasPanelRoom(map,fh)
    local step,width=h+4,math.min(800,maxW)
    local inner=width-24
    local twoRows=inner<7*Util.calcButtonWidth("100",h,16)+24
    local hint=p.message or tr("arrangeHint")
    local rows=twoRows and 7 or 6
    -- Reserve the same space for hints and errors so successive clicks never
    -- land on a different control when an arrangement is rejected.
    local header=Frame.titleHeight(p)+6
    local height=header+6+rows*step+3*(fh+6)
    local slots=2
    local _,bottom=Util.pauseBand(map,fh)
    local room=map.height-8-(bottom or 0)
    if height>room then slots=1;height=height-fh-6 end
    if height>room and bottom and rows==7 then
        -- Keep the seven numeric grid steps on one line if they fit.
        local cellW=math.floor((inner+4)/7)-4
        if cellW>=Util.measureTextWidth(UIFont.Small,"100")+14 then
            twoRows=false;height=height-step;rows=6
        end
    end
    if height>preferred then
        local trim=math.min(h-fh-6,math.ceil((height-preferred)/rows))
        h,step,height=h-trim,step-trim,height-rows*trim
    end
    if height>map.height-8 then dismiss(bar);return end
    popupBounds(p,width,height)
    local y=header
    p.lines={}
    local function caption(text)
        p.lines[#p.lines+1]={text=text,y=y}
        y=y+fh+6
    end
    local function cell(i,total,key,arg,title,role,enabled)
        local span=(inner+4)/total
        local x=math.floor((i-1)*span)
        button(p,key,title,12+x,y,math.floor(i*span)-x-4,h,role,arg,enabled)
    end
    for _,modes in ipairs({{"left","centerX","right"},{"top","centerY","bottom"},{"distributeX","distributeY"}}) do
        for i,mode in ipairs(modes) do
            cell(i,#modes,"arrange",mode,tr(mode),"flat",n>=(#modes==2 and 3 or 2))
        end
        y=y+step
    end
    local lines=Util.wrapTextLines(UIFont.Small,hint,inner,slots)
    for i=1,slots do caption(lines[i] or "") end
    for i,key in ipairs({"grid","snap"}) do
        local span=(inner+4)/2
        local x,right=12+math.floor((i-1)*span),12+math.floor(i*span)-4
        local width=math.min(76,math.floor(span*.44))
        local label=tr(key)
        p.lines[#p.lines+1]={text=label,x=x,y=y+math.floor((h-fh)/2),limit=right-width-x-6}
        local b=Controls.newToggle(right-width,y,width,h,s[key]==true,p,click,true)
        b.key=key
        Util.captionHint(b,"",label)
        p:addChild(b)
        p.buttons[#p.buttons+1]=b
    end
    y=y+step
    caption(tr("gridStep").."  "..(s.gridStep or 10))
    for i,value in ipairs(gridSteps) do
        if twoRows and i==5 then y=y+step end
        local j=twoRows and i>4 and i-4 or i
        cell(j,twoRows and (i>4 and 3 or 4) or 7,"gridStep",value,tostring(value),
            value==(s.gridStep or 10) and "selected" or "flat")
    end
    y=y+step
    local done=math.min(inner,math.max(math.floor(inner/3),Util.calcButtonWidth(tr("done"),h,24)))
    button(p,"dismiss",tr("done"),width-12-done,y,done,h,"primary")
end
local function showArrange(bar)
    local p=panel(bar.map)
    bar.popup=p;p.bar=bar;p.layout=arrangeLayout
    movable(p,"arrange")
    function p:dispatch(key,arg)
        if key=="dismiss" then dismiss(bar);return end
        local s=bar.state
        local ok
        if key=="arrange" then
            if self.selection~=s.controller:selectionSet() or self.revision~=s.controller.doc.revision then
                self.message=tr("unavailable");self:layout();return
            end
            ok=s:arrangeSelection(arg)
        else ok=s:configureGrid(key,arg) end
        if bar.popup~=self then return end
        self.message=nil
        if not ok then self.message=s.statusKey and uiText(s.statusKey) or tr("unavailable") end
        self:layout()
    end
    function p:render()
        self:drawGrip("  /  "..tr("selectedCount").." "..bar.state.controller:selectionCount())
        for _,l in ipairs(self.lines) do line(self,l.text,l.y,l.limit,l.x) end
    end
    p:layout()
end
local function selected(state)
    local c=state.controller
    if (state.tool=="select" or state.tool=="marquee") and c:selectionCount()>0 then return c:selectionSet() end
end
local function current(bar,t)
    local s=bar.state
    return t and s.controller==t.controller and selected(s)==t.selection and s.tool==t.tool
        and t.revision==s.controller.doc.revision
end
local function confirmDelete(bar,t)
    local p=panel(bar.map)
    bar.popup=p;p.bar=bar;p.skipConfirm=false
    movable(p,"deleteSelected")
    function p:layout()
        clear(self)
        if not current(bar,t) then dismiss(bar);return end
        local w,h=math.min(480,bar.map.width-16),bar.row
        local topY=Frame.titleHeight(self)+bar.fontH+10
        local toggleH=math.max(26,bar.fontH+8)
        local y=topY+toggleH+8
        popupBounds(self,w,y+h+8)
        local mark=self.skipConfirm and "[x] " or "[ ] "
        button(self,"toggleSkipDelete",mark..tr("skipDeleteConfirm"),8,topY,w-16,toggleH,self.skipConfirm and "selected" or "flat")
        local half=math.floor((w-20)/2)
        button(self,"dismiss",uiText("UI_CML_CanvasProps_Cancel"),8,y,half,h)
        button(self,"confirmDelete",tr("confirmDelete"),12+half,y,half,h,"danger")
    end
    function p:render()
        self:drawGrip()
        line(self,tr("selectedCount").." "..t.count,Frame.titleHeight(self)+4)
    end
    function p:dispatch(key)
        if bar.popup~=self then return end
        if key=="toggleSkipDelete" then
            self.skipConfirm=not self.skipConfirm
            self:layout()
            return
        end
        local remember=self.skipConfirm==true
        dismiss(bar)
        if key=="confirmDelete" and current(bar,t) then
            if remember then skipDeleteConfirm=true end
            bar.state:action("deleteSelected",{controller=t.controller,selection=t.selection,
                revision=t.revision,tool=t.tool,confirmed=true})
        end
    end
    p:layout()
end
local function confirmBoardChange(bar,key)
    local s=bar.state
    local reset=key=="resetFonts"
    if reset and s.conflict then return end
    if not reset and (not s.canRestore or not s:canRestore()) then return end
    if not s:beforeLayers() then return end
    local ticket={session=s.session,controller=s.controller,doc=s.controller.doc,revision=s.controller.doc.revision,
        generation=s.session.generation}
    local confirm=reset and "confirmFonts" or "confirmRestore"
    if reset then ticket.count=s.controller:fontResetCount() end
    local p=panel(bar.map)
    bar.popup=p;p.bar=bar
    movable(p,key)
    function p:layout()
        clear(self)
        local w=math.min(600,bar.map.width-24)
        local text=reset and uiText("UI_CML_BoardBar_resetFontsWarning",tostring(ticket.count)) or tr("restoreWarning")
        self.lines=Util.wrapTextLines(UIFont.Small,text,w-28,8)
        local y=Frame.titleHeight(self)+(bar.fontH+4)*#self.lines+16
        popupBounds(self,w,y+bar.row+10)
        local half=math.floor((w-20)/2)
        button(self,"dismiss",uiText("UI_CML_CanvasProps_Cancel"),8,y,half,bar.row)
        button(self,confirm,tr(confirm),12+half,y,half,bar.row,reset and "primary" or "danger",nil,ticket.count~=0)
    end
    function p:render()
        self:drawGrip()
        for i,v in ipairs(self.lines) do line(self,v,Frame.titleHeight(self)+6+(i-1)*(bar.fontH+4)) end
    end
    function p:dispatch(key)
        if bar.popup~=self then return end
        dismiss(bar)
        if key==confirm then s:action(reset and "resetFonts" or "restoreV1",ticket) end
    end
    p:layout()
end
local function confirmDiscardPack(bar)
    local s=bar.state
    if not s or not s.packSession then return end
    if not s.dirty and not s.packSession.dirty then
        s:action("discardPack",true)
        return
    end
    if not s:beforeLayers() then return end
    local p=panel(bar.map)
    bar.popup=p;p.bar=bar
    movable(p,"discardPack")
    function p:layout()
        clear(self)
        local w=math.min(540,bar.map.width-24)
        self.lines=Util.wrapTextLines(UIFont.Small,tr("discardPackWarning"),w-28,6)
        local y=Frame.titleHeight(self)+(bar.fontH+4)*#self.lines+16
        popupBounds(self,w,y+bar.row+10)
        local half=math.floor((w-20)/2)
        button(self,"dismiss",uiText("UI_CML_CanvasProps_Cancel"),8,y,half,bar.row)
        button(self,"confirmDiscardPack",tr("confirmDiscardPack"),12+half,y,half,bar.row,"danger")
    end
    function p:render()
        self:drawGrip()
        for i,v in ipairs(self.lines) do line(self,v,Frame.titleHeight(self)+6+(i-1)*(bar.fontH+4)) end
    end
    function p:dispatch(key)
        if bar.popup~=self then return end
        dismiss(bar)
        if key=="confirmDiscardPack" then s:action("discardPack",true) end
    end
    p:layout()
end
local glyphs={freehand="pencil",properties="edit",deleteSelected="trash",tutorial="help",region="marquee",
    share="export",finish="check",lockItems="lock",duplicateSelection="copy",stylePick="eyedropper",discardPack="close",clearTemplate="refresh"}
for _,key in ipairs({"styles","smartSnap","guides","measure","multi","objects","arrange","clearSelection",
    "cycle","group","ungroup","back","closePath","save","undo","redo","more","close","tools","whole","selectedOnly","layers"}) do glyphs[key]=key end
for _,family in ipairs(families) do
    for _,key in ipairs(family) do glyphs[key]=glyphs[key] or key end
end
local function command(key,title,arg,role)
    return {key=key,title=title or tr(key),arg=arg,role=role or "flat",glyph=glyphs[key]}
end
local function captionWidth(d,h)
    d.glyphSize=nil
    if d.iconWidth and not d.menu then return d.iconWidth end
    if d.ink and not d.menu then return h end
    if d.key=="templates" or d.key=="annotations" or d.key=="textTypes" or d.key=="shapePicker" then return Util.calcButtonWidth(d.title,h,32) end
    if d.icon then return h end
    local textWidth=Util.measureTextWidth(UIFont.Small,d.title)+(d.key=="layers" and layerMarkerSpace or 0)
    -- Reserve a known glyph even while its texture is queued.
    if d.glyph and not Theme.isClassic() and getTexture then
        d.glyphSize=16
        return math.max(h,textWidth+44)
    end
    return math.max(h,textWidth+20)
end
local function commands(bar,selection)
    local s=bar.state
    local active,groups,list=nil,{},{}
    for _,family in ipairs(families) do
        for _,key in ipairs(family) do
            if s.tool==key then active=family;bar.memory[family.name]=key end
        end
        local choice=bar.memory[family.name] or family[1]
        groups[#groups+1]=command(choice,tr(family.name),nil,active==family and "selected" or "flat")
    end
    local function add(key,title,arg,role)
        list[#list+1]=command(key,title,arg,role)
    end
    local extra={}
    local function overflow(key,arg,role) extra[#extra+1]=command(key,nil,arg,role) end
    if active==families[1] then
        add("select",tr("pointSelect"),nil,s.tool=="select" and "selected" or "flat")
        add("marquee",nil,nil,s.tool=="marquee" and "selected" or "flat")
        add("noteBridge");add("properties",tr("editShort"));add("objects");overflow("arrange")
        if selection then
            local c=s.controller
            add("lockItems")
            add("deleteSelected",tr("deleteShort").." ("..c:selectionCount()..")",
                {controller=c,selection=selection,revision=c.doc.revision,tool=s.tool,count=c:selectionCount()},"danger")
            overflow("clearSelection");overflow("group");overflow("ungroup")
        end
        overflow("multi",nil,s.multi and "selected" or "flat");overflow("cycle")
        if s.tool=="select" then overflow("back") end
    else
        if s.tool=="polyline" or s.tool=="polygon" then
            add("vertices",tr("vertices").." "..bar.vertices)
            add("finish",nil,nil,"primary")
            if s.tool=="polyline" then add("closePath") end
            add("back")
        elseif s.tool=="eraser" then
            if not s.standardOnly then
                add("whole",tr(s.whole and "whole" or "partial"),nil,s.whole and "selected" or "flat")
            end
            add("selectedOnly",tr(s.selectedOnly and "selectedOnly" or "all"),nil,s.selectedOnly and "selected" or "flat")
            extra[#extra+1]=command("radius",tr("eraserRadius").." -",-1)
            extra[#extra+1]=command("radius",tr("eraserRadius").." +",1)
        elseif s.tool=="freehand" then
            add("pencilColor");list[#list].ink=true
            add("styles")
        end
        if active==families[2] then
            add("text",nil,nil,s.tool=="text" and "selected" or "flat")
            add("note",nil,nil,s.tool=="note" and "selected" or "flat")
            local extTitle,extSelected=tr("annotations"),false
            for i=3,#active do
                if active[i]==s.tool then extTitle,extSelected=tr(s.tool),true;break end
            end
            add("annotations",Util.truncateText(UIFont.Small,extTitle,math.max(80,math.min(190,bar.map.width*.22))),nil,extSelected and "selected" or "flat")
            local tplTitle=(s.namedPreset and s.namedPresetName) or tr("templates")
            add("templates",Util.truncateText(UIFont.Small,tplTitle,math.max(70,math.min(190,bar.map.width*.22))),nil,s.namedPreset and "selected" or "flat")
            add("nextTextColor");list[#list].ink=true
            add("nextTextSize",Styles.quick(s,"nextTextSize").." px")
            add("stylePick",nil,nil,s.stylePick and "selected" or "flat")
            if s.tool~="number" then add("newDraft") end
        elseif active==families[4] then
            local picker=command("shapePicker",tr(s.tool),nil,"selected")
            table.insert(list,1,picker)
            local fill=Styles.quick(s,"shapeFill")
            add("shapeFill",tr("shapeFill").." "..tr(fill and "on" or "off"),nil,fill and "selected" or "flat")
            for _,k in ipairs({"shapeFillColor","shapeStrokeColor"}) do add(k);list[#list].ink=true end
            add("shapeWidth",tr("shapeWidth").." "..Styles.quick(s,"shapeWidth").." px")
        elseif active==families[7] then
            Icons.commands(bar,list,command)
        elseif active and #active>1 then
            for _,key in ipairs(active) do add(key,nil,nil,key==s.tool and "selected" or "flat") end
        end
        if s.tool=="freehand" or s.tool=="eraser" or s.tool=="icon" or active==families[2] then overflow("properties")
        else add("properties",tr("editShort")) end
        overflow("arrange")
        overflow("multi",nil,s.multi and "selected" or "flat")
        overflow("cycle")
        if s.controller:selectionCount()>0 then overflow("group");overflow("ungroup") end
    end
    if s.controller:selectionCount()>0 then
        overflow("duplicateSelection",{controller=s.controller,selection=s.controller:selectionSet(),revision=s.controller.doc.revision})
    end
    return groups,list,extra
end
local function drawButton(p,d,x,y,w,h)
    local title=d.title
    if d.icon and Util.measureTextWidth(UIFont.Small,title)>w-14 then
        title=Util.splitChars(title)[1] or ""
    end
    local state=(p.bar and p.bar.state) or p.state
    local restricted=d.key=="lines" or d.key=="shapes" or d.key=="shapePicker" or d.key=="annotations"
        or d.key=="line" or d.key=="arrow" or d.key=="polyline" or d.key=="polygon"
        or d.key=="rect" or d.key=="square" or d.key=="circle" or d.key=="ellipse"
        or d.key=="triangle" or d.key=="regular" or d.key=="freehand"
    local allowed=not (state and state.standardOnly and restricted)
    local b=button(p,d.key,d.ink and not p.bar and "" or title,x,y,w,h,d.role,d.arg,d.enabled~=false and allowed and d.key~="vertices")
    if d.preview and not p.bar then Icons.preview(p,b,d) end
    if (d.key=="templates" or d.key=="annotations" or d.key=="textTypes" or d.key=="shapePicker" or d.key=="iconLibrary") and not p.bar then
        local render=b.render
        function b:render()
            if render then render(self) end
            if self.drawRect then
                local fg=Controls.iconColor(self)
                local x,y=self.width-9,math.floor(self.height/2)-1
                for i=0,2 do self:drawRect(x+i,y+i,5-i*2,1,1,fg.r,fg.g,fg.b) end
            end
        end
    end
    if d.ink and not p.bar then
        Inline.paintColor(p,b,d.key,title)
    elseif d.key=="eraser" or d.key=="whole" then
        Util.captionHint(b,"",title.." / "..tr("eraseKeys"))
    elseif d.key=="shapePicker" or d.key=="rect" or d.key=="ellipse" then
        Util.captionHint(b,"",title.." / "..tr("shapeShift"))
    end
    if not p.bar and not Theme.isClassic() then b._cmlSelectedInset=2 end
    if d.key=="layers" then
        b._cmlPill=true;p.layerButton=b
        local prepare=b.prerender
        function b:prerender()
            prepare(self)
            if p.state.dirty and self.drawRect then
                local x,y=self.width-13,math.floor(self.height/2)-3
                self:drawRect(x+1,y,4,6,1,1,.64,.12)
                self:drawRect(x,y+1,6,4,1,1,.64,.12)
            end
        end
    end
    if d.key=="save" then p.saveButton=b end
    local history=d.key=="undo" or d.key=="redo"
    if history then
        if not p.bar then p.history[d.key]=b end
        History.enable(b,History.available((p.bar or p).state.controller,d.key))
        Util.captionHint(b,"",uiText("UI_CML_CanvasProps_"..d.key.."Hint"))
    end
    if d.icon and b.render and not Theme.isClassic() then
        local renderText=b.render
        if not history then Util.captionHint(b,"",d.title) end
        function b:render()
            local size=16
            if not Assets.drawIcon(self,d.glyph or d.key,math.floor((w-size)/2),math.floor((h-size)/2),size,Controls.iconColor(self)) then
                renderText(self)
            end
        end
    elseif d.glyphSize and b.render and not Theme.isClassic() then
        local size=d.glyphSize
        local textWidth=Util.measureTextWidth(UIFont.Small,d.title)
        local contentWidth=w-(d.key=="layers" and layerMarkerSpace or 0)
        local start=math.floor((contentWidth-textWidth-size-8)/2)
        if start<10 then return end
        local renderText=b.render
        local yText=math.floor((h-Util.getFontHeight(UIFont.Small))/2)
        -- The engine centres the title even when an image is set. Centre
        -- the pair ourselves, then fall back to the native title on a miss.
        function b:render()
            local c=Controls.iconColor(self)
            if Assets.drawIcon(self,d.glyph,start,math.floor((h-size)/2),size,c) then
                self._cmlCaptionX=start+size+8
                self:drawText(d.title,self._cmlCaptionX,yText,c.r,c.g,c.b,c.a or 1,UIFont.Small)
                self._cmlCaptionX=nil
            else renderText(self) end
        end
    end
end
local menuApi={panel=panel,button=button,drawButton=drawButton,captionWidth=captionWidth,
    clear=clear,bounds=bounds,dispose=dispose,dismiss=dismiss}
local function showMenu(bar,key) Menu.open(bar,key,menuApi) end
local function now() return getTimestampMs and getTimestampMs() or 0 end
local function layout(bar)
    local map,state=bar.map,bar.state
    if bar.tool~=state.tool then Inline.release(bar) end
    clear(bar)
    local fontH=Util.getFontHeight(UIFont.Small)
    local h=math.max(28,fontH+8,Theme.density().controlHeight-2)
    local pad,gap=3,4
    local rowH=h+2*pad
    local inner=map.width-16-2*pad
    bar.row,bar.fontH,bar.mapW,bar.mapH,bar.theme=math.max(32,fontH+12),fontH,map.width,map.height,Theme.revision()
    bar.fontRevision=Util.fontRevision()
    bar.tool,bar.whole,bar.selectedOnly=state.tool,state.whole,state.selectedOnly
    bar.iconSymbolId,bar.iconScale,bar.iconPerspective=state.iconSymbolId,state.iconScale,state.iconPerspective
    bar.drawSample,bar.multi,bar.namedPresetName=state.drawSample,state.multi,state.namedPresetName
    bar.stylePick=state.stylePick~=nil
    bar.conflict,bar.reload=state.conflict,state.reload
    bar.vertices=state.pen and #state.pen.points or 0
    bar.layerId,bar.docRevision=state.controller.activeLayerId,state.controller.doc.revision
    local saved="UI_CML_Canvas_Saved"
    local saveStatus=state.saveStatusKey
    if state.saveAttempt~=bar.saveAttempt or saveStatus~=bar.saveStatusKey
        or (state.statusKey==saved and state.statusKey~=bar.statusKey) then
        bar.savedUntil=(saveStatus==saved or state.statusKey==saved) and now()+1800 or nil
    end
    bar.statusKey,bar.saveAttempt,bar.saveStatusKey=state.statusKey,state.saveAttempt,saveStatus
    if bar.savedUntil and now()>=bar.savedUntil then bar.savedUntil=nil end
    local status=state.statusKey
    if saveStatus and saveStatus~=saved then status=saveStatus end
    if not status and bar.savedUntil then status=saved end
    if status==saved and not bar.savedUntil then status=nil end
    if state.conflict then status="UI_CML_Canvas_Conflict" end
    if not status and state.session and state.session.previousBoard and state.session.generation==0 and not state.dirty then
        status="UI_CML_Canvas_PreviousBoard"
    end
    local top,bottom=Util.pauseBand(map,fontH)
    bar.paused=top~=nil
    local barY=8
    if top and barY+2*rowH+6>top then barY=bottom end
    local selection=selected(state)
    bar.selection,bar.selectionRevision=selection,selection and state.controller.doc.revision
    local groups,context,extra=commands(bar,selection)
    local icons=not Theme.isClassic() and Theme.getCanvasIconMode()
    local function measure(d)
        -- Keep the compact hit box fixed even while the icon loads.
        d.icon=icons and d.glyph and d.key~="layers" and d.key~="deleteSelected" and d.key~="tools"
            and not (status and d.key=="save") or nil
        d.w=captionWidth(d,h)
        return d.w
    end
    local function total(row)
        local width=-gap
        for _,d in ipairs(row) do width=width+measure(d)+gap end
        return math.max(0,width)
    end
    bar.tools,bar.more,bar.history={},{},{}
    local layer=Layers.find(state.controller.doc,bar.layerId)
    local layerTitle=layer and layerName(layer) or tr("layers")
    local layerCmd=command("layers",Util.truncateText(UIFont.Small,layerTitle,math.max(60,math.min(180,inner*.2))),nil,"selected")
    local save=command("save",status and uiText(status) or tr("save"),nil,status and status~=saved and "danger" or "primary")
    if status then save.glyph=nil end
    local undo,redo,more,close=command("undo"),command("redo"),command("more"),command("close")
    local main={}
    for _,d in ipairs(groups) do main[#main+1]=d end
    for _,d in ipairs({layerCmd,undo,redo,more,save,close}) do main[#main+1]=d end
    local primary=total(main)
    if map.width<=800 or primary>inner then
        bar.tools=groups
        -- The compact tools menu is the narrow-screen form of the desktop
        -- annotation dropdown. Keep every built-in annotation reachable in
        -- one level when the toolbar has collapsed to a single capsule.
        for i=2,#families[2] do bar.tools[#bar.tools+1]=command(families[2][i]) end
        local tools=command("tools",tr(state.tool))
        main={tools,layerCmd,undo,redo,more,save,close}
        primary=total(main)
        if primary>inner then
            bar.more={undo,redo}
            main={tools,layerCmd,more,save,close}
            primary=total(main)
        end
    end
    if primary>inner then
        -- Cap long captions first, preserving short translated buttons.
        local cap=math.floor((inner+gap)/#main)-gap
        primary=-gap
        for _,d in ipairs(main) do d.w=math.min(d.w,cap);primary=primary+d.w+gap end
    end
    local kind=state.tool=="freehand" and "pencil" or state.tool=="eraser" and "eraser" or state.tool=="regular" and "polygon"
    local inlineW=kind and Inline.width(bar,kind,false) or 0
    local need=total(context)
    -- Narrow auto-collapse (Scheme 2): when the desktop text sub-bar exceeds
    -- available width (e.g. 800x600 large font), merge [Text] [Note] [Extended]
    -- into one [Text Types] dropdown while keeping templates/color/size/pipette.
    if #context>=3 and context[1].key=="text" and context[2].key=="note" and context[3].key=="annotations"
        and (map.width<=800 or need>inner) then
        local collapsed={command("textTypes",Util.truncateText(UIFont.Small,tr(state.tool),math.max(76,math.min(180,inner*.34))),nil,"selected")}
        for i=4,#context do collapsed[#collapsed+1]=context[i] end
        context=collapsed
        need=total(context)
    end
    if kind and inlineW+gap+need>inner then inlineW=Inline.width(bar,kind,true) end
    inlineW=math.min(inner,inlineW)
    local visible,secondary={},inlineW
    local delete=context[#context]
    local reserve=delete and delete.key=="deleteSelected" and math.min(inner,delete.w)+12 or 0
    if state.conflict then
        secondary=inner
    else
        for _,d in ipairs(context) do
            local danger=d.key=="deleteSelected"
            local spacing=secondary==0 and 0 or (danger and 12 or gap)
            d.w=math.min(inner,d.w)
            if secondary+spacing+d.w<=inner-(danger and 0 or reserve) then
                d.offset=secondary+spacing;secondary=d.offset+d.w;visible[#visible+1]=d
            else d.icon=nil;bar.more[#bar.more+1]=d end
        end
    end
    for _,d in ipairs(extra) do bar.more[#bar.more+1]=d end
    bar.assistStart=#bar.more+1
    bar.more[#bar.more+1]=command("styles")
    if not Theme.isClassic() then bar.more[#bar.more+1]=command("iconMode",tr("iconMode").."  "..tr(icons and "on" or "off")) end
    for _,key in ipairs({"smartSnap","guides","measure"}) do
        local title=tr(key).."  "..tr(state[key] and "on" or "off")
        bar.more[#bar.more+1]=command(key,title,nil,state[key] and "selected" or "flat")
    end
    bar.fileStart=#bar.more+1
    for _,key in ipairs({"region","share","import","tutorial","overview","importNative","restoreNative"}) do bar.more[#bar.more+1]=command(key) end
    if not state.conflict then bar.more[#bar.more+1]=command("resetFonts") end
    if state.canRestore and state:canRestore() then bar.more[#bar.more+1]=command("restoreV1") end
    if state.packSession and state.standardOnly then
        bar.more[#bar.more+1]=command("upgradePack",tr("upgradePack"),nil,"primary")
    end
    if state.packSession then
        bar.more[#bar.more+1]=command("discardPack",tr("discardPack"),nil,"danger")
    end
    local w=math.max(primary,secondary)+2*pad
    bounds(bar,math.floor((map.width-w)/2),barY,w,2*rowH+6)
    local function rect(width,y)
        width=width+2*pad
        return {x=math.floor((map.width-width)/2)-bar.x,y=y,width=width,height=rowH}
    end
    bar.primaryRect,bar.secondaryRect=rect(primary,0),rect(secondary,rowH+6)
    local x=bar.primaryRect.x+pad
    for _,d in ipairs(main) do
        drawButton(bar,d,x,pad,d.w,h);x=x+d.w+gap
    end
    Util.captionHint(bar.layerButton,"",tr("layers").." / "..layerTitle)
    if status then Util.captionHint(bar.saveButton,"",tr("save").." / "..uiText(status)) end
    local y=bar.secondaryRect.y+pad
    x=bar.secondaryRect.x+pad
    if state.conflict then
        Inline.release(bar)
        local half=math.floor((inner-gap)/2)
        local key=state.reload and "discard" or "reload"
        local action=button(bar,key,tr(key),state.reload and x or x+half+gap,y,half,h,state.reload and "danger" or "primary")
        action.confirmation=state.reload
        button(bar,"share",tr("share"),state.reload and x+half+gap or x,y,half,h)
    else
        if kind then Inline.add(bar,kind,x,y,inlineW,h) end
        for _,d in ipairs(visible) do drawButton(bar,d,x+d.offset,y,d.w,h) end
    end
    if bar.popup then bar.popup:layout() end
end
local function dispatch(bar,key,arg)
    bar.state.notePick=nil
    if key=="templates" or key=="annotations" or key=="textTypes" or key=="shapePicker" then
        local s=bar.state
        local items={}
        if key=="templates" then
            local kind=s.tool=="icon" and "icon" or "text"
            if s.namedPreset or s.drawSample then
                items[#items+1]=command("clearTemplate",tr("clearTemplate"),nil,"flat")
            end
            local named=Styles.namedList and Styles.namedList(kind) or {}
            if #named==0 then
                local empty=command("emptyTemplates",tr("emptyTemplates"),nil,"flat")
                empty.enabled=false
                items[#items+1]=empty
            else
                for _,v in ipairs(named) do
                    items[#items+1]=command("namedPreset",v.name,v.id,s.namedPreset==v.id and "selected" or "flat")
                end
            end
            items[#items+1]=command("saveTemplate")
            items[#items+1]=command("manageTemplates")
        elseif key=="annotations" or key=="textTypes" then
            local family=families[2]
            local first=key=="annotations" and 3 or 1
            for i=first,#family do
                local k=family[i]
                items[#items+1]=command(k,nil,nil,k==s.tool and "selected" or "flat")
            end
        else
            local family=families[4]
            for i=1,#family do
                local k=family[i]
                items[#items+1]=command(k,nil,nil,k==s.tool and "selected" or "flat")
            end
        end
        bar[key]=items
        showMenu(bar,key)
        return
    end
    if key=="manageTemplates" then
        if bar.state.beforeLayers and bar.state:beforeLayers()==false then return end
        local s=bar.state
        local current=s.tool=="icon" and (Styles.currentIcon and Styles.currentIcon(s)) or Styles.currentText(s)
        local source=s.styleSample or Styles.sample(s.controller) or current or s.drawSample
        local ok,reason=require("CML_CanvasPresetUI").open(bar,source,false)
        if not ok and reason then s.statusKey=reason end
        return
    end
    if key=="saveTemplate" then
        local ok,reason=Styles.saveTemplate(bar)
        if not ok and reason then bar.state.statusKey=reason end
        return
    end
    if key=="iconLibrary" or key=="iconSymbol" then
        Icons.open(bar,layout)
        return
    end
    if key=="vanillaSymbols" then
        local map=bar.map
        if map.symbolsUI and map.symbolsUI.setCurrentTool then pcall(function() map.symbolsUI:setCurrentTool(nil) end) end
        -- Close CML first, then leave the native symbols pane available for the next click.
        require("CML_CanvasRuntime").close(map)
        if map.symbolsUI and map.symbolsUI.setVisible then map.symbolsUI:setVisible(true) end
        return
    end
    if key=="overview" then
        require("CML_UnifiedMarkersUI").open(bar)
        return
    end
    if key=="importNative" then
        require("CML_NativeImportUI").open(bar)
        return
    end
    if key=="restoreNative" then
        require("CML_NativeImportUI").openRestore(bar)
        return
    end
    if key=="iconColor" or key=="nextTextColor" or key=="pencilColor" or key=="shapeFillColor" or key=="shapeStrokeColor" then
        Inline.openColor(bar,key,layout)
        return
    end
    if key=="shapeWidth" or key=="nextTextSize" then
        local values=key=="shapeWidth" and {1.5,2.5,4,6,8} or {14,16,18,22,28}
        local current=Styles.quick(bar.state,key)
        arg=values[1]
        for _,v in ipairs(values) do if v>current then arg=v;break end end
    end
    if key=="noteBridge" then
        if not bar.state:beforeLayers() then return end
        require("CML_NoteBridgeUI").open(bar);return
    end
    if key=="restoreV1" or key=="resetFonts" then confirmBoardChange(bar,key);return end
    if key=="discardPack" then confirmDiscardPack(bar);return end
    if key=="tutorial" then
        if bar.state.beforeLayers and bar.state:beforeLayers()==false then return end
        require("CML_CanvasTutorial").open(bar);return
    end
    if key=="styles" then
        if bar.state.beforeLayers and bar.state:beforeLayers()==false then return end
        Styles.open(bar);return
    end
    if key=="stylePick" then
        if bar.state.beforeLayers and bar.state:beforeLayers()==false then return end
        Styles.startMapPick(bar,false)
        if bar.map._cmlCanvasToolbar==bar then layout(bar) end
        return
    end
    if key=="deleteSelected" then
        if bar.popup or bar.state.middlePan or not current(bar,arg) then return end
        if arg.count>1 and not skipDeleteConfirm then
            if bar.state:beforeLayers() then confirmDelete(bar,arg) end
            return
        end
        arg.confirmed=true
    end
    if key=="arrange" then
        if bar.state.beforeLayers and bar.state:beforeLayers()==false then return end
        showArrange(bar);return
    end
    if key=="objects" then
        if bar.state.beforeLayers and bar.state:beforeLayers()==false then return end
        require("CML_CanvasObjects").open(bar);return
    end
    if key=="iconMode" then
        Theme.setCanvasIconMode(not Theme.getCanvasIconMode());layout(bar);return
    end
    if key=="quickColor" then key="pencilColor" end
    if key=="iconSwatch" then key="iconColor" end
    if key=="layers" or key=="manageLayers" or key=="activeLayer" then
        if bar.state.beforeLayers and bar.state:beforeLayers()==false then return end
        if key=="manageLayers" then showLayers(bar)
        elseif key=="activeLayer" then
            bar.state.controller:setActiveLayer(arg);layout(bar)
        else
            local c=bar.state.controller
            bar.layers={command("manageLayers")}
            for _,layer in ipairs(c.doc.layers) do
                bar.layers[#bar.layers+1]=command("activeLayer",layerName(layer),layer.id,
                    c.activeLayerId==layer.id and "selected" or "flat")
            end
            showMenu(bar,key)
        end
        return
    end
    if key=="more" or key=="tools" then
        if bar.state.cancelReload then bar.state:cancelReload() end
        layout(bar)
        showMenu(bar,key)
        return
    end
    local applied=bar.state:action(key,arg)
    if (key=="pencilColor" or key=="iconColor") and applied then require("CML_Palette").remember(arg) end
    if bar.map._cmlCanvasToolbar==bar then layout(bar) end
end
-- Use the same focus, drag, dismissal and stale-button guards as layer tools.
function Toolbar.notePanel(bar)
    local p=panel(bar.map)
    bar.popup=p;p.bar=bar
    movable(p,"noteBridge")
    p.clearButtons,p.addButton=clear,button
    return p
end
-- Read the live map-local bounds without re-entering popup layout.
local function avoidRect(bar)
    local map=bar.map
    if map._cmlCanvasToolbar~=bar or bar.visible==false or (bar.isVisible and not bar:isVisible()) then return nil end
    local x,y=math.max(0,bar.x),math.max(0,bar.y)
    local right,bottom=math.min(map.width,bar.x+bar.width),math.min(map.height,bar.y+bar.height)
    if right<=x or bottom<=y then return nil end
    return {x=x,y=y,w=right-x,h=bottom-y}
end
function Toolbar.avoidRect(map)
    local bar=map and map._cmlCanvasToolbar
    if bar then return avoidRect(bar) end
end
function Toolbar.open(map,state)
    Toolbar.close(map)
    if not ISPanel then require("ISUI/ISPanel") end
    if not ISButton then require("ISUI/ISButton") end
    local bar=panel(map)
    map._cmlCanvasToolbar=bar
    bar.map,bar.state,bar.memory,bar.dispatch=map,state,{},dispatch
    bar.standardOnly=state.standardOnly==true
    bar.avoidRect=avoidRect
    bar.makeMovable,bar.addButton=movable,button
    bar.commitInput,bar.cancelInput=Inline.commitInput,Inline.cancelInput
    function bar:hitRects()
        if not self:avoidRect() then return {} end
        local rects={self.primaryRect,self.secondaryRect}
        local p=self.popup
        if p and p.visible~=false and (not p.isVisible or p:isVisible()) then
            rects[3]={x=p.x-self.x,y=p.y-self.y,width=p.width,height=p.height}
            local f=p.flyout
            if f and f.visible~=false and (not f.isVisible or f:isVisible()) then rects[4]={x=f.x-self.x,y=f.y-self.y,width=f.width,height=f.height} end
        end
        return rects
    end
    local function hit(self,x,y)
        return Toolbar.contains(map,self.x+x,self.y+y)
    end
    bar.onMouseDown,bar.onMouseUp,bar.onRightMouseDown,bar.onRightMouseUp=hit,hit,hit,hit
    function bar:onMouseWheel()
        return self.getMouseX and hit(self,self:getMouseX(),self:getMouseY()) or false
    end
    bar.background,bar.border=false,false
    function bar:prerender()
        local c=Theme.current().colors
        for _,r in ipairs({self.primaryRect,self.secondaryRect}) do
            if Theme.isClassic() then self:drawRect(r.x,r.y,r.width,r.height,.94,.06,.06,.06)
            else
                local patch="media/ui/cml/widgets/pill_track_b42_9patch.png"
                Assets.drawNinePatch(self,patch,r.x,r.y,r.width,r.height,c.content3)
                Assets.drawNinePatch(self,patch,r.x+1,r.y+1,r.width-2,r.height-2,c.content2)
            end
        end
    end
    layout(bar)
    function bar:render()
        local s=self.state
        local selection=selected(s)
        local fontReady=self.fontRevision~=Util.fontRevision() and not (self.slider and self.slider.dragging)
            and not (self.popup and (self.popup.dragging or self.popup.pending))
        if fontReady or self.paused~=Util.pauseVisible() or self.mapW~=map.width or self.mapH~=map.height or self.theme~=Theme.revision() or self.fontH~=Util.getFontHeight(UIFont.Small)
            or self.selection~=selection or (selection and self.selectionRevision~=s.controller.doc.revision)
            or self.tool~=s.tool or self.whole~=s.whole or self.selectedOnly~=s.selectedOnly or self.multi~=s.multi
            or self.iconSymbolId~=s.iconSymbolId or self.iconScale~=s.iconScale or self.iconPerspective~=s.iconPerspective
            or self.drawSample~=s.drawSample or self.namedPresetName~=s.namedPresetName or self.stylePick~=(s.stylePick~=nil) or self.conflict~=s.conflict or self.reload~=s.reload
            or self.vertices~=(s.pen and #s.pen.points or 0) or self.layerId~=s.controller.activeLayerId
            or self.docRevision~=s.controller.doc.revision or self.statusKey~=s.statusKey
            or self.saveAttempt~=s.saveAttempt or self.saveStatusKey~=s.saveStatusKey
            or (self.savedUntil and now()>=self.savedUntil) then layout(self) end
        for key,b in pairs(self.history) do History.enable(b,History.available(s.controller,key)) end
    end
    return bar
end
function Toolbar.close(map)
    local bar=map._cmlCanvasToolbar
    if not bar then return end
    Inline.release(bar);dismiss(bar);dispose(map,bar);map._cmlCanvasToolbar=nil
end

-- P3.25b restricted toolbar. This is deliberately separate from the full
-- canvas document toolbar because pack drafts are backed by B42 native symbols.
local function packBannerBounds(map)
    local b=map and map._cmlEditBanner
    if not b then return 8,0,nil,nil end
    local y=b.getY and b:getY() or b.y or 0
    local h=b.getHeight and b:getHeight() or b.height or 0
    local x=b.getX and b:getX() or b.x
    local w=b.getWidth and b:getWidth() or b.width
    return y,h,x,w
end
local function packEditable(state)
    if not state or state.recovery then return false end
    if state.ui and state.ui._cmlPackDiffReview then return false end
    if type(state.canEdit)=="function" then
        local ok,value=pcall(state.canEdit,state)
        if ok then return value~=false end
    end
    return true
end
function Toolbar.triggerDelete(map)
    local bar=map and map._cmlCanvasToolbar
    if not bar or bar.popup or bar.state.middlePan or bar.state.controller.gesture then return false end
    local s=bar.state
    local sel=selected(s)
    if not sel then return false end
    local c=s.controller
    local ticket={controller=c,selection=sel,revision=c.doc.revision,tool=s.tool,count=c:selectionCount()}
    if ticket.count>1 and not skipDeleteConfirm then
        if s:beforeLayers() then confirmDelete(bar,ticket) end
        return true
    end
    ticket.confirmed=true
    local ok=s:action("deleteSelected",ticket)
    if map._cmlCanvasToolbar==bar then layout(bar) end
    return ok
end
function Toolbar.outsideDown(map,x,y)
    local bar=map._cmlCanvasToolbar
    local p=bar and bar.popup
    if not p or not p.dropdown then return false end
    if x and y and x>=p.x and y>=p.y and x<p.x+p.width and y<p.y+p.height then return false end
    local f=p.flyout
    if x and y and f and x>=f.x and y>=f.y and x<f.x+f.width and y<f.y+f.height then return false end
    -- A toolbar child may already have received this down. Suppress the
    -- matching ISButton mouse-up so closing a menu cannot activate a tool.
    for _,b in ipairs(bar.buttons) do b.pressed=false end
    dismiss(bar)
    return true
end
function Toolbar.contains(map,x,y)
    local bar=map._cmlCanvasToolbar
    if not bar then return false end
    if bar.slider and bar.slider.dragging then return true end
    x,y=x-bar.x,y-bar.y
    for _,r in ipairs(bar:hitRects()) do
        if x>=r.x and y>=r.y and x<r.x+r.width and y<r.y+r.height then return true end
    end
    return false
end
function Toolbar.key(map,key,release)
    local bar=map._cmlCanvasToolbar
    if not bar then return false end
    if release and bar.consume==key then bar.consume=nil;return true end
    local e=bar.sizeEntry
    if e and e.isFocused and e:isFocused() then
        if not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then bar.consume=key;bar:cancelInput() end
        return true
    end
    if not bar.popup then return false end
    if bar.popup.namedLibrary then return bar.popup:key(key,release) end
    if bar.popup.kind=="iconCatalog" and bar.popup.key then
        if bar.popup:key(key,release) then return true end
        return false
    end
    if key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
        if not release then bar.consume=key end
        if bar.popup.dropdown and bar.popup.back and bar.popup:back() then return true end
        dismiss(bar)
    end
    return true
end
return Toolbar
