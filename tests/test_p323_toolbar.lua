-- Exercise the actual menu, captions, palette and nested button callbacks.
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
local Theme=require("CML_Theme")
local Toolbar=require("CML_CanvasToolbar")
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local Styles=require("CML_CanvasStyles")
local named={}
for i=1,24 do named[i]={id="preset"..i,name="Local template "..i} end
Styles.namedList=function() return named end
local map=W:new(90,140,1600,840)
local s={tool="text",controller=assert(Controller.new(assert(Model.new("menu")))),sides=6}
local bar
function s:action(key,arg)
    assert(not bar.popup,"popup blocked action "..key)
    self.last=key
    if key=="shapeFill" then self.shapeFill=not Styles.quick(self,key)
    elseif key=="sides" then self.sides=self.sides+arg
    elseif key=="nextTextSize" or key=="shapeWidth" or key=="namedPreset" or key:find("Color") then self[key]=arg
    elseif key~="newDraft" then self.tool=key end
    return true
end
local function find(p,k,arg)
    for _,b in ipairs(p.buttons) do if b.key==k and (not arg or b.arg==arg) then return b end end
end
local function click(p,k,arg) assert(find(p,k,arg),"missing "..k):click() end
local function escape() assert(Toolbar.key(map,1,false) and Toolbar.key(map,1,true)) end
local function detached() for _ in pairs(map.children) do error("map child leaked") end end
local function inside(p)
    assert(p.x>=0 and p.y>=0 and p.x+p.width<=map.width and p.y+p.height<=map.height)
    for _,b in ipairs(p.buttons) do
        assert(b.x>=0 and b.y>=0 and b.x+b.width<=p.width and b.y+b.height<=p.height,b.key)
    end
end
for _,theme in ipairs({"obsidian","atlas_dark","atlas_light","stealth","classic_vanilla"}) do
    assert(Theme.setPreset(theme))
    map.width,map.height,font=1600,840,18
    bar=Toolbar.open(map,s)
    click(bar,"more")
    local p=bar.popup
    assert(p.dropdown and not p.group and not find(p,"share"))
    local anchor=assert(find(bar,"more"))
    assert(p.y==bar.y+anchor.y+anchor.height+6 and #p.buttons==3 and not find(p,"dismiss"))
    inside(p)
    for _,k in ipairs({"editGroup","assistGroup","fileGroup"}) do assert(find(p,k),k) end
    local row=find(p,"assistGroup")
    row.mouseOver=true;row:onMouseMove(1,1);p:render()
    local sub=assert(p.flyout)
    inside(sub)
    assert(find(sub,"smartSnap") and find(sub,"styles"))
    assert((find(sub,"iconMode")~=nil)==(theme~="classic_vanilla"))
    assert(sub.x>=p.x+p.width or sub.x+sub.width<=p.x)
    assert(#bar:hitRects()==4 and Toolbar.contains(map,sub.x+2,sub.y+2))
    assert(not Toolbar.outsideDown(map,sub.x+2,sub.y+2))
    escape();assert(bar.popup==p and not p.flyout and not map.children[sub])
    escape();assert(not bar.popup)
    click(bar,"more")
    local b=find(bar,"eraser")
    b.pressed=true
    assert(Toolbar.outsideDown(map,bar.x+b.x+3,bar.y+b.y+3) and not b.pressed)
    assert(not bar.popup and s.tool=="text")
    click(bar,"more");click(bar,"layers");assert(not bar.popup)
    map.width,map.height,font=800,600,34
    bar:render();click(bar,"more");p=bar.popup
    click(p,"fileGroup");inside(p)
    assert(p.narrow and not p.flyout and find(p,"menuReturn"))
    click(p,"menuReturn");assert(not p.group and find(p,"fileGroup"))
    click(p,"assistGroup");escape();assert(bar.popup==p and not p.group)
    escape();assert(not bar.popup)
    Toolbar.close(map);detached()
end
map.width,map.height,font=1920,900,18
bar=Toolbar.open(map,s)
isGamePaused=function() return true end
UIManager={isShowPausedMessage=function() return true end}
bar:render()
click(bar,"more")
local more=assert(find(bar,"more"))
local root=bar.popup
assert(root.y==bar.y+more.y+more.height+6,"unrelated pause banner displaced menu")
click(root,"assistGroup")
local fly=assert(root.flyout)
local top,bottom,half=require("CML_Packs_UIUtil").pauseBand(map,font)
assert(fly.x+fly.width<=map.width/2-half or fly.x>=map.width/2+half or fly.y>=bottom or fly.y+fly.height<=top)
escape();escape()
isGamePaused,UIManager=nil,nil
bar:render()
-- P3.26c Scheme 1 desktop text sub-toolbar:
-- [Text] [Note] [Extended annotations v] | [Templates v] [Color] [Size] [Eyedropper] [New]
for _,k in ipairs({"text","note","annotations","templates","nextTextColor","nextTextSize","stylePick","newDraft"}) do assert(find(bar,k),k) end
for _,k in ipairs({"callout","guideList","bracketNote","verticalShop","number"}) do assert(not find(bar,k),"outer bar should not show "..k) end
-- Extended annotations dropdown holds all 5 built-in annotation tools and reflects active selection
click(bar,"annotations")
local extMenu=bar.popup
for _,k in ipairs({"callout","guideList","bracketNote","verticalShop","number"}) do assert(find(extMenu,k),k) end
assert(not find(extMenu,"text") and not find(extMenu,"note"))
click(extMenu,"number");assert(s.tool=="number" and not find(bar,"newDraft"))
assert(find(bar,"annotations").title=="number")
click(bar,"text");click(bar,"newDraft");assert(s.last=="newDraft")
click(bar,"nextTextSize");assert(s.nextTextSize==22)
-- Templates dropdown strictly contains player templates + save/manage (no built-in tools, no styles)
click(bar,"templates")
local menu=bar.popup
for _,k in ipairs({"callout","guideList","bracketNote","verticalShop","number","styles"}) do
    assert(not find(menu,k),"templates must not contain "..k)
end
assert(menu.pages>1)
while menu.page<menu.pages do click(menu,"menuNext") end
assert(find(menu,"saveTemplate") and find(menu,"manageTemplates"))
assert(not find(menu,"styles"))
click(menu,"namedPreset","preset24");assert(s.namedPreset=="preset24" and not bar.popup)
-- Empty custom templates list shows disabled localized placeholder
local savedNamed=named
Styles.namedList=function() return {} end
click(bar,"templates")
local emptyMenu=bar.popup
local ph=assert(find(emptyMenu,"emptyTemplates"))
assert(ph.enable==false,"emptyTemplates placeholder must be disabled")
assert(find(emptyMenu,"saveTemplate") and find(emptyMenu,"manageTemplates"))
escape()
Styles.namedList=function() return savedNamed end
-- Narrow / 800x600 auto-collapse to Scheme 2 [textTypes v]
map.width,map.height,font=800,600,26
bar:render()
assert(find(bar,"textTypes") and not find(bar,"annotations"))
click(bar,"textTypes")
for _,k in ipairs({"text","note","callout","guideList","bracketNote","verticalShop","number"}) do
    assert(find(bar.popup,k),"textTypes missing "..k)
end
escape()
map.width,map.height,font=1920,900,18
bar:render()
click(bar,"rect");assert(not find(bar,"triangle"))
click(bar,"shapePicker")
for _,k in ipairs({"rect","square","circle","ellipse","triangle","polygon","regular"}) do assert(find(bar.popup,k),k) end
assert(find(bar.popup,"ellipse").tooltip:find("shapeShift"))
click(bar.popup,"regular");assert(bar.sizeEntry and s.tool=="regular")
click(bar,"sides",1);assert(s.sides==7)
local fill=Styles.quick(s,"shapeFill")
click(bar,"shapeFill");assert(s.shapeFill~=fill)
click(bar,"shapeWidth");assert(s.shapeWidth==2.5)
local function color(key)
    find(bar,key):render()
    click(bar,key)
    local p=assert(bar.popup)
    assert(p.palette and p.Inherit and map.children[p])
    p.hexBox:setText("#33669980")
    p.Apply:click()
    assert(not bar.popup and not map.children[p] and s[key].r==51/255 and s[key].a==128/255)
    click(bar,key);bar.popup.Inherit:click()
    assert(not s[key] and not bar.popup)
    click(bar,key);escape();assert(not bar.popup)
end
color("shapeFillColor");color("shapeStrokeColor")
click(bar,"text");color("nextTextColor")
click(bar,"freehand");color("pencilColor");assert(bar.slider)
click(bar,"quickColor")
assert(require("CML_Palette").list("recent")[1]=="#F59E0B")
click(bar,"pencilColor");Toolbar.close(map)
detached()
print("P3.23 toolbar cascade, palette, templates and shape controls passed")
