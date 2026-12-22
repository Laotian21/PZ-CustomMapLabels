-- Review a standard-pack simplification before the caller commits the export.
local Review={}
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
        local safe=value:gsub("\r\n","\\n"):gsub("\n","\\n"):gsub("\r","\\r"):gsub("\t","\\t")
        return (safe:gsub("[%c]"," "))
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

local function pagesFor(lines,width,visibleLines)
    local font=UIFont and UIFont.Small or 0
    local maxWidth=math.max(1,width-20)
    local wrapped={}
    for _,line in ipairs(lines) do
        local safe=valueText(line)
        local maxLines=math.max(1,#TextLayout.splitChars(safe)+1)
        local parts=TextLayout.wrapTextLines(font,safe,maxWidth,maxLines)
        for _,part in ipairs(parts) do wrapped[#wrapped+1]=part end
    end
    local pages={}
    local page={}
    for _,line in ipairs(wrapped) do
        page[#page+1]=line
        if #page>=visibleLines then pages[#pages+1]=page;page={} end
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
    Util.uncoverForm(panel)
    state.generation=(state.generation or 0)+1
    state.result=nil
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
    return Review.close(owner)
end

local function currentPages(owner)
    local state=stateFor(owner)
    if not state.result or not state.panel then return {} end
    local panel=state.panel
    local differences=state.result.differences or {}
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
                panel.cardWidth,state.visibleLines)}
        return state.pageCache.pages
    end
    local pages=pagesFor(buildLines(difference,state.index,#differences,state.result.skipped),
        panel.cardWidth,state.visibleLines)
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
    local total=#(state.result.differences or {})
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
    local total=#((state.result and state.result.differences) or {})
    if total<2 then return false end
    state.index=((state.index-1+delta)%total)+1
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
    local button=ISButton:new(x,y,width,panel.buttonHeight,"",panel,callback)
    button:initialise()
    TextLayout.attachFont(button,nil,true)
    button._cmlFullTitle=title
    button._cmlTitleKey=titleKey
    button:setTitle(TextLayout.truncateText(UIFont and UIFont.Small or 0,title,math.max(1,width-14)))
    ThemeControls.paint(button,role or "flat")
    panel:addChild(button)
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

local function makePanel(owner)
    if not ISPanel or not ISButton then return nil end
    local ownerW=tonumber(owner.width) or 700
    local ownerH=tonumber(owner.height) or 360
    local font=UIFont and UIFont.Small or 0
    local fontHeight=TextLayout.getFontHeight(font)
    local lineStep=fontHeight+2
    local width=math.max(1,math.min(640,ownerW-12))
    local controlGap=3
    local controlRows=3
    local gaps=(controlRows-1)*controlGap
    local available=math.floor((ownerH-2*lineStep-gaps-2)/controlRows)
    local buttonHeight=math.min(math.max(22,fontHeight+6),math.max(1,available))
    local controlsH=controlRows*buttonHeight+gaps
    local minimumHeight=2*lineStep+2+controlsH
    local height=math.min(math.max(488,minimumHeight),ownerH,math.max(ownerH-24,minimumHeight))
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
    local gap=4
    local pad=8
    local buttonWidth=math.max(1,math.floor((width-pad*2-gap)/2))
    local controlsY=height-2-controlsH
    local cardButtonY=y+controlsY
    panel.previousItem=addButton(panel,x+pad,cardButtonY,buttonWidth,tr("UI_CML_ExportReview_PreviousItem"),
        function() if active() then Review.step(owner,-1) end end,nil,"UI_CML_ExportReview_PreviousItem")
    panel.nextItem=addButton(panel,x+pad+buttonWidth+gap,cardButtonY,buttonWidth,tr("UI_CML_ExportReview_NextItem"),
        function() if active() then Review.step(owner,1) end end,nil,"UI_CML_ExportReview_NextItem")
    panel.previousPage=addButton(panel,x+pad,cardButtonY+buttonHeight+controlGap,buttonWidth,tr("UI_CML_ExportReview_PreviousPage"),
        function() if active() then Review.stepPage(owner,-1) end end,nil,"UI_CML_ExportReview_PreviousPage")
    panel.nextPage=addButton(panel,x+pad+buttonWidth+gap,cardButtonY+buttonHeight+controlGap,buttonWidth,tr("UI_CML_ExportReview_NextPage"),
        function() if active() then Review.stepPage(owner,1) end end,nil,"UI_CML_ExportReview_NextPage")
    panel.confirm=addButton(panel,x+pad,cardButtonY+2*(buttonHeight+controlGap),buttonWidth,tr("UI_CML_ExportReview_Confirm"),
        function() if active() then return accept(owner) end end,"primary","UI_CML_ExportReview_Confirm")
    panel.closeBtn=addButton(panel,x+pad+buttonWidth+gap,cardButtonY+2*(buttonHeight+controlGap),buttonWidth,tr("UI_CML_ExportReview_Close"),
        function() if active() then return Review.close(owner) end end,nil,"UI_CML_ExportReview_Close")
    state.visibleLines=math.max(1,math.floor((controlsY-(fontHeight+2))/lineStep))
    panel._cmlButtonRevision=TextLayout.fontRevision and TextLayout.fontRevision() or 0
    panel._cmlButtonLocale=localeMarker()
    panel.prerender=function(p)
        if not active() then return end
        local resizedWidth=tonumber(owner.width) or 700
        local resizedHeight=tonumber(owner.height) or 360
        local resizedFontHeight=TextLayout.getFontHeight(font)
        if resizedWidth~=p._cmlOwnerWidth or resizedHeight~=p._cmlOwnerHeight
            or resizedFontHeight~=p._cmlFontHeight then
            local result,callback,index,page=state.result,state.accept,state.index,state.page
            closePanel(owner)
            state.result,state.accept,state.index,state.page=result,callback,index,page
            state.accepted=false
            local replacement=makePanel(owner)
            if replacement then
                state.panel=replacement
                syncButtons(owner)
            end
            return
        end
        ISPanel.prerender(p)
        local palette=Theme.current().colors
        if type(p.drawRect)=="function" then
            p:drawRect(0,0,ownerW,ownerH,.36,0,0,0)
            p:drawRect(x,y,width,height,1,palette.content1.r,palette.content1.g,palette.content1.b)
        end
        if type(p.drawRectBorder)=="function" then
            p:drawRectBorder(x,y,width,height,palette.borderStrong.a,palette.borderStrong.r,
                palette.borderStrong.g,palette.borderStrong.b)
        end
        if not active() then return end
        local total=#(state.result.differences or {})
        local pages=currentPages(owner)
        local current=pages[state.page] or {}
        local pageCache=state.pageCache
        local fontRevision=pageCache and pageCache.fontRevision
            or (TextLayout.fontRevision and TextLayout.fontRevision() or 0)
        local locale=pageCache and pageCache.locale or localeMarker()
        if p._cmlButtonRevision~=fontRevision or p._cmlButtonLocale~=locale then
            p._cmlButtonRevision=fontRevision
            p._cmlButtonLocale=locale
            for _,button in ipairs({p.previousItem,p.nextItem,p.previousPage,p.nextPage,p.confirm,p.closeBtn}) do
                if button._cmlTitleKey then button._cmlFullTitle=tr(button._cmlTitleKey) end
                button:setTitle(TextLayout.truncateText(font,button._cmlFullTitle,math.max(1,button.width-14)))
            end
        end
        local colors=palette
        local fontHeight=pageCache and pageCache.fontHeight or TextLayout.getFontHeight(font)
        local headingKey=table.concat({state.index,total,state.page,#pages,width,fontRevision,fontHeight,locale},":")
        local headings=state.headingCache
        if not headings or headings.key~=headingKey then
            local pageWidth=math.min(math.max(1,width-pad*2),
                math.ceil(TextLayout.measureTextWidth(font,tr("UI_CML_ExportReview_Page",state.page,#pages))))
            local titleWidth=math.max(1,width-pad*3-pageWidth)
            headings={key=headingKey,
                title=TextLayout.truncateText(font,tr("UI_CML_ExportReview_Title",state.index,total),titleWidth),
                page=TextLayout.truncateText(font,tr("UI_CML_ExportReview_Page",state.page,#pages),pageWidth),
                pageWidth=pageWidth}
            state.headingCache=headings
        end
        local title,pageLabel=headings.title,headings.page
        p:drawText(title,x+pad,y,colors.fgPrimary.r,colors.fgPrimary.g,colors.fgPrimary.b,1,font)
        p:drawText(pageLabel,x+width-pad-headings.pageWidth,y,
            colors.fgSecondary.r,colors.fgSecondary.g,colors.fgSecondary.b,1,font)
        for index,line in ipairs(current) do
            p:drawText(line,x+pad,y+lineStep+(index-1)*lineStep,
                colors.fgPrimary.r,colors.fgPrimary.g,colors.fgPrimary.b,1,font)
        end
        if p._cmlSyncedPages~=pages then syncButtons(owner) end
    end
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
