-- One local selector per panel. B42 shares the actual popup across all
-- combos, so only the combo that opened it may dismiss it.
local Choices=require("CML_ThemeChoices")
local Theme=require("CML_Theme")
local Text=require("CML_TextLayout")
local Controls=require("CML_ThemeControls")
local singleLine=require("CML_Registry").singleLine
local Registry=require("CML_ThemeRegistry")
local Picker={}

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
