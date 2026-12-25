-- Native marker takeover dialog shared by selection and canvas tools.
local Engine=require("CML_Engine")
local Bridge=require("CML_NoteBridge")
local Migration=require("CML_NativeMigration")
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Frame=require("CML_DialogFrame")
local UI={}
local function tr(k,...)
    if type(getText)=="function" then
        local ok,v=pcall(getText,k,...);if ok and type(v)=="string" then return v end
    end
    return k
end
local function scan(map, predicate)
    local api=Engine._resolveMapSymbolsAPI(map);if not api then return {},0 end
    local out={};local skipped=0
    local n=api:getSymbolCount()
    for i=0,n-1 do
        local sym=api:getSymbolByIndex(i)
        local okPrivate,private=pcall(function() return sym:isUserDefined()==true and sym:isShared()==false end)
        local okKind,isText,isTexture=pcall(function() return sym:isText()==true,sym:isTexture()==true end)
        local inScope=true
        if predicate then local okPred,result=pcall(predicate,sym);inScope=okPred and result==true end
        if okPrivate and private and okKind and (isText or isTexture) and inScope then
            local ref=Bridge.readNative(api,sym)
            if ref then ref.index=i;ref.sym=sym;out[#out+1]=ref else skipped=skipped+1 end
        elseif okPrivate and not private and okKind and (isText or isTexture) and inScope then
            skipped=skipped+1
        end
    end
    return out,skipped
end
function UI.scan(map,predicate) return scan(map,predicate) end
function UI.open(bar,refs,skipped)
    local map=bar and bar.map;if not map then return false end
    if refs==nil then refs,skipped=scan(map) end
    if map._cmlNativeImport and map._cmlNativeImport.closePanel then map._cmlNativeImport:closePanel() end
    local w,h=math.min(540,math.max(360,(map.width or 800)-24)),228
    local p=ISPanel:new(math.max(8,math.floor(((map.width or 800)-w)/2)),math.max(72,math.floor(((map.height or 600)-h)/2)),w,h)
    p:initialise();p.background=false;p.border=false
    p.bar=bar;p.refs=refs or {};p.skipped=skipped or 0
    function p:closePanel()
        if map._cmlNativeImport==self then map._cmlNativeImport=nil end
        Frame.dispose(self,"close")
        if map.removeChild then map:removeChild(self) end
    end
    function p:render()
        local c=Theme.current().colors
        local body=self._cmlFrame and self._cmlFrame.layout and self._cmlFrame.layout.body or {x=14,y=36,w=self.width-28,h=self.height-96}
        self:drawText(tr("UI_CML_Import_Native_Summary",tostring(#self.refs),tostring(self.skipped)),body.x,body.y+4,c.fgPrimary.r,c.fgPrimary.g,c.fgPrimary.b,1,UIFont.Small)
        self:drawText("1. "..tr("UI_CML_Import_Native_Move"),body.x,body.y+34,c.fgSecondary.r,c.fgSecondary.g,c.fgSecondary.b,1,UIFont.Small)
        self:drawText("2. "..tr("UI_CML_Import_Native_Keep"),body.x,body.y+58,c.fgSecondary.r,c.fgSecondary.g,c.fgSecondary.b,1,UIFont.Small)
    end
    p.actions={}
    local function add(key,role,fn)
        local title=tr(key)
        local b=ISButton:new(0,0,120,30,title,p,fn);b:initialise();p:addChild(b);Controls.paint(b,role)
        p.actions[#p.actions+1]={title=title,button=b}
        return b
    end
    p.moveBtn=add("UI_CML_Import_Native_Move","primary",function()
        local s=bar.state;local api=Engine._resolveMapSymbolsAPI(map)
        local boardId=(s.session and s.session.boardId) or (s.controller and s.controller.doc and s.controller.doc.boardId) or "personal"
        local ok,err=Migration.importToCanvas(s,p.refs,"move",{symAPI=api,targetKind="canvas",targetId=boardId,save=function(st)
            local Store=require("CML_CanvasStore")
            if Store and Store.saveCurrent and st.session then
                local saved,why=Store.saveCurrent(st.session)
                return saved,why
            end
            return true
        end})
        if not ok and s then s.statusKey=tostring(err) end
        p:closePanel()
    end)
    p.keepBtn=add("UI_CML_Import_Native_Keep","light",function()
        local s=bar.state;local api=Engine._resolveMapSymbolsAPI(map)
        local ok,err=Migration.importToCanvas(s,p.refs,"keep",{symAPI=api,save=function() return true end})
        if not ok and s then s.statusKey=tostring(err) end
        p:closePanel()
    end)
    p.cancelBtn=add("UI_CML_CanvasProps_Cancel","flat",function() p:closePanel() end)
    if #p.refs==0 then
        if p.moveBtn.setEnable then p.moveBtn:setEnable(false) end
        if p.keepBtn.setEnable then p.keepBtn:setEnable(false) end
    end
    map:addChild(p);map._cmlNativeImport=p
    Frame.attachPopup(p,{session=map,key="nativeImport",space="map",drag=true,actions=p.actions,
        getTitle=function() return tr("UI_CML_Import_Native_Title") end,
        onLayout=function(self,l)
            for i,r in ipairs(l.actionRects or {}) do
                local b=self.actions[i] and self.actions[i].button
                if b then b:setX(r.x);b:setY(r.y);if b.setWidth then b:setWidth(r.w) else b.width=r.w end;if b.setHeight then b:setHeight(r.h) else b.height=r.h end end
            end
        end,
        onClose=function() p:closePanel() end})
    return true
end
function UI.openRestore(bar)
    local map=bar and bar.map;if not map then return false end
    local backups=Migration.listBackups(nil,{targetKind="canvas"})
    if #backups==0 then if bar.state then bar.state.statusKey="UI_CML_Import_Native_Restore" end;return false end
    if map._cmlNativeRestore and map._cmlNativeRestore.closePanel then map._cmlNativeRestore:closePanel() end
    local w,h=math.min(460,math.max(320,(map.width or 800)-24)),210
    local p=ISPanel:new(math.max(8,math.floor(((map.width or 800)-w)/2)),math.max(72,math.floor(((map.height or 600)-h)/2)),w,h)
    p:initialise();p.background=false;p.border=false
    p.bar=bar;p.backups=backups;p.selected=#backups
    function p:closePanel()
        if map._cmlNativeRestore==self then map._cmlNativeRestore=nil end
        Frame.dispose(self,"close")
        if map.removeChild then map:removeChild(self) end
    end
    function p:render()
        local c=Theme.current().colors
        local body=self._cmlFrame and self._cmlFrame.layout and self._cmlFrame.layout.body or {x=14,y=36,w=self.width-28,h=self.height-96}
        self:drawText(tr("UI_CML_Import_Native_Restore_Count",tostring(#self.backups)),body.x,body.y+4,c.fgPrimary.r,c.fgPrimary.g,c.fgPrimary.b,1,UIFont.Small)
        local j=self.backups[self.selected]
        if j then self:drawText(tostring(j.batchId or "").."  ("..tostring(#(j.items or {}))..")",body.x,body.y+34,c.fgSecondary.r,c.fgSecondary.g,c.fgSecondary.b,1,UIFont.Small) end
    end
    p.actions={}
    local function add(key,role,fn)
        local title=tr(key)
        local b=ISButton:new(0,0,140,30,title,p,fn);b:initialise();p:addChild(b);Controls.paint(b,role)
        p.actions[#p.actions+1]={title=title,button=b}
        return b
    end
    p.restoreBtn=add("UI_CML_Import_Native_Restore","primary",function()
        local journal=p.backups[p.selected];local api=Engine._resolveMapSymbolsAPI(map)
        local ok,err=Migration.restoreBackup(map,api,journal,{})
        if not ok and bar.state then bar.state.statusKey=tostring(err) end
        p:closePanel()
    end)
    p.cancelBtn=add("UI_CML_CanvasProps_Cancel","flat",function() p:closePanel() end)
    map:addChild(p);map._cmlNativeRestore=p
    Frame.attachPopup(p,{session=map,key="nativeRestore",space="map",drag=true,actions=p.actions,
        getTitle=function() return tr("UI_CML_Import_Native_Restore") end,
        onLayout=function(self,l)
            for i,r in ipairs(l.actionRects or {}) do
                local b=self.actions[i] and self.actions[i].button
                if b then b:setX(r.x);b:setY(r.y);if b.setWidth then b:setWidth(r.w) else b.width=r.w end;if b.setHeight then b:setHeight(r.h) else b.height=r.h end end
            end
        end,
        onClose=function() p:closePanel() end})
    return true
end
return UI
