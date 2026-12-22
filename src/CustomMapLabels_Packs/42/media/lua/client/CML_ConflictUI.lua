-- Incremental pack conflict review controls.
-- State is owned by the export window and never changes pack data directly.
local UI={}
local Util=require("CML_Packs_UIUtil")
local Theme=require("CML_Theme")
local Cards=require("CML_ResultCards")
local Frame=require("CML_DialogFrame")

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
    if panel then panel._detailKey=nil end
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
function UI.frontTarget(owner)
    local state=owner and owner._cmlConflictState
    return state and (state.locator or state.panel) or owner
end
local function swallow() return true end
local function block(panel)
    panel.isModal=true
    panel.onMouseDown,panel.onMouseUp,panel.onMouseWheel=swallow,swallow,swallow
    panel.onRightMouseDown,panel.onRightMouseUp,panel.onMouseMove=swallow,swallow,swallow
end
local function release(p)
    if p.dragging and p.setCapture then p:setCapture(false) end
    p.dragging=nil
    for _,b in ipairs(p.buttons or {}) do Cards.dismiss(b) end
    Cards.dismiss(p.closeButton)
end
local function show(p)
    p:setVisible(true)
    if p.bringToTop then p:bringToTop() end
end
local function current(owner,panel)
    return owner.mapUI==panel.map and panel.map.mapAPI==panel.api and
        (not owner.session or owner.session.exportModal==owner)
end
local function leaveLocator(owner,resume)
    local state=stateFor(owner)
    local p=state.locator
    if not p then return false end
    state.locator=nil
    Cards.dismiss(p.back)
    p:setVisible(false)
    pcall(p.map.removeChild,p.map,p)
    if owner.mapUI==p.map and p.map.mapAPI==p.mapAPI then
        if p.zoom then pcall(p.mapAPI.setZoom,p.mapAPI,p.zoom) end
        pcall(p.mapAPI.centerOn,p.mapAPI,p.cx,p.cy)
    end
    if resume and state.panel then show(state.panel) end
    return true
end
local function closePanel(owner,resume)
    local state=owner and owner._cmlConflictState
    if not state or not state.panel then return false end
    leaveLocator(owner,false)
    local panel=state.panel
    state.panel=nil
    release(panel)
    Frame.dispose(panel,"conflict")
    panel:setVisible(false)
    panel:removeFromUIManager()
    if resume and current(owner,panel) then show(owner) end
    return true
end
function UI.close(owner) return closePanel(owner,true) end
function UI.dispose(owner) return closePanel(owner,false) end
local function live(owner,panel)
    if not current(owner,panel) then UI.dispose(owner);return false end
    if owner.getSelectedBasePackEntry then
        UI.prepare(owner,owner:getSelectedBasePackEntry(),owner:getSelectedBaseRegion())
    end
    return stateFor(owner).panel==panel
end
-- Keep the form and selection alive. The preview is a child of the map,
-- so world-to-UI coordinates never include the absolute screen offset.
local function locate(owner,item)
    local ui=owner.mapUI
    local api=ui and ui.mapAPI
    local state=stateFor(owner)
    local panel=state.panel
    if not panel or state.locator or not live(owner,panel) or not api or not api.centerOn
        or not api.getCenterWorldX or not api.getCenterWorldY or not ui.addChild or not ui.removeChild
        or not item or type(item.x)~="number" or type(item.y)~="number" then return false end
    local ok,cx,cy=pcall(function() return api:getCenterWorldX(),api:getCenterWorldY() end)
    if not ok or type(cx)~="number" or type(cy)~="number" then return false end
    local p=ISPanel:new(0,0,ui.width,ui.height)
    p:initialise()
    p.background,p.map,p.mapAPI,p.cx,p.cy=false,ui,api,cx,cy
    block(p)
    local label=text("UI_CML_Conflict_Return").."  "..describe(item)
    local font=UIFont.Small
    local h=math.max(30,Util.getFontHeight(font)+12)
    local width=math.min(ui.width-20,math.max(240,Util.measureTextWidth(font,label)+28))
    local back=ISButton:new(math.floor((ui.width-width)/2),8,width,h,"",p,function()
        if state.locator==p then UI.handleEscape(owner) end
    end)
    back:initialise();back:setTitle(Util.truncateText(font,label,width-16))
    Util.captionHint(back,back.title,label)
    Util.paint(back,"primary");p:addChild(back);p.back=back
    function p:render()
        if state.locator~=self then return end
        if not current(owner,panel) then UI.dispose(owner);return end
        if self.width~=ui.width or self.height~=ui.height or self.contextKey~=state.contextKey
            or self.revision~=state.revision or self.focus~=state.focusPlayerIndex
            or self.target~=state.targetByPlayer[self.focus] then leaveLocator(owner,true);return end
        Cards.drawPoint(self,item)
    end
    p.contextKey,p.revision=state.contextKey,state.revision
    p.focus=state.focusPlayerIndex
    p.target=state.targetByPlayer[p.focus]
    local mounted,result=pcall(ui.addChild,ui,p)
    if not mounted or result==false then pcall(ui.removeChild,ui,p);return false end
    state.locator=p
    if api.getZoomF and api.setZoom then
        local read,zoom=pcall(api.getZoomF,api)
        if read and type(zoom)=="number" and zoom<17 then
            p.zoom=zoom
            pcall(api.setZoom,api,17)
        end
    end
    local centered,value=pcall(api.centerOn,api,item.x,item.y)
    if not centered or value==false then leaveLocator(owner,true);return false end
    release(panel)
    panel:setVisible(false)
    if p.bringToTop then p:bringToTop() end
    return true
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

local function tr(k,...) return text("UI_CML_Conflict_"..k,...) end
local function viewport(map)
    local core=getCore and getCore()
    return core and core.getScreenWidth and core:getScreenWidth() or map.width,
        core and core.getScreenHeight and core:getScreenHeight() or map.height
end
local function geometry(p,sw,sh,fh)
    local w=math.min(sw-24,math.max(730,fh*34))
    local stacked=w<math.max(570,fh*24)
    local gap=6
    local th=math.max(32,fh+12)
    local bh=math.max(28,fh+10,Theme.density().controlHeight)
    local lh=fh+4
    local footerRows=stacked and 2 or 1
    local count=stacked and 2 or 1
    local available=sh-24-th-24-(1+footerRows+count)*(bh+gap)-lh-2*gap
    local lines=math.min(4,math.floor(available/count/lh)-1)
    if lines<1 and stacked then
        -- One scrolling comparison column with a shared navigation row.
        count,footerRows=1,1
        available=sh-24-th-24-3*(bh+gap)-lh-2*gap
        lines=math.min(5,math.floor(available/lh)-1)
    end
    if lines<1 or w<280 then return false end
    local cardH=(lines+1)*lh+bh+gap
    local h=th+24+(1+footerRows)*(bh+gap)+count*cardH+lh+2*gap
    local initial=not p.sw
    p.sw,p.sh,p.fh,p.lh,p.buttonHeight,p.stacked,p.compact=sw,sh,fh,lh,bh,stacked,stacked and count==1
    p.theme,p.fontRev=Theme.revision(),Util.fontRevision()
    p:setWidth(w);p:setHeight(h)
    if initial then p:setX(math.floor((sw-w)/2));p:setY(math.floor((sh-h)/2)) end
    local inner=w-24
    local function place(b,x,y,width)
        b:setX(x);b:setY(y);b:setWidth(width);b:setHeight(bh)
        local full=b.full
        local short=b.short or Util.truncateText(UIFont.Small,full,width-12)
        b:setTitle(short);Util.captionHint(b,short,full)
    end
    local y=th+gap
    local half=math.floor((inner-gap)/2)
    place(p.prevConflict,12,y,half);place(p.nextConflict,12+half+gap,y,half)
    y=y+bh+gap
    local cw=stacked and inner or half
    p.left={x=12,y=y,w=cw,h=cardH}
    p.right={x=stacked and 12 or 12+half+gap,y=count==2 and y+cardH+gap or y,w=cw,h=cardH}
    local right=p.right
    local side=math.min(bh,math.floor(cw/(p.compact and 10 or 5)))
    local by=right.y+cardH-bh
    local bx=right.x
    if p.compact then bx=bx+half+gap end
    place(p.locatePlayer,12,y+cardH-bh,p.compact and half or cw)
    place(p.prevTarget,bx,by,side);place(p.nextTarget,bx+side+gap,by,side)
    place(p.locateTarget,bx+2*(side+gap),by,right.x+cw-bx-2*(side+gap))
    p.statusY=by+bh+gap
    y=p.statusY+lh+gap
    local span=footerRows==2 and half or math.floor((inner-3*gap)/4)
    for i,b in ipairs({p.closeBtn,p.replace,p.skip,p.coexist}) do
        local cols=footerRows==2 and 2 or 4
        place(b,12+(i-1)%cols*(span+gap),y+math.floor((i-1)/cols)*(bh+gap),span)
    end
    p._detailVisible=lines
    p._detailKey=nil
    Frame.invalidate(p,"geometry")
    return true
end
local function details(p,state,owner,row,index)
    local source,target=currentTarget(owner,state,row)
    local original=findSourceItem(owner,source)
    local count=#row.candidates
    local decision=state.decisions[row.playerIndex]
    local action=row.action
    local status=not decision and tr("Default") or action==ACTION_SKIP and tr("Skip") or tr("Coexist")
    if action==ACTION_REPLACE then
        for i,id in ipairs(row.candidates) do
            if id==row.baseSourceIndex then status=tr("ReplaceTarget",i);break end
        end
    end
    local reason="UI_CML_Conflict_Reason_"..tostring(row.reason or "no_exact_payload")
    local why=text(reason)
    if why==reason then why=tr("Reason_revision_changed") end
    p.status=tr("Decision",status).."  /  "..why
    p.currentItemText,p.currentReason=itemText(row.player),row.reason
    p.title=tr("Title",index,#state.rows)
    local left,right=describe(row.player),describe(original)
    local old=tr("Existing",target,count)
    local key=left.."\0"..right.."\0"..old
    if p._detailKey~=key then
        local function wrap(value) return Util.wrapTextLines(UIFont.Small,value,p.left.w-16,#value+1) end
        p.left.title,p.right.title=tr("Incoming"),old
        p.left.lines,p.right.lines=wrap(left),wrap(right)
        p._detailLines={}
        for _,card in ipairs({p.left,p.right}) do
            for _,line in ipairs(card.lines) do p._detailLines[#p._detailLines+1]=line end
        end
        p._detailKey=key
    end
    if p._rows~=#state.rows or p._targets~=count or p._valid~=(original~=nil) then
        p._rows,p._targets,p._valid=#state.rows,count,original~=nil
        p.prevConflict:setEnable(#state.rows>1);p.nextConflict:setEnable(#state.rows>1)
        p.prevTarget:setEnable(count>1);p.nextTarget:setEnable(count>1)
        p.replace:setEnable(p._valid);p.locateTarget:setEnable(p._valid)
    end
    local function pages(card) return math.max(1,#card.lines-p._detailVisible+1) end
    p.leftPages=pages(p.left)
    p.detailPageCount=p.compact and p.leftPages+pages(p.right) or math.max(p.leftPages,pages(p.right))
    state.detailOffset=math.min(state.detailOffset,p.detailPageCount-1)
    p.detailPage=state.detailOffset+1
end
local function draw(p,state,owner)
    local row,index=getFocused(state)
    if not row then return end
    if p.row~=row or p.target~=state.targetByPlayer[row.playerIndex] or not p._detailKey then
        details(p,state,owner,row,index)
        p.row,p.target=row,state.targetByPlayer[row.playerIndex]
    end
    local c=Theme.current().colors
    local function line(label,x,y,w,ink)
        p:drawText(Util.truncateText(UIFont.Small,label,w),x,y,ink.r,ink.g,ink.b,1,UIFont.Small)
    end
    local function card(rect,accent,offset)
        local lines=rect.lines
        local bg=c.content2
        p:drawRect(rect.x,rect.y,rect.w,rect.h-p.buttonHeight-3,1,bg.r,bg.g,bg.b)
        p:drawRect(rect.x,rect.y,3,rect.h-p.buttonHeight-3,1,accent.r,accent.g,accent.b)
        line(rect.title,rect.x+8,rect.y+2,rect.w-16,accent)
        local off=math.max(0,math.min(offset,#lines-p._detailVisible))
        for i=1,p._detailVisible do
            if lines[off+i] then line(lines[off+i],rect.x+8,rect.y+2+i*p.lh,rect.w-16,c.fgPrimary) end
        end
    end
    if p.compact and state.detailOffset>=p.leftPages then
        card(p.right,c.fgPrimary,state.detailOffset-p.leftPages)
    else
        card(p.left,c.accent,state.detailOffset)
        if not p.compact then card(p.right,c.fgPrimary,state.detailOffset) end
    end
    local page=p.detailPageCount>1 and (p.detailPage.." / "..p.detailPageCount.."   ") or ""
    line(page..p.status,12,p.statusY,p.width-24,c.fgSecondary)
end
local function buildPanel(owner)
    if not ISPanel or not ISButton or not owner.mapUI or not owner.setVisible then return nil end
    local state=stateFor(owner)
    state.detailOffset=0
    local p=ISPanel:new(0,0,1,1)
    p:initialise()
    p.background,p.map,p.api,p.buttons=false,owner.mapUI,owner.mapUI.mapAPI,{}
    block(p)
    local function button(key,role,callback,short)
        local b=ISButton:new(0,0,1,1,"",p,function(_,clicked)
            if state.panel~=p or state.locator or (clicked and (clicked.enable==false or clicked.enabled==false)) then return end
            if not current(owner,p) then UI.dispose(owner);return end
            if (key=="Replace" or key=="Skip" or key=="Coexist") and not live(owner,p) then return end
            return callback()
        end)
        b:initialise();b.full,b.short=tr(key),short
        Util.paint(b,role);p:addChild(b);p.buttons[#p.buttons+1]=b
        return b
    end
    p.prevConflict=button("Previous","light",function() UI.stepConflict(owner,-1) end)
    p.nextConflict=button("Next","light",function() UI.stepConflict(owner,1) end)
    p.locatePlayer=button("LocatePlayer","flat",function() UI.locatePlayer(owner) end)
    p.prevTarget=button("PreviousTarget","flat",function() UI.stepTarget(owner,-1) end,"<")
    p.nextTarget=button("NextTarget","flat",function() UI.stepTarget(owner,1) end,">")
    p.locateTarget=button("LocateTarget","flat",function() UI.locateTarget(owner) end)
    p.replace=button("Replace","danger",function() setAction(owner,ACTION_REPLACE) end)
    p.skip=button("Skip","flat",function() setAction(owner,ACTION_SKIP) end)
    p.coexist=button("Coexist","primary",function() setAction(owner,ACTION_COEXIST) end)
    p.closeBtn=button("Close","light",function() UI.close(owner) end)
    local sw,sh=viewport(p.map)
    if not geometry(p,sw,sh,Util.getFontHeight(UIFont.Small)) then return nil end
    details(p,state,owner,getFocused(state))
    function p:onMouseWheel(delta)
        if state.panel==p and not state.locator then
            state.detailOffset=math.max(0,math.min(p.detailPageCount-1,state.detailOffset-(tonumber(delta) or 0)))
            p.detailPage=state.detailOffset+1
        end
        return true
    end
    function p:onMouseDown(x,y)
        if state.panel==self and not state.locator and x and y and self._cmlFrame.layout and Frame.canDrag(self,x,y) then
            self.dragging=true
            if self.setCapture then self:setCapture(true) end
            if self.bringToTop then self:bringToTop() end
        end
        return true
    end
    function p:onMouseMove(dx,dy)
        if self.dragging then self:setX(self.x+dx);self:setY(self.y+dy);Frame.clamp(self) end
        return true
    end
    p.onMouseMoveOutside=p.onMouseMove
    function p:onMouseUp() if self.dragging then release(self) end;return true end
    p.onMouseUpOutside=p.onMouseUp
    function p:prerender() draw(self,state,owner) end
    Frame.attachPopup(p,{key="conflict",session=p.map,drag=true,getTitle=function() return p.title end,
        onClose=function() if state.panel==p and not state.locator then UI.close(owner) end end})
    local pre=p.prerender
    function p:prerender()
        if state.panel~=self or state.locator then return end
        if not current(owner,self) then UI.dispose(owner);return end
        if self.dragging and isMouseButtonDown and not isMouseButtonDown(0) then self:onMouseUp() end
        local w,h=viewport(self.map)
        local fh=Util.getFontHeight(UIFont.Small)
        if self.sw~=w or self.sh~=h or self.fh~=fh or self.fontRev~=Util.fontRevision() or self.theme~=Theme.revision() then
            release(self)
            if not geometry(self,w,h,fh) then UI.close(owner);return end
        end
        local row,index=getFocused(state)
        if not row then UI.close(owner);return end
        self.title=tr("Title",index,#state.rows)
        pre(self)
    end
    return p
end
function UI.open(owner)
    local state=stateFor(owner)
    if state.panel then return true end
    if #state.rows==0 then return false end
    local ok,p=pcall(buildPanel,owner)
    if not ok or not p or not current(owner,p) or not p.addToUIManager or not p.removeFromUIManager then return false end
    local mounted,result=pcall(function()
        if p:addToUIManager()==false then return false end
        if p.setAlwaysOnTop then p:setAlwaysOnTop(true) end
        show(p)
        return not p.isVisible or p:isVisible()
    end)
    if not mounted or not result then
        Frame.dispose(p,"mount")
        pcall(p.removeFromUIManager,p)
        return false
    end
    state.panel=p
    owner:setVisible(false)
    return true
end
function UI.handleEscape(owner)
    local state=owner and owner._cmlConflictState
    if not state or not state.panel then return false end
    if not current(owner,state.panel) then return UI.dispose(owner) end
    return leaveLocator(owner,true) or UI.close(owner)
end

function UI.stepConflict(owner,delta)
    local state=stateFor(owner)
    if state.locator or #state.rows==0 then return false end
    local _,index=getFocused(state)
    index=((index or 1)-1+delta)%#state.rows+1
    state.focusPlayerIndex=state.rows[index].playerIndex
    state.detailOffset=0
    return true
end

function UI.stepTarget(owner,delta)
    local state=stateFor(owner)
    if state.locator then return false end
    local row=getFocused(state)
    if not row then return false end
    local candidates=row.candidates or {}
    if #candidates==0 then return false end
    local _,index=currentTarget(owner,state,row)
    index=((index or 1)-1+delta)%#candidates+1
    state.targetByPlayer[row.playerIndex]=candidates[index]
    state.detailOffset=0
    if state.panel and state.panel.compact then state.detailOffset=state.panel.leftPages end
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
