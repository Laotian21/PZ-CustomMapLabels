-- Offline integration: only the game UI, input, clock and storage are doubles.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local function noop() end
local world,now,held,fault="alpha",1700000000000,false,nil
local files,writes,reads={},0,0
local clip
Clipboard={setClipboard=function(v) clip=v end,getClipboard=function() return clip end}
function getCurrentSaveName() return "Sandbox/"..world end
function isClient() return false end
function getTimestampMs() return now end
local middle=false
function isMouseButtonDown(button) return (button==0 and held) or (button==2 and middle) end
function getModStorage()
    return {
        exists=function(_,path) return files[path]~=nil end,
        reader=function(_,path)
            reads=reads+1
            if fault=="read" then return nil end
            local raw=files[path]
            return {readLine=function() local v=raw;raw=nil;return v end,close=noop}
        end,
        writer=function(_,path)
            assert(path:sub(1,7)=="canvas/","foreign write")
            writes=writes+1
            if fault=="write" then return nil end
            return {write=function(_,raw) files[path]=raw end,close=noop}
        end,
        delete=function(_,path) files[path]=nil;return true end,
    }
end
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
ISTextEntryBox={new=function(_,s,x,y,w,h)
    local b=widget(x,y,w,h);b.text=s
    function b:setText(t) self.text=t end
    function b:getText() return self.text end
    b.getInternalText=b.getText
    function b:focus() self.focused=true end
    function b:unfocus() self.focused=false end
    return b
end}
local function map()
    local u=widget(80,40,1600,900)
    local a={zoom=8}
    function a:getZoomF() return self.zoom end
    function a:worldToUIX(x,y) return x end
    function a:worldToUIY(x,y) return y end
    a.uiToWorldX,a.uiToWorldY=a.worldToUIX,a.worldToUIY
    u.mapAPI,u.lines,u.labels=a,0,0
    u.nativeClicks=0
    function u:nativeClose(button,arg)
        assert(button==self.closeBtn and arg==17)
        self.nativeClicks=self.nativeClicks+1
        return 37
    end
    u.closeBtn={onclick=u.nativeClose}
    function u:clickClose() return self.closeBtn.onclick(self,self.closeBtn,17) end
    function u:getMouseX() return self.mx or 300 end
    function u:getMouseY() return self.my or 350 end
    function u:setCapture(v) self.capture=v end
    function u:drawLine() self.lines=self.lines+1 end
    function u:drawTextZoomed(t) self.labels=self.labels+1;self.lastLabel=t end
    u.drawRect,u.drawRectBorder=noop,noop
    return u
end
local R=require("CML_CanvasRuntime")
local Store=require("CML_CanvasStore")
local ui=map()
local function open()
    assert(R.open(ui))
    assert(R.isEditing(ui) and ui._cmlCanvasToolbar)
    local s=assert(ui._cmlCanvasRuntime)
    return s,s.controller
end
local function down(x,y)
    held=true;assert(R.down(ui,x,y),"down")
end
local function up(x,y)
    held=false;assert(R.up(ui,x,y,false),"up")
end
local function click(x,y) down(x,y);up(x,y) end
local function esc()
    assert(R.key(ui,1,false),"escape down")
    R.key(ui,1,true)
end
local function persisted() return assert(Store.openCurrent()).doc end
local function detached()
    assert(not R.isEditing(ui) and not ui._cmlCanvasToolbar and not ui._cmlCanvasProps)
    for _ in pairs(ui.children) do error("orphan canvas panel") end
end
-- A selected symbol and its quick controls create exactly one canvas object.
do
    local old=world
    world="icon-settings"
    local state,edit=open()
    assert(state:action("icon"))
    assert(state:action("iconSymbol","House") and state:action("iconScale"))
    assert(state.iconPerspective==true, "new icon placement defaults to grounded perspective")
    assert(state:action("iconColor",{r=.8,g=.4,b=.2,a=.66}))
    assert(not state:action("iconColor",{r=2,g=.4,b=.2}))
    click(310,410)
    local item=assert(edit.doc.items[1])
    assert(item.kind=="icon" and item.symbolId=="House" and item.style.scale==1.5)
    assert(item.style.matchPerspective and item.style.ink.r==.8 and item.style.ink.a==.66)
    assert(#edit.undo==1 and state:action("undo") and #edit.doc.items==0)
    assert(state:action("iconColor",nil) and not state.iconColor)
    assert(R.close(ui));R.reset();detached()
    ui=map();world=old;writes=0
end
-- Real runtime ownership: a pinned inspector receives moves, never eraser strokes.
do
    local old=world
    world="inspect-move"
    local state,edit=open()
    assert(state:action("shapeWidth",2.5) and state:action("shapeFillColor",{r=.4,g=.7,b=.9,a=.44}))
    assert(state:action("rect"));down(170,365);up(265,427)
    assert(edit:selected().style.width==2.5 and edit:selected().style.fill.a==.44)
    assert(state:action("eraser"))
    function isCtrlKeyDown() return true end
    click(170,394);isCtrlKeyDown=nil
    local inspect=assert(ui._cmlCanvasProps)
    assert(inspect.live and not edit.gesture and #edit.doc.items==1 and #edit.undo==1)
    inspect:setMini(true)
    down(170,394);assert(ui.capture and inspect.mapDrag and not state.drag)
    R.move(ui,185,414);R.render(ui)
    assert(ui.capture and inspect.preview.item.x1==185 and edit:selected().x1==170)
    up(185,414)
    assert(not ui.capture and not inspect.mapDrag and edit:selected().x1==185 and #edit.undo==2)
    down(185,414);R.move(ui,190,420);held=false;R.render(ui)
    assert(not ui.capture and not inspect.mapDrag and not inspect.preview and #edit.undo==2 and edit:selected().x1==185)
    down(185,414);R.move(ui,205,427);esc();held=false
    assert(not ui.capture and not inspect.mapDrag and ui._cmlCanvasProps==inspect and edit:selected().x1==185)
    inspect:setMini(false);assert(inspect:history("undo") and edit:selected().x1==170)
    esc();assert(not ui._cmlCanvasProps and state.tool=="eraser")
    local ticket={controller=edit,selection=edit:selectionSet(),revision=edit.doc.revision}
    assert(state:action("duplicateSelection",ticket) and #edit.doc.items==2 and edit:selected().x1==175)
    assert(not state:action("duplicateSelection",ticket) and #edit.doc.items==2)
    assert(state:action("undo") and #edit.doc.items==1)
    assert(state:action("text") and state:action("nextTextSize",27) and state:action("newDraft"))
    inspect=assert(ui._cmlCanvasProps)
    assert(inspect.draft and tonumber(inspect.boxes.fontSize:getText())==27)
    esc();assert(not ui._cmlCanvasProps and #edit.doc.items==1)
    assert(R.close(ui));R.reset();detached()
    ui=map();world=old;writes=0
end
local s,c=open()
assert(#c.doc.items==0 and writes==0)
local bar=ui._cmlCanvasToolbar
assert(s:action("regular") and s:action("sides",-1000) and s.sides==3)
assert(s:action("sides",1000) and s.sides==128)
assert(s:action("polygon"));click(300,400);click(340,450)
assert(s.pen and #s.pen.points==2)
assert(not ui:clickClose() and ui.nativeClicks==0 and s.pen and s.statusKey=="UI_CML_Canvas_Unfinished","native close lost a pending pen")
for _,key in ipairs({"close","share","save","import","region"}) do
    assert(not s:action(key) and s.pen and #s.pen.points==2 and s.statusKey=="UI_CML_Canvas_Unfinished")
end
bar:dispatch("layers");assert(not bar.popup and s.pen)
assert(s:action("back") and #s.pen.points==1);esc();assert(not s.pen and R.isEditing(ui))
ui.onKeyRelease=noop;s:action("note");click(300,400)
ui._cmlCanvasProps.boxes.text:onOtherKey(1)
assert(not ui._cmlCanvasEsc and not ui._cmlCanvasProps and R.isEditing(ui))
-- B42 eats the release. A fresh ESC must still close the editor.
esc();detached();s,c=open();bar=ui._cmlCanvasToolbar
local y=bar.y+bar.primaryRect.y+math.floor(bar.primaryRect.height/2)
local left,right=bar.x-30,bar.x+bar.width+30
assert(left>0 and right<ui.width)
assert(R.right(ui) and not R.wheel(ui))
ui.mx,ui.my=bar.x+bar.primaryRect.x+1,y;assert(R.wheel(ui))
ui.mx,ui.my=nil,nil
s:action("freehand")
-- Both samples are clear. The unseen segment between them crosses the toolbar.
down(left,y);up(right,y)
assert(#c.doc.items==2 and #c.undo==1 and s.dirty,"one undo for two runs")
assert(#c.doc.items[1].points==1 and #c.doc.items[2].points==1,"no toolbar bridge")
s:action("undo");assert(#c.doc.items==0)
s:action("redo");assert(#c.doc.items==2)
down(300,300);assert(ui.capture and not R.wheel(ui) and R.move(ui,400,300));held=false;R.render(ui)
assert(not c.gesture and not s.drag and not ui.capture and #c.doc.items==2,"lost mouse-up")
down(300,300);bar:setVisible(false);R.render(ui)
assert(not ui.capture and not c.gesture and not s.drag and #c.doc.items==2,"hidden toolbar cancels capture")
held=false;bar:setVisible(true)
down(300,300);R.move(ui,340,300);held=false -- no up callback or render before the next press
down(600,300);assert(ui.capture);up(700,300)
assert(not ui.capture and not s.drag and not c.gesture and #c.doc.items==3,"new down cancels stale drag before starting")
assert(c.doc.items[3].points[1].x==600 and #c.doc.items[3].points==2,"no bridge to abandoned stroke")
s:action("undo");assert(#c.doc.items==2,"recovered gesture remains undoable")
down(300,300);esc();held=false
assert(R.isEditing(ui) and not c.gesture and not s.drag and #c.doc.items==2,"escape cancels drag")
ui.buttonPanel=widget(365,280,70,50)
assert(s:action("eraser"))
down(left,y);assert(ui.capture and c.gesture);held=false
down(375,300);assert(not ui.capture and not s.drag and not c.gesture,"blocked press abandons stale eraser")
up(right,y);assert(#c.doc.items==2 and #c.undo==1,"blocked press cannot commit an old erase")
assert(s:action("freehand"))
down(375,300);assert(not ui.capture and not c.gesture);up(375,300)
down(300,300);up(500,300)
assert(#c.doc.items==4 and #c.doc.items[4].points==1,"native panel interrupts sparse event")
s:action("undo")
ui.buttonPanel:setVisible(false)
for _,field in ipairs({"optionsUI","stashMapUI"}) do
    ui[field]=widget(365,280,70,50)
    assert(s:segmentBlocked(300,300,500,300) and s:segmentBlocked(375,300,375,300))
    ui[field]:setVisible(false)
    assert(not s:segmentBlocked(300,300,500,300))
end
s:action("line");down(300,300);up(500,300)
assert(#c.doc.items==3 and c.doc.items[3].kind=="line")
s:action("text");click(400,450)
local props=assert(ui._cmlCanvasProps)
assert(props.draft and props.boxes.text.focused and not s:action("undo"))
ui.mx,ui.my=props.x+10,props.y+10;assert(R.wheel(ui),"inspector consumes the wheel")
ui.mx,ui.my=400,450;assert(not R.wheel(ui),"map navigation available beside inspector")
ui.mx,ui.my=nil,nil
click(310,390);assert(not c.gesture and not s.drag and ui._cmlCanvasProps==props)
props.boxes.text:setText("Alpha")
assert(not ui:clickClose() and ui.nativeClicks==0 and ui._cmlCanvasProps==props,"native close lost pending text")
props.buttons.Apply:click()
assert(#c.doc.items==4 and not ui._cmlCanvasProps and c:selected().text=="Alpha")
s:action("select")
local rev=c.doc.revision
click(402,452);assert(not ui._cmlCanvasProps)
now=now+200;click(403,453)
props=assert(ui._cmlCanvasProps)
assert(not props.draft and props.boxes.text:getText()=="Alpha" and not c.gesture)
props.boxes.text:setText("discard")
esc()
assert(R.isEditing(ui) and not ui._cmlCanvasProps and c.doc.revision==rev and c:selected().text=="Alpha")
s:action("share");assert(ui.cmlCanvasShareUI)
esc();assert(R.isEditing(ui) and not ui.cmlCanvasShareUI)
assert(s:action("save") and not s.dirty and writes>0)
assert(#persisted().items==4)
assert(ui:clickClose()==37 and ui.nativeClicks==1)
assert(R.close(ui));detached()
assert(ui.closeBtn.onclick==ui.nativeClose,"native handler was not restored")
-- A fresh UI in browse mode must draw saved data without acquiring input.
R.reset();ui=map()
local before=writes
R.render(ui)
assert(ui.lines>0 and ui.labels>0 and not R.isEditing(ui) and not ui._cmlCanvasToolbar)
assert(not R.down(ui,300,300) and not R.key(ui,1,false) and writes==before)
assert(not R.right(ui) and not R.wheel(ui))
local loaded=reads;R.render(ui);assert(reads==loaded,"no per-frame reread")
local closed=0
assert(R.openShare(ui,{onClose=function() closed=closed+1 end}))
assert(R.isEditing(ui) and ui.cmlCanvasShareUI and not ui._cmlCanvasToolbar)
assert(not ui:clickClose() and ui.nativeClicks==0,"native close bypasses standalone import")
ui.cmlCanvasShareUI.buttons["layer:default"]:click()
ui.cmlCanvasShareUI.buttons.Apply:click()
assert(clip and #clip>0 and writes==before)
esc();detached();assert(closed==1 and writes==before)
assert(ui.closeBtn.onclick==ui.nativeClose)
do
    local prior=clip
    assert(R.openShare(ui,{}))
    ui.cmlCanvasShareUI.buttons["layer:default"]:click()
    clip="untouched";world="other"
    ui.cmlCanvasShareUI.buttons.Apply:click()
    assert(clip=="untouched" and not ui.cmlCanvasShareUI,"stale share copied another world")
    detached();clip=prior
    world="alpha";assert(R.render(ui) and #ui._cmlCanvasRuntime.controller.doc.items==4)
    world="other";assert(R.render(ui) and #ui._cmlCanvasRuntime.controller.doc.items==0,"browse leaked unrelated board")
    world=nil;assert(not R.render(ui) and not ui._cmlCanvasRuntime)
    world="alpha";assert(R.render(ui) and #ui._cmlCanvasRuntime.controller.doc.items==4,"resume after transient missing scope")
    assert(writes==before)
end
s,c=open()
assert(#c.doc.items==4 and c.doc.items[4].text=="Alpha")
s:action("rect");down(600,400);up(650,460)
assert(#c.doc.items==5 and s.dirty)
fault="write"
local closeResult=ui:clickClose();assert(not closeResult and ui.nativeClicks==0 and s.dirty and s.statusKey=="UI_CML_Canvas_BackupFailed")
assert(R.close(ui)==false and R.isEditing(ui) and ui._cmlCanvasToolbar and s.dirty)
assert(#persisted().items==4 and #c.doc.items==5,"ordinary close preserves editor")
local previous=ui.closeBtn.onclick
local external=function(target,button,arg) return previous(target,button,arg) end
ui.closeBtn.onclick=external
R.close(ui,true);detached()
assert(ui.closeBtn.onclick==external and ui:clickClose()==37 and ui.nativeClicks==1,"third party wrapper must survive")
assert(#persisted().items==4)
fault=nil;ui=map()
world="unrelated";now=now+1000
s,c=open();assert(#c.doc.items==0 and not s.dirty,"draft belongs to original save")
assert(R.close(ui))
world="alpha";now=now+1000
s,c=open()
assert(#c.doc.items==5 and s.dirty,"forced close retains unsaved draft")
assert(R.close(ui));detached()
assert(#persisted().items==5)
-- Switching saves must not transfer either the document or its undo stack.
world="beta";now=now+1000
s,c=open()
assert(#c.doc.items==0 and #c.undo==0)
s:action("circle");down(200,350);up(250,350)
assert(ui:clickClose()==37 and not s.dirty and #persisted().items==1,"native close did not persist changes")
assert(R.close(ui) and #persisted().items==1)
world="alpha";now=now+1000
s,c=open()
assert(#c.doc.items==5 and c.doc.items[4].text=="Alpha")
s:action("freehand");down(300,500)
assert(c.gesture);held=false;R.reset();detached()
assert(not c.gesture and not s.drag and not ui._cmlCanvasRuntime)
fault="read";before=writes
local ok,err=R.open(ui)
assert(ok==false and err and writes==before and not R.isEditing(ui),"failed read must not initialize a blank board")
fault=nil;R.reset();s,c=open()
assert(#c.doc.items==5 and writes==before)
esc();detached()
local paletteTheme=require("CML_Theme")
local oldPalette=paletteTheme.getCanvasPalette
local paletteReads=0
paletteTheme.getCanvasPalette=function()
    paletteReads=paletteReads+1
    return {ink={r=.8,g=.4,b=.2,a=1},fill={r=.8,g=.4,b=.2,a=.2}}
end
assert(R.copySelection(ui,{kind="rect",x1=700,y1=300,x2=750,y2=350}))
assert(R.isEditing(ui) and ui._cmlCanvasRuntime.controller:selected().x1==700)
assert(ui._cmlCanvasRuntime.controller:selected().style.fill.a==.2 and paletteReads==1)
assert(not R.copySelection(ui,{kind="rect",x1=10,y1=10,x2=20,y2=20}))
before=writes;world="beta"
s,c=open()
assert(#c.doc.items==1 and c.doc.items[1].kind=="circle" and writes==before,"no stale write on save switch")
world="alpha";s,c=open()
assert(#c.doc.items==6 and s.dirty,"recover dirty state only in its original save")
assert(R.close(ui) and #persisted().items==6)
R.reset();detached()
-- Real ShareUI -> Import -> Store, including retry and history receipt rollback.
world="recipient";now=now+1000
s,c=open();before=writes
assert(s:action("import"))
local preview=assert(ui.cmlCanvasShareUI)
assert(preview.report.added==4 and #c.doc.items==0 and writes==before)
fault="write";preview.buttons.Apply:click()
assert(ui.cmlCanvasShareUI==preview and preview.error and #c.doc.items==0 and #c.undo==0)
fault=nil;preview.buttons.Apply:click()
assert(not ui.cmlCanvasShareUI and not s.dirty and #c.doc.items==4 and #persisted().items==4)
assert(paletteReads==1,"opening, reloading and importing must not request tool defaults")
paletteTheme.getCanvasPalette=oldPalette
do
    local item=c.doc.items[1]
    local board;for id in pairs(s.session.receipts) do board=id;break end
    local saved,written=clip,writes
    local Overview=require("CML_CanvasOverview")
    local Map=require("CML_MapIndex")
    local Diagnostics=require("CML_Diagnostics")
    local ensure,at,stacks=Map.ensure,Map.at,Map.visitStacks
    local old=CustomMapLabels.canvasDiagnostics
    Map.ensure=function() return {maps={},grid={},cells={}} end
    Map.visitStacks=noop
    Map.at=function() return {dir="City"} end
    CustomMapLabels.canvasDiagnostics=nil
    local base=Diagnostics.inspect(ui.mapAPI,ui)
    assert(not base.Canvas)
    CustomMapLabels.canvasDiagnostics=Overview.inspect
    local report=Diagnostics.inspect(ui.mapAPI,ui)
    assert(report.checked==base.checked and #report.Canvas==3 and #report.summary==#base.summary+1)
    assert(report.Canvas[1].detail:find("BoardCount 4") and report.Canvas[3].title:find("City"))
    assert(Diagnostics.page(report,"Canvas",1)[1].home)
    for _,v in ipairs(Diagnostics.report(report,"Canvas")) do
        assert(not v.anchor and not (v.title..v.detail):find(item.id,1,true))
    end
    world="unrelated"
    assert(not Overview.inspect(ui))
    world="recipient"
    Map.ensure,Map.at,Map.visitStacks=ensure,at,stacks
    CustomMapLabels.canvasDiagnostics=old
    assert(writes==written and clip==saved)
    assert(c:setSelection({item.id}) and s:action("share"))
    local share=assert(ui.cmlCanvasShareUI)
    assert(not share.sourceIndex and share.selectionSize==1)
    share.buttons.Origins:click()
    assert(share.sourceIndex.byId[item.id]=="board:"..board)
    share.buttons["origin:board:"..board]:click()
    share.buttons.SelectionOnly:click()
    share.buttons["layer:"..item.layerId]:click()
    share.buttons.Apply:click()
    local packet=assert(require("CML_CanvasShare").decode(clip))
    assert(#packet.doc.items==1 and packet.source.items[1].sourceId==item.id)
    assert(packet.source.boardId==c.doc.boardId and writes==written)
    share.buttons.Cancel:click()
    clip=saved
end
assert(s:action("undo") and s.dirty and #c.doc.items==0)
assert(R.close(ui) and #persisted().items==0)
R.reset();detached()
world="locate";s,c=open()
assert(c:create({kind="text",x=4,y=5,text="test",style={visible=false,minZoom=12}}))
local located=c:selected().id
assert(s:action("locate",located) and s.statusKey=="UI_CML_Canvas_LocateHidden")
assert(s:action("properties"))
local w=ui._cmlCanvasProps
w.buttons.visible:click();w.buttons.Apply:click()
assert(c:selected().style.visible==true and c:selected().style.minZoom==12)
assert(s:action("locate",located) and s.statusKey=="UI_CML_Canvas_LocateZoom")
assert(s:action("properties"));w=ui._cmlCanvasProps
w.boxes.minZoom:setText("2");world="other";w.buttons.Apply:click()
assert(not ui._cmlCanvasProps and c:selected().style.minZoom==12,"stale property edit committed")
world="locate";s,c=open();assert(s:action("properties"));w=ui._cmlCanvasProps
do
    local toolbar=ui._cmlCanvasToolbar
    local function top(key)
        toolbar:render()
        for _,b in ipairs(toolbar.buttons) do if b.key==key then b:click();return end end
        error("missing property toolbar action "..key)
    end
    w.boxes.minZoom:setText("99");top("properties")
    assert(ui._cmlCanvasProps==w and c:selected().style.minZoom==12)
    w.boxes.minZoom:setText("2");w.boxes.minZoom:onLostFocus()
    top("undo");assert(ui._cmlCanvasProps==w and c:selected().style.minZoom==12)
    top("redo");assert(c:selected().style.minZoom==2)
    top("properties");assert(not ui._cmlCanvasProps and not s.modal)
end
assert(s:action("locate",located) and not s.statusKey and c:selected().style.minZoom==2)
assert(R.close(ui) and persisted().items[1].style.visible==true)
R.reset();detached()
do
    world="toolbar-gaps";ui=map();s,c=open()
    local toolbar=ui._cmlCanvasToolbar
    local function bounds(tool)
        assert(s:action(tool));toolbar:render()
        local a,b=toolbar.primaryRect,toolbar.secondaryRect
        local x1,x2=toolbar.x-30,toolbar.x+toolbar.width+30
        local gap=toolbar.y+b.y-3
        assert(x1>0 and x2<ui.width and not s:segmentBlocked(x1,gap,x2,gap))
        for _,r in ipairs({a,b}) do
            local row=toolbar.y+r.y+math.floor(r.height/2)
            assert(s:segmentBlocked(x1,row,x2,row) and s:segmentBlocked(ui.width/2,row,ui.width/2,row))
        end
        return x1,x2,gap,toolbar.y+b.y+math.floor(b.height/2)
    end
    local x1,x2,gap,row=bounds("freehand")
    down(x1,gap);up(x2,gap)
    assert(#c.doc.items==1 and #c.doc.items[1].points==2,"transparent gap interrupted the pencil")
    assert(s:action("undo"))
    down(x1,row);up(x2,row)
    assert(#c.doc.items==2 and #c.undo==1,"second row did not interrupt the pencil")
    assert(s:action("undo"))
    x1,x2,gap,row=bounds("eraser")
    for _,y0 in ipairs({row,gap}) do
        assert(c:create({kind="freehand",points={{x=ui.width/2,y=y0}}}))
    end
    local n=#c.undo
    down(x1,row);up(x2,row)
    assert(#c.doc.items==2 and #c.undo==n,"eraser crossed an opaque row")
    down(x1,gap);up(x2,gap)
    assert(#c.doc.items==1 and c.doc.items[1].points[1].y==row and #c.undo==n+1,"gap blocked eraser")
    toolbar:dispatch("more")
    local p=assert(toolbar.popup)
    assert(s:segmentBlocked(p.x-1,p.y+2,p.x+p.width+1,p.y+2),"menu missed by sparse samples")
    esc();R.reset();detached()
end
do
    world="toolbar-popup-strokes";ui=map();s,c=open()
    local toolbar=ui._cmlCanvasToolbar
    local function popupBounds()
        toolbar:dispatch("more")
        local p=assert(toolbar.popup)
        -- The flyout is anchored to More and can overlap the second row.
        local x1,x2,y=p.x-30,p.x+p.width+30,math.max(p.y+20,toolbar.y+toolbar.height+8)
        assert(x1>0 and x2<ui.width and y<ui.height and y<p.y+p.height)
        assert(not s:segmentBlocked(x1,y,x1,y) and not s:segmentBlocked(x2,y,x2,y))
        assert(s:segmentBlocked(x1,y,x2,y))
        esc();return x1,x2,y
    end
    assert(s:action("freehand"));local x1,x2,y=popupBounds()
    down(x1,y);toolbar:dispatch("more");up(x2,y)
    assert(not s.drag and not c.gesture and not ui.capture,"popup stranded pencil capture")
    assert(#c.doc.items==2 and #c.undo==1,"pencil bridged a popup that opened during the stroke")
    esc();assert(s:action("undo"))
    assert(s:action("eraser"));x1,x2,y=popupBounds()
    assert(c:create({kind="freehand",points={{x=(x1+x2)/2,y=y}}}))
    assert(c:create({kind="freehand",points={{x=x2,y=y}}}))
    down(x1,y);toolbar:dispatch("more")
    assert(R.move(ui,x2,y,false));up(x2,y)
    assert(not s.drag and not c.gesture and not ui.capture,"popup stranded eraser capture")
    assert(#c.doc.items==1 and c.doc.items[1].points[1].x==(x1+x2)/2 and #c.undo==3,
        "popup stopped the eraser from starting a new sweep at the clear endpoint")
    esc();assert(s:action("freehand"))
    down(500,400);ui._cmlCanvasProps={};up(550,400);ui._cmlCanvasProps=nil
    assert(not s.drag and not c.gesture and not ui.capture and #c.doc.items==1 and #c.undo==3,
        "modal dialog stranded or committed the captured stroke")
    R.reset();detached()
end
do
    world="toolbar-slider";ui=map();s,c=open()
    local toolbar=ui._cmlCanvasToolbar
    for _,tool in ipairs({"freehand","eraser"}) do
        assert(s:action(tool));toolbar:render()
        local slider=assert(toolbar.slider)
        function slider:setCapture(v) self.capture=v end
        function slider:getMouseX() return ui.mx-toolbar.x-self.x end
        local function start()
            held=true;slider:onMouseDown(slider.width-12)
            assert(slider.dragging and slider.capture)
        end
        start();ui.mx,ui.my=-20,400
        assert(R.move(ui,ui.mx,ui.my,true) and R.wheel(ui))
        local size=tool=="eraser" and s.radius or require("CML_CanvasStyles").pencilWidth(s)
        assert(size==1 and slider.capture)
        held=false;assert(R.up(ui,ui.mx,ui.my,true))
        assert(not slider.capture and not slider.dragging and not s.drag and not c.gesture and not ui.capture)
        start();held=false;down(500,400)
        assert(not slider.capture and not slider.dragging and ui.capture and c.gesture)
        esc();up(500,400)
        assert(not slider.capture and not slider.dragging and not c.gesture and #c.undo==0)
        start();held=false;R.render(ui)
        assert(not slider.capture and not slider.dragging)
        start();esc()
        assert(not slider.capture and not slider.dragging and R.isEditing(ui))
        start();toolbar:setVisible(false);R.render(ui)
        assert(not slider.capture and not slider.dragging)
        toolbar:setVisible(true);held=false
    end
    assert(s:action("freehand"));down(500,400);up(550,400)
    assert(#c.doc.items==1 and #c.undo==1,"slider recovery prevented a subsequent stroke")
    R.reset();detached()
end
do
    world="pen-switch";ui=map();s,c=open()
    assert(s:action("polygon") and s:action("rect") and not s.pen)
    assert(s:action("polyline"));click(300,400)
    assert(s:action("select") and not s.pen and #c.undo==0 and not s.dirty)
    for _,case in ipairs({{"polygon",2,"line"},{"polyline",2,"polyline"},{"polyline",3,"polyline"},{"polygon",3,"polygon"}}) do
        assert(s:action(case[1]));click(300,400);click(350,400)
        if case[2]==3 then click(350,450) end
        local pen,create=s.pen,c.create
        if case[1]=="polygon" then pen.style.fill="#FF0000";pen.style.fillAlpha=.5 end
        s:action(case[1])
        assert(s.pen==pen and #pen.points==case[2] and #c.undo==0,"same tool finished a path")
        local toolbar=ui._cmlCanvasToolbar
        toolbar:render();toolbar:dispatch("more")
        assert(toolbar.popup and s.pen==pen and #c.doc.items==0)
        esc();assert(not toolbar.popup and s.pen==pen)
        c.create=function() error("creation unavailable") end
        assert(not s:action("select") and s.tool==case[1] and s.statusKey=="UI_CML_Canvas_PathInvalid")
        assert(s.pen==pen and #pen.points==case[2] and #c.undo==0 and #c.doc.items==0)
        if case[1]=="polygon" then assert(pen.style.fill=="#FF0000" and pen.style.fillAlpha==.5) end
        c.create=create
        ui.mx,ui.my=620,590;R.render(ui)
        assert(s:action("select") and s.tool=="select" and not s.pen and #c.undo==1 and #c.doc.items==1)
        local item=c.doc.items[1]
        assert(item.kind==case[3] and #item.points==case[2] and item.points[2].x==350 and item.points[2].y==400)
        if item.kind=="line" then assert(not item.style.fill and not item.style.fillAlpha)
        elseif item.kind=="polygon" then assert(item.style.fill=="#FF0000" and item.style.fillAlpha==.5) end
        assert(s:action("undo") and #c.doc.items==0 and #c.undo==0)
    end
    assert(s:action("polygon"))
    click(300,400);click(400,500);click(400,400);click(310,500)
    local pen=s.pen
    assert(not s:action("select") and s.tool=="polygon" and s.statusKey=="UI_CML_Canvas_PathInvalid")
    assert(s.pen==pen and #pen.points==4 and #c.doc.items==0 and #c.undo==0,
        "invalid polygon switch lost its draft or created an undo entry")
    assert(not s:action("save") and s.saveAttempt==0 and not s.saveStatusKey)
    R.reset();detached()
end
world="pen-close";s,c=open()
assert(not s:action("closePath") and s:action("polyline"))
click(300,400);click(350,400)
assert(not s:action("closePath") and s.pen and #s.pen.points==2 and #c.doc.items==0)
click(350,450);click(300,400)
ui._cmlOverviewDoc=c.doc
for _,key in ipairs({"finish","closePath"}) do
    assert(not s:action(key) and s.statusKey=="UI_CML_Canvas_Overview")
    assert(s.pen.paused and #s.pen.points==4 and #c.doc.items==0 and #c.undo==0 and not s.dirty)
end
click(500,500);assert(not ui.capture and not s.drag and #s.pen.points==4)
assert(s:action("back") and #s.pen.points==3 and #c.doc.items==0 and not s.dirty)
R.render(ui)
assert(not ui._cmlOverviewDoc and #s.pen.points==3)
assert(s:action("closePath") and not s.pen and #c.doc.items==1)
assert(c:selected().kind=="polygon" and #c:selected().points==3 and #c.undo==1)
assert(s:action("undo") and #c.doc.items==0)
assert(s:action("polyline"));click(300,400);down(500,450);held=false;click(350,400)
assert(#s.pen.points==2 and s.pen.points[1].x==300 and s.pen.points[2].x==350,"missed release preserves earlier anchors")
down(550,450);held=false;R.render(ui)
assert(not s.drag and not ui.capture and #s.pen.points==2,"render recovery preserves the same anchors")
down(550,450);esc();up(550,450)
assert(s.pen.paused and #s.pen.points==2 and not s.drag and not ui.capture and not R.canUserClose(ui))
down(550,450);ui._cmlCanvasToolbar:setVisible(false);R.render(ui);R.render(ui)
assert(s.pen.paused and #s.pen.points==2 and not ui.capture and not s.drag)
ui._cmlCanvasToolbar:setVisible(true);up(550,450)
assert(s:action("finish") and c:selected().kind=="polyline" and #c:selected().points==2)
assert(R.close(ui) and persisted().items[1].kind=="polyline")
R.reset();detached()
world="pen-nav";ui=map();s,c=open()
for _,tool in ipairs({"polyline","polygon"}) do
    assert(s:action(tool));click(300,400)
    assert(R.right(ui,600,500,true) and s.statusKey=="UI_CML_Canvas_PathShort" and #s.pen.points==1)
    click(350,400)
    if tool=="polygon" then click(350,450) end
    local n=#s.pen.points
    assert(R.right(ui,600,500,false) and s.pen and #s.pen.points==n)
    assert(R.right(ui,-5,500,true) and s.pen)
    local create=c.create
    c.create=function() error("creation unavailable") end
    assert(R.right(ui,600,500,true) and s.pen and #s.pen.points==n and s.statusKey=="UI_CML_Canvas_PathInvalid")
    c.create=create
    assert(R.right(ui,600,500,false) and s.pen and #c.doc.items==0)
    local model=require("CML_CanvasModel")
    local check,revision=model.checkEdit,c.doc.revision
    model.checkEdit=function() error("validation unavailable") end
    assert(R.right(ui,600,500,true) and s.pen and #c.doc.items==0 and c.doc.revision==revision)
    model.checkEdit=check
    assert(R.right(ui,600,500,false) and s.pen and #c.undo==0)
    assert(R.right(ui,600,500,true) and not s.pen and #c:selected().points==n)
    assert(R.right(ui,600,500,false) and #c.undo==1 and c:selected().kind==tool)
    assert(s:action("undo") and #c.doc.items==0)
end
assert(s:action("polygon"));click(300,400);down(350,450);esc();held=false
assert(s.pen and not s.drag and not ui.capture)
esc();assert(not s.pen and R.isEditing(ui))
esc();detached();s,c=open()
assert(s:action("polyline"));click(300,400);down(350,450)
assert(R.close(ui,true) and not s.pen and not s.drag and not ui.capture and not ui._cmlCanvasRuntime)
held=false;s,c=open();assert(not s.pen and #c.doc.items==0)
local api=ui.mapAPI
api.cx,api.cy=0,0
function api:getCenterWorldX() return self.cx end
function api:getCenterWorldY() return self.cy end
function api:centerOn(x,y) self.cx,self.cy=x,y end
function api:worldToUIX(x,y) return x-self.cx end
function api:worldToUIY(x,y) return y-self.cy end
function api:uiToWorldX(x,y,z,cx,cy) return x+(cx or self.cx) end
function api:uiToWorldY(x,y,z,cx,cy) return y+(cy or self.cy) end
-- Do not turn an earlier tool's middle press into a new map gesture.
ui.mx,ui.my=300,400
middle=true;R.render(ui);assert(s.middlePan)
assert(R.open(ui) and s.middlePan,"repeated open must not cancel a live pan")
assert(R.close(ui) and not s.middlePan)
s,c=open();R.render(ui);ui.mx=350;R.render(ui)
assert(not s.middlePan and s.middleHeld and api.cx==0,"reopened toolbar inherited a held middle button")
assert(R.close(ui,true));s,c=open();R.render(ui)
assert(not s.middlePan and s.middleHeld,"new map session inherited a held middle button")
middle=false;R.render(ui);ui.mx,ui.my=nil,nil
assert(s:action("polyline"))
down(300,400);middle=true;R.render(ui)
assert(R.wheel(ui) and s.middlePan and s.drag,"navigation may share a live world gesture")
middle=false;R.render(ui);up(300,400)
assert(not R.wheel(ui) and not R.canUserClose(ui))
ui._cmlCanvasToolbar:setVisible(false);middle=true;R.render(ui)
ui._cmlCanvasToolbar:setVisible(true);R.render(ui)
assert(not s.middlePan and s.middleHeld and #s.pen.points==1,"a hidden press must not pan after resuming")
middle=false;R.render(ui)
api.zoom=9;ui.mx,ui.my=300,400;middle=true;R.render(ui)
assert(s.middlePan and R.wheel(ui))
ui.mx,ui.my=350,410;R.render(ui)
assert(api.cx==-50 and api.cy==-10 and #s.pen.points==1)
middle=false;R.render(ui);click(400,450)
assert(s:action("finish"))
local points=c:selected().points
assert(points[1].x==300 and points[1].y==400 and points[2].x==350 and points[2].y==440)
assert(R.canUserClose(ui) and not s.dirty)
R.reset();detached()
do
    world="stale";ui=map();s,c=open()
    local function text(controller,value)
        assert(controller:create({kind="text",x=10,y=20,text=value}))
    end
    local function press(key)
        local bar=ui._cmlCanvasToolbar
        bar:render()
        for _,b in ipairs(bar.buttons) do if b.key==key then b:click();return end end
        error("missing button "..key)
    end
    text(c,"baseline");s:changed();assert(s:save())
    assert(s.saveAttempt==1 and s.saveStatusKey=="UI_CML_Canvas_Saved")
    assert(s:save() and s.saveAttempt==2 and s.saveStatusKey=="UI_CML_Canvas_Saved")
    local ext=assert(Store.openCurrent())
    ext.doc.items[1].text="external";assert(Store.saveCurrent(ext))
    text(c,"draft");s:changed();before=writes
    assert(not R.close(ui) and s.statusKey=="UI_CML_Canvas_Conflict" and s.dirty)
    assert(s.saveAttempt==3 and s.saveStatusKey=="UI_CML_Canvas_Conflict")
    assert(s:action("select") and not s.statusKey and s.saveStatusKey=="UI_CML_Canvas_Conflict")
    press("reload");assert(s.reload and s.statusKey=="UI_CML_Canvas_ConfirmReload")
    local staleButton
    for _,b in ipairs(ui._cmlCanvasToolbar.buttons) do if b.key=="discard" then staleButton=b end end
    esc();assert(not s.reload and R.isEditing(ui))
    press("reload");staleButton:click();assert(s.reload and s.controller==c)
    press("share");assert(not s.reload)
    clip=nil;ui.cmlCanvasShareUI.buttons["layer:default"]:click()
    ui.cmlCanvasShareUI.buttons.Apply:click()
    assert(clip and clip:find("draft") and not clip:find("external") and writes==before)
    esc();press("reload");press("save");assert(not s.reload)
    press("reload");fault="read";press("discard");fault=nil
    assert(s.controller==c and s.dirty and not s.reload and s.statusKey=="UI_CML_Canvas_ReloadFailed")
    press("reload");local saved=files;files={};press("discard");files=saved
    assert(s.controller==c and s.dirty and not s.reload and s.statusKey=="UI_CML_Canvas_ReloadFailed")
    press("reload");c.doc.items[2].text="new draft";press("discard")
    assert(s.controller==c and s.dirty and not s.reload and writes==before)
    press("reload");ext.doc.items[1].text="latest";assert(Store.saveCurrent(ext))
    before=writes;press("discard")
    assert(not s.reload and s.controller==c and s.dirty)
    press("reload");assert(not R.close(ui,true))
    assert(Store.forDocument(c.doc)==s.session,"dirty recovery lost its receipt binding")
    s,c=open()
    assert(not s.reload and s.dirty and c.doc.items[2].text=="new draft")
    local lastAttempt=s.saveAttempt
    press("reload");press("discard")
    assert(s.controller~=c and not s.dirty and not s.conflict and #s.controller.undo==0)
    assert(not s.saveStatusKey and s.saveAttempt==lastAttempt)
    assert(not Store.forDocument(c.doc) and Store.forDocument(s.controller.doc)==s.session)
    assert(s.controller.doc.items[1].text=="latest" and #s.controller.doc.items==1 and writes==before)
    text(s.controller,"after");s:changed();assert(R.close(ui) and persisted().items[2].text=="after")
    R.reset();detached()
end
do
    world="two-maps";local a,b=map(),map()
    assert(R.open(a) and R.open(b))
    local first=a._cmlCanvasRuntime
    assert(first.controller:create({kind="text",x=1,y=2,text="recover"}));first:changed()
    fault="write";assert(not R.close(a,true));fault=nil
    assert(b._cmlCanvasRuntime:save() and R.close(b,true) and R.open(a))
    assert(a._cmlCanvasRuntime==first and first.dirty and first.controller.doc.items[1].text=="recover")
    assert(R.open(b));local second=b._cmlCanvasRuntime
    assert(second.controller:create({kind="text",x=3,y=4,text="other"}));second:changed()
    fault="write";assert(not R.close(a,true) and not R.close(b,true));fault=nil
    assert(R.open(a) and R.open(b) and a._cmlCanvasRuntime==first and b._cmlCanvasRuntime==second)
    assert(first:save() and not second:save() and second.conflict)
    assert(second:action("reload") and second:action("discard") and second.controller.doc.items[1].text=="recover")
    R.reset()
end
do
    world="multi";ui=map();s,c=open()
    assert(s:action("rect"));down(300,400);up(340,440);down(400,400);up(440,440)
    assert(s:action("save") and not s.dirty)
    local initial=writes
    assert(s:action("marquee"));down(280,380);up(460,460)
    assert(c:selectionCount()==2 and not s.dirty and s.tool=="select" and writes==initial)
    assert(not s:action("region") and R.isEditing(ui),"region must not export only the primary item")
    assert(s:action("multi") and s.multi)
    esc();assert(not s.multi and c:selectionCount()==2 and R.isEditing(ui))
    esc();assert(c:selectionCount()==0 and R.isEditing(ui))
    assert(s:action("marquee"));down(280,380);esc();up(460,460)
    assert(not ui.capture and c:selectionCount()==0 and s.tool=="marquee")
    esc();assert(s.tool=="select" and writes==initial)
    assert(s:action("marquee"));down(280,380);up(460,460)
    down(320,420);up(335,425)
    assert(s.dirty and c.doc.items[2].x1==415)
    fault="write";assert(not R.close(ui) and s.dirty and c:selectionCount()==2 and R.isEditing(ui))
    fault=nil;assert(persisted().items[2].x1==400)
    assert(s:action("undo") and c.doc.items[1].x1==300 and s:action("redo") and c.doc.items[1].x1==315)
    assert(s:action("clearSelection") and c:selectionCount()==0 and R.close(ui))
    assert(persisted().items[2].x1==415)
    R.reset()
end
do
    world="objects";ui=map();s,c=open()
    assert(s:action("rect"));down(300,400);up(350,450);down(400,400);up(450,450)
    local a,b=c.doc.items[1].id,c.doc.items[2].id
    assert(s:action("marquee"));down(280,380);up(480,480)
    assert(s:action("group") and c.doc.items[1].groupId==c.doc.items[2].groupId and c.doc.items[1].groupId)
    assert(s:action("lockItems") and c.doc.items[1].locked and c:selectionCount()==0)
    assert(s:action("save") and s:action("locate",a) and s.statusKey=="UI_CML_Canvas_ItemLocked")
    assert(not s:action("properties") and not s.dirty)
    local bar=ui._cmlCanvasToolbar
    bar:dispatch("objects");local p=assert(bar.popup)
    p.buttons.all:click();p.buttons.unlock:click()
    assert(not c.doc.items[1].locked and not c.doc.items[2].locked and s.dirty)
    p:onMouseDown(30,p.top+5);p.buttons.select:click()
    assert(not bar.popup and c:selectionCount()==2)
    assert(s:action("locate",a) and c:selectionCount()==1 and s:action("properties"))
    local w=ui._cmlCanvasProps
    w.boxes.x1:setText("299");w.buttons.Apply:click()
    assert(not ui._cmlCanvasProps and c.doc.items[1].groupId and c.doc.items[1].x1==299)
    assert(not s:action("ungroup") and s.statusKey=="UI_CML_Canvas_IncompleteGroup")
    assert(s:action("clearSelection"));click(325,425);assert(c:selectionCount()==2)
    assert(s:action("ungroup") and not c.doc.items[2].groupId)
    assert(s:action("undo") and c.doc.items[2].groupId)
    assert(R.close(ui,true))
    assert(not Store.forDocument(c.doc) and not Store.saveCurrent(s.session),"detached controller still live")
    s,c=open();assert(c.doc.items[1].id==a and c.doc.items[2].id==b and c.doc.items[1].groupId)
    click(325,425);assert(c:selectionCount()==2 and not s.dirty)
    R.reset()
end
do
    world="grid";ui=map();s,c=open()
    local start=writes
    assert(not s.grid and not s.snap and s.gridStep==10)
    assert(s:action("grid") and s.grid and s:action("snap") and s.snap)
    assert(not s:action("gridStep",3) and s.gridStep==10)
    local old=ui.lines;assert(R.render(ui) and ui.lines>old)
    assert(#c.undo==0 and not s.dirty and writes==start)
    local b=ui._cmlCanvasToolbar
    b:dispatch("arrange");local p=assert(b.popup)
    p:dispatch("gridStep",25);assert(b.popup==p and s.gridStep==25)
    assert(not s:action("grid") and s.grid and not s.dirty)
    p:dispatch("grid",nil);assert(not s.grid and s.snap)
    p:dispatch("gridStep",10);esc();assert(not b.popup and R.isEditing(ui))
    assert(s:action("rect"));down(302,402)
    assert(not s:configureGrid("gridStep",100) and s.gridStep==10)
    up(347,454);down(391,447);up(444,488)
    assert(c.doc.items[1].x1==300 and c.doc.items[2].y1==450)
    assert(s:action("marquee"));down(288,385);up(461,506)
    assert(c:selectionCount()==2 and s:action("save"))
    local rev,n=c.doc.revision,#c.undo
    b:dispatch("arrange");p=assert(b.popup);p:dispatch("arrange","top")
    assert(b.popup==p and c.doc.items[2].y1==400 and c.doc.revision==rev+1 and #c.undo==n+1 and s.dirty)
    p:dispatch("arrange","top");assert(#c.undo==n+1)
    esc();assert(s:action("undo") and c.doc.items[2].y1==450)
    assert(s:action("arrange","centerX") and s:action("redo")==false)
    assert(s:action("save") and not s.dirty)
    assert(s:action("arrange","centerX") and not s.dirty)
    assert(not s:action("arrange","distributeY") and s.statusKey=="UI_CML_Canvas_FewUnits")
    assert(s:action("polyline"));click(311,409)
    assert(s.pen and not s:configureGrid("snap") and s.snap and not s:arrangeSelection("top"))
    esc();assert(R.close(ui,true));assert(not s:configureGrid("grid"))
    s,c=open();assert(not s.grid and not s.snap and s.gridStep==10 and #c.doc.items==2)
    local state=s
    world="grid-next";assert(not state:configureGrid("snap") and not state.ui)
    R.reset()
end
-- Restoring pre-upgrade data takes a separate confirmation from the current
-- toolbar. A stale button cannot restore a later board or replay history.
do
    world="guide-restore";ui=map();s,c=open()
    assert(c:create({kind="text",text="Before",x=40,y=50}));s:changed()
    assert(s:save() and not s:canRestore())
    assert(c:updateSelected({text="After\nStock",style={layout="list"}}));s:changed()
    assert(not s:canRestore() and s:save() and s:canRestore())
    local b=ui._cmlCanvasToolbar
    b:dispatch("more")
    local found=false
    for _,cmd in ipairs(b.more) do if cmd.key=="restoreV1" then found=true end end
    assert(found);esc()
    b:dispatch("restoreV1")
    local stale=assert(b.popup).buttons[2]
    esc();stale:click()
    assert(s:canRestore() and persisted().items[1].text=="After\nStock")
    b:dispatch("restoreV1");b.popup.buttons[2]:click()
    assert(ui._cmlCanvasRuntime~=s and ui._cmlCanvasRuntime.statusKey=="UI_CML_Canvas_Restored")
    s=ui._cmlCanvasRuntime;c=s.controller
    assert(not s:canRestore() and #c.undo==0 and #c.redo==0)
    assert(#c.doc.items==1 and c.doc.items[1].text=="Before" and persisted().version==5)
    stale:click();assert(R.close(ui));R.reset()
end
do
    world="font-confirm";ui=map();s,c=open()
    assert(c:create({kind="text",text="Old",x=40,y=50}))
    local b=ui._cmlCanvasToolbar
    b:dispatch("resetFonts")
    local stale=assert(b.popup).buttons[2]
    assert(c:create({kind="note",text="Other",x=80,y=90}))
    stale:click();assert(not b.popup and c:fontResetCount()==2)
    b:dispatch("resetFonts");esc();assert(not b.popup and c:fontResetCount()==2)
    b:dispatch("resetFonts");b.popup.buttons[2]:click()
    assert(not b.popup and s.dirty and c:fontResetCount()==0)
    b:dispatch("resetFonts");assert(b.popup.buttons[2].enable==false);esc()
    assert(s:action("undo") and c:fontResetCount()==2)
    assert(s:action("redo") and c:fontResetCount()==0)
    assert(R.close(ui));R.reset()
end
-- One hosted world, two accounts. Do not share or save a detached draft.
do
    world="hosted";ui=map()
    local name="account-one"
    function getClientUsername() return name end
    function getSteamModeActive() return false end
    function getServerIP() return "localhost" end
    function getServerPort() return "16261" end
    function isClient() return true end
    local old="canvas/world_"..require("CML_CoverageStore").context().file..".scope.a"
    files[old]="anonymous"
    local before=writes
    s,c=open()
    local toolbar=ui._cmlCanvasToolbar
    toolbar:render()
    local warning=assert(toolbar.saveButton)
    assert(warning._cmlRole=="danger" and warning.tooltip:find("UI_CML_Canvas_PreviousBoard",1,true))
    assert(s:action("rect"));down(302,402);up(347,454)
    assert(s.dirty and s:action("share"))
    local win=assert(ui.cmlCanvasShareUI)
    assert(win.lines[1].text=="UI_CML_Canvas_PreviousHelp")
    win.buttons["layer:default"]:click()
    clip=nil
    name="account-two"
    win.buttons.Apply:click()
    assert(not clip and not ui.cmlCanvasShareUI and writes==before and not s.ui)
    local second=open()
    assert(#second.controller.doc.items==0 and not second.dirty)
    name="account-one"
    assert(R.render(ui) and ui._cmlCanvasRuntime==s and s.dirty and #c.doc.items==1)
    assert(R.close(ui,true) and writes==before+1 and files[old]=="anonymous")
    R.reset()
end
print("P4 runtime offline integration passed")
