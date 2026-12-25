local uiText=require("CML_GlyphFallback").translate
-- Existing objects commit one field at a time. Creation and batch edits are drafts.
local Model=require("CML_CanvasModel")
local History=require("CML_CanvasHistory")
local Geometry=require("CML_CanvasGeometry")
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Layout=require("CML_Packs_UIUtil")
local Fonts=require("CML_CanvasFonts")
local Style=require("CML_Style")
local Picker=require("CML_CanvasColor")
local Rows=require("CML_CanvasRows")
local CanvasText=require("CML_CanvasText")
local Styles=require("CML_CanvasStyles")
local Frame=require("CML_DialogFrame")
local Props=require("CML_CanvasInspector")
local icons={undo="undo",redo="redo",Apply="check",Duplicate="copy",Delete="trash",RowEdit="edit",RowAdd="plus",RowDelete="trash"}
local bracketKeys={left="bracketLeft",right="bracketRight",both="bracketBoth"}
local bracketValues={bracketLeft="left",bracketRight="right",bracketBoth="both"}
local function tr(k) return uiText("UI_CML_CanvasProps_"..k) end
local function hex(c,alpha)
    if not c then return "" end
    local rgb=type(c)=="string" and c or Style.hex(c)
    local a=type(c)=="table" and c.a or alpha
    if a then return rgb..string.format("%02X",math.floor(a*255+.5)) end
    return rgb
end
local function primary(s,isText)
    local color=(isText and s.ink) or s.color or (not isText and s.stroke) or {r=s.r or 1,g=s.g or 1,b=s.b or 1}
    local alpha=(type(color)=="table" and color.a) or (type(s.color)=="table" and s.color.a) or s.a or s.alpha
    return color,alpha
end
-- Hex fields only display eight bits per channel. Keep the original values
-- for unchanged channels, including an alpha omitted during an RGB edit.
local function parseColor(value,old,alpha,inherited,restore)
    local rgb,a=value:match("^%s*(#?%x%x%x%x%x%x)(%x%x)%s*$")
    local c=Style.parseRGB(rgb or value)
    if not c then return nil end
    if type(old)=="table" then
        for _,k in ipairs({"r","g","b"}) do
            if c[k]==math.floor(old[k]*255+.5)/255 then c[k]=old[k] end
        end
        alpha=old.a or alpha
    end
    c.a=alpha
    -- Clearing a note background or outline stores transparent black.
    -- A subsequent RGB edit enables it again. Explicit AA always wins.
    if restore and not a and alpha==0 and type(old)=="table" and old.r==0 and old.g==0 and old.b==0 then
        c.a=inherited
    end
    local shown=alpha or inherited
    if a and (not shown or tonumber(a,16)~=math.floor(shown*255+.5)) then c.a=tonumber(a,16)/255 end
    return c
end
local function raw(box)
    if box.getInternalText then return box:getInternalText() end
    return box:getText()
end
local function finish(w,changed)
    local ui=w.map
    if ui._cmlCanvasProps~=w then return end
    Props.mapCancel(ui)
    if w.presetDialog then w.presetDialog:closePanel() end
    if w.sliding then w.sliding:stop(false) end
    Picker.close(w)
    w.preview=nil
    Frame.dispose(w,"close")
    Layout.dismissButtonHints(w.buttons)
    ui._cmlCanvasProps=nil
    for _,box in pairs(w.boxes) do box:unfocus() end
    w:setVisible(false)
    ui:removeChild(w)
    if w.onClose then w.onClose(changed or w.changed==true) end
end
function Props.close(ui)
    if ui and ui._cmlCanvasProps then finish(ui._cmlCanvasProps,false) end
end
function Props.isOpen(ui) return ui~=nil and ui._cmlCanvasProps~=nil end
function Props.key(ui,key,release)
    if not Props.isOpen(ui) then return false end
    local w=ui._cmlCanvasProps
    if w.presetDialog then w.presetDialog:key(key,release);return true end
    if w.mapDrag then
        if not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then Props.mapCancel(ui) end
        return true
    end
    if w.sliding then
        if not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then w.sliding:stop(false) end
        return true
    end
    local history=History.shortcut(key,release)
    if history and w.live and not w:focusedField() then
        if w.picker then w.picker:history(history) else w:history(history) end
    elseif key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) and not release then
        if w.picker then
            if w.picker.gesture then w.picker:cancelDrag() else Picker.close(w) end
        elseif not w:cancelInput() then Props.close(ui) end
    end
    return true
end
local function bounds(b,x,y,width,height)
    b:setX(x);b:setY(y);b:setWidth(width);b:setHeight(height)
end
local function button(w,parent,key,label,x,y,width,role,action,checked)
    local full=tr(label)
    local shown=Layout.truncateText(UIFont.Small,full,width-14)
    if w.buttons[key] then
        local b=w.buttons[key]
        if not w.syncFields then bounds(b,x,y,width,w.rh-4) end
        if checked~=nil then b:setSelected(checked) else b:setTitle(shown) end
        Layout.captionHint(b,shown,full)
        return b
    end
    local b
    if checked~=nil then
        b=Controls.newToggle(x,y,width,w.rh-4,checked,w,action,true)
    else
        b=ISButton:new(x,y,width,w.rh-4,shown,w,action)
        b:initialise()
        Controls.paint(b,role or "flat",icons[label] and {icon=icons[label]} or nil)
    end
    Layout.captionHint(b,shown,full)
    parent:addChild(b)
    w.buttons[key]=b
    return b
end
local function label(w,value,y,maxWidth)
    w.labels[#w.labels+1]={text=Layout.truncateText(UIFont.Small,value,maxWidth),y=y}
end
-- Reuse the native entries when toggling a section. Hidden controls keep
-- their initial value and their edited text, but cannot receive focus.
local function fieldVisible(w,control)
    if not control or w.syncFields then return end
    local open=not w.offPage and w.conditional~=false and (not w.section or w.sections[w.section]==true)
    if not open then
        -- B42 calls onLostFocus even on an already unfocused entry.
        if control.unfocus and (not control.isFocused or control:isFocused()) then control:unfocus() end
        -- B42 may still include hidden children in content measurements.
        if control.setY then control:setY(0) end
    end
    if control.setVisible then control:setVisible(open) end
end
local function formatField(key,value)
    if type(value)=="number" and (key=="fontSize" or key=="titleSize" or key=="columnGap" or key=="rowSize"
        or key=="shadowStrength" or key=="glowStrength"
        or key=="scale" or key=="width" or key=="fillOpacity") then
        return string.format("%.2f",value):gsub("0+$",""):gsub("%.$","")
    end
    return tostring(value or "")
end
-- Bounds mirror the wire model. Step is only for dragging; typed values
-- retain their precision, and an empty optional field remains automatic.
local ranges={
    rowSize={4,256,1},shadowStrength={0,100,1},glowStrength={0,100,1},
    fontSize={4,256,1},titleSize={4,256,1},columnGap={0,128,1},scale={.05,16,.05},
    rotation={-360,360,1},
    width={.1,128,.1},fillOpacity={0,100,1},stroke={0,12,.1},padding={0,64,1},
    letterSpacing={-10,64,1},lineSpacing={-32,128,1},paragraphSpacing={0,128,1},opacity={0,100,1},
    wrapWidth={1,4096,1},lineHeight={1,512,1},smoothing={0,1,.01},
    minZoom={0,24,.1},maxZoom={0,24,.1},dashLength={.5,1024,.5},dashGap={.5,1024,.5},
    dashPhase={-4096,4096,1}
}
local function sliderFor(w,box,key,x,y,width,h,range)
    local s=ISPanel:new(x,y,width,h)
    s:initialise()
    s.background,s.border=false,false
    w.body:addChild(s)
    box.slider=s
    local lo,hi,step=range[1],range[2],range[3]
    local function valid()
        if w.map._cmlCanvasProps~=w or w.picker or w.presetDialog or w.dragging or box.cmlInactive
            or (box.cmlSection and not w.sections[box.cmlSection]) then return false end
        if w.live then return w:current() end
        return (not w.validate or w.validate()) and w.sourceDoc==w.controller.doc
            and w.revision==w.controller.doc.revision and (not w.ids or w.selection==w.controller:selectionSet())
    end
    function s:stop(commit)
        if w.sliding~=self then return true end
        w.sliding=nil
        if self.setCapture then self:setCapture(false) end
        local accepted=commit and valid()
        if accepted and w.live then accepted=w:commitField(key) end
        if not accepted then
            box:setText(self.before)
            w.preview=self.previous
        elseif not w.live then
            w.confirm,w.status=nil,nil
            w:previewColors({})
        end
        self.previous,self.before=nil,nil
        return true
    end
    local function move(px)
        if w.sliding~=s then return true end
        if not valid() then return s:stop(false) end
        local fraction=math.max(0,math.min(1,(px-6)/math.max(1,s.width-12)))
        local n=lo+step*math.floor((hi-lo)*fraction/step+.5)
        local text=string.format("%.2f",n):gsub("0+$",""):gsub("%.$","")
        if text~=raw(box) then
            box:setText(text)
            w:previewColors({[key]=text})
        end
        return true
    end
    function s:onMouseDown(px)
        if w.sliding or not valid() then return true end
        local focused=w:focusedField()
        if focused then w.boxes[focused]:unfocus() end
        if not valid() then return true end
        self.before,self.previous=raw(box),w.preview
        w.sliding=self
        if self.setCapture then self:setCapture(true) end
        return move(px)
    end
    function s:onMouseMove()
        if w.sliding==self then return move(self:getMouseX()) end
        return true
    end
    function s:onMouseUp(px)
        if type(px)=="number" then move(px) end
        return self:stop(true)
    end
    s.onMouseMoveOutside,s.onMouseUpOutside=s.onMouseMove,s.onMouseUp
    function s:onMouseWheel(d) return w.sliding~=nil or w.body:onMouseWheel(d) end
    function s:render()
        if w.sliding==self and isMouseButtonDown and not isMouseButtonDown(0) then self:stop(false) end
        local colors=Theme.current().colors
        local track,fill=colors.fgSecondary,colors.accent
        local span,mid=self.width-12,math.floor(self.height*.5)
        self:drawRect(6,mid-2,span,4,.55,track.r,track.g,track.b)
        local n=tonumber(raw(box))
        if n and n>=lo and n<=hi then
            local offset=math.floor(span*(n-lo)/(hi-lo)+.5)
            self:drawRect(6,mid-2,offset,4,1,fill.r,fill.g,fill.b)
            self:drawRect(1+offset,mid-8,10,16,1,fill.r,fill.g,fill.b)
        end
    end
end
local function entry(w,key,title,value,rows)
    local y,x=w.nextY,w.split
    local stacked=Layout.measureTextWidth(UIFont.Small,title)>x-6
    if rows or stacked then
        label(w,title,y,w.inner)
        x,y=0,y+w.rh
    else label(w,title,y+4,x-6) end
    local h=(rows or 1)*w.rh-5
    local color=key=="color" or key=="titleInk" or key=="halo" or key=="background" or key=="backgroundBorder" or key=="fill"
        or key=="rowInk" or key=="glowColor" or key=="shadowColor"
    local width=w.inner-x-(color and w.rh+6 or 0)
    local range=ranges[key]
    if w.ids and key=="scale" then range=nil end -- batch geometry multiplier has no upper bound
    local sx,sw=x
    if range then
        local input=math.min(width-58,math.max(66,Layout.measureNativeWidth(UIFont.Small,"-4096.00")+18))
        sw=width-input-6
        x,width=w.inner-input,input
    end
    if w.boxes[key] then
        local existing=w.boxes[key]
        if w.rowReload and (key=="rowSize" or key=="rowInk") then
            existing.initial=formatField(key,value);existing:setText(existing.initial)
        end
        if w.syncFields then
            local shown=formatField(key,value)
            local current=raw(existing)
            if (w.syncFields==true or w.syncFields[key] or current==existing.initial) and current~=shown then
                existing:setText(shown)
            end
            existing.initial=shown
        else
            bounds(existing,x,y,width,h)
            if existing.slider then bounds(existing.slider,sx,y,sw,h) end
            if color then bounds(w.buttons["pick_"..key],w.inner-w.rh,y,w.rh,w.rh-4) end
        end
        w.nextY=y+h+5
        fieldVisible(w,w.boxes[key])
        fieldVisible(w,existing.slider)
        if color then fieldVisible(w,w.buttons["pick_"..key]) end
        return w.boxes[key]
    end
    -- The untouched model is authoritative. Compact the formatted display
    -- without quantizing a size when editing another field or its color.
    local shown=formatField(key,value)
    local box=ISTextEntryBox:new(shown,x,y,width,h)
    box.cmlSection=w.section
    box.numeric=not rows and not color and key~="text"
    box.hexColor=color
    box:initialise()
    box:instantiate()
    if rows then
        box:setMultipleLine(true)
        box:setMaxLines(key=="points" and 256 or 4096)
        box:setMaxTextLength(key=="points" and 32768 or 4096)
        box:setText(value or "")
    end
    -- Vanilla consumes the wheel even when the entry cannot scroll.
    local wheel=box.onMouseWheel
    function box:onMouseWheel(d)
        if w.picker or w.map._cmlCanvasProps~=w then return true end
        if rows and wheel and self.getYScroll then
            local before=self:getYScroll()
            wheel(self,d)
            if self:getYScroll()~=before then return true end
        end
        return w.body:onMouseWheel(d)
    end
    box.onOtherKey=function(_,keyCode)
        if w.map._cmlCanvasProps~=w then return end
        -- Core consumes the release after dispatching a text-entry ESC.
        if keyCode==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
            if not w:cancelInput(key) then Props.key(w.map,keyCode,false) end
        end
    end
    if w.live then
        function box:onLostFocus()
            if w.formReady and not w.reflowing and not w.syncFields and not w.picker and not w.presetDialog and not w.sliding and w.map._cmlCanvasProps==w then w:commitField(key) end
        end
        if not rows then box.onCommandEntered=box.onLostFocus end
    elseif w.draft or range then
        function box:onLostFocus()
            if w.formReady and not w.reflowing and not w.picker and not w.presetDialog and w.map._cmlCanvasProps==w then w:previewColors({}) end
        end
        if not rows then box.onCommandEntered=box.onLostFocus end
    end
    w.body:addChild(box)
    w.nextY=y+h+5
    w.boxes[key]=box
    w.fieldOrder[#w.fieldOrder+1]=key
    box.initial=raw(box)
    if range then sliderFor(w,box,key,sx,y,sw,h,range);fieldVisible(w,box.slider) end
    if color then Picker.swatch(w,key,title,w.inner-w.rh,y,button,raw,parseColor,tr) end
    fieldVisible(w,box)
    if color then fieldVisible(w,w.buttons["pick_"..key]) end
    return box
end
local decorations={bold="Bold",underline="Underline",strike="Strike",italic="Italic"}
local function cycle(w,key,title,initial,values)
    local name,x=tr(title),w.split
    local stacked=Layout.measureTextWidth(UIFont.Small,name)>x-6
    for _,v in ipairs(values) do
        if Layout.measureTextWidth(UIFont.Small,tr(v))>w.inner-x-14 then stacked=true;break end
    end
    if stacked then
        label(w,name,w.nextY,w.inner)
        x,w.nextY=0,w.nextY+w.rh
    else label(w,name,w.nextY+4,x-6) end
    if not w.buttons[key] or w.syncFields or (w.rowReload and (key=="rowFont" or key=="rowBold")) then
        w.choices[key],w.initial[key]=initial,initial
    end
    local toggle=not w.ids and (decorations[key]~=nil or key=="visible" or key=="shadow" or key=="glow" or key=="fillState")
    local function checked()
        if toggle then return w.choices[key]=="shown" or w.choices[key]=="fillOn" end
    end
    local width=toggle and math.min(76,w.inner-x) or w.inner-x
    local b=button(w,w.body,key,w.choices[key],toggle and w.inner-width or x,w.nextY,width,"flat",function(_,b)
        if w.map._cmlCanvasProps~=w or w.picker or w.presetDialog then return end
        if key=="italic" and not w.ids and not w:refreshItalic() then return end
        local reflow=key=="layout" or key=="shadow" or key=="glow" or key=="fillState" or key=="dash"
        if reflow and w.live and not w:flushFields() then return end
        local i=1
        for j,v in ipairs(values) do if v==w.choices[key] then i=j%#values+1 end end
        local previous=w.choices[key]
        w.choices[key]=values[i]
        if w.live and not w:commitField(key) then w.choices[key]=previous end
        if w.draft then
            if reflow then w:reflow() end
            w:previewColors({})
        end
        if toggle then
            b:setSelected(checked())
            Layout.captionHint(b,"",tr(w.choices[key]))
            return
        end
        local full=tr(w.choices[key])
        local shown=Layout.truncateText(UIFont.Small,full,b.width-14)
        b:setTitle(shown)
        Layout.captionHint(b,shown,full)
    end,checked())
    if toggle then Layout.captionHint(b,"",tr(w.choices[key])) end
    fieldVisible(w,w.buttons[key])
    w.nextY=w.nextY+w.rh
end
local function readPoints(input)
    local ps={}
    for line in input:gmatch("[^\r\n]+") do
        local x,y=line:match("^%s*([^,]+),([^,]+)%s*$")
        if not tonumber(x) or not tonumber(y) then return nil end
        ps[#ps+1]={x=tonumber(x),y=tonumber(y)}
    end
    return ps
end
local special={rowInk=true,rowSize=true,rowFont=true,rowBold=true,glow=true,glowColor=true,glowStrength=true,
    shadow=true,shadowColor=true,shadowStrength=true}
local function effectChanges(w,style,preview,only)
    local changed=false
    for _,key in ipairs({"shadow","glow"}) do
        local color,strength=key.."Color",key.."Strength"
        local cb,sb=w.boxes[color],w.boxes[strength]
        local old=style[key]
        if w.choices[key]=="fillOff" then
            if old and (not only or only[key]) then style[key]=nil;changed=true end
        else
            local rgb=(preview and preview[color]) or raw(cb)
            local number=(preview and preview[strength]) or raw(sb)
            local editColor=not old or ((not only or only[color]) and rgb~=cb.initial)
            local editStrength=not old or ((not only or only[strength]) and number~=sb.initial)
            if editColor or editStrength then
                local fx=old or {}
                if editColor then fx.color=parseColor(rgb,fx.color) end
                if editStrength then
                    local n=tonumber(number)
                    if not n or not (n>=0 and n<=100) then return false end
                    fx.strength=n/100
                end
                if not fx.color then return false end
                style[key]=fx;changed=true
            end
        end
    end
    return true,changed
end
local function readChanges(w,preview,only)
    w.rowLimit,w.rowInkLimited=nil,nil
    local item={}
    for k,v in pairs(w.original) do item[k]=v end
    item.style=Model.clone(item.style)
    local style=item.style or {}
    local changed=false
    local coord={x=true,y=true,x1=true,y1=true,x2=true,y2=true,cx=true,cy=true,r=true,rx=true,ry=true}
    local anchor,dash,fillOpacity={},{},nil
    for k,box in pairs(w.boxes) do
        local v=preview and preview[k] or raw(box)
        local edited=not special[k] and not box.cmlInactive and (not only or only[k]) and v~=box.initial
        if edited and box.numeric and tonumber(v) and tonumber(v)==tonumber(box.initial) then edited=false end
        if edited and box.hexColor then
            local function normalized(value) return value:match("^%s*#?(%x+)%s*$") end
            local a,b=normalized(v),normalized(box.initial)
            if a and b and a:upper()==b:upper() then edited=false end
        end
        if edited then
            changed=true
            if k=="text" then
                if item.numbered and not Model.validNumber(v) then return nil end
                item.text=v
            elseif k=="points" then
                item.points=readPoints(v)
                if not item.points then return nil end
            elseif k=="color" or k=="fill" or k=="halo" or k=="background" or k=="backgroundBorder" or k=="titleInk" then
                local old,alpha,inherited=style[k],nil,nil
                if k=="color" then old,alpha=primary(style,w.isText or item.kind=="icon")
                elseif k=="fill" and old then
                    local _,inkAlpha=primary(w.original.style,false)
                    inherited=style.fillAlpha or (inkAlpha or 1)*.25
                elseif k=="halo" then inherited=.9
                elseif k=="background" or k=="backgroundBorder" then inherited=.8 end
                local c=parseColor(v,old,alpha,inherited,k=="halo" or k=="background")
                if not c and (k=="color" or v:find("%S")) then return nil end
                if k=="color" then
                    style.r,style.g,style.b,style.a,style.alpha,style.color=nil,nil,nil,nil,nil,nil
                    if w.isText or item.kind=="icon" then style.ink=c else style.stroke=c end
                elseif not c and ((k=="background" and item.kind=="note") or k=="halo") then
                    style[k]={r=0,g=0,b=0,a=0}
                else style[k]=c end
            elseif (k=="wrapWidth" or k=="lineHeight" or k=="titleSize" or k=="columnGap") and not v:find("%S") then style[k]=nil
            else
                local n=tonumber(v)
                if not n or n~=n or math.abs(n)==math.huge then return nil end
                if k=="dashLength" then dash[1]=n
                elseif k=="dashGap" then dash[2]=n
                elseif k=="opacity" then
                    if n<0 or n>100 then return nil end
                    style.opacity=n/100
                elseif k=="shadowStrength" or k=="glowStrength" then
                    if n<0 or n>100 then return nil end
                    local name=k=="shadowStrength" and "shadow" or "glow"
                    local fx=style[name] or {}
                    fx=Model.clone(fx)
                    fx.color=fx.color or {r=k=="shadowStrength" and 0 or 1,g=k=="shadowStrength" and 0 or 1,b=k=="shadowStrength" and 0 or 1,a=1}
                    fx.strength=n/100
                    style[name]=fx
                elseif k=="fillOpacity" then
                    if n<0 or n>100 then return nil end
                    fillOpacity=n/100
                elseif k=="leaderX" or k=="leaderY" then
                    if item.leader==w.original.leader then item.leader=Model.clone(item.leader) end
                    item.leader[k=="leaderX" and "x" or "y"]=n
                elseif k=="anchorX" or k=="anchorY" then anchor[k]=n
                elseif coord[k] then item[k]=n
                else style[k]=n end
            end
        end
    end
    if w.isText then
        local valid,applied=effectChanges(w,style,preview,only)
        if not valid then return nil end
        changed=changed or applied
        if not item.numbered then
            valid,applied=Rows.apply(w,item,style,preview,only,parseColor)
            if not valid then return nil end
            changed=changed or applied
        end
    end
    if anchor.anchorX or anchor.anchorY then
        item.points=Model.clone(item.points)
        local p=item.points[1]
        if not p then return nil end
        Geometry.translate(item,(anchor.anchorX or p.x)-p.x,(anchor.anchorY or p.y)-p.y)
    end
    if dash[1] or dash[2] then
        local original=type(style.dash)=="table" and style.dash or {}
        style.dash={dash[1] or original[1] or tonumber(w.boxes.dashLength.initial),dash[2] or original[2] or tonumber(w.boxes.dashGap.initial)}
    end
    for k,v in pairs(w.choices) do
        if not special[k] and (not only or only[k]) and v~=w.initial[k] then
            changed=true
            if decorations[k] then style[k]=v=="fillOn" or nil
            elseif k=="visible" then style.visible=v=="shown"
            elseif k=="fontId" then
                if v=="default" then style.fontId,style.fontVersion=nil,nil
                else style.fontId,style.fontVersion=v,1 end
            elseif k=="leaderRoute" then item.leaderRoute=v~="direct" and v or nil
            elseif k=="bracket" then style.bracket=bracketValues[v]
            elseif k=="arrow" then style.arrow=v~="none" and v or nil
            elseif k=="layout" then
                style.layout=v~="plain" and v or nil
                if v~="list" then style.titleSize,style.titleInk=nil,nil end
                if v~="columns" and v~="vertical" then style.columnGap=nil end
            elseif k=="matchPerspective" then style.matchPerspective=v=="ground" or nil
            elseif k=="sizeMode" then style.fixedSize=v=="screenSize" or nil
            elseif k=="fillState" then
                local ink,a=primary(style,false)
                local fill=style.fill or ink
                if type(fill)=="string" then fill=parseColor(fill) else fill=Model.clone(fill) end
                if v=="fillOff" then
                    style.fillAlpha=fill.a or style.fillAlpha or (a or 1)*.25
                    fill.a=0
                else
                    fill.a=style.fillAlpha or (a or 1)*.25
                    if fill.a==0 then fill.a=.25 end
                end
                style.fill=fill
            elseif k=="dash" and v=="custom" then
                style.dash={tonumber(raw(w.boxes.dashLength)),tonumber(raw(w.boxes.dashGap))}
            else style[k]=v end
        end
    end
    if fillOpacity then
        local fill=style.fill
        if type(fill)=="string" then fill=parseColor(fill) end
        if fill and (fill.a~=0 or style.fillAlpha==0) then fill.a=fillOpacity end
        style.fill,style.fillAlpha=fill,fillOpacity
    end
    if w.isText and preview and preview.whole then
        -- The paragraph picker explicitly unifies ink. Editing the base hex
        -- field alone still preserves all independent row colors.
        Rows.unifyInk(style)
        changed=true
    end
    if changed then
        if w.isText and style.lineColors then Rows.migrate(style,item.text) end
        item.style=style
    end
    return item,changed
end
local function sameSelection(c,ids)
    local current=c:selectionIds()
    if #current~=#ids then return false end
    for i,id in ipairs(ids) do if current[i]~=id then return false end end
    return true
end
local batchFontValues={FontFollow="@follow",FontDefault="default",FontReed="reed",FontRice="rice",FontSlate="slate",FontInk="ink"}
local function submitBatch(w,action)
    local c=w.controller
    local previous=w.confirm
    w.confirm=nil
    if not sameSelection(c,w.ids) then w.status=tr("Unavailable");return end
    local patch,values,changed={style={}},{},false
    for key,choice in pairs(w.choices) do
        values["choice_"..key]=choice
        if choice and choice~="keep" then
            changed=true
            if action~="Apply" then w.status=tr("Pending");return end
            if key=="visible" then patch.style.visible=(choice=="shown")
            elseif key=="matchPerspective" then patch.style.matchPerspective=(choice=="ground")
            elseif key=="fixedSize" then patch.style.fixedSize=(choice=="screenSize")
            elseif key=="fontId" then
                local fid=batchFontValues[choice]
                if not fid then w.status=tr("Invalid");return end
                patch.style.fontId=fid
            elseif key=="bold" or key=="italic" or key=="underline" or key=="strike" then
                patch.style[key]=(choice=="fillOn")
            elseif key=="dash" then
                patch.style.dash=choice
            elseif key=="fillState" then
                patch.style.fillState=(choice=="fillOn") and "on" or "off"
            end
        end
    end
    for key,box in pairs(w.boxes) do
        local v=raw(box)
        values[key]=v
        if v:find("%S") then
            changed=true
            if action~="Apply" then w.status=tr("Pending");return end
            if key=="color" or key=="fill" or key=="halo" then
                patch.style[key]=parseColor(v)
                if not patch.style[key] then w.status=tr("Invalid");return end
            else
                local n=tonumber(v)
                if not n or n~=n or math.abs(n)==math.huge or (key=="scale" and n<=0) then
                    w.status=tr("Invalid");return
                end
                if key=="fillOpacity" and n>1 then n=n/100 end
                if key=="fillOpacity" and (n<0 or n>1) then w.status=tr("Invalid");return end
                if key=="dx" or key=="dy" or key=="scale" then patch[key]=n
                else patch.style[key]=n end
            end
        end
    end
    if action=="Apply" and not changed then finish(w,false);return end
    if action=="Apply" or action=="Delete" then
        local confirmed=previous and previous.action==action
        for key,v in pairs(values) do if confirmed and previous.values[key]~=v then confirmed=false end end
        if not confirmed then
            w.confirm={action=action,values=values}
            w.status=tr(action=="Apply" and "BatchApplyConfirm" or "BatchDeleteConfirm")
            return
        end
    end
    local ok
    if action=="Apply" then ok=c:batchEdit(patch)
    elseif action=="Delete" then ok=c:batchDelete()
    elseif action=="Duplicate" then ok=c:batchDuplicate(2,2)
    elseif action=="Front" or action=="Back" then ok=c:batchReorder(action=="Front") end
    if ok then finish(w,c.doc.revision~=w.revision) else w.status=tr("Invalid") end
end
local function submit(w,action)
    if w.sliding or w.picker or w.presetDialog or w.mapDrag or w.map._cmlCanvasProps~=w or (w.validate and not w.validate()) then return end
    local c=w.controller
    if c.doc~=w.sourceDoc or c.doc.revision~=w.revision or
        (not w.draft and (c.selectedId~=w.original.id or (not w.ids and c:selectionCount()~=1))) then
        w.confirm=nil
        w.status=tr("Unavailable")
        return
    end
    if w.ids then submitBatch(w,action);return end
    if w.live and action=="Apply" then
        if w:flushFields() then finish(w,false) end
        return
    end
    local item,changed=readChanges(w)
    if not item then w.status=tr(w.rowLimit and "RowLimit" or "Invalid") return end
    local ok
    if action=="Apply" then
        ok=c:create(item)
    elseif changed then w.status=tr("Pending") return
    elseif action=="Duplicate" then ok=c:duplicate(2,2)
    elseif action=="Delete" then ok=c:deleteSelected()
    elseif action=="Front" or action=="Back" then ok=c:reorder(action=="Front") end
    if ok then finish(w,true) else w.status=tr("Invalid") end
end
local function startSection(w,key)
    local open=w.sections[key]==true
    local b=button(w,w.body,"fold"..key,(open and "Less" or "More")..key,
        0,w.nextY,w.inner,"flat",function() w:toggleSection(key) end)
    fieldVisible(w,b)
    Controls.paint(b,open and "selected" or "flat")
    w.nextY=w.nextY+w.rh
    w.section,w.sectionY,w.sectionLabels=key,w.nextY,#w.labels
end
local function endSection(w)
    if w.sections[w.section] then
        w.groups[#w.groups+1]={y=w.sectionY-w.rh,h=w.nextY-w.sectionY+w.rh-4}
    else
        w.nextY=w.sectionY
        for i=#w.labels,w.sectionLabels+1,-1 do w.labels[i]=nil end
    end
    w.section=nil
end

-- Lightweight visual cards shared by the single-object and batch forms.  The
-- controls remain native children, while the viewport paints the card behind
-- them.  Keeping the geometry in the form builder avoids a second layout tree.
local function beginGroup(w,titleKey,opts)
    opts=opts or {}
    local group={y=w.nextY,title=tr(titleKey),titleY=w.nextY+2,indent=opts.indent or 0,accent=opts.accent}
    w.groups[#w.groups+1]=group
    w.nextY=w.nextY+w.rh+4
    w._group=group
    return group
end
local function endGroup(w)
    local group=w._group
    if not group then return end
    group.h=math.max(w.rh+4,w.nextY-group.y+4)
    w._group=nil
end

local function compactDecorations(w,s)
    label(w,tr("Decorations"),w.nextY+4,w.split-6)
    local count=4
    local gap=4
    local x=w.split
    local width=math.floor((w.inner-x-gap*(count-1))/count)
    for _,key in ipairs({"bold","italic","underline","strike"}) do
        if not w.choices[key] or w.syncFields then w.choices[key]=s[key] and "fillOn" or "fillOff";w.initial[key]=w.choices[key] end
        local glyph=key:sub(1,1):upper()
        local b=button(w,w.body,key,decorations[key],x,w.nextY,width,"flat",function()
            if w.map._cmlCanvasProps~=w or w.picker or w.presetDialog then return end
            if key=="italic" and not w.ids and not w:refreshItalic() then return end
            local old=w.choices[key]
            w.choices[key]=old=="fillOn" and "fillOff" or "fillOn"
            if w.live and not w:commitField(key) then w.choices[key]=old end
            Controls.paint(b,w.choices[key]=="fillOn" and "selected" or "flat")
            if w.draft then w:previewColors({}) end
        end)
        b:setTitle(glyph)
        b.tooltip=tr(decorations[key])
        Controls.paint(b,w.choices[key]=="fillOn" and "selected" or "flat")
        fieldVisible(w,b)
        x=x+width+gap
    end
    w.nextY=w.nextY+w.rh
end

local anchorPresets={
    {key="AnchorTL",x=0,y=0},{key="AnchorC",x=.5,y=.5},{key="AnchorML",x=0,y=.5},
    {key="AnchorBC",x=.5,y=1},{key="AnchorMR",x=1,y=.5},{key="AnchorBR",x=1,y=1}
}
local function anchorPresetRow(w,s)
    label(w,tr("AnchorPreset"),w.nextY+4,w.split-6)
    local ax,ay=tonumber(s.anchorX),tonumber(s.anchorY)
    if ax==nil then ax=w.original and w.original.kind=="icon" and .5 or 0 end
    if ay==nil then ay=w.original and w.original.kind=="icon" and .5 or 0 end
    local cols,gap=3,4
    local x0=w.split
    local bw=math.floor((w.inner-x0-gap*(cols-1))/cols)
    for i,preset in ipairs(anchorPresets) do
        local col=(i-1)%cols
        local row=math.floor((i-1)/cols)
        local bx=x0+col*(bw+gap)
        local by=w.nextY+row*w.rh
        local active=math.abs(ax-preset.x)<.05 and math.abs(ay-preset.y)<.05
        local b=button(w,w.body,"anchor"..preset.key,preset.key,bx,by,bw,active and "selected" or "flat",function()
            if w.map._cmlCanvasProps~=w or w.picker or w.presetDialog then return end
            if w.live then
                if not w:current() or not w:flushFields() then return end
                local cur=w.controller:selected()
                if not cur then return end
                local st=Model.clone(cur.style or {})
                st.anchorX,st.anchorY=preset.x,preset.y
                if w.controller:updateSelected({style=st}) then w:refresh(true,true) end
            elseif w.draft then
                w.original.style=w.original.style or {}
                w.original.style.anchorX,w.original.style.anchorY=preset.x,preset.y
                w:previewColors({});w:reflow()
            end
        end)
        fieldVisible(w,b)
    end
    w.nextY=w.nextY+w.rh*2
end

local function segmentedAlign(w,s)
    label(w,tr("Align"),w.nextY+4,w.split-6)
    local values={"left","center","right"}
    local x=w.split
    local width=math.floor((w.inner-x-8)/3)
    for _,value in ipairs(values) do
        local b=button(w,w.body,"align"..value,value,x,w.nextY,width,"flat",function()
            if w.map._cmlCanvasProps~=w or w.picker or w.presetDialog then return end
            w.choices.align=value
            if w.live then w:commitField("align") else w:previewColors({}) end
            for _,v in ipairs(values) do Controls.paint(w.buttons["align"..v],w.choices.align==v and "selected" or "flat") end
        end)
        Controls.paint(b,w.choices.align==value and "selected" or "flat")
        fieldVisible(w,b)
        x=x+width+4
    end
    w.nextY=w.nextY+w.rh
end
local fontOrder={"@follow","default","reed","rice","slate","ink"}
local fontNames={["@follow"]="FontFollow",default="FontDefault",reed="FontReed",rice="FontRice",slate="FontSlate",ink="FontInk",unknown="FontUnknown"}
local function fontChoices(w,s)
    if not w.choices.fontId or w.syncFields then
        local id=s.fontId
        if not id then id="default"
        elseif s.fontVersion~=1 or not fontNames[id] or id=="default" then id="unknown" end
        w.choices.fontId,w.initial.fontId=id,id
    end
    startSection(w,"Fonts")
    local fold=w.buttons.foldFonts
    local full=tr(w.sections.Fonts and "LessFonts" or "MoreFonts").."  /  "..tr(fontNames[w.choices.fontId])
    local shown=Layout.truncateText(UIFont.Small,full,w.inner-14)
    fold:setTitle(shown)
    Layout.captionHint(fold,shown,full)
    local specs={}
    for i,id in ipairs(fontOrder) do
        specs[i]={w=math.min(w.inner,Layout.measureTextWidth(UIFont.Small,tr(fontNames[id]))+24)}
    end
    local cells,h=Layout.layoutButtonRows(specs,0,w.nextY,w.inner,w.rh-4,6,4)
    for i,choice in ipairs(fontOrder) do
        local id,p=choice,cells[i]
        local name=fontNames[id]
        local b=button(w,w.body,"font"..name:sub(5),name,p.x,p.y,p.w,"flat",function()
            if w.map._cmlCanvasProps~=w or w.picker or not w.sections.Fonts or w.choices.fontId==id then return end
            if w.live and not w:flushFields() then return end
            local previous=w.choices.fontId
            w.choices.fontId=id
            if w.live then
                if not w:commitField("fontId") then w.choices.fontId=previous end
            else
                w:reflow()
                w:previewColors({})
            end
        end)
        Controls.paint(b,w.choices.fontId==id and "selected" or "flat")
        fieldVisible(w,b)
    end
    w.nextY=w.nextY+h+4
    if w.sections.Fonts then
        for _,line in ipairs(Layout.wrapTextLines(UIFont.Small,tr("FontNotice"),w.inner,8)) do
            label(w,line,w.nextY,w.inner)
            w.nextY=w.nextY+w.rh
        end
    end
    endSection(w)
end
local fontIssues={loading="FontLoading",glyph="FontGlyph",missing="FontMissing"}
local function fontHint(w)
    if w.ids then return nil end
    local id=w.choices.fontId
    if id=="@follow" then id=Fonts.followFont() end
    if not id or id=="default" or id=="native" then w.fontCheck=nil;return end
    if id=="unknown" then w.fontCheck=nil;return tr("FontMissing") end
    local check,text=w.fontCheck,raw(w.boxes.text)
    local revision=Fonts.poll()
    if not check or check.id~=id or check.text~=text or check.revision~=revision then
        local _,issue=Fonts.resolve({fontId=id,fontVersion=1},text)
        check={id=id,text=text,revision=revision,issue=issue}
        w.fontCheck=check
    end
    if check.issue then return tr(fontIssues[check.issue]) end
    if id=="ink" then return tr("FontNotice") end
end
local function usesAnchor(item)
    return item.points and (item.kind=="freehand" or #item.points>256)
end
-- Lay out each page separately while keeping native entries and pending
-- draft values alive. Only the active page contributes labels and scrolling.
local function page(w,key)
    if w.pageKey==w.tab then w.pageLayout={w.nextY,w.labels,w.groups} end
    w.pageKey,w.offPage=key,key~=w.tab
    w.nextY,w.labels,w.groups=2,{},{}
end
local function buildSingle(w)
    page(w,"Basic")
    local item=w.original
    local s=item.style or {}
    local function field(key,title,v,rows) entry(w,key,tr(title),v,rows) end
    local function conditional(show,key,title,v)
        local y,n=w.nextY,#w.labels
        w.conditional=show
        field(key,title,v)
        w.boxes[key].cmlInactive=not show
        if not show then
            w.nextY=y
            for i=#w.labels,n+1,-1 do w.labels[i]=nil end
        end
        w.conditional=nil
    end
    beginGroup(w,"ContentFont")
    if item.numbered then field("text","Number",item.text)
    elseif w.isText then
        field("text","Text",item.text,3)
        Rows.layout(w,button,field,cycle,hex,tr)
    end
    local ink,alpha=primary(s,w.isText or item.kind=="icon")
    field("color",w.isText and "WholeText" or "Color",hex(ink,alpha))
    if item.kind=="icon" then field("scale","Scale",s.scale or 1) end
    if w.isText then
        local preset=button(w,w.body,"presets","NamedPresets",0,w.nextY,w.inner,"flat",function() w:openPresets() end)
        fieldVisible(w,preset)
        w.nextY=w.nextY+w.rh
        fontChoices(w,s)
        cycle(w,"sizeMode","SizeMode",s.fixedSize and "screenSize" or "mapSize",{"mapSize","screenSize"})
        field("fontSize","FontSize",s.fontSize or w.fh)
        field("scale","Scale",s.scale or 1)
        field("opacity","Opacity",100*(s.opacity==nil and 1 or s.opacity))
        endGroup(w)
        page(w,"Layout")
        beginGroup(w,"LayoutBackground")
        if not item.numbered then
            cycle(w,"layout","Layout",s.layout or "plain",{"plain","list","vertical","columns"})
            local mode=w.choices.layout
            conditional(mode=="list","titleSize","TitleSize",s.titleSize)
            conditional(mode=="list","titleInk","TitleInk",hex(s.titleInk))
            conditional(mode=="vertical" or mode=="columns","columnGap","ColumnGap",s.columnGap)
            if item.leader then cycle(w,"leaderRoute","LeaderRoute",item.leaderRoute or "direct",{"direct","hv","vh"}) end
            cycle(w,"bracket","Bracket",bracketKeys[s.bracket] or "none",{"none","bracketLeft","bracketRight","bracketBoth"})
        end
        if not w.choices.align or w.syncFields then w.choices.align=s.align or "left";w.initial.align=w.choices.align end
        segmentedAlign(w,s)
        field("wrapWidth","Wrap",s.wrapWidth)
        field("lineHeight","LineHeight",s.lineHeight)
        field("letterSpacing","LetterSpacing",s.letterSpacing or 0)
        field("lineSpacing","LineSpacing",s.lineSpacing or 0)
        field("paragraphSpacing","ParagraphSpacing",s.paragraphSpacing or 0)
        field("background","Background",hex(s.background or (item.kind=="note" and "#1A1A1A"),.8))
        field("backgroundBorder","BackgroundBorder",s.backgroundBorder and hex(s.backgroundBorder) or "")
        field("padding","Padding",s.padding or 4)
        endGroup(w)
        page(w,"Effects")
        beginGroup(w,"StrokeEffects")
        compactDecorations(w,s)
        field("stroke","Stroke",s.stroke or 0)
        field("halo","Halo",hex(s.halo or "#000000",.9))
        for _,key in ipairs({"shadow","glow"}) do
            local title=key=="shadow" and "Shadow" or "Glow"
            local fx=s[key]
            cycle(w,key,title,fx and "fillOn" or "fillOff",{"fillOff","fillOn"})
            local enabled=w.choices[key]=="fillOn"
            conditional(enabled,key.."Color",title.."Color",hex(fx and fx.color or (key=="shadow" and "#000000" or "#FFFFFF")))
            conditional(enabled,key.."Strength",title.."Strength",fx and fx.strength*100 or 50)
        end
        endGroup(w)

    elseif item.kind=="icon" then
        endGroup(w)
        page(w,"Effects")
        beginGroup(w,"Appearance")
        local sticker=button(w,w.body,"stickerPreset","StickerPreset",0,w.nextY,w.inner,"flat",function()
            if not w:current() or not w:flushFields() then return end
            local selected=w.controller:selected()
            if not selected or selected.kind~="icon" then return end
            local style=Model.clone(selected.style or {})
            style.stroke=2
            style.halo={r=1,g=1,b=1,a=1}
            style.shadow={color={r=0,g=0,b=0,a=1},strength=.18}
            if w.controller:updateSelected({style=style}) then
                w:refresh(true,true)
            end
        end)
        w.nextY=w.nextY+w.rh
        field("opacity","Opacity",100*(s.opacity==nil and 1 or s.opacity))
        cycle(w,"tintMode","TintMode",s.tintMode or "auto",{"auto","none","tint"})
        field("stroke","Stroke",s.stroke or 0)
        field("halo","Halo",hex(s.halo or "#FFFFFF",1))
        field("shadowStrength","ShadowStrength",s.shadow and (s.shadow.strength or 0)*100 or 0)
        field("glowStrength","GlowStrength",s.glow and (s.glow.strength or 0)*100 or 0)
        field("background","Background",s.background and hex(s.background) or "")
        field("backgroundBorder","BackgroundBorder",s.backgroundBorder and hex(s.backgroundBorder) or "")
        field("padding","Padding",s.padding or 0)
        endGroup(w)
    else
        endGroup(w)
        beginGroup(w,"LineFill")
        field("width","Width",s.width or 2)
        local d=type(s.dash)=="table" and "custom" or s.dash or "solid"
        cycle(w,"dash","Dash",d,{"solid","dashed","dotted","custom"})
        local customDash=w.choices.dash=="custom"
        conditional(customDash,"dashLength","DashLength",d=="custom" and s.dash[1] or 8)
        conditional(customDash,"dashGap","DashGap",d=="custom" and s.dash[2] or 5)
        field("dashPhase","Phase",s.dashPhase or 0)
        if item.kind=="arrow" then cycle(w,"arrow","Arrow",s.arrow or "end",{"end","both","start"})
        elseif item.kind=="line" or item.kind=="polyline" then
            cycle(w,"arrow","Arrow",s.arrow or "none",{"none","end","both","start"})
        end
        if item.kind=="freehand" then field("smoothing","Smoothing",s.smoothing or 0) end
        if item.kind=="rect" or item.kind=="polygon" or item.kind=="circle" or item.kind=="ellipse" then
            local opacity=(type(s.fill)=="table" and s.fill.a) or s.fillAlpha or (alpha or 1)*.25
            cycle(w,"fillState","FillState",s.fill and opacity>0 and "fillOn" or "fillOff",{"fillOff","fillOn"})
            local fillOn=w.choices.fillState=="fillOn"
            conditional(fillOn,"fill","Fill",hex(s.fill,s.fillAlpha or (alpha or 1)*.25))
            conditional(fillOn,"fillOpacity","FillOpacity",100*(opacity==0 and s.fillAlpha or opacity))
        end
        endGroup(w)
    end
    page(w,"Position")
    beginGroup(w,"PoseDisplay")
    if w.isText or item.kind=="icon" then
        field("rotation","Rotation",s.rotation or 0)
        cycle(w,"matchPerspective","Grounding",s.matchPerspective and "ground" or "flat",{"flat","ground"})
        anchorPresetRow(w,s)
    end
    cycle(w,"visible","Visibility",s.visible==false and "hidden" or "shown",{"shown","hidden"})
    field("minZoom","MinZoom",s.minZoom or 0)
    field("maxZoom","MaxZoom",s.maxZoom or 24)

    if item.points then
        if usesAnchor(item) then
            entry(w,"anchorX",tr("X"),item.points[1].x)
            entry(w,"anchorY",tr("Y"),item.points[1].y)
        else
            local list={}
            for i,p in ipairs(item.points) do list[i]=tostring(p.x)..","..tostring(p.y) end
            field("points","Points",table.concat(list,"\n"),4)
        end
    elseif item.cx then
        field("cx","CenterX",item.cx)
        field("cy","CenterY",item.cy)
        if item.r then field("r","Radius",item.r)
        else field("rx","RadiusX",item.rx) field("ry","RadiusY",item.ry) end
    else
        for _,k in ipairs({"x","y","x1","y1","x2","y2"}) do
            if item[k] then field(k,string.upper(k),item[k]) end
        end
        if item.leader then
            field("leaderX","LeaderX",item.leader.x)
            field("leaderY","LeaderY",item.leader.y)
        end
    end
    endGroup(w)
end
local function buildForm(w)
    w.groups,w.pageKey,w.pageLayout={},nil,nil
    if w.ids then
        beginGroup(w,"MoveScale")
        entry(w,"dx",tr("BatchMoveX"))
        entry(w,"dy",tr("BatchMoveY"))
        entry(w,"scale",tr("BatchScale"))
        endGroup(w)
        beginGroup(w,"AppearanceOpacity")
        if not w.batchCaps or w.batchCaps.color then entry(w,"color",tr("Color")) end
        if not w.batchCaps or w.batchCaps.width then entry(w,"width",tr("Width")) end
        cycle(w,"visible","Visibility","keep",{"keep","shown","hidden"})
        if w.batchCaps and w.batchCaps.opacity then entry(w,"opacity",tr("Opacity")) end
        endGroup(w)
        beginGroup(w,"Typography")
        if w.batchCaps and w.batchCaps.typography then
            entry(w,"letterSpacing",tr("LetterSpacing"))
            entry(w,"lineSpacing",tr("LineSpacing"))
            entry(w,"paragraphSpacing",tr("ParagraphSpacing"))
        end
        if w.batchCaps and w.batchCaps.textStyle then entry(w,"fontSize",tr("FontSize")) end
        if w.batchCaps and w.batchCaps.font then
            cycle(w,"fontId","Font","keep",{"keep","FontFollow","FontDefault","FontReed","FontRice","FontSlate","FontInk"})
        end
        if w.batchCaps and w.batchCaps.decorations then
            for _,k in ipairs({"bold","italic","underline","strike"}) do
                cycle(w,k,decorations[k],"keep",{"keep","fillOn","fillOff"})
            end
        end
        if w.batchCaps and w.batchCaps.halo then entry(w,"stroke",tr("Stroke"));entry(w,"halo",tr("Halo")) end
        endGroup(w)
        beginGroup(w,"LineFill")
        if w.batchCaps and w.batchCaps.iconEffects then
            cycle(w,"tintMode","TintMode","keep",{"keep","auto","none","tint"})
        end
        if w.batchCaps and w.batchCaps.dash then
            cycle(w,"dash","Dash","keep",{"keep","solid","dashed","dotted"})
        end
        if w.batchCaps and w.batchCaps.fill then
            cycle(w,"fillState","FillState","keep",{"keep","fillOn","fillOff"})
            entry(w,"fill",tr("Fill"))
            entry(w,"fillOpacity",tr("FillOpacity"))
        end
        endGroup(w)
        beginGroup(w,"PoseDisplay")
        if not w.batchCaps or w.batchCaps.zoom then
            entry(w,"minZoom",tr("MinZoom"))
            entry(w,"maxZoom",tr("MaxZoom"))
        end
        if w.batchCaps and w.batchCaps.perspective then
            cycle(w,"matchPerspective","Grounding","keep",{"keep","ground","flat"})
            entry(w,"rotation",tr("Rotation"))
            cycle(w,"fixedSize","SizeMode","keep",{"keep","mapSize","screenSize"})
        end
        endGroup(w)
    else buildSingle(w) end
    if not w.draft then
        local half=math.floor((w.inner-6)/2)
        for i,action in ipairs({"Duplicate","Delete","Front","Back"}) do
            local name=action
            local b=button(w,w.body,name,name,(i-1)%2*(half+6),w.nextY,half,name=="Delete" and "danger" or "flat",function() submit(w,name) end)
            fieldVisible(w,b)
            if i%2==0 then w.nextY=w.nextY+w.rh end
        end
    end
    if w.pageLayout then w.nextY,w.labels,w.groups=unpack(w.pageLayout) end
    w.pageKey,w.pageLayout,w.offPage=nil,nil,nil
    w.body:contentHeight(w.nextY-2)
end
local function same(a,b)
    if a==b then return true end
    if type(a)~="table" or type(b)~="table" then return false end
    for k,v in pairs(a) do if not same(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
local italicReasons={native="ItalicNative",glyph="ItalicGlyph",loading="ItalicLoading",missing="ItalicMissing"}
local function installEditing(w)
    local c=w.controller
    function w:refreshItalic()
        local b=self.buttons.italic
        if not b then return false end
        local item=self.preview and self.preview.item or self.original
        local text=raw(self.boxes.text)
        if self.draft and not text:find("%S") then text="+" end
        local revision,follow=Fonts.poll(),Fonts.followFont()
        local target=self.map.javaObject
        local polygon=target and target.DrawPolygon and self.map._cmlBadPolygon~=target and target or nil
        local check=self.italicCheck
        if not check or check.item~=item or check.text~=text or check.revision~=revision
            or check.follow~=follow or check.polygon~=polygon then
            local available,reason=CanvasText.canItalic(self.map,item.style or {},text)
            check={item=item,text=text,revision=revision,follow=follow,available=available,polygon=polygon,
                hint=not available and tr(italicReasons[reason] or "ItalicProjection") or nil}
            self.italicCheck=check
        end
        -- A stored italic preference survives a temporary font fallback.
        -- It can still be switched off without changing the font first.
        local enabled=check.available or self.choices.italic=="fillOn"
        History.enable(b,enabled)
        self.italicHint=check.hint
        b.tooltip=check.hint or tr(self.choices.italic)
        return enabled
    end
    function w:focusedField()
        for k,box in pairs(self.boxes) do
            if box.isFocused and box:isFocused() then return k end
        end
    end
    function w:cancelInput(key)
        if not self.live then return false end
        key=key or self:focusedField()
        local box=key and self.boxes[key]
        if not box or raw(box)==box.initial then return false end
        self.syncFields=true
        box:setText(box.initial)
        box:unfocus()
        self.status,self.preview,self.syncFields=nil,nil,nil
        return true
    end
    function w:current()
        if not self.live or self.map._cmlCanvasProps~=self or self.syncFields or self.mapDrag then return false end
        if self.validate and not self.validate() then return false end
        if self.sourceDoc~=c.doc or self.revision~=c.doc.revision or c:selectionCount()~=1
            or self.source~=c:selected() or not c:canEditItem(self.source) or c.gesture then
            self.status=tr("Unavailable")
            return false
        end
        return true
    end
    function w:refreshHistory()
        if not self.live then return end
        for _,key in ipairs({"undo","redo"}) do
            History.enable(self.buttons[key],History.available(c,key))
        end
    end
    function w:refresh(fields,changed)
        local item=c:selected()
        if changed then
            self.changed=true
            if self.onChange then self.onChange() end
        end
        if not item or item.id~=self.original.id or item.kind~=self.original.kind
            -- Undo can cross the point editor limit without changing the id.
            or usesAnchor(item)~=usesAnchor(self.original)
            or c:selectionCount()~=1 or not c:canEditItem(item) then
            finish(self,false)
            return
        end
        local new,old=item.style or {},self.original.style or {}
        local function isFillOn(st)
            if not st or not st.fill then return false end
            local _,a=primary(st,false)
            local op=(type(st.fill)=="table" and st.fill.a) or st.fillAlpha or (a or 1)*.25
            return op>0
        end
        local relayout=new.layout~=old.layout or item.text~=self.original.text
            or (new.shadow~=nil)~=(old.shadow~=nil) or (new.glow~=nil)~=(old.glow~=nil)
            or isFillOn(new)~=isFillOn(old)
            or (type(new.dash)=="table")~=(type(old.dash)=="table")
        self.source,self.original,self.revision=item,Model.clone(item),c.doc.revision
        self.syncFields,self.preview,self.status=fields,nil,nil
        self.labels,self.nextY={},2
        buildForm(self)
        self.syncFields=nil
        if relayout then self:reflow() end
        self:refreshHistory()
    end
    function w:commitField(key,values)
        if not self:current() then return false end
        local box=self.boxes[key]
        if box and (box.cmlInactive or (not values and raw(box)==box.initial)) then return true end
        local fields=values or {[key]=true}
        local item,changed=readChanges(self,values,fields)
        if not item then self.status=tr(self.rowLimit and "RowLimit" or "Invalid");return false end
        changed=changed and not same(item,self.original)
        if changed then
            item.id,item.kind,item.layerId,item.revision=nil,nil,nil,nil
            item.locked,item.groupId=nil,nil
            local clearRoute=self.original.leaderRoute~=nil and item.leaderRoute==nil
            if not c:updateSelected(item,clearRoute) then self.status=tr("Invalid");return false end
        end
        self:refresh(fields,changed)
        if self.rowInkLimited then self.status=tr("RowInkLimited") end
        return true
    end
    function w:applyDraftInk(values)
        local item=readChanges(self,values)
        if not item then self.status=tr("Invalid");return false end
        self.rowBase={text=item.text,style=item.style}
        if values.whole and self.boxes.titleInk then self.boxes.titleInk:setText("") end
        self.rowReload=true;self:reflow();self.rowReload=nil
        return true
    end
    function w:saveRows(force)
        if self.live then
            if force then return self:commitField("rows",{text=raw(self.boxes.text)}) end
            return self:flushFields()
        end
        if not self.draft or self.map._cmlCanvasProps~=self or (self.validate and not self.validate()) then return false end
        local item=readChanges(self)
        if not item then self.status=tr(self.rowLimit and "RowLimit" or "Invalid");return false end
        local style=item.style or {}
        self.rowBase={text=item.text,style=Model.clone(style)}
        self.preview=nil
        return true
    end
    function w:flushFields(section)
        if not self:current() then return false end
        local only
        if section then
            for k,box in pairs(self.boxes) do
                if box.cmlSection==section and raw(box)~=box.initial then
                    only=only or {}
                    only[k]=true
                end
            end
            if not only then return true end
        end
        -- A pasted interval can require the upper limit to be committed first.
        local candidate,changed=readChanges(self,nil,only)
        if not candidate or (changed and not Model.validateItem(candidate)) then
            self.status=tr(self.rowLimit and "RowLimit" or "Invalid");return false
        end
        local delayed={}
        for _,k in ipairs(self.fieldOrder) do
            local box=self.boxes[k]
            if not box.cmlInactive and (not only or only[k]) and raw(box)~=box.initial and not self:commitField(k) then delayed[#delayed+1]=k end
        end
        for _,k in ipairs(delayed) do if not self:commitField(k) then return false end end
        return true
    end
    local function presetItem(self)
        if self.map._cmlCanvasProps~=self or not self.isText or self.ids or self.mapDrag or self.picker or self.sliding
            or c.gesture or self.sourceDoc~=c.doc or self.revision~=c.doc.revision
            or (self.validate and not self.validate()) then return end
        if self.live then
            if self:current() then return Model.clone(self.original) end
        elseif self.draft and c:editable(self.original.layerId or c.activeLayerId) then
            return readChanges(self)
        end
    end
    function w:openPresets()
        if self.presetDialog or (self.live and not self:flushFields()) then return false end
        local item=presetItem(self)
        if not item then self.status=tr("Invalid");return false end
        local ok,reason=Styles.saveFromInspector(self,item.kind,Model.clone(item.style or {}))
        if not ok then
            self.status=type(reason)=="string" and reason:find("^UI_CML_") and uiText(reason) or tr("Invalid")
        end
        return ok
    end
    function w:applyPreset(sample)
        if not self.presetDialog then return false end
        local item=presetItem(self)
        if not item then return false end
        local style=Styles.mergePreset(sample,item.kind,item.style or {},item.numbered)
        if not style then return false end
        if self.live then
            if same(style,item.style or {}) then return true end
            if not c:updateSelected({style=style}) then return false end
            self:refresh(true,true)
        else
            -- Rebase only the private draft. Its body, moved coordinates and
            -- callout tip remain pending until the player presses Create.
            item.style=style
            local probe=Model.clone(item)
            probe.id="draft"
            if not probe.text:find("%S") then probe.text="+" end
            if not Model.validateItem(probe) then return false end
            self.original,self.rowBase,self.syncFields=item,nil,true
            self.labels,self.nextY,self.status={},2,nil
            buildForm(self)
            self.syncFields=nil
            self:reflow()
            self:previewColors({})
        end
        return true
    end
    function w:history(key)
        if self.sliding or self.picker or self.presetDialog or self.mapDrag or not self:flushFields() then return false end
        if not History.navigate(c,key) then return false end
        self:refresh(true,true)
        return true
    end
end
-- Keep a centered mark clear of the form where there is space. Never pan
-- the map on the player's behalf, or chase a mark while it is being edited.
local function panelX(ui,item,width)
    local center=math.floor((ui.width-width)/2)
    if not ui.mapAPI or not ui.mapAPI.worldToUIX then return center end
    local a,b,x,y=Geometry.bounds(item)
    if not a then return center end
    local ok,px=pcall(function() return ui.mapAPI:worldToUIX((a+x)*.5,(b+y)*.5) end)
    if not ok or type(px)~="number" or px<0 or px>ui.width then return center end
    local gap=12
    if px>=ui.width*.5 and width+gap*2<=px then return gap end
    if ui.width-width-gap*2>=px then return ui.width-width-gap end
    return center
end
function Props.open(ui,c,onClose,draft)
    if not ui or not c or Props.isOpen(ui) or c.gesture then return false,"UI_CML_CanvasProps_Unavailable" end
    local item=draft or c:selected()
    if not item or item.locked or not c:editable(item.layerId or c.activeLayerId) then return false,"UI_CML_CanvasProps_Unavailable" end
    if not ISPanel then require("ISUI/ISPanel") end
    if not ISButton then require("ISUI/ISButton") end
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    local fh=Layout.getFontHeight(UIFont.Small)
    local rh=math.max(fh+13,Theme.density().controlHeight+4)
    local function dimensions()
        local maxW,preferred=Layout.canvasPanelRoom(ui,fh)
        local width=math.min(maxW,math.max(ui.width<900 and 316 or 344,fh*23))
        if ui.width>=1000 then width=math.min(width,math.floor(ui.width*.5)-24) end
        local height=math.min(ui.height-16,rh*16)
        local _,h=Layout.mapPanelBounds(ui,fh,height,rh*6)
        h=math.min(h,math.max(8*rh,preferred))
        local bar=ui._cmlCanvasToolbar
        local rect=bar and bar.avoidRect and bar:avoidRect()
        local free=rect and ui.height-rect.y-rect.h-12
        if free and free>=6*rh then h=math.min(h,free) end
        return width,h,Layout.canvasPanelY(ui,fh,h)
    end
    local width,height,y0=dimensions()
    if width<300 or height<rh*6 then return false,"UI_CML_CanvasProps_Unavailable" end
    local w=ISPanel:new(panelX(ui,item,width),y0,width,height)
    w.map,w.controller,w.onClose=ui,c,onClose
    local batch=not draft and c:selectionCount()>1
    w.original,w.draft,w.revision=batch and {id=item.id} or Model.clone(item),draft~=nil,c.doc.revision
    w.live,w.fieldOrder=not batch and not draft,{}
    w.tab,w.scrolls="Basic",{}
    w.tabs=not batch and ((item.kind=="text" or item.kind=="note")
        and {"Basic","Layout","Effects","Position"}
        or (item.kind=="icon" and {"Basic","Effects","Position"} or {"Basic","Position"})) or nil
    installEditing(w)
    w.source,w.sourceDoc=item,c.doc
    function w:previewColors(values)
        if ui._cmlCanvasProps~=self or self.sourceDoc~=c.doc or self.revision~=c.doc.revision then
            self.preview=nil
            return
        end
        if self.ids then
            local color=parseColor(values.color or raw(self.boxes.color))
            local style={}
            for _,key in ipairs({"width","minZoom","maxZoom"}) do
                local box=self.boxes[key]
                local n=box and tonumber(values[key] or raw(box))
                if n and n>=ranges[key][1] and n<=ranges[key][2] then style[key]=n end
            end
            self.preview=(color or style.width or style.minZoom or style.maxZoom)
                and {color=color,style=style,selection=self.selection} or nil
            return
        end
        local candidate,changed=readChanges(self,values,self.live and values or nil)
        if not candidate or (not changed and not self.draft) then self.preview=nil;return end
        if self.draft then candidate.id="draft";candidate.layerId=candidate.layerId or c.activeLayerId end
        -- An empty draft has a visible grab point, never a valid saved body.
        if self.draft and self.isText and not candidate.text:find("%S") then candidate.text="+" end
        self.preview=Model.validateItem(candidate) and {item=candidate,source=self.source,draft=self.draft} or nil
    end
    if batch then
        w.ids,w.selection=c:selectionIds(),c:selectionSet()
        local checked={}
        for _,other in ipairs(c.doc.items) do
            if c:isSelected(other.id) then
                local layer=other.layerId or "default"
                if other.locked or (not checked[layer] and not c:editable(layer)) then return false,"UI_CML_CanvasProps_Unavailable" end
                checked[layer]=true
            end
        end
        w.batchCaps=c:batchCapabilities()
        if not w.batchCaps then return false,"UI_CML_CanvasProps_Unavailable" end
        w.hasShape=w.batchCaps.width
    end
    w.isText=item.kind=="text" or item.kind=="note"
    w.rh,w.fh,w.inner,w.split,w.nextY=rh,fh,width-46,math.floor((width-46)*.4),2
    w.boxes,w.labels,w.buttons,w.choices,w.initial={},{},{},{},{}
    w:initialise()
    if w.setWantMouseEvents then w:setWantMouseEvents(true) end
    local footerRows=batch and 2 or 1
    Controls.window(w,{popup=true,key="canvas.properties",session=ui,space="map",placement="free",
        headerHeight=function() return rh end,footerHeight=function() return w.mini and 0 or rh*(footerRows+1)+4 end,
        getTitle=function()
            if w.ids then return tr("BatchTitle").." "..#w.ids end
            if w.draft then return tr("InspectorDraft") end
            local title=w.original.text and w.original.text:match("[^\r\n]+") or w.original.id
            return tr("InspectorLive").."  /  "..title
        end,
        onLayout=function(_,l)
            if not batch then
                l.title.w=math.max(1,l.title.w-rh-6)
                l.drag.w=math.max(1,l.drag.w-rh-6)
            end
        end,
        onClose=function()
            if ui._cmlCanvasProps==w then Props.key(ui,(Keyboard and Keyboard.KEY_ESCAPE) or 1,false) end
        end})
    ui:addChild(w)
    ui._cmlCanvasProps=w
    Layout.dragMapPanel(w,ui,function() return rh end,
        function() return ui._cmlCanvasProps==w and not w.presetDialog and not w.sliding and not (w.picker and w.picker.gesture) end)
    local function compact() return height<rh*6+12 end
    local function tabsY() return compact() and rh or 2*rh end
    local function bodyY() return (batch and rh or tabsY()+rh)+4 end
    local function viewportHeight()
        return math.max(rh,math.floor((height-bodyY()-rh*(1+footerRows)-8)/rh)*rh)
    end
    local body=Controls.viewport(w,14,bodyY(),width-28,viewportHeight())
    function body:onMouseWheel(d)
        if not w.picker and not w.presetDialog and not w.sliding and self.setYScroll and self.getYScroll then
            self:setYScroll((math.floor(self:getYScroll()/rh+.5)-d)*rh)
        end
        return true
    end
    w.body=body
    w.sections={}
    function w:reflow()
        if self.sliding then self.sliding:stop(false) end
        local scroll=body.getYScroll and body:getYScroll() or 0
        self.labels,self.nextY,self.reflowing={},2,true
        buildForm(self)
        self.reflowing=nil
        if body.setYScroll then body:setYScroll(math.min(0,math.max(scroll,body.height-self.nextY+2))) end
    end
    function w:toggleSection(key)
        if self.picker or ui._cmlCanvasProps~=self then return end
        -- Never tuck an invalid edit away where it can block Done or Undo.
        if self.live and self.sections[key] and not self:flushFields(key) then return end
        Layout.dismissButtonHints(self.buttons)
        self.sections[key]=not self.sections[key]
        self:reflow()
    end
    function body:paintContent()
        local fg=Theme.current().colors.fgSecondary
        if self.drawRect and not Theme.isClassic() then
            local c=Theme.current().colors.content3
            local scroll=self.getYScroll and self:getYScroll() or 0
            local viewTop,viewBot=-scroll,-scroll+(self.height or 0)
            for _,group in ipairs(w.groups) do
                local y1=math.max(viewTop,group.y)
                local y2=math.min(viewBot,group.y+group.h)
                if y2>y1 then
                    self:drawRect(0,y1,w.inner,y2-y1,.52,c.r,c.g,c.b)
                    if group.title then
                        local fg=Theme.current().colors.fgPrimary
                        local accent=Theme.current().colors.accent or fg
                        self:drawRect(0,y1,3,y2-y1,.95,accent.r,accent.g,accent.b)
                        if Controls.rowVisible(self,group.titleY,w.fh) then
                            self:drawText(group.title,10,group.titleY,fg.r,fg.g,fg.b,1,UIFont.Small)
                        end
                    end
                end
            end
        end
        for _,l in ipairs(w.labels) do
            if Controls.rowVisible(self,l.y,w.fh) then self:drawText(l.text,0,l.y,fg.r,fg.g,fg.b,1,UIFont.Small) end
        end
    end
    local function chrome()
        if batch then return end
        local mini=button(w,w,"mini",w.mini and "Expand" or "Collapse",width-2*rh-16,2,rh,"flat",function()
            if w.picker or w.presetDialog or w.sliding or w.mapDrag or ui._cmlCanvasProps~=w then return end
            if w.live and not w:flushFields() then return end
            w:setMini(not w.mini)
        end)
        mini:setTitle(w.mini and "+" or "-")
        mini.tooltip=tr(w.mini and "Expand" or "Collapse")
        mini:setVisible(not w.picker and not w.presetDialog)
        local count=#w.tabs
        local unit=math.floor((width-24)/(count+0.5))
        for i,key in ipairs(w.tabs) do
            local tab=key
            local x=14+(i-1)*unit
            local label=key
            if w.original and (w.original.kind=="text" or w.original.kind=="note") then
                label=({Basic="ContentFont",Layout="LayoutBackground",Effects="StrokeEffects",Position="PoseDisplay"})[key] or key
            elseif w.original and w.original.kind=="icon" then
                label=({Basic="Appearance",Effects="StrokeEffects",Position="PoseDisplay"})[key] or key
            elseif count==2 and key=="Basic" then label="Appearance" end
            local b=button(w,w,"tab"..key,"Tab"..label,x,tabsY()+2,i==count and width-14-x or unit-4,
                "flat",function() w:switchTab(tab) end)
            Controls.paint(b,w.tab==key and "selected" or "flat")
            b:setVisible(not w.mini and not w.picker and not w.presetDialog)
        end
    end
    function w:coverPreset(covered)
        if covered then
            self:releasePopup()
            Layout.dismissButtonHints(self.buttons)
            for _,box in pairs(self.boxes) do if box.isFocused and box:isFocused() then box:unfocus() end end
        end
        -- The dialog is a sibling on the map. Hide the inspector frame too,
        -- so it cannot intercept a click on an apparently empty panel.
        self:setVisible(not covered)
        body:setVisible(not covered)
        for _,key in ipairs({"Apply","Cancel","undo","redo","mini"}) do
            if self.buttons[key] then self.buttons[key]:setVisible(not covered) end
        end
        for _,key in ipairs(self.tabs) do self.buttons["tab"..key]:setVisible(not covered) end
    end
    function w:setMini(state)
        if batch then return end
        self.mini=state
        if state then
            for _,box in pairs(self.boxes) do if box.isFocused and box:isFocused() then box:unfocus() end end
        end
        self:setHeight(state and 2*rh+2 or height)
        Layout.placeMapPanel(self,ui,fh,self.x,self.y)
        body:setVisible(not state)
        for _,key in ipairs({"Apply","Cancel","undo","redo"}) do
            local b=self.buttons[key]
            if b then b:setVisible(not state) end
        end
        chrome()
    end
    function w:switchTab(key)
        if self.tab==key or self.picker or self.presetDialog or self.sliding or self.mapDrag or ui._cmlCanvasProps~=self then return end
        if self.live and not self:flushFields() then return end
        self.scrolls[self.tab]=body.getYScroll and body:getYScroll() or 0
        self.tab=key
        Layout.dismissButtonHints(self.buttons)
        self:reflow()
        if body.setYScroll then body:setYScroll(self.scrolls[key] or 0) end
        if key=="Effects" then self:refreshItalic() end
        chrome()
    end
    local function form()
        chrome()
        buildForm(w)
        if w.live then
            local bw=math.floor((width-40)/3)
            for i,key in ipairs({"undo","redo"}) do
                local action=key
                local b=button(w,w,action,action,14+(i-1)*(bw+6),height-rh-5,bw,"flat",function() w:history(action) end)
                b.tooltip=tr(action.."Hint")
            end
            button(w,w,"Apply","Done",26+bw*2,height-rh-5,width-40-bw*2,"primary",function() submit(w,"Apply") end)
            w:refreshHistory()
            return
        end
        local half=math.floor((width-34)/2)
        button(w,w,"Cancel","Cancel",14,height-rh-5,half,"flat",function() finish(w,false) end)
        button(w,w,"Apply",w.draft and "CreateDraft" or "Done",20+half,height-rh-5,half,"primary",function() submit(w,"Apply") end)
    end
    local mapW,mapH,paused,theme=ui.width,ui.height,Layout.pauseVisible(),Theme.revision()
    local function resize()
        Props.mapCancel(ui)
        if w.sliding then w.sliding:stop(false) end
        -- Keep each native text box, its caret, and the uncommitted draft.
        mapW,mapH,paused,theme=ui.width,ui.height,Layout.pauseVisible(),Theme.revision()
        fh=Layout.getFontHeight(UIFont.Small)
        rh=math.max(fh+13,Theme.density().controlHeight+4)
        width,height,y0=dimensions()
        width,height=math.max(300,width),math.max(6*rh,height)
        w:releasePopup()
        Layout.dismissButtonHints(w.buttons)
        w:setWidth(width);w:setHeight(height)
        Layout.placeMapPanel(w,ui,fh,w.moved and w.x or panelX(ui,item,width),w.moved and w.y or y0)
        w.rh,w.fh,w.inner,w.split,w.nextY=rh,fh,width-46,math.floor((width-46)*.4),2
        w.labels={}
        local scroll=body.getYScroll and body:getYScroll() or 0
        bounds(body,14,bodyY(),width-28,viewportHeight())
        form()
        if body.setYScroll then
            for _,box in pairs(w.boxes) do
                if box.isFocused and box:isFocused() then
                    scroll=math.max(-box.y,math.min(scroll,body.height-box.height-box.y))
                    break
                end
            end
            body:setYScroll(math.floor(scroll/rh+.5)*rh)
        end
        if w.mini then w:setMini(true) end
        if w.picker then w.picker:resize() end
        if w.presetDialog then w.presetDialog:resize() end
    end
    local drawWindow=w.prerender
    function w:prerender()
        if mapW~=ui.width or mapH~=ui.height or paused~=Layout.pauseVisible()
            or theme~=Theme.revision() or fh~=Layout.getFontHeight(UIFont.Small) then resize() end
        if self.pickerShown~=(self.picker~=nil) then self.pickerShown=self.picker~=nil;chrome() end
        drawWindow(self)
    end
    function w:render()
        self:checkDrag()
        if self.picker or self.presetDialog then return end
        if not batch and (self.mini or not compact()) then
            local obj=self.preview and self.preview.item or self.original
            local pos=obj.points and obj.points[1] or obj
            local a,b=pos.x or pos.cx or pos.x1,pos.y or pos.cy or pos.y1
            local col=Theme.current().colors.fgSecondary
            local caption=string.format("(%.2f, %.2f)  ",a,b)..tr(self.mapDrag and "Moving" or "MapDrag")
            if self.lastCaption~=caption or self.captionWidth~=width then
                self.shortCaption=Layout.truncateText(UIFont.Small,caption,width-28)
                self.lastCaption,self.captionWidth=caption,width
            end
            self:drawText(self.shortCaption,14,rh+2,col.r,col.g,col.b,1,UIFont.Small)
            if self.mini then return end
        end
        if self.rowText and not self.sliding and self.rowText~=raw(self.boxes.text)
            and not Rows.refresh(self,raw(self.boxes.text),tr) then
            if not self.rowOpen then self:reflow()
            elseif self.draft and self:saveRows() then
                self.rowReload=true;self:reflow();self.rowReload=nil
            end
        end
        if self.draft and self.boxes.text and not self.mapDrag then
            local text=raw(self.boxes.text)
            if self.lastText~=text then self.lastText=text;self:previewColors({}) end
        end
        if self.confirm then
            for k,v in pairs(self.confirm.values) do
                local cur=k:sub(1,7)=="choice_" and self.choices[k:sub(8)] or (self.boxes[k] and raw(self.boxes[k]))
                if cur~=v then self.confirm=nil;self.status=nil;break end
            end
        end
        local palette=Theme.current().colors
        local col=self.status and palette.danger or palette.fgSecondary
        self.fontHint=fontHint(self)
        if self.tab=="Effects" then self:refreshItalic() end
        Layout.footer(self,self.status or (self.tab=="Effects" and self.italicHint) or self.fontHint or tr(self.ids and "BatchHint" or (self.live and "LiveHint" or "Hint")),14,height-rh*(1+footerRows),
            width-28,rh*footerRows-5,footerRows,col.r,col.g,col.b)
    end
    function w:onMouseWheel(d) return self.picker~=nil or self.presetDialog~=nil or self.body:onMouseWheel(d) end
    form()
    w.formReady=true
    if w.bringToTop then w:bringToTop() end
    if w.draft and w.boxes.x then w:previewColors({}) end
    if w.boxes.text then w.boxes.text:focus() end
    return true,w
end

-- Pack edits use stable draft entries. Never retain a native symbol handle.
local function packText(key) return uiText("UI_CML_Pack_Inspector_"..key) end

function Props.flushPack(ui)
    local w=ui and ui._cmlPackProps
    if not w then return true end
    return w:flush()
end

function Props.closePack(ui)
    local w=ui and ui._cmlPackProps
    if not w then return end
    ui._cmlPackProps=nil
    if w.picker then w.picker:closePanel() end
    Frame.dispose(w,"close")
    Layout.dismissButtonHints(w.buttons)
    for _,box in pairs(w.boxes) do box:unfocus() end
    w:setVisible(false)
    ui:removeChild(w)
end

function Props.packIsOpen(ui) return ui~=nil and ui._cmlPackProps~=nil end

function Props.openPack(ui,state,entry,onChange)
    if not ui or not state or not state.canEdit or not entry or not entry.snap or ui._cmlCanvasProps
        or ui._cmlPackCanvas~=state or state.selected~=entry or ui._cmlPackDiffReview or not state:canEdit() then return false end
    local previous=ui._cmlPackProps
    if previous then
        if previous.entry==entry and previous.state==state then previous:sync();return true,previous end
        Props.closePack(ui)
    end
    if not ISPanel then require("ISUI/ISPanel") end
    if not ISButton then require("ISUI/ISButton") end
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    local Palette=require("CML_Palette")
    local font=UIFont.Small
    local isText=entry.snap.kind=="text"
    local content=isText and "text" or "symbolId"
    local w=ISPanel:new(0,0,360,320)
    w:initialise()
    w.map,w.state,w.entry,w.boxes,w.buttons=ui,state,entry,{},{}
    w.background,w.border=false,false
    local function current()
        return ui._cmlPackProps==w and ui._cmlPackCanvas==state and state.selected==entry
    end
    local function ready()
        return current() and not ui._cmlPackDiffReview and not w.picker and not state.drag and state:canEdit()
    end
    local function color()
        local s=entry.snap
        return {r=s.r or 0,g=s.g or 0,b=s.b or 0,a=s.a or 1}
    end
    local function report(key)
        w.issue=key and uiText(key) or tr("Invalid")
        return false,key
    end
    local function caption(b,title)
        local short=Layout.truncateText(font,title,b.width-12)
        b:setTitle(short)
        Layout.captionHint(b,short,title)
    end
    function w:sync(force)
        if not current() then return end
        local s=entry.snap
        local gone=entry.deleted==true
        if not force and self.revision==entry.revision and self.gone==gone and self.x0==s.x and self.y0==s.y then return end
        self.revision,self.gone,self.x0,self.y0=entry.revision,gone,s.x,s.y
        self.issue=nil
        for key,box in pairs(self.boxes) do
            local value=key=="rgba" and hex(color()) or formatField(key,s[key])
            if raw(box)~=value then box:setText(value) end
            box.initial=raw(box)
            if box.setEditable then box:setEditable(not gone) end
            if gone then box:unfocus() end
        end
        for key,b in pairs(self.buttons) do
            if b.setEnable then b:setEnable(key=="delete" or not gone) end
        end
        caption(self.buttons.delete,gone and packText("Restore") or tr("Delete"))
        caption(self.buttons.view,packText(s.matchPerspective and "Ground" or "Front"))
        Controls.paint(self.buttons.delete,gone and "flat" or "danger")
    end
    local function apply(patch)
        if not current() or ui._cmlPackDiffReview or entry.deleted or state.drag or not state:canEdit()
            or w.revision~=entry.revision then return false end
        local ok,reason=state:edit(entry,patch)
        if not ok then return report(reason) end
        w:sync(true)
        if onChange then onChange() end
        return true
    end
    function w:flush()
        if not ready() then return false end
        if self.revision~=entry.revision or self.gone~=(entry.deleted==true) then self:sync();return false end
        if self.gone then return true end
        local patch,changed={},false
        for key,box in pairs(self.boxes) do
            local value=raw(box)
            if value~=box.initial then
                changed=true
                if key==content then
                    if not value:find("%S") then return report() end
                    patch[key]=value
                elseif key=="rgba" then
                    local c=parseColor(value,color())
                    if not c then return report() end
                    patch.r,patch.g,patch.b,patch.a=c.r,c.g,c.b,c.a
                else
                    local n=tonumber(value)
                    if not n or n~=n or math.abs(n)>1000000 or (key=="scale" and (n<=0 or n>50))
                        or (key=="rotation" and math.abs(n)>360) then return report() end
                    patch[key]=n
                end
            end
        end
        if not changed then self.issue=nil;return true end
        if self.flushing then return false end
        self.flushing=true
        local ok,reason=apply(patch)
        self.flushing=nil
        return ok,reason
    end
    local function field(key)
        local b=ISTextEntryBox:new("",0,0,120,24)
        b:initialise();b:instantiate();w:addChild(b);w.boxes[key]=b
        function b:onCommandEntered()
            if ready() and w:flush() then self:unfocus() end
        end
        function b:onOtherKey(k)
            if ready() and k==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
                self:setText(self.initial);self:unfocus();w.issue=nil
            end
        end
    end
    local function action(key,title,fn,role)
        local b=ISButton:new(0,0,100,24,title,w,function()
            if ready() and w:flush() and ready() and (not entry.deleted or key=="delete") then fn() end
        end)
        b:initialise();Controls.paint(b,role or "flat")
        b.fullTitle=title;w:addChild(b);w.buttons[key]=b
    end
    for _,key in ipairs({content,"rgba","scale","rotation","x","y"}) do field(key) end
    if not isText then action("icons",packText("Icons"),function() state:openIcons(entry) end) end
    action("view","",function() apply({matchPerspective=not entry.snap.matchPerspective}) end)
    action("palette",packText("Color"),function()
        local revision=entry.revision
        w.picker=Palette.open(ui,{color=color(),onApply=function(c)
            if not current() or not w.picker or entry.revision~=revision then return false end
            return apply({r=c.r,g=c.g,b=c.b,a=c.a})
        end,onClose=function(p) if w.picker==p then w.picker=nil end end})
    end)
    action("delete","",function()
        if entry.deleted then state:restoreSelected() else state:deleteSelected() end
        w:sync(true)
    end)
    action("apply",tr("Apply"),function() for _,box in pairs(w.boxes) do box:unfocus() end end,"primary")
    local function top()
        local bar=ui._cmlPackCanvasToolbar
        return bar and ((bar.getBottom and bar:getBottom() or bar.y+bar.height)+6) or 8
    end
    local function layout()
        local fh=Layout.getFontHeight(font)
        local row=math.max(fh+10,Theme.density().controlHeight+4)
        local width=math.min(ui.width-16,math.max(360,math.min(488,fh*21)))
        local low=top()
        local room=ui.height-low-8
        local note=uiText("UI_CML_Pack_UnsupportedReason")
        local help=Layout.hudLines(w,"help",note,width-24)
        local height=math.min(room,row*7+help.height+22)
        row=math.min(row,math.floor((height-16-fh)/7))
        w.row,w.fh,w.low,w.mapW,w.mapH,w.theme=row,fh,low,ui.width,ui.height,Theme.revision()
        w:setWidth(width);w:setHeight(height)
        w:setX(w.moved and math.min(w.x,ui.width-width) or ui.width-width-10)
        w:setY(w.moved and math.max(low,math.min(w.y,ui.height-height)) or low)
        local gap,left=8,12
        local inner=width-left*2
        local half=math.floor((inner-gap)/2)
        local right=left+half+gap
        local function at(b,x,n,size)
            bounds(b,x,n*row+5,size,row-4)
            if b.fullTitle then caption(b,b.fullTitle) end
        end
        w.labels={}
        local function labeled(key,label,x,n,span)
            local text=packText(label)
            local size=math.min(math.floor(span*.5),Layout.measureTextWidth(font,text)+8)
            w.labels[#w.labels+1]={text=Layout.truncateText(font,text,size-5),x=x,y=n*row+3+math.floor((row-fh)/2)}
            at(w.boxes[key],x+size,n,span-size)
        end
        labeled(content,isText and "Body" or "Icon",left,1,isText and inner or inner-100)
        if not isText then at(w.buttons.icons,width-left-92,1,92) end
        labeled("rgba","RGBA",left,2,inner-112-row)
        at(w.buttons.palette,width-left-104,2,104)
        labeled("scale","Scale",left,3,half)
        labeled("rotation","Rotation",right,3,half)
        labeled("x","X",left,4,half)
        labeled("y","Y",right,4,half)
        at(w.buttons.view,left,5,inner)
        bounds(w.buttons.delete,left,height-row-6,half,row-4)
        bounds(w.buttons.apply,right,height-row-6,half,row-4)
        caption(w.buttons.apply,tr("Apply"))
        local pending={}
        if w.revision==entry.revision and not entry.deleted then
            for k,b in pairs(w.boxes) do
                if b.initial and raw(b)~=b.initial then pending[k]=raw(b) end
            end
        end
        w:sync(true)
        for k,v in pairs(pending) do w.boxes[k]:setText(v) end
    end
    ui._cmlPackProps=w
    layout()
    function w:render()
        self:checkDrag()
        local c=Theme.current().colors
        local ink=c.fgSecondary
        for _,l in ipairs(self.labels) do self:drawText(l.text,l.x,l.y,ink.r,ink.g,ink.b,1,font) end
        if self.drawRect and self.drawRectBorder then
            local swatch=color()
            local x,y,size=self.buttons.palette.x-self.row,2*self.row+7,self.row-8
            self:drawRect(x,y,size,size,swatch.a,swatch.r,swatch.g,swatch.b)
            self:drawRectBorder(x,y,size,size,.8,ink.r,ink.g,ink.b)
        end
        local fg=self.issue and c.danger or ink
        local y=6*self.row+5
        local h=self.height-self.row-8-y
        Layout.footer(self,self.issue or (self.gone and packText("Deleted") or self.help.text),12,y,self.width-24,h,
            math.max(1,math.floor(h/(self.fh+2))),fg.r,fg.g,fg.b)
    end
    Controls.window(w,{popup=true,key="pack.inspector",placement="free",space="map",session=ui,
        headerHeight=function() return w.row end,getTitle=function() return packText("Title") end,
        onClose=function() if ready() and w:flush() then Props.closePack(ui) end end})
    ui:addChild(w)
    Layout.dragMapPanel(w,ui,function() return w.row end,ready)
    local pre=w.prerender
    function w:prerender()
        if ui._cmlPackProps~=self then return end
        if not current() then Props.closePack(ui);return end
        if self.mapW~=ui.width or self.mapH~=ui.height or self.low~=top() or self.fh~=Layout.getFontHeight(font)
            or self.theme~=Theme.revision() then layout() end
        if self.y<self.low then self:setY(self.low) end
        self:sync()
        pre(self)
    end
    if w.bringToTop then w:bringToTop() end
    return true,w
end
return Props
