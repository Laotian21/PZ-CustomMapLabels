local uiText=require("CML_GlyphFallback").translate
-- A separate form: never pass local edits to the author draft pipeline.
local Personal=require("CML_PersonalLabels")
local Picker=require("CML_MapPicker")
local Registry=require("CML_Registry")
local Engine=require("CML_Engine")
local AuthorStyle=require("CML_AuthorStyle")
local Templates=require("CML_AuthorTemplates")
local Options=require("CML_Options")
local Mine=require("CML_MyLabels")
local Map=require("CML_MapIndex")
local Visibility=require("CML_Visibility")
local Workbench=require("CML_WorkbenchUI")
local Theme=require("CML_Theme")
local ThemeControls=require("CML_ThemeControls")
local Editor={}
local function tr(k) return uiText("UI_CML_Personal_"..k) end
local fields={"cn","en","x","y","scale"}

local function baseFor(row)
    local base=Registry.buildLabelProps(row.rawLabel)
    if row.scope=="vanilla" then
        local original=Engine.activeSites[row.id]
        if not original then return end
        for k,v in pairs(original) do base[k]=v end
        for k,v in pairs(row.rawLabel) do base[k]=v end
    end
    base.cn,base.en=row.textCn,row.textEn
    -- This local-only preference is intentionally outside the author style
    -- schema and never reaches a native symbol or exported label DTO.
    base.groundOverride=nil
    base.type=row.type
    return base
end

function Editor.prepare(row)
    local base=baseFor(row)
    if not base then return end
    row.base=base
    if row.scope=="mine" then return end
    local patch=Personal.get(row.scope,row.id,row.key)
    row.custom=patch~=nil
    if patch then
        row.textCn,row.textEn=patch.cn or row.textCn,patch.en or row.textEn
        Personal.apply(row,patch,row.type)
    end
end

-- Compare the raw controls so invalid input is protected too. The author
-- draft baseline deliberately excludes these personal preferences.
local function fingerprint(w)
    local values={tostring(w.groundOverride),w.myKind or "",tostring(w.myMap and w.myMap.selected)}
    for _,k in ipairs(fields) do
        local text=w:readBox(w.localBoxes[k])
        values[#values+1]=#text..":"..text
    end
    local style={}
    for k,v in pairs(w.stylePatch or {}) do style[#style+1]=k.."="..tostring(v) end
    table.sort(style)
    return table.concat(values,"|").."|"..table.concat(style,",")
end

function Editor.mayLeave(w)
    local now=fingerprint(w)
    if now~=w.personalBaseline and now~=w.personalDiscard then
        w.personalDiscard=now
        return false
    end
    w.personalDiscard=nil
    return true
end

local function back(w)
    local row=w.boundRow
    if w.localReadFailed then Personal.reload();Mine.reload();w.localReadFailed=nil end
    w:showList(row.scope,true)
    local list=w.labelList
    for i,it in ipairs(list.items) do
        if it.item.id==row.id and it.item.key==row.key then list.selected=i;break end
    end
    if list.setYScroll then list:setYScroll(w.personalScroll or 0) end
    w:refreshPin()
end

local function fail(w,key)
    w.statusMsg,w.statusIsError=tr(key),true
end

local function disarm(w)
    w.localResetPending=nil
    local title=w.boundRow.scope=="mine" and tr("Delete") or tr("Restore")
    w.localResetBtn:setTitle(w.localFit(UIFont.Small,title,w.localResetBtn.width-16))
    w.localResetBtn:setTooltip(title)
    Workbench.paint(w.localResetBtn,w.boundRow.scope=="mine" and "danger" or "light")
end

function Editor.escape(w)
    if w.localResetPending then
        disarm(w)
        w.statusMsg,w.statusIsError=tr("Help"),false
    elseif w:mayLeaveForm() then back(w) end
end

local function setupChoices(w,row)
    local mine=row.scope=="mine"
    for _,box in ipairs({w.myMap,w.myTemplate}) do box:setVisible(mine) end
    if not mine then return end
    w.myKind=row.type
    for i,kind in ipairs(Templates.order) do
        if kind==row.type then w.myTemplate:setSelected(i) end
    end
    local choices=Mine.choices()
    w.myChoices=choices
    local box=w.myMap
    if box.clear then box:clear() else box.options={} end
    local selected=1
    box:addOption(tr("Auto"))
    local found=false
    for _,entry in ipairs(choices) do
        if row.dir==entry.dir and row.modId==entry.modId then found=true;break end
    end
    if row.dir and not found then
        choices[#choices+1]={dir=row.dir,modId=row.modId,title=tr("Paused").." "..row.dir}
    end
    for i,entry in ipairs(choices) do
        box:addOption(entry.title)
        if row.dir==entry.dir and row.modId==entry.modId then selected=i+1 end
    end
    box:setSelected(selected)
    w:updateMyMap()
end

local function edit(w,row)
    local list=w.labelList
    if not row or not row.base then return end
    if row.scope=="mine" and not w.myMap then return end
    if row.scope~="mine" and not Personal.unique(row.scope,row.id,row.key) then w.title=tr("Ambiguous"); return end
    w:closeOwnedCombo()
    w:setPage(false)
    w.boundRow,w.stylePatch=row,{}
    w.groundOverride=row.groundOverride
    if w.updateGroundButton then w:updateGroundButton() end
    w.personalScroll=list.getYScroll and list:getYScroll()
    w.title=tr(row.fresh and "NewTitle" or "Title").."  /  "..Templates.name(row.type)
    w.statusMsg,w.statusIsError=tr("Help"),false
    if row.scope~="vanilla" and Options.getColorMode()==2 then w.statusMsg=tr("Inherit") end
    for _,k in ipairs(fields) do
        local v=row[k]
        if k=="cn" then v=row.textCn elseif k=="en" then v=row.textEn end
        w:writeBox(w.localBoxes[k],tostring(v or ""))
    end
    if row.fresh then w.statusMsg=tr("NewHelp") end
    setupChoices(w,row)
    w.localViewport:contentHeight(row.scope=="mine" and w.mineHeight or w.personalHeight)
    if w.localViewport.setYScroll then w.localViewport:setYScroll(0) end
    disarm(w)
    w.localResetBtn:setEnable(row.custom or (row.scope=="mine" and not row.fresh))
    w.previousPick=nil
    w.undoPickBtn:setEnable(false)
    w.personalBaseline,w.personalDiscard=fingerprint(w),nil
end

-- Diagnostics may know a tracker UID but not the registry owner. Resolve
-- only active entries and reject collisions across the two builtin sources.
function Editor.resolve(scope,id,key)
    if not Visibility.identity({scope=scope,id=id,key=key}) then return end
    local tool=CustomMapLabels and CustomMapLabels.DebugTool
    if scope~="mine" and not (tool and tool.listMapLabels) then return end
    local rows=scope=="mine" and Mine.rows() or tool.listMapLabels(scope,0,0,id)
    local found
    for _,row in ipairs(rows) do
        if row.id==id and (scope=="vanilla" or row.key==key) then
            if found then return end
            found=row
        end
    end
    if not found or (scope~="mine" and not Personal.unique(scope,id,found.key)) then return end
    if scope=="mine" and Mine.readFailed() then return end
    Editor.prepare(found)
    if found.base then return found end
end
function Editor.resolveUID(uid)
    if type(uid)~="string" then return end
    local id=uid:match("^__personal__/CML_Local_(p[1-9]%d*)$")
    if id then return Editor.resolve("mine",id,"CML_Local_"..id) end
    local key=uid:match("^__builtin__/([^/]+)$")
    if not key then return end
    local found
    for _,scope in ipairs({"mod","extra","vanilla"}) do
        local tool=CustomMapLabels and CustomMapLabels.DebugTool
        if not (tool and tool.listMapLabels) then return end
        for _,row in ipairs(tool.listMapLabels(scope,0,0)) do
            if row.key==key then
                if found then return end
                found=row
            end
        end
    end
    if found then return Editor.resolve(found.scope,found.id,key) end
end
function Editor.open(w)
    if not w.browsing or w.resetAction then return end
    local item=w.labelList.items[w.labelList.selected]
    edit(w,item and item.item)
end

function Editor.new(w)
    if not w.browsing or w.listScope~="mine" or w.resetAction then return end
    local x,y=w.initX,w.initY
    local base=Registry.buildLabelProps({key="CML_Local_new",type="Town",x=x,y=y})
    local row={scope="mine",id="new",fresh=true,key=base.key,rawLabel=base,x=x,y=y,
        type=base.type,scale=base.scale,textCn="",textEn=""}
    Editor.prepare(row)
    edit(w,row)
end

function Editor.reload(w)
    if not Mine.reload() then w:showList("mine");w.title=tr("ReadError");return end
    -- An asynchronous rebuild must finish before the rows are resolved.
    if Map.ensure() then Map.invalidate(false) end
    if not Map.ensure() then w:showList("mine");return end
    local ok=Engine.sync(w.mapUI)
    w:showList("mine")
    if not ok then w.title=uiText("UI_CML_Draft_PrefSyncFailed") end
end

local function changeTemplate(w,combo)
    local kind=Templates.order[combo.selected]
    if not kind or kind==w.myKind then return end
    disarm(w)
    w.myKind=kind
    local base=Registry.resolveTemplate(kind)
    w:writeBox(w.scaleBox,tostring(base.scale))
    w.stylePatch={}
    w.title=tr(w.boundRow.fresh and "NewTitle" or "Title").."  /  "..Templates.name(kind)
    w.statusMsg,w.statusIsError=tr("TemplateApplied"),false
end

local function collect(w)
    local row=w.boundRow
    local mine=row.scope=="mine"
    local kind=mine and w.myKind or row.type
    local base=mine and Registry.resolveTemplate(kind) or row.base
    local label={type=kind,key=row.key,text={}}
    local patch={}
    for _,k in ipairs(fields) do
        local v=w:readBox(w.localBoxes[k])
        if k=="cn" or k=="en" then
            if v~=base[k] then v=v:gsub("^%s+",""):gsub("%s+$","") end
            if v=="" then v=base[k] end
            label.text[k]=v
        else
            v=v==tostring(row[k]) and row[k] or tonumber(v)
            if not v then return end
            label[k]=v
        end
        if v~=base[k] then patch[k]=v end
    end
    if mine and not (patch.cn or patch.en) then return end
    for _,k in ipairs(AuthorStyle.fields) do
        local v=w.stylePatch[k] or (kind==row.type and row[k]) or (mine and kind==row.type and row.base[k]) or base[k]
        label[k]=v
        if v~=base[k] then patch[k]=v end
    end
    label.groundOverride=w.groundOverride
    if w.groundOverride ~= base.groundOverride then patch.groundOverride=w.groundOverride end
    if (patch.minZoom or patch.maxZoom) and not Templates.valid(kind,label.minZoom,label.maxZoom) then return end
    if not Personal.valid(patch) then return end
    return patch,{label=label,scope=row.scope,id=row.id,
        explicitInk=patch.r~=nil or patch.g~=nil or patch.b~=nil or patch.a~=nil
            or (not mine and (row.rawLabel.r~=nil or row.rawLabel.g~=nil or row.rawLabel.b~=nil or row.rawLabel.a~=nil))}
end

local function style(w)
    disarm(w)
    local patch,rec=collect(w)
    if not patch then return fail(w,"Invalid") end
    if rec.scope=="mine" then
        local full=Registry.buildLabelProps(rec.label)
        rec.label=full
    end
    local ok,reason=AuthorStyle.open(w,rec,w.localFontH,w.localFit)
    if not ok then w.statusMsg,w.statusIsError=reason,true end
end

local function saveMine(w,patch,remove)
    local row=w.boundRow
    local id,rec
    if not row.fresh then id=row.id end
    if not remove then
        local choice=w.myChoices[w.myMap.selected-1]
        local dir,modId
        if choice then dir,modId=choice.dir,choice.modId
        else
            dir,modId=Mine.at(patch.x,patch.y)
            if dir~=w.autoDir or modId~=w.autoModId then
                w:updateMyMap()
                return fail(w,"MapChanged")
            end
        end
        if not dir then return fail(w,"ChooseMap") end
        rec={dir=dir,modId=modId,kind=w.myKind,props=patch}
    elseif not id then return end
    local saved=Mine.save(id,rec,w.mySnapshot)
    if not saved then
        w.localReadFailed=true
        disarm(w)
        return fail(w,"Failed")
    end
    local cleaned=true
    if remove then
        if Visibility.hidden("mine",id,row.key) then cleaned=Visibility.setHidden("mine",id,row.key,false) end
        if Visibility.get("mine",id,row.key) then cleaned=Visibility.set("mine",id,row.key,false) and cleaned end
    end
    w:refreshVisibility({scope="mine",id=saved,key="CML_Local_"..saved,fresh=row.fresh},false)
    if not cleaned then w.title=tr("CleanupError") end
end

local function commit(w,reset)
    local row=w.boundRow
    local patch={}
    if not reset then
        disarm(w)
        patch=collect(w)
        if not patch then return fail(w,"Invalid") end
    elseif not w.localResetPending then
        w.localResetPending=true
        w.localResetBtn:setTitle(w.localConfirmText)
        w.localResetBtn:setTooltip(tr("Confirm"))
        Workbench.paint(w.localResetBtn,"danger")
        w.statusMsg,w.statusIsError=tr(row.scope=="mine" and "ConfirmDelete" or "ConfirmHelp"),true
        return
    end
    if row.scope=="mine" then return saveMine(w,patch,reset) end
    if not Personal.save(row,patch,w.personalSnapshot) then
        disarm(w)
        w.localReadFailed=true
        return fail(w,"Failed")
    end
    w:refreshVisibility(row,false)
end

function Editor.create(w,pad,bh,fh,fit,measure)
    local width=w.width-2*pad
    local col=math.floor((width-24)/4)
    local bottom=w.height-pad-bh
    w.localFontH,w.localFit=fh,fit
    w.formWidgets,w.localBoxes,w.localLabels={},{},{}
    local function add(b)
        w.formWidgets[#w.formWidgets+1]=b
        return b
    end
    local function button(i,key,fn)
        local title=tr(key)
        local b=ISButton:new(pad+(i-1)*(col+8),bottom,col,bh,fit(UIFont.Small,title,col-16),w,fn)
        b:initialise()
        b:setTooltip(title)
        w:addChild(b)
        return add(b)
    end
    w.localStyleBtn=button(1,"Style",style)
    w.localResetBtn=button(2,"Restore",function(win) commit(win,true) end)
    w.localConfirmText=fit(UIFont.Small,tr("Confirm"),col-16)
    w.localSaveBtn=button(3,"Save",function(win) commit(win,false) end)
    w.localBackBtn=button(4,"Back",Editor.escape)
    Workbench.paint(w.localBackBtn,"light")
    Workbench.paint(w.localSaveBtn,"primary")
    Workbench.paint(w.localStyleBtn,"flat")
    w.statusY=bottom-fh-12
    local viewTop=w.contentTop
    local body=add(ThemeControls.viewport(w,0,viewTop,w.width,w.statusY-viewTop-6))
    w.localViewport=body
    body.beforeScroll=function() w:closeOwnedCombo() end
    body.paintContent=function(panel) Editor.draw(w,pad,panel) end
    width=width-18
    local captionH=w.stacked and fh+4 or 0
    local step=bh+captionH+8
    local top=captionH+4
    local left=w.stacked and 0 or math.floor(width*0.31)
    local captionW=w.stacked and width or left-8
    local captionOffset=w.stacked and -captionH or math.floor((bh-fh)/2)
    w.personalHeight,w.mineHeight=#fields*step+4,(#fields+2)*step+4
    w.localLabelsExtra={}
    if ISComboBox and ISComboBox.new then
        local function combo(index,key,fn)
            local y=top+(#fields+index-1)*step
            local box=ISComboBox:new(pad+left,y,width-left,bh,w,fn)
            box:initialise()
            body:addChild(box)
            Workbench.field(box)
            w.localLabelsExtra[index]={title=fit(UIFont.Small,tr(key),captionW),y=y+captionOffset}
            return add(box)
        end
        w.myMap=combo(1,"Map",function(win) disarm(win);win:updateMyMap() end)
        w.myTemplate=combo(2,"Template",changeTemplate)
        for _,kind in ipairs(Templates.order) do w.myTemplate:addOption(Templates.name(kind)) end
        function w:updateMyMap()
            if not self.boundRow or self.boundRow.scope~="mine" then return end
            local dir,id=Mine.at(tonumber(self:readBox(self.xBox)),tonumber(self:readBox(self.yBox)))
            self.autoDir,self.autoModId=dir,id
            local title=tr("Auto")
            for _,choice in ipairs(self.myChoices) do
                if dir==choice.dir and id==choice.modId then title=title.."  /  "..choice.title;break end
            end
            self.myMap.options[1]=title
        end
    end
    local pick=uiText("UI_CML_AStyle_Pick")
    local undo=tr("UndoPick")
    local bw=math.min(math.floor((width-left)*0.48),
        math.ceil(math.max(measure(UIFont.Small,pick),measure(UIFont.Small,undo),
            measure(UIFont.Small,tr("GroundFollow")),measure(UIFont.Small,tr("GroundOn")),measure(UIFont.Small,tr("GroundOff"))))+24)
    local function side(i,title,fn)
        local b=ISButton:new(pad+width-bw,top+(i-1)*step,bw,bh,fit(UIFont.Small,title,bw-16),w,fn)
        b:initialise()
        b:setTooltip(title)
        body:addChild(b)
        return add(b)
    end
    local function groundKey(value)
        if value==true then return "GroundOn" end
        if value==false then return "GroundOff" end
        return "GroundFollow"
    end
    local function updateGroundButton(win)
        if not win.groundBtn then return end
        local title=tr(groundKey(win.groundOverride))
        win.groundBtn:setTitle(fit(UIFont.Small,title,win.groundBtn.width-16))
        win.groundBtn:setTooltip(title.."  /  "..tr("GroundHelp"))
        Workbench.paint(win.groundBtn,win.groundOverride==false and "light" or win.groundOverride==true and "selected" or "flat")
    end
    w.updateGroundButton=updateGroundButton
    w.pickBtn=side(3,pick,function(win)
        disarm(win)
        Picker.pick(win,fh,fit,measure)
    end)
    w.undoPickBtn=side(4,undo,function(win)
        if not win.previousPick then return end
        disarm(win)
        win:writeBox(win.xBox,win.previousPick.x)
        win:writeBox(win.yBox,win.previousPick.y)
        if win.updateMyMap then win:updateMyMap() end
        win.previousPick=nil
        win.undoPickBtn:setEnable(false)
        win.statusMsg,win.statusIsError=tr("Undone"),false
    end)
    w.groundBtn=side(5,tr("GroundFollow"),function(win)
        if win.groundOverride==nil then win.groundOverride=true
        elseif win.groundOverride==true then win.groundOverride=false
        else win.groundOverride=nil end
        disarm(win)
        updateGroundButton(win)
    end)
    Workbench.paint(w.pickBtn,"flat")
    Workbench.paint(w.undoPickBtn,"light")
    updateGroundButton(w)
    for i,k in ipairs(fields) do
        local y=top+(i-1)*step
        -- The perspective tri-state button occupies the right side of the
        -- scale row as well as the coordinate rows. Keep the text field clear
        -- on narrow and large-font layouts.
        local reserve=(k=="x" or k=="y" or k=="scale") and bw+8 or 0
        local box=add(w:attachBox(body,pad+left,y,width-left-reserve,bh,""))
        local onChange=box.onTextChange
        box.onTextChange=function(control,...)
            if w.localResetPending then
                disarm(w)
                w.statusMsg,w.statusIsError=tr("Help"),false
            end
            if onChange then return onChange(control,...) end
        end
        w.localBoxes[k]=box
        w.localLabels[i]={title=fit(UIFont.Small,tr(k),captionW),y=y+captionOffset}
    end
    w.xBox,w.yBox,w.scaleBox=w.localBoxes.x,w.localBoxes.y,w.localBoxes.scale
end

function Editor.draw(w,pad,panel)
    local ink=Theme.current().colors.fgSecondary
    if w.boundRow and w.boundRow.scope=="mine" then
        local x,y=w:readBox(w.xBox),w:readBox(w.yBox)
        if x~=w.lastLocalX or y~=w.lastLocalY or Map.revision()~=w.lastMapRevision then
            w.lastLocalX,w.lastLocalY,w.lastMapRevision=x,y,Map.revision()
            w:updateMyMap()
        end
        for _,line in ipairs(w.localLabelsExtra) do
            Workbench.text(panel,line.title,pad,line.y,ink)
        end
    end
    for _,line in ipairs(w.localLabels) do
        Workbench.text(panel,line.title,pad,line.y,ink)
    end
end

return Editor
