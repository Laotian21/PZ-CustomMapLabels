-- CustomMapLabels_Packs -- Shared Adaptive UI Measurement, Text Wrapping & Flow Layout Utilities
-- Pure ASCII source code. Safe across both Kahlua2 (UTF-16) and standard Lua 5.1 (UTF-8).

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local UIUtil = CML.PacksUIUtil or {}

local Layout=require("CML_TextLayout")
local ThemeControls=require("CML_ThemeControls")
for k,v in pairs(Layout) do UIUtil[k]=v end

-- Flow-wraps button specs ({ w = number, alignRight = bool? }) across rows without ever shrinking below
-- vanilla ISButton's minimum text width (prevents horizontal overlap under large fonts / narrow viewports).
-- Returns placements ({ [i] = { x, y, w, h } }), totalHeight, rowCount.
function UIUtil.layoutButtonRows(specs, startX, startY, availW, btnH, gapX, gapY)
    local gx = gapX or 8
    local gy = gapY or 6
    local placements = {}
    local rows = {}
    local curRow = {}
    local curW = 0

    for i = 1, #specs do
        local w = specs[i].w or 72
        if #curRow > 0 and (curW + gx + w) > availW then
            rows[#rows + 1] = curRow
            curRow = { { idx = i, w = w, alignRight = specs[i].alignRight == true } }
            curW = w
        else
            if #curRow > 0 then
                curW = curW + gx + w
            else
                curW = w
            end
            curRow[#curRow + 1] = { idx = i, w = w, alignRight = specs[i].alignRight == true }
        end
    end
    if #curRow > 0 then
        rows[#rows + 1] = curRow
    end

    local y = startY
    for r = 1, #rows do
        local row = rows[r]
        local x = startX
        -- Place normal left-aligned items first, keeping space for a trailing alignRight item if it fits cleanly
        local leftCount = #row
        local lastItem = row[leftCount]
        local pushLastRight = (leftCount >= 2 and lastItem.alignRight)
        local leftEnd = pushLastRight and (leftCount - 1) or leftCount

        for j = 1, leftEnd do
            local it = row[j]
            placements[it.idx] = { x = x, y = y, w = it.w, h = btnH }
            x = x + it.w + gx
        end
        if pushLastRight then
            local rx = math.max(x, startX + availW - lastItem.w)
            placements[lastItem.idx] = { x = rx, y = y, w = lastItem.w, h = btnH }
        elseif leftCount == 1 and lastItem.alignRight and lastItem.w < availW then
            placements[lastItem.idx] = { x = startX + availW - lastItem.w, y = y, w = lastItem.w, h = btnH }
        end
        y = y + btnH + gy
    end

    local rowCount = #rows
    local totalH = (rowCount > 0) and (rowCount * btnH + (rowCount - 1) * gy) or 0
    return placements, totalH, rowCount
end

CML.PacksUIUtil = UIUtil
-- Keep measurements off the steady-state render path for both map HUDs.
function UIUtil.hudLines(panel,slot,text,width)
    local last=panel[slot]
    local font=UIFont and UIFont.Small
    local step=UIUtil.getFontHeight(font)+3
    if last and last.text==text and last.width==width and last.step==step then return last end
    local lines=UIUtil.wrapTextLines(font,text,width,math.max(1,#text))
    local layout={text=text,width=width,step=step,lines=lines,height=#lines*step}
    panel[slot]=layout
    return layout
end

function UIUtil.fitHud(panel,height)
    if panel.height==height then return end
    if panel.setHeight then panel:setHeight(height) else panel.height=height end
end

function UIUtil.drawLines(panel,layout,x,y,r,g,b)
    for i,line in ipairs(layout.lines) do
        panel:drawText(line,x,y+(i-1)*layout.step,r,g,b,1,UIFont.Small)
    end
end

UIUtil.paint=ThemeControls.paint

-- B42 displays button tips immediately, over the next row. A visible tip
-- lives in UIManager, separately from the button that opened it.
local function hideHint(b)
    local t=b.tooltipUI
    if t and t:getIsVisible() then
        t:setVisible(false)
        t:removeFromUIManager()
    end
end
function UIUtil.dismissButtonHints(buttons)
    for _,b in pairs(buttons) do hideHint(b) end
end
function UIUtil.captionHint(b,shown,full)
    local hint=shown~=full and full or nil
    if b.tooltip==hint then return end
    hideHint(b)
    if b.setTooltip then b:setTooltip(hint) else b.tooltip=hint end
end

-- A scroll view can erase a parent stencil on B42. Keep its form alive but
-- stop it drawing or taking input while the modal card owns the window.
-- Restore only children that were visible when this card was opened.
function UIUtil.coverForm(owner,card)
    local hidden={}
    for k,v in pairs(owner.children or {}) do
        local child=type(v)=="table" and v or k
        if child~=card and type(child)=="table" and child.isVisible and child.setVisible and child:isVisible() then
            hideHint(child)
            child:setVisible(false)
            hidden[#hidden+1]=child
        end
    end
    card._cmlCovered=hidden
end
function UIUtil.uncoverForm(card)
    for _,child in ipairs(card._cmlCovered or {}) do child:setVisible(true) end
    card._cmlCovered=nil
end

-- Leave room for a drag in both directions on a paused, narrow map.
-- Content minimums and whole rows take precedence over this margin.
function UIUtil.canvasPanelRoom(map,fh)
    local _,bottom=Layout.pauseBand(map,fh)
    local margin=2*math.max(24,fh)
    return math.min(map.width-16,math.max(680,map.width-margin)),map.height-(bottom or 0)-margin
end
function UIUtil.canvasPanelY(map,fh,height)
    local _,bottom=Layout.pauseBand(map,fh)
    local low=bottom and bottom+height<=map.height and bottom or 0
    local center=math.floor((map.height-height)/2)
    if low>0 and center<low+fh then center=math.floor((map.height-height+low)/2) end
    return center,low
end

-- ISPanel children use coordinates relative to the map. A captured drag
-- must end on a release outside the panel, a lost button, or modal teardown.
function UIUtil.placeMapPanel(panel,map,fh,x,y)
    local center,low=UIUtil.canvasPanelY(map,fh,panel.height)
    panel:setX(math.max(0,math.min(x,map.width-panel.width)))
    panel:setY(math.max(low,math.min(y or center,map.height-panel.height)))
end
function UIUtil.dragMapPanel(panel,map,titleHeight,active)
    local down=panel.onMouseDown
    function panel:releasePopup()
        if self.dragging and self.setCapture then self:setCapture(false) end
        self.dragging=nil
        return true
    end
    function panel:onMouseDown(x,y)
        if not active() then return true end
        if y<0 or y>=titleHeight() or x<0 or x>=self.width then
            if down then down(self,x,y) end
            return true
        end
        self.dragging=true
        if self.buttons then UIUtil.dismissButtonHints(self.buttons) end
        if self.bringToTop then self:bringToTop() end
        if self.setCapture then self:setCapture(true) end
        return true
    end
    function panel:onMouseMove(dx,dy)
        if not self.dragging then return end
        if not active() then return self:releasePopup() end
        self.moved=true
        UIUtil.placeMapPanel(self,map,Layout.getFontHeight(UIFont.Small),self.x+dx,self.y+dy)
        return true
    end
    panel.onMouseMoveOutside=panel.onMouseMove
    panel.onMouseUp,panel.onMouseUpOutside=panel.releasePopup,panel.releasePopup
    function panel:checkDrag()
        if self.dragging and (not active() or (isMouseButtonDown and not isMouseButtonDown(0))) then
            self:releasePopup()
        end
    end
end

return UIUtil
