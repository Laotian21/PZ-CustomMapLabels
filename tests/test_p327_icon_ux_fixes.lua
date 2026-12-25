-- Regression suite for the 8 playtest icon UX, inspector, catalog, preset and eyedropper fixes.
if package and package.path then
    package.path="src/CustomMapLabels_Packs/42/media/lua/client/?.lua;src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path
end
UIFont={Small=1}
local font=18
function getText(k) return k:gsub("^UI_CML_%w+_","") end
local tm={getFontHeight=function() return font end,MeasureStringX=function(_,_,t) return #t*10 end}
function getTextManager() return tm end
local function noop() end
local files={}
function getModStorage()
    return {
        exists=function(_,p) return files[p]~=nil end,
        reader=function(_,p)
            local raw=files[p]
            return {readLine=function() local v=raw;raw=nil;return v end,close=noop}
        end,
        writer=function(_,p)
            return {write=function(_,s) files[p]=s end,close=function() return true end}
        end,
        delete=function(_,p) files[p]=nil end
    }
end
local mouseDown={[0]=true,[2]=false}
function isMouseButtonDown(btn) return mouseDown[btn]==true end
local shiftDown=false
function isShiftKeyDown() return shiftDown end
local W={initialise=noop,instantiate=noop,drawText=noop,drawRect=noop,drawRectBorder=noop,drawLine=noop,drawPolygon=noop,drawTextureScaled=noop}
function W:new(x,y,w,h)
    return setmetatable({x=x or 0,y=y or 0,width=w or 0,height=h or 0,visible=true,children={}},{__index=self})
end
function W:setX(n) self.x=n end
function W:setY(n) self.y=n end
function W:setWidth(n) self.width=n end
function W:setHeight(n) self.height=n end
function W:setTitle(t) self.title=t end
function W:setVisible(v) self.visible=v end
function W:isVisible() return self.visible~=false end
function W:setEnable(v) self.enable=v end
function W:setText(t) self.text=t end
function W:getText() return self.text or "" end
function W:getInternalText() return self.text or "" end
function W:focus() self.focused=true end
function W:unfocus() self.focused=false end
function W:isFocused() return self.focused==true end
function W:setCapture(v) self.capture=v end
function W:setMultipleLine(v) self.multi=v end
function W:setMaxLines(n) self.maxLines=n end
function W:setMaxTextLength(n) self.maxLen=n end
function W:setYScroll(n) self.yScroll=n end
function W:getYScroll() return self.yScroll or 0 end
function W:addScrollBars() self.vscroll=true end
function W:setScrollChildren(v) self.scrollChildren=v end
function W:setScrollHeight(n) self.scrollHeight=n end
function W:getMouseX() return self._mx or 0 end
function W:getMouseY() return self._my or 0 end
function W:addChild(c) self.children[c]=true end
function W:removeChild(c) self.children[c]=nil end
function W:click()
    if self.onclick then self.onclick(self.target,self)
    elseif self.fn then self.fn(self.owner,self) end
end
ISPanel=W
ISButton={new=function(_,x,y,w,h,title,owner,fn)
    local b=W:new(x,y,w,h)
    b.title,b.target,b.onclick=title,owner,fn
    return b
end}
ISTextEntryBox={new=function(_,text,x,y,w,h)
    local e=W:new(x,y,w,h);e.text=text or "";return e
end}

local regIds={"Apple","House","Skull","Star","MedCross","Gun"}
local reg={
    getSymbolCount=function() return #regIds end,
    getSymbolByIndex=function(_,i) return {getId=function() return regIds[i+1] end} end,
    getSymbolById=function(_,id)
        for _,v in ipairs(regIds) do
            if v==id then
                return {getTexturePath=function() return "media/"..id end,getWidth=function() return 40 end,getHeight=function() return 40 end,getTab=function() return "Symbols" end}
            end
        end
    end
}
MapSymbolDefinitions={getInstance=function() return reg end}
function getTexture(path) return {path=path,isReady=function() return true end} end

local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local Props=require("CML_CanvasProperties")
local Projection=require("CML_CanvasProjection")
local Presets=require("CML_CanvasPresets")
local Styles=require("CML_CanvasStyles")
local PresetUI=require("CML_CanvasPresetUI")
local Toolbar=require("CML_CanvasToolbar")
local Runtime=require("CML_CanvasRuntime")
local Gestures=require("CML_CanvasGestures")
local Catalog=require("CML_IconCatalog")

local function makeMap()
    local map=W:new(0,0,1440,900)
    map.mapAPI={
        worldToUIX=function(_,wx,wy) return 500+wx end,
        worldToUIY=function(_,wx,wy) return 400+wy end,
        uiToWorldX=function(_,sx,sy) return sx-500 end,
        uiToWorldY=function(_,sx,sy) return sy-400 end,
        getZoomF=function() return 18 end,
        getWorldScale=function() return 1 end
    }
    return map
end

-- 1 & 8. Icon inspector tab isolation, shadow/glow/flip/sizeMode, backgroundBorder rendering, and built-in sticker preset linkage.
do
    local map=makeMap()
    local doc=assert(Model.new("icon_props"))
    local c=assert(Controller.new(doc))
    local ok,id=c:create({kind="icon",x=10,y=20,symbolId="Apple",style={scale=2,ink={r=1,g=.5,b=0,a=1},matchPerspective=true}})
    assert(ok and id)
    local opened,w=Props.open(map,c)
    assert(opened and w)
    assert(w.buttons.presets and w.buttons.presets.visible and not w.buttons.stickerPreset)
    assert(w.buttons.sizeMode and w.buttons.sizeMode.visible)
    assert(w.buttons.tintMode and w.buttons.tintMode.visible)
    -- Switch to Effects tab: Basic presets button must be hidden, group title must be StrokeEffects.
    w:switchTab("Effects")
    assert(not w.buttons.presets.visible)
    assert(w.groups[1] and w.groups[1].title=="StrokeEffects")
    -- Enable icon shadow and glow with custom colors and verify live commit works.
    w.buttons.shadow:click()
    assert(c:selected().style.shadow and c:selected().style.shadow.strength>0)
    w.boxes.shadowColor:setText("#112233")
    assert(w:commitField("shadowColor"))
    assert(math.abs(c:selected().style.shadow.color.r-17/255)<1e-4)
    w.buttons.glow:click()
    assert(c:selected().style.glow and c:selected().style.glow.strength>0)
    -- Switch to Position tab: Effects controls hidden, flipX/flipY visible and live-committable.
    w:switchTab("Position")
    assert(not w.buttons.presets.visible and not w.buttons.shadow.visible)
    assert(w.buttons.flipX and w.buttons.flipX.visible and w.buttons.flipY and w.buttons.flipY.visible)
    w.buttons.flipX:click()
    assert(c:selected().style.flipX==true)
    -- Render icon with backgroundBorder and flipX in projection and verify quads are emitted cleanly.
    c:updateSelected({style=Model.clone(c:selected().style)})
    local cur=c:selected()
    local st=Model.clone(cur.style)
    st.background={r=.1,g=.1,b=.1,a=.8}
    st.backgroundBorder={r=1,g=1,b=1,a=1}
    st.padding=4
    assert(c:updateSelected({style=st}))
    w:refresh(true,false)
    local rec={item=c:selected(),ratio=1,ink={r=1,g=.5,b=0,a=1},iconStyle=c:selected().style}
    Projection.prepare(map,rec,510,420,1)
    local borders,mainOp=0,nil
    for _,op in ipairs(rec.projection) do
        if op.iconEffect=="backgroundBorder" then borders=borders+1 end
        if op.iconEffect=="main" then mainOp=op end
    end
    assert(borders==4 and mainOp and mainOp.quad[1].x==rec.shape[2].x,"icon backgroundBorder + flipX quads expected")
    -- Open Named Presets from icon inspector, apply built-in Sticker White Outline, keep scale=2 and matchPerspective=true.
    w:switchTab("Basic")
    assert(w:openPresets())
    local dlg=assert(w.presetDialog)
    assert(dlg.selected and dlg.selected.builtin and dlg.selected.id=="builtin_icon_sticker")
    assert(dlg.buttons.Rename.enable==false and dlg.buttons.Delete.enable==false)
    assert(dlg.buttons.Save._cmlIcon=="save" and dlg.buttons.Apply._cmlIcon=="check")
    -- 6. Verify Named Presets dialog is draggable via title bar.
    local startX,startY=dlg.x,dlg.y
    dlg:onMouseDown(20,10);dlg:onMouseMove(35,20);dlg:onMouseUp()
    assert(dlg.moved and dlg.x~=startX,"Named Presets dialog should be draggable")
    dlg.buttons.Apply:click()
    assert(not w.presetDialog)
    local after=c:selected().style
    assert(after.stroke==2 and after.halo and after.halo.r==1 and after.shadow and after.shadow.strength==.18)
    assert(after.scale==2 and after.matchPerspective==true,"sticker preset must preserve icon scale and grounding")
    -- Apply Clean Original built-in preset to strip FX cleanly.
    assert(w:openPresets())
    dlg=assert(w.presetDialog)
    dlg.buttons.Next:click()
    assert(dlg.selected.id=="builtin_icon_clean")
    dlg.buttons.Apply:click()
    after=c:selected().style
    assert(after.stroke==0 and after.shadow==nil and after.glow==nil and after.background==nil and after.scale==2)
    -- Verify built-in presets do not consume any of the 24 custom slots.
    assert(#Presets.load().items==0)
    Props.close(map)
end

-- 2, 3, 4, 5 & 7. Icon catalog live attribute switching + window drag-resize + map icon drag-scale/rotate + right-click cancel + eyedropper linkage.
do
    local map=makeMap()
    local doc=assert(Model.new("icon_ux"))
    local c=assert(Controller.new(doc))
    local ok,id=c:create({kind="icon",x=10,y=20,symbolId="Apple",style={scale=1,ink={r=1,g=1,b=1,a=1},stroke=2,halo={r=1,g=1,b=1,a=1}}})
    assert(ok and id)
    local state={
        ui=map,controller=c,tool="icon",iconSymbolId="Apple",iconScale=1,iconPerspective=true,
        radius=8,sides=6,grid=false,snap=false,gridStep=10,smartSnap=true,guides=true,measure=true,
        whole=false,selectedOnly=false,dirty=false,saveAttempt=0,
        session={generation=0}
    }
    function state:changed() self.dirty=true end
    function state:validateContext() return true end
    function state:beforeLayers() return true end
    function state:action(key,arg)
        if key=="iconSymbol" or key=="iconRecent" then self.iconSymbolId=arg;Catalog.noteRecent(arg);return true
        elseif key=="iconScale" then self.iconScale=(self.iconScale or 1)>=2 and .5 or (self.iconScale or 1)+.5;return true
        elseif key=="iconPerspective" then self.iconPerspective=not self.iconPerspective;return true
        elseif key=="iconColor" then self.iconColor=arg;return true
        elseif key=="namedPreset" then return Styles.useNamed(self,arg)
        elseif key=="select" or key=="text" or key=="icon" then self.tool=key;return true end
        return true
    end
    local bar=Toolbar.open(map,state)
    local function findBtn(p,k)
        for _,b in ipairs(p.buttons) do if b.key==k then return b end end
    end
    -- Icon sub-bar must expose templates and stylePick on desktop widths.
    assert(findBtn(bar,"templates") and findBtn(bar,"stylePick"))
    -- 3. Open non-modal Icon Catalog, switch attributes WITHOUT blocking or closing catalog.
    findBtn(bar,"iconLibrary"):click()
    local cat=assert(bar.popup)
    assert(cat.kind=="iconCatalog")
    findBtn(bar,"iconScale"):click()
    assert(state.iconScale==1.5 and bar.popup==cat,"iconScale must work while catalog is open")
    findBtn(bar,"iconPerspective"):click()
    assert(state.iconPerspective==false and bar.popup==cat,"iconPerspective must work while catalog is open")
    findBtn(bar,"iconSwatch"):click()
    assert(state.iconColor~=nil and bar.popup==cat,"iconSwatch must work while catalog is open")
    -- 4. Resize cascading Icon Catalog flyout by dragging its bottom-right corner and verify disk persistence.
    local fly=assert(cat.flyout,"desktop icon catalog must cascade a flyout panel")
    local oldW,oldH,oldCols=fly.width,fly.height,cat.cols
    map._mx,map._my=fly.x+fly.width-4,fly.y+fly.height-4
    fly:onMouseDown(fly.width-4,fly.height-4)
    assert(fly.resizing and fly.resizing.mode=="se")
    map._mx,map._my=map._mx+220,map._my+120
    fly:onMouseMove(220,120)
    fly:onMouseUp()
    assert(not fly.resizing and fly.width>oldW and fly.height>oldH and cat.cols>oldCols,"catalog resize should expand grid")
    local persisted=assert(Catalog.getCatalogSize(),"resize must persist to icon prefs")
    assert(persisted.w==fly.width and persisted.h==fly.height)
    -- Clicking iconLibrary again toggles catalog closed; reopening (even after fresh toolbar & prefs reload) remembers resized dimensions.
    local resizedW,resizedH=fly.width,fly.height
    findBtn(bar,"iconLibrary"):click()
    assert(not bar.popup)
    bar._iconCatalogSize=nil
    Catalog._prefsLoaded=false;Catalog._catalogSize=nil
    findBtn(bar,"iconLibrary"):click()
    assert(bar.popup and bar.popup.flyout and bar.popup.flyout.width==resizedW and bar.popup.flyout.height==resizedH,"catalog size must survive toolbar reopen and prefs reload")
    -- Clicking stylePick while catalog is open closes catalog and arms eyedropper in one click.
    findBtn(bar,"stylePick"):click()
    assert(not bar.popup and state.stylePick~=nil)
    -- Clicking templates on icon tool lists built-in sticker preset and arms it for next placement.
    state.stylePick=nil
    findBtn(bar,"templates"):click()
    local menu=assert(bar.popup)
    local stickerItem=findBtn(menu,"namedPreset")
    assert(stickerItem and stickerItem.arg=="builtin_icon_sticker")
    stickerItem:click()
    assert(state.namedPreset=="builtin_icon_sticker" and state.iconColor==nil and state.drawSample.style.stroke==2)
    -- 7. Styles popup has intuitive icons and MapPick from Named Presets works cleanly.
    assert(Styles.open(bar))
    local sp=assert(bar.popup)
    assert(sp.buttons.Sample._cmlIcon=="select" and sp.buttons.Apply._cmlIcon=="check"
        and sp.buttons.Draw._cmlIcon=="pencil" and sp.buttons.Reset._cmlIcon=="refresh"
        and sp.buttons.Named._cmlIcon=="tag" and sp.buttons.MapPick._cmlIcon=="eyedropper")
    sp.buttons.Named:click()
    local np=assert(bar.popup)
    assert(np.namedLibrary and np.buttons.MapPick and np.buttons.MapPick._cmlIcon=="eyedropper")
    np.buttons.MapPick:click()
    assert(not bar.popup and state.stylePick and state.stylePick.reopen=="named")
    Toolbar.close(map)

    -- 5. On-map drag-resize and drag-rotate handles for icons.
    local map2=makeMap()
    local doc2=assert(Model.new("icon_handles"))
    local c2=assert(Controller.new(doc2))
    local ok2,id2=c2:create({kind="icon",x=10,y=20,symbolId="Apple",style={scale=1,rotation=0,ink={r=1,g=1,b=1,a=1}}})
    assert(ok2 and id2)
    local s2={
        ui=map2,controller=c2,tool="select",iconSymbolId="Apple",iconScale=1,iconPerspective=true,
        radius=8,sides=6,grid=false,snap=false,gridStep=10,smartSnap=false,guides=false,measure=false,
        whole=false,selectedOnly=false,dirty=false,
        changed=function(self) self.dirty=true end,
        fail=function(self,r) self.lastFail=r;return false end,
        validateContext=function() return true end
    }
    -- Trigger a draw pass so icon projection cache is populated.
    Gestures.draw(s2)
    -- Corner handle is at (510+20, 420+20) = (530, 440) for 40x40 centered at (510, 420).
    assert(Gestures.down(s2,530,440,false))
    assert(s2.drag and s2.drag.handle and s2.drag.handle.iconScale==1)
    assert(Gestures.move(s2,550,460,false))
    assert(Gestures.up(s2,550,460,false))
    assert(c2:selected().style.scale>1.8 and c2:selected().style.scale<2.2,"corner drag should roughly double scale")
    assert(c2:undoOnce() and c2:selected().style.scale==1)
    -- Top rotate handle is at (510, 420-20-18) = (510, 382). Drag clockwise to RIGHT (550, 420) with Shift -> snaps to -90 deg (CCW-positive projection turns handle to the right).
    Gestures.draw(s2)
    assert(Gestures.down(s2,510,382,false))
    assert(s2.drag and s2.drag.handle and s2.drag.handle.rotate==true)
    shiftDown=true
    assert(Gestures.move(s2,550,420,false))
    assert(Gestures.up(s2,550,420,false))
    shiftDown=false
    assert(c2:selected().style.rotation==-90,"clockwise right drag with Shift should snap to -90 degrees")
    local recRot=require("CML_CanvasRenderer").eraseRecord(map2,c2:selected(),1)
    assert(recRot and recRot.shape and (recRot.shape[1].x+recRot.shape[2].x)*.5>510,"rotated top edge must follow pointer to the right")
    assert(c2:undoOnce() and c2:selected().style.rotation==0)

    -- 2. Right-click on map cancels icon placement and closes non-modal icon catalog.
    local map3=makeMap()
    local pack={active=true,doc=assert(Model.new("icon_rc")),standardOnly=false}
    local rtState=assert(Runtime.attachPackSession(map3,pack))
    assert(rtState:action("icon"))
    local tb3=assert(map3._cmlCanvasToolbar)
    tb3:render()
    local libBtn
    for _,b in ipairs(tb3.buttons) do if b.key=="iconLibrary" then libBtn=b end end
    assert(libBtn);libBtn:click()
    assert(tb3.popup and tb3.popup.kind=="iconCatalog")
    -- Right-click on open map area (far from toolbar and catalog).
    assert(Runtime.right(map3,1300,800,true))
    assert(rtState.tool=="select" and not tb3.popup and rtState.statusKey=="UI_CML_Canvas_IconCancelled")
    Runtime.close(map3,true)
end

print("p327_icon_ux_fixes: ok")
