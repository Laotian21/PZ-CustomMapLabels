if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local files,world={},"home"
function isClient() return false end
function getCurrentSaveName() return "Sandbox/"..world end
function getTimestampMs() return 1700000000000 end
function getModStorage()
    return {exists=function(_,path) return files[path]~=nil end,
        reader=function(_,path) local raw=files[path];return {readLine=function() local v=raw;raw=nil;return v end,close=function() end} end,
        writer=function(_,path) return {write=function(_,raw) files[path]=raw end,close=function() end} end}
end
local Controller=require("CML_CanvasController")
local Store=require("CML_CanvasStore")
local Bridge=require("CML_NoteBridge")
local Links=require("CML_NoteLinks")
local Write=require("CML_NoteBridgeWrite")
local Pack=require("CML_PackManager")
local Model=require("CML_CanvasModel")
local lock="missing"
Pack.getEditingLockStatus=function() return lock end
local function yes() return true end
local function no() return false end
local mutations,adds=0,0
local lastAdd
local function make(text,x,y)
    local sym={text=text,x=x,y=y,r=.2,g=.2,b=.2,a=1,ax=.25,ay=.75,scale=.8,angle=37,mp=true,lo=0,hi=24,
        isText=yes,isTexture=no,isShared=no,isUserDefined=yes,isApplyZoom=yes,canClientModify=yes,
        getUntranslatedText=function() return nil end,getLayerID=function() return "text-note" end}
    local function field(key) return function(self) return self[key] end end
    for method,key in pairs({getWorldX="x",getWorldY="y",getAnchorX="ax",getAnchorY="ay",getTranslatedText="text",getScale="scale",getRed="r",getGreen="g",getBlue="b",getAlpha="a",getRotation="angle",isMatchPerspective="mp",getMinZoom="lo",getMaxZoom="hi"}) do sym[method]=field(key) end
    function sym:setPosition(a,b) self.x,self.y=a,b;mutations=mutations+1 end
    function sym:setAnchor(a,b) self.ax,self.ay=a,b end
    function sym:setRGBA(r,g,b,a) self.r,self.g,self.b,self.a=r,g,b,a end
    function sym:setScale(n) self.scale=n end
    function sym:setRotation(n) self.angle=n end
    function sym:setMinZoom(n) self.lo=n end
    function sym:setMaxZoom(n) self.hi=n end
    function sym:setMatchPerspective(b) self.mp=b end
    function sym:setTranslatedText(t) self.text=t end
    return sym
end
local original,other=make("warehouse",10.004,20.005),make("second",30,40)
local symbols={original,other}
local api={getSymbolCount=function() return #symbols end,getSymbolByIndex=function(_,i) return symbols[i+1] end,
    getDefaultTextLayerID=function() return "text-note" end}
function api:addTranslatedText(text,layer,x,y)
    assert(layer=="text-note");adds=adds+1;lastAdd={text=text,layer=layer,x=x,y=y}
    local sym=make(text,x,y);symbols[#symbols+1]=sym;return sym
end
local illiterate,write,erase=false,true,true
CharacterTrait={ILLITERATE="illiterate"}
local typePen,tagPen=true,false
ItemTag={get=function(v) return v end}
ResourceLocation={of=function(v) return v end}
local player={hasTrait=function() return illiterate end,getInventory=function()
    return {containsTypeRecurse=function(_,item) return typePen and item=="Pencil" end,
        containsTagRecurse=function(_,tag) return tagPen==tag end}
end}
local function gray() return .2 end
local function redR() return .9 end
local function redG() return .1 end
local function redB() return .1 end
local ui={javaObject={getAPIv3=function() return {getSymbolsAPIv2=function() return api end} end},
    symbolsUI={symbolsAPI=api,character=player,canWrite=function() return write end,canErase=function() return erase end,
        colorButtonInfo={{item="Pencil",colorInfo={getR=gray,getG=gray,getB=gray}},
            {item="RedPen",colorInfo={getR=redR,getG=redG,getB=redB}}}},
    mapAPI={getZoomF=function() return 11 end,getWorldScale=function() return 2 end}}
local function open()
    local s=assert(Store.openCurrent());local c=assert(Controller.new(s.doc));c.noteSession=s
    local state={session=s,controller=c,ui=ui,changed=function(self) self.dirty=true end,validateContext=function(self) return Store.isCurrent(self.session) end}
    ui._cmlCanvasRuntime=state
    return state,c,s
end
local function convert(_,r)
    return {kind="text",text=r.text,x=r.x,y=r.y,style={anchorX=r.anchorX,anchorY=r.anchorY,rotation=r.rotation,matchPerspective=r.matchPerspective,
        fontSize=16,referenceScale=1,ink={r=r.r,g=r.g,b=r.b,a=r.a}}},nil,32
end
local real=require
local pauseCalls=0
local mapText=real("CML_MapText")
mapText.pause=function() pauseCalls=pauseCalls+1;return true end
function require(k)
    if k=="CML_MapSources" then return {collect=function() return {{kind="native",sym=original,x1=9,x2=13,y1=19,y2=25}} end,
        toItem=convert,inactive=function() return nil end} end
    return real(k)
end
local state,c,s=open()
local function choose(mode)
    local hit=assert(Bridge.hits(ui,10,21))[1]
    return Bridge.take(state,hit,mode,mode=="relink" and c:selected() or nil)
end
original.isShared=yes;assert(not Bridge.hits(ui,10,21));original.isShared=no
original.text="???";assert(not Bridge.hits(ui,10,21));original.text="warehouse"
lock="corrupted";assert(not Bridge.hits(ui,10,21));lock="missing"
assert(choose("replace"));local id=c.selectedId
assert(c:selected().x==10.004 and c:selected().style.rotation==37 and c:selected().style.matchPerspective)
assert(Links.nativeId(ui,original)==id and Links.nativeReplacement(ui,original).id==id)
assert(c:updateSelected({text="  first\nsecond  ",x=13,y=21}))
local function preview(mode) return Write.preview(state,mode or "write") end
local ticket=assert(preview());assert(ticket.output.text=="first second")
assert(ticket.output.anchorX==.25 and ticket.output.anchorY==.75)
Write.cancel(state);assert(not Write.confirm(state,ticket) and mutations==0 and adds==0)
for _,key in ipairs({"pen","eraser","literacy","shared","lock","world","move","style","wrapper","multiple","selection"}) do
    ticket=assert(preview())
    if key=="pen" then write=false elseif key=="eraser" then erase=false elseif key=="literacy" then illiterate=true
    elseif key=="shared" then original.isShared=yes elseif key=="lock" then lock="io_error" elseif key=="world" then world="other"
    elseif key=="move" then original.x=10.0041 elseif key=="style" then original.angle=38
    elseif key=="wrapper" then symbols[1]=make("warehouse",10.004,20.005)
    elseif key=="multiple" then other.x,other.y=original.x,original.y
    elseif key=="selection" then c:clearSelection() end
    assert(not Write.confirm(state,ticket),key);assert(mutations==0 and adds==0,key)
    write,erase,illiterate,lock,world,original.isShared=true,true,false,"missing","home",no
    original.x,original.angle,symbols[1],other.x,other.y=10.004,37,original,30,40
    assert(c:setSelection({id},id))
end
local raw=assert(Model.encode(c.doc));assert(not raw:find("warehouse",1,true))
ticket=assert(preview());assert(Write.confirm(state,ticket));assert(not Write.confirm(state,ticket))
assert(pauseCalls==1)
assert(mutations==1 and original.text=="first second" and original.x==13 and original.scale==.8
    and original.r==.2 and original.g==.2 and original.b==.2 and other.text=="second" and #symbols==2)
assert(Model.encode(c.doc)==raw and Links.nativeId(ui,original)==id)
typePen,tagPen=false,false
local unavailable,unavailableWhy=preview()
assert(not unavailable and unavailableWhy=="Tools")
tagPen="RedPen"
ticket=assert(preview());assert(ticket.output.r==.9 and ticket.output.g==.1 and ticket.output.b==.1)
Write.cancel(state);typePen,tagPen=true,false
assert(c:undoOnce());assert(original.text=="first second" and mutations==1);assert(c:redoOnce())
assert(c:updateSelected({text=string.rep("a",46)}));local t,why=preview();assert(not t and why=="Long")
assert(not preview("new") and adds==0 and mutations==1)
assert(c:updateSelected({text=string.rep("a",45)}));assert(preview());Write.cancel(state)
local old=original.setRotation;local first=true
original.setRotation=function(self,n) if first then first=false;error("setter") end;old(self,n) end
assert(c:updateSelected({x=90}));local failed,reason=Write.confirm(state,assert(preview()));assert(not failed and reason=="Restored",reason)
assert(pauseCalls==3)
-- If a visibility lease cannot be released during recovery, leave the
-- uncertain object alone and ask for inspection instead of claiming success.
local beforePause=mapText.pause
local attempts=0
mapText.pause=function() attempts=attempts+1;return true,attempts==1 end
first=true
local partial,warning=Write.confirm(state,assert(preview()))
assert(not partial and warning=="Check" and attempts==2 and original.x==90)
original.x=13;mapText.pause=beforePause
assert(original.x==13 and original.text=="first second" and c:selected().x==90)
assert(Store.saveCurrent(s));Store.releaseCurrent(s);Store.clearReopenCache();state,c,s=open();assert(c:setSelection({id},id))
assert(not Links.nativeId(ui,original) and Links.get(ui,id) and not preview())
assert(choose("relink"));assert(preview());Write.cancel(state)
assert(c:updateSelected({text="中文地图仓库"}))
erase=false;ticket=assert(preview("new"));assert(Write.confirm(state,ticket))
assert(#symbols==3 and adds==1 and symbols[3].text=="中文地图仓库" and lastAdd.text=="中文地图仓库"
    and lastAdd.layer=="text-note" and lastAdd.x==90 and original.text=="first second")
assert(not Write.confirm(state,ticket) and adds==1)
local add=api.addTranslatedText
api.addTranslatedText=function(self,...)
    add(self,...)
    return symbols[3]
end
symbols[3].angle=123
ticket=assert(preview("new"));assert(not Write.confirm(state,ticket));assert(symbols[3].angle==123)
api.addTranslatedText=add
local duplicate=make(original.text,original.x,original.y)
symbols[#symbols+1]=duplicate;assert(not Links.nativeId(ui,original));symbols[#symbols]=nil
assert(Links.nativeId(ui,original)==id)
local replaced=make(original.text,original.x,original.y)
symbols[1]=replaced;assert(not Links.nativeId(ui,replaced));assert(not Links.nativeId(ui,original))
symbols[1]=original;assert(Links.nativeId(ui,original)==id)
erase=true
local function noop() end
UIFont={Small="Small"}
local tm={getFontHeight=function() return 16 end,MeasureStringX=function(_,font,t) return #t*8 end}
function getTextManager() return tm end
function getText(k) return k end
local function widget(x,y,w,h)
    local a={x=x,y=y,width=w,height=h,children={},visible=true,initialise=noop,instantiate=noop,
        drawText=noop,setMultipleLine=noop,setMaxLines=noop,setMaxTextLength=noop}
    function a:setX(v) self.x=v end
    function a:setY(v) self.y=v end
    function a:setWidth(v) self.width=v end
    function a:setHeight(v) self.height=v end
    function a:setVisible(v) self.visible=v end
    function a:isVisible() return self.visible end
    function a:setEnable(v) self.enable=v end
    function a:setScrollHeight(v) self.total=v end
    function a:addChild(b) self.children[b]=true end
    function a:removeChild(b) assert(self.children[b]);self.children[b]=nil end
    return a
end
ISPanel={new=function(_,x,y,w,h) return widget(x,y,w,h) end}
ISButton={new=function(_,x,y,w,h,title,target,fn)
    local b=widget(x,y,w,h)
    b.title,b.target,b.onclick=title,target,fn
    function b:setTitle(t) self.title=t end
    function b:click() fn(target,self) end
    return b
end}
local view=widget(0,0,640,360)
ui.width,ui.height,ui.children,ui.addChild,ui.removeChild=view.width,view.height,view.children,view.addChild,view.removeChild
local bar={map=ui,state=state,fontH=16,row=25,buttons={}}
ui._cmlCanvasToolbar=bar
local UI=require("CML_NoteBridgeUI")
local function button(key)
    local p=bar.popup;assert(p and p.width<=ui.width and p.height<=ui.height,key)
    p:render()
    for _,b in ipairs(p.buttons) do if b.key==key then return b end end
    error(key)
end
UI.open(bar);button("Review"):click();assert(state.notePick and not bar.popup)
UI.pick(bar,10,21);button("Cancel"):click();assert(not bar.popup and not state.notePick)
UI.open(bar);button("write"):click();assert(state.noteTicket)
local stale=button("ConfirmWrite");button("Cancel"):click();stale:click()
assert(not bar.popup and not state.noteTicket and original.text=="first second")
UI.open(bar);button("new"):click();local confirm=button("ConfirmNew");local before=adds
confirm:click();confirm:click();assert(adds==before+1 and not bar.popup and not state.noteTicket)
assert(pauseCalls==6)
original.text="modified";assert(not preview() and not Links.nativeId(ui,original))
assert(choose("relink"));assert(preview());Write.cancel(state)
other.x,other.y,other.text=original.x,original.y,original.text;assert(not preview());assert(not choose("relink"))
-- A brand-new canvas letter has a top-left origin. Its colour and position
-- in the preview match the painted object, even without an explicit anchor.
assert(c:create({kind="text",x=105,y=120,text="New",style={ink="#ff0000"}}))
tagPen="RedPen"
local free=assert(preview("new"));assert(free.output.anchorX==0 and free.output.anchorY==0 and free.output.r==.9)
Write.cancel(state)
print("P4 private note preview, identity, rollback, write, copy and re-entry passed")
