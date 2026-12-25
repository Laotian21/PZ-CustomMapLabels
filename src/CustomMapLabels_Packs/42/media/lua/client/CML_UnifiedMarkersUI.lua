-- Unified marker overview. Providers are read-only and every mutation is an
-- explicit ownership-routed action.
local Overview=require("CML_UnifiedMarkers")
local Frame=require("CML_DialogFrame")
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Layout=require("CML_TextLayout")
local UI={}
local function tr(k) return getText("UI_CML_Overview_"..k) end
local sourceLabels={canvas="Canvas",vanilla_note="VanillaNote",vanilla_icon="VanillaIcon",pack="Pack"}
local typeLabels={text="Text",icon="Icon",shape="Shape"}
local actionLabels={inspect="Inspect",locate="Locate",copy_to_canvas="Copy",edit_original="EditOriginal",open_pack="OpenPack",override_canvas="OverrideCanvas"}
local function sourceLabel(source) return tr(sourceLabels[source] or "Unknown") end
local function rowLabel(row)
    local summary=tostring(row.text or row.kind or row.type or "")
    if row._showUid and row.uid then
        local uid=tostring(row.uid):gsub("^.*:","")
        summary=summary.." ["..uid:sub(1,12).."]"
    end
    return sourceLabel(row.source).." - "..summary
end
local function close(map,p)
    if map._cmlUnifiedMarkers==p then
        Frame.dispose(p,"close");p:setVisible(false);map:removeChild(p);map._cmlUnifiedMarkers=nil
    end
end
local function canvasRows(bar)
    local out={};local s=bar.state
    for _,v in ipairs(s.controller.doc.items or {}) do
        out[#out+1]={id=v.id,uid=v.id,source="canvas",type=v.kind,x=v.x or v.cx,y=v.y or v.cy,
            text=v.text or v.symbolId or v.kind,editable=true,locatable=true}
    end
    return out
end
local function nativeRows(map)
    local out={};local mapApi=map and map.mapAPI;local api=mapApi
    if mapApi and mapApi.getSymbolsAPIv2 then
        local ok,v=pcall(function() return mapApi:getSymbolsAPIv2() end)
        if ok and v then api=v end
    end
    if not api or not api.getSymbolCount or not api.getSymbolByIndex then return out end
    local ok,n=pcall(function() return api:getSymbolCount() end)
    if not ok or type(n)~="number" then return out end
    for i=0,n-1 do
        local good,sym=pcall(function() return api:getSymbolByIndex(i) end)
        if good and sym then
            local function call(name,default)
                local ok,found,v=pcall(function()
                    local fn=sym[name]
                    if type(fn)~="function" then return false end
                    return true,fn(sym)
                end)
                if ok and found then return v end
                return default
            end
            local user=call("isUserDefined",nil)
            local shared=call("isShared",nil)
            -- Unknown ownership is protected and omitted from this overview.
            if user==true and shared==false then
                local kind=call("isTexture",false) and "icon" or "text"
                local id=kind=="icon" and call("getSymbolID",nil) or call("getTranslatedText",nil) or call("getUntranslatedText",nil)
                id=id or ("native_"..i)
                local x=call("getWorldX",nil);local y=call("getWorldY",nil)
                local rec,snapshot=nil,nil
                if kind=="text" then
                    local okBridge,Bridge=pcall(require,"CML_NoteBridge")
                    if okBridge and Bridge and Bridge.readNative then rec=Bridge.readNative(api,sym) end
                else
                    local okExport,Exporter=pcall(require,"CML_PackExporter")
                    if okExport and Exporter and Exporter.extractSymbolSnapshot then
                        snapshot=Exporter.extractSymbolSnapshot(api,sym,i,{keepRawColor=true,includeShared=false})
                    end
                end
                out[#out+1]={id=tostring(id),uid="native:"..tostring(i),source=kind=="icon" and "vanilla_icon" or "vanilla_note",type=kind,x=x,y=y,text=tostring(id),locatable=true,record=rec,snapshot=snapshot,symbol=sym,index=i}
            end
        end
    end
    return out
end
local function packRows(map)
    local out={}
    local ok,Pack=pcall(require,"CML_PackManager")
    local okE,Engine=pcall(require,"CML_Engine")
    if ok and okE and Pack and Pack.collectActiveSymbols and Engine and Engine.buildActivatedModsIndex then
        local input=Engine.buildActivatedModsIndex()
        for _,row in ipairs(Pack.collectActiveSymbols(input,map) or {}) do
            local v=row.symbol or {}
            out[#out+1]={id=v.id or row.uid,origId=v.id,packUid=row.uid,uid=(row.packId or "").."/"..(row.regionId or "").."/"..(row.uid or ""),
                source="pack",packId=row.packId,regionId=row.regionId,symbol=v,type=v.kind=="texture" and "icon" or v.kind or "text",
                x=v.x,y=v.y,text=v.text or v.symbolId or row.uid,locatable=true}
        end
    end
    return out
end
local function allRows(bar,opts)
    opts=opts or {}
    if opts.rows then return Overview.collect({rows=opts.rows}) end
    return Overview.collect({canvas=canvasRows(bar),
        vanillaNotes=nativeRows(bar.map),vanillaIcons=opts.vanillaIcons or {},packs=opts.packs or packRows(bar.map)})
end
function UI.open(bar,opts)
    local map=bar.map
    if map._cmlUnifiedMarkers then close(map,map._cmlUnifiedMarkers) end
    local p=ISPanel:new(0,0,1,1);p:initialise();p.bar=bar;p.rows={};p.query="";p.source="";p.kind="";p.viewportOnly=false;p.page=1;p.pageSize=10
    p.closePanel=function(self) close(map,self) end
    p.onMouseDown=function() return true end;p.onMouseUp=function() return true end
    p.onRightMouseDown=function() return true end;p.onRightMouseUp=function() return true end
    local barBottom=(bar.y or 0)+(bar.height or 0)
    local availableHeight=math.max(300,map.height-barBottom-16)
    p:setWidth(math.min(680,map.width-24));p:setHeight(math.min(560,availableHeight));p:setX(math.floor((map.width-p.width)/2));p:setY(math.max(barBottom+8,math.floor((map.height-p.height)/2)))
    Controls.window(p)
    Frame.attachPopup(p,{key="unifiedMarkers",session=map,space="map",placement="free",headerHeight=38,
        getAvoidRects=function() return {{x=bar.x or 0,y=bar.y or 0,w=bar.width or 0,h=bar.height or 0,space="map"}} end,
        onClose=function() close(map,p) end})
    local contentX,contentW=12,p.width-24
    local font=UIFont and UIFont.Small
    local gap=6
    local function placeRow(specs,startY,height)
        local rows={{}}
        local rowW=0
        for _,spec in ipairs(specs) do
            local natural=math.max(spec.min or 48,math.ceil(Layout.measureTextWidth(font,spec.label))+18)
            if rowW>0 and rowW+gap+natural>contentW then
                rows[#rows+1]={};rowW=0
            end
            spec.width=math.min(natural,contentW)
            rows[#rows][#rows[#rows]+1]=spec
            rowW=rowW+(rowW>0 and gap or 0)+spec.width
        end
        local y=startY
        for _,row in ipairs(rows) do
            local x=contentX
            for _,spec in ipairs(row) do
                local title=spec.label
                if Layout.measureTextWidth(font,title)>spec.width-10 then
                    title=Layout.truncateText(font,title,spec.width-10)
                end
                local b=ISButton:new(x,y,spec.width,height,title,p,function()
                    spec.fn();return true
                end)
                b:initialise();p:addChild(b);Controls.paint(b,"flat");spec.button=b
                x=x+spec.width+gap
            end
            y=y+height+4
        end
        return y-4
    end
    local sourceSpecs={
        {key="",label=tr("All"),min=52,fn=function() p.source="" end},
        {key="canvas",label=tr("Canvas"),min=52,fn=function() p.source="canvas" end},
        {key="vanilla_note",label=tr("VanillaNote"),min=72,fn=function() p.source="vanilla_note" end},
        {key="vanilla_icon",label=tr("VanillaIcon"),min=72,fn=function() p.source="vanilla_icon" end},
        {key="pack",label=tr("Pack"),min=52,fn=function() p.source="pack" end},
    }
    local sourceBottom=placeRow(sourceSpecs,44,28)
    local entryY=sourceBottom+8
    local entry=ISTextEntryBox:new("",contentX,entryY,math.min(260,contentW),28);entry:initialise();entry:instantiate();p:addChild(entry);p.entry=entry
    if entry.setMaxTextLength then entry:setMaxTextLength(128) end
    local typeSpecs={
        {key="",label=tr("AllTypes"),min=72,fn=function() p.kind="" end},
        {key="text",label=tr("Text"),min=52,fn=function() p.kind="text" end},
        {key="icon",label=tr("Icon"),min=52,fn=function() p.kind="icon" end},
        {key="shape",label=tr("Shape"),min=82,fn=function() p.kind="shape" end},
    }
    local typeBottom=placeRow(typeSpecs,entryY+36,24)
    local viewY=typeBottom+4
    local viewW=math.min(contentW,math.max(96,math.ceil(Layout.measureTextWidth(font,tr("Viewport")))+18))
    local rebuild
    local view=ISButton:new(contentX,viewY,viewW,24,tr("Viewport"),p,function() p.viewportOnly=not p.viewportOnly;rebuild() end)
    view:initialise();p:addChild(view);Controls.paint(view,"flat")
    local listY=viewY+32
    local themeC=Theme.current().colors
    local actionPanel=ISPanel:new(contentX,p.height-64,contentW,28);actionPanel:initialise();p:addChild(actionPanel);p.actionPanel=actionPanel
    actionPanel.backgroundColor={r=themeC.content2.r,g=themeC.content2.g,b=themeC.content2.b,a=.95}
    actionPanel.borderColor={r=themeC.borderStrong.r,g=themeC.borderStrong.g,b=themeC.borderStrong.b,a=.75}
    local list=ISScrollingListBox:new(contentX,listY,contentW,math.max(80,p.height-listY-72));list:initialise();p:addChild(list);p.list=list
    list.backgroundColor={r=themeC.content2.r,g=themeC.content2.g,b=themeC.content2.b,a=.96}
    list.borderColor={r=themeC.borderStrong.r,g=themeC.borderStrong.g,b=themeC.borderStrong.b,a=.85}
    local rowFh=Layout.getFontHeight and Layout.getFontHeight(font) or 18
    list.itemheight=math.max(map.width<900 and 56 or 44,rowFh*2+12)
    list.doDrawItem=function(box,y,item,alt)
        local c=Theme.current().colors
        local bg=(box.selected==item.index) and c.content3 or (alt and c.content2 or c.content1)
        if box.drawRect then
            box:drawRect(0,y,box.width,box.itemheight,.95,bg.r,bg.g,bg.b)
            box:drawRect(0,y+box.itemheight-1,box.width,1,.35,c.borderStrong.r,c.borderStrong.g,c.borderStrong.b)
        end
        local fh=Layout.getFontHeight and Layout.getFontHeight(UIFont.Small) or 18
        box:drawText(item.text,10,y+4,c.fgPrimary.r,c.fgPrimary.g,c.fgPrimary.b,1,UIFont.Small)
        local row=item.item
        local sub=row and tr(typeLabels[row.type] or "Unknown") or ""
        if row and row.x and row.y then sub=sub.."  ("..tostring(math.floor(row.x))..", "..tostring(math.floor(row.y))..")" end
        if row then
            local extra=row.layerId or row.layerID or row.packId or row.regionId
            if extra then sub=sub.."  "..tostring(extra) end
        end
        if sub~="" then box:drawText(sub,10,y+fh+6,c.fgSecondary.r,c.fgSecondary.g,c.fgSecondary.b,1,UIFont.Small) end
        return y+box.itemheight
    end
    rebuild=function()
        list:clear();p.rows=Overview.filter(allRows(bar,opts),{query=p.query,sources=p.source~="" and {[p.source]=true} or nil,types=p.kind~="" and {[p.kind]=true} or nil,viewportOnly=p.viewportOnly,viewport=opts and opts.viewport})
        local seen={}
        for _,row in ipairs(p.rows) do
            local coord=(row.x and row.y) and (tostring(math.floor(row.x))..","..tostring(math.floor(row.y))) or ""
            local key=tostring(row.text or row.symbolId or row.kind or "").."|"..coord
            seen[key]=(seen[key] or 0)+1
        end
        for _,row in ipairs(p.rows) do
            local coord=(row.x and row.y) and (tostring(math.floor(row.x))..","..tostring(math.floor(row.y))) or ""
            local key=tostring(row.text or row.symbolId or row.kind or "").."|"..coord
            row._showUid=seen[key] and seen[key]>1
        end
        for _,row in ipairs(p.rows) do list:addItem(rowLabel(row),row) end
        p.page=1
    end
    local function rebuildActions(row)
        if actionPanel.clearChildren then actionPanel:clearChildren() else
            for i=#(actionPanel.children or {}),1,-1 do actionPanel:removeChild(actionPanel.children[i]) end
        end
        if not row then
            actionPanel.render=function(self)
                local c=Theme.current().colors
                self:drawText(tr("SelectHint"),8,7,c.fgSecondary.r,c.fgSecondary.g,c.fgSecondary.b,1,UIFont.Small)
            end
            return
        end
        actionPanel.render=nil
        local handlers=(opts and opts.handlers) or {}
        if not handlers.locate then handlers.locate=function(r)
            if r.x and r.y and map.mapAPI and map.mapAPI.centerOn then return pcall(function() map.mapAPI:centerOn(r.x,r.y) end) end
            return false
        end end
        if not handlers.inspect then handlers.inspect=function(r)
            if r.source=="canvas" and bar.state and bar.state.action then
                local ok=bar.state:action("properties",r.id)
                if ok then return true end
                return bar.state:action("inspect",r.id)
            end
            return false
        end end
        if not handlers.copy_to_canvas then handlers.copy_to_canvas=function(r)
            if r.source=="vanilla_icon" and r.snapshot and bar.state and bar.state.controller then
                local s=r.snapshot
                local draft={kind="icon",symbolId=s.symbolId,x=s.x,y=s.y,layerId="default",
                    style={ink={r=s.r,g=s.g,b=s.b,a=s.a},scale=s.scale,rotation=s.rotation,
                        anchorX=s.anchorX,anchorY=s.anchorY,matchPerspective=s.matchPerspective,applyZoom=s.applyZoom,
                        minZoom=s.minZoom,maxZoom=s.maxZoom}}
                if bar.state.controller:create(draft) then bar.state:changed();return true end
            elseif r.source=="vanilla_note" and r.record and bar.state then
                local ok,Bridge=pcall(require,"CML_NoteBridge")
                if ok and Bridge and Bridge.take then return Bridge.take(bar.state,r.record,"copy")==true end
            end
            return false
        end end
        if not handlers.edit_original then handlers.edit_original=function(r)
            if (r.source=="vanilla_note" or r.source=="vanilla_icon") and r.x and r.y then
                local ok,Runtime=pcall(require,"CML_CanvasRuntime")
                if ok and Runtime and Runtime.close then
                    local closed=Runtime.close(map)
                    if closed==false then return false end
                end
                if map.mapAPI and map.mapAPI.centerOn then pcall(function() map.mapAPI:centerOn(r.x,r.y) end) end
                local symbols=map.symbolsUI
                if symbols and symbols.setCurrentTool and symbols.tools and symbols.tools.EditAnnotation then
                    symbols:setCurrentTool(symbols.tools.EditAnnotation)
                    return true
                end
            end
            return false
        end end
        if not handlers.open_pack then handlers.open_pack=function(r)
            local Session=require("CML_PackSession")
            if r.packId and r.regionId then
                if p and p.closePanel then p:closePanel() end
                return Session.open(map,r.packId,r.regionId,{focusUid=r.origId or r.id or r.packUid})~=nil
            end
            return false
        end end
        if not handlers.override_canvas then handlers.override_canvas=function(r)
            local state=map._cmlCanvasRuntime
            if not state or not state.controller or not r.symbol then return false end
            local s=r.symbol
            local item={kind=s.kind=="texture" and "icon" or "text",x=s.x,y=s.y,layerId="default"}
            item.style={ink={r=s.r or 0,g=s.g or 0,b=s.b or 0,a=s.a==nil and 1 or s.a},scale=s.scale or 1,rotation=s.rotation or 0,
                anchorX=s.anchorX==nil and .5 or s.anchorX,anchorY=s.anchorY==nil and .5 or s.anchorY,
                matchPerspective=s.matchPerspective==true,fixedSize=s.applyZoom==false,
                minZoom=s.minZoom or 0,maxZoom=s.maxZoom==nil and 24 or s.maxZoom}
            if item.kind=="icon" then item.symbolId=s.symbolId else item.text=s.text or "" end
            local ok=state.controller:create(item)
            if ok then
                local PackManager=require("CML_PackManager")
                PackManager.setCanvasOverride(map,r.packId,r.regionId,r.packUid or r.origId or r.uid,true)
                state:changed()
                local Engine=require("CML_Engine");Engine.markDirty(false)
                if p and p.closePanel then p:closePanel() end
            end
            return ok
        end end
        local ax=0
        for _,action in ipairs(Overview.actions(row)) do
            local label=tr(actionLabels[action] or "Unknown")
            local b=ISButton:new(ax,0,112,26,label,actionPanel,function() Overview.dispatch(row,action,handlers) end)
            b:initialise();actionPanel:addChild(b);Controls.paint(b,"flat");ax=ax+116
        end
    end
    entry.onTextChange=function(box) p.query=box:getText() or "";rebuild() end
    local function button(x,title,fn,w,y)
        local b=ISButton:new(x,y or 44,w or 82,28,title,p,fn);b:initialise();p:addChild(b);Controls.paint(b,"flat");return b
    end
    for _,spec in ipairs(sourceSpecs) do
        local old=spec.fn
        spec.fn=function() old();rebuild() end
    end
    for _,spec in ipairs(typeSpecs) do
        local old=spec.fn
        spec.fn=function() old();rebuild() end
    end
    p.render=function(self)
        local l=self._cmlFrame and self._cmlFrame.layout;local c=Theme.current().colors
        if l then self:drawText(tr("Title"),l.title.x,l.title.y,c.fgPrimary.r,c.fgPrimary.g,c.fgPrimary.b,1,UIFont.Small) end
    end
    local lastUid,lastClick
    local function selectRow(box)
        local row=box.items[box.selected] and box.items[box.selected].item
        rebuildActions(row)
        local now=getTimestampMs and getTimestampMs() or 0
        if row and row.uid and row.uid==lastUid and now-lastClick<=350 then
            local a=Overview.locate(row)
            if a and row.x and row.y and map.mapAPI and map.mapAPI.centerOn then pcall(function() map.mapAPI:centerOn(row.x,row.y) end) end
            if a and bar.state and row.source=="canvas" then bar.state:action("locate",row.id) end
            lastUid,lastClick=nil,nil
        elseif row then
            lastUid,lastClick=row.uid,now
        end
        return true
    end
    list.onMouseDown=function() return true end
    list.onMouseUp=function(box) return selectRow(box) end
    map:addChild(p);map._cmlUnifiedMarkers=p;rebuild();rebuildActions(nil);return p
end
return UI
