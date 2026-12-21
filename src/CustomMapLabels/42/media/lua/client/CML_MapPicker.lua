local uiText=require("CML_GlyphFallback").translate
-- Use the existing exclusive map interaction slot, without creating a sample
-- or validating unrelated draft fields. Only a completed click edits the form.
local Pan=require("CML_MapPan")
local Picker={}
Picker.__index=Picker

local function tr(k) return uiText("UI_CML_AStyle_"..k) end
local function round(n) return math.floor(n+0.5) end

local function begin(ui,owner,fh,fit,measure,inspect)
    local api=ui and ui.mapAPI
    if not api or not api.uiToWorldX or not api.uiToWorldY or ui._cmlAuthorStyle
        or (ui._cmlCoverage and not inspect) or (ui._cmlDraftWindow and inspect)
        or (CustomMapLabels.authorStyleBusy and CustomMapLabels.authorStyleBusy(ui)) then return false end
    if ui.symbolsUI and ui.symbolsUI.setCurrentTool then ui.symbolsUI:setCurrentTool(nil) end
    if owner then
        owner:closeOwnedCombo()
        for _,box in ipairs(owner.textBoxes) do if box.unfocus then box:unfocus() end end
        owner:setVisible(false)
    end
    ui.dragging=false
    local hint=fit(UIFont.Small,tr(inspect and "InspectHint" or "PickHint"),ui.width-44)
    ui._cmlAuthorStyle=setmetatable({map=ui,owner=owner,onInspect=inspect,pickOnly=true,fh=fh,hint=hint,
        hintW=measure(UIFont.Small,hint)+24,measure=measure},Picker)
    Pan.reset(ui._cmlAuthorStyle)
    return true
end

function Picker.pick(owner,fh,fit,measure)
    if not begin(owner.mapUI,owner,fh,fit,measure) then
        owner.statusMsg,owner.statusIsError=tr("Busy"),true
    end
end

function Picker.inspect(ui,fh,fit,measure,callback)
    if not begin(ui,nil,fh,fit,measure,callback) then return false end
    if ui._cmlCoverage then ui._cmlCoverage:setVisible(false) end
    return true
end

function Picker:finish(accept,closing)
    local ui,owner=self.map,self.owner
    if ui._cmlAuthorStyle~=self then return end
    ui._cmlAuthorStyle=nil
    self.drag,self.middlePan=nil,nil
    if closing then return end
    if self.onInspect then
        if ui._cmlCoverage then ui._cmlCoverage:setVisible(true) end
        if accept then self.onInspect(ui,self.tx,self.ty) end
        return
    end
    if ui._cmlDraftWindow~=owner then return end
    if accept then
        if owner.undoPickBtn then
            owner.previousPick={x=owner:readBox(owner.xBox),y=owner:readBox(owner.yBox)}
            owner.undoPickBtn:setEnable(true)
        end
        owner:writeBox(owner.xBox,self.tx)
        owner:writeBox(owner.yBox,self.ty)
        if owner.updateMyMap then owner:updateMyMap() end
        owner.confirmOutside=nil
        owner.statusMsg,owner.statusIsError=tr("Picked"),false
    end
    owner:setVisible(true)
    owner:bringToTop()
end

local function point(ui,x,y,inspect)
    if not x or not y or x<0 or y<0 or x>=ui.width or y>=ui.height then return end
    local api=ui.mapAPI
    local wx,wy=api:uiToWorldX(x,y),api:uiToWorldY(x,y)
    if not wx or not wy or wx~=wx or wy~=wy or math.abs(wx)>100000 or math.abs(wy)>100000 then return end
    -- Preserve the exact side of lot, cell and polygon boundaries.
    if inspect then return wx,wy end
    return round(wx),round(wy)
end

function Picker:mouse(phase,x,y)
    local ui=self.map
    local api=ui.mapAPI
    if phase=="outside" or phase=="block" or self.middlePan then self.drag=nil; return true end
    if phase=="down" then
        self.drag={x=x,y=y}
        if api.getCenterWorldX and api.getCenterWorldY and api.getZoomF and api.centerOn then
            self.drag.cx,self.drag.cy,self.drag.z=api:getCenterWorldX(),api:getCenterWorldY(),api:getZoomF()
            self.drag.wx,self.drag.wy=api:uiToWorldX(x,y),api:uiToWorldY(x,y)
        end
        return true
    end
    local d=self.drag
    if not d then return true end
    if phase=="move" then x,y=ui:getMouseX(),ui:getMouseY() end
    if math.abs(x-d.x)>4 or math.abs(y-d.y)>4 then d.moved=true end
    if phase=="up" then
        self.drag=nil
        if not d.moved then
            self.tx,self.ty=point(ui,x,y,self.onInspect)
            if self.tx then self:finish(true) end
        end
    elseif d.moved and d.cx then
        api:centerOn(d.cx+d.wx-api:uiToWorldX(x,y,d.z,d.cx,d.cy),
            d.cy+d.wy-api:uiToWorldY(x,y,d.z,d.cx,d.cy))
    end
    return true
end

function Picker:draw()
    local ui,fh=self.map,self.fh
    if ui.symbolsUI and ui.symbolsUI.currentTool then self:finish(false);return end
    local x,y=ui:getMouseX(),ui:getMouseY()
    local left=math.floor((ui.width-self.hintW)/2)
    local top=y<fh+36 and ui.height-fh-70 or 12
    ui:drawRect(left,top,self.hintW,fh+14,0.91,0.05,0.09,0.12)
    ui:drawText(self.hint,left+12,top+7,0.85,1,0.9,1,UIFont.Small)
    local wx,wy=point(ui,x,y,self.onInspect)
    if not wx or self.middlePan or (self.drag and self.drag.moved) then return end
    ui:drawRect(x-10,y-2,21,5,1,0.05,0.1,0.12)
    ui:drawRect(x-2,y-10,5,21,1,0.05,0.1,0.12)
    ui:drawRect(x-9,y-1,19,3,1,0.65,1,0.9)
    ui:drawRect(x-1,y-9,3,19,1,0.65,1,0.9)
    local label=self.onInspect and string.format("X %.2f   Y %.2f",wx,wy) or ("X "..wx.."   Y "..wy)
    if label~=self.label then self.label,self.tw=label,self.measure(UIFont.Small,label)+16 end
    local px=x+self.tw+24<ui.width and x+16 or math.max(0,x-self.tw-16)
    local py=y+fh+34<ui.height and y+16 or y-fh-28
    ui:drawRect(px,py,self.tw,fh+10,0.92,0.05,0.09,0.12)
    ui:drawText(label,px+8,py+5,1,1,1,1,UIFont.Small)
end

return Picker
