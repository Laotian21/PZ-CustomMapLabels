-- Incremental pack conflict review controls.
-- State is owned by the export window and never changes pack data directly.
local UI={}
local Util=require("CML_Packs_UIUtil")
local Theme=require("CML_Theme")
local Cards=require("CML_ResultCards")

local ACTION_REPLACE="replace"
local ACTION_SKIP="skip"
local ACTION_COEXIST="coexist"

local function text(key,...)
    if type(getText)=="function" then
        local ok,value=pcall(getText,key,...)
        if ok and type(value)=="string" then return value end
    end
    return key
end

local function itemText(item)
    if type(item)~="table" then return "" end
    local value=item.kind=="text" and item.text or item.symbolId
    if type(value)~="string" then value=tostring(item.kind or "") end
    return (value:gsub("[%c]", " "))
end

local function contextKey(owner,entry,region)
    local parts={}
    local function atom(v)
        if v==nil then return "n;" end
        local kind=type(v)
        if kind=="string" then return "s"..#v..":"..v..";" end
        if kind=="number" or kind=="boolean" then return kind..":"..tostring(v)..";" end
        return kind..":"..tostring(v)..";"
    end
    local function add(v) parts[#parts+1]=atom(v) end
    add(owner.targetMode);add(owner.selectedBasePackIdx);add(owner.selectedBaseRegionIdx)
    add(owner.sourceMode);add(owner.fullMapMode);add(owner.includeShared);add(owner.frozenOps)
    add(entry and entry.packId);add(region and region.id)
    local fields={"kind","x","y","text","symbolId","layerID","r","g","b","a","hasColor","scale","rotation","anchorX","anchorY","matchPerspective","applyZoom","minZoom","maxZoom","sourceKey","originKey","sourceId","originId","regionId","regionID","targetRegionId","areaId","locked","readOnly","readonly","canClientModify","lockedBy"}
    local function addItems(items)
        items=type(items)=="table" and items or {}
        add(#items)
        for i,item in ipairs(items) do
            add(i);add(type(item));if type(item)=="table" then
                for _,key in ipairs(fields) do
                    add(item[key])
                end
            end
        end
    end
    addItems(region and region.symbols);addItems(owner.playerScan and owner.playerScan.items)
    return table.concat(parts)
end

local function stateFor(owner)
    owner._cmlConflictState=owner._cmlConflictState or {
        decisions={},revision=0,rows={},focusPlayerIndex=nil,targetByPlayer={},
    }
    return owner._cmlConflictState
end

local function rowList(state,merged)
    local rows={}
    for _,decision in ipairs((merged and merged.decisions) or {}) do
        if type(decision.playerIndex)=="number" and type(decision.player)=="table"
            and #(decision.candidates or {})>0
            and (decision.action~="replace" or decision.automatic==false) then
            rows[#rows+1]=decision
        end
    end
    return rows
end

local function getFocused(state)
    for index,row in ipairs(state.rows or {}) do
        if row.playerIndex==state.focusPlayerIndex then return row,index end
    end
    return state.rows and state.rows[1] or nil,1
end

local function currentTarget(owner,state,row)
    if not row then return nil,nil end
    local candidates=row.candidates or {}
    local wanted=state.targetByPlayer[row.playerIndex]
    if wanted==nil and row.baseSourceIndex~=nil then wanted=row.baseSourceIndex end
    if wanted~=nil then
        for index,sourceIndex in ipairs(candidates) do
            if sourceIndex==wanted then
                state.targetByPlayer[row.playerIndex]=sourceIndex
                return sourceIndex,index
            end
        end
    end
    if #candidates>0 then
        state.targetByPlayer[row.playerIndex]=candidates[1]
        return candidates[1],1
    end
    return nil,nil
end

local function syncButtons(owner)
    local state=stateFor(owner)
    local button=owner.conflictReviewBtn
    if not button then return end
    local count=#(state.rows or {})
    button:setTitle(text("UI_CML_Conflict_Review",count))
    if button.setEnable then
        button:setEnable(owner.targetMode=="update" and owner.sourceMode=="merge_pack" and count>0)
    end
end

function UI.prepare(owner,entry,region)
    local state=stateFor(owner)
    -- Only incremental merges accept per-candidate choices. Avoid scanning
    -- every symbol again for an ordinary full-map export.
    local key=owner.targetMode=="update" and owner.sourceMode=="merge_pack" and contextKey(owner,entry,region) or false
    if state.contextKey~=key then
        state.contextKey=key
        state.decisions={}
        state.targetByPlayer={}
        state.focusPlayerIndex=nil
        state.rows={}
        state.revision=state.revision+1
        UI.close(owner)
    end
    syncButtons(owner)
    return state
end

function UI.getDecisions(owner)
    return stateFor(owner).decisions
end

function UI.revision(owner)
    return stateFor(owner).revision
end

function UI.syncButton(owner)
    syncButtons(owner)
end

function UI.refresh(owner,merged)
    local state=stateFor(owner)
    local previous=state.focusPlayerIndex
    state.rows=state.contextKey and rowList(state,merged) or {}
    local found=false
    for _,row in ipairs(state.rows) do
        if row.playerIndex==previous then found=true;break end
    end
    if not found then state.focusPlayerIndex=state.rows[1] and state.rows[1].playerIndex or nil end
    syncButtons(owner)
    local panel=state.panel
    if panel and panel.setVisible then panel:setVisible(true) end
end

function UI.isOpen(owner)
    local state=owner and owner._cmlConflictState
    return state and state.panel~=nil or false
end
function UI.isLocating(owner)
    local state=owner and owner._cmlConflictState
    return state and state.locator~=nil or false
end
local function describe(item)
    if not item then return text("UI_CML_Conflict_Unavailable") end
    return text("UI_CML_Conflict_Point",itemText(item),tostring(item.x),tostring(item.y))
end
local function returnToReview(owner)
    local state=stateFor(owner)
    local p=state.locator
    if not p then return false end
    state.locator=nil
    Cards.dismiss(p.back)
    p:setVisible(false)
    p.map:removeChild(p)
    if p.map.mapAPI==p.mapAPI and p.cx and p.cy then
        pcall(function()
            if p.zoom then p.mapAPI:setZoom(p.zoom) end
            p.mapAPI:centerOn(p.cx,p.cy)
        end)
    end
    if state.panel then
        owner:setVisible(true)
        if owner.bringToTop then owner:bringToTop() end
    end
    return true
end
-- Keep the export form and its pending choices alive behind a temporary
-- map overlay. The crosshair is drawn in UI space and is never a symbol.
local function locate(owner,item)
    local ui=owner.mapUI
    local api=ui and ui.mapAPI
    local state=stateFor(owner)
    if not api or not api.centerOn or not item or type(item.x)~="number" or type(item.y)~="number"
        or not state.panel or state.locator then return false end
    if not ui.addChild or not ui.removeChild or not owner.setVisible or not ui.width or not ui.height then
        return pcall(function() api:centerOn(item.x,item.y) end)
    end
    local p=ISPanel:new(0,0,ui.width,ui.height)
    p:initialise()
    p.background,p.map,p.mapAPI=false,ui,api
    if api.getCenterWorldX and api.getCenterWorldY then
        p.cx,p.cy=api:getCenterWorldX(),api:getCenterWorldY()
    end
    if not pcall(function() api:centerOn(item.x,item.y) end) then return false end
    -- At country scale adjacent floors are invisible. Zoom temporarily and
    -- return to the exact working area on leaving the location preview.
    if p.cx and p.cy and api.getZoomF and api.setZoom then
        local zoom=api:getZoomF()
        if type(zoom)=="number" and zoom<17 then
            p.zoom=zoom
            pcall(function() api:setZoom(17);api:centerOn(item.x,item.y) end)
        end
    end
    local label=text("UI_CML_Conflict_Return").."  "..describe(item)
    local font=UIFont.Small
    local h=math.max(30,Util.getFontHeight(font)+12)
    local width=math.min(ui.width-20,math.max(240,Util.measureTextWidth(font,label)+28))
    local back=ISButton:new(math.floor((ui.width-width)/2),8,width,h,"",p,function()
        if state.locator==p then returnToReview(owner) end
    end)
    back:initialise();back:setTitle(Util.truncateText(font,label,width-16))
    Util.paint(back,"primary");p:addChild(back);p.back=back
    local function swallow() return true end
    p.onMouseDown,p.onMouseUp,p.onRightMouseDown,p.onRightMouseUp,p.onMouseWheel=swallow,swallow,swallow,swallow,swallow
    function p:render()
        if state.locator~=self then return end
        if self.width~=ui.width or self.height~=ui.height then returnToReview(owner);return end
        Cards.drawPoint(self,item)
    end
    ui:addChild(p);state.locator=p
    owner:setVisible(false)
    if p.bringToTop then p:bringToTop() end
    return true
end

local function closePanel(owner)
    returnToReview(owner)
    local state=stateFor(owner)
    local panel=state.panel
    if not panel then return false end
    state.panel=nil
    Util.uncoverForm(panel)
    if type(panel.setVisible)=="function" then panel:setVisible(false) end
    if owner.removeChild then pcall(function() owner:removeChild(panel) end) end
    return true
end

function UI.close(owner)
    return closePanel(owner)
end

local function findSourceItem(owner,sourceIndex)
    local region=owner.getSelectedBaseRegion and owner:getSelectedBaseRegion() or nil
    local symbols=region and region.symbols or {}
    return sourceIndex and symbols[sourceIndex] or nil
end

local function setAction(owner,action)
    local state=stateFor(owner)
    local row=getFocused(state)
    if not row then return false end
    local decision={action=action}
    if action==ACTION_REPLACE then
        local sourceIndex=currentTarget(owner,state,row)
        if not sourceIndex then return false end
        decision.baseSourceIndex=sourceIndex
    end
    state.decisions[row.playerIndex]=decision
    state.focusPlayerIndex=row.playerIndex
    state.revision=state.revision+1
    if owner.invalidateOverwriteConfirm then owner:invalidateOverwriteConfirm() end
    if owner.recomputeEffectiveExport then owner:recomputeEffectiveExport() end
    return true
end

local function buildPanel(owner)
    if not ISPanel or not ISButton then return nil end
    local state=stateFor(owner)
    state.detailOffset=0
    local ownerW=math.max(1,tonumber(owner.width) or 700)
    local ownerH=math.max(1,tonumber(owner.height) or 360)
    local font=UIFont and UIFont.Small or 0
    local fontHeight=math.max(12,Util.getFontHeight(font))
    local lineH=fontHeight+4
    local buttonH=fontHeight+10
    local cardWidth=math.max(1,math.min(680,ownerW-12))
    local desiredHeight=40+lineH*2+12+buttonH*3+18
    local cardHeight=math.max(1,math.min(desiredHeight,ownerH-24))
    local cardX=math.max(0,math.floor((ownerW-cardWidth)/2))
    local cardY=math.max(0,math.floor((ownerH-cardHeight)/2))
    local colors=Theme.current().colors
    local panel=ISPanel:new(0,0,ownerW,ownerH)
    panel:initialise()
    panel.background=false
    panel.backgroundColor=Theme.copy(colors.content1)
    panel.borderColor=Theme.copy(colors.borderStrong)
    local themeRevision=Theme.revision()
    panel.cardX,panel.cardY=cardX,cardY
    panel.cardWidth,panel.cardHeight=cardWidth,cardHeight
    panel.buttonHeight=buttonH
    panel._owner=owner

    -- The full-size layer terminates pointer and wheel input before it can
    -- reach the export form or a scrolling parent window.
    local swallow=function() return true end
    panel.onMouseDown,panel.onMouseUp=swallow,swallow
    panel.onRightMouseDown,panel.onRightMouseUp=swallow,swallow
    panel.onMouseWheel=function(_,delta)
        local layout=panel._detailLines or {}
        local visible=panel._detailVisible or 1
        local maxOffset=math.max(0,#layout-visible)
        local direction=tonumber(delta) or 0
        state.detailOffset=math.max(0,math.min(maxOffset,(state.detailOffset or 0)-direction))
        return true
    end
    panel.isModal=true

    local function addButton(px,py,pw,label,callback)
        local short=label
        if type(getTextManager)=="function" then
            short=Util.truncateText(font,label,math.max(1,pw-16)) or label
        end
        local b=ISButton:new(px,py,pw,buttonH,short,panel,function()
            if state.panel==panel and not state.locator then return callback() end
        end)
        if Util.captionHint then Util.captionHint(b,short,label) else b.tooltip=label end
        Util.paint(b,"flat")
        b:initialise()
        panel:addChild(b)
        return b
    end
    local gap=4
    local pad=8
    local headerH=40+lineH*2
    local availableButtons=math.max(60,cardHeight-headerH-12)
    buttonH=math.max(20,math.min(buttonH,math.floor((availableButtons-gap*2)/3)))
    panel.buttonHeight=buttonH
    local buttonRowH=buttonH+gap
    local row1Y=cardY+headerH
    local row2Y=row1Y+buttonRowH
    local row3Y=row2Y+buttonRowH
    local rowW=cardWidth-pad*2
    local smallW=math.max(1,math.floor((rowW-gap*2)/3))
    panel.prevConflict=addButton(cardX+pad,row1Y,smallW,text("UI_CML_Conflict_Previous"),function() UI.stepConflict(owner,-1) end)
    panel.nextConflict=addButton(cardX+pad+smallW+gap,row1Y,smallW,text("UI_CML_Conflict_Next"),function() UI.stepConflict(owner,1) end)
    panel.locatePlayer=addButton(cardX+pad+(smallW+gap)*2,row1Y,smallW,text("UI_CML_Conflict_LocatePlayer"),function() UI.locatePlayer(owner) end)
    panel.prevTarget=addButton(cardX+pad,row2Y,smallW,text("UI_CML_Conflict_PreviousTarget"),function() UI.stepTarget(owner,-1) end)
    panel.nextTarget=addButton(cardX+pad+smallW+gap,row2Y,smallW,text("UI_CML_Conflict_NextTarget"),function() UI.stepTarget(owner,1) end)
    panel.locateTarget=addButton(cardX+pad+(smallW+gap)*2,row2Y,smallW,text("UI_CML_Conflict_LocateTarget"),function() UI.locateTarget(owner) end)
    local actionW=math.max(1,math.floor((rowW-gap*3)/4))
    panel.replace=addButton(cardX+pad,row3Y,actionW,text("UI_CML_Conflict_Replace"),function() setAction(owner,ACTION_REPLACE) end)
    panel.skip=addButton(cardX+pad+actionW+gap,row3Y,actionW,text("UI_CML_Conflict_Skip"),function() setAction(owner,ACTION_SKIP) end)
    panel.coexist=addButton(cardX+pad+(actionW+gap)*2,row3Y,actionW,text("UI_CML_Conflict_Coexist"),function() setAction(owner,ACTION_COEXIST) end)
    panel.closeBtn=addButton(cardX+pad+(actionW+gap)*3,row3Y,actionW,text("UI_CML_Conflict_Close"),function() UI.close(owner) end)
    panel.prerender=function(p)
        ISPanel.prerender(p)
        if themeRevision~=Theme.revision() then
            themeRevision=Theme.revision()
            colors=Theme.current().colors
            p.backgroundColor=Theme.copy(colors.content1)
            p.borderColor=Theme.copy(colors.borderStrong)
        end
        if type(p.drawRect)=="function" then
            p:drawRect(0,0,ownerW,ownerH,.35,0,0,0)
            p:drawRect(cardX,cardY,cardWidth,cardHeight,1,colors.content1.r,colors.content1.g,colors.content1.b)
        end
        if type(p.drawRectBorder)=="function" then
            p:drawRectBorder(cardX,cardY,cardWidth,cardHeight,colors.borderStrong.a,
                colors.borderStrong.r,colors.borderStrong.g,colors.borderStrong.b)
        end
        local row=getFocused(state)
        local fg=colors.fgPrimary or {r=0.92,g=0.94,b=0.97,a=1}
        local sub=colors.fgSecondary or {r=0.76,g=0.84,b=0.94,a=1}
        if not row then
            p:drawText(text("UI_CML_Conflict_Empty"),cardX+10,cardY+12,fg.r,fg.g,fg.b,fg.a or 1,font)
            return
        end
        local sourceIndex,targetIndex=currentTarget(owner,state,row)
        local _,rowIndex=getFocused(state)
        local candidateCount=#(row.candidates or {})
        if panel.prevConflict.setEnable and (panel._rows~=#state.rows or panel._targets~=candidateCount) then
            panel._rows,panel._targets=#state.rows,candidateCount
            panel.prevConflict:setEnable(#state.rows>1);panel.nextConflict:setEnable(#state.rows>1)
            panel.prevTarget:setEnable(candidateCount>1);panel.nextTarget:setEnable(candidateCount>1)
        end
        local playerLabel=itemText(row.player)
        panel.currentItemText=playerLabel
        panel.currentReason=row.reason
        local reasonKey="UI_CML_Conflict_Reason_"..tostring(row.reason or "no_exact_payload")
        local why=text(reasonKey)
        if why==reasonKey then why=text("UI_CML_Conflict_Reason_revision_changed") end
        local line=text("UI_CML_Conflict_Item",rowIndex or 1,#state.rows,describe(row.player),why)
        local targetLine=text("UI_CML_Conflict_Target",targetIndex or 0,candidateCount,describe(findSourceItem(owner,sourceIndex)))
        local layoutKey=line.."\0"..targetLine.."\0"..tostring(cardWidth).."\0"..tostring(fontHeight)
        if panel._detailKey~=layoutKey then
            local maxLines=math.max(1,#line+#targetLine+2)
            local lines=Util.wrapTextLines(font,line,cardWidth-20,maxLines)
            local contentLineCount=#lines
            for _,part in ipairs(Util.wrapTextLines(font,targetLine,cardWidth-20,maxLines)) do
                lines[#lines+1]=part
            end
            panel._detailKey,panel._detailLines=layoutKey,lines
            panel._detailTargetFirst=contentLineCount+1
            panel._detailTargetLast=#lines
        end
        local details=panel._detailLines or {}
        local visible=math.max(1,math.floor((row1Y-cardY-14)/lineH))
        panel._detailVisible=visible
        local maxOffset=math.max(0,#details-visible)
        state.detailOffset=math.max(0,math.min(maxOffset,state.detailOffset or 0))
        panel.detailPage=state.detailOffset+1
        panel.detailPageCount=maxOffset+1
        for offset=1,visible do
            local detailIndex=(state.detailOffset or 0)+offset
            local detail=details[detailIndex]
            if not detail then break end
            local ink=detailIndex>=(panel._detailTargetFirst or #details+1) and sub or fg
            p:drawText(detail,cardX+10,cardY+12+(offset-1)*lineH,ink.r,ink.g,ink.b,ink.a or 1,font)
        end
    end
    Util.coverForm(owner,panel)
    owner:addChild(panel)
    if type(panel.bringToTop)=="function" then pcall(function() panel:bringToTop() end) end
    state.panel=panel
    return panel
end

function UI.open(owner)
    local state=stateFor(owner)
    if state.panel then return true end
    if #state.rows==0 then return false end
    local panel=buildPanel(owner)
    if not panel then return false end
    return true
end

function UI.handleEscape(owner)
    return returnToReview(owner) or closePanel(owner)
end

function UI.stepConflict(owner,delta)
    local state=stateFor(owner)
    if #state.rows==0 then return false end
    local _,index=getFocused(state)
    index=((index or 1)-1+delta)%#state.rows+1
    state.focusPlayerIndex=state.rows[index].playerIndex
    state.detailOffset=0
    return true
end

function UI.stepTarget(owner,delta)
    local state=stateFor(owner)
    local row=getFocused(state)
    if not row then return false end
    local candidates=row.candidates or {}
    if #candidates==0 then return false end
    local _,index=currentTarget(owner,state,row)
    index=((index or 1)-1+delta)%#candidates+1
    state.targetByPlayer[row.playerIndex]=candidates[index]
    state.detailOffset=0
    return true
end

function UI.locatePlayer(owner)
    local row=getFocused(stateFor(owner))
    if row then return locate(owner,row.player) end
    return false
end

function UI.locateTarget(owner)
    local state=stateFor(owner)
    local row=getFocused(state)
    if not row then return false end
    local sourceIndex=currentTarget(owner,state,row)
    local item=findSourceItem(owner,sourceIndex)
    if item then return locate(owner,item) end
    return false
end

return UI
