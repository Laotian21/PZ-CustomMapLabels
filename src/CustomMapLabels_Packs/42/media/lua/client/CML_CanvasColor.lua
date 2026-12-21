-- Dragging previews a color. A release commits one edit on an existing object.
local Style=require("CML_Style")
local History=require("CML_CanvasHistory")
local Drag=require("CML_StyleControls")
local Theme=require("CML_Theme")
local Layout=require("CML_Packs_UIUtil")
local Text=require("CML_CanvasText")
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
    local token=p.values[p.index] or ""
    local c=p.parse(token) or p.default
    p.hue,p.sat,p.bright=Style.hsb(c)
    p.rgb,p.alpha=c,c.a or p.default.a or 1
    p.suffix=token:match("^%s*#?%x%x%x%x%x%x(%x%x)%s*$") or ""
    -- Transparent black is the form's explicit disabled halo/background.
    if p.restore and token==p.box.initial and p.alpha==0 and c.r+c.g+c.b==0 then
        p.suffix,p.alpha="",p.default.a
    end
end

local function open(w,key,title,raw,parse,tr,index)
    if w.picker or w.sliding or w.map._cmlCanvasProps~=w then return end
    if w.live and not w:flushFields() then return end
    local box=w.boxes[key]
    if not box or box.cmlInactive then return end
    local p=ISPanel:new(0,0,w.width,w.height)
    p:initialise()
    p.background=false
    if p.setWantMouseEvents then p:setWantMouseEvents(true) end
    p.owner,p.box,p.parse,p.rh,p.buttons=w,box,parse,w.rh,{}
    p.index,p.values=1,{}
    local lines=key=="lineColors"
    local whole=key=="color" and w.isText and not w.ids
    p.before=w.preview
    local ink=parse(raw(w.boxes.color)) or {r=1,g=1,b=1}
    p.default={r=ink.r,g=ink.g,b=ink.b,a=ink.a or 1}
    p.restore=key=="halo" or key=="background"
    if key=="fill" then p.default.a=(w.original.style or {}).fillAlpha or p.default.a*.25
    elseif p.restore then p.default={r=0,g=0,b=0,a=key=="halo" and .9 or .8} end
    if lines then
        for v in raw(box):gmatch("%S+") do p.values[#p.values+1]=v end
        p.count=math.min(256,math.max(#p.values,#Text.parse(raw(w.boxes.text))))
        p.index=math.min(index or 1,p.count)
    else
        local effective=whole and raw(w.boxes.lineColors):match("%S+")
        p.values[1]=effective or raw(box)
    end
    Drag.init(p)
    loadColor(p)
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
        for i=#p.values+1,p.index-1 do p.values[i]=Style.hex(ink) end
        local token=Style.hex(p.rgb)..p.suffix
        if self.lastIndex==p.index and self.lastToken==token then return false end
        self.lastIndex,self.lastToken=p.index,token
        p.values[p.index]=token
        p.dirty=true
        return true
    end
    function p.model:commit() end
    function p:flush()
        self.start={values={},dirty=self.dirty,preview=w.preview,hue=self.hue,sat=self.sat,bright=self.bright,
            rgb=self.rgb,alpha=self.alpha,suffix=self.suffix}
        for i,v in ipairs(self.values) do self.start.values[i]=v end
        return true
    end
    function p:cancelDrag()
        local start=self.start
        if not start then return end
        self.gesture,self.start=nil,nil
        if self.setCapture then self:setCapture(false) end
        self.values,self.dirty,w.preview=start.values,start.dirty,start.preview
        self.hue,self.sat,self.bright,self.rgb,self.alpha,self.suffix=start.hue,start.sat,start.bright,start.rgb,start.alpha,start.suffix
        self.model.lastIndex,self.model.lastToken=nil,nil
    end
    local function values(value)
        local edits={[key]=value}
        if whole then edits.lineColors="" end
        return edits
    end
    function p:changed(released)
        if not self.dirty or w.picker~=self then return end
        local edits=values(table.concat(self.values," "))
        if not released then
            w:previewColors(edits)
        elseif w.live then
            if not w:commitField(key,edits) then self:cancelDrag();return end
            self.start,self.dirty,self.before=nil,nil,nil
            for _,action in ipairs({"undo","redo"}) do
                History.enable(self.buttons[action],History.available(w.controller,action))
            end
        end
    end
    function p:onMouseDown(x,y)
        if not self.gesture and y>=0 and y<self.rh then return w:onMouseDown(x,y) end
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
            for k,v in pairs(edits) do w.boxes[k]:setText(v) end
            w.confirm,w.status=nil,nil
            w:previewColors(edits)
        end
    end
    if w.live then
        function p:history(operation)
            if self.gesture or w.picker~=self or not History.available(w.controller,operation) then return end
            Picker.close(w)
            if w:history(operation) then open(w,key,title,raw,parse,tr,self.index) end
        end
        for i,action in ipairs({"undo","redo"}) do
            local operation=action
            control(p,operation,tr(operation),14+(i-1)*(bw+6),bottom,bw,function()
                p:history(operation)
            end)
            History.enable(p.buttons[operation],History.available(w.controller,operation))
        end
    else control(p,"Cancel",tr("Cancel"),14,bottom,bw,function() accept(nil) end) end
    if clear then control(p,"Clear",tr(lines and "FollowAll" or "Clear"),14+(columns-2)*(bw+6),bottom,bw,function() accept("") end) end
    control(p,"Apply",tr(w.live and "Done" or "KeepColor"),14+width-bw,bottom,bw,function()
        accept(p.dirty and table.concat(p.values," ") or nil)
    end)
    if lines then
        local function step(delta)
            p.index=(p.index-1+delta)%p.count+1
            loadColor(p)
        end
        control(p,"Prev","<",14,4,rh,function() step(-1) end)
        control(p,"Next",">",14+width-rh,4,rh,function() step(1) end)
    end
    function p:resize()
        -- A captured slider uses old local coordinates. End only that drag.
        if self.gesture then self:cancelDrag() end
        Layout.dismissButtonHints(self.buttons)
        self.zones={}
        self:setWidth(w.width);self:setHeight(w.height)
        rh,width=w.rh,w.width-28
        self.rh=rh
        bottom=w.height-rh-5
        bw=math.floor((width+6)/columns)-6
        local function place(name,x,y,size)
            local b=self.buttons[name]
            b:setX(x);b:setY(y);b:setWidth(size);b:setHeight(rh-4)
            if name~="Prev" and name~="Next" then
                local full=tr(lines and name=="Clear" and "FollowAll" or (name=="Apply" and (w.live and "Done" or "KeepColor") or name))
                local shown=Layout.truncateText(UIFont.Small,full,size-10)
                b:setTitle(shown)
                Layout.captionHint(b,shown,full)
            end
        end
        if w.live then place("undo",14,bottom,bw);place("redo",20+bw,bottom,bw)
        else place("Cancel",14,bottom,bw) end
        if clear then place("Clear",14+(columns-2)*(bw+6),bottom,bw) end
        place("Apply",14+width-bw,bottom,bw)
        if lines then place("Prev",14,4,rh);place("Next",14+width-rh,4,rh) end
    end
    function p:render()
        if self.gesture and isMouseButtonDown and not isMouseButtonDown(0) then Drag.release(self) end
        self.zones={}
        local fg=Theme.current().colors.fgPrimary
        local function caption(text,x,y,limit)
            self:drawText(Layout.truncateText(UIFont.Small,text,limit),x,y+math.floor((rh-w.fh)/2),fg.r,fg.g,fg.b,1,UIFont.Small)
        end
        local heading=lines and (self.index.."/"..self.count.." "..tr(self.values[self.index] and "LineOverride" or "LineInherited")) or title
        local inset=lines and rh+6 or 0
        local preview=Style.hex(self.rgb)..self.suffix
        local right=14+width-inset
        local left=math.max(14+inset,right-Layout.measureTextWidth(UIFont.Small,preview)-rh-6)
        caption(heading,14+inset,0,math.max(0,left-20-inset))
        self:drawRect(left,6,rh-8,rh-12,1,self.rgb.r,self.rgb.g,self.rgb.b)
        self:drawRectBorder(left,6,rh-8,rh-12,1,fg.r,fg.g,fg.b)
        caption(preview,left+rh,0,right-left-rh)
        Drag.palette(self,14,rh+7,width,bottom-3*rh-14)
        Drag.slider(self,14,bottom-2*rh,width,rh,"hue",self.hue)
        local label=tr("Opacity").." "..math.floor(self.alpha*100+.5).."%"
        local offset=math.min(math.floor(width*.52),Layout.measureTextWidth(UIFont.Small,label)+12)
        caption(label,14,bottom-rh,offset-6)
        Drag.slider(self,14+offset,bottom-rh,width-offset,rh,"a",self.alpha)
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
        if w.isText and not w.ids and (key=="color" or key=="lineColors") then
            text=raw(w.boxes.lineColors):match("%S+") or raw(w.boxes.color)
        end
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
