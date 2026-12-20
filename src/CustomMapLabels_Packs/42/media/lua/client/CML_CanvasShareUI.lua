local uiText=require("CML_GlyphFallback").translate
-- Modal share preview. Only the footer action can apply the displayed snapshot.
local Share=require("CML_CanvasShare")
local Export=require("CML_CanvasExport")
local Json=require("CML_Json")
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Layout=require("CML_TextLayout")
local Geometry=require("CML_CanvasGeometry")
local Renderer=require("CML_CanvasRenderer")
local UI={}
local function tr(key) return uiText("UI_CML_CanvasShareUI_"..key) end
local refresh,stale
local function unfocus(w,closing)
    local p=w.focus
    if not p then return end
    w.focus=nil
    w.map:removeChild(p)
    if p.cx and p.cy and w.map.mapAPI==p.mapAPI then p.mapAPI:centerOn(p.cx,p.cy) end
    if not closing then
        w:setVisible(true)
        if stale(w) then refresh(w,true) end
    end
end
function UI.isOpen(ui) return ui~=nil and ui.cmlCanvasShareUI~=nil end
function UI.close(ui)
    if not UI.isOpen(ui) then return end
    local w=ui.cmlCanvasShareUI
    ui.cmlCanvasShareUI=nil
    unfocus(w,true)
    w:setVisible(false)
    ui:removeChild(w)
    local onClose=w.onClose
    w.onClose=nil
    if onClose then onClose() end
end
function UI.key(ui,key,release)
    if not UI.isOpen(ui) then return false end
    if not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
        local w=ui.cmlCanvasShareUI
        if w.focus then unfocus(w) else UI.close(ui) end
    end
    return true
end
local function button(w,parent,key,text,x,y,width,role,action)
    local b=ISButton:new(x,y,width,w.rh-4,Layout.truncateText(UIFont.Small,text,width-14),w,function()
        if w.map.cmlCanvasShareUI==w and (parent==w.focus or (not w.focus and (parent==w or parent==w.body)))
            and (not w.state.validateContext or w.state:validateContext()) then action() end
    end)
    b:initialise()
    b.tooltip=text
    Controls.paint(b,role)
    parent:addChild(b)
    w.buttons[key]=b
end
local function row(w,key,text,active,action)
    button(w,w.body,key,text,0,w.cursorY,w.inner,active and "selected" or "flat",action)
    w.cursorY=w.cursorY+w.rh
end
local function line(w,text,warning)
    for _,s in ipairs(Layout.wrapTextLines(UIFont.Small,text,w.inner,5)) do
        w.lines[#w.lines+1]={text=s,y=w.cursorY,warning=warning}
        w.cursorY=w.cursorY+w.fh+4
    end
    w.cursorY=w.cursorY+4
end
local function layerName(l)
    return (l.name or (l.nameKey=="UI_CML_Canvas_LayerDefault" and uiText(l.nameKey)) or l.id):gsub("%c"," ")
end
local function clipboard(w,text,success)
    local ok,result=pcall(function() return Clipboard.setClipboard(text) end)
    w.error=not ok or result==false
    w.status=tr(w.error and "ClipboardError" or success or "Copied")
end
local function packLabel(w,text)
    if w.labelSource~=text then
        local pack=Json.decode(text,{maxLength=Share.MAX_CHARS})
        w.labelSource=text
        w.packId=type(pack)=="table" and type(pack.packId)=="string" and pack.packId or nil
        w.regionCount,w.symbolCount=0,0
        for _,region in ipairs(type(pack)=="table" and type(pack.regions)=="table" and pack.regions or {}) do
            if type(region)=="table" and type(region.symbols)=="table" then
                w.regionCount=w.regionCount+1
                w.symbolCount=w.symbolCount+#region.symbols
            end
        end
    end
    if w.packId then
        line(w,"v1 / "..w.packId)
        line(w,tr("PackRegions").." "..w.regionCount.."   "..tr("PackSymbols").." "..w.symbolCount)
    end
end
local function read(w)
    local ok,text=pcall(function() return Clipboard.getClipboard() end)
    w.decoded=nil
    if ok then w.decoded=Share.decode(text) end
    w.mode="copy"
end
local function focus(w,item)
    if stale(w) then refresh(w,true) return end
    local ui,api=w.map,w.map.mapAPI
    local x,y,a,b=Geometry.bounds(item)
    if not x or not api or not api.centerOn or not Renderer.project(ui,x,y) then
        w.error=true w.status=tr("LocateFailed") return
    end
    local p=ISPanel:new(0,0,ui.width,ui.height)
    p:initialise()
    p.background=false
    p.prerender=function() end
    p.mapAPI=api
    if api.getCenterWorldX and api.getCenterWorldY then
        p.cx,p.cy=api:getCenterWorldX(),api:getCenterWorldY()
    end
    -- Reuse immutable geometry with a private style and projection cache.
    local mark={}
    for k,v in pairs(item) do mark[k]=v end
    mark.style={color="#00E5FF",width=4,smoothing=(item.style or {}).smoothing}
    local preview={items={mark}}
    function p:render()
        if w.focus==self then Renderer.draw(self,preview,{selectedId=item.id,outlineOnly=true}) end
    end
    local function swallow() return true end
    p.onMouseDown,p.onMouseUp,p.onRightMouseDown,p.onRightMouseUp,p.onMouseWheel=swallow,swallow,swallow,swallow,swallow
    api:centerOn((x+a)/2,(y+b)/2)
    w.focus=p
    w:setVisible(false)
    ui:addChild(p)
    button(w,p,"Back",tr("Back").." / "..item.id,w.x,8,w.width,"primary",function() unfocus(w) end)
    if p.bringToTop then p:bringToTop() end
end
local function resetEdges(w)
    w.crossing,w.page=false,1
end
local function edges(w,items)
    local size,n,checked=8,#items,0
    for _,v in ipairs(items) do if w.crossing and w.crossing[v.id] then checked=checked+1 end end
    local all=checked==n
    row(w,"Crossing",(all and "[x] " or checked>0 and "[-] " or "[ ] ")..tr("AllEdges").." "..checked.."/"..n,all,function()
        w.crossing=false
        if not all then
            w.crossing={}
            for _,v in ipairs(items) do w.crossing[v.id]=true end
        end
        refresh(w)
    end)
    line(w,tr("WholeObjects"),true)
    local pages=math.ceil(n/size)
    local page=math.min(w.page or 1,pages)
    if pages>1 then
        local half=math.floor((w.inner-4)/2)
        local count=" "..page.."/"..pages
        button(w,w.body,"Prev",tr("Prev")..count,0,w.cursorY,half,"flat",function() w.page=page>1 and page-1 or pages refresh(w) end)
        button(w,w.body,"Next",tr("Next")..count,half+4,w.cursorY,half,"flat",function() w.page=page<pages and page+1 or 1 refresh(w) end)
        w.cursorY=w.cursorY+w.rh
    end
    local width=math.min(math.floor(w.inner/3),w.fh*5)
    for i=(page-1)*size+1,math.min(page*size,n) do
        local item=items[i]
        local id=item.id
        local picked=w.crossing and w.crossing[id]
        local label=(picked and "[x] " or "[ ] ")..getText("UI_CML_BoardBar_"..item.kind).." / "..id.." / "..(item.layerId or "default")
        button(w,w.body,"cross:"..id,label,0,w.cursorY,w.inner-width-4,picked and "selected" or "flat",function()
            w.crossing=w.crossing or {}
            if picked then
                w.crossing[id]=nil
                if checked==1 then w.crossing=false end
            else w.crossing[id]=true end
            refresh(w)
        end)
        button(w,w.body,"locate:"..id,tr("Locate"),w.inner-width,w.cursorY,width,"flat",function() focus(w,item) end)
        w.cursorY=w.cursorY+w.rh
    end
end
local function switchMode(w,importing)
    w.importing=importing
    if importing then read(w) end
    local b=w.buttons.Apply
    b.tooltip=tr(importing and "Apply" or "ExportCopy")
    b:setTitle(Layout.truncateText(UIFont.Small,b.tooltip,b.width-14))
    refresh(w,true)
end
local function previewImport(w)
    if w.opts.region and not w.opts.region.fullMap and w.opts.region.kind~="full" then
        line(w,tr("ImportScope"),true)
        if not w.opts.import then row(w,"ReturnExport",tr("ReturnExport"),false,function() switchMode(w,false) end) end
    else line(w,tr("Full")) end
    row(w,"Read",tr("Read"),false,function() read(w) refresh(w,true) end)
    local d=w.decoded
    if not d then w.error=true w.status=tr("Invalid") return end
    line(w,tr("Source").." "..(d.source and d.source.boardId or d.doc.boardId).." / "..#d.doc.items)
    if d.packJson then
        packLabel(w,d.packJson)
        line(w,tr("Separate"))
        row(w,"Extract",tr("Extract"),false,function() clipboard(w,d.packJson,"Extracted") end)
    end
    for _,k in ipairs({"copy","merge"}) do
        local mode=k
        row(w,mode,(w.mode==mode and "[x] " or "[ ] ")..tr(mode),w.mode==mode,function() w.mode=mode refresh(w) end)
    end
    local r,err=w.state:previewShare(d,w.mode,w.opts.region)
    w.report=r
    if r then
        if r.independentCopy then line(w,tr("IndependentCopy"),true) end
        line(w,tr("Added").." "..r.added.."   "..tr("Updated").." "..r.updated.."   "..tr("Unchanged").." "..r.unchanged)
        line(w,tr("Conflicts").." "..r.conflicts.."   "..tr("Outside").." "..r.outside,r.conflicts+r.outside>0)
        w.status=tr("ReadOnly")
    else
        w.error=true w.status=tr(err=="UI_CML_CanvasShareUI_Complex" and "Complex" or w.mode=="merge" and "NoMerge" or "Failed")
    end
    local counts={}
    for _,item in ipairs(d.doc.items) do local id=item.layerId or "default" counts[id]=(counts[id] or 0)+1 end
    for _,l in ipairs(d.doc.layers or {{id="default"}}) do line(w,l.id.." / "..layerName(l).." ("..(counts[l.id] or 0)..")") end
    local shown=0
    for _,detail in ipairs(r and r.details or {}) do
        if detail.action=="conflicts" or detail.action=="outside" then
            line(w,tr(detail.action=="conflicts" and "Conflicts" or "Outside").." / "..detail.sourceId,true)
            shown=shown+1
            if shown==20 then break end
        end
    end
end
local function previewExport(w)
    local opts=w.opts
    local sources=opts.sources
    if sources then
        local function source(key,label)
            local enabled=w[key]==true
            row(w,"source:"..key,(enabled and "[x] " or "[ ] ")..label,enabled,function()
                w[key]=not enabled
                w.pack=w.native or w.regionPack
                if w.pack and w.full and opts.region and not opts.region.fullMap and opts.region.kind~="full" then
                    w.full=false resetEdges(w)
                end
                refresh(w,true)
            end)
        end
        if sources.nativeCount>0 then source("native",tr("Native").." ("..sources.nativeCount..")") end
        if sources.packLabel then source("regionPack",tr("RegionPack").." / "..sources.packLabel) end
    end
    local out,r=Export.makeDocument(w.doc,opts.region,{fullMap=w.full,layerIds=w.layers,includeCrossing=w.crossing})
    w.output=out
    if out then w.report=r else w.error=true w.status=tr(r=="UI_CML_CanvasShareUI_Complex" and "Complex" or "InvalidRegion") end
    if w.pack then
        line(w,tr(w.full and "Full" or "Selection").." / "..tr("ScopeLocked"))
    elseif opts.region and opts.region.kind~="full" and not opts.region.fullMap then
        row(w,"Scope",tr(w.full and "Full" or "Selection"),true,function() w.full=not w.full resetEdges(w) refresh(w) end)
    else line(w,tr("Full")) end
    if out and not w.full then row(w,"ImportSelection",tr("ImportSelection"),false,function() switchMode(w,true) end) end
    w.previewPackJson=w.pack and w.packJson or nil
    if sources then
        local text,err=sources.build(w.native,w.regionPack)
        w.previewPackJson=text
        if text then
            packLabel(w,text)
            if sources.shareId then line(w,tr("SeparateId"),true) end
            if out and #out.items==0 then line(w,tr("V1Only"),true) end
        elseif w.pack then
            w.report=nil w.error=true w.status=err or tr("Empty")
            line(w,w.status,true)
        end
    elseif type(w.packJson)=="string" and w.packJson~="" then
        row(w,"Pack",tr(w.pack and "WithPack" or "Only"),w.pack,function()
            w.pack=not w.pack
            if w.pack and w.full and opts.region and opts.region.kind~="full" and not opts.region.fullMap then
                w.full=false resetEdges(w)
            end
            refresh(w)
        end)
        if w.previewPackJson then packLabel(w,w.previewPackJson) line(w,tr("WholePack"),true) end
    end
    if out and w.report then
        w.status=tr("Selected").." "..#r.selected.."   "..tr("Crossing").." "..#r.crossed
        if #r.crossed>0 then edges(w,r.crossed) end
    end
    for _,v in ipairs(out and r.selected or {}) do
        if v.groupId or v.locked then line(w,tr("LocalTools"),true);break end
    end
    line(w,tr("Choose"))
    local origins={}
    for source,receipt in pairs(w.state.session and w.state.session.receipts or {}) do
        for _,id in pairs(receipt.layers or {}) do origins[id]=source end
    end
    for _,layer in ipairs(w.doc.layers or {{id="default"}}) do
        local id=layer.id
        local c=out and r.layers[id]
        local total=c and c.included+c.excluded+c.crossed or 0
        local title=id.." / "..layerName(layer).." ("..total..")"
        if layer.visible==false then line(w,tr("Hidden").." "..title)
        else
            local enabled=w.layers[id]==true
            local prefix=enabled and "[x] " or "[ ] "
            if layer.locked then prefix=prefix..tr("Locked").." " end
            row(w,"layer:"..id,prefix..title,enabled,function()
                w.layers[id]=not enabled resetEdges(w) refresh(w)
            end)
        end
        line(w,origins[id] and tr("FromBoard").." "..origins[id] or tr("Untracked"))
    end
end
stale=function(w)
    local doc=w.state.controller.doc
    return w.doc~=doc or w.revision~=doc.revision or w.packJson~=w.opts.packJson or w.region~=Json.encode(w.opts.region or {})
end
refresh=function(w,resetScroll)
    local offset=0
    if w.body then
        if not resetScroll and w.body.getYScroll then offset=w.body:getYScroll() end
        w:removeChild(w.body)
        if stale(w) then
            w.layers={} resetEdges(w) w.pack=false w.native=false w.regionPack=false w.changed=true
            local region=w.opts.region
            w.full=not region or region.fullMap or region.kind=="full"
        end
    end
    w.doc=w.state.controller.doc
    w.revision,w.packJson,w.region=w.doc.revision,w.opts.packJson,Json.encode(w.opts.region or {})
    w.report,w.status,w.error=nil,nil,false
    w.cursorY,w.lines,w.buttons=2,{},{Cancel=w.buttons.Cancel,Apply=w.buttons.Apply}
    local body=Controls.viewport(w,14,w.rh+4,w.width-28,w.height-w.rh*3-14)
    w.body=body
    function body:paintContent()
        local p=Theme.current().colors
        for _,l in ipairs(w.lines) do
            local c=l.warning and p.danger or p.fgSecondary
            self:drawText(l.text,0,l.y,c.r,c.g,c.b,1,UIFont.Small)
        end
    end
    if w.importing then previewImport(w) else previewExport(w) end
    body:contentHeight(w.cursorY+4)
    if body.setYScroll then body:setYScroll(math.max(math.min(0,body.height-w.cursorY-4),offset)) end
    if w.changed then w.status=tr("Changed") w.error=true w.changed=nil end
end
local function apply(w)
    if stale(w) then refresh(w,true) return end
    if not w.report then return end
    if w.importing then
        local ok=w.state:importShare(w.decoded,w.mode,w.opts.region)
        if ok then UI.close(w.map) else w.error=true w.status=tr("Failed") end
    elseif #w.output.items==0 and not (w.opts.sources and w.previewPackJson) then w.error=true w.status=tr("Empty")
    else
        if w.previewPackJson and w.validatePack then
            local ok,current=pcall(w.validatePack,w.previewPackJson,w.opts.region,w.native,w.regionPack)
            if not ok or current~=true then w.error=true w.status=tr("PackChanged") return end
        end
        local text=Share.encode(w.output,w.report.source,w.previewPackJson)
        if text and #w.output.items==0 then text=w.previewPackJson end
        if text then clipboard(w,text) else w.error=true w.status=tr("EncodeError") end
    end
end
function UI.open(ui,state,opts)
    if not ui or not state or not state.controller or not state.controller.doc or UI.isOpen(ui) then return false,"UI_CML_CanvasShareUI_Unavailable" end
    if not ISPanel then require("ISUI/ISPanel") end
    if not ISButton then require("ISUI/ISButton") end
    opts=opts or {}
    local fh=Layout.getFontHeight(UIFont.Small)
    local rh=math.max(fh+13,Theme.density().controlHeight+4)
    local width,height=math.min(ui.width-16,math.max(460,fh*26)),math.min(ui.height-16,rh*15)
    if width<260 or height<rh*5 then return false,"UI_CML_CanvasShareUI_Unavailable" end
    local w=ISPanel:new(math.floor((ui.width-width)/2),math.floor((ui.height-height)/2),width,height)
    w.map,w.state,w.opts,w.importing=ui,state,opts,opts.import==true
    w.onClose=opts.onClose
    w.validatePack=opts.validatePack
    if opts.sources then w.native,w.regionPack=opts.sources.native,opts.sources.pack end
    w.pack=not w.importing and opts.includePack==true and type(opts.packJson)=="string" and opts.packJson~=""
    w.full=not opts.region or opts.region.fullMap or opts.region.kind=="full"
    w.rh,w.fh,w.inner,w.buttons,w.layers=rh,fh,width-46,{},{}
    w:initialise()
    if w.setWantMouseEvents then w:setWantMouseEvents(true) end
    Controls.window(w)
    ui:addChild(w)
    ui.cmlCanvasShareUI=w
    function w:render()
        local p=Theme.current().colors
        local c=p.fgPrimary
        self:drawText(Layout.truncateText(UIFont.Small,tr(self.importing and "Import" or "Export"),width-28),14,math.floor((rh-fh)/2),c.r,c.g,c.b,1,UIFont.Small)
        c=self.error and p.danger or p.fgSecondary
        self:drawText(Layout.truncateText(UIFont.Small,self.status or "",width-28),14,height-2*rh,c.r,c.g,c.b,1,UIFont.Small)
    end
    function w:onMouseWheel(d) return self.body:onMouseWheel(d) end
    local half=math.floor((width-34)/2)
    button(w,w,"Cancel",tr("Close"),14,height-rh-5,half,"flat",function() UI.close(ui) end)
    button(w,w,"Apply",tr(w.importing and "Apply" or "ExportCopy"),20+half,height-rh-5,half,"primary",function() apply(w) end)
    if w.importing then read(w) end
    refresh(w)
    if w.bringToTop then w:bringToTop() end
    return true,w
end
return UI
