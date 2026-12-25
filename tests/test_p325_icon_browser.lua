-- Exercise registry enumeration, icon controls, filtering, scrolling and popup ownership.
if package and package.path then
    package.path="src/CustomMapLabels_Packs/42/media/lua/client/?.lua;src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path
end
UIFont={Small=1}
local font=18
function getText(k) return k:gsub("^UI_CML_BoardBar_","") end
local tm={getFontHeight=function() return font end,MeasureStringX=function(_,f,t) return #t*math.floor(font*.54) end}
function getTextManager() return tm end
local function noop() end
local W={initialise=noop,instantiate=noop,drawText=noop,drawRect=noop,drawRectBorder=noop}
function W:new(x,y,w,h)
    return setmetatable({x=x,y=y,width=w,height=h,children={}},{__index=self})
end
function W:setX(n) self.x=n end
function W:setY(n) self.y=n end
function W:setWidth(n) self.width=n end
function W:setHeight(n) self.height=n end
function W:setTitle(t) self.title=t end
function W:setVisible(v) self.visible=v end
function W:setEnable(v) self.enable=v end
function W:setText(t) self.text=t end
function W:getText() return self.text end
function W:unfocus() self.focused=false end
function W:isFocused() return self.focused end
function W:setCapture(v) self.capture=v end
function W:addChild(w) assert(not self.children[w]);self.children[w]=true end
function W:removeChild(w) assert(self.children[w]);self.children[w]=nil end
function W:click() self.onclick(self.target,self) end
ISPanel=W
ISButton={new=function(_,x,y,w,h,title,owner,fn)
    local b=W:new(x,y,w,h)
    b.title,b.target,b.onclick=title,owner,fn
    return b
end}
ISTextEntryBox={new=function(_,text,x,y,w,h) local e=W:new(x,y,w,h);e.text=text;return e end}
local ids={"Apple","Apple","House","Gun","Skull","Heart","Star","MedCross","MissingFixture"}
for i=1,145 do ids[#ids+1]="Extension"..i end
local reg={}
function reg:getSymbolCount() return #ids end
function reg:getSymbolByIndex(i) return {getId=function() return ids[i+1] end} end
function reg:getSymbolById(id)
    return {getTexturePath=function() return "media/"..id end,
        getWidth=function() return 32 end,getHeight=function() return 24 end,
        getTab=function() return "Group"..tostring((tonumber(id:match("%d+")) or 0)%12) end}
end
MapSymbolDefinitions={getInstance=function() return reg end}
local draws=0
function getTexture(path) if path~="media/MissingFixture" and not path:find("media/ui/") then return {path=path} end end
function W:drawTextureScaled(tex,x,y,w,h,a,r,g,b)
    assert(tex and w>0 and h>0 and r and g and b)
    draws=draws+1
end
local Theme=require("CML_Theme")
local Toolbar=require("CML_CanvasToolbar")
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local Catalog=require("CML_IconCatalog")
assert(Catalog.get("Extension145").tab=="Group1")
assert(Catalog.get("Apple").overridden and not Catalog.get("House").overridden)
local map=W:new(0,0,1280,760)
local s={tool="icon",iconSymbolId="Apple",controller=assert(Controller.new(assert(Model.new("icons"))))}
local bar
function s:action(key,arg)
    -- Personal icon catalog applies a tile immediately while remaining open
    -- so consecutive placements can use the same floating browser.
    if key~="iconSymbol" and key~="iconRecent" then assert(not bar.popup) end
    if key=="iconSymbol" or key=="iconRecent" then self.iconSymbolId=arg;Catalog.noteRecent(arg)
    elseif key=="iconColor" then self.iconColor=arg
    else self.last=key end
    return true
end
local function find(p,k,index)
    for _,b in ipairs(p.buttons) do if b.key==k and (not index or b.tabIndex==index) then return b end end
end
local function click(p,k,index) assert(find(p,k,index),"missing "..k):click() end
local function inside(p)
    for _,b in ipairs(p.buttons) do
        assert(b.x>=0 and b.y>=0 and b.x+b.width<=p.width and b.y+b.height<=p.height,b.key)
    end
end
for _,preset in ipairs({"obsidian","atlas_light","classic_vanilla"}) do
    assert(Theme.setPreset(preset))
    if preset~="obsidian" then map.width,map.height,font=800,600,34 end
    bar=Toolbar.open(map,s)
    local count,colors=0,0
    for _,b in ipairs(bar.buttons) do
        if b.key=="iconRecent" then count=count+1;b:render() end
        if b.key=="iconSwatch" then colors=colors+1;b:render() end
    end
    assert(count==6 and colors==5 and draws>=6)
    for _,k in ipairs({"iconLibrary","iconScale","iconPerspective","vanillaSymbols","iconColor"}) do assert(find(bar,k),k) end
    click(bar,"iconSwatch");assert(s.iconColor and s.iconColor.r)
    click(bar,"iconColor")
    local picker=assert(bar.popup)
    assert(picker.palette and picker.Inherit and map.children[picker])
    picker.hexBox:setText("#33669980")
    picker.Apply:click()
    assert(not bar.popup and not map.children[picker] and s.iconColor.r==51/255 and s.iconColor.a==128/255)
    click(bar,"iconColor");bar.popup.Inherit:click()
    assert(not s.iconColor and not bar.popup)
    click(bar,"iconLibrary")
    local p=assert(bar.popup)
    assert(p.kind=="iconCatalog" and p.isCascading)
    assert(p.y>=bar.y+bar.height and p.y+p.height<=map.height)
    p:prerender();p:render();inside(p)
    local host
    if p.narrow then
        assert(not p.flyout.visible and #p.sourceButtons>=1)
        p.sourceButtons[1]:click()
        assert(p.drillIn)
        host=p
        assert(find(host,"menuReturn"))
    else
        host=assert(p.flyout)
        assert(host.visible and host.x>=p.x+p.width)
    end
    host:prerender();host:render();inside(host)
    assert(#p.tabs==9 and #p.rows>145 and #p.cells<#p.rows)
    local first=p.cells[1].item
    p.cells[1]:render();p.cells[1]:onMouseWheel(1)
    assert(p.offset==1 and p.cells[1].item~=first)
    p.cells[1]:onRightMouseUp()
    click(host,"category",2);assert(#p.rows==1)
    p.cells[1]:onRightMouseUp();assert(#p.rows==0)
    click(host,"category",1);assert(#p.rows>145)
    while not find(host,"category",8) do click(host,"tabNext") end
    click(host,"category",8);assert(#p.rows>0 and #p.rows<=#Catalog.list())
    click(host,"category",1)
    p.entry:setText("MissingFixture");p.entry:onTextChange();assert(#p.rows==1 and not p.cells[1].tex)
    p.cells[1]:render();p.cells[1]:click();host:render()
    p.entry:setText("Extension145");p.entry:onTextChange()
    assert(#p.rows==1 and p.rows[1].id=="Extension145")
    p.cells[1]:click()
    if p.narrow then
        click(host,"menuReturn");assert(not p.drillIn and #p.sourceButtons>=1)
        p.sourceButtons[1]:click();assert(p.drillIn)
    end
    click(host,"apply");assert(not bar.popup and s.iconSymbolId=="Extension145")
    assert(find(bar,"iconRecent").arg=="Extension145")
    click(bar,"iconLibrary")
    local p2=assert(bar.popup)
    if p2.narrow then p2.sourceButtons[1]:click() end
    p2:prerender();p2.closeButton:click()
    assert(not bar.popup)
    Toolbar.close(map)
    for _ in pairs(map.children) do error("leaked popup") end
end
print("p325_icon_browser: ok")
