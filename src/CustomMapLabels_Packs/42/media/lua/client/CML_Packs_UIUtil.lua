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

return UIUtil
