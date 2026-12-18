-- CustomMapLabels_Packs -- Shared Adaptive UI Measurement, Text Wrapping & Flow Layout Utilities
-- Pure ASCII source code. Safe across both Kahlua2 (UTF-16) and standard Lua 5.1 (UTF-8).

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local UIUtil = CML.PacksUIUtil or {}

function UIUtil.getFontHeight(font)
    local f = font or (UIFont and UIFont.Small)
    if type(getTextManager) == "function" then
        local ok, h = pcall(function()
            return getTextManager():getFontHeight(f)
        end)
        if ok and type(h) == "number" and h > 0 then
            return h
        end
    end
    if TextManager and TextManager.instance and TextManager.instance.getFontHeight then
        local ok, h = pcall(function()
            return TextManager.instance:getFontHeight(f)
        end)
        if ok and type(h) == "number" and h > 0 then
            return h
        end
    end
    return 18
end

function UIUtil.measureTextWidth(font, text)
    local s = tostring(text or "")
    local f = font or (UIFont and UIFont.Small)
    if type(getTextManager) == "function" then
        local ok, w = pcall(function()
            return getTextManager():MeasureStringX(f, s)
        end)
        if ok and type(w) == "number" and w >= 0 then
            return w
        end
    end
    if TextManager and TextManager.instance and TextManager.instance.MeasureStringX then
        local ok, w = pcall(function()
            return TextManager.instance:MeasureStringX(f, s)
        end)
        if ok and type(w) == "number" and w >= 0 then
            return w
        end
    end
    return #s * 8
end

-- Respects vanilla ISButton:new() invariant: width >= MeasureStringX(Small, title) + 10.
function UIUtil.calcButtonWidth(text, minW, padX)
    local measured = math.ceil(UIUtil.measureTextWidth(UIFont and UIFont.Small, text))
    local padded = measured + math.max(14, padX or 22)
    return math.max(minW or 72, padded)
end

-- Dual-runtime character splitter:
--   * Kahlua2 (UTF-16 code units): keeps surrogate pairs (0xD800..0xDBFF + 0xDC00..0xDFFF) intact.
--   * Lua 5.1 (UTF-8 bytes): keeps 2/3/4-byte sequences intact.
function UIUtil.splitChars(str)
    local s = tostring(str or "")
    local chars = {}
    local len = #s
    local i = 1
    while i <= len do
        local b = string.byte(s, i)
        local step = 1
        if b >= 0xD800 and b <= 0xDBFF and i + 1 <= len then
            local b2 = string.byte(s, i + 1)
            if b2 >= 0xDC00 and b2 <= 0xDFFF then
                step = 2
            end
        elseif b >= 0xF0 and b <= 0xF7 and i + 3 <= len then
            local b2, b3, b4 = string.byte(s, i + 1), string.byte(s, i + 2), string.byte(s, i + 3)
            if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                step = 4
            end
        elseif b >= 0xE0 and b <= 0xEF and i + 2 <= len then
            local b2, b3 = string.byte(s, i + 1), string.byte(s, i + 2)
            if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then
                step = 3
            end
        elseif b >= 0xC0 and b <= 0xDF and i + 1 <= len then
            local b2 = string.byte(s, i + 1)
            if b2 >= 0x80 and b2 <= 0xBF then
                step = 2
            end
        end
        chars[#chars + 1] = string.sub(s, i, i + step - 1)
        i = i + step
    end
    return chars
end

function UIUtil.truncateText(font, text, maxW)
    local s = tostring(text or "")
    if maxW <= 0 or UIUtil.measureTextWidth(font, s) <= maxW then
        return s
    end
    local ellipsis = "..."
    local ellW = UIUtil.measureTextWidth(font, ellipsis)
    if ellW >= maxW then
        return ellipsis
    end
    local chars = UIUtil.splitChars(s)
    local out = ""
    for i = 1, #chars do
        local candidate = out .. chars[i]
        if UIUtil.measureTextWidth(font, candidate) + ellW > maxW then
            break
        end
        out = candidate
    end
    return out .. ellipsis
end

function UIUtil.wrapTextLines(font, text, maxW, maxLines)
    local s = tostring(text or "")
    if s == "" then
        return {}
    end
    if maxW <= 0 or UIUtil.measureTextWidth(font, s) <= maxW then
        return { s }
    end
    local limit = maxLines or 4
    local chars = UIUtil.splitChars(s)
    local lines = {}
    local cur = ""
    local i = 1
    while i <= #chars do
        local ch = chars[i]
        if ch == "\n" then
            lines[#lines + 1] = cur
            cur = ""
            if #lines >= limit then
                break
            end
            i = i + 1
        else
            local candidate = cur .. ch
            if cur ~= "" and UIUtil.measureTextWidth(font, candidate) > maxW then
                if #lines + 1 >= limit then
                    local rest = cur
                    for j = i, #chars do
                        rest = rest .. chars[j]
                    end
                    lines[#lines + 1] = UIUtil.truncateText(font, rest, maxW)
                    cur = ""
                    break
                end
                lines[#lines + 1] = cur
                cur = (ch == " ") and "" or ch
                i = i + 1
            else
                cur = candidate
                i = i + 1
            end
        end
    end
    if cur ~= "" and #lines < limit then
        lines[#lines + 1] = cur
    end
    return lines
end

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

return UIUtil
