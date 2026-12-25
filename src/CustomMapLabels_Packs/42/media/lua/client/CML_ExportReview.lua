-- Review a standard-pack simplification before the caller commits the export.
local Review={}
local Frame=require("CML_DialogFrame")
local Assets=require("CML_ThemeAssets")
local Theme=require("CML_Theme")
local Util=require("CML_Packs_UIUtil")
local ThemeControls=require("CML_ThemeControls")
local TextLayout=require("CML_TextLayout")

local function tr(key,...)
    if type(getText)=="function" then
        local ok,value=pcall(getText,key,...)
        if ok and type(value)=="string" and value~=key then return value end
    end
    return key
end

local function localeMarker()
    if Translator and type(Translator.getLanguage)=="function" then
        local ok,language=pcall(function()
            local value=Translator.getLanguage()
            return value and value:name() or ""
        end)
        if ok and type(language)=="string" and language~="" then
            return language:upper()
        end
    end
    -- This fallback also notices a live translation-table refresh when the
    -- runtime does not expose its language object.
    return tr("UI_CML_ExportReview_Title")
end

local function valueText(value)
    if value==nil then return tr("UI_CML_ExportReview_EmptyValue") end
    if type(value)=="boolean" then
        return tr(value and "UI_CML_ExportReview_True" or "UI_CML_ExportReview_False")
    end
    if type(value)=="number" then return tostring(value) end
    if type(value)=="string" then
        local safe=value:gsub("\r\n","\n"):gsub("\r","\n"):gsub("\t","    ")
        return (safe:gsub("%c",function(ch) return ch=="\n" and ch or " " end))
    end
    return tostring(value)
end

local function colorText(item)
    if type(item)~="table" then return tr("UI_CML_ExportReview_EmptyValue") end
    return table.concat({
        valueText(item.r),valueText(item.g),valueText(item.b),valueText(item.a),
    },", ")
end

local function snapshotDescription(snapshot,canvas)
    if type(snapshot)~="table" then return tr("UI_CML_ExportReview_None") end
    local kind=snapshot.kind=="texture" and tr("UI_CML_ExportReview_Graphic")
        or tr("UI_CML_ExportReview_Text")
    local content=snapshot.kind=="texture" and snapshot.symbolId or snapshot.text
    local label=valueText(content)
    if not canvas and snapshot.kind=="text" and snapshot.layerID~=nil then
        label=label.." ("..tr("UI_CML_ExportReview_Layer")..": "..valueText(snapshot.layerID)..")"
    end
    return kind..": "..label
end

local fieldNames={
    kind="UI_CML_ExportReview_FieldKind",
    text="UI_CML_ExportReview_FieldText",
    symbolId="UI_CML_ExportReview_FieldGraphic",
    layerID="UI_CML_ExportReview_FieldLayer",
    position="UI_CML_ExportReview_FieldPosition",
    scale="UI_CML_ExportReview_FieldScale",
    rotation="UI_CML_ExportReview_FieldDirection",
    x="UI_CML_ExportReview_FieldX",
    y="UI_CML_ExportReview_FieldY",
    anchor="UI_CML_ExportReview_FieldAnchor",
    applyZoom="UI_CML_ExportReview_FieldZoom",
    minZoom="UI_CML_ExportReview_FieldMinZoom",
    maxZoom="UI_CML_ExportReview_FieldMaxZoom",
    matchPerspective="UI_CML_ExportReview_FieldPerspective",
    fontSize="UI_CML_ExportReview_FieldFontSize",
    ink="UI_CML_ExportReview_FieldInk",
    color="UI_CML_ExportReview_FieldColor",
    shadow="UI_CML_ExportReview_FieldShadow",
    strength="UI_CML_ExportReview_FieldStrength",
    width="UI_CML_ExportReview_FieldWidth",
    alpha="UI_CML_ExportReview_FieldAlpha",
    r="UI_CML_ExportReview_FieldRed",
    g="UI_CML_ExportReview_FieldGreen",
    b="UI_CML_ExportReview_FieldBlue",
    a="UI_CML_ExportReview_FieldAlpha",
    smoothing="UI_CML_ExportReview_FieldSmoothing",
    referenceScale="UI_CML_ExportReview_FieldReferenceScale",
    leader="UI_CML_ExportReview_FieldLeader",
    numbered="UI_CML_ExportReview_FieldNumbered",
    padding="UI_CML_ExportReview_FieldPadding",
    opacity="UI_CML_ExportReview_FieldOpacity",
    alignment="UI_CML_ExportReview_FieldAlignment",
    lineSpacing="UI_CML_ExportReview_FieldLineSpacing",
    bold="UI_CML_ExportReview_FieldBold",
    underline="UI_CML_ExportReview_FieldUnderline",
    strike="UI_CML_ExportReview_FieldStrike",
    italic="UI_CML_ExportReview_FieldItalic",
    fixedSize="UI_CML_ExportReview_FieldFixedSize",
    wrapWidth="UI_CML_ExportReview_FieldWrapWidth",
    lineHeight="UI_CML_ExportReview_FieldLineHeight",
    fillAlpha="UI_CML_ExportReview_FieldFillAlpha",
    dashPhase="UI_CML_ExportReview_FieldDashPhase",
    halo="UI_CML_ExportReview_FieldHalo",
    background="UI_CML_ExportReview_FieldBackground",
    backgroundBorder="UI_CML_ExportReview_FieldBackgroundBorder",
    fill="UI_CML_ExportReview_FieldFill",
    fontId="UI_CML_ExportReview_FieldFont",
    fontVersion="UI_CML_ExportReview_FieldFontVersion",
    glow="UI_CML_ExportReview_FieldGlow",
    stroke="UI_CML_ExportReview_FieldStroke",
    lineStyles="UI_CML_ExportReview_FieldLineStyles",
    layout="UI_CML_ExportReview_FieldLayout",
    titleSize="UI_CML_ExportReview_FieldTitleSize",
    titleInk="UI_CML_ExportReview_FieldTitleInk",
    columnGap="UI_CML_ExportReview_FieldColumnGap",
    bracket="UI_CML_ExportReview_FieldBracket",
    dash="UI_CML_ExportReview_FieldDash",
    line="UI_CML_ExportReview_FieldLine",
}

local function fieldLabel(field)
    local key=fieldNames[field]
    return key and tr(key) or tr("UI_CML_ExportReview_OtherField")
end

local reasonNames={
    estimated_scale="UI_CML_ExportReview_ReasonEstimatedScale",
    estimated_icon_scale="UI_CML_ExportReview_ReasonEstimatedIconScale",
    whitespace_normalized="UI_CML_ExportReview_ReasonWhitespace",
    note_as_standard_text="UI_CML_ExportReview_ReasonNote",
    leader_not_supported="UI_CML_ExportReview_ReasonLeader",
    numbering_not_supported="UI_CML_ExportReview_ReasonNumbering",
    canvas_style_not_in_standard="UI_CML_ExportReview_ReasonStyle",
    unsupported_kind="UI_CML_ExportReview_ReasonUnsupportedKind",
    unsupported_geometry="UI_CML_ExportReview_ReasonUnsupportedGeometry",
    mixed_source="UI_CML_ExportReview_ReasonMixedSource",
}

local function reasonLabel(reason)
    local key=reasonNames[reason]
    return key and tr(key) or tr("UI_CML_ExportReview_ReasonOther")
end

local enumNames={
    kind={text="UI_CML_ExportReview_Text",note="UI_CML_ExportReview_Note",
        texture="UI_CML_ExportReview_Graphic",icon="UI_CML_ExportReview_Graphic"},
    layout={list="UI_CML_ExportReview_LayoutList",vertical="UI_CML_ExportReview_LayoutVertical",
        columns="UI_CML_ExportReview_LayoutColumns"},
    bracket={left="UI_CML_ExportReview_BracketLeft",right="UI_CML_ExportReview_BracketRight",
        both="UI_CML_ExportReview_BracketBoth"},
}

local function lossValue(value,depth,field)
    if type(value)=="string" and enumNames[field] and enumNames[field][value] then
        return tr(enumNames[field][value])
    end
    if type(value)~="table" then return valueText(value) end
    if (depth or 0)>=3 then return tr("UI_CML_ExportReview_ComplexValue") end
    local keys={}
    for key in pairs(value) do keys[#keys+1]=key end
    table.sort(keys,function(a,b) return tostring(a)<tostring(b) end)
    local parts={}
    for index,key in ipairs(keys) do
        if index>8 then
            parts[#parts+1]=tr("UI_CML_ExportReview_MoreValues")
            break
        end
        local label=type(key)=="number" and tr("UI_CML_ExportReview_ValueIndex",key) or fieldLabel(key)
        parts[#parts+1]=label..": "..lossValue(value[key],(depth or 0)+1,key)
    end
    return #parts>0 and table.concat(parts,"; ") or tr("UI_CML_ExportReview_EmptyValue")
end

local function buildLines(difference,number,total,skipped)
    if difference.omitted then
        local label=tr("UI_CML_BoardBar_"..difference.kind)
        return {tr("UI_CML_ExportReview_Item",number,total,valueText(difference.itemId)),
            tr("UI_CML_ExportReview_Skipped",valueText(skipped or 0)),
            tr("UI_CML_ExportReview_Draft").." / "..label,
            tr("UI_CML_ExportReview_None"),reasonLabel(difference.reason),lossStart=5}
    end
    local lines={
        tr("UI_CML_ExportReview_Item",number,total,valueText(difference.itemId)),
        tr("UI_CML_ExportReview_Skipped",valueText(skipped or 0)),
        tr(difference.fromCanvas and "UI_CML_ExportReview_Draft" or "UI_CML_ExportReview_Original")..": "..snapshotDescription(difference.original,difference.fromCanvas),
        tr("UI_CML_ExportReview_Simplified")..": "..snapshotDescription(difference.new),
    }
    local old,new=difference.original,difference.new
    if type(new)=="table" then
        local isNew=type(old)~="table"
        old=isNew and {} or old
        local function add(field,a,b)
            if a~=b and (not isNew or b~=nil) then
                lines[#lines+1]=fieldLabel(field)..": "..valueText(a).." -> "..valueText(b)
            end
        end
        -- The two descriptions above already show the full content and layer.
        -- Long notes would otherwise be repeated across several more pages.
        if old.x~=new.x or old.y~=new.y then
            lines[#lines+1]=fieldLabel("position")..": "..valueText(old.x)..", "..valueText(old.y)
                .." -> "..valueText(new.x)..", "..valueText(new.y)
        end
        add("scale",old.scale,new.scale)
        local oldColor,newColor=colorText(old),colorText(new)
        if oldColor~=newColor then lines[#lines+1]=fieldLabel("color")..": "..oldColor.." -> "..newColor end
        add("rotation",old.rotation,new.rotation)
        if old.anchorX~=new.anchorX or old.anchorY~=new.anchorY then
            lines[#lines+1]=fieldLabel("anchor")..": "..valueText(old.anchorX)..", "..valueText(old.anchorY)
                .." -> "..valueText(new.anchorX)..", "..valueText(new.anchorY)
        end
        add("applyZoom",old.applyZoom,new.applyZoom)
        add("minZoom",old.minZoom,new.minZoom)
        add("maxZoom",old.maxZoom,new.maxZoom)
        add("matchPerspective",old.matchPerspective,new.matchPerspective)
    end
    lines.lossStart=#lines+1
    for _,loss in ipairs(difference.losses or {}) do
        local reason=reasonLabel(loss.reason)
        if loss.reason=="whitespace_normalized" and old and loss.original==old.text and new and loss.new==new.text then
            lines[#lines+1]=reason
        elseif loss.new==nil then
            lines[#lines+1]=tr("UI_CML_ExportReview_Omitted",fieldLabel(loss.field),reason,lossValue(loss.original,0,loss.field))
        else
            lines[#lines+1]=tr("UI_CML_ExportReview_Loss",fieldLabel(loss.field),reason,
                lossValue(loss.original,0,loss.field),lossValue(loss.new,0,loss.field))
        end
    end
    return lines
end

-- Keep short parenthesized labels and the last style property together.
-- Both UTF-16 game strings and UTF-8 fixtures use the same character splitter.
local function opening(ch)
    return ch=="(" or ch=="[" or ch=="{" or ch=="\239\188\136" or string.byte(ch)==0xFF08
end
local function word(ch)
    return ch and (ch=="\\" or ch:find("^[a-zA-Z0-9_#%.%-]$")~=nil)
end
local function wrapLine(rows,line,width)
    local function fits(text) return TextLayout.measureTextWidth(UIFont.Small,text)<=width end
    if fits(line) then rows[#rows+1]=line;return end
    local chars=TextLayout.splitChars(line)
    local first=1
    while first<=#chars do
        local last,cut,previous,preferred=first,nil,nil,nil
        local fitted=chars[first]
        while last<#chars do
            local ch,following=chars[last],chars[last+1]
            if not opening(ch) and not (word(ch) and word(following)) then
                previous,cut=cut,last
                if opening(following) or (ch==" " and chars[last-1]==";") then preferred=last end
            end
            local candidate=fitted..following
            if not fits(candidate) then break end
            fitted=candidate;last=last+1
        end
        if last<#chars then
            -- Prefer a complete suffix only when it fits on the next row.
            if preferred and fits(table.concat(chars,"",preferred+1,#chars)) then last=preferred
            elseif cut then
                last=cut
                if cut==#chars-1 and previous and fits(table.concat(chars,"",previous+1,#chars)) then
                    last=previous
                end
            elseif last==#chars-1 and last>first and fits(chars[last]..chars[last+1]) then
                -- An oversized identifier still needs character wrapping.
                last=last-1
            end
            fitted=table.concat(chars,"",first,last)
        end
        rows[#rows+1]=fitted;first=last+1
    end
end
-- Normalize only physical line breaks. Empty rows, trailing breaks and
-- literal player-entered backslashes must survive pagination unchanged.
local function wrap(text,width)
    local rows={}
    for line in (text.."\n"):gmatch("([^\n]*)\n") do wrapLine(rows,line,width) end
    return rows
end
local function pagesFor(lines,panel,visibleLines)
    local width=panel.bodyWidth
    local pages,page={},{}
    local function row(text,tone,right)
        local w=math.ceil(TextLayout.measureTextWidth(UIFont.Small,text))
        page[#page+1]={text=text,tone=tone,w=w,right=right}
        if #page==visibleLines then pages[#pages+1]=page;page={} end
    end
    local function append(text,tone)
        for _,part in ipairs(wrap(text,width-2*panel.inset)) do row(part,tone) end
    end
    if not lines.lossStart then append(lines[1]);append(lines[2],"warning")
    else
        append(lines[1],"accent")
        append(lines[2],"warning")
        if panel.column then
            local column=panel.column-2*panel.inset
            local left,right=wrap(lines[3],column),wrap(lines[4],column)
            for i=1,math.max(#left,#right) do row(left[i] or "","draft",right[i] or "") end
        else append(lines[3],"draft");append(lines[4],"result") end
        for i=5,#lines do append(lines[i],i>=lines.lossStart and "warning" or "info") end
    end
    if #page>0 or #pages==0 then pages[#pages+1]=page end
    return pages
end

local function stateFor(owner)
    owner._cmlExportReviewState=owner._cmlExportReviewState or
        {panel=nil,index=1,page=1,accepted=false,generation=0,pageCache=nil}
    return owner._cmlExportReviewState
end

local function closePanel(owner)
    local state=stateFor(owner)
    local panel=state.panel
    if not panel then return false end
    state.panel=nil
    Frame.dispose(panel.card,"close")
    Util.uncoverForm(panel)
    state.generation=(state.generation or 0)+1
    state.result,state.entries=nil,nil
    state.accept=nil
    state.pageCache=nil
    state.headingCache=nil
    if type(panel.setVisible)=="function" then panel:setVisible(false) end
    if type(owner.removeChild)=="function" then pcall(function() owner:removeChild(panel) end) end
    return true
end

function Review.close(owner)
    if type(owner)~="table" then return false end
    return closePanel(owner)
end

function Review.isOpen(owner)
    local state=type(owner)=="table" and owner._cmlExportReviewState or nil
    local panel=state and state.panel
    return panel~=nil and panel.visible~=false
end

function Review.handleEscape(owner)
    if not Review.isOpen(owner) then return false end
    return Frame.requestClose(stateFor(owner).panel.card,"escape")
end

local function currentPages(owner)
    local state=stateFor(owner)
    if not state.result or not state.panel then return {} end
    local panel=state.panel
    local differences=state.entries or state.result.differences or {}
    local difference=differences[state.index]
    local fontRevision=TextLayout.fontRevision and TextLayout.fontRevision() or 0
    local fontHeight=TextLayout.getFontHeight(UIFont and UIFont.Small or 0)
    local locale=localeMarker()
    local resultRevision=state.result.revision or state.result.version or state.result.updatedAt
    local cache=state.pageCache
    if cache and cache.index==state.index and cache.width==panel.cardWidth
        and cache.height==panel.cardHeight and cache.visibleLines==state.visibleLines
        and cache.fontRevision==fontRevision and cache.fontHeight==fontHeight
        and cache.locale==locale and cache.result==state.result
        and cache.resultRevision==resultRevision and cache.difference==difference
        and cache.total==#differences then
        return cache.pages
    end
    if not difference then
        state.pageCache={index=state.index,width=panel.cardWidth,visibleLines=state.visibleLines,
            height=panel.cardHeight,fontRevision=fontRevision,fontHeight=fontHeight,
            locale=locale,result=state.result,resultRevision=resultRevision,difference=nil,total=#differences,
            pages=pagesFor({tr("UI_CML_ExportReview_Empty"),
                tr("UI_CML_ExportReview_Skipped",valueText(state.result.skipped or 0))},
                panel,state.visibleLines)}
        return state.pageCache.pages
    end
    local pages=pagesFor(buildLines(difference,state.index,#differences,state.result.skipped),
        panel,state.visibleLines)
    state.pageCache={index=state.index,width=panel.cardWidth,visibleLines=state.visibleLines,
        height=panel.cardHeight,fontRevision=fontRevision,fontHeight=fontHeight,
        locale=locale,result=state.result,resultRevision=resultRevision,difference=difference,total=#differences,
        pages=pages}
    return pages
end

local function syncButtons(owner)
    local state=stateFor(owner)
    local panel=state.panel
    if not panel then return end
    local total=#(state.entries or state.result.differences or {})
    local pages=currentPages(owner)
    if state.page>#pages then state.page=#pages end
    panel.previousItem:setEnable(total>1)
    panel.nextItem:setEnable(total>1)
    panel.previousPage:setEnable(state.page>1)
    panel.nextPage:setEnable(state.page<#pages)
    panel.confirm:setEnable(not state.accepted)
    panel._cmlSyncedPages=pages
end

function Review.step(owner,delta)
    local state=stateFor(owner)
    local total=#(state.entries or (state.result and state.result.differences) or {})
    if total<2 then return false end
    -- Kahlua uses a signed remainder for negative operands.
    state.index=((state.index-1+total+delta%total)%total)+1
    state.page=1
    syncButtons(owner)
    return true
end

function Review.stepPage(owner,delta)
    local state=stateFor(owner)
    if not state.panel then return false end
    local pages=currentPages(owner)
    local nextPage=state.page+delta
    if nextPage<1 or nextPage>#pages then return false end
    state.page=nextPage
    syncButtons(owner)
    return true
end

local function addButton(panel,x,y,width,title,callback,role,titleKey)
    local button=ISButton:new(x,y,width,panel.buttonHeight,"",panel.card,callback)
    button:initialise()
    TextLayout.attachFont(button,nil,true)
    button._cmlFullTitle=title
    button._cmlTitleKey=titleKey
    button:setTitle(TextLayout.truncateText(UIFont and UIFont.Small or 0,title,math.max(1,width-14)))
    ThemeControls.paint(button,role or "flat")
    if button.setTooltip and button.title~=title then button:setTooltip(title) end
    panel.card:addChild(button)
    return button
end

local function accept(owner)
    local state=stateFor(owner)
    if state.accepted then return false end
    state.accepted=true
    local callback=state.accept
    closePanel(owner)
    if type(callback)=="function" then return callback() end
    return true
end

local makePanel
-- Rebuild above the replacement share form only while its frozen preview is
-- still current. Disposing the old controls also invalidates queued clicks.
function Review.reflow(owner,refresh)
    local state=stateFor(owner)
    if not state.panel then return end
    local result,callback,index,page,entries=state.result,state.accept,state.index,state.page,state.entries
    closePanel(owner)
    if refresh and refresh()~=result then return end
    state.result,state.accept,state.index,state.page,state.entries=result,callback,index,page,entries
    if makePanel(owner) then syncButtons(owner) end
end

makePanel=function(owner)
    if not ISPanel or not ISButton then return nil end
    local ownerW=tonumber(owner.width) or 700
    local ownerH=tonumber(owner.height) or 360
    local font=UIFont and UIFont.Small or 0
    local fontHeight=TextLayout.getFontHeight(font)
    local width=math.max(1,math.min(640,ownerW-12))
    local height=math.min(540,ownerH-(ownerH>=340 and 16 or 0))
    local pad=width<500 and 8 or 12
    local inner=width-2*pad
    local gap=width<500 and 6 or 8
    local top=math.max(32,fontHeight+12)
    local compact=height<top+5*(fontHeight+8)+40
    local lineStep=fontHeight+(compact and 2 or 8)
    local controlGap=compact and 3 or 6
    local footerGap=compact and 6 or 14
    local bottom=compact and 3 or pad
    local bodyY=top+(compact and 1 or gap)
    local available=height-bodyY-lineStep-controlGap-footerGap-bottom-(compact and 1 or gap)
    local oneRow=available<3*(fontHeight+2)
    local rows=oneRow and 2 or 3
    if oneRow then available=available+controlGap;controlGap=0 end
    local buttonHeight=math.min(math.max(22,fontHeight+6),math.max(1,math.floor(available/rows)))
    local controlsY=height-bottom-rows*buttonHeight-controlGap-footerGap
    local x=math.max(0,math.floor((ownerW-width)/2))
    local y=math.max(0,math.floor((ownerH-height)/2))
    -- The full-size transparent panel blocks clicks and wheel input outside
    -- the centered card while keeping the caller's window usable afterwards.
    local panel=ISPanel:new(0,0,ownerW,ownerH)
    panel:initialise()
    TextLayout.attachFont(panel)
    panel.background=false
    local palette=Theme.current().colors
    panel.backgroundColor=Theme.copy(palette.content1)
    panel.borderColor=Theme.copy(palette.borderStrong)
    panel.buttonHeight=buttonHeight
    panel.cardX,panel.cardY,panel.cardWidth,panel.cardHeight=x,y,width,height
    panel._cmlOwnerWidth,panel._cmlOwnerHeight,panel._cmlFontHeight=ownerW,ownerH,fontHeight
    panel._owner=owner
    local swallow=function() return true end
    panel.onMouseDown,panel.onMouseUp=swallow,swallow
    panel.onRightMouseDown,panel.onRightMouseUp=swallow,swallow
    panel.onMouseWheel=swallow

    local state=stateFor(owner)
    local generation=state.generation
    local function active()
        return state.panel==panel and state.generation==generation and state.result~=nil
    end
    local card=ISPanel:new(x,y,width,height)
    card:initialise();card.background=false;card.border=false
    panel.card=card;panel:addChild(card)
    panel.bodyWidth=inner
    panel.inset=Theme.isClassic() and 0 or (compact and 4 or 8)
    if not Theme.isClassic() and inner>=math.max(392,19*fontHeight) then
        panel.column=math.floor((inner-gap)/2)
    end
    local function close()
        if active() then return Review.close(owner) end
    end
    local buttonWidth=math.max(1,math.floor((inner-gap)/2))
    local navWidth=oneRow and math.max(1,math.floor((inner-3*gap)/4)) or buttonWidth
    local cardButtonY=controlsY
    local pageY=oneRow and controlsY or controlsY+buttonHeight+controlGap
    local pageX=oneRow and pad+2*(navWidth+gap) or pad
    local footerY=pageY+buttonHeight+footerGap
    panel.previousItem=addButton(panel,pad,cardButtonY,navWidth,tr("UI_CML_ExportReview_PreviousItem"),
        function() if active() then Review.step(owner,-1) end end,nil,"UI_CML_ExportReview_PreviousItem")
    panel.nextItem=addButton(panel,pad+navWidth+gap,cardButtonY,navWidth,tr("UI_CML_ExportReview_NextItem"),
        function() if active() then Review.step(owner,1) end end,nil,"UI_CML_ExportReview_NextItem")
    panel.previousPage=addButton(panel,pageX,pageY,navWidth,tr("UI_CML_ExportReview_PreviousPage"),
        function() if active() then Review.stepPage(owner,-1) end end,nil,"UI_CML_ExportReview_PreviousPage")
    panel.nextPage=addButton(panel,pageX+navWidth+gap,pageY,navWidth,tr("UI_CML_ExportReview_NextPage"),
        function() if active() then Review.stepPage(owner,1) end end,nil,"UI_CML_ExportReview_NextPage")
    if oneRow then
        panel.previousItem:setTitle("<<");panel.nextItem:setTitle(">>")
        panel.previousPage:setTitle("<");panel.nextPage:setTitle(">")
    end
    panel.confirm=addButton(panel,pad+buttonWidth+gap,footerY,buttonWidth,tr("UI_CML_ExportReview_Confirm"),
        function() if active() then return accept(owner) end end,"primary","UI_CML_ExportReview_Confirm")
    panel.closeBtn=addButton(panel,pad,footerY,buttonWidth,tr("UI_CML_ExportReview_Close"),
        function() if active() then return Frame.requestClose(card,"cancel") end end,nil,"UI_CML_ExportReview_Close")
    state.visibleLines=math.max(1,math.floor((controlsY-bodyY-(compact and 1 or gap))/lineStep))
    panel._cmlButtonRevision=TextLayout.fontRevision and TextLayout.fontRevision() or 0
    panel._cmlButtonLocale=localeMarker()
    local themeRevision=Theme.revision()
    panel.prerender=function(p)
        if not active() then return end
        local resizedWidth=tonumber(owner.width) or 700
        local resizedHeight=tonumber(owner.height) or 360
        local resizedFontHeight=TextLayout.getFontHeight(font)
        if resizedWidth~=p._cmlOwnerWidth or resizedHeight~=p._cmlOwnerHeight
            or resizedFontHeight~=p._cmlFontHeight or themeRevision~=Theme.revision()
            or p._cmlButtonRevision~=TextLayout.fontRevision() or p._cmlButtonLocale~=localeMarker() then
            Review.reflow(owner)
            return
        end
        ISPanel.prerender(p)
        local palette=Theme.current().colors
        if type(p.drawRect)=="function" then
            p:drawRect(0,0,ownerW,ownerH,.36,0,0,0)
            p:drawRect(x,y,width,height,1,palette.content1.r,palette.content1.g,palette.content1.b)
        end
    end
    local function drawRow(p,text,left,yy,w,tone,measured)
        local colors=Theme.current().colors
        local ink=colors.fgPrimary
        local inset=panel.inset
        if inset>0 then
            if tone=="draft" or tone=="result" then
                local fill=colors.content1
                p:drawRect(left,yy,w,lineStep,1,fill.r,fill.g,fill.b)
                local edge=tone=="draft" and colors.accent or colors.success
                p:drawRect(left,yy,2,lineStep,1,edge.r,edge.g,edge.b)
            elseif tone and text~="" then
                local color=colors[tone]
                local bg={r=color.r,g=color.g,b=color.b,a=.18}
                Assets.drawNinePatch(p,"media/ui/cml/widgets/pill_track_b42_9patch.png",left,yy,
                    math.min(w,measured+2*inset),lineStep-2,bg,{fallbackColor=bg})
            end
        end
        p:drawText(text,left+inset,yy+math.floor((lineStep-fontHeight)/2),ink.r,ink.g,ink.b,1,font)
    end
    function card:prerender()
        if not active() then return end
        local pages=currentPages(owner)
        if panel._cmlSyncedPages~=pages then syncButtons(owner) end
        for index,line in ipairs(pages[state.page] or {}) do
            local yy=bodyY+(index-1)*lineStep
            drawRow(self,line.text,pad,yy,line.right and panel.column or inner,line.tone,line.w)
            if line.right then drawRow(self,line.right,pad+panel.column+gap,yy,panel.column,"result") end
        end
    end
    local function heading()
        local total=#(state.entries or state.result.differences)
        local pages=currentPages(owner)
        if panel._cmlSyncedPages~=pages then syncButtons(owner) end
        local key=table.concat({state.index,total,state.page,#pages},":")
        if not state.headingCache or state.headingCache.key~=key then
            local page=tr("UI_CML_ExportReview_Page",state.page,#pages)
            local count=tr("UI_CML_ExportReview_Count",total==0 and 0 or state.index,total)
            local title=tr("UI_CML_ExportReview_Heading").."  "..count.."  "..page
            local room=card._cmlFrame.layout.title.w
            if TextLayout.measureTextWidth(font,title)>room then
                title=tr("UI_CML_ExportReview_Title",total==0 and 0 or state.index,total).."  "..page
            end
            if TextLayout.measureTextWidth(font,title)>room then title=count.."  "..page end
            if TextLayout.measureTextWidth(font,title)>room then title=page end
            state.headingCache={key=key,title=title}
        end
        return state.headingCache.title
    end
    Frame.attachPopup(card,{key="exportReview",session=owner.map or owner,placement="anchored",
        pad=pad,getTitle=heading,onClose=close,footerHeight=height-footerY+math.floor(footerGap/2)})
    if type(owner.addChild)~="function" then return nil end
    Util.coverForm(owner,panel)
    owner:addChild(panel)
    state.panel=panel
    return panel
end

function Review.open(owner,result,acceptCallback)
    if type(owner)~="table" or type(result)~="table" or type(result.differences)~="table" then return false end
    local state=stateFor(owner)
    if state.panel then return true end
    state.generation=(state.generation or 0)+1
    state.result=result
    -- Review dropped geometry too. Keep the signed preview untouched so
    -- Mixed.confirm can still compare it with a fresh export byte for byte.
    if result.skippedItems and #result.skippedItems>0 then
        state.entries={}
        for _,item in ipairs(result.differences) do state.entries[#state.entries+1]=item end
        for _,item in ipairs(result.skippedItems) do
            state.entries[#state.entries+1]={itemId=item.itemId,kind=item.kind,reason=item.reason,omitted=true}
        end
    end
    state.accept=acceptCallback
    state.index=1
    state.page=1
    state.accepted=false
    state.pageCache=nil
    state.headingCache=nil
    local panel=makePanel(owner)
    if not panel then return false end
    syncButtons(owner)
    return true
end

return Review
