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
local Toolbar={}
local popupIcons={add="plus",rename="edit",remove="trash",locate="search",dismiss="check",assign="layers",
    ConfirmWrite="edit",ConfirmNew="plus",copy="copy",Duplicate="copy",Edit="edit",Pick="select",Review="search"}
local families={
    {name="select", "select","marquee"},
    {name="text", "text","note","number","callout","guideList","bracketNote","verticalShop"},
    {name="lines", "line","arrow","polyline"},
    {name="shapes", "rect","square","circle","ellipse","triangle","polygon","regular"},
    {name="freehand", "freehand"},
    {name="eraser", "eraser"}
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
local panels={noteBridge=true,layers=true,objects=true,arrange=true,more=true,tools=true,styles=true,tutorial=true}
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
    if owner~=bar and owner~=bar.popup then return end
    if owner.dragging or b._cmlDetached or b.enable==false or b.enabled==false then return end
    if b.key=="discard" and b.confirmation~=bar.state.reload then return end
    if bar.state.validateContext and not bar.state:validateContext() then return end
    if owner==bar and bar.slider and bar.slider.dragging then return end
    if owner==bar and bar.sizeEntry and bar.sizeEntry:isFocused() then bar.sizeEntry:onCommandEntered() end
    local form=bar.map._cmlCanvasProps
    if form then
        -- Only a live single-item form can be dismissed this way. Keep new
        -- text, pending batch changes and the color picker in their own flow.
        if owner~=bar or not form.live or form.picker or form.dragging then return end
        if b.key=="undo" or b.key=="redo" then form:history(b.key)
        elseif b.key=="properties" and form:flushFields() then
            require("CML_CanvasProperties").close(bar.map)
        end
        return
    end
    if bar.state.modal then return end
    if owner==bar and bar.popup then
        if not switchable(bar.popup) then return end
        local same=bar.popup.kind==b.key
        if not panels[b.key] and not bar.popup.dropdown then return end
        bar.popup:closePanel()
        if same or not panels[b.key] then return end
    end
    owner:dispatch(b.key,b.arg)
end
local function button(p,key,title,x,y,w,h,role,arg,enabled)
    local shown=Util.truncateText(UIFont.Small,title,w-14)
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
    bar.popup=p;p.bar=bar
    movable(p,"deleteSelected")
    function p:layout()
        clear(self)
        if not current(bar,t) then dismiss(bar);return end
        local w,h=math.min(480,bar.map.width-16),bar.row
        local y=Frame.titleHeight(self)+bar.fontH+12
        popupBounds(self,w,y+h+8)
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
        dismiss(bar)
        if key=="confirmDelete" and current(bar,t) then
            bar.state:action("deleteSelected",{controller=t.controller,selection=t.selection,
                revision=t.revision,tool=t.tool,confirmed=true})
        end
    end
    p:layout()
end
local function confirmRestore(bar)
    local s=bar.state
    if not s.canRestore or not s:canRestore() or not s:beforeLayers() then return end
    local ticket={session=s.session,controller=s.controller,revision=s.controller.doc.revision,generation=s.session.generation}
    local p=panel(bar.map)
    bar.popup=p;p.bar=bar
    movable(p,"restoreV1")
    function p:layout()
        clear(self)
        local w=math.min(600,bar.map.width-24)
        self.lines=Util.wrapTextLines(UIFont.Small,tr("restoreWarning"),w-28,8)
        local y=Frame.titleHeight(self)+(bar.fontH+4)*#self.lines+16
        popupBounds(self,w,y+bar.row+10)
        local half=math.floor((w-20)/2)
        button(self,"dismiss",uiText("UI_CML_CanvasProps_Cancel"),8,y,half,bar.row)
        button(self,"confirmRestore",tr("confirmRestore"),12+half,y,half,bar.row,"danger")
    end
    function p:render()
        self:drawGrip()
        for i,v in ipairs(self.lines) do line(self,v,Frame.titleHeight(self)+6+(i-1)*(bar.fontH+4)) end
    end
    function p:dispatch(key)
        if bar.popup~=self then return end
        dismiss(bar)
        if key=="confirmRestore" then s:action("restoreV1",ticket) end
    end
    p:layout()
end
local glyphs={freehand="pencil",properties="edit",deleteSelected="trash",tutorial="help",region="marquee",
    share="export",finish="check",lockItems="lock"}
for _,key in ipairs({"styles","smartSnap","guides","measure","multi","objects","arrange","clearSelection",
    "cycle","group","ungroup","back","closePath","save","tools","whole","selectedOnly","layers"}) do glyphs[key]=key end
for _,family in ipairs(families) do
    for _,key in ipairs(family) do glyphs[key]=glyphs[key] or key end
end
local function command(key,title,arg,role)
    return {key=key,title=title or tr(key),arg=arg,role=role or "flat",glyph=glyphs[key]}
end
local function captionWidth(d,h)
    local plain=Util.calcButtonWidth(d.title,h,16)
    if d.glyph and not Theme.isClassic() and Assets.iconReady(d.glyph,h>=46 and 32 or (h>=32 and 24 or 16)) then
        d.glyphSize=h>=46 and 32 or (h>=32 and 24 or 16)
        return plain+d.glyphSize+5
    end
    return plain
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
    if active==families[1] then
        if selection then
            local c=s.controller
            add("deleteSelected",tr("deleteShort"),{controller=c,selection=selection,revision=c.doc.revision,
                tool=s.tool,count=c:selectionCount()},"danger")
        end
        add("properties",tr("editShort"))
        add("multi",nil,nil,s.multi and "selected" or "flat")
        add(s.tool=="select" and "marquee" or "select")
        add("noteBridge",tr("noteBridge"));add("objects");add("arrange");add("clearSelection");add("cycle")
        add("group");add("ungroup");add("lockItems")
        if s.tool=="select" then add("back") end
    else
        if s.tool=="polyline" or s.tool=="polygon" then
            add("finish",nil,nil,"primary")
            if s.tool=="polyline" then add("closePath") end
            add("back")
        elseif s.tool=="eraser" then
            add("whole",tr(s.whole and "whole" or "partial"),nil,s.whole and "selected" or "flat")
            add("selectedOnly",tr(s.selectedOnly and "selectedOnly" or "all"),nil,s.selectedOnly and "selected" or "flat")
            add("radius","-",-1);add("radius","+",1)
        elseif s.tool=="regular" then
            add("sides",tr("sides").." -",-1);add("sides",tr("sides").." +",1)
        end
        if active and #active>1 then
            for _,key in ipairs(active) do add(key,nil,nil,key==s.tool and "selected" or "flat") end
        end
        add("properties",tr("editShort"));add("arrange")
    end
    return groups,list
end
local function drawButton(p,d,x,y,w,h)
    local b=button(p,d.key,d.title,x,y,w,h,d.role,d.arg)
    local history=d.key=="undo" or d.key=="redo"
    if history then
        p.history[d.key]=b
        History.enable(b,History.available(p.state.controller,d.key))
        Util.captionHint(b,"",uiText("UI_CML_CanvasProps_"..d.key.."Hint"))
    end
    if d.icon and b.render and not Theme.isClassic() then
        local renderText=b.render
        if not history then Util.captionHint(b,"",d.title) end
        function b:render()
            local size=h>=32 and 24 or 16
            if not Assets.drawIcon(self,d.glyph or d.key,math.floor((w-size)/2),math.floor((h-size)/2),size,Controls.iconColor(self)) then
                renderText(self)
            end
        end
    elseif d.glyphSize and b.render and not Theme.isClassic() then
        local size=d.glyphSize
        local textWidth=Util.measureTextWidth(UIFont.Small,d.title)
        local start=math.floor((w-textWidth-size-5)/2)
        if start<5 then return end
        local renderText=b.render
        local yText=math.floor((h-Util.getFontHeight(UIFont.Small))/2)
        -- The engine centres the title even when an image is set. Centre
        -- the pair ourselves, then fall back to the native title on a miss.
        function b:render()
            local c=Controls.iconColor(self)
            if Assets.drawIcon(self,d.glyph,start,math.floor((h-size)/2),size,c) then
                self:drawText(d.title,start+size+5,yText,c.r,c.g,c.b,c.a or 1,UIFont.Small)
            else renderText(self) end
        end
    end
end
local function showMenu(bar,key)
    local p=panel(bar.map)
    bar.popup=p;p.bar=bar
    p.kind,p.dropdown=key,true
    function p:closePanel() dismiss(self.bar) end
    Util.dismissButtonHints(bar.buttons)
    function p:layout()
        clear(self)
        local items=bar[key]
        local anchor
        for _,b in ipairs(bar.buttons) do if b.key==key then anchor=b end end
        if not anchor or #items==0 then dismiss(bar);return end
        local map,fh,h=bar.map,bar.fontH,bar.row
        local _,bottom=Util.pauseBand(map,fh)
        local start=math.max(bar.y+anchor.y+anchor.height+4,bottom or 0)
        local room=map.height-start-6
        local step,heading=h+4,fh+6
        local groups={}
        if key=="tools" then groups[1]={1,#items,"tools"}
        else
            if bar.assistStart>1 then groups[1]={1,bar.assistStart-1,"editGroup"} end
            groups[#groups+1]={bar.assistStart,bar.fileStart-1,"assistGroup"}
            groups[#groups+1]={bar.fileStart,#items,"fileGroup"}
        end
        local widest=math.max(h,Util.calcButtonWidth(tr("done"),h,16))
        for _,d in ipairs(items) do widest=math.max(widest,captionWidth(d,h)) end
        local cols=1
        local function fullHeight()
            local n=12+step
            for _,g in ipairs(groups) do n=n+heading+math.ceil((g[2]-g[1]+1)/cols)*step end
            return n
        end
        -- Never squeeze a long translated caption into a sliver just to
        -- fit another row. Wheel/arrow paging stays inside this dropdown.
        local maxCols=math.min(3,math.floor((map.width-24)/(widest+4)))
        while fullHeight()>room and cols<maxCols do cols=cols+1 end
        local paging=math.max(Util.calcButtonWidth(tr("menuPrev"),h,16),Util.calcButtonWidth(tr("menuNext"),h,16))
        local center=Util.calcButtonWidth(tr("done").." 9/9",h,16)
        local footer=fullHeight()>room and 2*paging+center+24 or 0
        local width=math.min(map.width-12,math.max(252,cols*(widest+4)+12,footer))
        local span=(width-12)/cols
        local left=bar.x+anchor.x+anchor.width-width
        local pages={{}}
        local budget=math.max(heading+step,room-12-step)
        local used,tallest=0,0
        for _,g in ipairs(groups) do
            local first=g[1]
            while first<=g[2] do
                if budget-used<heading+step then pages[#pages+1]={};used=0 end
                local rows=math.floor((budget-used-heading)/step)
                local last=math.min(g[2],first+rows*cols-1)
                local page=pages[#pages]
                page[#page+1]={first,last,g[3]}
                used=used+heading+math.ceil((last-first+1)/cols)*step
                tallest=math.max(tallest,used)
                first=last+1
            end
        end
        local totalH=12+tallest+step
        self.page,self.pages=math.min(self.page or 1,#pages),#pages
        bounds(self,math.max(6,math.min(map.width-width-6,left)),math.max(0,math.min(start,map.height-totalH)),width,totalH)
        local y=6
        self.sections={}
        for _,g in ipairs(pages[self.page]) do
            local first,last,label=g[1],g[2],g[3]
            self.sections[#self.sections+1]={y=y,text=tr(label)}
            y=y+heading
            for i=first,last do
                local col=(i-first)%cols
                local x=math.floor(col*span)
                drawButton(self,items[i],8+x,y+math.floor((i-first)/cols)*(h+4),math.floor((col+1)*span)-x-4,h)
            end
            y=y+math.ceil((last-first+1)/cols)*(h+4)
        end
        y=6+tallest
        if self.pages==1 then button(self,"dismiss",tr("done"),8,y,width-16,h)
        else
            local side=math.min(paging,math.floor((width-24)*.33))
            button(self,"menuPrev",tr("menuPrev"),8,y,side,h,"flat",nil,self.page>1)
            button(self,"dismiss",tr("done").." "..self.page.."/"..self.pages,12+side,y,width-24-2*side,h)
            button(self,"menuNext",tr("menuNext"),width-side-8,y,side,h,"flat",nil,self.page<self.pages)
        end
    end
    function p:render()
        for _,group in ipairs(self.sections) do line(self,group.text,group.y) end
    end
    function p:dispatch(action,arg)
        if action=="menuNext" or action=="menuPrev" then return self:onMouseWheel(action=="menuNext" and 1 or -1) end
        dismiss(bar)
        if action~="dismiss" then bar:dispatch(action,arg) end
    end
    function p:onMouseWheel(d)
        if self.bar.popup~=self or d==0 then return true end
        local nextPage=math.max(1,math.min(self.pages,self.page+(d>0 and 1 or -1)))
        if nextPage~=self.page then self.page=nextPage;self:layout() end
        return true
    end
    p:layout()
end
local function releaseSize(bar)
    if not bar.slider then return end
    local slider,entry=bar.slider,bar.sizeEntry
    bar.slider,bar.sizeEntry=nil,nil
    slider:stopDrag()
    entry:unfocus()
    bar:removeChild(slider);bar:removeChild(entry)
end
local function sizeControl(bar,y,width,h)
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    local s=bar.state
    local pencil=s.tool=="freehand"
    local regular=s.tool=="regular"
    local minimum=regular and 3 or 1
    local key=regular and "sides" or (pencil and "pencilWidth" or "eraserRadius")
    local function value()
        if regular then return s.sides or 6 end
        if pencil then return Styles.pencilWidth(s) end
        return s.radius or 8
    end
    local function shown() return tostring(math.floor(value()*100+.5)/100) end
    local inputW=math.max(60,Util.measureNativeWidth(UIFont.Small,pencil and "128.00" or "128")+22)
    local slider,entry=bar.slider,bar.sizeEntry
    if slider then
        -- Map resize, pause bands and new history states must not discard
        -- an active edit or replace the Java text box while it has focus.
        slider:stopDrag()
        bounds(slider,8,y,width-inputW-6,h)
        bounds(entry,8+width-inputW,y,inputW,h)
        if not entry:isFocused() then entry:setText(shown()) end
    else
        slider=ISPanel:new(8,y,width-inputW-6,h)
        slider:initialise();bar:addChild(slider);bar.slider=slider
        Util.attachFont(slider)
        slider.background,slider.border=false,false
        entry=ISTextEntryBox:new(shown(),8+width-inputW,y,inputW,h)
        entry:initialise();entry:instantiate();bar:addChild(entry);bar.sizeEntry=entry
        -- Let validation reject the complete value. A three-character
        -- limit can silently turn a pasted "1000" into a valid "100".
        if entry.setMaxTextLength then entry:setMaxTextLength(32) end
    end
    local caption=tr(key)
    local left=math.min(math.floor(slider.width*.50),Util.measureTextWidth(UIFont.Small,caption)+18)
    local span=slider.width-left-10
    local function valid()
        return bar.map._cmlCanvasToolbar==bar and bar.slider==slider and s.tool==bar.tool and
            not bar.popup and not s.modal and not s.controller.gesture and not bar.map._cmlCanvasProps
            and (not s.validateContext or s:validateContext())
    end
    local function apply(n)
        if not valid() then return end
        if n and n>=minimum and n<=128 and (pencil or n==math.floor(n)) and n~=value() then
            s:action(key,regular and n-value() or n)
        end
        entry:setText(shown())
    end
    function entry:onLostFocus()
        local text=self.getInternalText and self:getInternalText() or self:getText()
        apply(text and text:match(pencil and "^%d+%.?%d?%d?$" or "^%d+$") and tonumber(text))
    end
    function entry:onCommandEntered() self:onLostFocus();self:unfocus() end
    function entry:onOtherKey(k)
        if k==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then self:setText(shown());self:unfocus() end
    end
    local function move(x) apply(minimum+math.floor((128-minimum)*math.max(0,math.min(1,(x-left)/span))+.5)) end
    function slider:stopDrag()
        if self.dragging and self.setCapture then self:setCapture(false) end
        self.dragging=nil
        return true
    end
    function slider:onMouseDown(x)
        if x>=left-6 and valid() then
            entry:unfocus();self.dragging=true
            if self.setCapture then self:setCapture(true) end
            move(x)
        end
        return true
    end
    function slider:onMouseMove()
        if self.dragging then move(self:getMouseX()) end
        return true
    end
    slider.onMouseMoveOutside=slider.onMouseMove
    slider.onMouseUp,slider.onMouseUpOutside=slider.stopDrag,slider.stopDrag
    function slider:render()
        if self.dragging and (not valid() or (isMouseButtonDown and not isMouseButtonDown(0))) then self:stopDrag() end
        local c=Theme.current().colors
        local mid=math.floor(h/2)
        line(self,caption,math.floor((h-bar.fontH)/2),left-16)
        local offset=math.floor(span*math.max(0,value()-minimum)/(128-minimum))
        local track,fill=c.fgSecondary,c.accent
        self:drawRect(left,mid-2,span,4,.55,track.r,track.g,track.b)
        self:drawRect(left,mid-2,offset,4,1,fill.r,fill.g,fill.b)
        self:drawRect(left+offset-5,mid-9,10,18,1,fill.r,fill.g,fill.b)
    end
end
local function layout(bar)
    if bar.tool~=bar.state.tool then releaseSize(bar) end
    clear(bar)
    local map,state=bar.map,bar.state
    local fontH=Util.getFontHeight(UIFont.Small)
    local h=math.max(32,fontH+12,Theme.density().controlHeight)
    local w=math.min(1200,map.width-16)
    local inner,step=w-16,h+4
    bar.row,bar.fontH,bar.mapW,bar.mapH,bar.theme=h,fontH,map.width,map.height,Theme.revision()
    bar.fontRevision=Util.fontRevision()
    bar.tool,bar.whole,bar.selectedOnly=state.tool,state.whole,state.selectedOnly
    bar.drawSample=state.drawSample
    bar.multi=state.multi
    bar.conflict,bar.reload=state.conflict,state.reload
    local top,bottom,half=Util.pauseBand(map,fontH)
    bar.paused=top~=nil
    local barY=8
    if top and barY+8+h>top then barY=bottom end
    local function overlaps(y,height)
        return top and barY+y<bottom and barY+y+height>top
    end
    local selection=selected(state)
    bar.selection,bar.selectionRevision=selection,selection and state.controller.doc.revision
    local groups,context=commands(bar,selection)
    local function measure(row)
        local total=-4
        for _,d in ipairs(row) do
            -- Classic and unavailable icons must get real text widths. A
            -- square sized for an icon would show five identical ellipses.
            -- Keep the icon request alive when the texture is still queued.
            -- Drawing it later must not move controls under the pointer.
            local compact=d.icon and Assets.iconReady(d.glyph or d.key,h>=32 and 24 or 16)
            d.w=compact and h or captionWidth(d,h)
            total=total+d.w+4
        end
        return total
    end
    bar.tools,bar.more={},{}
    local main={}
    local actions={command("undo"),command("redo"),command("layers")}
    for _,d in ipairs(actions) do d.icon=true end
    local function assemble()
        main={}
        if #bar.tools>0 then main[1]=command("tools")
        else for _,d in ipairs(groups) do main[#main+1]=d end end
        for _,d in ipairs(actions) do main[#main+1]=d end
        main[#main+1]=command("more")
        main[#main+1]=command("save",nil,nil,"primary")
        main[#main+1]=command("close")
        for _,d in ipairs(main) do
            if d.key=="more" or d.key=="close" then d.icon=true end
        end
        return measure(main)
    end
    local total=assemble()
    if total>inner then
        for _,d in ipairs(groups) do d.icon=true end
        total=assemble()
    end
    if total>inner then
        for _,d in ipairs(groups) do d.icon=nil end
        bar.tools=groups
        total=assemble()
        if total>inner then
            bar.more={actions[3]};actions={actions[1],actions[2]}
            total=assemble()
        end
    end
    bar.history={}
    for _,d in ipairs(bar.more) do d.icon=nil end
    local x=0
    for i,d in ipairs(main) do
        local size=d.w
        if total>inner then size=math.floor((inner+4)/#main)-4
        elseif i==#main-#actions-2 then x=x+inner-total end
        drawButton(bar,d,8+x,8,size,h)
        x=x+size+4
    end
    local y=8+step
    local gap=overlaps(y,h)
    local span=gap and math.floor(inner/2)-half or inner
    if span<h then y=bottom-barY;span=inner;gap=false end
    x=0
    if state.tool=="freehand" or state.tool=="eraser" or state.tool=="regular" then
        if span<220 then y=bottom-barY;span=inner;gap=false end
        local width=math.min(span,math.max(260,math.min(380,math.floor(inner*.42))))
        sizeControl(bar,y,width,h)
        x=width+4
    end
    -- Reserve the far edge for Delete. Keep it away from both editing
    -- controls and the first button in the overflow menu.
    local limit=inner
    local compact=measure(context)+x+12>inner
    for _,d in ipairs(context) do
        if compact and d.glyph and Assets.iconReady(d.glyph,h>=32 and 24 or 16) then d.icon=true end
        local size=math.min(span,d.icon and h or d.w)
        if d.key=="deleteSelected" then
            drawButton(bar,d,8+inner-size,y,size,h)
            limit=inner-size-12
        else
            if gap and x+size>span and x<inner-span then x=inner-span end
            if x+size<=limit then
                drawButton(bar,d,8+x,y,size,h)
                x=x+size+4
            else d.icon=nil;bar.more[#bar.more+1]=d end
        end
    end
    bar.assistStart=#bar.more+1
    bar.more[#bar.more+1]=command("styles")
    for _,key in ipairs({"smartSnap","guides","measure"}) do
        local title=tr(key).."  "..tr(state[key] and "on" or "off")
        bar.more[#bar.more+1]=command(key,title,nil,state[key] and "selected" or "flat")
    end
    bar.fileStart=#bar.more+1
    for _,key in ipairs({"region","share","import","tutorial"}) do bar.more[#bar.more+1]=command(key) end
    if state.canRestore and state:canRestore() then bar.more[#bar.more+1]=command("restoreV1") end
    bar.statusY=y+step
    bar.statusWidth=nil
    if overlaps(bar.statusY,fontH+(state.conflict and step or 0)) then
        -- Short status text fits alongside the paused message. Only reserve
        -- a full extra row for critical actions and very narrow maps.
        local room=math.floor(inner*.5)-half-6
        if not state.conflict and room>=fontH*9 then bar.statusWidth=room
        else bar.statusY=bottom-barY end
    end
    if state.conflict then bar.statusY=bar.statusY+step end
    bounds(bar,math.floor((map.width-w)/2),barY,w,bar.statusY+fontH+8)
    if state.conflict then
        local half=math.floor((inner-4)/2)
        local y=bar.statusY-step
        -- Move the destructive action away from the first click.
        local key=state.reload and "discard" or "reload"
        local action=button(bar,key,tr(key),state.reload and 8 or 12+half,y,half,h,state.reload and "danger" or "primary")
        action.confirmation=state.reload
        button(bar,"share",tr("share"),state.reload and 12+half or 8,y,half,h)
    end
    if bar.popup then bar.popup:layout() end
end
local function dispatch(bar,key,arg)
    bar.state.notePick=nil
    if key=="noteBridge" then
        if not bar.state:beforeLayers() then return end
        require("CML_NoteBridgeUI").open(bar);return
    end
    if key=="restoreV1" then confirmRestore(bar);return end
    if key=="tutorial" then
        if bar.state.beforeLayers and bar.state:beforeLayers()==false then return end
        require("CML_CanvasTutorial").open(bar);return
    end
    if key=="styles" then
        if bar.state.beforeLayers and bar.state:beforeLayers()==false then return end
        Styles.open(bar);return
    end
    if key=="deleteSelected" then
        if bar.popup or bar.state.middlePan or not current(bar,arg) then return end
        if arg.count>1 then
            if bar.state:beforeLayers() then confirmDelete(bar,arg) end
            return
        end
    end
    if key=="arrange" then
        if bar.state.beforeLayers and bar.state:beforeLayers()==false then return end
        showArrange(bar);return
    end
    if key=="objects" then
        if bar.state.beforeLayers and bar.state:beforeLayers()==false then return end
        require("CML_CanvasObjects").open(bar);return
    end
    if key=="layers" then
        if bar.state.beforeLayers and bar.state:beforeLayers()==false then return end
        showLayers(bar);return
    end
    if key=="more" or key=="tools" then
        if bar.state.cancelReload then bar.state:cancelReload() end
        layout(bar)
        showMenu(bar,key)
        return
    end
    bar.state:action(key,arg)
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
    bar.avoidRect=avoidRect
    bar.makeMovable=movable
    layout(bar)
    function bar:render()
        local s=self.state
        local selection=selected(s)
        local fontReady=self.fontRevision~=Util.fontRevision() and not (self.slider and self.slider.dragging)
            and not (self.popup and (self.popup.dragging or self.popup.pending))
        if fontReady or self.paused~=Util.pauseVisible() or self.mapW~=map.width or self.mapH~=map.height or self.theme~=Theme.revision() or self.fontH~=Util.getFontHeight(UIFont.Small)
            or self.selection~=selection or (selection and self.selectionRevision~=s.controller.doc.revision)
            or self.tool~=s.tool or self.whole~=s.whole or self.selectedOnly~=s.selectedOnly or self.multi~=s.multi
            or self.drawSample~=s.drawSample or self.conflict~=s.conflict or self.reload~=s.reload then layout(self) end
        for key,b in pairs(self.history) do History.enable(b,History.available(s.controller,key)) end
        local layer=Layers.find(s.controller.doc,s.controller.activeLayerId)
        local status=(s.dirty and "* " or "")..tr(s.tool or "select")
        local count=s.controller:selectionCount()
        if count>1 or s.multi or s.tool=="marquee" then status=status.."  "..tr("selectedCount").." "..count end
        if s.tool=="eraser" then status=status.."  "..tostring(s.radius or 8).." "..tr("pixels") end
        if s.tool=="regular" then status=status.."  "..tr("sides").." "..tostring(s.sides) end
        if s.statusKey and s.statusKey~="" then status=status.."  "..getText(s.statusKey) end
        if layer then status=status.."  /  "..layerName(layer) end
        if s.session and s.session.previousBoard and s.session.generation==0 and not s.dirty and not s.statusKey then
            status=uiText("UI_CML_Canvas_PreviousBoard")
        end
        if s.conflict then status=uiText(s.statusKey or "UI_CML_Canvas_Conflict") end
        line(self,status,self.statusY,self.statusWidth)
    end
    return bar
end
function Toolbar.close(map)
    local bar=map._cmlCanvasToolbar
    if not bar then return end
    releaseSize(bar);dismiss(bar);dispose(map,bar);map._cmlCanvasToolbar=nil
end
function Toolbar.outsideDown(map,x,y)
    local bar=map._cmlCanvasToolbar
    local p=bar and bar.popup
    if not p or not p.dropdown then return false end
    if x and y and x>=p.x and y>=p.y and x<p.x+p.width and y<p.y+p.height then return false end
    dismiss(bar)
    return true
end
function Toolbar.contains(map,x,y)
    local bar=map._cmlCanvasToolbar
    if not bar then return false end
    if bar.popup then return true end
    return x>=bar.x and y>=bar.y and x<bar.x+bar.width and y<bar.y+bar.height
end
function Toolbar.key(map,key,release)
    local bar=map._cmlCanvasToolbar
    if not bar then return false end
    if release and bar.consume==key then bar.consume=nil;return true end
    local e=bar.sizeEntry
    if e and e.isFocused and e:isFocused() then
        if not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then bar.consume=key;e:onOtherKey(key) end
        return true
    end
    if not bar.popup then return false end
    if key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
        if not release then bar.consume=key end
        dismiss(bar)
    end
    return true
end
return Toolbar
