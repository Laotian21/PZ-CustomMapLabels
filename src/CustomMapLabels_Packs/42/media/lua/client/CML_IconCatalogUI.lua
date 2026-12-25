-- Map-local B42 symbol browser anchored as a cascading menu under the
-- iconLibrary toolbar button. Root lists icon packs tightly with full names
-- and right-aligned counts; hovering or clicking cascades the resizable grid
-- flyout whose size persists across canvas sessions.
local Catalog=require("CML_IconCatalog")
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Layout=require("CML_Packs_UIUtil")
local Styles=require("CML_CanvasStyles")
local translate=require("CML_GlyphFallback").translate
local UI={}
local function tr(k) return translate("UI_CML_IconCatalog_"..k) end
local function toolbar(k) return translate("UI_CML_BoardBar_"..k) end
local function clamp(v,lo,hi) return math.max(lo,math.min(v,hi)) end
local function measureText(s)
    local tm=getTextManager and getTextManager()
    if tm and tm.MeasureStringX then return tm:MeasureStringX(UIFont.Small,tostring(s or "")) end
    return #tostring(s or "")*8
end
local function truncateClean(value,width)
    local s=Layout.truncateText(UIFont.Small,value,width)
    if type(s)=="string" and s:sub(-3)=="..." then
        local head=s:sub(1,-4):gsub("%s+$","")
        if head~="" then return head.."..." end
    end
    return s
end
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
    w:drawText(truncateClean(value,width),x,y,c.r,c.g,c.b,1,UIFont.Small)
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
    local curIcon=Catalog.get(id)
    local displayName=curIcon and label(curIcon) or id
    add("iconLibrary",truncateClean(displayName,narrow and 76 or 148),nil,narrow and 110 or math.min(180,Layout.calcButtonWidth(displayName,96,34)))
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
    local tplTitle=(s.namedPreset and s.namedPresetName) or toolbar("templates")
    local tpl=command("templates",truncateClean(tplTitle,math.max(70,math.min(170,bar.map.width*.18))),nil,s.namedPreset and "selected" or "flat")
    list[#list+1]=tpl
    local pick=command("stylePick",nil,nil,s.stylePick and "selected" or "flat")
    list[#list+1]=pick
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
local function anchorButton(bar)
    for _,b in ipairs(bar.buttons or {}) do
        if b.key=="iconLibrary" then return b end
    end
end
local function place(b,x,y,w,h)
    b:setX(x);b:setY(y);b:setWidth(w);b:setHeight(h)
end
local function clearButtons(owner)
    Layout.dismissButtonHints(owner.buttons)
    for _,b in ipairs(owner.buttons or {}) do b.detached=true;owner:removeChild(b) end
    owner.buttons={}
end
function UI.open(bar,relayout,onPick)
    if bar.popup then return end
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    local map=bar.map
    local p=ISPanel:new(0,0,1,1)
    p:initialise();Controls.window(p)
    p.bar=bar;p.kind="iconCatalog";p.dropdown=false;p.isCascading=true
    p.buttons={};p.sourceButtons={};p.cells={};p.tab=1;p.firstTab=4;p.sourceOffset=1;p.offset=0;p.query="";p.drillIn=false
    p.onMouseDown,p.onMouseUp,p.onRightMouseDown,p.onRightMouseUp=swallow,swallow,swallow,swallow

    local fly=ISPanel:new(0,0,1,1)
    fly:initialise();Controls.window(fly)
    fly.bar=bar;fly.kind="iconCatalogFlyout";fly.buttons={};fly.cells={}
    fly.onMouseDown,fly.onMouseUp,fly.onRightMouseDown,fly.onRightMouseUp=swallow,swallow,swallow,swallow
    p.flyout=fly

    local function active()
        return bar.popup==p and ((bar._packMode and map._cmlPackIconBar==bar) or (not bar._packMode and map._cmlCanvasToolbar==bar))
    end
    local function persistSize(w,h)
        bar._iconCatalogSize={w=w,h=h}
        if Catalog.setCatalogSize then Catalog.setCatalogSize(w,h) end
    end
    local function stopResize(host)
        if host and host.resizing then
            host.resizing=nil
            if host.setCapture then host:setCapture(false) end
            persistSize(p.customW or host.width,p.customH or host.height)
        end
    end
    local entry=ISTextEntryBox:new("",0,0,100,28)
    entry:initialise();entry:instantiate();fly:addChild(entry)
    p.entry=entry;fly.entry=entry;p.entryHost=fly
    if entry.setMaxTextLength then entry:setMaxTextLength(128) end
    if entry.setPlaceholderText then entry:setPlaceholderText(tr("Search")) end
    entry.tooltip=tr("Search")

    function p:releasePopup()
        stopResize(fly);stopResize(p)
        if self.entry and self.entry.unfocus then self.entry:unfocus() end
        if self.flyout then
            clearButtons(self.flyout)
            self.flyout:setVisible(false)
            map:removeChild(self.flyout)
            self.flyout=nil
        end
    end
    function p:closePanel()
        if not active() then return end
        self:releasePopup()
        clearButtons(self)
        self:setVisible(false);map:removeChild(self);bar.popup=nil
        if bar._packMode and map._cmlPackIconBar==bar then map._cmlPackIconBar=nil end
    end

    local all=Catalog.refresh()
    if bar.standardOnly then
        local filtered={}
        for _,v in ipairs(all) do
            if (v.source=="vanilla" or v.source=="registry" or v.source=="third_party") and v.packId==nil then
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

    local function filteredSources()
        local sources=Catalog.sources()
        if bar.standardOnly then
            local kept={}
            for _,src in ipairs(sources) do
                if src.id=="all" or src.id=="vanilla" or src.id=="third_party" then kept[#kept+1]=src end
            end
            sources=kept
        end
        return sources
    end
    local function hasSource(list,id)
        for _,src in ipairs(list) do if src.id==id then return true end end
        return false
    end
    local initSources=filteredSources()
    local savedSource=Catalog.getLastSource and Catalog.getLastSource() or nil
    p.source=(savedSource and hasSource(initSources,savedSource)) and savedSource or "all"

    local savedSize=bar._iconCatalogSize or (Catalog.getCatalogSize and Catalog.getCatalogSize())
    p.customW=(savedSize and savedSize.w) or 680
    p.customH=(savedSize and savedSize.h) or 480

    local function addBtn(owner,k,title,fn)
        local b=ISButton:new(0,0,1,1,title,owner,function(_,btn)
            if active() and not btn.detached then fn(btn) end
        end)
        b:initialise();owner:addChild(b);b.key=k;Controls.paint(b,"flat")
        owner.buttons[#owner.buttons+1]=b
        return b
    end
    local function safeArea()
        local top=bar.y+bar.height+4
        return {x=6,y=top,w=math.max(200,map.width-12),h=math.max(180,map.height-top-6)}
    end
    local function minFlyBounds(safe)
        return math.min(380,safe.w),math.min(280,safe.h)
    end
    local function resizeMode(host,x,y)
        if type(x)~="number" or type(y)~="number" then return nil end
        local corner=22
        local edge=8
        local right=x>=host.width-corner and x<=host.width
        local bottom=y>=host.height-corner and y<=host.height
        if right and bottom then return "se" end
        if x>=host.width-edge and x<=host.width and y>38 and y<=host.height then return "e" end
        if y>=host.height-edge and y<=host.height and x>=0 and x<=host.width then return "s" end
    end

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
        local cols=math.max(1,p.cols or 1)
        local visRows=math.max(1,p.visibleRows or 1)
        p.rows=rows;p.maxOffset=math.max(0,math.ceil(#rows/cols)-visRows)
        p.offset=clamp(p.offset or 0,0,p.maxOffset)
        fly.rows,fly.maxOffset,fly.offset=p.rows,p.maxOffset,p.offset
        for i,b in ipairs(p.cells) do
            local v=rows[p.offset*cols+i]
            b.item=v;b.tex=texture(v)
            b.tooltip=v and (label(v).." / "..v.id.."  "..tr("Hint")) or nil
            b:setVisible(v~=nil)
        end
    end
    local function flipRows(delta)
        if delta==0 then return true end
        p.offset=clamp((p.offset or 0)+(delta>0 and 1 or -1),0,p.maxOffset or 0)
        refresh()
        return true
    end
    function p:onMouseWheel(delta)
        if delta==0 then return true end
        if self.narrow and self.drillIn then return flipRows(delta) end
        if self.sideOverflow then
            self.sourceOffset=clamp(self.sourceOffset+(delta>0 and 1 or -1),1,self.maxSourceOffset or 1)
            self:layout()
        end
        return true
    end
    function fly:onMouseWheel(delta) return flipRows(delta) end
    entry.onTextChange=function(box)
        p.query=(box:getText() or ""):lower();p.offset=0;refresh()
    end

    local function tile(owner)
        local b=addBtn(owner,"tile","",function(cell)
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
        b.onMouseWheel=function(_,d) return flipRows(d) end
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

    local function selectSource(id,fromClick)
        local changed=p.source~=id
        if changed then
            p.source=id;p.offset=0
            if Catalog.setLastSource then Catalog.setLastSource(id) end
        end
        if p.narrow and fromClick then
            p.drillIn=true
            p:layout()
        elseif changed then
            p:layout()
        end
    end

    local function packRow(owner,source,count)
        local fullName=sourceLabel(source)
        local countTag="("..tostring(count)..")"
        local b=addBtn(owner,"source","",function() selectSource(source.id,true) end)
        b.sourceId=source.id;b.packName=fullName;b.countTag=countTag
        b.tooltip=fullName.." "..countTag
        if p.source==source.id then Controls.paint(b,"selected") end
        local baseRender=b.render
        function b:render()
            if baseRender then baseRender(self) end
            local c=Theme.current().colors
            local sel=p.source==self.sourceId
            local fg=sel and (c.accent or c.fgPrimary) or c.fgPrimary
            local muted=sel and fg or c.fgSecondary
            local ty=math.floor((self.height-Layout.getFontHeight(UIFont.Small))/2)
            local arrowW=measureText(">")
            local cntW=measureText(self.countTag)
            local rightPad=8
            local arrowX=self.width-rightPad-arrowW
            local cntX=arrowX-6-cntW
            local nameLimit=math.max(24,cntX-14)
            self:drawText(truncateClean(self.packName,nameLimit),10,ty,fg.r,fg.g,fg.b,1,UIFont.Small)
            self:drawText(self.countTag,cntX,ty,muted.r,muted.g,muted.b,.92,UIFont.Small)
            self:drawText(">",arrowX,ty,muted.r,muted.g,muted.b,.92,UIFont.Small)
        end
        local baseMove=b.onMouseMove
        function b:onMouseMove(dx,dy)
            if baseMove then baseMove(self,dx,dy) end
            if not self.detached and self.mouseOver and active() and not p.narrow then
                p.hoverSource=self.sourceId
            end
        end
        return b
    end

    local function buildBrowser(host,sources,srcCounts,showBack)
        clearButtons(host)
        p.cells={};fly.cells=p.cells
        local pad=10
        local fh=p.fh
        local h=math.max(28,fh+8)
        local topY=pad
        local activeSourceObj
        for _,src in ipairs(sources) do if src.id==p.source then activeSourceObj=src;break end end
        local headerTitle=activeSourceObj and (sourceLabel(activeSourceObj).."  ("..tostring(srcCounts[activeSourceObj.id] or 0)..")") or tr("Title")
        host.headerTitle=headerTitle
        host.headerY=topY+math.floor((h-fh)/2)
        if showBack then
            local backText="< "..toolbar("menuReturn")
            local bw=Layout.calcButtonWidth(backText,76,22)
            local backBtn=addBtn(host,"menuReturn",backText,function()
                p.drillIn=false;p:layout()
            end)
            Controls.paint(backBtn,"selected")
            place(backBtn,pad,topY,bw,h)
            host.headerX=pad+bw+10
        else
            host.headerX=pad
        end
        local closeX=addBtn(host,"closeHeader","x",function() p:closePanel() end)
        closeX.tooltip=tr("Close")
        place(closeX,host.width-pad-h,topY,h,h)
        host.closeButton=closeX;p.closeButton=closeX
        host.headerMaxW=math.max(40,closeX.x-host.headerX-8)

        local y=topY+h+6
        local mainX=pad
        local mainW=math.max(140,host.width-pad*2)
        local x=host.width-pad
        local function tabButton(index,left,top,w)
            local option=tabs[index]
            local b=addBtn(host,"category",truncateClean(option.title,w-12),function()
                p.tab=index;p.offset=0;p:layout()
            end)
            b.tooltip=option.title;b.tabIndex=index
            if index==p.tab then Controls.paint(b,"selected") end
            place(b,left,top,w,h)
        end
        for i=3,1,-1 do
            local width=math.min(math.floor(mainW*.24),Layout.calcButtonWidth(tabs[i].title,58,18))
            x=x-width;tabButton(i,x,y,width);x=x-5
        end
        if p.entryHost~=host then
            if p.entryHost then p.entryHost:removeChild(entry) end
            host:addChild(entry)
            p.entryHost=host
        end
        entry:setVisible(true)
        place(entry,mainX,y,math.max(60,x-mainX),h)
        y=y+h+6

        local n=math.max(1,math.floor((mainW-2*(h+5))/math.max(82,fh*4.4)))
        local overflow=#tabs-3>n
        n=math.min(n,#tabs-3)
        if n>0 then
            local function shift(d)
                p.firstTab=clamp(p.firstTab+d,4,#tabs-n+1);p:layout()
            end
            local tx=mainX
            local tabSpan=mainW
            if overflow then
                place(addBtn(host,"tabPrev","<",function() shift(-n) end),tx,y,h,h)
                place(addBtn(host,"tabNext",">",function() shift(n) end),host.width-pad-h,y,h,h)
                tx=tx+h+5;tabSpan=mainW-2*(h+5)
            end
            p.firstTab=math.min(p.firstTab,#tabs-n+1)
            local step=math.floor((tabSpan+5)/n)
            for i=0,n-1 do tabButton(p.firstTab+i,tx+i*step,y,step-5) end
            y=y+h+6
        end

        local footer=host.height-h-pad
        local detailsY=footer-fh-6
        host.footer=footer;host.detailsY=detailsY;host.gridY=y;host.gridX=mainX
        local usable=math.max(54,detailsY-y-6)
        local gridW=math.max(58,mainW-10)
        local cols=math.max(1,math.floor(gridW/62))
        local visibleRows=math.max(1,math.floor(usable/58))
        p.cols=cols;p.visibleRows=visibleRows
        fly.cols=cols;fly.visibleRows=visibleRows
        local cellStep=math.floor(gridW/cols)
        local rowStep=math.floor(usable/visibleRows)
        host.gridHeight=rowStep*visibleRows
        for i=0,cols*visibleRows-1 do
            local b=tile(host)
            p.cells[#p.cells+1]=b
            place(b,mainX+(i%cols)*cellStep,y+math.floor(i/cols)*rowStep,cellStep-4,rowStep-4)
        end

        local applyTitle=bar._packMode and tr("Apply") or tr("Close")
        local apply=addBtn(host,"apply",applyTitle,function()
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
        local aw=math.min(math.max(60,host.width-pad*2-2*(h+5)-20),Layout.calcButtonWidth(applyTitle,78,24))
        local rightPad=pad+14
        place(apply,host.width-rightPad-aw,footer,aw,h)
        host.apply=apply;p.apply=apply
        local pageStep=math.max(1,visibleRows)
        place(addBtn(host,"scrollUp","<",function()
            p.offset=math.max(0,(p.offset or 0)-pageStep);refresh()
        end),math.max(pad,apply.x-2*(h+5)),footer,h,h)
        place(addBtn(host,"scrollDown",">",function()
            p.offset=math.min(p.maxOffset or 0,(p.offset or 0)+pageStep);refresh()
        end),math.max(pad+h+5,apply.x-h-5),footer,h,h)
        refresh()
    end

    local function renderBrowser(host)
        local c=Theme.current().colors
        if host.headerTitle then
            text(host,host.headerTitle,host.headerX or 10,host.headerY or 12,host.headerMaxW or (host.width-48),c.fgPrimary)
        end
        local v=p.selected
        local line=tr("Details")
        if v then
            local meta=v.packId and Catalog.packMeta(v.packId)
            local source=meta and (directText(meta.nameKey) or meta.name or v.packId)
                or tr(v.source=="vanilla" and "Vanilla" or v.source=="third_party" and "ThirdParty" or "Registry")
            local status=not texture(v) and tr("Missing") or v.overridden and tr("Replaced") or tr("Ready")
            local size=v.displaySize or v.width or "?"
            line=label(v).."  /  "..source.."  /  "..tostring(size).."x"..tostring(v.displaySize or v.height or size).."  /  "..status
        end
        local pad=10
        text(host,line,pad,host.detailsY,host.width-pad*2,c.fgPrimary)
        local pageRows=math.max(1,p.visibleRows or 1)
        local totalRows=math.max(1,math.ceil(#(p.rows or {})/math.max(1,p.cols or 1)))
        local totalPages=math.max(1,math.ceil(totalRows/pageRows))
        local curPage=math.min(totalPages,math.floor((p.offset or 0)/pageRows)+1)
        local first=#(p.rows or {})==0 and 0 or (p.offset or 0)*(p.cols or 1)+1
        local last=math.min(#(p.rows or {}),(p.offset or 0)*(p.cols or 1)+#(p.cells or {}))
        local pageTag=translate("UI_CML_IconCatalog_PageInfo",curPage,totalPages)
        local footerLim=host.apply and (host.apply.x-2*host.apply.height-24) or (host.width-120)
        text(host,pageTag.."  ("..first.."-"..last.." / "..#(p.rows or {})..")   "..tr("Hint"),pad,host.footer+4,math.max(40,footerLim),c.fgSecondary)
        if #(p.rows or {})==0 then text(host,tr("Empty"),host.gridX or pad,(host.gridY or 40)+8,host.width-pad*2,c.fgSecondary) end
        if (p.maxOffset or 0)>0 then
            local size=math.max(10,math.floor(host.gridHeight*p.visibleRows/(p.maxOffset+p.visibleRows)))
            local top=host.gridY+math.floor((host.gridHeight-size)*p.offset/p.maxOffset)
            local fg=c.fgSecondary
            host:drawRect(host.width-pad-4,host.gridY,4,host.gridHeight,.18,fg.r,fg.g,fg.b)
            host:drawRect(host.width-pad-4,top,4,size,.88,fg.r,fg.g,fg.b)
        end
        local mx,my=host.getMouseX and host:getMouseX(),host.getMouseY and host:getMouseY()
        local hot=host.resizing~=nil or resizeMode(host,mx,my)~=nil
        local gc=hot and (c.accent or c.fgPrimary) or c.fgSecondary
        for i=1,3 do
            local span=i*4
            for step=0,span-1 do
                host:drawRect(host.width-4-span+step,host.height-4-step,1,1,hot and .95 or .7,gc.r,gc.g,gc.b)
            end
        end
    end

    local function attachResize(host)
        function host:onMouseDown(x,y)
            local mode=active() and resizeMode(self,x,y)
            if mode then
                local mx=map.getMouseX and map:getMouseX() or (self.x+(x or 0))
                local my=map.getMouseY and map:getMouseY() or (self.y+(y or 0))
                self.resizing={mode=mode,mx=mx,my=my,w=self.width,h=self.height}
                if self.setCapture then self:setCapture(true) end
                return true
            end
            return true
        end
        function host:onMouseMove(dx,dy)
            if not self.resizing then return true end
            if isMouseButtonDown and not isMouseButtonDown(0) then
                stopResize(self)
                return true
            end
            local safe=safeArea()
            local minW,minH=minFlyBounds(safe)
            local maxW=math.max(minW,safe.x+safe.w-self.x)
            local maxH=math.max(minH,safe.y+safe.h-self.y)
            local r=self.resizing
            local mx=map.getMouseX and map:getMouseX() or (r.mx+(dx or 0))
            local my=map.getMouseY and map:getMouseY() or (r.my+(dy or 0))
            local nw=r.mode=="s" and r.w or math.floor(clamp(r.w+(mx-r.mx),minW,maxW))
            local nh=r.mode=="e" and r.h or math.floor(clamp(r.h+(my-r.my),minH,maxH))
            if nw~=self.width or nh~=self.height then
                p.customW,p.customH=nw,nh
                bar._iconCatalogSize={w=nw,h=nh}
                p:layout()
            end
            return true
        end
        function host:onMouseUp()
            if self.resizing then stopResize(self) end
            return true
        end
        host.onMouseMoveOutside=host.onMouseMove
        host.onMouseUpOutside=host.onMouseUp
    end
    attachResize(fly)

    function p:layout()
        if bar.popup~=self then return end
        local safe=safeArea()
        self.fh=Layout.getFontHeight(UIFont.Small)
        local rowH=math.max(28,self.fh+8)
        local rowStep=rowH+4
        local sources=filteredSources()
        if not hasSource(sources,self.source) then self.source="all" end
        local srcCounts={all=#all}
        for _,v in ipairs(all) do
            if v.source then srcCounts[v.source]=(srcCounts[v.source] or 0)+1 end
            if v.packId then srcCounts[v.packId]=(srcCounts[v.packId] or 0)+1 end
        end

        -- Measure exact root width from full pack name + count + chevron (no artificial 188px cap).
        local arrowW=measureText(">")
        local rootW=186
        local maxRootW=math.min(360,math.max(186,math.floor(safe.w*0.36)))
        for _,src in ipairs(sources) do
            local nameW=measureText(sourceLabel(src))
            local cntW=measureText("("..tostring(srcCounts[src.id] or 0)..")")
            rootW=math.max(rootW,math.ceil(nameW+cntW+arrowW+56))
        end
        rootW=math.min(maxRootW,rootW)

        local b=anchorButton(bar)
        local anchorX=b and (bar.x+b.x) or safe.x
        local anchorY=b and (bar.y+b.y+b.height+4) or safe.y
        local rootX=clamp(anchorX,safe.x,safe.x+safe.w-rootW)
        local rootY=clamp(anchorY,safe.y,math.max(safe.y,map.height-rowH-24))

        local minFlyW,minFlyH=minFlyBounds(safe)
        local gap=4
        local rightAvail=(safe.x+safe.w)-(rootX+rootW+gap)
        local leftAvail=(rootX-gap)-safe.x
        self.narrow=(map.width<=800) or (rightAvail<minFlyW and leftAvail<minFlyW)

        clearButtons(self)
        self.sourceButtons={}
        self.sourceListCount=#sources

        if self.narrow and self.drillIn then
            fly:setVisible(false)
            local w=math.min(safe.w,math.max(minFlyW,self.customW or 560))
            local h=math.min(safe.h,math.max(minFlyH,self.customH or 440))
            place(self,clamp(rootX,safe.x,safe.x+safe.w-w),clamp(rootY,safe.y,safe.y+safe.h-h),w,h)
            buildBrowser(self,sources,srcCounts,true)
            return
        end

        -- Root pack menu tightly wraps the actual number of packs with zero blank bottom space.
        local availH=math.max(rowH+16,safe.y+safe.h-rootY)
        local cap=math.max(1,math.floor((availH-12+4)/rowStep))
        local overflow=#sources>cap
        if overflow then cap=math.max(1,math.floor((availH-12-rowStep+4)/rowStep)) end
        self.sideOverflow=overflow
        self.maxSourceOffset=math.max(1,#sources-cap+1)
        self.sourceOffset=clamp(self.sourceOffset,1,self.maxSourceOffset)
        self.sourceVisibleCount=math.min(cap,#sources)
        local shownRows=math.min(cap,#sources-self.sourceOffset+1)
        local rootH=12+shownRows*rowStep-4+(overflow and rowStep or 0)
        rootY=clamp(rootY,safe.y,math.max(safe.y,safe.y+safe.h-rootH))
        place(self,rootX,rootY,rootW,rootH)
        self.sideW=rootW

        local sy=6
        for i=0,shownRows-1 do
            local src=sources[self.sourceOffset+i]
            if not src then break end
            local rowBtn=packRow(self,src,srcCounts[src.id] or 0)
            place(rowBtn,6,sy,rootW-12,rowH)
            self.sourceButtons[#self.sourceButtons+1]=rowBtn
            sy=sy+rowStep
        end
        if overflow then
            local half=math.floor((rootW-16)/2)
            local prev=addBtn(self,"sourcePrev","<",function()
                self.sourceOffset=math.max(1,self.sourceOffset-cap);self:layout()
            end)
            local next=addBtn(self,"sourceNext",">",function()
                self.sourceOffset=math.min(self.maxSourceOffset,self.sourceOffset+cap);self:layout()
            end)
            prev:setEnable(self.sourceOffset>1)
            next:setEnable(self.sourceOffset<self.maxSourceOffset)
            place(prev,6,sy,half,rowH);place(next,6+half+4,sy,rootW-12-half-4,rowH)
        end

        if self.narrow then
            fly:setVisible(false)
            entry:setVisible(false)
            return
        end

        -- Cascading flyout docked cleanly beside the root pack menu.
        local flyAvailW=rightAvail>=minFlyW and rightAvail or leftAvail
        local flyW=clamp(self.customW or 680,minFlyW,math.max(minFlyW,flyAvailW))
        local flyH=clamp(self.customH or 480,minFlyH,math.max(minFlyH,safe.y+safe.h-rootY))
        local flyX=rightAvail>=minFlyW and (rootX+rootW+gap) or (rootX-gap-flyW)
        local flyY=clamp(rootY,safe.y,math.max(safe.y,safe.y+safe.h-flyH))
        fly:setVisible(true)
        place(fly,flyX,flyY,flyW,flyH)
        buildBrowser(fly,sources,srcCounts,false)
    end

    local pBasePre=p.prerender
    function p:prerender()
        if pBasePre then pBasePre(self) end
        self.tint=Styles.quick(bar.state,"iconColor")
    end
    function p:render()
        local hovered=self.hoverSource
        self.hoverSource=nil
        if hovered and not self.narrow then selectSource(hovered,false) end
        if self.narrow and self.drillIn then renderBrowser(self) end
    end
    local flyBasePre=fly.prerender
    function fly:prerender()
        if self.visible==false or (self.isVisible and not self:isVisible()) then return end
        if flyBasePre then flyBasePre(self) end
        if self.resizing and isMouseButtonDown and not isMouseButtonDown(0) then
            stopResize(self)
        end
        p.tint=Styles.quick(bar.state,"iconColor")
    end
    function fly:render()
        if self.visible==false or (self.isVisible and not self:isVisible()) then return end
        renderBrowser(self)
    end

    function p:key(key,release)
        if not active() then return false end
        local esc=(Keyboard and Keyboard.KEY_ESCAPE) or 1
        if key==esc then
            if not release then
                bar.consume=key
                if self.narrow and self.drillIn then self.drillIn=false;self:layout()
                else self:closePanel() end
            end
            return true
        end
        if release then return true end
        if self.entry and self.entry.isFocused and self.entry:isFocused() then return true end
        local leftKey=(Keyboard and Keyboard.KEY_LEFT) or 203
        local rightKey=(Keyboard and Keyboard.KEY_RIGHT) or 205
        local pgUp=(Keyboard and Keyboard.KEY_PRIOR) or 201
        local pgDn=(Keyboard and Keyboard.KEY_NEXT) or 209
        local step=math.max(1,self.visibleRows or 1)
        if key==leftKey or key==pgUp then
            self.offset=math.max(0,(self.offset or 0)-step);refresh();return true
        elseif key==rightKey or key==pgDn then
            self.offset=math.min(self.maxOffset or 0,(self.offset or 0)+step);refresh();return true
        end
        return false
    end

    map:addChild(p)
    map:addChild(fly)
    bar.popup=p
    p:layout()
    return p
end
return UI
