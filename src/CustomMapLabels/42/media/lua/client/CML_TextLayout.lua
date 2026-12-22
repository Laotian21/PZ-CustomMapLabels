local Theme=require("CML_Theme")
-- Shared text layout for B42 UTF-16 strings and Lua 5.1 UTF-8 fixtures.
local Fonts=require("CML_UIFonts")
local UIUtil={attachFont=Fonts.attach,fontRevision=Fonts.revision}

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

function UIUtil.measureNativeWidth(font, text)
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

function UIUtil.measureTextWidth(font,text)
    local f=font or (UIFont and UIFont.Small)
    local s=tostring(text or "")
    return Fonts.width(f,s) or UIUtil.measureNativeWidth(f,s)
end

-- B42 UIManager draws the native pause toast over all windows, at H/6.
-- Measure in fullscreen map coordinates. Never change the global pause flag.
function UIUtil.pauseVisible()
    return type(isGamePaused)=="function" and isGamePaused()==true
        and (not UIManager or not UIManager.isShowPausedMessage or UIManager.isShowPausedMessage()==true)
end
function UIUtil.pauseBand(ui,fh)
    if not UIUtil.pauseVisible() then return nil end
    local center=math.floor(ui.height/6)
    local pad=math.ceil(fh*.75)+8
    local caption=getText and getText("IGUI_GamePaused") or ""
    return center-pad,center+pad,math.ceil(UIUtil.measureNativeWidth(UIFont.Small,caption)/2)+24
end
function UIUtil.mapPanelBounds(ui,fh,height,minimum)
    local y=math.floor((ui.height-height)/2)
    local _,bottom=UIUtil.pauseBand(ui,fh)
    if bottom and y<bottom and ui.height-bottom-8>=minimum then
        return bottom,math.min(height,ui.height-bottom-8)
    end
    return y,height
end

-- Respects vanilla ISButton:new() invariant: width >= MeasureStringX(Small, title) + 10.
function UIUtil.calcButtonWidth(text, minW, padX)
    local measured = math.ceil(UIUtil.measureTextWidth(UIFont and UIFont.Small, text))
    if Theme.getUIFont()~="native" then
        measured=math.max(measured,math.ceil(UIUtil.measureNativeWidth(UIFont and UIFont.Small,text)))
    end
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
    if maxW<=0 then return "" end
    if UIUtil.measureTextWidth(font, s) <= maxW then
        return s
    end
    local ellipsis = "..."
    local ellW = UIUtil.measureTextWidth(font, ellipsis)
    if ellW >= maxW then
        return ellW==maxW and ellipsis or ""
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

-- Keep the complete caption as the source of truth across resize/font swaps.
function UIUtil.fitCaption(font,full,short,available)
    if UIUtil.measureTextWidth(font,full)<=available then return full end
    if short and UIUtil.measureTextWidth(font,short)<=available then return short end
    return UIUtil.truncateText(font,full,available)
end

-- ISButton:new grows to fit native text before our local renderer runs.
-- Set the caption separately to preserve the caller's allocated column.
function UIUtil.newButton(x,y,w,h,title,target,callback)
    local button=ISButton:new(x,y,w,h,"",target,callback)
    button:setTitle(title)
    return button
end
Fonts.bindLayout(UIUtil)

function UIUtil.wrapTextLines(font, text, maxW, maxLines)
    local s = tostring(text or "")
    if s == "" then
        return {}
    end
    if maxW<=0 then return {} end
    if not s:find("\n",1,true) and UIUtil.measureTextWidth(font, s) <= maxW then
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
                    -- Avoid rebuilding the unseen tail on every clipped row.
                    lines[#lines+1]=UIUtil.truncateText(font,candidate,maxW)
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

-- Imported names are plain text, even in native rich text tooltips.
function UIUtil.itemHint(title,detail,width)
    local lines={}
    for _,text in ipairs({title,detail}) do
        local safe=tostring(text):gsub("[<>%c]"," ")
        for _,line in ipairs(UIUtil.wrapTextLines(UIFont.Small,safe,width,8)) do
            lines[#lines+1]=line
        end
    end
    return table.concat(lines," <LINE> ")
end

-- Hover reveals long messages without changing focus or event targets.
function UIUtil.footer(panel,text,x,y,w,h,rows,r,g,b)
    local font=UIFont.Small
    local last=panel._footer
    local step=UIUtil.getFontHeight(font)+4
    local revision=Fonts.revision()
    if not last or last.revision~=revision or last.text~=text or last.w~=w or last.step~=step or last.rows~=rows or last.y~=y then
        local full=UIUtil.wrapTextLines(font,text,w-16,math.max(1,math.floor((y-42)/step)))
        last={revision=revision,text=text,w=w,step=step,rows=rows,y=y,full=full,short=UIUtil.wrapTextLines(font,text,w,rows)}
        panel._footer=last
    end
    for i,line in ipairs(last.short) do panel:drawText(line,x,y+(i-1)*step,r,g,b,1,font) end
    if #last.full<=rows or not panel.getMouseX or not panel.getMouseY then return end
    local mx,my=panel:getMouseX(),panel:getMouseY()
    if not mx or not my or mx<x or mx>x+w or my<y-3 or my>=y+h then return end
    local top=y-#last.full*step-12
    local bg,fg=Theme.current().colors.content1,Theme.current().colors.fgPrimary
    panel:drawRect(x,top,w,y-top-3,0.99,bg.r,bg.g,bg.b)
    panel:drawRectBorder(x,top,w,y-top-3,0.9,0.35,0.65,0.6)
    for i,line in ipairs(last.full) do panel:drawText(line,x+8,top+5+(i-1)*step,fg.r,fg.g,fg.b,1,font) end
end


-- Only the clipped label under the cursor needs a wider readout.
function UIUtil.hint(panel,x,y,w,h,shown,original)
    if shown==original or not panel.mx or not panel.my or panel.gesture then return end
    if panel.mx>=x and panel.mx<x+w and panel.my>=y and panel.my<y+h then
        panel.hintText,panel.hintY,panel.hintH=original,y,h
    end
end

function UIUtil.showHint(panel)
    local text=panel.hintText
    if not text then return end
    panel.hintText=nil
    local y,h=panel.hintY,panel.hintH
    local w=panel.width-24
    local step=UIUtil.getFontHeight(UIFont.Small)+3
    local above=y>=panel.height-y-h
    local space=above and y or panel.height-y-h
    local n=math.min(8,math.floor((space-16)/step))
    if n<1 then return end
    local prev=panel.hintCache
    local revision=Fonts.revision()
    if not prev or prev.revision~=revision or prev.text~=text or prev.w~=w or prev.n~=n or prev.step~=step then
        prev={revision=revision,text=text,w=w,n=n,step=step,lines=UIUtil.wrapTextLines(UIFont.Small,text,w-16,n)}
        panel.hintCache=prev
    end
    local height=#prev.lines*step+10
    local top=above and y-height-3 or y+h+3
    local bg,fg=Theme.current().colors.content1,Theme.current().colors.fgPrimary
    panel:drawRect(12,top,w,height,0.99,bg.r,bg.g,bg.b)
    panel:drawRectBorder(12,top,w,height,0.95,0.36,0.68,0.64)
    for i,line in ipairs(prev.lines) do
        panel:drawText(line,20,top+5+(i-1)*step,fg.r,fg.g,fg.b,1,UIFont.Small)
    end
end

return UIUtil
