if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
local function noop() end
local fh=18
local tm={getFontHeight=function() return fh end,MeasureStringX=function(_,font,str) return #str*math.floor(fh/2) end}
function getTextManager() return tm end
function getText(k) return k end
ISPanel={}
function ISPanel:new(x,y,w,h)
    return setmetatable({x=x,y=y,width=w,height=h,children={},initialise=noop,instantiate=noop,drawText=noop},
        {__index=self})
end
function ISPanel:setVisible(v) self.visible=v end
function ISPanel:setX(v) self.x=v end
function ISPanel:setY(v) self.y=v end
function ISPanel:setWidth(v) self.width=v end
function ISPanel:setHeight(v) self.height=v end
function ISPanel:getYScroll() return self.scroll or 0 end
function ISPanel:setYScroll(n) self.scroll=n end
function ISPanel:addChild(b) self.children[b]=true end
function ISPanel:removeChild(b) self.children[b]=nil end
function ISPanel:setScrollHeight(n) self.total=n end
ISButton={}
function ISButton:new(x,y,w,h,title,target,fn)
    assert(tm:MeasureStringX(UIFont.Small,title)+10<=w,"button too narrow")
    return {x=x,y=y,width=w,height=h,title=title,initialise=noop,
        setTitle=function(self,v) self.title=v end,setEnable=function(self,v) self.enabled=v end,
        setX=ISPanel.setX,setY=ISPanel.setY,setWidth=ISPanel.setWidth,
        click=function(self) fn(target,self) end}
end
local UI=require("CML_CanvasShareUI")
local GuideImport=require("CML_GuideImport")
local Manager=require("CML_PackManager")
local Model=require("CML_CanvasModel")
local Share=require("CML_CanvasShare")
local ui=ISPanel:new(0,0,640,480)
local doc=assert(Model.new("personal"))
local state={controller={doc=doc}}
function state:previewShare()
    return {added=0,updated=0,unchanged=0,conflicts=0,outside=0,selected={}}
end
function state:importShare() return true end
local clip="managed"
Clipboard={getClipboard=function() return clip end,setClipboard=function(s) clip=s end}
local oldPreview,oldInstall,oldStatus=GuideImport.preview,GuideImport.install,Manager.importStatus
local managedPack={packId="guide",name="Guide",version=2,regions={},guide=true}
GuideImport.preview=function(raw)
    if raw=="managed" then
        return {kind="guide",raw=raw,decoded={},preview={
            ok=true,pack=managedPack,packId="guide",name="Guide",version=2,
            regionCount=1,textCount=2,textureCount=0,symbolCount=2,canvasCount=0,
            previousCanvasCount=0,conflictType="none",diff={previous=1,version=2,added=1,changed=0,removed=0,moved=0,unattributed=0,conflicts=0,uncertain=0}
        }}
    end
    if raw=="canvas" then
        local d={doc=doc,source={boardId="personal",items={},layers={}}}
        return {kind="canvas",raw=nil,decoded=d}
    end
    return nil,"UI_CML_Guide_Invalid"
end
local installs=0
GuideImport.install=function(raw,p) installs=installs+1;return true,nil,"guide.json" end
Manager.importStatus=function() return "UI_CML_Guide_Active" end
local ok,w=UI.open(ui,state,{import=true,importText="managed"})
assert(ok and w.managed and w.report and w.report.pack==managedPack)
assert(w.buttons.Apply.title:find("UI_CML_Guide_Confirm",1,true))
w.buttons.Apply:click()
assert(installs==1 and w.installed=="UI_CML_Guide_Active")
w.buttons.Apply:click()
assert(installs==1)
Clipboard.setClipboard("canvas")
w.buttons.Read:click()
assert(not w.managed and w.decoded and w.report)
w.buttons.Cancel:click()
GuideImport.preview,GuideImport.install,Manager.importStatus=oldPreview,oldInstall,oldStatus
print("P4 MANAGED UI PASS")
