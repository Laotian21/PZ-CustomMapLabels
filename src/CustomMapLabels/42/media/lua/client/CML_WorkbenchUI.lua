-- Native ISUI controls retain their input, keyboard and popup behaviour.
-- Only layout, paint and the disclosure of source identifiers live here.
local UI={}
local function tr(key) return getText("UI_CML_Draft_"..key) end
local Theme=require("CML_Theme")
local color=Theme.color
UI.paint=Theme.paint

function UI.tabs(win,scope)
    for k,b in pairs(win.tabs) do
        b:setEnable(k~=scope or k=="unknown")
        UI.paint(b,k==scope and "selected" or nil)
    end
end

function UI.actions(win,pad,inner,h,top,fit,measure)
    local bottom=win.height-pad-h
    local function width(title) return math.ceil(measure(UIFont.Small,title))+32 end
    local cap=math.floor((inner-16)/3)
    local function btn(x,y,w,title,fn,role)
        local b=ISButton:new(x,y,w,h,fit(UIFont.Small,title,w-16),win,fn)
        b:initialise()
        UI.paint(b,role)
        b:setTooltip(title)
        win:addChild(b)
        return b
    end
    local list,new,copy=tr("List"),tr("NewLabel"),tr("Btn_CopyEntry")
    local lw=math.min(cap,math.max(100,width(list)))
    local nw=math.min(cap,math.max(100,width(new)))
    local cw=math.min(inner-lw-nw-16,math.max(112,width(copy)))
    win.listBtn=btn(pad,top,lw,list,win.openList,"selected")
    win.newBtn=btn(pad+lw+8,top,nw,new,win.onNewLabel)
    win.newBtn:setEnable(#win.candidates>0)
    win.copyBtn=btn(pad+inner-cw,top,cw,copy,win.onCopyEntry)
    local save,close,style=tr("Btn_SavePreview"),tr("Btn_Close"),getText("UI_CML_AStyle_Open")
    local closeW=math.min(math.floor(inner*0.22),math.max(86,width(close)))
    local styleW=math.min(math.floor(inner*0.33),math.max(128,width(style)))
    local saveW=math.min(inner-closeW-styleW-20,math.max(180,width(save)))
    win.styleBtn=btn(pad,bottom,styleW,style,win.onStyle,"selected")
    win.closeBtn=btn(pad+inner-saveW-closeW-8,bottom,closeW,close,win.close)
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
    for _,sec in ipairs(win.sections) do
        p:drawRect(pad,sec.y,width,sec.h,0.92,0.095,0.16,0.18)
        p:drawRect(pad,sec.y,3,sec.h,1,0.36,0.78,0.66)
        p:drawText(sec.title,pad+12,sec.y+6,0.69,0.94,0.86,1,font)
    end
    for _,f in ipairs(win.formCaptions) do
        if not f.info or win.idsOpen then
            p:drawText(f.title,pad+5,f.y,0.74,0.82,0.86,1,font)
        end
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
            local label=getText(d.labelKey)
            local title=fit(UIFont.Small,label,win.layoutLabelW-14)
            win.formCaptions[#win.formCaptions+1]={title=title,y=y+math.floor((h-fh)/2),info=y>win.idsY}
        end
    end
    win.showIds=fit(UIFont.Small,"+   "..tr("ShowIds"),width-20)
    win.hideIds=fit(UIFont.Small,"-   "..tr("HideIds"),width-20)
    local b=ISButton:new(pad,win.idsY,width,h,win.showIds,win,function(w)
        w:closeOwnedCombo()
        UI.details(w,not w.idsOpen,false)
    end)
    b:initialise()
    UI.paint(b)
    parent:addChild(b)
    win.idToggle=b
    for _,box in ipairs(win.textBoxes) do
        box.backgroundColor=color(0.035,0.055,0.067,0.94)
        box.borderColor=color(0.31,0.40,0.43,0.75)
    end
    UI.paint(win.pickBtn,"selected")
    UI.paint(win.guideBtn)
    UI.details(win,true,true)
end

return UI
