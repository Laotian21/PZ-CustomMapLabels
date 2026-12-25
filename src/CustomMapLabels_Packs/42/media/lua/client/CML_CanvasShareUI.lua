local uiText=require("CML_GlyphFallback").translate
-- Modal share preview. Only the footer action can apply the displayed snapshot.
local Share=require("CML_CanvasShare")
local CanvasFiles=require("CML_CanvasFiles")
local Mixed=require("CML_MixedExport")
local Review=require("CML_ExportReview")
local GuideImport=require("CML_GuideImport")
local Sources=require("CML_CanvasSources")
local ExportSources=require("CML_ExportSources")
local Overview=require("CML_CanvasOverview")
local Model=require("CML_CanvasModel")
local Export=require("CML_CanvasExport")
local Json=require("CML_Json")
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Frame=require("CML_DialogFrame")
local Layout=require("CML_TextLayout")
local Geometry=require("CML_CanvasGeometry")
local Renderer=require("CML_CanvasRenderer")
local UI={}
local function tr(key) return uiText("UI_CML_CanvasShareUI_"..key) end
local refresh,stale,stillVisible
local function unfocus(w,closing)
    local p=w.focus
    if not p then return end
    w.focus=nil
    w.map:removeChild(p)
    if p.cx and p.cy and w.map.mapAPI==p.mapAPI then p.mapAPI:centerOn(p.cx,p.cy) end
    if not closing then
        w:setVisible(true)
        if stale(w) then refresh(w,true,true) end
    end
end
function UI.isOpen(ui) return ui~=nil and ui.cmlCanvasShareUI~=nil end
function UI.close(ui)
    if not UI.isOpen(ui) then return end
    local w=ui.cmlCanvasShareUI
    Review.close(w)
    Frame.dispose(w,"close")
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
        if Review.handleEscape(w) then return true end
        if w.focus then unfocus(w) else UI.close(ui) end
    end
    return true
end
local function button(w,parent,key,text,x,y,width,role,action,checked)
    local function run()
        if w.map.cmlCanvasShareUI==w and not Review.isOpen(w) and (parent==w.focus or (not w.focus and (parent==w or parent==w.body)))
            and (not w.state.validateContext or w.state:validateContext()) then
            if key~="Cancel" and key~="Back" and key~="Apply" and stale(w) then refresh(w,true,true);return end
            action()
        end
    end
    local b
    if checked~=nil then
        b=Controls.newToggle(x,y,width,w.rh-4,checked,w,run,true)
    else
        b=ISButton:new(x,y,width,w.rh-4,Layout.truncateText(UIFont.Small,text,width-14),w,run)
        b:initialise()
        local icon=key=="Read" and "refresh" or key=="Extract" and "copy" or key:match("^locate:") and "search"
        Controls.paint(b,role,{icon=icon})
    end
    b.tooltip=Layout.itemHint(text,"",math.min(480,w.map.width-64))
    parent:addChild(b)
    w.buttons[key]=b
end
local function row(w,key,text,active,action)
    local toggle=key=="SelectionOnly" or key=="Crossing" or key:match("^layer:") or key:match("^source:") or key:match("^group:")
    text=text:gsub("^%[[x ]%] ","")
    if toggle then
        local width=math.min(76,math.floor(w.inner/3))
        local label=Layout.truncateText(UIFont.Small,text,w.inner-width-8)
        w.lines[#w.lines+1]={text=label,y=w.cursorY}
        button(w,w.body,key,text,w.inner-width,w.cursorY,width,"flat",action,active==true)
    else
        button(w,w.body,key,text,0,w.cursorY,w.inner,active and "selected" or "flat",action)
    end
    w.cursorY=w.cursorY+w.rh
end
local function line(w,text,warning)
    for _,s in ipairs(Layout.wrapTextLines(UIFont.Small,text,w.inner,5)) do
        w.lines[#w.lines+1]={text=s,y=w.cursorY,warning=warning}
        w.cursorY=w.cursorY+w.rh
    end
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
local function read(w,initial)
    local ok,text=true,initial and w.opts.importText
    if not text then ok,text=pcall(function() return Clipboard.getClipboard() end) end
    w.input,w.readError=GuideImport.preview(ok and text or nil)
    w.decoded,w.detailPage,w.detailFilter=w.input and w.input.decoded,1,nil
    w.importCache,w.installed=nil,nil
    w.managed=w.input and (w.input.preview~=nil or w.input.kind=="guide")
        and not (initial and w.opts.personal and w.decoded)
    w.mode="copy"
end
local function loadCanvasOnlyRaw(w,raw)
    w.input,w.readError=GuideImport.preview(raw)
    local d=w.input and w.input.decoded
    if d and d.packJson~=nil then d=nil end
    w.decoded,w.detailPage,w.detailFilter=d,1,nil
    w.importCache,w.installed,w.managed=nil,nil,false
    w.mode="copy"
end
local function clearImportSelection(w)
    w.input,w.readError,w.decoded,w.detailPage,w.detailFilter=nil,nil,nil,1,nil
    w.importCache,w.installed,w.managed=nil,nil,false
    w.mode="copy"
end
local function refreshFileList(w)
    w.confirmDeleteFile=nil
    local list,err=CanvasFiles.listExports()
    w.fileList,w.fileListErr=list,err
    if not list then w.selectedFile=nil;clearImportSelection(w);return end
    if w.selectedFile then
        local stillValid=false
        for _,entry in ipairs(list) do
            if entry.filename==w.selectedFile and entry.valid then stillValid=true;break end
        end
        if not stillValid then w.selectedFile=nil;clearImportSelection(w) end
    end
end
local function refreshSaveList(w)
    local list,err=CanvasFiles.listOtherSaves()
    w.saveList,w.saveListErr=list,err
    if not list then w.selectedSave=nil;clearImportSelection(w);return end
    if w.selectedSave then
        local stillThere=false
        for _,entry in ipairs(list) do
            if entry.base==w.selectedSave then stillThere=true;break end
        end
        if not stillThere then w.selectedSave=nil;clearImportSelection(w) end
    end
end
local function copyExportFolder(w)
    local folder=CanvasFiles.exportFolderHint()
    local ok,res=pcall(function() return Clipboard.setClipboard(folder) end)
    w.error=not ok or res==false
    w.status=w.error and tr("ClipboardError") or uiText("UI_CML_CanvasShareUI_FolderCopied",folder)
end
local function focus(w,item)
    local ui,api=w.map,w.map.mapAPI
    local x,y,a,b=Geometry.bounds(item)
    if not x or not api or not api.centerOn or not api.getCenterWorldX or not api.getCenterWorldY or not Renderer.project(ui,x,y) then
        w.error=true w.status=tr("LocateFailed") return
    end
    local p=ISPanel:new(0,0,ui.width,ui.height)
    p:initialise()
    p.background=false
    function p:prerender()
        if self.width==ui.width and self.height==ui.height then return end
        self:setWidth(ui.width);self:setHeight(ui.height)
        local back=w.buttons.Back
        local width=math.min(ui.width-16,math.max(460,w.fh*26))
        back:setX(math.floor((ui.width-width)/2));back:setWidth(width)
        back:setTitle(Layout.truncateText(UIFont.Small,tr("Back").." / "..item.id,width-14))
    end
    p.mapAPI=api
    p.cx,p.cy=api:getCenterWorldX(),api:getCenterWorldY()
    if not p.cx or not p.cy then w.error=true w.status=tr("LocateFailed") return end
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
    w.crossing,w.page,w.excludedPage,w.exportCache=false,1,1,nil
    w.completeGroups,w.groupPage={},1
end
local function edges(w,items)
    local size,n,checked=8,#items,0
    for _,v in ipairs(items) do if w.crossing and w.crossing[v.id] then checked=checked+1 end end
    local all=checked==n
    row(w,"Crossing",(all and "[x] " or checked>0 and "[-] " or "[ ] ")..tr("AllEdges").." "..checked.."/"..n,all,function()
        w.crossing=false
        for _,item in ipairs(items) do
            if item.groupId then w.completeGroups[item.groupId]=nil end
        end
        w.exportCache=nil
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
        local label=(picked and "[x] " or "[ ] ")..uiText("UI_CML_BoardBar_"..item.kind).." / "..id.." / "..(item.layerId or "default")
        button(w,w.body,"cross:"..id,label,0,w.cursorY,w.inner-width-4,picked and "selected" or "flat",function()
            w.exportCache=nil
            if item.groupId then w.completeGroups[item.groupId]=nil end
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
    if importing then w.importSource="clipboard";read(w) end
    local b=w.buttons.Apply
    b.tooltip=tr(importing and "Apply" or "ExportCopy")
    b:setTitle(Layout.truncateText(UIFont.Small,b.tooltip,b.width-14))
    refresh(w,true)
end
local function pagination(w,key,count,size)
    local pages=math.max(1,math.ceil(count/size))
    local page=math.min(w[key] or 1,pages)
    w[key]=page
    if pages>1 then
        local half=math.floor((w.inner-4)/2)
        local suffix=" "..page.."/"..pages
        button(w,w.body,key.."Prev",tr("Prev")..suffix,0,w.cursorY,half,"flat",function()
            w[key]=page>1 and page-1 or pages;refresh(w)
        end)
        button(w,w.body,key.."Next",tr("Next")..suffix,half+4,w.cursorY,half,"flat",function()
            w[key]=page<pages and page+1 or 1;refresh(w)
        end)
        w.cursorY=w.cursorY+w.rh
    end
    return (page-1)*size+1,math.min(page*size,count)
end
local actions={added="Added",updated="Updated",unchanged="Unchanged",conflicts="Conflicts",outside="Outside"}
local reasons={
    ["outside"]="ReasonOutside",["crossing boundary"]="ReasonCrossing",
    ["local outside"]="ReasonLocalOutside",["unsafe layer order"]="ReasonOrder",
    ["locally removed"]="ReasonRemoved",["local edits"]="ReasonEdited",
    ["no newer revision"]="ReasonOlder",["same content"]="ReasonSame",
    ["protected item"]="ReasonItem",["protected layer"]="ReasonLayer",
    ["font changed"]="ReasonFontChanged",["missing or protected layer"]="ReasonMissing"
}
local function details(w,d,r)
    if not r or not r.details or #r.details==0 then return end
    local list={}
    for i,detail in ipairs(r.details) do
        if not w.detailFilter or detail.action==w.detailFilter then list[#list+1]=i end
    end
    local filters={"all"}
    for _,key in ipairs({"conflicts","outside","added","updated","unchanged"}) do
        if (r[key] or 0)>0 then filters[#filters+1]=key end
    end
    local label=w.detailFilter and actions[w.detailFilter] or "AllActions"
    row(w,"Details",tr("Details").." / "..tr(label).." ("..#list..")",w.detailFilter~=nil,function()
        local current=w.detailFilter or "all"
        for i,k in ipairs(filters) do
            if k==current then w.detailFilter=filters[i+1];break end
        end
        w.detailPage=1;refresh(w)
    end)
    local first,last=pagination(w,"detailPage",#list,6)
    for j=first,last do
        local i=list[j]
        local detail,item=r.details[i],d.doc.items[i]
        local text=tr(actions[detail.action] or "Failed")
        if detail.reason then text=text.." / "..tr(reasons[detail.reason] or "ReasonUnknown") end
        -- Keep the reason ahead of long source IDs at large font sizes.
        line(w,text.." / "..detail.sourceId,detail.action=="conflicts" or detail.action=="outside")
        if item then
            row(w,"detail:"..i,tr("Locate").." / "..uiText("UI_CML_BoardBar_"..item.kind).." / "..item.id,false,function()
                focus(w,item)
            end)
        end
    end
end
local function managedPreview(w,p)
    if not p then return end
    local d=p.diff
    local title=type(p.name)=="table" and ((require("CML_Locale").isChinese() and p.name.cn) or p.name.en or p.name.cn) or p.name
    line(w,(title or "").." / "..p.packId.." / "..tostring(p.version))
    line(w,uiText("UI_CML_Import_Counts",p.regionCount,p.textCount,p.textureCount,p.symbolCount))
    if p.conflictType=="overwrite_file" then
        line(w,uiText("UI_CML_Import_OverwriteWarn",p.existingFilename),true)
        line(w,uiText("UI_CML_Guide_Change",p.previousCanvasCount,p.canvasCount),true)
    elseif p.canvasCount>0 then line(w,uiText("UI_CML_Guide_Count",p.canvasCount)) end
    line(w,uiText("UI_CML_Guide_Managed"))
    line(w,uiText("UI_CML_ToolsDiff",d.previous,p.version,d.added,d.changed,d.removed))
    line(w,uiText("UI_CML_Manage_checksSummary",d.moved,d.unattributed,d.conflicts,d.uncertain))
    if (p.inactive or 0)>0 then line(w,uiText("UI_CML_Guide_InactiveCount",p.inactive),true) end
    if p.missingIcons and #p.missingIcons>0 then
        line(w,uiText("UI_CML_Guide_Missing",#p.missingIcons),true)
        for _,mod in ipairs(p.missingIconMods or {}) do
            line(w,(mod.name and mod.name~="" and mod.name or mod.modId or "").." / "..table.concat(mod.symbolIds or {},", "),true)
        end
    end
    if w.installed then
        w.status=w.installed
        line(w,w.status)
        if w.buttons.Apply.setEnable then w.buttons.Apply:setEnable(false) end
    elseif p.blocked then w.error=true;w.status=uiText(p.blocked);line(w,w.status,true)
    else w.report=p end
end
local function previewImport(w)
    if w.opts.region and not w.opts.region.fullMap and w.opts.region.kind~="full" then
        line(w,tr("ImportScope"),true)
        if not w.opts.import then row(w,"ReturnExport",tr("ReturnExport"),false,function() switchMode(w,false) end) end
    else line(w,tr("Full")) end
    w.importSource=w.importSource or "clipboard"
    local srcKeys={"clipboard","file","save"}
    local srcLabels={clipboard="SourceClipboard",file="SourceFile",save="SourceSave"}
    local tabW=math.floor((w.inner-8)/3)
    for i,src in ipairs(srcKeys) do
        local chosen=src
        local tx=(i-1)*(tabW+4)
        local tw=i==3 and (w.inner-tx) or tabW
        button(w,w.body,"importSrc:"..chosen,tr(srcLabels[chosen]),tx,w.cursorY,tw,
            w.importSource==chosen and "selected" or "flat",function()
                if w.importSource==chosen then return end
                w.importSource=chosen
                w.confirmDeleteFile=nil
                if chosen=="clipboard" then read(w)
                elseif chosen=="file" then
                    refreshFileList(w)
                    if w.selectedFile then
                        local raw=CanvasFiles.readExport(w.selectedFile)
                        if raw then loadCanvasOnlyRaw(w,raw) else w.selectedFile=nil;clearImportSelection(w) end
                    else clearImportSelection(w) end
                else
                    refreshSaveList(w)
                    if w.selectedSave then
                        local raw=CanvasFiles.readOtherSave(w.selectedSave)
                        if raw then loadCanvasOnlyRaw(w,raw) else w.selectedSave=nil;clearImportSelection(w) end
                    else clearImportSelection(w) end
                end
                refresh(w,true)
            end)
    end
    w.cursorY=w.cursorY+w.rh
    if w.importSource=="clipboard" then
        row(w,"Read",tr("Read"),false,function() read(w) refresh(w,true) end)
    elseif w.importSource=="file" then
        if not w.fileList and not w.fileListErr then refreshFileList(w) end
        local half=math.floor((w.inner-4)/2)
        button(w,w.body,"RefreshFiles",tr("RefreshList"),0,w.cursorY,half,"flat",function()
            refreshFileList(w);refresh(w,true)
        end)
        button(w,w.body,"CopyFolder",tr("CopyFolder"),half+4,w.cursorY,w.inner-half-4,"flat",function()
            copyExportFolder(w)
        end)
        w.cursorY=w.cursorY+w.rh
        if w.fileListErr then
            w.error=true;w.status=tr("StorageUnavailable");line(w,w.status,true);return
        end
        local list=w.fileList or {}
        if #list==0 then
            w.status=tr("NoFiles");line(w,w.status);return
        end
        local first,last=pagination(w,"filePage",#list,5)
        for i=first,last do
            local entry=list[i]
            if entry.valid then
                local counts=uiText("UI_CML_CanvasShareUI_ItemLayerCounts",entry.itemCount,entry.layerCount)
                local displayName=entry.filename:gsub("%.[Jj][Ss][Oo][Nn]$","")
                local active=w.selectedFile==entry.filename
                row(w,"file:"..entry.filename,displayName.." ("..counts..")",active,function()
                    w.selectedFile=entry.filename;w.confirmDeleteFile=nil
                    local raw=CanvasFiles.readExport(entry.filename)
                    if raw then loadCanvasOnlyRaw(w,raw) else clearImportSelection(w) end
                    refresh(w)
                end)
            else
                line(w,entry.filename.." / "..tr("NotCanvasFile"),true)
            end
        end
        if w.selectedFile then
            local target=w.selectedFile
            local confirming=w.confirmDeleteFile==target
            local delTitle=confirming and uiText("UI_CML_CanvasShareUI_ConfirmDeleteFile",target) or tr("DeleteFile")
            button(w,w.body,"DeleteExportFile",delTitle,0,w.cursorY,w.inner,confirming and "danger" or "flat",function()
                if not confirming then w.confirmDeleteFile=target;refresh(w);return end
                local ok=CanvasFiles.deleteExport(target)
                w.confirmDeleteFile=nil
                if ok then
                    w.selectedFile=nil;clearImportSelection(w);refreshFileList(w)
                    refresh(w,true)
                    w.status=uiText("UI_CML_CanvasShareUI_DeletedFile",target)
                else
                    w.error=true;w.status=tr("ExportFileError")
                end
            end)
            w.cursorY=w.cursorY+w.rh
        end
        if not w.selectedFile or not w.decoded then
            w.status=tr("SelectImportItem");line(w,w.status);return
        end
    else
        if not w.saveList and not w.saveListErr then refreshSaveList(w) end
        row(w,"RefreshSaves",tr("RefreshList"),false,function()
            refreshSaveList(w);refresh(w,true)
        end)
        if w.saveListErr then
            w.error=true;w.status=tr("StorageUnavailable");line(w,w.status,true);return
        end
        local list=w.saveList or {}
        if #list==0 then
            w.status=tr("NoOtherSaves");line(w,w.status);return
        end
        local first,last=pagination(w,"savePage",#list,5)
        for i=first,last do
            local entry=list[i]
            local tag=tr(entry.isMultiplayer and "SaveMulti" or "SaveSingle")
            local counts=uiText("UI_CML_CanvasShareUI_ItemLayerCounts",entry.itemCount,entry.layerCount)
            local active=w.selectedSave==entry.base
            row(w,"save:"..entry.base,"["..tag.."] "..entry.title.."  ("..counts..")",active,function()
                w.selectedSave=entry.base
                local raw=CanvasFiles.readOtherSave(entry.base)
                if raw then loadCanvasOnlyRaw(w,raw) else clearImportSelection(w) end
                refresh(w)
            end)
        end
        if not w.selectedSave or not w.decoded then
            w.status=tr("SelectImportItem");line(w,w.status);return
        end
    end
    local input,d=w.input,w.decoded
    local p=input and input.preview
    if not input then w.error=true w.status=tr("Invalid") return end
    if input.kind=="split" then line(w,uiText("UI_CML_Guide_Split"),true) end
    if input.error then line(w,uiText(input.error),true) end
    if d and input.raw then
        if p then
            row(w,"Managed",uiText(input.kind=="split" and "UI_CML_Guide_Standard" or "UI_CML_Guide_Install"),w.managed,function()
                w.managed=true;refresh(w,true)
            end)
        end
        row(w,"Personal",uiText("UI_CML_Guide_Personal"),not w.managed,function()
            w.managed=false;refresh(w,true)
        end)
    end
    if w.managed then managedPreview(w,p);return end
    if not d then w.error=true w.status=uiText(input.error or "UI_CML_Guide_Invalid") return end
    line(w,tr("Source").." "..(d.source and d.source.boardId or d.doc.boardId).." / "..#d.doc.items)
    if d.packJson then
        packLabel(w,d.packJson)
        line(w,tr("Separate"))
        if #d.doc.items>0 then line(w,uiText("UI_CML_Mix_GuideOnly",#d.doc.items),true) end
        row(w,"Extract",tr("Extract"),false,function() clipboard(w,d.packJson,"Extracted") end)
    end
    for _,k in ipairs({"copy","merge"}) do
        local mode=k
        row(w,mode,(w.mode==mode and "[x] " or "[ ] ")..tr(mode),w.mode==mode,function()
            w.mode,w.detailPage,w.detailFilter=mode,1,nil;refresh(w)
        end)
    end
    local cache=w.importCache
    if not cache or cache.decoded~=d or cache.mode~=w.mode then
        local report,why=w.state:previewShare(d,w.mode,w.opts.region)
        cache={decoded=d,mode=w.mode,report=report,err=why}
        if d.groups then cache.destination=Model.encode(w.doc) end
        w.importCache=cache
    end
    local r,err=cache.report,cache.err
    w.report=r
    if r then
        if r.independentCopy then line(w,tr("IndependentCopy"),true) end
        if (r.groupsCreated or 0)+(r.groupsSkipped or 0)>0 then
            line(w,tr("GroupsCreated").." "..r.groupsCreated.." / "..tr("GroupsSkipped").." "..r.groupsSkipped)
            if r.groupsSkipped>0 then line(w,tr("GroupsSkippedHint"),true) end
        end
        line(w,tr("Added").." "..r.added.."   "..tr("Updated").." "..r.updated.."   "..tr("Unchanged").." "..r.unchanged)
        line(w,tr("Conflicts").." "..r.conflicts.."   "..tr("Outside").." "..r.outside,r.conflicts+r.outside>0)
        if (r.crossing or 0)>0 then line(w,tr("CrossingExcluded").." "..r.crossing,true) end
        w.status=tr("ReadOnly")
    else
        w.error=true w.status=tr(err=="UI_CML_CanvasShareUI_Complex" and "Complex" or w.mode=="merge" and "NoMerge" or "Failed")
    end
    details(w,d,r)
    local counts={}
    for _,item in ipairs(d.doc.items) do local id=item.layerId or "default" counts[id]=(counts[id] or 0)+1 end
    for _,l in ipairs(d.doc.layers or {{id="default"}}) do line(w,l.id.." / "..layerName(l).." ("..(counts[l.id] or 0)..")") end
end
local function originName(group)
    if group.key=="local" then return tr("LocalItems") end
    if group.key=="unknown" then return tr("UnknownItems") end
    return tr("FromBoard").." "..group.boardId
end
local function selectedLayers(w)
    local layers={}
    for _,v in ipairs(w.doc.items) do
        if w.selectedIds[v.id] then layers[v.layerId or "default"]=true end
    end
    for _,layer in ipairs(w.doc.layers or {}) do if layer.visible==false then layers[layer.id]=nil end end
    w.layers=layers
end
local function sourceFilters(w)
    -- Receipt baselines are potentially large. Opening the modal, importing
    -- and filtering by selection alone never need to parse them.
    if w.showOrigins and not w.sourceIndex then w.sourceIndex=Sources.index(w.doc,w.receipts) end
    local index=w.sourceIndex
    line(w,tr("CanvasItems"))
    if w.selectionSize>0 then
        row(w,"ExportSelected",uiText("UI_CML_CanvasShareUI_ExportSelected",tostring(w.selectionSize)),w.selectedOnly,function()
            w.selectedOnly=true
            selectedLayers(w);resetEdges(w);refresh(w)
        end)
    elseif w.selectedOnly then line(w,tr("SelectionLost"),true) end
    if w.selectionSize>0 or w.selectedOnly then
        row(w,"SelectionOnly",(w.selectedOnly and "[x] " or "[ ] ")..tr("SelectionOnly").." ("..w.selectionSize..")",
            w.selectedOnly,function()
                w.selectedOnly=not w.selectedOnly;resetEdges(w);refresh(w)
            end)
    end
    local current=tr("AllOrigins")
    for _,g in ipairs(index and index.groups or {}) do if w.origin==g.key then current=originName(g);break end end
    row(w,"Origins",tr("Origin").." / "..current,w.showOrigins,function()
        w.showOrigins=not w.showOrigins;refresh(w)
    end)
    if not w.showOrigins then return end
    local function choose(k,label)
        row(w,"origin:"..k,(w.origin==k and "[x] " or "[ ] ")..label,w.origin==k,function()
            w.origin,w.showOrigins=k,false;resetEdges(w);refresh(w)
        end)
    end
    line(w,tr("OriginHint"))
    choose("all",tr("AllOrigins"))
    local first,last=pagination(w,"originPage",#index.groups,6)
    for i=first,last do
        local g=index.groups[i]
        choose(g.key,originName(g).." ("..g.count..")")
    end
end
local function areaFilters(w,r)
    local current=w.area and w.area.label or tr("AllAreas")
    row(w,"Areas",tr("CenterArea").." / "..current,w.showAreas or w.area~=nil,function()
        w.showAreas=not w.showAreas
        if w.showAreas and not w.areas then w.areas=Overview.areas(w.doc,r) end
        refresh(w)
    end)
    if w.area or w.showAreas then line(w,tr("AreaHint"),true) end
    if not w.showAreas then return end
    if not w.areas then line(w,tr("AreaPending"),true);return end
    local function choose(key,label,g)
        row(w,key,(w.area==g and "[x] " or "[ ] ")..label,w.area==g,function()
            w.area,w.showAreas=g,false
            resetEdges(w);refresh(w)
        end)
    end
    choose("area:all",tr("AllAreas"))
    local groups=w.areas.groups
    local first,last=pagination(w,"areaPage",#groups,6)
    for i=first,last do
        local g=groups[i]
        choose("area:"..i,g.label.." ("..g.count..")",g)
    end
end
local function exclusionSummary(w,r)
    local e=r.excludedReasons
    if not e or #r.excluded==0 then return end
    local parts={}
    for _,k in ipairs({"hidden","layer","item","area","region"}) do
        if (e[k] or 0)>0 then parts[#parts+1]=tr("Ex_"..k).." "..e[k] end
    end
    line(w,tr("Excluded").." "..#r.excluded.." / "..table.concat(parts," / "))
    if e.hidden==#r.excluded then return end
    row(w,"Exclusions",tr("ExcludedDetails").." ("..(#r.excluded-e.hidden)..")",w.showExcluded,function()
        w.showExcluded=not w.showExcluded;refresh(w)
    end)
    if not w.showExcluded then return end
    local list={}
    for _,v in ipairs(r.excluded) do
        if r.reasonById[v.id]~="hidden" then list[#list+1]=v end
    end
    local first,last=pagination(w,"excludedPage",#list,6)
    for i=first,last do
        local v=list[i]
        line(w,tr("Ex_"..r.reasonById[v.id]).." / "..uiText("UI_CML_BoardBar_"..v.kind).." / "..v.id.." / "..(v.layerId or "default"))
    end
end
local function previewGroups(w,groups)
    if not groups or #groups==0 then return end
    line(w,tr("Groups"))
    local first,last=pagination(w,"groupPage",#groups,5)
    for i=first,last do
        local group=groups[i]
        local label=group.selected.."/"..group.total.." / "..group.anchor
        if group.canComplete then
            local title=(group.completed and "[x] " or "[ ] ")..group.selected.."/"..group.total.." / "
                ..tr(group.completed and "UndoComplete" or "Complete").." / "..group.anchor
            row(w,"group:"..group.id,title,group.completed,function()
                w.completeGroups[group.id]=not group.completed
                w.exportCache=nil;refresh(w)
            end)
        elseif group.blocked then
            local reasons={}
            for _,key in ipairs({"hidden","layer","item","area","crossing"}) do
                if group.reasons[key] then reasons[#reasons+1]=tr(key=="crossing" and "ConfirmCrossing" or "Ex_"..key) end
            end
            line(w,label.." / "..tr("CannotComplete").." / "..table.concat(reasons," / "),true)
        else line(w,label) end
    end
end
local function mix(key,...) return uiText("UI_CML_Mix_"..key,...) end
local function needsReview(result)
    return result and (#result.differences>0 or #(result.skippedItems or {})>0)
end
local function sourceChoices(w,out,report)
    local src=w.opts.sources
    local s=src.choices
    if s.canvas and out then s.counts.canvas=#report.selected end
    local total=ExportSources.total(s)
    w.native=s.native and s.counts.native>0
    w.regionPack=s.pack and s.counts.pack>0
    w.pack=w.native or w.regionPack
    w.exportMode=ExportSources.mode(s,out and #report.selected or 0,w.forceStandard)
    if w.exportMode=="board" or w.exportMode=="empty" then w.saveMix=false end
    w.choiceSignature=ExportSources.signature(s)
    w.choiceSnapshot=ExportSources.snapshot(w)
    line(w,mix("Filtered",total))
    local names={native="PersonalChip",canvas="CanvasChip",pack="PackChip"}
    local span=math.floor((w.inner-12)/3)
    local compact=false
    for kind,key in pairs(names) do
        if Layout.measureTextWidth(UIFont.Small,mix(key).."  "..s.counts[kind])+18>span then compact=true end
    end
    for i,id in ipairs({"native","canvas","pack"}) do
        local k=id
        local key="source:"..k
        local label=mix(names[k]).."  "..s.counts[k]
        local disabled=k=="pack" and not s.label
        local function toggle()
            if disabled then return end
            s[k]=not s[k]
            w.forceStandard=false
            resetEdges(w);refresh(w,true)
        end
        if compact then row(w,key,label,s[k],toggle)
        else button(w,w.body,key,label,(i-1)*(span+6),w.cursorY,span,s[k] and "selected" or "flat",toggle) end
        local b=w.buttons[key]
        if disabled then b:setEnable(false);b.tooltip=mix("NoPack") end
    end
    if not compact then w.cursorY=w.cursorY+w.rh end
    if s.label then
        line(w,uiText("UI_CML_ExportSources_Pack").."  "..s.label)
        if src.pick and (src.morePacks or src.moreRegions) then
            local function change(regionOnly)
                UI.close(w.map)
                src.pick(regionOnly)
            end
            if src.morePacks then row(w,"nextPack",mix("NextPack"),false,function() change(false) end) end
            if src.moreRegions then row(w,"nextRegion",mix("NextRegion"),false,function() change(true) end) end
        end
    end
    if s.native and src.nativeInvalid then
        w.status=mix("Unavailable");w.error=true;line(w,w.status,true)
        return false
    end
    if w.exportMode=="empty" or not out then
        w.status=w.status or uiText("UI_CML_ExportSources_Empty");w.error=true
        line(w,w.status,true);return false
    end
    local label=mix("StandardLabel")
    if w.exportMode=="board" then
        local version=math.max(report.source.groups and 3 or 1,Model.wireVersion(out))
        label=mix("CanvasLabel").."  /  "..Export.formatFor(version)
    elseif w.exportMode=="guide" then label=mix("GuideLabel").."  /  "..require("CML_Guide").FORMAT end
    line(w,mix("AutoFormat",label))
    if s.canvas and #report.selected>0 then
        row(w,"mode:simplify",mix(w.forceStandard and "Auto" or "ForceStandard"),w.forceStandard,function()
            w.forceStandard=not w.forceStandard;w.saveMix=false;refresh(w,true)
        end)
    end
    if w.exportMode~="board" then
        local ctx=src.mixed
        row(w,"saveMix",mix(w.saveMix and (ctx.update and "ToRegion" or "ToFile") or "ToClipboard"),w.saveMix,function()
            w.saveMix=not w.saveMix;refresh(w)
        end)
    end
    return true
end
local function footerAction(w)
    local b=w.buttons.Apply
    local title=tr(w.importing and "Apply" or "ExportCopy")
    if w.importing and w.managed then
        local p=w.input and w.input.preview
        title=uiText(p and p.conflictType=="overwrite_file" and "UI_CML_Import_ConfirmOverwrite" or "UI_CML_Guide_Confirm")
    elseif not w.importing and w.opts.sources and w.opts.sources.mixed then
        if w.opts.sources.choices then title=mix("CopyShare") end
        if w.saveMix then title=mix(w.confirmMix and "Confirm" or "Save") end
        if needsReview(w.frozenMix) and not w.confirmMix then title=mix("Review") end
    end
    b.tooltip=title
    b:setTitle(Layout.truncateText(UIFont.Small,title,b.width-14))
    local review=not w.importing and needsReview(w.frozenMix) and not w.confirmMix
    local icon=w.importing and "check" or review and "eye" or w.saveMix and "save" or "copy"
    Controls.paint(b,w.confirmMix and "danger" or "primary",{icon=icon})
end
local function mixOptions(w)
    local entries={"board","guide","standard","simplify"}
    local span=math.floor((w.inner-6)/2)
    local paired=true
    for _,mode in ipairs(entries) do
        if Layout.measureTextWidth(UIFont.Small,mix(mode))+18>span then paired=false;break end
    end
    line(w,mix("Output"))
    for i,mode in ipairs(entries) do
        local value=mode
        local selected=w.exportMode==value
        local col=paired and (i-1)%2 or 0
        button(w,w.body,"mode:"..value,mix(value),col*(span+6),w.cursorY,paired and span or w.inner,
            selected and "selected" or "flat",function()
                if selected then return end
                w.exportMode=value
                if value=="board" then w.native,w.regionPack,w.pack,w.saveMix=false,false,false,false end
                refresh(w,true)
            end)
        if col==1 or not paired then w.cursorY=w.cursorY+w.rh end
    end
    line(w,mix(w.exportMode.."Hint"))
    if w.exportMode~="board" then
        local ctx=w.opts.sources.mixed
        row(w,"saveMix",mix(w.saveMix and (ctx.update and "ToRegion" or "ToFile") or "ToClipboard"),w.saveMix,function()
            w.saveMix=not w.saveMix
            if w.saveMix and ctx.update and ctx.entry then w.regionPack,w.pack=true,true;w.full=ctx.full==true;resetEdges(w) end
            refresh(w)
        end)
    end
end
local function mixPreview(w,ctx,reflow)
    if not reflow or not w.frozenMix then
        w.frozenMix,w.mixError=Mixed.preview(ctx,w,w.exportMode,w.saveMix)
    end
    local result=w.frozenMix
    w.previewPackJson=result and result.standard or nil
    if not result then
        w.error=true;w.status=uiText(w.mixError or "UI_CML_Mix_Invalid")
        if w.exportMode=="simplify" and w.mixError=="UI_CML_CanvasShareUI_Empty" then
            w.status=mix("NoGeometry")
            for _,v in ipairs(w.report.selected) do
                line(w,mix("SkippedItem",uiText("UI_CML_BoardBar_"..v.kind),v.id),true)
            end
        end
        line(w,w.status,true)
        return
    end
    if w.exportMode=="simplify" then
        line(w,mix("Loss",#result.differences,#(result.skippedItems or {})),true)
    else line(w,mix("Summary",result.artCount,result.merged,result.skipped)) end
    if result.skippedItems and #result.skippedItems>0 then
        for _,item in ipairs(result.skippedItems) do
            line(w,mix("SkippedItem",uiText("UI_CML_BoardBar_"..item.kind),item.itemId),true)
        end
    end
    packLabel(w,result.standard)
    if result.nativeOnly>0 or result.artOnly>0 then line(w,mix("OneSide",result.nativeOnly,result.artOnly)) end
    if result.unverified>0 then line(w,mix("Unverified",result.unverified),true) end
    if result.artCount>0 then line(w,mix("GuideOnly",result.artCount)) end
    if result.update then line(w,mix("Increment",result.regionId,result.otherRegions),true)
    elseif not result.save and ctx.shareId then line(w,tr("SeparateId"),true) end
    if result.overwrite then
        line(w,mix(result.update and "Existing" or "Replace",result.packId,result.previousRegions,result.previousSymbols),true)
        line(w,mix("OverwriteArt",result.previousArt,result.totalArt),true)
    end
end
local function previewExport(w,reflow)
    local opts=w.opts
    local sources=opts.sources
    local mixed=sources and sources.mixed
    local choices=sources and sources.choices
    if not choices then
        if mixed then mixOptions(w) else line(w,tr("PersonalSeparate")) end
    end
    if sources and not choices and (not mixed or w.exportMode~="board") then
        line(w,tr("NativePack"))
        if sources.nativeCount>0 then line(w,tr(sources.includeShared and "SharedOn" or "SharedOff"),sources.includeShared) end
        if (sources.sharedExcluded or 0)>0 then line(w,tr("SharedExcluded").." "..sources.sharedExcluded) end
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
    if not choices then sourceFilters(w) end
    -- The detached board is immutable for the lifetime of this filter.
    -- All membership changes invalidate it, including per-edge approvals.
    local cache=w.exportCache
    if not cache then
        local ids=w.selectedOnly and w.selectedIds or nil
        if w.origin~="all" then ids=Sources.filter(w.sourceIndex,w.origin,ids) end
        local layers=choices and not choices.canvas and {} or w.layers
        local out,r=Export.makeDocument(w.doc,opts.region,{fullMap=w.full,layerIds=layers,itemIds=ids,
            areaIds=w.area and w.area.ids,includeCrossing=w.crossing,completeGroups=w.completeGroups})
        cache={output=out,report=r}
        if out and r.followStyles then cache.followFont=Theme.getCanvasFont() end
        if out then w.exportCache=cache end
    end
    local out,r=cache.output,cache.report
    w.output=out
    if out then w.report=r else w.error=true w.status=tr(r=="UI_CML_CanvasShareUI_Complex" and "Complex" or "InvalidRegion") end
    local ready=true
    if choices then
        ready=sourceChoices(w,out,r)
        if not ready then w.frozenMix,w.previewPackJson=nil,nil end
    elseif w.pack then
        line(w,tr(w.full and "Full" or "Selection").." / "..tr("ScopeLocked"))
    elseif opts.region and opts.region.kind~="full" and not opts.region.fullMap then
        row(w,"Scope",tr(w.full and "Full" or "Selection"),true,function() w.full=not w.full resetEdges(w) refresh(w) end)
    else line(w,tr("Full")) end
    if not choices and out then areaFilters(w,r) end
    if not choices and out and not w.full then row(w,"ImportSelection",tr("ImportSelection"),false,function() switchMode(w,true) end) end
    local pureBoardExport=not choices and out and w.report and (not mixed or w.exportMode=="board") and not w.previewPackJson
    if pureBoardExport then
        local half=math.floor((w.inner-4)/2)
        button(w,w.body,"ExportFile",tr("ExportFile"),0,w.cursorY,half,"flat",function()
            if stale(w) or not stillVisible(w) then refresh(w,true,true);return end
            if #w.output.items==0 then w.error=true;w.status=tr("Empty");return end
            local text=Share.encode(w.output,w.report.source,nil)
            if not text then w.error=true;w.status=tr("EncodeError");return end
            local ok,fname=CanvasFiles.saveExport(text)
            if ok then
                w.lastExportFile=fname;refresh(w);w.error=false
                w.status=uiText("UI_CML_CanvasShareUI_ExportedFile",fname)
            else
                w.error=true;w.status=tr("ExportFileError")
            end
        end)
        button(w,w.body,"CopyFolder",tr("CopyFolder"),half+4,w.cursorY,w.inner-half-4,"flat",function()
            copyExportFolder(w)
        end)
        w.cursorY=w.cursorY+w.rh
        if w.lastExportFile then line(w,uiText("UI_CML_CanvasShareUI_ExportedFile",w.lastExportFile)) end
    end
    if mixed and ready then
        if w.exportMode=="board" then
            w.frozenMix,w.previewPackJson=nil,nil
            if out then
                local n=Mixed.onlyArt(w)
                if n>0 then line(w,mix("OneSide",0,n)) end
            end
        elseif out then mixPreview(w,mixed,reflow) end
    elseif sources and not choices then
        if not reflow then w.previewPackJson,w.buildError=sources.build(w.native,w.regionPack) end
        local text,err=w.previewPackJson,w.buildError
        if text then
            packLabel(w,text)
            if sources.shareId then line(w,tr("SeparateId"),true) end
            if out and #out.items==0 and not w.selectedOnly then line(w,tr("V1Only"),true) end
        elseif w.pack then
            w.report=nil w.error=true w.status=err or tr("Empty")
            line(w,w.status,true)
        end
    else
        w.previewPackJson=w.pack and w.packJson or nil
    end
    if not sources and type(w.packJson)=="string" and w.packJson~="" then
        row(w,"Pack",tr(w.pack and "WithPack" or "Only"),w.pack,function()
            w.pack=not w.pack
            if w.pack and w.full and opts.region and opts.region.kind~="full" and not opts.region.fullMap then
                w.full=false resetEdges(w)
            end
            refresh(w)
        end)
        if w.previewPackJson then packLabel(w,w.previewPackJson) line(w,tr("WholePack"),true) end
    end
    if choices then
        if not choices.canvas then
            if ready and w.frozenMix then w.status=mix("Counts",w.frozenMix.symbolCount,0,0) end
            return
        end
        if not w.forceStandard then line(w,mix("ShareScope")) end
        sourceFilters(w)
        if out then areaFilters(w,r) end
    end
    if out and w.report then
        if not w.error then
            if mixed and w.frozenMix then
                local m=w.frozenMix
                w.status=mix("Counts",m.symbolCount,m.totalArt or m.artCount,#r.crossed)
            else w.status=tr("Selected").." "..#r.selected.."   "..tr("Crossing").." "..#r.crossed end
        end
        local version=math.max(r.source.groups and 3 or 1,Model.wireVersion(out))
        if mixed and (w.exportMode=="standard" or w.exportMode=="simplify") then version=1 end
        if version==4 then
            local decorated=false
            for _,item in ipairs(out.items) do
                local s=item.style
                if s and (s.bold~=nil or s.underline~=nil or s.strike~=nil or s.italic~=nil) then
                    decorated=true;break
                end
            end
            line(w,mix(decorated and "RequiresDecor" or "RequiresV4"),true)
        elseif version==3 then line(w,tr("RequiresV3"),true)
        elseif version==2 then line(w,tr("RequiresV2"),true) end
        previewGroups(w,r.groups)
        exclusionSummary(w,r)
        if #r.crossed>0 then edges(w,r.crossed) end
    end
    for _,v in ipairs(out and r.selected or {}) do
        if v.groupId or v.locked then line(w,tr("GroupPolicy"),true);break end
    end
    line(w,tr("Choose"))
    for _,layer in ipairs(w.doc.layers or {{id="default"}}) do
        local id=layer.id
        local c=out and r.layers[id]
        local total=c and c.included+c.excluded+c.crossed or 0
        local title=id.." / "..layerName(layer).." ("..(c and c.selected or 0).."/"..total..")"
        if layer.visible==false then line(w,tr("Hidden").." "..title)
        else
            local enabled=w.layers[id]==true
            local prefix=enabled and "[x] " or "[ ] "
            if layer.locked then prefix=prefix..tr("Locked").." " end
            row(w,"layer:"..id,prefix..title,enabled,function()
                w.layers[id]=not enabled resetEdges(w) refresh(w)
            end)
        end
        if w.layerHistory[id] then line(w,tr("LayerHistory").." "..w.layerHistory[id]) end
    end
end
-- Receipts and selections are local-only. A receipt-only import may advance
-- without a document revision, and an ID set can change without changing size.
local function same(a,b)
    if a==b then return true end
    if type(a)~="table" or type(b)~="table" then return false end
    for k,v in pairs(a) do if not same(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
local function selection(c) return c.selectionSet and c:selectionSet() or {} end
local function receipts(s) return s.session and s.session.receipts or {} end
local function sourceState(opts)
    local source=opts.sources
    if not source then return nil end
    return {build=source.build,mixed=source.mixed,packLabel=source.packLabel,nativeCount=source.nativeCount,
        native=source.native,pack=source.pack,shareId=source.shareId,
        includeShared=source.includeShared,sharedExcluded=source.sharedExcluded}
end
stale=function(w)
    local c=w.state.controller
    local choices=w.opts.sources and w.opts.sources.choices
    return w.controller~=c or w.session~=w.state.session or w.doc~=c.doc or w.revision~=c.doc.revision
        or (choices and (w.choiceSignature~=ExportSources.signature(choices)
            or w.choiceSnapshot~=ExportSources.snapshot(w)))
        or (w.exportCache and w.exportCache.followFont and w.exportCache.followFont~=Theme.getCanvasFont())
        or (w.areas and not Overview.current(w.areas))
        or w.packJson~=w.opts.packJson or w.region~=Json.encode(w.opts.region or {})
        or w.validatePack~=w.opts.validatePack or not same(w.sourceState,sourceState(w.opts))
        or not same(w.selection,selection(c)) or not same(w.receipts,receipts(w.state))
end
refresh=function(w,resetScroll,invalidated,reflow)
    local offset=0
    local rebuild=not w.body
    if not reflow then w.frozenMix,w.confirmMix,w.mixError=nil,nil,nil end
    if w.body then
        if not resetScroll and w.body.getYScroll then offset=w.body:getYScroll() end
        w:removeChild(w.body)
        -- Callers validate once at the button boundary. Pagination only
        -- changes the presentation, never the selected geometry.
        if invalidated then
            w.layers={} resetEdges(w) w.pack=false w.native=false w.regionPack=false w.changed=true
            w.exportMode,w.saveMix,w.forceStandard="board",false,false
            w.importCache,w.detailFilter,w.detailPage=nil,nil,1
            rebuild=true;offset=0
            local region=w.opts.region
            w.full=not region or region.fullMap or region.kind=="full"
        end
    end
    w.doc=w.state.controller.doc
    w.revision,w.packJson,w.region=w.doc.revision,w.opts.packJson,Json.encode(w.opts.region or {})
    if rebuild then
        w.controller,w.session=w.state.controller,w.state.session
        w.validatePack,w.sourceState=w.opts.validatePack,sourceState(w.opts)
        w.receipts=Model.clone(receipts(w.state))
        w.selection,w.selectedIds,w.selectionSize=Model.clone(selection(w.controller)),{},0
        -- Ignore stale IDs and never interpret an array as a selection set.
        for _,v in ipairs(w.doc.items) do
            if w.selection[v.id]==true then
                w.selectedIds[v.id]=true
                w.selectionSize=w.selectionSize+1
            end
        end
        w.sourceIndex=nil
        w.area,w.areas,w.showAreas,w.areaPage=nil,nil,false,1
        w.showExcluded,w.excludedPage=false,1
        -- A layer mapping is historical context only. Moved and locally
        -- created objects in this layer still use per-object provenance.
        w.layerHistory={}
        for board,r in pairs(w.receipts) do
            if type(board)=="string" and board:match("^[%w_.:%-]+$") and type(r)=="table" and type(r.layers)=="table" then
                for _,layer in pairs(r.layers) do
                    if type(layer)=="string" then
                        local old=w.layerHistory[layer]
                        w.layerHistory[layer]=(old and old~=board) and tr("MultipleBoards") or board
                    end
                end
            end
        end
        w.origin,w.originPage,w.showOrigins="all",1,false
        if w.opts.sources and w.opts.sources.choices then
            for _,l in ipairs(w.doc.layers or {{id="default"}}) do
                if l.visible~=false then w.layers[l.id]=true end
            end
        elseif not invalidated and w.selectedOnly then selectedLayers(w) end
    end
    w.report,w.status,w.error=nil,nil,false
    w.cursorY,w.lines,w.buttons=2,{},{Cancel=w.buttons.Cancel,Apply=w.buttons.Apply}
    local height=math.floor((w.height-w.rh*3-14)/w.rh)*w.rh
    local body=Controls.viewport(w,14,w.rh+4,w.width-28,height)
    function body:onMouseWheel(d)
        if self==w.body and not Review.isOpen(w) and self.setYScroll and self.getYScroll then
            self:setYScroll((math.floor(self:getYScroll()/w.rh+.5)-d)*w.rh)
        end
        return true
    end
    w.body=body
    function body:paintContent()
        local p=Theme.current().colors
        for _,l in ipairs(w.lines) do
            local c=l.warning and p.danger or p.fgSecondary
            if Controls.rowVisible(self,l.y,w.rh-4) then
                self:drawText(l.text,0,l.y+math.floor((w.rh-4-w.fh)/2),c.r,c.g,c.b,1,UIFont.Small)
            end
        end
    end
    if w.session and w.session.previousBoard and w.session.generation==0 then
        line(w,uiText("UI_CML_Canvas_PreviousHelp"),true)
    end
    if w.importing then previewImport(w) else previewExport(w,reflow) end
    local mixed=not w.importing and w.opts.sources and w.opts.sources.mixed
    footerAction(w)
    if w.buttons.Apply.setEnable then
        w.buttons.Apply:setEnable(w.report~=nil and (not mixed or w.exportMode=="board" or w.frozenMix~=nil)
            and not (w.opts.sources and w.opts.sources.choices and (w.error or w.exportMode=="empty")))
    end
    body:contentHeight(w.cursorY-2)
    if body.setYScroll then body:setYScroll(math.max(math.min(0,body.height-w.cursorY+2),math.floor(offset/w.rh+.5)*w.rh)) end
    if w.changed then w.status=tr("Changed") w.error=true w.changed=nil end
end
-- Even an unversioned visibility change must not publish an old preview.
stillVisible=function(w)
    local layers,live,styles={},{},{}
    if not w.doc.layers then layers.default=true end
    for _,l in ipairs(w.doc.layers or {}) do
        layers[l.id]=l.visible~=false
        styles[l.id]=l
    end
    for _,l in ipairs(w.output.layers) do
        if styles[l.id] and not same(l,styles[l.id]) then return false end
    end
    for _,v in ipairs(w.doc.items) do live[v.id]=v end
    if not same(w.report.source.groups,Export.completeGroups(w.doc,w.report.selected,w.report.source.items)) then return false end
    for i,v in ipairs(w.report.selected) do
        local layer=v.layerId or "default"
        if live[v.id]~=v or not layers[layer] or not w.layers[layer]
            or (v.style and v.style.visible==false) or v.hidden or v.visible==false
            or w.report.source.items[i].sourceId~=v.id
            or (w.output.items[i].layerId or "default")~=layer then return false end
        -- A third-party editor could change an item in place without bumping
        -- the document revision. Do not publish a stale detached snapshot.
        local sent=w.output.items[i]
        local localStyle=w.report.followStyles and w.report.followStyles[i]
        for k,value in pairs(v) do
            if k~="id" and k~="generation" and k~="revision" and k~="locked" and k~="groupId"
                and not same(value,(k=="style" and localStyle) or sent[k]) then return false end
        end
        for k in pairs(sent) do
            if k~="id" and k~="revision" and v[k]==nil then return false end
        end
    end
    return true
end
local function submitMixed(w,frozen)
    if w.map.cmlCanvasShareUI~=w or w.importing or w.frozenMix~=frozen then return end
    if w.state.validateContext and not w.state:validateContext() then return end
    if stale(w) or not stillVisible(w) then refresh(w,true,true);return end
    if frozen.overwrite and w.confirmMix~=frozen then
        w.confirmMix=frozen;w.error=true
        w.status=mix(frozen.update and "ConfirmRegion" or "ConfirmFile",frozen.packId)
        footerAction(w);return
    end
    local ctx=w.opts.sources.mixed
    local value,why=Mixed.confirm(ctx,w,frozen)
    if not value then
        w.confirmMix=nil;w.error=true;w.status=uiText(why or "UI_CML_Mix_Invalid");footerAction(w);return
    end
    if frozen.save then
        UI.close(w.map)
        ctx.saved(frozen)
    else clipboard(w,value) end
end
local function apply(w)
    if stale(w) then refresh(w,true,true) return end
    if not w.report then return end
    if w.opts.sources and w.opts.sources.choices then
        if w.exportMode=="empty" or not w.opts.sources.mixed.valid(w) then
            w.error=true;w.status=tr("PackChanged");return
        end
    end
    if w.importing then
        if w.managed then
            if w.installed then return end
            local ok,why=GuideImport.install(w.input.raw,w.report)
            if not ok then w.error=true;w.status=uiText(why);return end
            w.installed=uiText(require("CML_PackManager").importStatus(w.report.pack))
            refresh(w,true)
            return
        end
        -- In-place edits to a layer or local lock can change whether all
        -- members would be added, even before a new revision is assigned.
        if w.decoded.groups and w.importCache.destination~=Model.encode(w.doc) then
            refresh(w,true,true);return
        end
        local ok,reason=w.state:importShare(w.decoded,w.mode,w.opts.region)
        if ok then UI.close(w.map) else
            w.error=true
            w.status=(reason=="canvas backup failed" or reason=="canvas backup unavailable")
                and uiText("UI_CML_Canvas_BackupFailed") or tr("Failed")
        end
    elseif w.selectedOnly and w.selectionSize==0 then w.error=true w.status=tr("SelectionLost")
    elseif not stillVisible(w) then
        refresh(w,true,true)
        return
    elseif w.opts.sources and w.opts.sources.mixed and w.exportMode~="board" then
        local preview=w.frozenMix
        if not preview then w.error=true;w.status=uiText(w.mixError or "UI_CML_Mix_Invalid");return end
        if needsReview(preview) and not w.confirmMix then
            if not Review.open(w,preview,function() submitMixed(w,preview) end) then w.error=true;w.status=mix("Invalid") end
        else submitMixed(w,preview) end
    elseif #w.output.items==0 and (w.selectedOnly or not (w.opts.sources and w.previewPackJson)) then w.error=true w.status=tr("Empty")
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
local function toolbarBottom(ui)
    local bar=ui._cmlCanvasToolbar
    local r=bar and bar.avoidRect and bar:avoidRect()
    return r and r.y+r.h+6 or 0
end
local function bounds(ui,fh,rh,bottom)
    local width,height=math.min(ui.width-16,math.max(460,fh*26)),math.min(ui.height-16,rh*15)
    if width<260 or height<rh*5 then return end
    local y,h=Layout.mapPanelBounds(ui,fh,height,rh*5)
    if bottom>y and ui.height-bottom-8>=rh*5 then
        y,h=bottom,math.min(h,ui.height-bottom-8)
    end
    return width,h,y
end
function UI.open(ui,state,opts)
    if not ui or not state or not state.controller or not state.controller.doc or UI.isOpen(ui) then return false,"UI_CML_CanvasShareUI_Unavailable" end
    if not ISPanel then require("ISUI/ISPanel") end
    if not ISButton then require("ISUI/ISButton") end
    opts=opts or {}
    local fh=Layout.getFontHeight(UIFont.Small)
    local rh=math.max(fh+13,Theme.density().controlHeight+4)
    local bottom=toolbarBottom(ui)
    local width,height,y0=bounds(ui,fh,rh,bottom)
    if not width then return false,"UI_CML_CanvasShareUI_Unavailable" end
    local w=ISPanel:new(math.floor((ui.width-width)/2),y0,width,height)
    w.map,w.state,w.opts,w.importing=ui,state,opts,opts.import==true
    w.selectedOnly=opts.selectedOnly==true
    w.completeGroups={}
    w.onClose=opts.onClose
    w.validatePack=opts.validatePack
    if opts.sources then w.native,w.regionPack=opts.sources.native,opts.sources.pack end
    w.pack=not w.importing and opts.includePack==true and type(opts.packJson)=="string" and opts.packJson~=""
    local boardGuide=opts.sources and opts.sources.mixed and opts.sources.mixed.initialGuide
    w.exportMode,w.saveMix=(w.pack or boardGuide) and "guide" or "board",false
    w.full=not opts.region or opts.region.fullMap or opts.region.kind=="full"
    w.rh,w.fh,w.inner,w.buttons,w.layers=rh,fh,width-46,{},{}
    w:initialise()
    if w.setWantMouseEvents then w:setWantMouseEvents(true) end
    Controls.window(w,{popup=true,key="canvasShare",session=ui,space="map",placement="anchored",
        getTitle=function() return opts.sources and opts.sources.choices and mix("ReviewTitle") or tr(w.importing and "Import" or "Export") end,
        headerHeight=rh,footerHeight=2*rh+4,onClose=function()
            if ui.cmlCanvasShareUI==w then UI.key(ui,(Keyboard and Keyboard.KEY_ESCAPE) or 1,false) end
        end})
    ui:addChild(w)
    ui.cmlCanvasShareUI=w
    function w:render()
        -- B42 calls a parent's render after its children. Never overpaint
        -- the modal with the share summary, especially at large font sizes.
        if Review.isOpen(self) then return end
        local p=Theme.current().colors
        local c=self.error and p.danger or p.fgSecondary
        Layout.footer(self,self.status or "",14,height-2*rh,width-28,rh-4,1,c.r,c.g,c.b)
    end
    function w:onMouseWheel(d) return Review.isOpen(self) or self.body:onMouseWheel(d) end
    local half=math.floor((width-34)/2)
    button(w,w,"Cancel",tr("Close"),14,height-rh-5,half,"flat",function() UI.close(ui) end)
    button(w,w,"Apply",tr(w.importing and "Apply" or "ExportCopy"),20+half,height-rh-5,half,"primary",function() apply(w) end)
    -- ISWorldMap:render resizes the existing map. Keep the preview and its snapshot.
    local mapW,mapH,paused=ui.width,ui.height,Layout.pauseVisible()
    local paint=w.prerender
    function w:prerender()
        local pause,barBottom=Layout.pauseVisible(),toolbarBottom(ui)
        if mapW~=ui.width or mapH~=ui.height or paused~=pause or bottom~=barBottom then
            mapW,mapH,paused=ui.width,ui.height,pause
            bottom=barBottom
            local nw,nh,ny=bounds(ui,fh,rh,bottom)
            if nw then
                self:setX(math.floor((mapW-nw)/2));self:setY(ny)
                if nw~=width or nh~=height then
                    width,height,half=nw,nh,math.floor((nw-34)/2)
                    self:setWidth(width);self:setHeight(height);self.inner=width-46
                    local function footer(b,x,title)
                        b:setX(x);b:setY(height-rh-5);b:setWidth(half)
                        b:setTitle(Layout.truncateText(UIFont.Small,tr(title),half-14))
                    end
                    footer(self.buttons.Cancel,14,"Close")
                    footer(self.buttons.Apply,20+half,self.importing and "Apply" or "ExportCopy")
                    local function reflow()
                        local status,err=self.status,self.error
                        if stale(self) then refresh(self,true,true);return nil end
                        refresh(self,false,false,true)
                        self.status,self.error=status,err
                        return self.frozenMix
                    end
                    if Review.isOpen(self) then Review.reflow(self,reflow) else reflow() end
                end
            end
        end
        paint(self)
    end
    if w.importing then read(w,true) end
    refresh(w)
    if w.bringToTop then w:bringToTop() end
    return true,w
end
return UI
