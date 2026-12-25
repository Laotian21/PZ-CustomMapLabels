-- Inline controls keep their Java input alive across a resize or font reload.
local Util=require("CML_Packs_UIUtil")
local Theme=require("CML_Theme")
local Styles=require("CML_CanvasStyles")
local Visibility=require("CML_MapVisibility")
local translate=require("CML_GlyphFallback").translate
local Inline={}
local colors={"#F59E0B","#EF4444","#38BDF8","#34D399","#FFFFFF"}
local keys={pencil="pencilWidth",eraser="eraserRadius",polygon="sides"}
local function caption(kind) return translate("UI_CML_BoardBar_"..keys[kind]) end
local function inputWidth(kind)
    return math.ceil(math.max(52,Util.measureNativeWidth(UIFont.Small,kind=="pencil" and "128.00" or "128")+20))
end
local function bounds(w,x,y,width,h)
    w:setX(x);w:setY(y);w:setWidth(width);w:setHeight(h)
end
local function focused(entry)
    return entry and entry.isFocused and entry:isFocused() or false
end
-- B42 calls onLostFocus synchronously from unfocus. The caller has already
-- chosen whether to validate or discard this edit.
local function blur(entry)
    entry._cmlBlurring=true
    entry:unfocus()
    entry._cmlBlurring=nil
end
function Inline.width(bar,kind,compact)
    local input=inputWidth(kind)
    if kind=="polygon" then return input+2*math.max(28,bar.fontH+8)+8 end
    local label=compact and 0 or math.ceil(Util.measureTextWidth(UIFont.Small,caption(kind)))+14
    return input+label+(compact and 92 or 152)+(kind=="pencil" and (compact and 120 or 150) or 0)
end
function Inline.cancelInput(bar)
    local e=bar.sizeEntry
    if not focused(e) then return false end
    e:restore()
    blur(e)
    return true
end
function Inline.commitInput(bar)
    local e=bar.sizeEntry
    if not focused(e) then return false end
    e:onCommandEntered()
    return true
end
function Inline.release(bar)
    local slider,entry=bar.slider,bar.sizeEntry
    bar.slider,bar.sizeEntry,bar.inlineKind=nil,nil,nil
    if slider then slider:stopDrag();bar:removeChild(slider) end
    if entry then blur(entry);bar:removeChild(entry) end
end
local function swatches(bar,x,y,w,h)
    if w<=0 or h<=0 then return end
    local step=math.floor(w/#colors)
    for i,hex in ipairs(colors) do
        local ink=Theme.data.color(hex)
        local b=bar.addButton(bar,"quickColor","",x+(i-1)*step+3,y,step-3,h,"flat",ink)
        b.tooltip=translate("UI_CML_BoardBar_quickColor").." "..hex
        local original=b.render
        function b:render()
            if original then original(self) end
            if not self.drawRect then return end
            local size=math.min(self.width-6,h-8,18)
            local l,t=math.floor((self.width-size)/2),math.floor((h-size)/2)
            self:drawRect(l,t,size,size,1,ink.r,ink.g,ink.b)
            local c=bar.state.pencilColor
            if self.drawRectBorder and c and c.r==ink.r and c.g==ink.g and c.b==ink.b then
                local fg=Theme.current().colors.fgPrimary
                self:drawRectBorder(l-2,t-2,size+4,size+4,1,fg.r,fg.g,fg.b)
            end
        end
    end
end
function Inline.paintColor(bar,b,key,title)
    local original=b.render
    b.tooltip=title
    function b:render()
        if original then original(self) end
        if not self.drawRect then return end
        local c=Styles.quick(bar.state,key)
        local size=math.min(20,self.width-8,self.height-8)
        local x,y=math.floor((self.width-size)/2),math.floor((self.height-size)/2)
        local alpha=c.a or 1
        if key=="shapeFillColor" and not Styles.quick(bar.state,"shapeFill") then alpha=alpha*.35 end
        local border=Theme.current().colors.fgSecondary
        self:drawRect(x,y,size,size,alpha,c.r,c.g,c.b)
        if key=="shapeStrokeColor" then
            local bg=Theme.current().colors.content2
            self:drawRect(x+4,y+4,size-8,size-8,1,bg.r,bg.g,bg.b)
        end
        if self.drawRectBorder then self:drawRectBorder(x-1,y-1,size+2,size+2,.8,border.r,border.g,border.b) end
    end
end
function Inline.openColor(bar,key,layout)
    local map,s=bar.map,bar.state
    if bar.popup or s.pen or s.drag or s.middlePan or s.controller.gesture then return end
    local tool=s.tool
    local panel
    local function current()
        return map._cmlCanvasToolbar==bar and bar.popup==panel and s.tool==tool and not s.modal
            and not s.controller.gesture and not map._cmlCanvasProps and not map.cmlCanvasShareUI
            and (not s.validateContext or s:validateContext())
    end
    local function apply(rgba)
        if not current() then return false end
        bar.popup=nil
        if s:action(key,rgba)==false then
            if map._cmlCanvasToolbar==bar then bar.popup=panel end
            return false
        end
        if map._cmlCanvasToolbar==bar then layout(bar) end
        return true
    end
    panel=require("CML_Palette").open(map,{
        color=Styles.quick(s,key),title=translate("UI_CML_BoardBar_"..key),
        onApply=apply,onInherit=function() return apply(nil) end,
        onClose=function(p) if bar.popup==p then bar.popup=nil end end
    })
    if panel then panel.palette=true;bar.popup=panel end
end
function Inline.add(bar,kind,x,y,width,h)
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    if bar.inlineKind~=kind then Inline.release(bar) end
    bar.inlineKind=kind
    local s,regular,pencil=bar.state,kind=="polygon",kind=="pencil"
    local minimum,key=regular and 3 or 1,keys[kind]
    local function value()
        if regular then return s.sides or 6 end
        if pencil then return Styles.pencilWidth(s) end
        return s.radius or 8
    end
    local input=math.min(inputWidth(kind),math.max(36,width-72))
    local swatch=pencil and math.max(0,math.min(width-input-64,width>=Inline.width(bar,kind,false) and 150 or 120)) or 0
    local span=math.max(1,width-input-swatch-6)
    local entryX=x+span+6
    if regular then
        local side=math.floor((width-input-8)/2)
        entryX=x+side+4
        bar.addButton(bar,"sides","-",x,y,side,h,"flat",-1)
        bar.addButton(bar,"sides","+",entryX+input+4,y,side,h,"flat",1)
    elseif pencil then swatches(bar,entryX+input,y,swatch,h) end
    local entry=bar.sizeEntry
    if not entry then
        entry=ISTextEntryBox:new("",entryX,y,input,h)
        entry:initialise();entry:instantiate();bar:addChild(entry);bar.sizeEntry=entry
        if entry.setMaxTextLength then entry:setMaxTextLength(32) end
    else bounds(entry,entryX,y,input,h) end
    local function valid()
        return bar.map._cmlCanvasToolbar==bar and bar.sizeEntry==entry and s.tool==bar.tool
            and not bar.popup and not s.modal and not s.controller.gesture and not bar.map._cmlCanvasProps
            and (not s.validateContext or s:validateContext())
    end
    function entry:restore() self:setText(tostring(math.floor(value()*100+.5)/100)) end
    -- B42 ISTextEntryBox exposes isFocused(), while the lightweight offline
    -- test double may omit it.  Treat a missing probe as unfocused so the
    -- control still initializes its visible value without weakening the
    -- real focus/commit path.
    if not focused(entry) then entry:restore() end
    local function apply(n)
        if not valid() then return end
        if n and n>=minimum and n<=128 and (pencil or n==math.floor(n)) and n~=value() then
            s:action(key,regular and n-value() or n)
        end
        entry:restore()
        return true
    end
    function entry:onLostFocus()
        if self._cmlBlurring then return end
        local text=self.getInternalText and self:getInternalText() or self:getText()
        apply(text and text:match(pencil and "^%d+%.?%d?%d?$" or "^%d+$") and tonumber(text))
    end
    function entry:onCommandEntered() self:onLostFocus();blur(self) end
    function entry:onOtherKey(k)
        if k==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
            bar.consume=k;self:restore();blur(self)
        end
    end
    entry.tooltip=caption(kind).." ("..minimum.." - 128)"
    if regular then return width end
    local label=caption(kind)
    local labelWidth=math.ceil(Util.measureTextWidth(UIFont.Small,label))
    local left=labelWidth+76<=span and labelWidth+12 or 8
    local track=math.max(1,span-left-8)
    local slider=bar.slider
    if not slider then
        slider=ISPanel:new(x,y,span,h)
        slider:initialise();bar:addChild(slider);bar.slider=slider
        Util.attachFont(slider)
        slider.background,slider.border=false,false
    else
        if slider.x~=x or slider.y~=y or slider.width~=span or slider.height~=h or slider.trackLeft~=left
            or slider.barX~=bar.x or slider.barY~=bar.y then slider:stopDrag() end
        bounds(slider,x,y,span,h)
    end
    slider.trackLeft,slider.barX,slider.barY=left,bar.x,bar.y
    local function available()
        return bar.slider==slider and not bar.map.cmlCanvasShareUI and not Visibility.paused(bar.map)
            and not Visibility.hidden(bar.map) and not Visibility.hidden(bar) and not Visibility.hidden(slider)
    end
    local function move(mx)
        local u=math.max(0,math.min(1,(mx-left)/track))
        local n=1+127*u*u
        return apply(pencil and math.floor(n*100+.5)/100 or math.floor(n+.5))
    end
    function slider:stopDrag()
        if self.dragging and self.setCapture then self:setCapture(false) end
        self.dragging,self.parentDown,self.lastDragX=nil,nil,nil
        return true
    end
    function slider:onMouseDown(mx,my)
        self:stopDrag()
        if mx>=left-6 and mx<=self.width and (not my or (my>=0 and my<=self.height)) and available() then
            if focused(entry) and valid() then Inline.commitInput(bar) end
            if not move(mx) or not available() then return true end
            self.dragging,self.parentDown,self.lastDragX=true,true,mx
            if self.setCapture then self:setCapture(true) end
        end
        return true
    end
    function slider:checkDrag()
        self.parentDown=nil
        if self.dragging and (not available() or focused(entry) or (isMouseButtonDown and not isMouseButtonDown(0))) then
            self:stopDrag()
        end
        return self.dragging
    end
    function slider:onMouseMove()
        if not self:checkDrag() then return true end
        -- B42 can deliver a child move and the map fallback at the same X.
        local mx=self:getMouseX()
        if mx~=self.lastDragX then
            self.lastDragX=mx
            if not move(mx) then self:stopDrag() end
        elseif not valid() then self:stopDrag() end
        return true
    end
    slider.onMouseMoveOutside=slider.onMouseMove
    slider.onMouseUp,slider.onMouseUpOutside=slider.stopDrag,slider.stopDrag
    function slider:render()
        if self:checkDrag() and not valid() then self:stopDrag() end
        local c=Theme.current().colors
        local mid=math.floor(h/2)
        if left>8 then self:drawText(label,4,math.floor((h-bar.fontH)/2),c.fgPrimary.r,c.fgPrimary.g,c.fgPrimary.b,1,UIFont.Small) end
        local offset=math.floor(track*math.sqrt(math.max(0,value()-1)/127)+.5)
        local bg,fill=c.fgSecondary,c.accent
        self:drawRect(left,mid-2,track,4,.55,bg.r,bg.g,bg.b)
        self:drawRect(left,mid-2,offset,4,1,fill.r,fill.g,fill.b)
        self:drawRect(left+offset-4,mid-8,8,16,1,fill.r,fill.g,fill.b)
    end
    return width
end
return Inline
