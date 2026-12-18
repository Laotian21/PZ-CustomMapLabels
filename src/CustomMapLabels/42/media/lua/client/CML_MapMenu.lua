local Theme=require("CML_Theme")
-- Map child anchored above CML. Packs contributes its own actions when loaded.
local Options=require("CML_Options")
local Engine=require("CML_Engine")
local Map=require("CML_MapIndex")
local Menu={}
local function tr(id) return getText("UI_CML_Menu_"..id) end
local function measure(s)
    local tm=getTextManager and getTextManager()
    return tm and math.ceil(tm:MeasureStringX(UIFont.Small,s)) or #s*9
end

local function blocked(ui)
    return ui._cmlDraftWindow or ui._cmlCoverage or ui._cmlAuthorStyle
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
    if Menu.extend then Menu.extend(ui,action,check,center) end
    local tool=CustomMapLabels.DebugTool
    if tool then
        action("Personal",function()
            local x,y=center(ui)
            return tool.openModLabelWorkbench(ui,x,y,true)~=nil
        end)
        action("Diagnostics",function()
            local w=tool.openCoverage(ui,center(ui))
            if w then w:switchView() end
            return w~=nil
        end)
        action("PickInspect",function() return tool.pickCoverage(ui) end)
        action("Inspect",function() return tool.openCoverage(ui,center(ui))~=nil end)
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
    local priority={Packs=1,Personal=2,Diagnostics=3,PickInspect=4,Inspect=5,Organize=6,Guide=7,Area=8,Full=9,
        Import=10,Overlap=11,EditArea=12,Author=13,Reload=14,masterSwitch=15,enableModLabels=16,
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
    if not ISPanel then require("ISUI/ISPanel") end
    if not ISTickBox then require("ISUI/ISTickBox") end
    local tm=getTextManager and getTextManager()
    local fh=tm and tm:getFontHeight(UIFont.Small) or 18
    local step=math.max(30,fh+12)
    local data=Menu.entries(ui)
    local width=math.max(212,2*math.max(measure(tr("Tools")),measure(tr("Display")),measure(tr("Failed")))+48)
    local counts={0,0}
    for _,row in ipairs(data) do
        row.text=tr(row.id)
        if row.id=="EditArea" then width=math.max(width,measure(tr("NoArea"))+36) end
        width=math.max(width,measure(row.text)+(row.read and step+38 or 36))
        counts[row.tab]=counts[row.tab]+1
        row.index=counts[row.tab]
    end
    local longest=math.max(counts[1],counts[2])
    local room=math.floor((btn.y-32)/step)-1
    local paged=longest>room
    local capacity=math.max(1,math.min(longest,room-(paged and 1 or 0)))
    local height=(capacity+1+(paged and 1 or 0))*step+22
    local w=ISPanel:new(0,0,width,height)
    w.backgroundColor={r=0.02,g=0.02,b=0.02,a=0.94}
    w.borderColor={r=0.6,g=0.6,b=0.6,a=0.75}
    w.rows,w.controls,w.tab,w.page=data,{},1,1
    w:initialise()
    if w.setWantMouseEvents then w:setWantMouseEvents(true) end
    function w:onMouseDown() return true end
    function w:onMouseUp() return true end
    function w:onRightMouseDown() return true end
    function w:onRightMouseUp() return true end
    function w:onMouseDownOutside()
        if ui._cmlMenu==self and not self:isMouseOver() and not btn:isMouseOver() then Menu.close(ui) end
    end
    function w:onRightMouseDownOutside() if ui._cmlMenu==self then Menu.close(ui) end end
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
        Theme.paint(self.tools,tab==1 and "selected" or nil)
        Theme.paint(self.display,tab==2 and "selected" or nil)
        local shown=math.min(capacity,counts[tab])
        local h=(shown+1+(pages>1 and 1 or 0))*step+22
        if self.setHeight then self:setHeight(h) else self.height=h end
        position(ui,self)
        if paged then
            self.prev:setY(h-step-5)
            self.nextPage:setY(h-step-5)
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
        Theme.paint(b)
        w:addChild(b)
        return b
    end
    local half=math.floor((width-20)/2)
    w.tools=button(8,8,half,tr("Tools"),function() w:showTab(1) end)
    w.display=button(12+half,8,half,tr("Display"),function() w:showTab(2) end)
    if paged then
        w.prev=button(8,height-step-5,half,"<",function() w:onMouseWheel(-1) end)
        w.nextPage=button(12+half,height-step-5,half,">",function() w:onMouseWheel(1) end)
    end
    for _,item in ipairs(data) do
        local row=item
        local y=13+step*(1+(row.index-1)%capacity)
        local ctl
        local function activate(_,_,value)
            if ui._cmlMenu~=w or (not row.enabled and not row.read) then return end
            if blocked(ui) then Menu.close(ui);return end
            local ok,result=pcall(row.run or row.write,value)
            if not ok then print("[CML] Menu "..row.id.." "..tostring(result)) end
            if row.read then ctl:setSelected(1,row.read()) end
            if not ok or not result then
                w.tools:setTitle(tr("Failed"))
                if row.id=="EditArea" then ctl:setTitle(tr("NoArea")) end
            elseif row.run then Menu.close(ui)
            else w.tools:setTitle(tr("Tools")) end
        end
        if row.read then
            ctl=ISTickBox:new(10,y,width-20,step-6,"",w,activate)
            ctl:initialise()
            ctl:addOption(row.text)
            w:addChild(ctl)
        else
            ctl=button(8,y,width-16,row.text,activate)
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

local function buttonPosition(panel,width,height)
    if panel.x>=width+12 then return panel.x-10-width,panel.y end
    return math.max(6,panel.x),math.max(0,panel.y-height-6)
end

function Menu.attach(ui)
    if not ui or ui._cmlPacksBtn or not ISButton or not ui.buttonPanel then return false end
    local panel=ui.buttonPanel
    local height=panel.height or 48
    local width=math.max(54,height,measure("CML")+22)
    local x,y=buttonPosition(panel,width,height)
    local btn=ISButton:new(x,y,width,height,"CML",ui,function(target)
        if not Menu.close(target) then open(target) end
    end)
    btn.anchorLeft,btn.anchorRight,btn.anchorTop,btn.anchorBottom=false,true,false,true
    btn:setTooltip(tr("Title"))
    btn:initialise()
    ui:addChild(btn)
    ui._cmlPacksBtn=btn
    return true
end

function Menu.sync(ui)
    local btn=ui and ui._cmlPacksBtn
    if not btn or not ui.buttonPanel then return end
    local x,y=buttonPosition(ui.buttonPanel,btn.width,btn.height)
    if btn.x~=x then btn:setX(x) end
    if btn.y~=y then btn:setY(y) end
    local locked=blocked(ui)
    if btn._cmlEnabled~=(not locked) then
        btn._cmlEnabled=not locked
        btn:setEnable(not locked)
    end
    local w=ui._cmlMenu
    if not w then return end
    if locked or y<w.height+2 or (ui.optionsUI and ui.optionsUI:isVisible()) then Menu.close(ui)
    else position(ui,w) end
end

return Menu
