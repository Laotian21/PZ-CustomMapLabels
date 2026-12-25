local uiText=require("CML_GlyphFallback").translate
local Visibility = require("CML_MapVisibility")
local Style=require("CML_Style")
local Palette=require("CML_Palette")
local Controls=require("CML_StyleControls")
local Tools=require("CML_PackTools")
local Desk=require("CML_PackDesk")
local Preview=require("CML_StylePreview")
local Engine=require("CML_Engine")
local Options=require("CML_Options")
local Storage=require("CML_Storage")
local Json=require("CML_Json")
local Util=require("CML_Packs_UIUtil")
local Registry=require("CML_Registry")
local Theme=require("CML_Theme")
local ThemeControls=require("CML_ThemeControls")
local Pan=require("CML_MapPan")
local Editor={}
local function dockArea(ui,fh)
    local right,bottom=CustomMapLabels.PackEditor.hudArea(ui)
    local left=10
    local key=ui.keyUI
    if key and key.width and not Visibility.hidden(key) then
        local edge=(key.x or 0)+key.width+8
        if right-edge>=330 then left=edge end
    end
    return left,math.min(right-left,ui.width-160,math.max(440,fh*20)),bottom
end
local Panel
local tabs={"List","Color","Size","Range","Sample"}
local fields={"Color","Alpha","Scale","Angle","Anchor","Range"}
local function tr(k) return uiText("UI_CML_Style_"..k) end
local function message(s)
    if type(s)=="string" and s:sub(1,7)=="UI_CML_" then return uiText(s) end
    return tostring(s or "")
end
local function title(s)
    return Registry.singleLine(s.text or s.symbolId).."  /  "..s.id
end

-- Store at most eight swatches per row. Re-read on each explicit change
-- to preserve preferences from other map windows.
local function palette()
    local raw,err=Storage.palette()
    if not raw and not err then return {stars=Json.array(),recent=Json.array()} end
    local doc=raw and Json.decode(raw,{maxLength=2048,maxDepth=3})
    if Json.getContainerType(doc)~="object" then return nil end
    for _,key in ipairs({"stars","recent"}) do
        local list=doc[key]
        if Json.getContainerType(list)~="array" or #list>8 then return nil end
        for _,v in ipairs(list) do
            if type(v)~="string" or #v~=7 or not Style.parseRGB(v) then return nil end
        end
    end
    return doc
end

local function remember(w,key,color)
    local doc=palette()
    if not doc then return false end
    local hex=Style.hex(color or w.model:current())
    local list=doc[key]
    local found=false
    for i=#list,1,-1 do
        if list[i]==hex then table.remove(list,i); found=true end
    end
    if not found or key=="recent" then table.insert(list,1,hex) end
    if #list>8 then table.remove(list) end
    local text=Json.encode(doc)
    if not text or not Storage.palette(text) or Storage.palette()~=text then return false end
    w.colors=doc
    return true
end

local function build()
    if Panel then return Panel end
    if not ISPanel then require("ISUI/ISPanel") end
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    Panel=ISPanel:derive("CML_StylePanel")

    function Panel:createChildren()
        Controls.init(self)
        self.boxes={}
        for i=1,4 do
            local box=ISTextEntryBox:new("",0,0,self.boxW,self.rh-6)
            box:initialise()
            box:instantiate()
            self:addChild(box)
            box.onCommandEntered=function() self:flush() end
            box.onOtherKey=function(_,key)
                if key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) and self:isVisible() then
                    self.manager.styleEsc=getTimestampMs and getTimestampMs()
                    self:escape()
                end
            end
            self.boxes[i]=box
        end
        self:bind()
    end

    function Panel:blur()
        for _,box in ipairs(self.boxes) do box:unfocus() end
    end

    function Panel:bind()
        self.differences={}
        for _,key in ipairs(fields) do self.differences[key]=self.model:mixed(key) end
        local s=self.model:current()
        local h,sat,b=Style.hsb(s)
        if sat>0 or not self.hue then self.hue=h end
        self.sat,self.bright=sat,b
        for _,box in ipairs(self.boxes) do box:setVisible(false); box.field=nil end
        local function input(i,key,x,row,v)
            local box=self.boxes[i]
            box:setX(x)
            box:setY(self.body+row*self.rh+2)
            box.field=key
            box:setText(tostring(v))
            box.initial=box:getText()
            box:setVisible(true)
        end
        if self.collapsed then return end
        local x=self.width-12-self.boxW
        if self.tab=="Color" then
            input(1,"rgb",12,4,Style.hex(s))
            input(2,"a",x,4,s.a*100)
        elseif self.tab=="Size" then
            input(1,"scale",x,0,s.scale)
            input(2,"rotation",x,1,s.rotation)
            if #self.model.selection==1 then
                input(3,"x",46,2,s.x)
                input(4,"y",x,2,s.y)
            end
        elseif self.tab=="Range" then
            input(1,"minZoom",x,0,s.minZoom)
            input(2,"maxZoom",x,2,s.maxZoom)
        end
    end

    function Panel:changed(finish)
        self.status=nil
        self.arm=nil
        Preview.change(self,finish)
        if finish then
            local hue,sat,bright=self.hue,self.sat,self.bright
            self:bind()
            if self.picking then self.hue,self.sat,self.bright=hue,sat,bright end
        end
    end

    function Panel:apply(p)
        if not p or not self.model:commit(p) then self.status=tr("Invalid"); return false end
        self:changed(true)
        return true
    end

    -- Compare with the displayed initial string; untouched values never
    -- make a round trip through a rounded number or 8-bit colour channel.
    function Panel:flush()
        local patch={}
        for _,box in ipairs(self.boxes) do
            if box.field and box:getText()~=box.initial then
                local k,text=box.field,box:getText()
                if k=="rgb" then
                    local rgb=Palette.parse(text)
                    if not rgb then self.status=tr("BadRGB"); return false end
                    patch.r,patch.g,patch.b=rgb.r,rgb.g,rgb.b
                    if rgb.a then patch.a=rgb.a end
                else
                    local v=tonumber(text)
                    if not v then self.status=tr("Invalid"); return false end
                    if k=="a" then v=v/100 end
                    patch[k]=v
                end
            end
        end
        self:blur()
        return not Style.any(patch) or self:apply(patch)
    end

    function Panel:jump()
        local api=self.map.mapAPI
        local a=self.model:current()
        if not api or not api.centerOn then return end
        local x,y=a.x,a.y
        if api.getCenterWorldX and api.getCenterWorldY and api.uiToWorldX and api.uiToWorldY then
            local tx,ty=(self.width+12+self.map.width)/2,self.map.height/2
            x=x+api:getCenterWorldX()-api:uiToWorldX(tx,ty)
            y=y+api:getCenterWorldY()-api:uiToWorldY(tx,ty)
        end
        api:centerOn(x,y)
    end

    function Panel:select(indices)
        if not self.model:select(indices) then self.status=tr("Empty"); return end
        self:changed(true)
        self:jump()
    end

    function Panel:updateDockLayout()
        local left,width,bottom=dockArea(self.map,self.fh)
        local ox=self.map.getAbsoluteX and self.map:getAbsoluteX() or 0
        local oy=self.map.getAbsoluteY and self.map:getAbsoluteY() or 0
        if self.collapsed then width=math.min(width,self.foldW) end
        local height=self.collapsed and self.rh+12 or self.rh*11+20
        local x,y=ox+left,oy+math.max(8,math.floor((bottom-height)/2))
        if self.x~=x then self:setX(x) end
        if self.y~=y then self:setY(y) end
        if self.height~=height then Util.fitHud(self,height) end
        if self.width~=width then
            if self.setWidth then self:setWidth(width) else self.width=width end
            if not self.collapsed then
                self.boxW=math.floor((width-24)*.34)
                for i,box in ipairs(self.boxes) do
                    if box.setWidth then box:setWidth(self.boxW) else box.width=self.boxW end
                    if box.field and box.field~="rgb" and box.field~="x" then box:setX(width-12-self.boxW) end
                end
            end
        end
    end

    function Panel:fold(value)
        self:blur()
        self.collapsed=value
        self.zones={}
        self:updateDockLayout()
        for _,box in ipairs(self.boxes) do box:setVisible(not value and box.field~=nil) end
    end

    function Panel:escape()
        self.heldZone=nil
        if self.gesture then
            self.gesture,self.model.pending=nil,nil
            if self.setCapture then self:setCapture(false) end
            self:changed(true)
        elseif self.drag or self.middlePan or self.arm or self.sampling then
            self.drag,self.middlePan,self.arm,self.sampling=nil,nil,nil,false
        elseif self.collapsed then self:fold(false)
        else self:close() end
    end

    function Panel:close()
        if self.map._cmlStyle~=self then return end
        if self.setCapture then self:setCapture(false) end
        self:blur()
        self.heldZone,self.zones=nil,{}
        self.map._cmlStyle=nil
        self.live=nil
        self:setVisible(false)
        self:removeFromUIManager()
        self.manager:setVisible(true)
        self.manager:bringToTop()
        Engine.markDirty(false)
    end

    function Panel:saved()
        local m=self.model
        for i=1,#m.base do
            local idx=(m.focus+i-2)%#m.base+1
            local p=m.changes[idx]
            if p and (p.r or p.g or p.b) then
                local color=m:sample(idx,{Color=true})
                Palette.remember(color)
                if not remember(self,"recent",color) then self.manager.styleColorError=true end
                break
            end
        end
        self:close()
    end

    function Panel:action(action,k)
        self.heldZone=nil
        local m=self.model
        if self.drag or self.gesture or self.manager.previewModal then return end
        if action=="Expand" then self:fold(false); return end
        if self.collapsed then return end
        if action=="Collapse" then self:fold(true); return end
        if action=="Cancel" then self:close(); return end
        if action=="Undo" then self:blur(); m:undo(); self:changed(true); return end
        if not self:flush() then return end
        self.status=nil
        if action=="Tab" then self.zones={}; self.tab=k; self.arm,self.sampling=nil,false; self:bind()
        elseif action=="Jump" then self:jump()
        elseif action=="Pick" then
            if self.sampling then
                self.sample=m:sample(k,{Color=true,Alpha=true,Scale=true,Angle=true,Anchor=true,Range=true})
                self.sampleName=title(m.base[k])
                self.tab,self.sampling="Sample",false
                self:bind()
            elseif self.multiple then
                local selected={k}
                local found=false
                for _,i in ipairs(m.selection) do
                    if i==k then found=true else selected[#selected+1]=i end
                end
                if found then table.remove(selected,1) end
                self:select(selected)
            else self:select({k}) end
        elseif action=="Multi" then self.multiple=not self.multiple
        elseif action=="All" then
            local list={}
            for i=1,#m.base do list[i]=i end
            self:select(list)
        elseif action=="Box" or action=="Move" then
            self.arm=self.arm~=action and action or nil
        elseif action=="Page" then self.zones={}; self.page=k
        elseif action=="Anchor" then self:apply({anchorX=(k%3)/2,anchorY=math.floor(k/3)/2})
        elseif action=="Current" then self:apply({[k]=self.map.mapAPI:getZoomF()})
        elseif action=="Star" then
            if not remember(self,"stars") then self.status=tr("PaletteError") end
        elseif action=="Swatch" or action=="Palette" then self:apply(Style.parseRGB(k))
        elseif action=="Sample" then self.tab,self.sampling="List",true; self:bind()
        elseif action=="Toggle" then self.mask[k]=not self.mask[k]
        elseif action=="Default" or action=="Paste" then
            if action=="Paste" and not self.sample then self.status=tr("NeedSample"); return end
            local p=m:sample(nil,self.mask)
            if action=="Paste" then for f in pairs(p) do p[f]=self.sample[f] end end
            self:apply(p)
        elseif action=="Batch" then
            local ok,err=Desk.batch(self)
            if not ok then self.status=message(err) end
        elseif action=="Save" then
            local preview,err=Tools.stylePreview(m)
            if not preview then self.status=message(err); return end
            self.manager:previewImport(preview.raw,preview)
            if self.manager.previewModal then self.arm=nil; self:setVisible(false) end
        end
    end
    -- Bound the cache by layout slots. Long multiline labels otherwise
    -- trigger per-character font measurements on every frame.
    function Panel:fit(text,width)
        self.fitIndex=self.fitIndex+1
        local rec=self.fitted[self.fitIndex]
        if not rec or rec.text~=text or rec.width~=width then
            local value=Util.truncateText(UIFont.Small,text,width)
            rec={text=text,width=width,value=value,size=Util.measureTextWidth(UIFont.Small,value)}
            self.fitted[self.fitIndex]=rec
        end
        return rec.value,rec.size
    end

    function Panel:label(x,y,width,text,r,g,b)
        local fg=Theme.current().colors.fgPrimary
        local fitted=self:fit(text,width)
        Util.hint(self,x,y,width,self.rh-5,fitted,text)
        self:drawText(fitted,x,y+(self.rh-self.fh)/2-2,
            r or fg.r,g or fg.g,b or fg.b,1,UIFont.Small)
    end

    function Panel:button(x,y,width,text,action,key,on)
        local h=self.rh-5
        local hot=self.mx and self.mx>=x and self.mx<x+width and self.my>=y and self.my<y+h
        local row=action=="Pick"
        local role=action=="Save" and "primary" or (action=="Cancel" and "light" or "flat")
        local fg=Desk.surface(self,x,y,width,h,role,on,hot,row)
        local s,size=self:fit(text,width-(row and 22 or 8))
        Util.hint(self,x,y,width,h,s,text)
        self:drawText(s,x+(row and 11 or math.floor((width-size)/2)),y+(self.rh-self.fh)/2-2,fg.r,fg.g,fg.b,1,UIFont.Small)
        Controls.zone(self,x,y,width,h,action,key)
    end

    function Panel:drawMarkerList(x,y,w,h)
        local m=self.model
        local selected={}
        for _,i in ipairs(m.selection) do selected[i]=true end
        local pages=math.ceil(#m.base/5)
        local bw=math.floor((w-10)/3)
        if self.sampling then self:label(x,y,w,tr("Choose"))
        else
            self:button(x,y,bw,tr("Multi"),"Multi",nil,self.multiple)
            self:button(x+bw+5,y,bw,tr("Box"),"Box",nil,self.arm=="Box")
            self:button(x+2*bw+10,y,bw,tr("All"),"All")
        end
        for i=1,5 do
            local idx=(self.page-1)*5+i
            local s=m.base[idx]
            if s then
                local line=(m.changes[idx] and "* " or "")..idx.."  "..title(s)
                self:button(x,y+i*h,w,line,"Pick",idx,selected[idx])
            end
        end
        y=y+6*h
        if self.page>1 then self:button(x,y,bw,"<","Page",self.page-1) end
        if self.sampling then self:label(x+bw+12,y,bw,self.page.." / "..pages)
        else self:button(x+bw+6,y,bw,tr("Batch").." "..self.page.."/"..pages,"Batch") end
        if self.page<pages then self:button(x+w-bw,y,bw,">","Page",self.page+1) end
    end

    function Panel:paintColor(x,y,w,h,s)
        Controls.palette(self,x,y,w,2*h-5)
        Controls.slider(self,x,y+2*h,w*.46,h,"hue",self.hue)
        local alpha=math.floor(s.a*100+0.5).."%"
        self:label(x+w*.47,y+2*h,w*.22,alpha)
        Controls.slider(self,x+w*.69,y+2*h,w*.31,h,"a",s.a)
        Palette.row(self,x,y+3*h,w,h,"common",s)
        self:button(x+self.boxW+5,y+4*h,w-2*self.boxW-10,tr("Enter"),"Apply")
        Palette.row(self,x,y+6*h,w,h,"recent",s)
        do
            local cy=y+5*h
            self:button(x,cy,110,tr("Star"),"Star")
            for n,hex in ipairs(self.colors.stars) do
                local col=Style.parseRGB(hex)
                local wid=(w-116)/8
                local left=x+116+(n-1)*wid
                self:drawRect(left,cy,wid-4,h-6,1,col.r,col.g,col.b)
                self:drawRectBorder(left,cy,wid-4,h-6,0.8,1,1,1)
                Controls.zone(self,left,cy,wid-4,h-6,"Swatch",hex)
            end
        end
    end

    function Panel:dimensions(x,y,w,h,s)
        local range=self.tab=="Range"
        local f=range and {"minZoom","maxZoom"} or {"scale","rotation"}
        for i,k in ipairs(f) do
            local yy=y+(i-1)*h*(range and 2 or 1)
            local v=s[k]
            local u=v/24
            if k=="scale" then u=math.sqrt(v/50) elseif k=="rotation" then u=(360+v)/720 end
            self:label(x,yy,95,tr(k))
            Controls.slider(self,x+96,yy,w-104-self.boxW,h,k,u)
            if range then self:button(x,yy+h,w,tr("Current").."  "..tr(k),"Current",k) end
        end
        if range then
            local zoom=self.map.mapAPI:getZoomF()
            self:label(x,y+4*h,w,tr("Range").."  "..string.format("%.2f",zoom).."  /  0 - 24")
            self:button(x,y+5*h,w,tr("Apply"),"Apply")
            self:label(x,y+6*h,w,tr("Wheel"))
        else
            if #self.model.selection==1 then
                self:label(x,y+2*h,28,"X")
                self:label(x+w-self.boxW-30,y+2*h,28,"Y")
                self:button(x,y+3*h,w,tr("Move"),"Move",nil,self.arm=="Move")
            else self:label(x,y+2*h,w,tr("One")) end
            for n=0,8 do
                local active=s.anchorX==(n%3)/2 and s.anchorY==math.floor(n/3)/2
                self:button(x+(n%3)*h,y+(4+math.floor(n/3))*h,h-4,active and "X" or ".","Anchor",n,active)
            end
            self:label(x+3*h+8,y+4*h,w-3*h-8,tr("Anchor").."  "..string.format("%.2f / %.2f",s.anchorX,s.anchorY))
            self:button(x+3*h+8,y+6*h,w-3*h-8,tr("Apply"),"Apply")
        end
    end

    function Panel:samplePage(x,y,w,h)
        self:button(x,y,w,tr("PickSource"),"Sample")
        self:label(x,y+h,w,self.sampleName or tr("NeedSample"))
        local bw=(w-6)/2
        for i,key in ipairs(fields) do
            local active=self.mask[key]
            local text=(active and "[x] " or "[ ] ")..tr(key)..(self.differences[key] and " *" or "")
            self:button(x+((i-1)%2)*(bw+6),y+(2+math.floor((i-1)/2))*h,bw,text,"Toggle",key,active)
        end
        self:label(x,y+5*h,w,tr("Mixed"))
        self:button(x,y+6*h,bw,tr("Paste"),"Paste")
        self:button(x+bw+6,y+6*h,bw,tr("Default"),"Default")
    end

    function Panel:render()
        if not self.boxes then return end
        self.zones={}
        self.fitIndex=0
        self:updateDockLayout()
        if self.collapsed then
            self:button(6,8,self.width-12,tr("Expand"),"Expand",nil,true)
            Util.showHint(self)
            return
        end
        local m=self.model
        local s=m:current()
        local h,x,y,w=self.rh,12,self.body,self.width-24
        local bw=(w-16)/5
        if not Theme.isClassic() then
            local edge=Theme.current().colors.borderStrong
            self:drawRect(x,h+6,w,1,edge.a,edge.r,edge.g,edge.b)
            self:drawRect(x,y+8*h-3,w,1,edge.a,edge.r,edge.g,edge.b)
        end
        self:drawRect(x,9,h-6,h-6,1,s.r,s.g,s.b)
        local jump,fold=math.min(self.jumpW,math.floor(w*.27)),math.min(self.collapseW,math.floor(w*.32))
        self:label(x+h,9,w-h-jump-fold-12,"["..#m.selection.."]  "..title(s))
        self:button(x+w-jump-fold-5,9,jump,tr("Jump"),"Jump")
        self:button(x+w-fold,9,fold,tr("Collapse"),"Collapse")
        for i,key in ipairs(tabs) do
            self:button(x+(i-1)*(bw+4),9+h,bw,tr(key),"Tab",key,self.tab==key)
        end
        if self.tab=="List" then self:drawMarkerList(x,y,w,h)
        elseif self.tab=="Color" then self:paintColor(x,y,w,h,s)
        elseif self.tab=="Sample" then self:samplePage(x,y,w,h)
        else self:dimensions(x,y,w,h,s) end
        local zoom=self.map.mapAPI:getZoomF()
        local state=not self.live and "NoPreview" or ((zoom<s.minZoom or zoom>s.maxZoom) and "Outside" or "Live")
        local hint=tr(state).."  "..Style.hex(s).."  "..string.format("%.2fx  %.1f deg  %.2f - %.2f",s.scale,s.rotation,s.minZoom,s.maxZoom)
        if self.tab=="Color" and not self.gesture then
            if s.kind=="text" and Options.getColorMode()==2 then hint=tr("Theme")
            else hint=tr("RGBHint") end
        elseif self.tab=="List" and #m.selection>1 then hint=tr("First") end
        if not self.live then hint=tr(self.missing and "Missing" or "NoPreview") end
        local hintColor=Theme.current().colors.warning
        self:label(x,y+7*h,w,self.status or hint,hintColor.r,hintColor.g,hintColor.b)
        bw=(w-12)/3
        for i,key in ipairs({"Undo","Save","Cancel"}) do
            self:button(x+(i-1)*(bw+6),y+8*h,bw,tr(key),key,nil,key=="Save")
        end
        Util.showHint(self)
    end

    function Panel:onMouseDown(x,y)
        self.heldZone=nil
        if self.map._cmlStyle~=self or self.manager.previewModal or self.drag or self.gesture then return true end
        local z=Desk.hit(self,x,y)
        if z and z.action=="slide" then return Controls.down(self,x,y) end
        Desk.hold(self,z)
        return true
    end
    function Panel:onMouseMove()
        self.mx,self.my=self:getMouseX(),self:getMouseY()
        Controls.move(self,self.mx,self.my)
        return true
    end
    function Panel:onMouseMoveOutside()
        self.mx=nil
        if self.gesture then self:onMouseMove() end
    end
    function Panel:onMouseUp(x,y)
        if not self.gesture then
            local z=Desk.release(self,Desk.hit(self,x,y))
            if z and self.map._cmlStyle==self and not self.manager.previewModal then self:action(z.action,z.key) end
            return true
        end
        self.picking=self.gesture and (self.gesture.key=="sv" or self.gesture.key=="hue")
        Controls.release(self)
        self.picking=nil
        return true
    end
    function Panel:onMouseUpOutside()
        self.heldZone=nil
        if self.gesture then self:onMouseUp() end
        return true
    end
    function Panel:onMouseWheel(delta)
        self.heldZone=nil
        if not self.collapsed and self.tab=="List" then self.zones={}; self.page=math.max(1,math.min(math.ceil(#self.model.base/5),self.page+delta)) end
        return true
    end
    return Panel
end

function Editor.open(manager,row)
    local ui=manager.worldMap
    if not ui or not ui.mapAPI or ui._cmlStyle or not ui.mapAPI.getZoomF then return false,"UI_CML_Style_Busy" end
    if CustomMapLabels.SelectionTool and (CustomMapLabels.SelectionTool.isActive(ui) or CustomMapLabels.SelectionTool.isExportModalOpen(ui)) then
        return false,"UI_CML_Style_Busy"
    end
    if CustomMapLabels.PackEditor and CustomMapLabels.PackEditor.isEditing() then return false,"UI_CML_ToolsLocked" end
    local m,err=Tools.styleSession(row)
    if not m then return false,err end
    local fh=Util.getFontHeight(UIFont.Small)
    local h=math.max(28,fh+12)
    local left,width,bottom=dockArea(ui,fh)
    if width<300 or h*11+28>bottom then return false,"UI_CML_Style_Screen" end
    local panel=build()
    local w=ISPanel.new(panel,left,10,width,h*11+20)
    w.foldW=Util.calcButtonWidth(tr("Expand"),100,34)
    w.collapseW=Util.calcButtonWidth(tr("Collapse"),64,16)
    w.jumpW=Util.calcButtonWidth(tr("Jump"),56,16)
    ThemeControls.window(w)
    w.rh,w.fh,w.body,w.boxW=h,fh,12+2*h,math.floor((width-24)*0.34)
    w.map,w.model,w.manager,w.page,w.tab=ui,m,manager,1,"List"
    w.mask={Color=true}
    w.fitted={}
    w.colors=palette() or {stars={},recent={}}
    Palette.seed(w.colors.recent)
    if w.backgroundColor then w.backgroundColor.a=0.96 end
    if w.setWantMouseEvents then w:setWantMouseEvents(true) end
    w:initialise()
    w:updateDockLayout()
    w:addToUIManager()
    if w.setAlwaysOnTop then w:setAlwaysOnTop(true) end
    w:bringToTop()
    if ui.symbolsUI and ui.symbolsUI.setCurrentTool then ui.symbolsUI:setCurrentTool(nil) end
    ui.dragging=false
    Pan.reset(w)
    ui._cmlStyle=w
    manager:setVisible(false)
    w:jump()
    Engine.markDirty(false)
    return true
end

function Editor.mouse(ui,phase,x,y)
    local w=ui._cmlDesk or ui._cmlStyle
    if not w then return false end
    if Visibility.editorPaused(ui,w) then return w.manager and w.manager.previewModal~=nil or false end
    if w.guideDrag or (w.manager and w.manager.previewModal and not w.modal) or w.gesture or w.middlePan then return true end
    if phase=="down" and w.isMouseOver and w:isMouseOver() then return true end
    local api=ui.mapAPI
    if not x then x,y=ui:getMouseX(),ui:getMouseY() end
    if phase=="down" then
        if not w.collapsed and not w:flush() then return true end
        w.drag={x=x,y=y,mode=w.arm or "pan",cx=api:getCenterWorldX(),cy=api:getCenterWorldY(),
            z=api:getZoomF(),wx=api:uiToWorldX(x,y),wy=api:uiToWorldY(x,y)}
        return true
    end
    local d=w.drag
    if not d then return true end
    d.ex,d.ey=x,y
    if d.mode=="pan" and phase=="move" then
        api:centerOn(d.cx+d.wx-api:uiToWorldX(x,y,d.z,d.cx,d.cy),d.cy+d.wy-api:uiToWorldY(x,y,d.z,d.cx,d.cy))
    end
    if phase=="up" or phase=="outside" then
        w.drag=nil
        if phase=="outside" or (w.isMouseOver and w:isMouseOver()) then return true end
        if d.mode=="Move" then
            w:apply({x=api:uiToWorldX(x,y),y=api:uiToWorldY(x,y)})
        elseif d.mode=="Box" then
            local list={}
            for i=1,#w.model.base do
                local wx,wy=w.model:value(i,"x"),w.model:value(i,"y")
                local px,py=api:worldToUIX(wx,wy),api:worldToUIY(wx,wy)
                if px>=math.min(x,d.x) and px<=math.max(x,d.x) and py>=math.min(y,d.y) and py<=math.max(y,d.y) then
                    list[#list+1]=i
                end
            end
            w:select(list)
        end
    end
    return true
end

function Editor.overlay(ui)
    local w=ui._cmlDesk or ui._cmlStyle
    if Visibility.editorPaused(ui,w) then return end
    if w then Pan.update(ui,w,w.guideDrag or w.drag or w.gesture or (w.manager and w.manager.previewModal),Pan.overPanel) end
    if ui._cmlDesk or not w or w.manager.previewModal then return end
    local d=w.drag
    if d and d.mode=="Box" and d.ex then
        ui:drawRectBorder(math.min(d.x,d.ex),math.min(d.y,d.ey),math.abs(d.x-d.ex),math.abs(d.y-d.ey),1,0.4,1,0.86)
    end
    local m=w.model
    local x,y=m:value(m.focus,"x"),m:value(m.focus,"y")
    local px,py=ui.mapAPI:worldToUIX(x,y),ui.mapAPI:worldToUIY(x,y)
    if d and d.mode=="Move" and d.ex then px,py=d.ex,d.ey end
    ui:drawRectBorder(px-6,py-6,13,13,1,0.33,1,0.8)
end

return Editor
