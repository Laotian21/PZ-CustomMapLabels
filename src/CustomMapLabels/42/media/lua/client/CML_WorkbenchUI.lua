local uiText=require("CML_GlyphFallback").translate
-- Native ISUI controls retain their input, keyboard and popup behaviour.
-- Only layout, paint and the disclosure of source identifiers live here.
local Layout=require("CML_TextLayout")
local UI={}
local function tr(key) return uiText("UI_CML_Draft_"..key) end
local Theme=require("CML_Theme")
local ThemeControls=require("CML_ThemeControls")
-- Keep native edit and combo widgets, including their Java focus and popup handling.
function UI.field(box)
    if not box then return end
    local function refresh(b)
        local p=Theme.current().colors
        b.backgroundColor=Theme.copy(p.content1)
        b.backgroundColorMouseOver=Theme.copy(p.content4)
        b.borderColor=Theme.copy(p.borderStrong)
        b.textColor=Theme.copy(p.fgPrimary)
        if b.setTextRGBA then b:setTextRGBA(p.fgPrimary.r,p.fgPrimary.g,p.fgPrimary.b,1) end
        b._fieldRevision=Theme.revision()
    end
    refresh(box)
    local old=box.prerender
    function box:prerender()
        if self._fieldRevision~=Theme.revision() then refresh(self) end
        if old then old(self) end
    end
end
function UI.text(panel,t,x,y,c)
    panel:drawText(t,x,y,c.r,c.g,c.b,1,UIFont.Small)
end
function UI.rect(panel,x,y,w,h,c,a)
    panel:drawRect(x,y,w,h,a or c.a,c.r,c.g,c.b)
end
UI.paint=ThemeControls.paint

local function guardTab(b,key)
    if b._cmlTabGuard or not b.onclick then return end
    local click=b.onclick
    b._cmlTabGuard=true
    function b.onclick(owner,...)
        if owner.listScope~=key then return click(owner,...) end
    end
end
function UI.tabs(win,scope)
    for k,b in pairs(win.tabs) do
        guardTab(b,k)
        ThemeControls.setSelected(b,k==scope)
    end
end

function UI.actions(win,pad,inner,h,top,fit,measure)
    local bottom=win.height-pad-h
    local function width(title) return math.ceil(measure(UIFont.Small,title))+32 end
    local cap=math.floor((inner-24)/4)
    local function btn(x,y,w,title,fn,role)
        local b=Layout.newButton(x,y,w,h,fit(UIFont.Small,title,w-16),win,fn)
        b:initialise()
        UI.paint(b,role or "light")
        b:setTooltip(title)
        win:addChild(b)
        return b
    end
    local list,new,copy=tr("List"),tr("NewLabel"),tr("Btn_CopyEntry")
    local lw=math.min(cap,math.max(100,width(list)))
    local nw=math.min(cap,math.max(100,width(new)))
    local cw=math.min(cap,math.max(112,width(copy)))
    win.listBtn=btn(pad,top,lw,list,win.openList,"light")
    win.newBtn=btn(pad+lw+8,top,nw,new,win.requestNewLabel)
    win.newBtn:setEnable(#win.candidates>0)
    win.copyBtn=btn(pad+inner-cw,top,cw,copy,win.onCopyEntry)
    local left=pad+lw+nw+16
    win.batchBtn=btn(left,top,pad+inner-cw-8-left,tr("Batch"),win.onBatch)
    win.batchBtn:setTooltip(tr("BatchHelp"))
    local save,close,style=tr("Btn_SavePreview"),tr("Btn_Close"),uiText("UI_CML_AStyle_Open")
    local closeW=math.min(math.floor(inner*0.22),math.max(86,width(close)))
    local styleW=math.min(math.floor(inner*0.33),math.max(128,width(style)))
    local saveW=math.min(inner-closeW-styleW-20,math.max(180,width(save)))
    win.styleBtn=btn(pad,bottom,styleW,style,win.onStyle,"flat")
    win.closeBtn=btn(pad+inner-saveW-closeW-8,bottom,closeW,close,win.requestExit)
    win.saveBtn=btn(pad+inner-saveW,bottom,saveW,save,win.onSaveDraft,"primary")
end

function UI.section(win,key,y,fh)
    local h=fh+12
    win.sections[#win.sections+1]={title=tr(key),y=y,h=h}
    return y+h+6
end

function UI.drawForm(win,p)
    local font,pad=UIFont.Small,win.layoutPad
    local width=win.formLineWidth
    local c=Theme.current().colors
    for _,sec in ipairs(win.sections) do
        UI.rect(p,pad,sec.y,width,sec.h,c.content3)
        UI.rect(p,pad,sec.y,3,sec.h,c.accent)
        UI.text(p,sec.title,pad+12,sec.y+6,c.fgPrimary)
    end
    for _,f in ipairs(win.formCaptions) do
        if not f.info or win.idsOpen then UI.text(p,f.title,pad+5,f.y,c.fgSecondary) end
    end
end

function UI.details(win,open,reset)
    if not win.idToggle then return end
    win.idsOpen=open
    win.idToggle:setTitle(open and win.hideIds or win.showIds)
    for _,box in ipairs(win.idBoxes) do
        if not open and box.unfocus then box:unfocus() end
        box:setVisible(open)
    end
    local panel=win.formScrollPanel
    local height=open and win.detailsHeight or win.basicHeight
    win.formContentActualH=height
    if panel and panel.setScrollHeight then
        local offset=panel.getYScroll and panel:getYScroll() or 0
        panel:setScrollHeight(math.max(panel.height,height))
        if panel.setYScroll then
            if reset then offset=0
            elseif open then offset=math.min(0,panel.height-height)
            else offset=math.max(offset,panel.height-height) end
            panel:setYScroll(math.min(0,offset))
        end
    end
end

function UI.attach(win,parent,defs,pad,width,h,fh,fit)
    win.formCaptions={}
    win.formLineWidth=width
    win.idBoxes={win.logicalIdBox,win.modIdBox,win.workshopIdBox,win.keyBox}
    for _,d in ipairs(defs) do
        local y=win.rowY[d.key]
        if y then
            local label=uiText(d.labelKey)
            local title=fit(UIFont.Small,label,win.stacked and width-12 or win.layoutLabelW-14)
            win.formCaptions[#win.formCaptions+1]={title=title,y=y+(win.stacked and -fh-4 or math.floor((h-fh)/2)),info=y>win.idsY}
        end
    end
    win.showIds=fit(UIFont.Small,"+   "..tr("ShowIds"),width-20)
    win.hideIds=fit(UIFont.Small,"-   "..tr("HideIds"),width-20)
    local b=Layout.newButton(pad,win.idsY,width,h,win.showIds,win,function(w)
        w:closeOwnedCombo()
        UI.details(w,not w.idsOpen,false)
    end)
    b:initialise()
    UI.paint(b,"light")
    parent:addChild(b)
    win.idToggle=b
    UI.field(win.modCombo)
    UI.field(win.labelCombo)
    UI.field(win.tplCombo)
    UI.paint(win.modCycleBtn,"flat")
    UI.paint(win.tplBtn,"flat")
    UI.paint(win.pickBtn,"flat")
    UI.paint(win.guideBtn,"light")
    UI.details(win,true,true)
end

-- ISButton and list tooltips are independent top-level UI elements.
-- Clipping a window alone leaves their last frame visible on the map.
local function dismiss(widget)
    local tip=widget.tooltipUI
    if tip and tip.setVisible then
        tip:setVisible(false)
        if tip.removeFromUIManager then tip:removeFromUIManager() end
    end
    if widget.unfocus then widget:unfocus() end
    widget.mouseOver,widget.pressed=false,false
    if widget.children then
        for _,child in pairs(widget.children) do dismiss(child) end
    end
end
function UI.dismissInputs(win)
    win:closeOwnedCombo()
    for _,child in pairs(win.children or {}) do dismiss(child) end
end
function UI.syncCollapse(win)
    if win.isCollapsed and not win.collapsedContent then
        UI.dismissInputs(win)
        win.collapsedContent={}
        for _,child in pairs(win.children or {}) do
            if child.y and child.y>=win:titleBarHeight() and child:isVisible() then
                win.collapsedContent[#win.collapsedContent+1]=child
                child:setVisible(false)
            end
        end
    elseif not win.isCollapsed and win.collapsedContent then
        for _,child in ipairs(win.collapsedContent) do child:setVisible(true) end
        win.collapsedContent=nil
    end
end

return UI
