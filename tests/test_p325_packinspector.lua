-- The draft inspector must write only via the current editor session.
if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end
UIFont={Small="Small"}
function getText(key) return key end
local function noop() end
local function widget(x,y,width,height)
    local w={x=x,y=y,width=width,height=height,initialise=noop,instantiate=noop}
    function w:setX(v) self.x=v end
    function w:setY(v) self.y=v end
    function w:setWidth(v) self.width=v end
    function w:setHeight(v) self.height=v end
    function w:setVisible(v) self.visible=v end
    return w
end
ISPanel={}
function ISPanel:new(x,y,width,height)
    local p=widget(x,y,width,height)
    p.children={}
    p.drawText,p.drawRect,p.drawRectBorder=noop,noop,noop
    function p:addChild(child) self.children[child]=true end
    function p:removeChild(child) self.children[child]=nil end
    return p
end
ISButton={}
function ISButton:new(x,y,width,height,title,target,fn)
    local b=widget(x,y,width,height)
    b.title=title
    function b:setEnable(v) self.enabled=v end
    function b:setTitle(v) self.title=v end
    -- Deliver stale callbacks even when a detached native control was disabled.
    function b:click() fn(target,self) end
    return b
end
ISTextEntryBox={}
function ISTextEntryBox:new(text,x,y,width,height)
    local b=widget(x,y,width,height)
    b.value=text
    function b:setText(v) self.value=v end
    function b:getInternalText() return self.value end
    function b:setEditable(v) self.editable=v end
    function b:unfocus() self.focused=false end
    return b
end

local Props=require("CML_CanvasProperties")
local Layout=require("CML_Packs_UIUtil")
local Palette=require("CML_Palette")
function Palette.open(ui,opts)
    local picker={opts=opts}
    function picker:closePanel() opts.onClose(self) end
    return picker
end
local function checkBounds(w,ui)
    assert(w.y>=160 and w.y+w.height<=ui.height and w.x>=0 and w.x+w.width<=ui.width)
    local placed={}
    for _,items in ipairs({w.boxes,w.buttons}) do
        for key,b in pairs(items) do
            assert(b.x>=0 and b.y>=w.row and b.width>0 and b.height>0,key)
            assert(b.x+b.width<=w.width and b.y+b.height<=w.height,key)
            for _,a in ipairs(placed) do
                assert(a.x+a.width<=b.x or b.x+b.width<=a.x or a.y+a.height<=b.y or b.y+b.height<=a.y,key)
            end
            placed[#placed+1]=b
        end
    end
end
local function exercise(width,height,font)
    Layout.getFontHeight=function() return font end
    local ui=ISPanel:new(0,0,width,height)
    ui._cmlPackCanvasToolbar={y=66,height=88}
    local state={writes=0}
    ui._cmlPackCanvas=state
    function state:canEdit() return not self.recovery end
    function state:edit(e,patch)
        assert(self:canEdit() and self.selected==e and not e.deleted)
        if self.fail then return false,"UI_CML_CanvasProps_Invalid" end
        for k,v in pairs(patch) do e.snap[k]=v end
        e.revision=e.revision+1
        self.writes=self.writes+1
        return true
    end
    function state:deleteSelected() self.selected.deleted=true end
    function state:restoreSelected() self.selected.deleted=false end
    function state:openIcons(e) self.icons=e end
    for _,kind in ipairs({"text","texture"}) do
        local e={snap={kind=kind,x=8,y=6,scale=1,rotation=0},revision=1}
        local content=kind=="text" and "text" or "symbolId"
        e.snap[content]=kind=="text" and "Test" or "Apple"
        state.selected=e
        local ok,w=Props.openPack(ui,state,e)
        assert(ok and Props.packIsOpen(ui))
        checkBounds(w,ui)
        w:render()
        if kind=="texture" then w.buttons.icons:click();assert(state.icons==e)
        else assert(not w.buttons.icons) end
        local before=state.writes
        w.boxes[content]:setText("ArrowNorth")
        w.boxes.scale:setText("51")
        assert(not Props.flushPack(ui) and state.writes==before)
        w.boxes.scale:setText("3.5")
        w.boxes.rgba:setText("#12AC45AA")
        state.fail=true
        assert(not Props.flushPack(ui) and e.snap.scale==1)
        state.fail=nil
        assert(Props.flushPack(ui) and state.writes==before+1)
        assert(e.snap[content]=="ArrowNorth" and e.snap.scale==3.5 and e.snap.a==170/255)
        assert(Props.flushPack(ui) and state.writes==before+1)
        w.buttons.view:click()
        assert(e.snap.matchPerspective)
        w.buttons.palette:click()
        local picker=w.picker
        assert(picker and not Props.flushPack(ui))
        assert(picker.opts.onApply({r=1,g=0,b=0,a=.5}))
        picker:closePanel()
        assert(e.snap.r==1 and e.snap.a==.5)
        assert(not picker.opts.onApply({r=0,g=0,b=0,a=1}))
        w.buttons.delete:click()
        assert(e.deleted and not w.buttons.apply.enabled and not w.boxes.x.editable)
        w.buttons.delete:click()
        assert(not e.deleted and w.boxes.x.editable)
        e.snap.x=100
        w:sync()
        assert(tonumber(w.boxes.x.value)==100)
        e.snap.x=8;e.revision=e.revision+1
        w:sync()
        assert(tonumber(w.boxes.x.value)==8)
        ui._cmlPackDiffReview={}
        w.buttons.delete:click()
        assert(not e.deleted and not Props.flushPack(ui))
        ui._cmlPackDiffReview=nil
        state.recovery=true
        w.buttons.delete:click()
        assert(not e.deleted and not Props.flushPack(ui))
        state.recovery=nil
        state.selected={}
        w.buttons.delete:click()
        assert(not state.selected.deleted and not Props.flushPack(ui))
        state.selected=e
        Props.closePack(ui)
        w.buttons.delete:click()
        assert(not e.deleted and not Props.packIsOpen(ui) and not ui.children[w] and Props.flushPack(ui))
    end
end
exercise(1280,760,16)
exercise(800,600,27)
print("P3.25b draft inspector layout, edits, history refresh and stale callbacks PASS")
