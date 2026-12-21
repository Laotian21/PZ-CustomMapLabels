local uiText=require("CML_GlyphFallback").translate
-- Map-local controls. The controller owns all document and history changes.
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Assets=require("CML_ThemeAssets")
local Util=require("CML_Packs_UIUtil")
local Layers=require("CML_CanvasLayers")
local Toolbar={}
local families={
    {name="select", "select","marquee"},
    {name="text", "text","note"},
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
local function line(panel,text,y,limit)
    local c=Theme.current().colors.fgPrimary
    local shown=Util.truncateText(UIFont.Small,text,limit or panel.width-16)
    panel:drawText(shown,8,y,c.r,c.g,c.b,1,UIFont.Small)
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
local function click(owner,b)
    local bar=owner.bar or owner
    if bar.map._cmlCanvasProps or bar.state.modal or bar.map._cmlCanvasToolbar~=bar or (bar.popup or bar)~=owner or bar.state.controller.gesture then return end
    if owner.dragging or b._cmlDetached or b.enable==false or b.enabled==false then return end
    if b.key=="discard" and b.confirmation~=bar.state.reload then return end
    if bar.state.validateContext and not bar.state:validateContext() then return end
    owner:dispatch(b.key,b.arg)
end
local function button(p,key,title,x,y,w,h,role,arg,enabled)
    local shown=Util.truncateText(UIFont.Small,title,w-14)
    local b=ISButton:new(x,y,w,h,shown,p,click)
    b.key,b.arg=key,arg
    b:initialise();p:addChild(b)
    Util.captionHint(b,shown,title)
    if enabled==false then b:setEnable(false) end
    Controls.paint(b,role or "flat")
    p.buttons[#p.buttons+1]=b
    return b
end
local function popupBounds(p,w,h)
    local bar=p.bar
    p:setWidth(w);p:setHeight(h)
    Util.placeMapPanel(p,bar.map,bar.fontH,p.moved and p.x or math.floor((bar.map.width-w)/2),p.moved and p.y)
end
local function movable(p,title)
    Util.dismissButtonHints(p.bar.buttons)
    p.popupBounds=popupBounds
    Util.dragMapPanel(p,p.bar.map,function() return p.bar.fontH+8 end,function() return p.bar.popup==p end)
    function p:drawGrip(extra)
        self:checkDrag()
        line(self,"=  "..tr(title)..(extra or "").."  /  "..tr("drag"),4)
    end
end
local function dispose(map,p)
    Util.dismissButtonHints(p.buttons)
    if p.releasePopup then p:releasePopup() end
    if p.entry then p.entry:unfocus() end
    p:setVisible(false);map:removeChild(p)
end
local function dismiss(bar)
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
    local start=bar.fontH+12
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
    cell(0,1,4,"browse","<",nil,-1,#c.doc.layers>1)
    cell(0,2,4,"use",index.."/"..#c.doc.layers,active and "selected" or "flat",nil,false)
    cell(0,3,4,"browse",">",nil,1,#c.doc.layers>1)
    cell(0,4,4,"dismiss",tr("done"),"primary")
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
    p.objectY=start+6*step+math.floor((h-bar.fontH)/2)
    p.statusY=start+7*step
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
                ..tr(item.kind).."  "..(item.text or item.id):gsub("%c"," ")
        end
        line(self,label,self.objectY)
        local l=Layers.find(c.doc,self.layerId)
        line(self,self.message or (l and (tr("layer").."  "..layerName(l)) or ""),self.statusY)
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
    local height=24+rows*step+4*(fh+6)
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
    local y=12+fh+6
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
        cell(i,2,key,nil,tr(key).."  "..tr(s[key] and "on" or "off"),s[key] and "selected" or "flat")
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
    cell(1,1,"dismiss",nil,tr("done"),"primary")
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
        for _,l in ipairs(self.lines) do line(self,l.text,l.y) end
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
        local y=2*bar.fontH+24
        popupBounds(self,w,y+h+8)
        local half=math.floor((w-20)/2)
        button(self,"dismiss",uiText("UI_CML_CanvasProps_Cancel"),8,y,half,h)
        button(self,"confirmDelete",tr("confirmDelete"),12+half,y,half,h,"danger")
    end
    function p:render()
        self:drawGrip()
        line(self,tr("selectedCount").." "..t.count,bar.fontH+14)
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
local function command(key,title,arg,role)
    return {key=key,title=title or tr(key),arg=arg,role=role or "flat"}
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
        add("objects");add("arrange");add("clearSelection");add("cycle")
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
    if d.icon and b.render then
        local renderText=b.render
        Util.captionHint(b,"",d.title)
        function b:render()
            local size=h>=32 and 24 or 16
            if not Assets.drawIcon(self,d.key,math.floor((w-size)/2),math.floor((h-size)/2),size,self.textColor) then
                renderText(self)
            end
        end
    end
end
local function showMenu(bar,key)
    local p=panel(bar.map)
    bar.popup=p;p.bar=bar
    movable(p,key)
    function p:layout()
        clear(self)
        local items=bar[key]
        if #items==0 then dismiss(bar);return end
        local maxW,room=Util.canvasPanelRoom(bar.map,bar.fontH)
        local h,start=bar.row,bar.fontH+12
        local width=math.min(maxW,720)
        local widest=h
        for _,d in ipairs(items) do widest=math.max(widest,Util.calcButtonWidth(d.title,h,16)) end
        local rows=math.max(1,math.floor((room-start-8)/(h+4))-1)
        local cols=math.max(math.ceil(#items/rows),math.min(4,math.floor((width-12)/(widest+4))))
        width=math.min(width,math.max(240,cols*(widest+4)+12))
        local span=(width-12)/cols
        local y=start+math.ceil(#items/cols)*(h+4)
        popupBounds(self,width,y+h+8)
        for i,d in ipairs(items) do
            local col=(i-1)%cols
            local x=math.floor(col*span)
            drawButton(self,d,8+x,start+math.floor((i-1)/cols)*(h+4),math.floor((col+1)*span)-x-4,h)
        end
        button(self,"dismiss",tr("done"),8,y,width-16,h)
    end
    function p:render() self:drawGrip() end
    function p:dispatch(action,arg)
        dismiss(bar)
        if action~="dismiss" then bar:dispatch(action,arg) end
    end
    p:layout()
end
local function layout(bar)
    clear(bar)
    local map,state=bar.map,bar.state
    local fontH=Util.getFontHeight(UIFont.Small)
    local h=math.max(32,fontH+12,Theme.density().controlHeight)
    local w=math.min(1200,map.width-16)
    local inner,step=w-16,h+4
    bar.row,bar.fontH,bar.mapW,bar.mapH,bar.theme=h,fontH,map.width,map.height,Theme.revision()
    bar.tool,bar.whole,bar.selectedOnly=state.tool,state.whole,state.selectedOnly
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
            d.icon=d.icon and Assets.iconReady(d.key,h>=32 and 24 or 16)
            d.w=d.icon and h or Util.calcButtonWidth(d.title,h,16)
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
        -- Keep the tool strip intact when folding secondary commands suffices.
        bar.more=actions;actions={}
        total=assemble()
        if total>inner then
            bar.tools=groups
            actions=bar.more;bar.more={}
            total=assemble()
            if total>inner then
                bar.more={actions[1],actions[2]};actions={actions[3]}
                total=assemble()
                if total>inner then
                    bar.more[#bar.more+1]=actions[1];actions={}
                    total=assemble()
                end
            end
        end
    end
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
    for _,d in ipairs(context) do
        local size=math.min(span,Util.calcButtonWidth(d.title,h,16))
        if gap and x+size>span and x<inner-span then x=inner-span end
        if x+size<=inner then
            drawButton(bar,d,8+x,y,size,h)
            x=x+size+4
        else bar.more[#bar.more+1]=d end
    end
    for _,key in ipairs({"region","share","import"}) do bar.more[#bar.more+1]=command(key) end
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
function Toolbar.open(map,state)
    Toolbar.close(map)
    if not ISPanel then require("ISUI/ISPanel") end
    if not ISButton then require("ISUI/ISButton") end
    local bar=panel(map)
    map._cmlCanvasToolbar=bar
    bar.map,bar.state,bar.memory,bar.dispatch=map,state,{},dispatch
    bar.makeMovable=movable
    layout(bar)
    function bar:render()
        local s=self.state
        local selection=selected(s)
        if self.paused~=Util.pauseVisible() or self.mapW~=map.width or self.mapH~=map.height or self.theme~=Theme.revision() or self.fontH~=Util.getFontHeight(UIFont.Small)
            or self.selection~=selection or (selection and self.selectionRevision~=s.controller.doc.revision)
            or self.tool~=s.tool or self.whole~=s.whole or self.selectedOnly~=s.selectedOnly or self.multi~=s.multi
            or self.conflict~=s.conflict or self.reload~=s.reload then layout(self) end
        local layer=Layers.find(s.controller.doc,s.controller.activeLayerId)
        local status=(s.dirty and "* " or "")..tr(s.tool or "select")
        local count=s.controller:selectionCount()
        if count>1 or s.multi or s.tool=="marquee" then status=status.."  "..tr("selectedCount").." "..count end
        if s.tool=="eraser" then status=status.."  "..tostring(s.radius).." "..tr("pixels") end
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
    dismiss(bar);dispose(map,bar);map._cmlCanvasToolbar=nil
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
    if not bar.popup then return false end
    if key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
        if not release then bar.consume=key end
        dismiss(bar)
    end
    return true
end
return Toolbar
