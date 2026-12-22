if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end

local Exporter=require("CML_PackExporter")
local ConflictUI=require("CML_ConflictUI")
local function eq(actual,expected,message)
    assert(actual==expected,(message or "").." expected "..tostring(expected).." got "..tostring(actual))
end
local function symbol(x,y,label)
    return {kind="text",x=x,y=y,text=label,layerID="text-note"}
end

UIFont={Small=0}
ISPanel={}
function ISPanel:new(x,y,w,h)
    return setmetatable({x=x,y=y,width=w,height=h,children={}}, {__index=ISPanel})
end
local mounted,failMount
function ISPanel:addToUIManager()
    assert(not mounted)
    mounted=self
    if failMount then error("mount failed after partial registration") end
end
function ISPanel:removeFromUIManager() assert(mounted==self);mounted=nil end
function ISPanel:setX(v) self.x=v end
function ISPanel:setY(v) self.y=v end
function ISPanel:setWidth(v) self.width=v end
function ISPanel:setHeight(v) self.height=v end
function ISPanel:setCapture(v) self.captured=v end
function ISPanel:bringToTop() self.front=true end
function ISPanel:initialise() end
function ISPanel:addChild(child) self.children[#self.children+1]=child end
function ISPanel:setVisible(value) self.visible=value end
function ISPanel:drawText(value,x,y,r,g,b,a)
    self.drawn=self.drawn or {}
    self.drawn[#self.drawn+1]={value=value,x=x,y=y,r=r,g=g,b=b,a=a}
end
function ISPanel:drawRect() self.rects=(self.rects or 0)+1 end
function ISPanel:drawRectBorder() end
function ISPanel.prerender() end

ISButton=setmetatable({},{__index=ISPanel})
function ISButton:new(x,y,w,h,title,target,callback)
    return setmetatable({
        x=x,y=y,width=w,height=h,title=title,target=target,callback=callback,
    }, {__index=ISButton})
end
function ISButton:initialise() end
function ISButton:setTitle(value) self.title=value end
function ISButton:setEnable(value) self.enabled=value end
function ISButton:click() return self.callback(self.target,self) end

local owner={
    width=700,height=360,visible=true,
    targetMode="update",selectedBasePackIdx=1,selectedBaseRegionIdx=1,
    sourceMode="merge_pack",fullMapMode=false,includeShared=false,
    playerScan={items={symbol(100.1,100.1,"New")}},
    base={symbol(100,100,"Old A"),symbol(100.2,100.2,"Old B")},
    childList={},invalidations=0,
}
function owner:getSelectedBaseRegion() return {id="north",symbols=self.base} end
function owner:getSelectedBasePackEntry() return {packId="base"} end
function owner:addChild(child) self.childList[#self.childList+1]=child end
function owner:removeChild(child)
    for index,value in ipairs(self.childList) do
        if value==child then table.remove(self.childList,index);return end
    end
end
function owner:titleBarHeight() return 24 end
function owner:invalidateOverwriteConfirm() self.invalidations=self.invalidations+1 end
function owner:setVisible(value) self.visible=value end
local form=ISPanel:new(0,0,600,300)
function form:isVisible() return self.visible end
form.visible=true
local hidden={isVisible=function() return false end,setVisible=function() error("hidden control restored") end}
owner.children={form,hidden}
owner.mapUI={width=800,height=600,mapAPI={
    centerOn=function(_,x,y) owner.located={x=x,y=y} end,
    getCenterWorldX=function() return 90 end,getCenterWorldY=function() return 99 end,
    getZoomF=function() return 12.5 end,setZoom=function(_,z) owner.zoom=z end,
    worldToUIX=function() return 400 end, worldToUIY=function() return 300 end,
}}
function owner.mapUI:addChild(p) assert(not self.overlay);self.overlay=p end
function owner.mapUI:removeChild(p) assert(self.overlay==p);self.overlay=nil end

ConflictUI.prepare(owner,{packId="base"},owner:getSelectedBaseRegion())
local function recompute()
    owner.scan=Exporter.mergeSymbols(owner.base,owner.playerScan.items,{
        decisionsByPlayer=ConflictUI.getDecisions(owner),
    })
    ConflictUI.refresh(owner,owner.scan)
end
owner.recomputeEffectiveExport=recompute
recompute()
eq(#owner.scan.items,3,"different text defaults to coexist")
failMount=true
assert(not ConflictUI.open(owner) and owner.visible and not mounted and not ConflictUI.isOpen(owner))
failMount=false
eq(ConflictUI.open(owner),true,"review panel opens")
local panel=owner._cmlConflictState.panel
eq(#owner._cmlConflictState.rows,1,"one incoming conflict is listed")
assert(form.visible and not owner.visible and panel.visible and mounted==panel and #owner.childList==0)
assert(ConflictUI.frontTarget(owner)==panel and panel.front and panel._cmlFrame)
assert(panel.onMouseDown() and panel.onRightMouseUp() and panel:onMouseWheel(-1))
assert(panel.width<=owner.mapUI.width and panel.height<=owner.mapUI.height and not panel.stacked)
assert(panel.replace._cmlRole=="danger" and panel.coexist._cmlRole=="primary" and panel.closeBtn._cmlRole=="light")
panel:prerender()
assert(panel.closeButton and panel.left.x+panel.left.w<panel.right.x)
local function bounds(p)
    for _,b in ipairs(p.children) do
        assert(b.width>0 and b.height>0 and b.x>=0 and b.y>=0 and b.x+b.width<=p.width and b.y+b.height<=p.height)
    end
end
bounds(panel)
local center=owner.mapUI.mapAPI.centerOn
owner.mapUI.mapAPI.centerOn=function() return false end
assert(not ConflictUI.locatePlayer(owner) and not owner.mapUI.overlay and panel.visible and owner.zoom==12.5)
owner.mapUI.mapAPI.centerOn=center
panel:onMouseDown(panel.closeButton.x+1,8);assert(not panel.dragging)
panel:onMouseDown(14,8);assert(panel.captured)
panel.locatePlayer:click()
eq(owner.located.x,100.1,"player locate centers map")
eq(owner.zoom,17,"location is visible at building scale")
assert(ConflictUI.isLocating(owner) and not owner.visible and owner.mapUI.overlay,"map preview hides the export form")
local locator=owner.mapUI.overlay
assert(not panel.captured and not panel.visible and ConflictUI.frontTarget(owner)==locator)
locator:render()
assert(not ConflictUI.stepTarget(owner,1) and not ConflictUI.stepConflict(owner,1))
eq(locator.rects,4,"crosshair is drawn as a temporary overlay")
panel.skip:click()
eq(owner.invalidations,0,"a hidden review action cannot change the pending export")
assert(ConflictUI.handleEscape(owner) and not owner.visible and panel.visible and not owner.mapUI.overlay,"ESC restores review only")
assert(ConflictUI.isOpen(owner) and not ConflictUI.isLocating(owner),"review remains open after returning")
assert(owner.zoom==12.5 and owner.located.x==90 and owner.located.y==99,"return restores previous pan and zoom")
assert(form.visible and not owner.visible,"return to review preserves the hidden form")
ConflictUI.stepTarget(owner,1)
panel.locateTarget:click()
eq(owner.located.x,100.2,"second target can be located")
owner.mapUI.overlay.back:click()
assert(not owner.visible and panel.visible and not owner.mapUI.overlay and ConflictUI.isOpen(owner),"return button preserves review")
eq(owner._cmlConflictState.targetByPlayer[1],2,"locating retains the selected candidate")
panel.replace:click()
eq(owner.scan.replacedCount,1,"chosen source target is replaced")
eq(owner.scan.decisions[1].baseSourceIndex,2,"selected original source index is retained")
eq(owner.invalidations,1,"each action invalidates overwrite confirmation")
eq(#owner.scan.items,2,"recomputed preview keeps the unselected base symbol")

panel.skip:click()
eq(owner.scan.skippedCount,1,"skip is recomputed")
eq(#owner.scan.items,2,"skip retains both base symbols")
panel.coexist:click()
eq(owner.scan.addedCount,1,"coexist is recomputed")
eq(#owner.scan.items,3,"coexist keeps every symbol")

ConflictUI.prepare(owner,{packId="base"},owner:getSelectedBaseRegion())
eq(ConflictUI.getDecisions(owner)[1].action,"coexist","same context preserves decisions")
panel.locateTarget:click()
assert(ConflictUI.isLocating(owner))
owner.selectedBaseRegionIdx=2
ConflictUI.prepare(owner,{packId="base"},owner:getSelectedBaseRegion())
eq(ConflictUI.getDecisions(owner)[1],nil,"region changes clear old decisions")
eq(owner._cmlConflictState.panel,nil,"region changes close stale review UI")
assert(form.visible,"closing review restores the original form")
assert(owner.visible and not owner.mapUI.overlay,"region changes also clean up the temporary locator")

local called=0
local stale=Exporter.mergeSymbols({false,symbol(100,100,"Old")},{symbol(100.1,100.1,"New")},{
    decisionsByPlayer={[1]={action="replace",baseSourceIndex=2}},
    revalidate=function() called=called+1;return false,"source_content_changed" end,
})
eq(called,1,"explicit replacement revalidates its source")
eq(stale.replacedCount,0,"failed explicit revalidation blocks replacement")
eq(stale.addedCount,1,"failed explicit replacement falls back to coexistence")
eq(#stale.items,2,"failed explicit replacement preserves both rows")
assert(stale.decisions[1].reason=="source_content_changed","revalidation reason is retained")

local reassign=Exporter.mergeSymbols({symbol(100,100,"Old")},{
    symbol(100.1,100.1,"First"),symbol(100.2,100.2,"Second"),
},{
    decisionsByPlayer={
        [1]={action="replace",baseSourceIndex=1},
        [2]={action="replace",baseSourceIndex=1},
    },
})
eq(reassign.replacedCount,1,"a base symbol cannot be claimed twice")
eq(reassign.addedCount,1,"second explicit claimant safely coexists")
eq(reassign.decisions[2].reason,"base_already_claimed","duplicate claim is explained")
eq(reassign.decisions[2].candidates[1],1,"claimed candidate remains visible for UI adjustment")


ConflictUI.close(owner)
owner.width=460
owner.height=270
owner.mapUI.width,owner.mapUI.height=460,600
local longName=string.rep("药房EnglishProject",24)
owner.playerScan.items={symbol(100.1,100.1,longName)}
getText=function(key,...)
    local templates={
        UI_CML_Conflict_Item="Conflict %1/%2: %3 (%4)",
        UI_CML_Conflict_Target="Target %1/%2, source %3",
        UI_CML_Conflict_Point="%1 (%2, %3)",
        UI_CML_Conflict_Return="Back to review",
    }
    local value=templates[key] or key
    for index,arg in ipairs({...}) do
        value=value:gsub("%%"..index,tostring(arg))
    end
    return value
end
getTextManager=function()
    return {getFontHeight=function() return 28 end}
end
ConflictUI.prepare(owner,{packId="base"},owner:getSelectedBaseRegion())
recompute()
assert(ConflictUI.open(owner),"compact review opens for large fonts")
panel=owner._cmlConflictState.panel
assert(panel.width<=460 and panel.height<=600 and panel.stacked,"review adapts to viewport independently of parent")
assert(panel.left.y+panel.left.h<=panel.right.y,"narrow cards stack vertically")
assert(panel.buttonHeight>=20,"large fonts retain usable button height")
panel:prerender()
eq(panel.currentItemText,longName,"long Chinese and English label is retained in full")
assert(#panel._detailLines>panel._detailVisible,"long labels expose additional scrollable detail lines "
    ..tostring(#panel._detailLines).."/"..tostring(panel._detailVisible).." "..tostring(panel._detailLines[1]))
assert(table.concat(panel._detailLines):find(longName,1,true),"wrapped detail lines preserve the complete label")
local details=table.concat(panel._detailLines)
assert(details:find("Old A",1,true) and details:find("100.1",1,true),"the current content and coordinates are visible")
local theme=require("CML_Theme").current().colors
assert(panel.drawn[1].r==theme.fgPrimary.r and panel.drawn[1].g==theme.fgPrimary.g,
    "item text uses the active theme foreground for contrast")
local before=panel.detailPage
panel:onMouseWheel(-1)
panel:prerender()
assert(panel.detailPage>before,"wheel scroll reveals the rest of long conflict details")
assert(panel.onMouseDown() and panel:onMouseWheel(1),"compact overlay blocks input pass-through")
local Theme=require("CML_Theme")
assert(Theme.preview({uiMode="modern",modernTheme="atlas_light"}),"light theme preview starts")
panel.drawn={}
panel:prerender()
local light=Theme.current().colors
assert(panel.drawn[1].r==light.fgPrimary.r and panel.drawn[1].g==light.fgPrimary.g,
    "open overlay refreshes foreground contrast after switching to a light theme")
Theme.preview(nil)
owner.mapUI.width,owner.mapUI.height=360,390
panel:prerender()
assert(panel.compact and panel.detailPageCount>=2)
bounds(panel)
panel.nextTarget:click();panel:prerender()
assert(panel.detailPage>panel.leftPages and owner._cmlConflictState.targetByPlayer[1]==2)
owner.mapUI.width,owner.mapUI.height=1280,720
panel:prerender();bounds(panel)
assert(not panel.stacked and panel.x+panel.width<=1280 and panel.y+panel.height<=720)
assert(ConflictUI.handleEscape(owner) and owner.visible and not mounted and ConflictUI.frontTarget(owner)==owner)
assert(not ConflictUI.handleEscape(owner))
assert(ConflictUI.open(owner))
panel=mounted
panel:prerender()
panel.closeButton:click()
assert(owner.visible and not mounted)
assert(ConflictUI.open(owner))
panel=mounted
panel.locatePlayer:click()
local oldOverlay=assert(owner.mapUI.overlay)
local originalAPI=owner.mapUI.mapAPI
owner.mapUI.mapAPI={centerOn=function() error("must not restore an unrelated map") end}
oldOverlay:render()
assert(not mounted and not owner.visible and not owner.mapUI.overlay and not ConflictUI.isOpen(owner))
owner.mapUI.mapAPI=originalAPI
owner:setVisible(true)
assert(ConflictUI.open(owner))
local dead=mounted
dead.locatePlayer:click()
assert(ConflictUI.dispose(owner) and not owner.visible and not mounted and not owner.mapUI.overlay)
assert(not ConflictUI.dispose(owner))
dead.closeBtn:click();assert(not owner.visible)
owner:setVisible(true)
owner.playerScan.items={symbol(100.1,100.1,"First"),symbol(100.2,100.2,"Second")}
ConflictUI.prepare(owner,owner:getSelectedBasePackEntry(),owner:getSelectedBaseRegion())
recompute()
assert(ConflictUI.open(owner))
panel=mounted
panel:prerender()
assert(panel.nextConflict.enabled and panel.nextTarget.enabled)
panel.nextConflict:click();panel.nextTarget:click()
panel:prerender()
local state=owner._cmlConflictState
assert(state.focusPlayerIndex==2 and state.targetByPlayer[2]==2)
local rev=state.revision
panel.locateTarget:click()
assert(ConflictUI.handleEscape(owner) and state.focusPlayerIndex==2 and state.targetByPlayer[2]==2)
assert(state.revision==rev and not owner.visible and panel.visible)
panel.skip:click()
assert(state.revision==rev+1 and state.decisions[2].action=="skip" and not state.decisions[1])
panel.prevConflict:click();panel:prerender()
assert(state.focusPlayerIndex==1 and state.targetByPlayer[1]==1)
owner.base[1].text="Changed externally"
panel.replace:click()
assert(not mounted and owner.visible and not state.decisions[1] and not state.decisions[2],"stale candidate must never be applied")
print("P321 independent conflict review, focus, locator, stale-context and cleanup passed")
