local uiText=require("CML_GlyphFallback").translate
local Visibility = require("CML_MapVisibility")
local Layout=require("CML_TextLayout")
-- Transient workbench editor. Changes return to the form only on Apply.
-- A detached modern overlay or a tracker-owned fallback, never a player's note.
local Style=require("CML_Style")
local Palette=require("CML_Palette")
local Templates=require("CML_AuthorTemplates")
local Pan=require("CML_MapPan")
local Controls=require("CML_StyleControls")
local Sample=require("CML_LiveSample")
local Renderer=require("CML_LabelRenderer")
local Registry=require("CML_Registry")
local Engine=require("CML_Engine")
local Mine=require("CML_MyLabels")
local MapIndex=require("CML_MapIndex")
local Options=require("CML_Options")
local Theme=require("CML_Theme")
local ThemeControls=require("CML_ThemeControls")
local Assets=require("CML_ThemeAssets")
local Workbench=require("CML_WorkbenchUI")
local Author={fields={"rotation","anchorX","anchorY","minZoom","maxZoom","r","g","b","a"}}
local allowed={}
for _,key in ipairs(Author.fields) do allowed[key]=true end
local Panel
local function tr(k) return uiText("UI_CML_AStyle_"..k) end
local function round(n) return math.floor(n+0.5) end

function Author.validate(label,patch)
    if patch==nil then return true end
    if type(patch)~="table" then return false end
    if not Style.any(patch) then return true end
    for key in pairs(patch) do if not allowed[key] then return false end end
    if (patch.minZoom==nil)~=(patch.maxZoom==nil) then return false end
    if not Style.new({Style.defaults}):stage(patch) then return false end
    if patch.minZoom and not Templates.valid(label.type,patch.minZoom,patch.maxZoom) then return false end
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
            if allowed[k] or k=="applyZoom" or k=="matchPerspective"
                or (k=="layerID" and row.type==raw.type) then base[k]=v end
        end
    end
    for k,v in pairs(raw) do base[k]=v end
    base.kind,base.text,base.uid="text",Engine.localDraftName(raw.text),"__author__/"..rec.id.."/"..raw.key
    base.applyZoom,base.matchPerspective=base.applyZoom~=false,base.matchPerspective~=false
    return base
end

-- Only the editor sample uses this layer. Changing symbol bounds alone
-- cannot override the fade stops of the original map text layer.
local Layers=require("CML_ConstantLayers")
local previewId="cml-author-preview"
local function detach(w)
    w.map._cmlLabelPreviewFrame=nil
    Layers.prune(w.previewLayers)
end

local function attach(w,source)
    w.previewLayers=w.previewLayers or {}
    return Layers.create(w.map.mapAPI:getStyleAPI(),source,previewId,w.previewLayers)
end

local function hasInk(t)
    return t and (t.r~=nil or t.g~=nil or t.b~=nil or t.a~=nil)
end
local function updateInheritance(w)
    w.customInk=w.explicitInk or hasInk(w.model.changes[1]) or hasInk(w.model.pending) or false
    w.inheritColor=w.followMap and not w.customInk
end
local function previewSource(w,s)
    if w.rec.scope~="mine" then return w.rec.scope=="mod" and "mod" or "vanilla" end
    local choice=w.owner.myChoices[w.owner.myMap.selected-1]
    if choice then return choice.modId~="" and "mod" or "vanilla" end
    -- The form is hidden while placing. Its auto-map caption still refers
    -- to the previous coordinates. Resolve only on a move or index change.
    local rev=MapIndex.revision()
    if w.sourceX~=s.x or w.sourceY~=s.y or w.sourceRev~=rev then
        local _,id=Mine.at(s.x,s.y)
        w.sourceX,w.sourceY,w.sourceRev=s.x,s.y,rev
        w.autoSource=id and id~="" and "mod" or "vanilla"
    end
    return w.autoSource
end
local function previewProps(w,mult)
    local s=w.model:current()
    if w.constantLayer then
        s.categoryLayer,s.layerID=s.layerID,w.constantLayer
        if w.always or w.pinned then s.minZoom,s.maxZoom=0,24 end
    end
    s.scale=s.scale*mult
    s.source=previewSource(w,s)
    if w.rec.scope=="vanilla" then
        -- B42 WorldMapTextSymbol.hasCustomColor() tests a > 0. A zero
        -- alpha restores the layer/skin ink on a managed stock place name.
        s.explicitInk=(s.a or 0)>0
        s.inherit=not s.explicitInk
    else
        s.explicitInk,s.inherit=w.customInk,w.inheritColor
    end
    return s
end
local function wantsConstant(w)
    local s=w.model:current()
    return w.always or w.pinned or Templates.extended(w.rec.label.type,s.minZoom,s.maxZoom)
end
local function renderSample(ctx)
    local w=ctx.mapUI and ctx.mapUI._cmlAuthorStyle
    if not w or w.pickOnly then return end
    local s=w.model.base[1]
    w.live,w.map._cmlLabelPreviewFrame=nil,nil
    w.constantLayer=nil
    w.needsLayer=wantsConstant(w)
    if w.needsLayer and ctx.masterOn and w.map.mapAPI.getStyleAPI then
        local ok,ready=pcall(attach,w,s.layerID)
        if ok and ready then w.constantLayer=previewId end
    end
    if not w.constantLayer then detach(w) end
    w.followMap=ctx.colorMode==2 and w.rec.scope~="vanilla"
    updateInheritance(w)
    local mult=w.rec.scope=="vanilla" and 1 or ctx.scaleMultiplier
    if ctx.masterOn and ctx.prepareLabel and not w.nativePreview then
        local props=previewProps(w,mult)
        local record=ctx.prepareLabel(props,s.key,s.text,w.rec.label.text)
        if record and record.scaleGroup then
            record.scaleGroup={}
            w.live={preview={record,englishOnly=true},mult=mult}
            return
        end
    end
    Sample.render(ctx,w,{uid=s.uid,kind="text",packId="__author__",regionId=w.rec.id,symbolId=s.key},
        mult)
end

-- B42 paints its pause caption over ISUI. Prefer a full panel below it.
-- On the largest font, keep the title above the caption and the controls
-- below it. Never hide the game's pause message or recreate the edit box.
local function dimensions(map,fh)
    local width=math.min(map.width-160,math.max(440,fh*20))
    local h=math.max(28,fh+12)
    local y,gap=10,0
    local top,bottom,half=Layout.pauseBand(map,fh)
    if top and width+10>map.width/2-half and y+h*12+20>top then
        local room=map.height-bottom-8
        local fit=math.floor((room-20)/12)
        if fit>=fh+6 then
            y,h=bottom,math.min(h,fit)
        else
            h=math.min(h,math.floor((room-10)/11))
            gap=math.max(0,bottom-y-h-10)
        end
    end
    return width,h*12+20+gap,y,h,2*h+10+gap
end
local function resizePanel(w,fh)
    local width,height,y,h,top=dimensions(w.map,fh)
    if width<340 or h<fh+6 or height+y>w.map.height then return end
    w.mapW,w.mapH,w.paused,w.fh=w.map.width,w.map.height,Layout.pauseVisible(),fh
    w.h,w.top,w.labels,w.zones=h,top,{},{}
    w:setY(y)
    if w.setWidth then w:setWidth(width) else w.width=width end
    if w.setHeight then w:setHeight(height) else w.height=height end
    local box=w.rgbBox
    box:setY(top+5*h)
    if box.setWidth then box:setWidth(math.floor(width*.56)) else box.width=math.floor(width*.56) end
    if box.setHeight then box:setHeight(h-5) else box.height=h-5 end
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
        Workbench.field(box)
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
        updateInheritance(self)
        if self.needsLayer~=wantsConstant(self) then
            self.live,self.map._cmlLabelPreviewFrame=nil,nil
            Engine.markDirty(false)
            return
        end
        if self.live and self.live.preview then
            local props=previewProps(self,self.live.mult)
            self.map._cmlLabelPreviewFrame=nil
            if not Renderer.updatePreview(self.map,self.live.preview[1],props) then
                self.live=nil
                Engine.markDirty(false)
            end
            return
        end
        Sample.change(self,finish)
    end
    function Panel:flush()
        self:blur()
        if self.tab=="Color" and self.rgbBox:getText()~=self.initial then
            local rgb=Palette.parse(self.rgbBox:getText())
            if not rgb or not self.model:commit(rgb) then self.status=tr("Invalid"); return false end
            self:changed(true)
        end
        return true
    end
    function Panel:setAlways(value)
        if self.always==value then return end
        self.always=value
        self.live,self.map._cmlLabelPreviewFrame=nil,nil
        Engine.markDirty(false)
    end
    function Panel:useValue(k,s)
        local actual=self.map.mapAPI:getZoomF()
        if actual<self.zoomLo or actual>self.zoomHi then return end
        -- Round outwards so the sampled camera remains inside both edges.
        local z=k=="minZoom" and math.floor(actual*100)/100 or math.ceil(actual*100)/100
        z=math.min(self.zoomHi,math.max(self.zoomLo,z))
        if Templates.valid(self.rec.label.type,k=="minZoom" and z or s.minZoom,
                k=="maxZoom" and z or s.maxZoom) then return z end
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
            local base=self.model.base[1]
            local untouched=owner.preferencesOnly and s.minZoom==base.minZoom and s.maxZoom==base.maxZoom
            if not untouched and not Templates.valid(self.rec.label.type,s.minZoom,s.maxZoom) then
                self.status=tr("Outside")
                return
            end
            local patch=owner.stylePatch or {}
            for k,v in pairs(self.model.changes[1] or {}) do
                if allowed[k] then patch[k]=v end
            end
            if patch.minZoom or patch.maxZoom then patch.minZoom,patch.maxZoom=s.minZoom,s.maxZoom end
            owner.stylePatch=patch
            if patch.r or patch.g or patch.b then Palette.remember(s) end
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
        detach(self)
    end
    function Panel:action(k,arg)
        if self.gesture or self.drag or self.middlePan then return end
        if k=="Cancel" then self:finish(false); return end
        if k=="Undo" then self:blur(); self.model:undo(); self:changed(true); return end
        if not self:flush() then return end
        if k=="Inherit" and self.rec.scope=="vanilla" then
            if self.model:commit({a=0}) then self:changed(true) end
        elseif k=="Palette" then
            if self.model:commit(Style.parseRGB(arg)) then self:changed(true) end
        elseif k=="Apply" then self:finish(true)
        elseif k=="Tab" then
            self.tab,self.zones=arg,{}
            self:setAlways(arg~="Range")
            self:bind()
        elseif k=="Preview" then
            self:setAlways(not self.always)
        elseif k=="ResetRange" then
            local lo,hi=Templates.bounds(self.rec.label.type)
            self.model:commit({minZoom=lo,maxZoom=hi})
            self:changed(true)
        elseif k=="Move" then
            self.placing=not self.placing
            if self.placing then self:setAlways(true) end
        elseif k=="Jump" then self:jump()
        elseif k=="Anchor" then
            self.model:commit({anchorX=(arg%3)/2,anchorY=math.floor(arg/3)/2})
            self:changed(true)
        elseif k=="UseZoom" then
            local v=self:useValue(arg,self.model:current())
            if not v then self.status=tr("Outside")
            elseif self.model:commit({[arg]=v}) then self:changed(true) end
        end
    end
    function Panel:label(x,y,w,t,ink)
        self.slot=self.slot+1
        local cached=self.labels[self.slot]
        if not cached or cached.t~=t or cached.w~=w then
            cached={t=t,w=w,fit=self.fit(UIFont.Small,t,w-8)}
            self.labels[self.slot]=cached
        end
        Layout.hint(self,x,y,w,self.h-5,cached.fit,t)
        Workbench.text(self,cached.fit,x+4,y+math.max(0,math.floor((self.h-5-self.fh)/2)),ink or Theme.current().colors.fgPrimary)
    end
    function Panel:button(x,y,w,t,k,arg,on)
        local h=self.h-5
        local hover=self.mx and self.mx>=x and self.mx<x+w and self.my>=y and self.my<y+h
        local c=Theme.current().colors
        local primary=k=="Apply"
        local bg=primary and c.primaryBtnBg or ((hover or on) and c.content4 or c.content3)
        local ink=primary and c.primaryBtnFg or (not k and c.fgMuted or (on and c.accent or c.fgPrimary))
        if Theme.isClassic() then
            Workbench.rect(self,x,y,w,h,bg)
            local edge=hover and c.accent or c.borderStrong
            self:drawRectBorder(x,y,w,h,edge.a,edge.r,edge.g,edge.b)
        elseif primary or hover or on or k~="Cancel" then
            Assets.drawNinePatch(self,"media/ui/cml/widgets/btn_round_b42_9patch.png",x,y,w,h,bg,{fallbackColor=bg})
        end
        self:label(x,y,w,t,ink)
        if k then Controls.zone(self,x,y,w,h,k,arg) end
    end
    function Panel:render()
        self.zones,self.slot={},0
        local s=self.model:current()
        local x,y,w,h=12,self.top,self.width-24,self.h
        local bw=math.floor((w-12)/3)
        self:label(x,10,w,Templates.name(self.rec.label.type).."  /  "..Registry.singleLine(s.text).."   ("..s.x..", "..s.y..")")
        for i,k in ipairs({"Color","Size","Range"}) do
            self:button(x+(i-1)*(bw+6),y-h,bw,tr(k),"Tab",k,self.tab==k)
        end
        if self.tab=="Color" then
            Controls.palette(self,x,y,w,h*2-5)
            Controls.slider(self,x,y+h*2,w*.46,h,"hue",self.hue)
            self:label(x+w*.47,y+h*2,w*.22,round(s.a*100).."%")
            Controls.slider(self,x+w*.69,y+h*2,w*.31,h,"a",s.a)
            Palette.row(self,x,y+h*3,w,h,"common",s)
            Palette.row(self,x,y+h*4,w,h,"recent",s)
            if self.rec.scope=="vanilla" then
                self:drawRect(x+w*.58,y+h*5,w*.08,h-5,1,s.r,s.g,s.b)
                self:button(x+w*.67,y+h*5,w*.33,uiText("UI_CML_Palette_Inherit"),"Inherit",nil,s.a==0)
            else self:drawRect(x+w*.62,y+h*5,w*.38,h-5,1,s.r,s.g,s.b) end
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
                local enabled=self:useValue(k,s)
                self:button(x+w*0.6,row,w*0.4,tr("UseZoom"),enabled and "UseZoom",k)
                local u=(s[k]-self.zoomLo)/math.max(0.001,self.zoomHi-self.zoomLo)
                Controls.slider(self,x,row+h,w,h,k,math.min(1,math.max(0,u)))
            end
            self:label(x,y+4*h,w,tr("Zoom").." "..round(self.map.mapAPI:getZoomF()*100)/100)
            self:label(x,y+5*h,w*0.6,tr("Bounds").."  "..round(self.zoomLo*100)/100 .." - "..round(self.zoomHi*100)/100)
            self:button(x+w*0.6,y+5*h,w*0.4,tr("Reset"),"ResetRange")
            local lo,hi=Templates.bounds(self.rec.label.type)
            self:label(x,y+6*h,w,tr("RangeHint").."  "..lo.." - "..hi)
        end
        if self.tab=="Color" then
            local info=self.rec.scope=="vanilla" and (self.owner.preferencesOnly and "NativePersonal" or "Native")
                or (Options.getColorMode()==2 and "Layer" or "Hint")
            self:label(x,y+6*h,w,tr(info))
        end
        self:button(x,y+7*h,bw,tr("Jump"),"Jump")
        self:button(x+bw+6,y+7*h,bw,tr(self.placing and "Drag" or "Move"),"Move",nil,self.placing)
        local fixed=self.pinned
        local mode=fixed and "Pinned" or (self.always and "Always" or "Actual")
        self:button(x+2*(bw+6),y+7*h,bw,tr(mode),not fixed and "Preview",nil,fixed or self.always)
        local z=self.map.mapAPI:getZoomF()
        local hint=self.status or (not self.live and tr("Pending")) or
            (self.needsLayer and not self.constantLayer and tr("Unavailable")) or
            (fixed and tr("PinnedHint")) or
            (not self.always and z<s.minZoom and tr("Hidden")) or
            (not self.always and z>s.maxZoom and tr("TooClose")) or tr("PanHint")
        self:label(x,y+8*h,w,hint)
        for i,k in ipairs({"Undo","Apply","Cancel"}) do
            self:button(x+(i-1)*(bw+6),y+9*h,bw,tr(k),k,nil,k=="Apply")
        end
        Layout.showHint(self)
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
    local width,height,y,h,top=dimensions(ui,fh)
    if width<340 or h<fh+6 or height+y>ui.height then return false,tr("Screen") end
    local cls=build()
    local w=ISPanel.new(cls,10,y,width,height)
    ThemeControls.window(w)
    local paint=w.prerender
    function w:prerender()
        if not self.gesture and not self.drag then
            local pixels=Layout.getFontHeight(UIFont.Small)
            if ui.width~=self.mapW or ui.height~=self.mapH or Layout.pauseVisible()~=self.paused or pixels~=self.fh then
                resizePanel(self,pixels)
                self.zoomLo,self.zoomHi=Templates.mapBounds(ui.mapAPI)
            end
        end
        paint(self)
    end
    w.owner,w.map,w.rec=owner,ui,rec
    w.explicitInk=rec.explicitInk
    if w.explicitInk==nil then w.explicitInk=hasInk(rec.label) or hasInk(owner.boundRow and owner.boundRow.rawLabel) end
    w.pinned=owner.boundRow and require("CML_Visibility").get(rec.scope,rec.id,rec.label.key)
    w.source=owner.boundRow and owner.boundRow.rawLabel
    w.model,w.fit,w.tab=Style.new({symbol}),fit,"Color"
    w.always=true
    w.zoomLo,w.zoomHi=Templates.mapBounds(ui.mapAPI)
    w.h,w.top,w.labels=h,top,{}
    w.mapW,w.mapH,w.paused,w.fh=ui.width,ui.height,Layout.pauseVisible(),fh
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
    Pan.reset(w)
    ui._cmlAuthorStyle=w
    owner:setVisible(false)
    w:jump()
    Engine.markDirty(false)
    return true
end

local function mouse(w,phase,x,y)
    if w.pickOnly then return w:mouse(phase,x,y) end
    if w.gesture or w.middlePan then return true end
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
        if ui._cmlAuthorStyle and not Visibility.editorPaused(ui,ui._cmlAuthorStyle) then return mouse(ui._cmlAuthorStyle,phase,x,y) end
        return orig(ui,x,y,...)
    end
end

function Author.install(cls)
    if cls._cmlAuthorInstalled then return end
    cls._cmlAuthorInstalled=true
    Engine.registerSyncProvider("core_author_sample",{render=renderSample,resetSession=function()
        local w=ISWorldMap_instance and ISWorldMap_instance._cmlAuthorStyle
        if w and w.pickOnly then
            w:finish(false,true)
            if w.owner then w.owner:close() end
            if w.onInspect and w.map._cmlCoverage then w.map._cmlCoverage:close() end
        elseif w then
            detach(w)
            w.live,w.middlePan,w.drag=nil,nil,nil
            w.map._cmlAuthorStyle=nil
            if w.setCapture then w:setCapture(false) end
            w:blur()
            w:removeFromUIManager()
            w.owner:close()
        end
    end})
    hook(cls,"onMouseDown","down")
    hook(cls,"onMouseMove","move")
    hook(cls,"onMouseUp","up")
    hook(cls,"onMouseUpOutside","outside")
    hook(cls,"onRightMouseDown","block")
    local wheel=cls.onMouseWheel
    if wheel then
        function cls:onMouseWheel(delta,...)
            local w=self._cmlAuthorStyle
            if w and not Visibility.editorPaused(self,w) and (w.drag or w.gesture or w.middlePan or (w.isMouseOver and w:isMouseOver())) then return true end
            return wheel(self,delta,...)
        end
    end
    local render=cls.render
    if render then
        function cls:render(...)
            local result=render(self,...)
            local w=self._cmlAuthorStyle
            if w and not Visibility.editorPaused(self,w) then
                Pan.update(self,w,w.drag or w.gesture,Pan.overPanel)
                if w.pickOnly then w:draw();return result end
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
