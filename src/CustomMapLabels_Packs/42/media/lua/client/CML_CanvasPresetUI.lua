-- A single local library for the inspector, the eyedropper and new text.
local Store=require("CML_CanvasPresets")
local Styles=require("CML_CanvasStyles")
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Layout=require("CML_Packs_UIUtil")
local translate=require("CML_GlyphFallback").translate
local UI={}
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
    local p=ISPanel:new(0,0,1,1)
    p:initialise();Controls.window(p)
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
        self.closed=true;entry:unfocus();Layout.dismissButtonHints(self.buttons)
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
        for _,v in ipairs(lib.items) do
            if not inspector or v.sample.kind=="text" or v.sample.kind=="note" then
                p.rows[#p.rows+1]=v
                if v.id==id then p.index=#p.rows end
            end
        end
        p.index=math.max(1,math.min(p.index,#p.rows))
        p.selected=p.rows[p.index]
        p.buttons.Save:setEnable(source~=nil)
        for _,k in ipairs({"Prev","Next"}) do p.buttons[k]:setEnable(#p.rows>1) end
        for _,k in ipairs({"Rename","Delete","Draw"}) do
            if p.buttons[k] then p.buttons[k]:setEnable(p.selected~=nil) end
        end
        p.buttons.Apply:setEnable(p.selected~=nil and (inspector or c:selectionCount()>0))
        p.buttons.Confirm:setEnable(p.pending~=nil)
        local b=p.buttons.Confirm
        local title=tr(p.pending and p.pending.op=="Delete" and "DeleteNow" or "Confirm")
        local shown=Layout.truncateText(UIFont.Small,title,b.width-14)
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
        if not current() or self.buttons[b.key]~=b or b.enable==false or b.enabled==false then return end
        local k,v,pending=b.key,self.selected,self.pending
        local name=text()
        self.pending,self.message=nil,nil
        if k=="Done" then self:closePanel(true);return end
        if k=="Prev" or k=="Next" then
            self.index=(self.index-1+(k=="Next" and 1 or -1))%#self.rows+1
            entry:setText(self.rows[self.index].name)
        elseif k=="Draw" or k=="Apply" then
            local latest=Store.load()
            if not latest or latest.disk[1]~=lib.disk[1] or latest.disk[2]~=lib.disk[2] then self.message=tr("Stale")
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
            local updated,why,id=Store.change(lib,k,v and v.id,name,source,confirm)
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
                entry:setText(self.selected and self.selected.name or "")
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
        Controls.paint(b,role or "flat")
    end
    button("Prev");button("Next");button("Save","primary");button("Rename");button("Delete","danger")
    button("Apply","selected");if not inspector then button("Draw") end
    button("Confirm","primary");button("Done")
    function p:resize()
        local fh=Layout.getFontHeight(UIFont.Small)
        local w=math.min(map.width-16,math.max(510,fh*19))
        local row=math.max(30,fh+12,Theme.density().controlHeight)
        local y,h=Layout.mapPanelBounds(map,fh,7*row+20,7*row+20)
        place(self,math.floor((map.width-w)/2),math.max(4,y),w,h)
        self.row,self.fh=row,fh
        self.mapW,self.mapH,self.theme,self.paused=map.width,map.height,Theme.revision(),Layout.pauseVisible()
        local function cell(key,x,line,width,title)
            local b=self.buttons[key]
            place(b,x,10+row*line,width,row-4)
            local full=title or tr(key)
            local shown=Layout.truncateText(UIFont.Small,full,width-14)
            b:setTitle(shown);Layout.captionHint(b,shown,full)
        end
        cell("Prev",12,1,row,"<");cell("Next",w-12-row,1,row,">")
        Layout.captionHint(self.buttons.Prev,"",tr("Prev"));Layout.captionHint(self.buttons.Next,"",tr("Next"))
        place(entry,12,10+row*2,w-24,row-4)
        local third=math.floor((w-32)/3)
        for i,k in ipairs({"Save","Rename","Delete"}) do cell(k,12+(i-1)*(third+4),3,third) end
        local half=math.floor((w-28)/2)
        cell("Apply",12,4,inspector and w-24 or half,inspector and tr("ApplyHere") or nil)
        if not inspector then cell("Draw",16+half,4,half) end
        cell("Confirm",12,6,half);cell("Done",16+half,6,half)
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
        local fg=Theme.current().colors.fgPrimary
        local function line(row,x,value)
            self:drawText(Layout.truncateText(UIFont.Small,value,self.width-2*x),x,
                8+row*self.row+math.floor((self.row-self.fh)/2),fg.r,fg.g,fg.b,1,UIFont.Small)
        end
        line(0,12,tr("Named").."   "..#lib.items.."/"..Store.LIMIT)
        local v=self.selected
        line(1,18+self.row,v and self.index.."/"..#self.rows.."   "..v.name or tr("Empty"))
        line(5,12,self.message or tr(source and "NameHint" or "SampleFirst"))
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
