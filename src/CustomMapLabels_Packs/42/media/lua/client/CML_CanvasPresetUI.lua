-- A single local library for the inspector, the eyedropper and new text/icons.
local Store=require("CML_CanvasPresets")
local Styles=require("CML_CanvasStyles")
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Layout=require("CML_Packs_UIUtil")
local Frame=require("CML_DialogFrame")
local translate=require("CML_GlyphFallback").translate
local UI={}
local buttonIcons={Save="save",Rename="edit",Delete="trash",Apply="check",Draw="pencil",
    MapPick="eyedropper",Confirm="check",Done="close"}
local function tr(key) return translate("UI_CML_CanvasStyles_"..key) end
local function swallow() return true end
local function place(w,x,y,width,height)
    w:setX(x);w:setY(y);w:setWidth(width);w:setHeight(height)
end
function UI.open(owner,source,inspector,focus)
    local fromLibrary=not inspector and owner.bar~=nil
    local bar=not inspector and (owner.bar or owner)
    local map=inspector and owner.map or bar.map
    local c=inspector and owner.controller or bar.state.controller
    local lib=Store.load()
    if not lib then
        if fromLibrary then owner.message=tr("Failed") end
        return false,"UI_CML_CanvasStyles_Failed"
    end
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    local sourceIsIcon=source and source.kind=="icon"
    local filterIcon=(inspector and sourceIsIcon) or (not inspector and not fromLibrary and bar and bar.state and bar.state.tool=="icon")
    local filterText=inspector and not sourceIsIcon
    local p=ISPanel:new(0,0,1,1)
    p:initialise()
    p.namedLibrary,p.buttons,p.index=true,{},1
    p.onMouseDown,p.onMouseUp,p.onRightMouseDown,p.onRightMouseUp=swallow,swallow,swallow,swallow
    local entry=ISTextEntryBox:new("",0,0,120,28)
    entry:initialise();entry:instantiate();p:addChild(entry);p.entry=entry
    if entry.setMaxTextLength then entry:setMaxTextLength(128) end
    local function current()
        if p.closed then return false end
        if inspector then return map._cmlCanvasProps==owner and owner.presetDialog==p
            and (not owner.validate or owner.validate()) end
        return map._cmlCanvasToolbar==bar and bar.popup==p and bar.state.controller==c
            and not c.gesture and not bar.state.modal and (not bar.state.validateContext or bar.state:validateContext())
    end
    function p:closePanel(back)
        if self.closed then return end
        self.closed=true;entry:unfocus();Frame.dispose(self,"dismiss")
        Layout.dismissButtonHints(self.buttons)
        self:setVisible(false);map:removeChild(self)
        if inspector then
            if owner.presetDialog==self then owner.presetDialog=nil;owner:coverPreset(false) end
        elseif bar.popup==self then
            bar.popup=nil
            if back and fromLibrary and map._cmlCanvasToolbar==bar then Styles.open(bar) end
        end
    end
    local function refresh(id)
        p.rows={}
        if filterIcon then
            for _,v in ipairs(Store.builtins("icon")) do
                p.rows[#p.rows+1]=v
                if v.id==id then p.index=#p.rows end
            end
        end
        for _,v in ipairs(lib.items) do
            local ok=(filterIcon and v.sample.kind=="icon")
                or (filterText and (v.sample.kind=="text" or v.sample.kind=="note"))
                or (not filterIcon and not filterText)
            if ok then
                p.rows[#p.rows+1]=v
                if v.id==id then p.index=#p.rows end
            end
        end
        if not filterIcon and not filterText then
            for _,v in ipairs(Store.builtins("icon")) do
                p.rows[#p.rows+1]=v
                if v.id==id then p.index=#p.rows end
            end
        end
        p.index=math.max(1,math.min(p.index,#p.rows))
        p.selected=p.rows[p.index]
        local editable=p.selected~=nil and not p.selected.builtin
        p.buttons.Save:setEnable(source~=nil)
        for _,k in ipairs({"Prev","Next"}) do p.buttons[k]:setEnable(#p.rows>1) end
        if p.buttons.Rename then p.buttons.Rename:setEnable(editable) end
        if p.buttons.Delete then p.buttons.Delete:setEnable(editable) end
        if p.buttons.Draw then p.buttons.Draw:setEnable(p.selected~=nil) end
        if p.buttons.MapPick then p.buttons.MapPick:setEnable(true) end
        p.buttons.Apply:setEnable(p.selected~=nil and (inspector or c:selectionCount()>0))
        p.buttons.Confirm:setEnable(p.pending~=nil)
        local b=p.buttons.Confirm
        local title=tr(p.pending and p.pending.op=="Delete" and "DeleteNow" or "Confirm")
        local shown=Layout.truncateText(UIFont.Small,title,b.width-30)
        b:setTitle(shown);Layout.captionHint(b,shown,title)
    end
    local function cancelPending()
        p.pending,p.message=nil,nil
        refresh()
    end
    function p:key(key,release)
        if not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
            if bar then bar.consume=key end
            if self.pending then cancelPending() else self:closePanel(true) end
        end
        return true
    end
    function entry:onOtherKey(key) p:key(key,false) end
    local function text() return entry.getInternalText and entry:getInternalText() or entry:getText() end
    local function action(self,b)
        if not current() or self.dragging or self.buttons[b.key]~=b or b.enable==false or b.enabled==false then return end
        local k,v,pending=b.key,self.selected,self.pending
        local name=text()
        self.pending,self.message=nil,nil
        if k=="Done" then self:closePanel(true);return end
        if k=="MapPick" and bar then
            self:closePanel(false)
            Styles.startMapPick(bar,"named")
            return
        end
        if k=="Prev" or k=="Next" then
            self.index=(self.index-1+(k=="Next" and 1 or -1))%#self.rows+1
            local picked=self.rows[self.index]
            entry:setText(picked and not picked.builtin and picked.name or "")
        elseif k=="Draw" or k=="Apply" then
            local stale=false
            if not (v and v.builtin) then
                local latest=Store.load()
                stale=not latest or latest.disk[1]~=lib.disk[1] or latest.disk[2]~=lib.disk[2]
            end
            if stale then self.message=tr("Stale")
            elseif k=="Draw" then
                if Styles.useNamed(bar.state,v.id) then self:closePanel();return end
            elseif inspector then
                if owner:applyPreset(v.sample) then self:closePanel();return end
            else
                local ok,n=Styles.apply(c,v.sample)
                if ok then self:closePanel();if n>0 then bar.state:changed() end;return end
            end
            self.message=self.message or tr("Unavailable")
        else
            local confirm
            if k=="Confirm" then
                if not pending or pending.name~=name then cancelPending();return end
                k,confirm=pending.op,pending.id
            end
            local updated,why,id=Store.change(lib,k,v and not v.builtin and v.id or nil,name,source,confirm)
            if updated then
                lib=updated
                local toolbar=map._cmlCanvasToolbar
                local state=toolbar and toolbar.state
                if state and state.namedPreset==id then
                    -- The armed next stroke is an independent copy. An
                    -- overwrite/delete must not silently change it.
                    if k=="Rename" and state.namedPresetName then state.namedPresetName=Store.find(lib,id).name
                    else state.namedPreset,state.namedPresetName=nil,nil end
                end
                self.message=tr(k=="Delete" and "Deleted" or "Saved")
                refresh(id)
                entry:setText(self.selected and not self.selected.builtin and self.selected.name or "")
                return
            end
            self.message=tr(why)
            if why=="ConfirmDelete" or why=="ConfirmReplace" then
                local target=Store.find(lib,id)
                self.pending={op=k,id=id,name=name}
                self.message=self.message.."  "..target.name
            end
        end
        refresh()
    end
    local function button(key,role)
        local b=ISButton:new(0,0,120,26,"",p,action)
        b.key=key;b:initialise();p:addChild(b);p.buttons[key]=b
        local icon=buttonIcons[key]
        Controls.paint(b,role or "flat",icon and {icon=icon} or nil)
    end
    button("Prev");button("Next");button("Save","primary");button("Rename");button("Delete","danger")
    button("Apply","selected");if not inspector then button("Draw");button("MapPick") end
    button("Confirm","primary");button("Done")
    Controls.window(p)
    Frame.attachPopup(p,{key="canvas.namedPresets",session=map,space="map",placement="free",
        getTitle=function() return tr("Named").."   "..#lib.items.."/"..Store.LIMIT end,
        onClose=function() p:closePanel(true) end,
        getAvoidRects=function()
            local tb=map._cmlCanvasToolbar
            local rect=tb and tb.avoidRect and tb:avoidRect()
            if rect then return {rect} end
        end})
    Layout.dragMapPanel(p,map,function() return Frame.titleHeight(p) end,current,"namedPresets")
    function p:resize()
        local fh=Layout.getFontHeight(UIFont.Small)
        local head=Frame.titleHeight(self)
        local w=math.min(map.width-16,math.max(540,fh*20))
        local row=math.max(30,fh+12,Theme.density().controlHeight)
        local desired=head+6*row+16
        local y,h=Layout.mapPanelBounds(map,fh,desired,desired)
        self:setWidth(w);self:setHeight(h)
        if self.moved then
            Layout.placeMapPanel(self,map,fh,self.x,self.y)
        else
            place(self,math.floor((map.width-w)/2),math.max(4,y),w,h)
        end
        self.row,self.fh,self.bodyTop=row,fh,head+6
        self.mapW,self.mapH,self.theme,self.paused=map.width,map.height,Theme.revision(),Layout.pauseVisible()
        local function cell(key,x,line,width,title)
            local b=self.buttons[key]
            local pad=buttonIcons[key] and 30 or 14
            place(b,x,self.bodyTop+row*line,width,row-4)
            local full=title or tr(key)
            local shown=Layout.truncateText(UIFont.Small,full,math.max(12,width-pad))
            b:setTitle(shown);Layout.captionHint(b,shown,full)
        end
        cell("Prev",12,0,row,"<");cell("Next",w-12-row,0,row,">")
        Layout.captionHint(self.buttons.Prev,"",tr("Prev"));Layout.captionHint(self.buttons.Next,"",tr("Next"))
        place(entry,12,self.bodyTop+row*1,w-24,row-4)
        local third=math.floor((w-32)/3)
        for i,k in ipairs({"Save","Rename","Delete"}) do cell(k,12+(i-1)*(third+4),2,third) end
        local half=math.floor((w-28)/2)
        cell("Apply",12,3,inspector and w-24 or half,inspector and tr("ApplyHere") or nil)
        if not inspector then cell("Draw",16+half,3,half) end
        if not inspector then
            cell("MapPick",12,5,third)
            cell("Confirm",16+third,5,third)
            cell("Done",20+2*third,5,w-24-(8+2*third))
        else
            cell("Confirm",12,5,half);cell("Done",16+half,5,half)
        end
        refresh()
    end
    p.layout=p.resize
    local drawPanel=p.prerender
    function p:prerender()
        if self.mapW~=map.width or self.mapH~=map.height or self.theme~=Theme.revision()
            or self.paused~=Layout.pauseVisible() or self.fh~=Layout.getFontHeight(UIFont.Small) then
            self:resize()
        end
        if drawPanel then drawPanel(self) end
    end
    function p:onMouseWheel(delta)
        if delta~=0 and #self.rows>1 then action(self,self.buttons[delta>0 and "Next" or "Prev"]) end
        return true
    end
    function p:render()
        if self.checkDrag then self:checkDrag() end
        local fg=Theme.current().colors.fgPrimary
        local function line(row,x,value,v)
            local y=self.bodyTop+row*self.row+math.floor((self.row-self.fh-4)/2)
            local tx=x
            if v and v.sample and v.sample.style then
                local st=v.sample.style
                local col=st.ink or st.color
                if col then
                    if st.background and self.drawRect then
                        self:drawRect(tx-1,y+1,14,self.fh-1,math.max(.4,st.background.a or .8),st.background.r or .1,st.background.g or .1,st.background.b or .1)
                    end
                    self:drawRect(tx,y+2,12,self.fh-3,1,col.r or 1,col.g or 1,col.b or 1)
                    if type(st.stroke)=="number" and st.stroke>0 and type(st.halo)=="table" and self.drawRectBorder then
                        self:drawRectBorder(tx-1,y+1,14,self.fh-1,1,st.halo.r or 1,st.halo.g or 1,st.halo.b or 1)
                    end
                    tx=tx+18
                end
            end
            self:drawText(Layout.truncateText(UIFont.Small,value,self.width-tx-x),tx,y,fg.r,fg.g,fg.b,1,UIFont.Small)
        end
        local v=self.selected
        local label=tr("Empty")
        if v then
            local badge=v.builtin and ("["..tr("BuiltinBadge").."] ") or ""
            local kind=translate("UI_CML_BoardBar_"..v.sample.kind)
            local fx=Styles.summaryEffects and Styles.summaryEffects(v.sample) or ""
            label=self.index.."/"..#self.rows.."  "..badge..v.name.."  ("..kind..")"..fx
        end
        line(0,18+self.row,label,v)
        line(4,12,self.message or tr(source and "NameHint" or "SampleFirst"))
    end
    if inspector then
        owner.presetDialog=p;owner:coverPreset(true)
    else
        if fromLibrary then owner:closePanel() end
        bar.popup=p
    end
    map:addChild(p);p:resize()
    if focus and entry.focus then entry:focus() end
    return true,p
end
return UI
