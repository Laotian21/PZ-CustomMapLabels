-- Dragging previews a color. A release commits one edit on an existing object.
local Style=require("CML_Style")
local Palette=require("CML_Palette")
local History=require("CML_CanvasHistory")
local Drag=require("CML_StyleControls")
local Theme=require("CML_Theme")
local Layout=require("CML_Packs_UIUtil")
local Picker={}

local function visible(w,state)
    for _,b in ipairs({w.body,w.buttons.Apply,w.buttons.Cancel or w.buttons.undo,w.buttons.redo}) do
        if b.setVisible then b:setVisible(state) end
    end
end
function Picker.close(w)
    local p=w.picker
    if not p then return end
    w.picker=nil
    w:releasePopup()
    w.preview=p.before
    if p.hexBox then p.hexBox:unfocus() end
    p.gesture=nil
    if p.setCapture then p:setCapture(false) end
    Layout.dismissButtonHints(p.buttons)
    p:setVisible(false)
    w:removeChild(p)
    visible(w,true)
end

local function control(p,key,title,x,y,width,fn)
    local shown=Layout.truncateText(UIFont.Small,title,width-10)
    local b=ISButton:new(x,y,width,p.rh-4,shown,p,function()
        if p.owner.picker==p and not p.gesture then fn() end
    end)
    b:initialise()
    Layout.captionHint(b,shown,title)
    Drag.paint(b,key=="Apply" and "primary" or "flat")
    p:addChild(b)
    p.buttons[key]=b
end

local function loadColor(p)
    local token=p.value
    local c=p.parse(token) or p.default
    p.hue,p.sat,p.bright=Style.hsb(c)
    p.rgb,p.alpha=c,c.a or p.default.a or 1
    p.suffix=token:match("^%s*#?%x%x%x%x%x%x(%x%x)%s*$") or ""
    -- Transparent black is the form's explicit disabled halo/background.
    if p.restore and token==p.box.initial and p.alpha==0 and c.r+c.g+c.b==0 then
        p.suffix,p.alpha="",p.default.a
    end
end

local function open(w,key,title,raw,parse,tr)
    if w.picker or w.sliding or w.map._cmlCanvasProps~=w then return end
    if w.live and not w:flushFields() then return end
    local box=w.boxes[key]
    if not box or box.cmlInactive then return end
    local p=ISPanel:new(0,0,w.width,w.height)
    p:initialise()
    p.background=false
    if p.setWantMouseEvents then p:setWantMouseEvents(true) end
    p.owner,p.box,p.parse,p.rh,p.buttons=w,box,parse,w.rh,{}
    local whole=key=="color" and w.isText and not w.ids
    p.before=w.preview
    local ink=parse(raw(w.boxes.color)) or {r=1,g=1,b=1}
    p.default={r=ink.r,g=ink.g,b=ink.b,a=ink.a or 1}
    p.restore=key=="halo" or key=="background"
    if key=="fill" then p.default.a=(w.original.style or {}).fillAlpha or p.default.a*.25
    elseif p.restore then p.default={r=0,g=0,b=0,a=key=="halo" and .9 or .8} end
    p.value=raw(box)
    Drag.init(p)
    loadColor(p)
    local entry=ISTextEntryBox:new("",0,0,140,w.rh-6)
    entry:initialise();entry:instantiate();p:addChild(entry)
    p.hexBox=entry
    local function syncHex()
        p.display=Style.hex(p.rgb)..p.suffix
        entry:setText(p.display)
        p.badHex=nil
    end
    syncHex()
    w:releasePopup()
    Layout.dismissButtonHints(w.buttons)
    for _,field in pairs(w.boxes) do field:unfocus() end
    visible(w,false)
    w.picker=p
    w:addChild(p)
    p.model={}
    function p.model:stage(change)
        if change.a then
            p.alpha=change.a
            p.suffix=string.format("%02X",math.floor(p.alpha*255+.5))
        else p.rgb=change end
        local token=Style.hex(p.rgb)..p.suffix
        if self.lastToken==token then return false end
        self.lastToken,p.value=token,token
        p.dirty=true
        syncHex()
        return true
    end
    function p.model:commit() end
    function p:flush()
        if not self:readHex() then return false end
        self:beginChange()
        return true
    end
    function p:beginChange()
        self.start={value=self.value,dirty=self.dirty,preview=w.preview,hue=self.hue,sat=self.sat,bright=self.bright,
            rgb=self.rgb,alpha=self.alpha,suffix=self.suffix}
    end
    function p:cancelDrag()
        local start=self.start
        if not start then return end
        self.gesture,self.start=nil,nil
        if self.setCapture then self:setCapture(false) end
        self.value,self.dirty,w.preview=start.value,start.dirty,start.preview
        self.hue,self.sat,self.bright,self.rgb,self.alpha,self.suffix=start.hue,start.sat,start.bright,start.rgb,start.alpha,start.suffix
        self.model.lastToken=nil
        syncHex()
    end
    local function values(value)
        return {[key]=value,whole=whole or nil,clearRowInk=(key=="rowInk" and value=="") or nil}
    end
    function p:changed(released)
        if not self.dirty or w.picker~=self then return end
        local edits=values(self.value)
        if not released then
            w:previewColors(edits)
        elseif w.live then
            if not w:commitField(key,edits) then self:cancelDrag();return end
            Palette.remember(self.rgb)
            self.start,self.dirty,self.before=nil,nil,nil
            for _,action in ipairs({"undo","redo"}) do
                History.enable(self.buttons[action],History.available(w.controller,action))
            end
        end
    end
    function p:readHex()
        entry:unfocus()
        local text=raw(entry)
        if text==self.display then self.badHex=nil;return true end
        local c=Palette.parse(text)
        if not c then self.badHex=true;return false end
        self:beginChange()
        if c.a then
            self.alpha=c.a
            self.suffix=string.format("%02X",math.floor(c.a*255+.5))
            c.a=nil
        end
        self.hue,self.sat,self.bright=Style.hsb(c)
        if self.model:stage(c) then self:changed(true) else syncHex() end
        return true
    end
    entry.onCommandEntered=function() if w.picker==p then p:readHex() end end
    entry.onOtherKey=function(_,code)
        if code==((Keyboard and Keyboard.KEY_ESCAPE) or 1) and w.picker==p then Picker.close(w) end
    end
    function p:onMouseDown(x,y)
        if not self.gesture and y>=0 and y<self.rh then return w:onMouseDown(x,y) end
        if not self.gesture then
            for _,z in ipairs(self.swatches or {}) do
                if x>=z.x and y>=z.y and x<z.x+z.w and y<z.y+z.h then
                    if not self:flush() then return true end
                    local c=Style.parseRGB(z.key)
                    self.hue,self.sat,self.bright=Style.hsb(c)
                    if self.model:stage(c) then self:changed(true) end
                    return true
                end
            end
        end
        return Drag.down(self,x,y)
    end
    function p:onMouseMove()
        if self.gesture then Drag.move(self,self:getMouseX(),self:getMouseY()) end
        return true
    end
    p.onMouseMoveOutside=p.onMouseMove
    function p:onMouseUp()
        if w.dragging then return w:releasePopup() end
        self:onMouseMove()
        Drag.release(self)
        return true
    end
    p.onMouseUpOutside=p.onMouseUp
    function p:onMouseWheel() return true end
    p.onRightMouseDown,p.onRightMouseUp=p.onMouseWheel,p.onMouseWheel

    local rh,width=w.rh,w.width-28
    local bottom=w.height-rh-5
    local clear=(key~="color" and key~="shadowColor" and key~="glowColor") or w.ids
    local columns=(clear and 3 or 2)+(w.live and 1 or 0)
    local bw=math.floor((width+6)/columns)-6
    local function accept(value)
        Picker.close(w)
        if value~=nil then
            local edits=values(value)
            if w.live then w:commitField(key,edits);return end
            if (whole or edits.clearRowInk) and not w:applyDraftInk(edits) then return end
            box:setText(value)
            if value~="" then Palette.remember(p.rgb) end
            w.confirm,w.status=nil,nil
            local limited=w.rowInkLimited
            w:previewColors(edits)
            if limited then w.status=tr("RowInkLimited") end
        end
    end
    if w.live then
        function p:history(operation)
            if self.gesture or w.picker~=self or not History.available(w.controller,operation) then return end
            Picker.close(w)
            if w:history(operation) then open(w,key,title,raw,parse,tr) end
        end
        for i,action in ipairs({"undo","redo"}) do
            local operation=action
            control(p,operation,tr(operation),14+(i-1)*(bw+6),bottom,bw,function()
                p:history(operation)
            end)
            History.enable(p.buttons[operation],History.available(w.controller,operation))
        end
    else control(p,"Cancel",tr("Cancel"),14,bottom,bw,function() accept(nil) end) end
    if clear then control(p,"Clear",tr("Clear"),14+(columns-2)*(bw+6),bottom,bw,function() accept("") end) end
    local function inheritCaption()
        if (key=="rowInk" or key=="titleInk") and p.buttons.Clear then
            local name=require("CML_GlyphFallback").translate("UI_CML_Palette_Inherit")
            local shown=Layout.truncateText(UIFont.Small,name,bw-10)
            p.buttons.Clear:setTitle(shown)
            Layout.captionHint(p.buttons.Clear,shown,name)
        end
    end
    inheritCaption()
    control(p,"Apply",tr(w.live and "Done" or "KeepColor"),14+width-bw,bottom,bw,function()
        if not p:readHex() then return end
        accept(p.dirty and p.value or nil)
    end)
    local function placeHex()
        local size=math.min(width*.63,Layout.measureTextWidth(UIFont.Small,"#FFFFFFFF")+26)
        entry:setX(14+width-size);entry:setY(3);entry:setWidth(size);entry:setHeight(rh-6)
    end
    placeHex()
    function p:resize()
        -- A captured slider uses old local coordinates. End only that drag.
        if self.gesture then self:cancelDrag() end
        Layout.dismissButtonHints(self.buttons)
        self.zones,self.swatches={},{}
        self:setWidth(w.width);self:setHeight(w.height)
        rh,width=w.rh,w.width-28
        self.rh=rh
        placeHex()
        bottom=w.height-rh-5
        bw=math.floor((width+6)/columns)-6
        local function place(name,x,y,size)
            local b=self.buttons[name]
            b:setX(x);b:setY(y);b:setWidth(size);b:setHeight(rh-4)
            local full=tr(name=="Apply" and (w.live and "Done" or "KeepColor") or name)
            local shown=Layout.truncateText(UIFont.Small,full,size-10)
            b:setTitle(shown)
            Layout.captionHint(b,shown,full)
        end
        if w.live then place("undo",14,bottom,bw);place("redo",20+bw,bottom,bw)
        else place("Cancel",14,bottom,bw) end
        if clear then place("Clear",14+(columns-2)*(bw+6),bottom,bw) end
        inheritCaption()
        place("Apply",14+width-bw,bottom,bw)
    end
    function p:render()
        if self.gesture and isMouseButtonDown and not isMouseButtonDown(0) then Drag.release(self) end
        self.zones={}
        local fg=Theme.current().colors.fgPrimary
        local function caption(text,x,y,limit)
            self:drawText(Layout.truncateText(UIFont.Small,text,limit),x,y+math.floor((rh-w.fh)/2),fg.r,fg.g,fg.b,1,UIFont.Small)
        end
        local left=entry.x-rh
        caption(title,14,0,math.max(0,left-20))
        self:drawRect(left,6,rh-8,rh-12,1,self.rgb.r,self.rgb.g,self.rgb.b)
        self:drawRectBorder(left,6,rh-8,rh-12,1,fg.r,fg.g,fg.b)
        if self.badHex then self:drawRectBorder(entry.x-1,2,entry.width+2,rh-4,1,1,.2,.2) end
        local space=bottom-3*rh-14
        local chip=math.min(rh,math.max(12,math.floor((space-26)/2)))
        Drag.palette(self,14,rh+7,width,math.max(2,space-2*chip))
        Drag.slider(self,14,bottom-2*rh,width,rh,"hue",self.hue)
        local label=tr("Opacity").." "..math.floor(self.alpha*100+.5).."%"
        local offset=math.min(math.floor(width*.52),Layout.measureTextWidth(UIFont.Small,label)+12)
        caption(label,14,bottom-rh,offset-6)
        Drag.slider(self,14+offset,bottom-rh,width-offset,rh,"a",self.alpha)
        local sliders=self.zones
        self.zones={}
        Palette.row(self,14,bottom-2*rh-2*chip,width,chip,"common",self.rgb,chip<w.fh+4)
        Palette.row(self,14,bottom-2*rh-chip,width,chip,"recent",self.rgb,chip<w.fh+4)
        self.swatches,self.zones=self.zones,sliders
    end
end

function Picker.swatch(w,key,title,x,y,button,raw,parse,tr)
    local b=button(w,w.body,"pick_"..key,"PickColor",x,y,w.rh,"flat",function()
        open(w,key,title,raw,parse,tr)
    end)
    b:setTitle("")
    Layout.captionHint(b,"",tr("PickColor"))
    local render=b.render
    function b:render()
        if render then render(self) end
        local text=raw(w.boxes[key])
        local c=parse(text)
        local fg=Theme.current().colors.fgPrimary
        if c then self:drawRect(5,5,self.width-10,self.height-10,1,c.r,c.g,c.b)
        else
            for i=0,5 do
                local hue=Style.rgb(i/6,1,1)
                local step=(self.width-10)/6
                self:drawRect(5+i*step,5,step+1,self.height-10,1,hue.r,hue.g,hue.b)
            end
        end
        self:drawRectBorder(5,5,self.width-10,self.height-10,1,fg.r,fg.g,fg.b)
    end
end
return Picker
