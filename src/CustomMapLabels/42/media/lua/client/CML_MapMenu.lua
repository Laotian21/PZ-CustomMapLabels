local uiText=require("CML_GlyphFallback").translate
local Visibility = require("CML_MapVisibility")
local Theme=require("CML_Theme")
-- Map child anchored above CML. Packs contributes its own actions when loaded.
local Options=require("CML_Options")
local Engine=require("CML_Engine")
local Map=require("CML_MapIndex")
local ThemeGuide=require("CML_ThemeGuide")
local Assets=require("CML_ThemeAssets")
local Controls=require("CML_ThemeControls")
local Text=require("CML_TextLayout")
local Menu={}
local function tr(id) return uiText("UI_CML_Menu_"..id) end
local function measure(s)
    local width=Text.measureTextWidth(UIFont.Small,s)
    if Theme.getUIFont()~="native" then width=math.max(width,Text.measureNativeWidth(UIFont.Small,s)) end
    return math.ceil(width)
end

local function blocked(ui)
    return ui._cmlDraftWindow or ui._cmlCoverage or ui._cmlTextDiagnostics or ui._cmlAuthorStyle
        or ui._cmlThemeGuide
        or (Menu.blocked and Menu.blocked(ui))
end

function Menu.close(ui)
    local w=ui._cmlMenu
    if not w then return false end
    ui._cmlMenu=nil
    w:setVisible(false)
    if ui.removeChild then ui:removeChild(w) end
    return true
end

function Menu.handleEscape(ui)
    return ThemeGuide.handleEscape(ui)
end

local function center(ui)
    local a=ui.mapAPI
    if a.getCenterWorldX and a.getCenterWorldY then return a:getCenterWorldX(),a:getCenterWorldY() end
    return a:uiToWorldX(ui.width/2,ui.height/2),a:uiToWorldY(ui.width/2,ui.height/2)
end

function Menu.entries(ui)
    local items={}
    local function action(id,callback,enabled)
        items[#items+1]={id=id,run=callback,enabled=enabled~=false,tab=1}
    end
    local function check(id,read,write)
        items[#items+1]={id=id,read=read,write=write,tab=2}
    end
    if Menu.extend then Menu.extend(ui,action,check) end
    local tool=CustomMapLabels.DebugTool
    if tool then
        action("Personal",function()
            local x,y=center(ui)
            return tool.openModLabelWorkbench(ui,x,y,true)~=nil
        end)
        action("Diagnostics",function() return tool.openDiagnostics(ui)~=nil end)
        action("PickInspect",function() return tool.pickCoverage(ui) end)
        if Options.isDebugPickerEnabled() or (getDebug and getDebug()) then
            action("Author",function() return tool.openModLabelWorkbench(ui,center(ui))~=nil end)
        end
    end
    action("Reload",function()
        local synced,loaded=Engine.reloadAll(ui)
        return synced and loaded
    end)
    for _,key in ipairs({"masterSwitch","enableModLabels","enableVanillaRewrite","enableVanillaExtra",
        "hideCovered","discoverMaps"}) do
        local id=key
        check(id,function() return Options.get(id)==true end,function(value)
            local ctrl=Options.controls[id]
            if not ctrl or not ctrl.setValue then return false end
            ctrl:setValue(value)
            if Options.get(id)~=value then return false end
            return Engine.sync(ui)
        end)
    end
    check("Grid",Map.isGridVisible,Map.setGridVisible)
    -- Display the most common destinations first, also on short screens.
    local priority={Packs=1,Canvas=2,Area=3,Personal=4,PickInspect=5,Diagnostics=6,Reload=7,Author=8,
        masterSwitch=15,enableModLabels=16,
        enableVanillaRewrite=17,enableVanillaExtra=18,hideCovered=19,discoverMaps=20,Grid=21,Pins=22}
    table.sort(items,function(a,b) return (priority[a.id] or 100)<(priority[b.id] or 100) end)
    return items
end

local function position(ui,w)
    local btn=ui._cmlPacksBtn
    local x=math.max(6,math.min(ui.width-w.width-8,btn.x))
    local y=btn.y-w.height-2
    if w.x~=x then w:setX(x) end
    if w.y~=y then w:setY(y) end
end

local function open(ui)
    local btn=ui._cmlPacksBtn
    if not btn or blocked(ui) then return end
    Menu.sync(ui)
    if blocked(ui) then return end
    if not ISPanel then require("ISUI/ISPanel") end
    if not ISTickBox then require("ISUI/ISTickBox") end
    local fontRevision=Text.fontRevision()
    local fh=Text.getFontHeight(UIFont.Small)
    local step=math.max(Theme.density().controlHeight,fh+12)
    local data=Menu.entries(ui)
    local quick={{id="LargeLabels",flag="_cmlHideLargeLabels"}}
    if Menu.extend then table.insert(quick,1,{id="PackLayer",flag="_cmlHidePackLayer"}) end
    local width=math.max(212,2*math.max(measure(tr("Tools")),measure(tr("Display")),measure(tr("Failed")))+48)
    width=math.max(width,measure(tr("Theme"))+42,2*math.max(measure(tr("Previous")),measure(tr("Next")))+48)
    for _,q in ipairs(quick) do width=math.max(width,measure(tr(q.id))+92) end
    local counts={0,0}
    for _,row in ipairs(data) do
        row.text=tr(row.id=="PickInspect" and not CustomMapLabels.startCoverageAreas and "PickInspectOnly" or row.id)
        width=math.max(width,measure(row.text)+(row.read and step+38 or 36))
        counts[row.tab]=counts[row.tab]+1
        row.index=counts[row.tab]
    end
    local longest=math.max(counts[1],counts[2])
    local fixed=2+#quick
    local room=math.floor((btn.y-32)/step)-fixed
    local paged=longest>room
    local capacity=math.max(1,math.min(longest,room-(paged and 1 or 0)))
    local height=(capacity+fixed+(paged and 1 or 0))*step+22
    local w=ISPanel:new(0,0,width,height)
    w.backgroundColor={r=0.02,g=0.02,b=0.02,a=0.94}
    w.borderColor={r=0.6,g=0.6,b=0.6,a=0.75}
    w.rows,w.controls,w.tab,w.page=data,{},1,1
    w:initialise()
    Text.attachFont(w)
    w.fontRevision=fontRevision
    function w:prerender()
        Assets.drawPanel(self,0,0,self.width,self.height,{shadow=true,border=true})
        local c=Theme.current().colors.fgPrimary
        if self.tickRevision~=Theme.revision() then
            self.tickRevision=Theme.revision()
            for _,ctl in pairs(self.controls) do if ctl.choicesColor then ctl.choicesColor=Theme.copy(c) end end
        end
        local labelY=8+(step-4-fh)/2
        for i,q in ipairs(quick) do self:drawText(tr(q.id),14,labelY+(i-1)*step,c.r,c.g,c.b,1,UIFont.Small) end
    end
    if w.setWantMouseEvents then w:setWantMouseEvents(true) end
    function w:onMouseDown() return true end
    function w:onMouseUp() return true end
    function w:onRightMouseDown() return true end
    function w:onRightMouseUp() return true end
    function w:onMouseDownOutside()
        if ui._cmlMenu==self and not Visibility.hidden(self) and not self:isMouseOver() and not btn:isMouseOver() then Menu.close(ui) end
    end
    function w:onRightMouseDownOutside() if ui._cmlMenu==self and not Visibility.hidden(self) then Menu.close(ui) end end
    function w:showTab(tab,page)
        self.tab=tab
        local pages=math.ceil(counts[tab]/capacity)
        self.page=math.max(1,math.min(page or 1,pages))
        local start=(self.page-1)*capacity
        for _,row in ipairs(data) do
            local visible=row.tab==tab and row.index>start and row.index<=start+capacity
            local ctl=self.controls[row.id]
            ctl:setVisible(visible)
            if visible and row.read then ctl:setSelected(1,row.read()) end
        end
        Controls.paint(self.tools,tab==1 and "selected" or nil)
        Controls.paint(self.display,tab==2 and "selected" or nil)
        local shown=math.min(capacity,counts[tab])
        local h=(shown+fixed+(pages>1 and 1 or 0))*step+22
        if self.setHeight then self:setHeight(h) else self.height=h end
        position(ui,self)
        self.themeBtn:setY(h-step-6)
        if paged then
            self.prev:setY(h-2*step-5)
            self.nextPage:setY(h-2*step-5)
            self.prev:setVisible(pages>1)
            self.nextPage:setVisible(pages>1)
            self.prev:setEnable(self.page>1)
            self.nextPage:setEnable(self.page<pages)
        end
    end
    function w:onMouseWheel(delta)
        self:showTab(self.tab,self.page+(delta>0 and 1 or -1))
        return true
    end
    local function button(x,y,size,title,fn)
        local b=ISButton:new(x,y,size,step-4,title,w,fn)
        b:initialise()
        Controls.paint(b)
        w:addChild(b)
        return b
    end
    local half=math.floor((width-20)/2)
    w.quick={}
    for i,q in ipairs(quick) do
        local flag=q.flag
        local toggle=Controls.newToggle(width-62,8+(i-1)*step,50,step-4,not ui[flag],w,function(_,b,on)
            if Visibility.paused(ui) or Visibility.hidden(w) or blocked(ui) then b:setSelected(not ui[flag]);return end
            ui[flag]=not on
            Engine.markDirty(false)
        end)
        w:addChild(toggle)
        w.quick[q.id]=toggle
    end
    w.themeBtn=button(8,height-step-6,width-16,tr("Theme"),function()
        if Visibility.paused(ui) or Visibility.hidden(w) or blocked(ui) then return end
        Menu.close(ui)
        ThemeGuide.open(ui,false)
    end)
    Controls.paint(w.themeBtn,"selected")
    w.controls.Theme=w.themeBtn
    local tabsY=8+#quick*step
    w.tools=button(8,tabsY,half,tr("Tools"),function() w:showTab(1) end)
    w.display=button(12+half,tabsY,half,tr("Display"),function() w:showTab(2) end)
    if paged then
        w.prev=button(8,height-step-5,half,tr("Previous"),function() w:onMouseWheel(-1) end)
        w.nextPage=button(12+half,height-step-5,half,tr("Next"),function() w:onMouseWheel(1) end)
    end
    for _,item in ipairs(data) do
        local row=item
        local y=13+step*(1+#quick+(row.index-1)%capacity)
        local ctl
        local function activate(_,_,value)
            if Visibility.paused(ui) or Visibility.hidden(w) or ui._cmlMenu~=w or (not row.enabled and not row.read) then return end
            if blocked(ui) then Menu.close(ui);return end
            local ok,result,reason=pcall(row.run or row.write,value)
            if not ok then print("[CML] Menu "..row.id.." "..tostring(result)) end
            if row.read then ctl:setSelected(1,row.read()) end
            if not ok or not result then
                w.tools:setTitle(tr("Failed"))
                if ok and type(reason)=="string" and reason:find("^UI_CML_") then
                    local message=uiText(reason)
                    w.tools.tooltip=message
                    ctl.tooltip=message
                    ctl:setTitle(require("CML_TextLayout").truncateText(UIFont.Small,message,ctl.width-14))
                end
            elseif row.run then Menu.close(ui)
            else w.tools:setTitle(tr("Tools")) end
        end
        if row.read then
            ctl=ISTickBox:new(10,y,width-20,step-6,"",w,activate)
            ctl:initialise()
            Text.attachFont(ctl)
            ctl.choicesColor=Theme.copy(Theme.current().colors.fgPrimary)
            ctl:addOption(row.text)
            w:addChild(ctl)
        else
            ctl=button(8,y,width-16,row.text,activate)
            Controls.paint(ctl,"light")
            ctl:setEnable(row.enabled)
        end
        w.controls[row.id]=ctl
    end
    if ui.optionsUI then ui.optionsUI:setVisible(false) end
    ui._cmlMenu=w
    ui:addChild(w)
    w:showTab(1)
    position(ui,w)
    w:bringToTop()
end

-- Use map-local rectangles. UWLC and other mods can add or move siblings
-- after createChildren, including in prerender. Ignore our own floating menu.
local function buttonPosition(ui,width,height)
    local panel=ui.buttonPanel
    local right=math.max(6,(ui.width or panel.x+panel.width)-width-6)
    local x,y=math.min(right,panel.x-width-10),panel.y
    local above=math.min(right,math.max(6,panel.x))
    while y>=0 do
        while x>=6 do
            local nextX=x
            for _,c in pairs(ui.children or {}) do
                if c~=ui._cmlPacksBtn and c~=ui._cmlMenu and c~=panel
                    and c.x and c.y and c.width and c.height
                    and c.width>0 and c.height>0
                    and c.y<y+height+6 and c.y+c.height+6>y
                    and c.x<x+width+6 and c.x+c.width+6>x
                    and not Visibility.hidden(c) then
                    nextX=math.min(nextX,c.x-width-10)
                end
            end
            if nextX==x then return x,y end
            x=nextX
        end
        x,y=above,y-height-6
    end
    -- Keep an entry on-screen even when a full-map sibling fills every row.
    return above,math.max(0,panel.y-height-6)
end

function Menu.attach(ui)
    if not ui or ui._cmlPacksBtn or not ISButton or not ui.buttonPanel then return false end
    local panel=ui.buttonPanel
    local height=math.max(panel.height or 48,Text.getFontHeight(UIFont.Small)+10)
    local brand=tr("Brand")
    local width=Text.calcButtonWidth(brand,math.max(54,height))
    local x,y=buttonPosition(ui,width,height)
    local btn=ISButton:new(x,y,width,height,brand,ui,function(target)
        if not Visibility.paused(target) and not Menu.close(target) then open(target) end
    end)
    btn.anchorLeft,btn.anchorRight,btn.anchorTop,btn.anchorBottom=false,true,false,true
    btn:setTooltip(tr("Title"))
    btn:initialise()
    Controls.paint(btn,"primary")
    btn._cmlBrandRevision=Text.fontRevision()
    ui:addChild(btn)
    ui._cmlPacksBtn=btn
    Options.loadTheme()
    ui._cmlGuidePending=not Theme.getPreferences().onboarded
    return true
end

function Menu.sync(ui)
    local btn=ui and ui._cmlPacksBtn
    if not btn or not ui.buttonPanel or Visibility.paused(ui) then return end
    if ui._cmlGuidePending and not blocked(ui) and not ui._cmlMenu and type(getModStorage)=="function" then
        ui._cmlGuidePending=false
        if not Theme.getPreferences().onboarded then ThemeGuide.open(ui,true) end
    end
    -- The map entry outlives the theme studio. Re-measure after a preview,
    -- asynchronous font load or cancellation before avoiding other map tools.
    local revision=Text.fontRevision()
    if revision~=btn._cmlBrandRevision then
        btn._cmlBrandRevision=revision
        local brand=tr("Brand")
        if btn.title~=brand and btn.setTitle then btn:setTitle(brand) end
        local height=math.max(ui.buttonPanel.height or 48,Text.getFontHeight(UIFont.Small)+10)
        if btn.height~=height and btn.setHeight then btn:setHeight(height) end
        local width=Text.calcButtonWidth(brand,math.max(54,height))
        if btn.width~=width then
            if btn.setWidth then btn:setWidth(width) else btn.width=width end
        end
    end
    local x,y=buttonPosition(ui,btn.width,btn.height)
    if btn.x~=x then btn:setX(x) end
    if btn.y~=y then btn:setY(y) end
    local locked=blocked(ui)
    if btn._cmlEnabled~=(not locked) then
        btn._cmlEnabled=not locked
        btn:setEnable(not locked)
    end
    local w=ui._cmlMenu
    if not w or Visibility.hidden(w) then return end
    if locked or (ui.optionsUI and ui.optionsUI:isVisible()) then Menu.close(ui)
    elseif w.fontRevision~=revision then
        -- Rebuild the measured rows when a pending face becomes available.
        Menu.close(ui)
        open(ui)
        if ui._cmlMenu then ui._cmlMenu:showTab(w.tab,w.page) end
    elseif y<w.height+2 then Menu.close(ui)
    else position(ui,w) end
end

return Menu
