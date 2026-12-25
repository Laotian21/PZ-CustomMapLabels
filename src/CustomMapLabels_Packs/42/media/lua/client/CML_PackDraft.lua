-- P3.25 isolated pack-draft policy and edit handoff.
-- This module owns no files and never mutates a loaded pack.  It gives UI code
-- a single safe decision point before handing a region to CML_PackEditor.
local PackManager = require("CML_PackManager")
local PackEditor = require("CML_PackEditor")
local GuideImport = require("CML_GuideImport")
local Theme = require("CML_Theme")
local Controls = require("CML_ThemeControls")
local Frame = require("CML_DialogFrame")
local Text = require("CML_TextLayout")
local UIUtil = require("CML_Packs_UIUtil")
local translate = require("CML_GlyphFallback").translate

local function tr(key,...)
    if type(getText)=="function" then
        local ok,value=pcall(translate,key,...)
        if ok and type(value)=="string" and value~=key then return value end
    end
    return key
end

local function isChineseLocale()
    if Translator and type(Translator.getLanguage)=="function" then
        local ok,lang=pcall(function()
            local l=Translator.getLanguage()
            return l and l:name() or ""
        end)
        if ok and type(lang)=="string" then
            local up=lang:upper()
            return up=="CN" or up=="ZH" or up=="CH"
        end
    end
    return false
end

local function locName(nameObj,fallback)
    if type(nameObj)=="string" and nameObj~="" then return nameObj end
    if type(nameObj)=="table" then
        if isChineseLocale() then return nameObj.cn or nameObj.en or tostring(fallback or "") end
        return nameObj.en or nameObj.cn or tostring(fallback or "")
    end
    return tostring(fallback or "")
end

local Draft = {}
local CML = CustomMapLabels or {}
local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

local function filenameFor(packId)
    local id = tostring(packId or "pack")
    id = id:gsub("[^A-Za-z0-9_.-]", "_")
    if id == "" then id = "pack" end
    return id .. "_draft.json"
end

-- Returns a read-only policy record.  API packs are never overwritten. Guide
-- packs are immutable and can only be copied into a new standard draft.
function Draft.policy(packId)
    local pack, source, sourceId = PackManager.getPack(packId)
    if not pack then return nil, "UI_CML_PackDraft_UnknownPack" end
    local guide = type(pack.guide) == "table" or pack.guide == true or pack.kind == "guide"
    local api = source == "api"
    return {
        packId = tostring(packId), source = source or "", sourceId = sourceId or "",
        guide = guide, readOnly = guide, api = api,
        canEdit = not guide, canSaveInPlace = (not guide and not api),
        canDerive = true, draftFilename = filenameFor(packId),
        mode = guide and "guide_read_only" or (api and "standard_derived" or "standard_draft"),
    }, nil
end

function Draft.preview(packId, regionId)
    local p, err = Draft.policy(packId)
    if not p then return nil, err end
    local pack = PackManager.getPack(packId)
    local reg = pack and pack.regionsById and pack.regionsById[regionId]
    if not reg then return nil, "UI_CML_PackDraft_UnknownRegion" end
    return {
        policy = p, packId = p.packId, regionId = tostring(regionId),
        name = copy(reg.name), symbolCount = #(reg.symbols or {}),
        requiresNewFile = p.api or p.guide, readOnly = p.readOnly,
    }, nil
end

-- Begin always delegates to the existing lock/WAL implementation.  The guide
-- guard is repeated here so a new UI cannot accidentally bypass read-only.
function Draft.begin(mapUI, packId, regionId, opts)
    local p, err = Draft.policy(packId)
    if not p then return false, err end
    opts = copy(opts or {})
    opts.draftPolicy = p.mode
    opts.expectedSource = p.source
    opts.expectedSourceId = p.sourceId
    return PackEditor.unlockRegion(mapUI, packId, regionId, opts)
end

function Draft.diff(mapUI, opts)
    opts = copy(opts or {})
    opts.strictDisk = true
    return PackEditor.computeEditDiff(mapUI, opts)
end

-- Save requires the existing editor's source-bound compare and conflict guard.
-- The result includes a small review record suitable for a confirmation pane.
function Draft.save(mapUI, opts)
    opts = copy(opts or {})
    local result = { requested = true, review = true }
    local ok, err, payload, diff = PackEditor.saveAndRelock(mapUI, opts)
    result.ok, result.error, result.payload, result.diff = ok == true, err, payload, diff
    if type(payload) == "table" then
        result.filename = payload.filename or payload.targetPackId
        result.derived = payload.derived == true
            or (payload.targetPackId and payload.originalPackId
                and payload.targetPackId ~= payload.originalPackId)
    end
    return ok, err, result
end

function Draft.discard(mapUI, opts)
    return PackEditor.discardAndRelock(mapUI, copy(opts or {}))
end

local function currentEntry(packId)
    for _,entry in ipairs(PackManager.getPacks() or {}) do
        if entry.packId == packId then return entry end
    end
end

local function closePreview(mapUI)
    local panel=mapUI and mapUI._cmlPackGuidePreview
    if not panel then return false end
    mapUI._cmlPackGuidePreview=nil
    Frame.dispose(panel,"close")
    if mapUI.removeChild then pcall(function() mapUI:removeChild(panel) end) end
    if panel.setVisible then panel:setVisible(false) end
    return true
end

local function closeManager(map)
    local win=map and map._cmlPackManagerWin
    if win and type(win.close)=="function" then pcall(function() win:close() end) end
end

function Draft.closePreview(mapUI)
    return closePreview(mapUI or ISWorldMap_instance)
end

-- Opens the explicit read-only guide decision point. No lock is created until
-- the player presses the derive button. The source entry is retained so the
-- personal-board copy can revalidate the exact file/API generation first.
function Draft.openPreview(mapUI, packId, regionId, entry)
    local map=mapUI or ISWorldMap_instance
    if not map then return false,"UI_CML_Guide_Unavailable" end
    local preview,err=Draft.preview(packId,regionId)
    if not preview or not preview.policy.guide then return false,err or "UI_CML_Guide_NotReadOnly" end
    entry=entry or currentEntry(packId)
    if not entry or not entry.pack or not entry.pack.guide then return false,"UI_CML_Guide_Recheck" end
    closePreview(map)
    if not ISPanel and type(require)=="function" then pcall(require,"ISUI/ISPanel") end
    if not ISButton and type(require)=="function" then pcall(require,"ISUI/ISButton") end
    if not ISPanel or not ISButton then return false,"UI_CML_Guide_Unavailable" end
    local W=ISPanel:derive("CML_PackGuidePreview")
    function W:new(x,y,w,h)
        local o=ISPanel.new(self,x,y,w,h);setmetatable(o,self);self.__index=self
        o.map=map;o.entry=entry;o.preview=preview;o.status="";o.statusError=false
        o.background=false;o.border=false
        return o
    end
    function W:onMouseDown() return true end
    function W:onMouseUp() return true end
    function W:createChildren()
        ISPanel.createChildren(self)
        self.actions={}
        local function add(key,role,fn)
            local title=tr(key)
            local b=ISButton:new(0,0,1,1,title,self,fn);b:initialise();self:addChild(b)
            Controls.paint(b,role);b._cmlKey=key
            self.actions[#self.actions+1]={title=title,button=b,key=key}
            return b
        end
        self.deriveBtn=add("UI_CML_Guide_Derive","primary",function() self:derive() end)
        self.boardBtn=add("UI_CML_Guide_CopyBoard","light",function() self:copyBoard() end)
        self.exitBtn=add("UI_CML_Guide_Exit","flat",function() closePreview(map) end)
    end
    function W:derive()
        if not PackManager.sourceIsCurrent(self.entry) then
            self.status=tr("UI_CML_Guide_Recheck");self.statusError=true;return false
        end
        local ok,why=Draft.begin(map,packId,regionId,{fromGuidePreview=true})
        if not ok then self.status=tostring(why);self.statusError=true;return false end
        closePreview(map);closeManager(map);return true
    end
    function W:copyBoard()
        if not PackManager.sourceIsCurrent(self.entry) then
            self.status=tr("UI_CML_Guide_Recheck");self.statusError=true;return false
        end
        local raw,why=GuideImport.personalRegion(self.entry,regionId)
        if not raw then self.status=tr(why or "UI_CML_Guide_Invalid");self.statusError=true;return false end
        closePreview(map);closeManager(map)
        if CML and type(CML.openCanvasShare)=="function" then
            local ok,err2=CML.openCanvasShare(map,{import=true,importText=raw,personal=true})
            if not ok then return false,err2 end
            return true
        end
        return false,"UI_CML_Canvas_Unavailable"
    end
    local function layout(self,l)
        for i,r in ipairs(l.actionRects or {}) do
            local item=self.actions[i]
            if item and item.button then
                local b=item.button
                b:setX(r.x);b:setY(r.y)
                if b.setWidth then b:setWidth(r.w) else b.width=r.w end
                if b.setHeight then b:setHeight(r.h) else b.height=r.h end
                local full=tr(item.key)
                local shown=UIUtil and UIUtil.truncateText and UIUtil.truncateText(UIFont.Small,full,math.max(16,r.w-12)) or full
                b:setTitle(shown)
                b.tooltip=shown~=full and full or nil
            end
        end
        local fh=Text and Text.getFontHeight and Text.getFontHeight(UIFont.Small) or 18
        self.step=fh+6
        local bw=math.max(120,(l.body and l.body.w or self.width-24)-12)
        local rname=locName(self.preview.name,self.preview.regionId or packId)
        self.hintLines=Text.wrapTextLines(UIFont.Small,tr("UI_CML_Guide_ReadOnlyHint"),bw,4)
        self.regionLines=Text.wrapTextLines(UIFont.Small,tr("UI_CML_Guide_ReadOnlyRegion",rname,tostring(self.preview.symbolCount)),bw,2)
    end
    function W:render()
        ISPanel.render(self)
        local body=self._cmlFrame and self._cmlFrame.layout and self._cmlFrame.layout.body
            or {x=12,y=36,w=self.width-24,h=self.height-84}
        local c=Theme.current().colors
        local y=body.y+4
        local step=self.step or 22
        for _,t in ipairs(self.regionLines or {}) do
            self:drawText(t,body.x+4,y,c.fgPrimary.r,c.fgPrimary.g,c.fgPrimary.b,1,UIFont.Small)
            y=y+step
        end
        y=y+4
        for _,t in ipairs(self.hintLines or {}) do
            self:drawText(t,body.x+4,y,c.fgSecondary.r,c.fgSecondary.g,c.fgSecondary.b,1,UIFont.Small)
            y=y+step
        end
        if self.status~="" then
            local statusLines=Text.wrapTextLines(UIFont.Small,self.status,math.max(120,body.w-12),2)
            local ink=self.statusError and c.danger or c.fgSecondary
            y=y+6
            for _,t in ipairs(statusLines) do
                self:drawText(t,body.x+4,y,ink.r,ink.g,ink.b,1,UIFont.Small)
                y=y+step
            end
        end
    end
    local w,h=math.min(620,(map.width or 900)-32),math.min(215,(map.height or 700)-64)
    local panel=W:new(math.floor(((map.width or 900)-w)/2),math.floor(((map.height or 700)-h)/2),w,h)
    panel:initialise();map:addChild(panel);panel:bringToTop()
    map._cmlPackGuidePreview=panel
    Frame.attachPopup(panel,{session=map,key="packGuidePreview",space="map",drag=true,actions=panel.actions,onLayout=layout,
        getTitle=function() return tr("UI_CML_Guide_ReadOnlyTitle") end,onClose=function() closePreview(map) end})
    return true,panel
end

function Draft.bannerCapabilities()
    return { canvasEditing = true, nonBlocking = true, draftPolicy = true,
        sourceReview = true, safeDerivedGuide = true }
end

CustomMapLabels = CustomMapLabels or {}
CustomMapLabels.PackDraft = Draft
return Draft
