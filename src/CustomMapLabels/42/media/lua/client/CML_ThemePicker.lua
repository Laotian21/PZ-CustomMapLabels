-- One local selector per panel. B42 shares the actual popup across all
-- combos, so only the combo that opened it may dismiss it.
local Choices=require("CML_ThemeChoices")
local Theme=require("CML_Theme")
local Text=require("CML_TextLayout")
local UIFonts=require("CML_UIFonts")
local Faces=require("CML_CanvasFonts")
local Controls=require("CML_ThemeControls")
local singleLine=require("CML_Registry").singleLine
local Registry=require("CML_ThemeRegistry")
local Picker={}
local fontStyles,queued={},{}
local warmup=setmetatable({},{__mode="k"})
local defaultOwner={}
for _,id in ipairs(Theme.data.fontIds or {}) do
    if id~="native" then fontStyles[id]={fontId=id,fontVersion=1} end
end

function Picker.fontRows(includeFollow)
    local rows={}
    if includeFollow then rows[1]="follow" end
    for _,id in ipairs(Theme.data.fontIds or {"native"}) do rows[#rows+1]=id end
    return rows
end
function Picker.fontLabel(id)
    if getText then
        local key="UI_CML_Studio_Font_"..tostring(id)
        local value=getText(key)
        if value and value~=key then return value end
    end
    return tostring(id)
end

-- Opening only arms the queue. The caller advances it once per open render.
function Picker.startFontWarmup(owner)
    warmup[owner or defaultOwner]=true
end

function Picker.tickFontWarmup(owner)
    if not warmup[owner or defaultOwner] then return end
    Faces.poll()
    for _,id in ipairs(Theme.data.fontIds or {}) do
        local style=fontStyles[id]
        if style and not queued[id] then
            queued[id]=true
            Faces.resolve(style,"")
            return id
        end
    end
end

local function preview(id,text,font)
    if id=="native" then return "ready",nil,Text.measureNativeWidth(font,text) end
    local style=fontStyles[id]
    if not style then return "unavailable" end
    -- Resolving an unqueued face could start an asset request during row paint.
    if not queued[id] then return "loading" end
    local face,why=Faces.resolve(style,text)
    if not face then
        if why=="glyph" then return "missing" end
        return why=="loading" and "loading" or "unavailable"
    end
    local scale,offset=Faces.fit(face,Text.getFontHeight(font),font,"ui",text)
    local width=UIFonts.width(font,text,id)
    if width==nil then
        -- The selected UI font can briefly have a cached loading result.
        local ok,raw=pcall(face.measure,face,font,text)
        if ok and type(raw)=="number" and raw>=0 and raw<1e8 then width=raw*scale end
    end
    if width==nil then return "unavailable" end
    return "ready",face,width,scale,offset
end

function Picker.fontStatus(id,text,font)
    local status=preview(id,tostring(text or ""),font or (UIFont and UIFont.Small))
    return status
end

function Picker.drawFontSample(ui,id,text,x,y,color,font,fitWidth)
    text=tostring(text or "")
    font=font or (UIFont and UIFont.Small)
    local status,face,width,scale,offset=preview(id,text,font)
    if status~="ready" then return false,status end
    if fitWidth and width>fitWidth then
        local suffix=id=="native" and "..." or nil
        if not suffix and Faces.resolve(fontStyles[id],"...") then suffix="..." end
        local chars=Text.splitChars(text)
        local function fitEnding(ending)
            local prefix,best="",nil
            for _,char in ipairs(chars) do
                prefix=prefix..char
                local candidate=prefix..ending
                local state,run,w,s,o=preview(id,candidate,font)
                if state~="ready" or w>fitWidth then break end
                best,face,width,scale,offset=candidate,run,w,s,o
            end
            return best
        end
        local best=(suffix and fitEnding(suffix)) or fitEnding("")
        if not best then return false end
        text=best
    end
    if text=="" then return false,nil,width end
    if face then
        if face.id=="ink" and not ui.drawSubTexture then return false,"unavailable" end
        -- Use the strict flat draw path. The general UI renderer can substitute
        -- native text after a draw error, which would mislabel this preview.
        local ink={r=color.r,g=color.g,b=color.b,a=color.a or 1}
        if not pcall(face.drawFlat,face,ui,text,x,y+offset,scale,ink) then
            return false,"unavailable"
        end
    else
        local draw=ui._cmlNativeText or ui.drawText
        if not draw then return false,"unavailable" end
        draw(ui,text,x,y,color.r,color.g,color.b,color.a or 1,font)
    end
    return true,nil,width
end

-- Use an instance popup for swatches; never patch B42's shared list.
local function swatches(box)
    if not ISComboBoxPopup or not box.showPopup then return end
    local open=box.showPopup
    function box:showPopup()
        if not self._swatchPopup then
            local popup=ISComboBoxPopup:new(0,0,self.width,50)
            popup:initialise()
            popup:instantiate()
            popup:setAlwaysOnTop(true)
            popup:setCapture(true)
            popup.drawBorder=true
            local draw=popup.doDrawItem
            local inks={}
            for i,row in ipairs(self._cmlRows) do
                inks[i]=Registry.resolve(Choices.dto(row).community,row.basePreset).colors.accent
            end
            function popup:doDrawItem(y,item,alt)
                local nextY=draw(self,y,item,alt)
                local c=inks[item.index]
                if c and nextY>y and nextY+self:getYScroll()>0 and y+self:getYScroll()<self.height then
                    local size=math.min(16,self.itemheight-6)
                    self:drawRect(self.width-size-20,y+(self.itemheight-size)/2,size,size,1,c.r,c.g,c.b)
                end
                return nextY
            end
            self._swatchPopup=popup
        end
        self.popup=self._swatchPopup
        open(self)
    end
end

function Picker.close(box)
    if not box then return false end
    local tip=box.tooltipUI
    if tip and tip.setVisible then
        tip:setVisible(false)
        if tip.removeFromUIManager then tip:removeFromUIManager() end
    end
    if not box.expanded then return false end
    box.expanded=false
    if box.popup and box.popup.parentCombo~=box then return false end
    if box.hidePopup then box:hidePopup() end
    return true
end

function Picker.select(box,row)
    local key=Choices.key(row)
    local colors=Theme.current().colors
    if box._cmlNative then
        box.textColor=colors.fgPrimary
        box.backgroundColor=colors.content2
        box.backgroundColorMouseOver=colors.content4
        box.borderColor=colors.borderStrong
    end
    if key==box._cmlKey then return end
    box._cmlKey=key
    box._cmlCurrent=row
    if not box._cmlNative then
        local full=singleLine(Choices.label(row))
        box:setTitle(Text.truncateText(UIFont.Small,full,box.width-16))
        box:setTooltip(full)
        return
    end
    box.selected=0
    box.noSelectionText=nil
    for i,item in ipairs(box._cmlRows) do
        if Choices.same(item,row) then box.selected=i;return end
    end
    box.noSelectionText=Text.truncateText(UIFont.Small,singleLine(Choices.label(row)),box.width-40)
end

function Picker.new(parent,x,y,width,height,owner,change)
    if not ISComboBox then pcall(require,"ISUI/ISComboBox") end
    local rows=Choices.list()
    local box
    if ISComboBox and ISComboBox.new then
        box=ISComboBox:new(x,y,width,height,owner,function(w,b)
            local row=b._cmlRows[b.selected]
            if row and not Choices.same(row,b._cmlCurrent) then change(w,row) end
        end)
        box:initialise()
        Text.attachFont(box)
        box._cmlNative=true
        swatches(box)
        box.doRepaintStencil=true
        for _,item in ipairs(rows) do
            local full=singleLine(Choices.label(item))
            local short=Text.truncateText(UIFont.Small,full,width-52)
            if box.addOptionWithData then
                box:addOptionWithData(short,Choices.key(item),short~=full and full or nil)
            else box:addOption(short) end
        end
        -- Draw only inside this instance. The native popup is shared with
        -- other mods and supplies its own hover/scroll and keyboard behavior.
        local render=box.render
        function box:render()
            if render then render(self) end
            if self.width<120 or not self.drawRect then return end
            local c=Theme.current().colors.accent
            self:drawRect(1,3,4,self.height-6,1,c.r,c.g,c.b)
        end
    else
        -- Compatibility with installations where the native combo was removed.
        box=ISButton:new(x,y,width,height,"",owner,function(w,b)
            change(w,Choices.next(b._cmlCurrent))
        end)
        box:initialise()
        Controls.paint(box,"flat")
    end
    box._cmlRows=rows
    parent:addChild(box)
    return box
end
return Picker
