-- Map-local B42 symbol browser. Registry objects are read-only. Reuse only
-- the visible grid cells when scrolling, even for large mod collections.
local Catalog=require("CML_IconCatalog")
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Layout=require("CML_Packs_UIUtil")
local Frame=require("CML_DialogFrame")
local Styles=require("CML_CanvasStyles")
local translate=require("CML_GlyphFallback").translate
local UI={}
local function tr(k) return translate("UI_CML_IconCatalog_"..k) end
local function toolbar(k) return translate("UI_CML_BoardBar_"..k) end
local function label(v)
    if Catalog.builtin(v.id) then return tr("Name_"..v.id) end
    if v.nameKey then
        local named=translate(v.nameKey)
        if named and named~=v.nameKey then return named end
    end
    return v.label or v.id
end
local fallback={navigation=true,loot=true,place=true,nature=true,symbol=true,character=true,general=true,survival=true,third_party=true}
local function directText(key)
    if not key then return nil end
    local value=translate(key)
    return value and value~=key and value or nil
end
local function category(v)
    local name=v.tab or v.category
    if not v.tab and fallback[name] then return tr(name) end
    local key="IGUI_Map_Tab"..name
    local text=getTextOrNull and getTextOrNull(key)
    if not text and (name=="Symbols" or name=="Loot" or name=="Locations") then text=getText(key) end
    return text and text~=key and text or name
end
local function sourceLabel(source)
    if not source then return "" end
    if source.labelKey then
        if source.labelKey:sub(1,7)=="UI_CML_" then return directText(source.labelKey) or source.label or source.id end
        return tr(source.labelKey)
    end
    return source.label or source.id or ""
end
local function texture(v)
    if not v or not v.texturePath or not getTexture then return end
    local ok,t=pcall(getTexture,v.texturePath)
    if ok then return t end
end
local function text(w,value,x,y,width,c)
    w:drawText(Layout.truncateText(UIFont.Small,value,width),x,y,c.r,c.g,c.b,1,UIFont.Small)
end
local function image(w,v,t,size,ink)
    local x,y=math.floor((w.width-size)/2),math.floor((w.height-size)/2)
    if t and w.drawTextureScaled then
        local ratio=(v.width or 1)/math.max(1,v.height or 1)
        local a,b=math.min(size,size*ratio),math.min(size,size/math.max(.01,ratio))
        w:drawTextureScaled(t,x+(size-a)/2,y+(size-b)/2,a,b,ink.a or 1,ink.r,ink.g,ink.b)
    else
        local c=Theme.current().colors.fgSecondary
        for i=0,size-2,6 do
            for _,z in ipairs({0,size-1}) do
                w:drawRect(x+i,y+z,math.min(3,size-i),1,1,c.r,c.g,c.b)
                w:drawRect(x+z,y+i,1,math.min(3,size-i),1,c.r,c.g,c.b)
            end
        end
        text(w,"?",math.floor(w.width/2)-4,math.floor((w.height-Layout.getFontHeight(UIFont.Small))/2),size,c)
    end
end
local function iconInk(v,ink)
    if v and (v.tintMode=="none" or (v.tintMode=="auto" and v.colorMode=="fullcolor")) then
        return {r=1,g=1,b=1,a=(ink and ink.a) or 1}
    end
    return ink
end
local swatches={"#F59E0B","#EF4444","#38BDF8","#34D399","#FFFFFF"}
function UI.commands(bar,list,command)
    local s=bar.state
    local narrow=bar.map.width<1050
    -- The module may load before Lua definitions have registered their textures.
    if not bar.iconRegistryReady then
        Catalog.refresh()
        bar.iconRegistryReady=Catalog.get("Apple") and Catalog.get("Apple").available
    end
    local function add(k,title,arg,width)
        local d=command(k,title,arg)
        d.iconWidth=width;list[#list+1]=d
        return d
    end
    local id=s.iconSymbolId or "Apple"
    add("iconLibrary",Layout.truncateText(UIFont.Small,id,narrow and 76 or 148),nil,narrow and 110 or math.min(180,Layout.calcButtonWidth(id,96,34)))
    -- Fill vacant recent slots with registered suggestions without modifying history.
    local slots,seen=0,{}
    local function addIcon(v)
        if slots==6 or not v or seen[v.id] then return end
        seen[v.id]=true;slots=slots+1
        local d=add("iconRecent","",v.id,narrow and 30 or 36)
        d.preview=v;d.role=v.id==id and "selected" or "flat"
    end
    for _,v in ipairs(Catalog.recent()) do addIcon(v) end
    for _,key in ipairs({"Apple","House","MedCross","Gun","Star","Skull","Axe","Heart"}) do
        local v=Catalog.get(key)
        if v and v.texturePath then addIcon(v) end
    end
    if slots<6 then for _,v in ipairs(Catalog.list()) do if v.texturePath then addIcon(v) end end end
    add("iconColor",toolbar("iconColor"),nil,narrow and 32 or 38).ink=true
    for _,hex in ipairs(swatches) do
        add("iconSwatch","",Theme.data.color(hex),narrow and 23 or 28).preview=hex
    end
    add("iconScale",tostring(s.iconScale or 1).."x",nil,narrow and 68 or 76)
    add("iconPerspective",toolbar(s.iconPerspective and "iconGround" or "iconFlat"),nil,narrow and 85 or 106)
    add("vanillaSymbols",toolbar(narrow and "iconVanilla" or "vanillaSymbols"),nil,narrow and 110 or 205)
end
function UI.preview(bar,b,d)
    local v=d.preview
    local swatch=d.key=="iconSwatch"
    local tex=not swatch and texture(v)
    b.tooltip=swatch and (toolbar("iconSwatch").." "..v) or (label(v).." / "..v.id)
    local render=b.render
    function b:render()
        if render then render(self) end
        local ink=Styles.quick(bar.state,"iconColor")
        if not swatch then
            image(self,v,tex,math.min(self.width-6,self.height-6,30),iconInk(v,ink))
            return
        end
        local c=d.arg
        local size=math.min(18,self.width-6,self.height-8)
        local x,y=math.floor((self.width-size)/2),math.floor((self.height-size)/2)
        self:drawRect(x,y,size,size,1,c.r,c.g,c.b)
        local fg=Theme.current().colors.fgPrimary
        local n=(ink.r==c.r and ink.g==c.g and ink.b==c.b) and 2 or 1
        self:drawRectBorder(x-n,y-n,size+2*n,size+2*n,n==2 and 1 or .4,fg.r,fg.g,fg.b)
    end
end
local function swallow() return true end
function UI.open(bar,relayout,onPick)
    if bar.popup then return end
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    local map=bar.map
    local p=ISPanel:new(0,0,1,1)
    p:initialise();p.bar=bar;p.kind="iconCatalog";p.dropdown=false
    p.buttons={};p.cells={};p.sourceButtons={};p.tab=1;p.firstTab=4;p.sourceOffset=1;p.source="all";p.offset=0;p.query=""
    p.onMouseDown,p.onMouseUp,p.onRightMouseDown,p.onRightMouseUp=swallow,swallow,swallow,swallow
    local function active() return bar.popup==p and ((bar._packMode and map._cmlPackIconBar==bar) or (not bar._packMode and map._cmlCanvasToolbar==bar)) end
    function p:closePanel()
        if not active() then return end
        self.entry:unfocus();Frame.dispose(self,"dismiss")
        Layout.dismissButtonHints(self.buttons)
        self:setVisible(false);map:removeChild(self);bar.popup=nil;if bar._packMode and map._cmlPackIconBar==bar then map._cmlPackIconBar=nil end
    end
    local all=Catalog.refresh()
    if bar.standardOnly then
        local filtered={}
        for _,v in ipairs(all) do
            if v.source=="vanilla" or v.source=="registry" or v.source=="third_party" and v.packId==nil then
                filtered[#filtered+1]=v
            end
        end
        all=filtered
    end
    local tabs={{title=tr("All")},{title=tr("Favorites")},{title=tr("Recent")}}
    for _,k in ipairs({"place","loot","navigation","nature","symbol","character"}) do
        tabs[#tabs+1]={title=tr(k),value=k}
    end
    for _,v in ipairs(all) do if v.id==bar.state.iconSymbolId then p.selected=v end end
    p.tabs=tabs
    local function button(k,title,fn)
        local b=ISButton:new(0,0,1,1,title,p,function(_,btn)
            if active() and not p.dragging and not btn.detached then fn(btn) end
        end)
        b:initialise();p:addChild(b);b.key=k;Controls.paint(b,"flat")
        p.buttons[#p.buttons+1]=b
        return b
    end
    local function place(b,x,y,w,h)
        b:setX(x);b:setY(y);b:setWidth(w);b:setHeight(h)
    end
    local function bounds()
        local top=bar.y+bar.height+6
        return {x=6,y=top,w=map.width-12,h=map.height-top-6}
    end
    local entry=ISTextEntryBox:new("",0,0,100,28)
    entry:initialise();entry:instantiate();p:addChild(entry);p.entry=entry
    if entry.setMaxTextLength then entry:setMaxTextLength(128) end
    if entry.setPlaceholderText then entry:setPlaceholderText(tr("Search")) end
    entry.tooltip=tr("Search")
    local function refresh()
        local tab=tabs[p.tab]
        local rows={}
        local source=p.tab==3 and Catalog.recent() or all
        for _,v in ipairs(source) do
            local sourceMatch=p.source=="all" or v.source==p.source or v.packId==p.source
            local catMatch=not tab.value or tab.value==Catalog.semanticCategory(v) or tab.value==v.tab or tab.value==v.category
            local match=sourceMatch and (p.tab~=2 or Catalog.isFavorite(v.id)) and catMatch
            if match and p.query~="" then
                local tags=type(v.tags)=="table" and table.concat(v.tags," ") or tostring(v.tags or "")
                if v.tagsKey then tags=tags.." "..translate(v.tagsKey) end
                local q=v.id.." "..label(v).." "..category(v).." "..v.category.." "..(v.tab or "").." "..tags
                match=q:lower():find(p.query,1,true)~=nil
            end
            if match then rows[#rows+1]=v end
        end
        p.rows=rows;p.maxOffset=math.max(0,math.ceil(#rows/p.cols)-p.visibleRows)
        p.offset=math.max(0,math.min(p.offset,p.maxOffset))
        for i,b in ipairs(p.cells) do
            local v=rows[p.offset*p.cols+i]
            b.item=v;b.tex=texture(v)
            b.tooltip=v and (label(v).." / "..v.id.."  "..tr("Hint")) or nil
            b:setVisible(v~=nil and not p.collapsed)
        end
    end
    function p:onMouseWheel(delta)
        if not self.collapsed and delta~=0 then
            self.offset=self.offset+(delta>0 and 1 or -1)
            refresh()
        end
        return true
    end
    entry.onTextChange=function(box)
        p.query=(box:getText() or ""):lower();p.offset=0;refresh()
    end
    local function tile()
        local b=button("tile","",function(cell)
            if cell.item then
                p.selected=cell.item
                if not bar._packMode then
                    local id=cell.item.id
                    if bar.state:action("iconSymbol",id) and relayout and map._cmlCanvasToolbar==bar then relayout(bar) end
                end
            end
        end)
        function b:onRightMouseUp()
            if active() and self.item and not self.detached then
                Catalog.toggleFavorite(self.item.id);refresh()
            end
            return true
        end
        b.onRightMouseDown=swallow
        b.onMouseWheel=function(_,d) return p:onMouseWheel(d) end
        function b:render()
            local v=self.item
            if not v then return end
            local c=Theme.current().colors
            local bg=self.mouseOver and c.content3 or c.content2
            local ink=p.tint or Styles.quick(bar.state,"iconColor")
            local edge=c.borderStrong
            self:drawRect(1,1,self.width-2,self.height-2,1,bg.r,bg.g,bg.b)
            self:drawRectBorder(0,0,self.width,self.height,.8,edge.r,edge.g,edge.b)
            if p.selected==v then
                local fg=c.fgPrimary
                self:drawRectBorder(1,1,self.width-2,self.height-2,1,fg.r,fg.g,fg.b)
                self:drawRectBorder(2,2,self.width-4,self.height-4,1,fg.r,fg.g,fg.b)
            end
            image(self,v,self.tex,math.min(42,self.width-14,self.height-14),iconInk(v,ink))
            if v.overridden then text(self,tr("Override"),4,1,self.width-6,c.fgPrimary) end
            if Catalog.isFavorite(v.id) then
                self:drawRect(self.width-10,4,6,6,1,1,.64,.1)
            end
        end
        return b
    end
    local pad=12
    function p:layout()
        local safe=bounds()
        self.fh=Layout.getFontHeight(UIFont.Small)
        local h=math.max(30,self.fh+8)
        local head=Frame.titleHeight(self)
        self:setWidth(math.min(760,safe.w))
        self:setHeight(self.collapsed and head or math.min(490,safe.h))
        if not self.moved then self:setX(math.floor((map.width-self.width)/2));self:setY(safe.y) end
        Frame.clamp(self,safe)
        for _,b in ipairs(self.buttons) do b.detached=true;self:removeChild(b) end
        self.buttons={};self.cells={}
        self.sourceButtons={}
        local fold=button("fold","",function()
            p.collapsed=not p.collapsed;entry:unfocus();p:layout()
        end)
        fold.tooltip=tr(self.collapsed and "Expand" or "Collapse")
        function fold:render()
            local fg=Theme.current().colors.fgPrimary
            for i=0,4 do
                self:drawRect(math.floor(self.width/2)-5+i,math.floor(self.height/2)+(p.collapsed and 2-i or i-2),10-i*2,1,1,fg.r,fg.g,fg.b)
            end
        end
        place(fold,self.width-pad-2*(head-4)-5,2,head-4,head-4)
        entry:setVisible(not self.collapsed)
        if self.collapsed then return end
        local inner=self.width-2*pad
        local y=head+8
        local sources=Catalog.sources()
        local visibleSources=math.min(5,#sources)
        local sourceOverflow=#sources>visibleSources
        local sourceLeft=pad+(sourceOverflow and (h+4) or 0)
        local sourceAvail=inner-(sourceOverflow and 2*(h+4) or 0)
        local sourceW=math.max(40,math.floor((sourceAvail-((visibleSources-1)*4))/math.max(1,visibleSources)))
        self.sourceOffset=math.max(1,math.min(self.sourceOffset,#sources-visibleSources+1))
        if sourceOverflow then
            local prev=button("sourcePrev","<",function() p.sourceOffset=math.max(1,p.sourceOffset-1);p:layout() end)
            local next=button("sourceNext",">",function() p.sourceOffset=math.min(#sources-visibleSources+1,p.sourceOffset+1);p:layout() end)
            place(prev,pad,y,h,h);place(next,self.width-pad-h,y,h,h)
        end
        for i=0,visibleSources-1 do
            local source=sources[self.sourceOffset+i]
            local shownSource=sourceLabel(source)
            local b=button("source",Layout.truncateText(UIFont.Small,shownSource,sourceW-8),function()
                p.source=source.id;p.offset=0;p:layout()
            end)
            b.sourceId=source.id;b.tooltip=shownSource
            if p.source==source.id then Controls.paint(b,"selected") end
            place(b,sourceLeft+i*(sourceW+4),y,sourceW,h);self.sourceButtons[#self.sourceButtons+1]=b
        end
        y=y+h+5
        local x=self.width-pad
        local function tabButton(index,left,top,w)
            local option=tabs[index]
            local b=button("category",Layout.truncateText(UIFont.Small,option.title,w-14),function()
                p.tab=index;p.offset=0;p:layout()
            end)
            b.tooltip=option.title;b.tabIndex=index
            if index==p.tab then Controls.paint(b,"selected") end
            place(b,left,top,w,h)
        end
        for i=3,1,-1 do
            local width=math.min(math.floor(inner*.2),Layout.calcButtonWidth(tabs[i].title,66,22))
            x=x-width;tabButton(i,x,y,width);x=x-5
        end
        place(entry,pad,y,x-pad,h)
        y=y+h+6
        local n=math.max(1,math.floor((inner-2*(h+5))/math.max(110,self.fh*5)))
        local overflow=#tabs-3>n
        n=math.min(n,#tabs-3)
        if n>0 then
            local function shift(d)
                p.firstTab=math.max(4,math.min(#tabs-n+1,p.firstTab+d));p:layout()
            end
            x=pad
            if overflow then
                place(button("tabPrev","<",function() shift(-1) end),x,y,h,h)
                place(button("tabNext",">",function() shift(1) end),self.width-pad-h,y,h,h)
                x=x+h+5
            end
            self.firstTab=math.min(self.firstTab,#tabs-n+1)
            local step=math.floor((self.width-2*x+5)/n)
            for i=0,n-1 do tabButton(self.firstTab+i,x+i*step,y,step-5) end
            y=y+h+8
        end
        self.gridY=y
        self.footer=self.height-h-10
        self.detailsY=self.footer-self.fh-8
        local usable=self.detailsY-y-6
        self.cols=math.max(1,math.floor((inner-10)/66))
        self.visibleRows=math.max(1,math.floor(usable/62))
        local step=math.floor((inner-10)/self.cols)
        local row=math.floor(usable/self.visibleRows)
        self.gridHeight=row*self.visibleRows
        for i=0,self.cols*self.visibleRows-1 do
            local b=tile()
            self.cells[#self.cells+1]=b
            place(b,pad+(i%self.cols)*step,y+math.floor(i/self.cols)*row,step-5,row-5)
        end
        local applyTitle=bar._packMode and tr("Apply") or tr("Close")
        local apply=button("apply",applyTitle,function()
            if not bar._packMode then p:closePanel();return end
            if not p.selected or (bar.state.validateContext and not bar.state:validateContext()) then return end
            local id=p.selected.id
            if onPick then
                if onPick(id)~=false then p:closePanel() end
            else
                p:closePanel()
                if bar.state:action("iconSymbol",id) and relayout and map._cmlCanvasToolbar==bar then relayout(bar) end
            end
        end)
        local aw=Layout.calcButtonWidth(applyTitle,84,26)
        place(apply,self.width-pad-aw,self.footer,aw,h)
        self.apply=apply
        place(button("scrollUp","<",function() p:onMouseWheel(-1) end),apply.x-2*(h+5),self.footer,h,h)
        place(button("scrollDown",">",function() p:onMouseWheel(1) end),apply.x-h-5,self.footer,h,h)
        refresh()
    end
    function p:render()
        self:checkDrag()
        if self.collapsed then return end
        local c=Theme.current().colors
        local v=self.selected
        local line=tr("Details")
        if v then
            local meta=v.packId and Catalog.packMeta(v.packId)
            local source=meta and (directText(meta.nameKey) or meta.name or v.packId)
                or tr(v.source=="vanilla" and "Vanilla" or v.source=="third_party" and "ThirdParty" or "Registry")
            local status=not texture(v) and tr("Missing") or v.overridden and tr("Replaced") or tr("Ready")
            local size=v.displaySize or v.width or "?"
            line=label(v).."  /  "..source.."  /  "..tostring(size).."x"..tostring(v.displaySize or v.height or size).."  /  "..status
        end
        text(self,line,pad,self.detailsY,self.width-pad*2,c.fgPrimary)
        local first=#self.rows==0 and 0 or self.offset*self.cols+1
        local last=math.min(#self.rows,self.offset*self.cols+#self.cells)
        text(self,first.."-"..last.." / "..#self.rows.."     "..tr("Hint"),pad,self.footer+4,self.apply.x-2*self.apply.height-30,c.fgSecondary)
        if #self.rows==0 then text(self,tr("Empty"),pad,self.gridY+8,self.width-2*pad,c.fgSecondary) end
        if self.maxOffset>0 then
            local size=math.max(10,math.floor(self.gridHeight*self.visibleRows/(self.maxOffset+self.visibleRows)))
            local top=self.gridY+math.floor((self.gridHeight-size)*self.offset/self.maxOffset)
            local fg=c.fgSecondary
            self:drawRect(self.width-pad-5,self.gridY,4,self.gridHeight,.18,fg.r,fg.g,fg.b)
            self:drawRect(self.width-pad-5,top,4,size,.88,fg.r,fg.g,fg.b)
        end
    end
    function p:prerender()
        if not self.collapsed then self.tint=Styles.quick(bar.state,"iconColor") end
    end
    Frame.attachPopup(p,{key="canvas.iconCatalog",session=map,space="map",placement="free",
        getBounds=bounds,getTitle=function() return tr("Title") end,onClose=function() p:closePanel() end})
    Layout.dragMapPanel(p,map,function() return Frame.titleHeight(p) end,active,"iconCatalog")
    local move=p.onMouseMove
    function p:onMouseMove(dx,dy)
        move(self,dx,dy);Frame.clamp(self,bounds());return true
    end
    p.onMouseMoveOutside=p.onMouseMove
    map:addChild(p);bar.popup=p;p:layout()
    return p
end
function UI.openPack(map,state,onPick)
    if not map or not state or map._cmlPackIconBar then return nil end
    local anchor=map._cmlPackCanvasToolbar or map._cmlEditBanner
    local ay=anchor and (anchor.getY and anchor:getY() or anchor.y) or 0
    local ah=anchor and (anchor.getHeight and anchor:getHeight() or anchor.height) or 0
    local bar={map=map,state=state,popup=nil,_packMode=true,standardOnly=state.packContext and state.packContext.standardOnly==true,y=ay,height=ah}
    map._cmlPackIconBar=bar
    local p=UI.open(bar,nil,onPick)
    if not p then map._cmlPackIconBar=nil;return nil end
    local origClose=p.closePanel
    function p:closePanel()
        if origClose then origClose(self) end
        if map._cmlPackIconBar==bar then map._cmlPackIconBar=nil end
    end
    return p
end
return UI
