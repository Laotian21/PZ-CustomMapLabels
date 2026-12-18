-- Transient workbench editor. Changes return to the form only on Apply.
-- The sample is a tracker-owned symbol, never the player's or a native one.
local Style=require("CML_Style")
local Controls=require("CML_StyleControls")
local Sample=require("CML_LiveSample")
local Registry=require("CML_Registry")
local Engine=require("CML_Engine")
local Options=require("CML_Options")
local Author={fields={"rotation","anchorX","anchorY","minZoom","maxZoom","r","g","b","a"}}
local allowed={}
for _,key in ipairs(Author.fields) do allowed[key]=true end
local Panel
local function tr(k) return getText("UI_CML_AStyle_"..k) end
local function round(n) return math.floor(n+0.5) end

function Author.validate(label,patch)
    if patch==nil then return true end
    if type(patch)~="table" then return false end
    if not Style.any(patch) then return true end
    for key in pairs(patch) do if not allowed[key] then return false end end
    if (patch.minZoom==nil)~=(patch.maxZoom==nil) then return false end
    if not Style.new({Style.defaults}):stage(patch) then return false end
    for key,v in pairs(patch) do label[key]=v end
    return true
end

local function baseSymbol(rec,row)
    local raw=rec.label
    local base=Registry.buildLabelProps(raw)
    local native=rec.scope=="vanilla"
    local original=native and Engine.activeSites[rec.id]
    if native and not original then return end
    if original then
        for k,v in pairs(original) do base[k]=v end
    end
    if row and row.rawLabel then
        for k,v in pairs(row.rawLabel) do
            if allowed[k] or k=="applyZoom" or k=="matchPerspective" or k=="layerID" then base[k]=v end
        end
    end
    for k,v in pairs(raw) do base[k]=v end
    base.kind,base.text,base.uid="text",Engine.localDraftName(raw.text),"__author__/"..rec.id.."/"..raw.key
    base.applyZoom,base.matchPerspective=base.applyZoom~=false,base.matchPerspective~=false
    return base
end

local function renderSample(ctx)
    local w=ctx.mapUI and ctx.mapUI._cmlAuthorStyle
    if not w then return end
    local s=w.model.base[1]
    Sample.render(ctx,w,{uid=s.uid,kind="text",packId="__author__",regionId=w.rec.id,symbolId=s.key},
        w.rec.scope=="vanilla" and 1 or ctx.scaleMultiplier)
end

local function build()
    if Panel then return Panel end
    Panel=ISPanel:derive("CML_AuthorStylePanel")
    function Panel:blur()
        if self.rgbBox then self.rgbBox:unfocus() end
    end
    function Panel:createChildren()
        Controls.init(self)
        local box=ISTextEntryBox:new("",12,self.top+5*self.h,math.floor(self.width*0.56),self.h-5)
        box:initialise()
        box:instantiate()
        self:addChild(box)
        self.rgbBox=box
        box.onOtherKey=function(_,key)
            if key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
                self.map._cmlAuthorEsc=true
                self.map._cmlDraftEscCloseMs=getTimestampMs and getTimestampMs() or 0
                self:finish(false)
            end
        end
        self:bind()
    end
    function Panel:bind()
        local s=self.model:current()
        if not self.picking then
            local hue,sat,bright=Style.hsb(s)
            if sat>0 or not self.hue then self.hue=hue end
            self.sat,self.bright=sat,bright
        end
        self.initial=Style.hex(s)
        self.rgbBox:setText(self.initial)
        self.rgbBox:setVisible(self.tab=="Color")
        self.status=nil
    end
    function Panel:changed(finish)
        if finish then self:bind() end
        Sample.change(self,finish)
    end
    function Panel:flush()
        self:blur()
        if self.tab=="Color" and self.rgbBox:getText()~=self.initial then
            local rgb=Style.parseRGB(self.rgbBox:getText())
            if not rgb or not self.model:commit(rgb) then self.status=tr("Invalid"); return false end
            self:changed(true)
        end
        return true
    end
    function Panel:jump()
        local api=self.map.mapAPI
        if not api.centerOn then return end
        local s=self.model:current()
        local x,y=s.x,s.y
        if api.getCenterWorldX and api.getCenterWorldY then
            local tx,ty=(self.map.width+self.width+10)/2,self.map.height/2
            x=x+api:getCenterWorldX()-api:uiToWorldX(tx,ty)
            y=y+api:getCenterWorldY()-api:uiToWorldY(tx,ty)
        end
        api:centerOn(x,y)
    end
    function Panel:finish(accept,closing)
        if self.map._cmlAuthorStyle~=self then return end
        if accept and (self.gesture or self.drag or not self:flush()) then return end
        local owner=self.owner
        if accept then
            local s=self.model:current()
            local patch=owner.stylePatch or {}
            for k,v in pairs(self.model.changes[1] or {}) do
                if allowed[k] then patch[k]=v end
            end
            if patch.minZoom or patch.maxZoom then patch.minZoom,patch.maxZoom=s.minZoom,s.maxZoom end
            owner.stylePatch=patch
            owner:writeBox(owner.scaleBox,tostring(s.scale))
            owner:writeBox(owner.xBox,tostring(s.x))
            owner:writeBox(owner.yBox,tostring(s.y))
            owner.statusMsg,owner.statusIsError=tr("Applied"),false
        end
        if self.setCapture then self:setCapture(false) end
        self:blur()
        self.map._cmlAuthorStyle=nil
        self.live,self.gesture,self.drag=nil,nil,nil
        self:setVisible(false)
        self:removeFromUIManager()
        Engine.markDirty(false)
        if not closing then owner:setVisible(true); owner:bringToTop() end
        -- Map close can follow ESC before the next prerender.
        Engine.sync(self.map)
    end
    function Panel:action(k,arg)
        if self.gesture or self.drag then return end
        if k=="Cancel" then self:finish(false); return end
        if k=="Undo" then self:blur(); self.model:undo(); self:changed(true); return end
        if not self:flush() then return end
        if k=="Apply" then self:finish(true)
        elseif k=="Tab" then
            self.tab,self.zones=arg,{}
            self:bind()
        elseif k=="Move" then self.placing=not self.placing
        elseif k=="Jump" then self:jump()
        elseif k=="Anchor" then
            self.model:commit({anchorX=(arg%3)/2,anchorY=math.floor(arg/3)/2})
            self:changed(true)
        elseif k=="UseZoom" then
            local v=math.floor(self.map.mapAPI:getZoomF()*100+0.5)/100
            if self.model:commit({[arg]=v}) then self:changed(true) else self.status=tr("Invalid") end
        end
    end
    function Panel:label(x,y,w,t)
        self.slot=self.slot+1
        local cached=self.labels[self.slot]
        if not cached or cached.t~=t or cached.w~=w then
            cached={t=t,w=w,fit=self.fit(UIFont.Small,t,w-8)}
            self.labels[self.slot]=cached
        end
        self:drawText(cached.fit,x+4,y+4,0.93,0.95,0.97,1,UIFont.Small)
    end
    function Panel:button(x,y,w,t,k,arg,on)
        local h=self.h-5
        local hover=self.mx and self.mx>=x and self.mx<x+w and self.my>=y and self.my<y+h
        self:drawRect(x,y,w,h,1,0.11,on and 0.4 or 0.18,on and 0.37 or 0.21)
        self:drawRectBorder(x,y,w,h,hover and 1 or 0.4,0.65,0.9,0.86)
        self:label(x,y,w,t)
        Controls.zone(self,x,y,w,h,k,arg)
    end
    function Panel:render()
        self.zones,self.slot={},0
        local s=self.model:current()
        local x,y,w,h=12,self.top,self.width-24,self.h
        local bw=math.floor((w-12)/3)
        self:label(x,10,w,Registry.singleLine(s.text).."   ("..s.x..", "..s.y..")")
        for i,k in ipairs({"Color","Size","Range"}) do
            self:button(x+(i-1)*(bw+6),y-h,bw,tr(k),"Tab",k,self.tab==k)
        end
        if self.tab=="Color" then
            Controls.palette(self,x,y,w,h*3-5)
            Controls.slider(self,x,y+h*3,w,h,"hue",self.hue)
            self:label(x,y+h*4,w*0.47,tr("Alpha").." "..round(s.a*100).."%")
            Controls.slider(self,x+w*0.47,y+h*4,w*0.53,h,"a",s.a)
            self:drawRect(x+w*0.62,y+h*5,w*0.38,h-5,1,s.r,s.g,s.b)
        elseif self.tab=="Size" then
            self:label(x,y,w,tr("Scale").."  "..s.scale)
            Controls.slider(self,x,y+h,w,h,"scale",math.sqrt(s.scale/50))
            self:label(x,y+2*h,w,tr("Angle").."  "..s.rotation)
            Controls.slider(self,x,y+3*h,w,h,"rotation",(s.rotation+360)/720)
            self:label(x,y+4*h,w-3*h,tr("Anchor"))
            self:label(x,y+5*h,w-3*h,s.anchorX.." / "..s.anchorY)
            for i=0,8 do
                local hit=s.anchorX==(i%3)/2 and s.anchorY==math.floor(i/3)/2
                self:button(x+w-(3-i%3)*h,y+(4+math.floor(i/3))*h,h-3,hit and "+" or "","Anchor",i,hit)
            end
        else
            for i,k in ipairs({"minZoom","maxZoom"}) do
                local row=y+(i-1)*2*h
                self:label(x,row,w*0.6,tr(k).."  "..s[k])
                self:button(x+w*0.6,row,w*0.4,tr("UseZoom"),"UseZoom",k)
                Controls.slider(self,x,row+h,w,h,k,math.min(1,math.max(0,s[k]/24)))
            end
            self:label(x,y+4*h,w,tr("Zoom").." "..round(self.map.mapAPI:getZoomF()*100)/100)
            self:label(x,y+5*h,w,tr("RangeHint"))
        end
        if self.tab~="Size" then
            local info=self.rec.scope=="vanilla" and "Native" or (Options.getColorMode()==2 and "Layer" or "Hint")
            self:label(x,y+6*h,w,tr(info))
        end
        self:button(x,y+7*h,bw,tr("Jump"),"Jump")
        self:button(x+bw+6,y+7*h,w-bw-6,tr(self.placing and "Drag" or "Move"),"Move",nil,self.placing)
        local z=self.map.mapAPI:getZoomF()
        local hint=self.status or (not self.live and tr("Pending")) or
            ((z<s.minZoom or z>s.maxZoom) and tr("Hidden")) or tr("Local")
        self:label(x,y+8*h,w,hint)
        for i,k in ipairs({"Undo","Apply","Cancel"}) do
            self:button(x+(i-1)*(bw+6),y+9*h,bw,tr(k),k,nil,k=="Apply")
        end
    end
    function Panel:onMouseDown(x,y) return Controls.down(self,x,y) end
    function Panel:onMouseMove()
        self.mx,self.my=self:getMouseX(),self:getMouseY()
        Controls.move(self,self.mx,self.my)
        return true
    end
    function Panel:onMouseMoveOutside()
        if self.gesture then self:onMouseMove() end
        self.mx=nil
    end
    function Panel:onMouseUp()
        self.picking=self.gesture and (self.gesture.key=="sv" or self.gesture.key=="hue")
        Controls.release(self)
        self.picking=nil
        return true
    end
    Panel.onMouseUpOutside=Panel.onMouseUp
    return Panel
end

function Author.open(owner,rec,fh,fit)
    local ui=owner.mapUI
    if not ui or not ui.mapAPI or not ui.mapAPI.getZoomF or ui._cmlAuthorStyle or ui._cmlCoverage then
        return false,tr("Busy")
    end
    if not Options.get("masterSwitch") then return false,tr("Off") end
    if not ISPanel then pcall(require,"ISUI/ISPanel") end
    if not ISPanel or not ISTextEntryBox then return false,tr("Busy") end
    if CustomMapLabels.authorStyleBusy and CustomMapLabels.authorStyleBusy(ui) then return false,tr("Busy") end
    local symbol=baseSymbol(rec,owner.boundRow)
    if not symbol then return false,tr("Invalid") end
    local h=math.max(28,fh+12)
    local width=math.min(ui.width-160,math.max(410,fh*18))
    if width<340 or h*12+40>ui.height then return false,tr("Screen") end
    local cls=build()
    local w=ISPanel.new(cls,10,10,width,h*12+20)
    w.owner,w.map,w.rec=owner,ui,rec
    w.source=owner.boundRow and owner.boundRow.rawLabel
    w.model,w.fit,w.tab=Style.new({symbol}),fit,"Color"
    w.h,w.top,w.labels=h,h*2+10,{}
    if w.backgroundColor then w.backgroundColor.a=0.97 end
    if w.setWantMouseEvents then w:setWantMouseEvents(true) end
    owner:closeOwnedCombo()
    for _,box in ipairs(owner.textBoxes) do box:unfocus() end
    w:initialise()
    w:addToUIManager()
    if w.setAlwaysOnTop then w:setAlwaysOnTop(true) end
    w:bringToTop()
    if ui.symbolsUI and ui.symbolsUI.setCurrentTool then ui.symbolsUI:setCurrentTool(nil) end
    ui.dragging=false
    ui._cmlAuthorStyle=w
    owner:setVisible(false)
    w:jump()
    Engine.markDirty(false)
    return true
end

local function mouse(w,phase,x,y)
    if w.gesture then return true end
    local api=w.map.mapAPI
    local over=w.isMouseOver and w:isMouseOver()
    if phase=="down" then
        if over or not w:flush() then return true end
        local d={place=w.placing,x=api:uiToWorldX(x,y),y=api:uiToWorldY(x,y)}
        if not d.place then
            d.cx,d.cy,d.z=api:getCenterWorldX(),api:getCenterWorldY(),api:getZoomF()
        end
        w.drag=d
    elseif w.drag then
        local d=w.drag
        if phase=="move" then
            x,y=w.map:getMouseX(),w.map:getMouseY()
            if not d.place then
                api:centerOn(d.cx+d.x-api:uiToWorldX(x,y,d.z,d.cx,d.cy),d.cy+d.y-api:uiToWorldY(x,y,d.z,d.cx,d.cy))
            end
        else
            w.drag=nil
            if d.place and phase=="up" and not over then
                local tx,ty=round(api:uiToWorldX(x,y)),round(api:uiToWorldY(x,y))
                if math.abs(tx)>100000 or math.abs(ty)>100000 then w.status=tr("Invalid"); return true end
                w.placing=false
                w.model:commit({x=tx,y=ty})
                w:changed(true)
            end
        end
    end
    return true
end

local function hook(cls,name,phase)
    local orig=cls[name]
    if not orig then return end
    cls[name]=function(ui,x,y,...)
        if ui._cmlAuthorStyle then return mouse(ui._cmlAuthorStyle,phase,x,y) end
        return orig(ui,x,y,...)
    end
end

function Author.install(cls)
    if cls._cmlAuthorInstalled then return end
    cls._cmlAuthorInstalled=true
    Engine.registerSyncProvider("core_author_sample",{render=renderSample})
    hook(cls,"onMouseDown","down")
    hook(cls,"onMouseMove","move")
    hook(cls,"onMouseUp","up")
    hook(cls,"onMouseUpOutside","outside")
    hook(cls,"onRightMouseDown","block")
    local wheel=cls.onMouseWheel
    if wheel then
        function cls:onMouseWheel(delta,...)
            local w=self._cmlAuthorStyle
            if w and (w.drag or w.gesture or (w.isMouseOver and w:isMouseOver())) then return true end
            return wheel(self,delta,...)
        end
    end
    local render=cls.render
    if render then
        function cls:render(...)
            local result=render(self,...)
            local w=self._cmlAuthorStyle
            if w then
                local s=w.model:current()
                local x,y=self.mapAPI:worldToUIX(s.x,s.y),self.mapAPI:worldToUIY(s.x,s.y)
                if w.drag and w.drag.place then x,y=self:getMouseX(),self:getMouseY() end
                self:drawRectBorder(x-8,y-8,16,16,1,0.14,0.27,0.32)
                self:drawRectBorder(x-7,y-7,14,14,1,0.65,1,0.9)
            end
            return result
        end
    end
end

return Author
