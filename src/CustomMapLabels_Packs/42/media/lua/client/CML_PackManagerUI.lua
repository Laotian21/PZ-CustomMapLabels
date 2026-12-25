local uiText=require("CML_GlyphFallback").translate
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Frame=require("CML_DialogFrame")
local Cards=require("CML_ResultCards")
local Assets=require("CML_ThemeAssets")
local Visibility = require("CML_MapVisibility")
-- CustomMapLabels P2 -- In-Game Vector Label Pack Manager UI, Clipboard Import Preview & Map Quick-Toggle Pins
-- Pure ASCII source code. All user-facing Chinese/English labels come from Translate/{CN,EN}/UI.json via getText().

local Options = require("CML_Options")
local PacksOptions = require("CML_Packs_Options")
local PackManager = require("CML_PackManager")
local PackDraft = require("CML_PackDraft")
local GuideImport=require("CML_GuideImport")
local Engine = require("CML_Engine")
local Tools = require("CML_PackTools")
local StyleEditor = require("CML_StyleEditor")
local Desk=require("CML_PackDesk")
local UIUtil = require("CML_Packs_UIUtil")
local Json = require("CML_Json")
local Migration = require("CML_NativeMigration")
local PackExporter = require("CML_PackExporter")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local PackManagerUI = CML.PackManagerUI or {}

PackManagerUI.QUICK_PIN_MIN_ZOOM = 8.5
PackManagerUI.QUICK_PIN_EXPAND_ZOOM = 12.0
PackManagerUI.QUICK_PIN_EXPAND_SCALE = 0.5 -- UI pixels per world square
PackManagerUI.QUICK_PIN_MAX_ZOOM = 17.0

local function tr(key, ...)
    if type(getText) == "function" then
        local ok, val = pcall(uiText, key, ...)
        if ok and type(val) == "string" then
            return val
        end
    end
    return key
end

local function isChineseLocale()
    if Translator and type(Translator.getLanguage) == "function" then
        local ok, lang = pcall(function()
            local l = Translator.getLanguage()
            return l and l:name() or ""
        end)
        if ok and type(lang) == "string" then
            local up = lang:upper()
            return up == "CN" or up == "ZH" or up == "CH"
        end
    end
    return false
end

function PackManagerUI.resolveLocalizedName(nameObj)
    if type(nameObj) == "string" then
        return nameObj
    end
    if type(nameObj) ~= "table" then
        return ""
    end
    if isChineseLocale() then
        return nameObj.cn or nameObj.en or ""
    end
    return nameObj.en or nameObj.cn or ""
end

local function safeCopyClipboard(text)
    if Clipboard and type(Clipboard.setClipboard) == "function" and type(text) == "string" then
        local ok, result = pcall(Clipboard.setClipboard, text)
        return ok and result ~= false
    end
    return false
end

local function safeReadClipboard()
    if Clipboard and type(Clipboard.getClipboard) == "function" then
        local ok, text = pcall(Clipboard.getClipboard)
        if ok and type(text) == "string" then
            return text
        end
    end
    return nil
end

local measureTextWidth = UIUtil.measureTextWidth
local getFontHeight = UIUtil.getFontHeight
local calcButtonWidth = UIUtil.calcButtonWidth
local truncateText = UIUtil.truncateText
local wrapTextLines = UIUtil.wrapTextLines
local layoutButtonRows = UIUtil.layoutButtonRows

-- The full-screen map raises itself on focus. Set the native flag after
-- addToUIManager instantiates the Java widget, keeping the preview above us.
local function showMapWindow(win)
    win:initialise()
    win:addToUIManager()
    if win.setAlwaysOnTop then win:setAlwaysOnTop(true) end
    if win.bringToTop then win:bringToTop() end
end

local function inside(rect, x, y)
    return x >= rect.x and x < rect.x + rect.w and y >= rect.y and y < rect.y + rect.h
end

-- Use original row data, never clipped labels or the first Workshop URL.
-- Conflicting declarations are reported separately from confirmed matches.
local function iconDetails(info, mods)
    local seen, conflicts, ids, disputed = {}, {}, {}, {}
    for _, other in ipairs(mods) do
        if other.modId ~= info.modId or other.workshopId ~= info.workshopId then
            for _, sid in ipairs(other.symbolIds or {}) do conflicts[sid] = true end
        end
    end
    for _, sid in ipairs(info.symbolIds or {}) do
        if not seen[sid] then
            seen[sid] = true
            local list = conflicts[sid] and disputed or ids
            list[#list+1] = sid
        end
    end
    local lines = {}
    if #ids > 0 then
        if info.modId == "" then
            lines[1] = tr("UI_CML_MissingIcons_UnknownMod")
        else
            lines[1] = info.name ~= "" and info.name or info.modId
            lines[2] = tr("UI_CML_MissingIcons_ModId", info.modId)
        end
        lines[#lines+1] = tr("UI_CML_MissingIcons_WorkshopId", info.workshopId ~= "" and info.workshopId or "-")
        lines[#lines+1] = tr("UI_CML_MissingIcons_Ids") .. " " .. table.concat(ids, ", ")
    end
    if #disputed > 0 then
        lines[#lines+1] = tr("UI_CML_MissingIcons_Disputed") .. " " .. table.concat(disputed, ", ")
    end
    return table.concat(lines, "\n")
end

function PackManagerUI.drawMissingMods(win, mods, count, x, y, w, bottom, font, fontH, lh)
    if y + fontH > bottom then return end
    local capacity = math.floor((bottom - y - fontH) / lh)
    local compact = capacity == 0 and #mods > 0
    if compact then capacity = 1 end
    local limit = math.max(0, #mods - capacity)
    local offset = math.min(win.missingOffset or 0, limit)
    local clickable = mods[1] and mods[1].modId ~= ""
    local key = clickable and "UI_CML_MissingIcons_Click" or "UI_CML_MissingIcons_Header"
    local header = tr(key, count)
    if limit > 0 and capacity > 0 then
        header = "[" .. (offset + 1) .. "-" .. (offset + capacity) .. "/" .. #mods .. "] " .. header
    end
    if not compact then win:drawText(truncateText(font, header, w), x, y, 1, 0.78, 0.25, 1, font) end
    if capacity == 0 then return end
    local area = { x = x, y = y, w = w, h = bottom - y, rows = {}, details = {}, mods = mods, offset = offset, limit = limit }
    win.missingArea = area
    if compact then y = y - lh end
    local hover = win:isMouseOver() and not (win.isBlockedByModal and win:isBlockedByModal())
    local copy = tr("UI_CML_MissingIcons_CopyDetails")
    local copyW = math.min(math.floor(w * 0.46), measureTextWidth(font, copy) + 14)
    for i = offset + 1, math.min(#mods, offset + capacity) do
        local info = mods[i]
        y = y + lh
        local rowW = w
        if info.symbolIds and #info.symbolIds > 0 then
            rowW = w - copyW - 6
            local target = { x = x+w-copyW, y = y-2, w = copyW, h = math.min(lh, bottom-y+2), info = info }
            area.details[#area.details+1] = target
            local active = hover and inside(target, win:getMouseX(), win:getMouseY())
            win:drawRect(target.x, target.y, copyW, target.h, active and 0.5 or 0.23, 0.4, 0.75, 1)
            win:drawText(truncateText(font, copy, copyW-12), target.x+6, y, 0.85, 0.96, 1, 1, font)
        end
        if info.modId == "" then
            local label = tr("UI_CML_MissingIcons_UnknownMod") .. ": " .. table.concat(info.symbolIds, ", ")
            win:drawText(truncateText(font, label, rowW), x, y, 1, 0.88, 0.6, 1, font)
        else
            local row = { x = x, y = y - 2, w = rowW, h = math.min(lh, bottom-y+2), info = info }
            area.rows[#area.rows + 1] = row
            if hover and inside(row, win:getMouseX(), win:getMouseY()) then
                win:drawRect(x, y - 2, rowW, row.h, 0.22, 0.4, 0.75, 1)
            end
            local nameW = rowW
            if info.workshopId ~= "" then
                local idW = measureTextWidth(font, info.workshopId)
                if idW + 48 < rowW then
                    nameW = rowW - idW - 12
                    win:drawText(info.workshopId, x + rowW - idW, y, 0.75, 0.9, 1, 1, font)
                end
            end
            win:drawText(truncateText(font, info.name ~= "" and info.name or info.modId, nameW), x, y, 0.75, 0.9, 1, 1, font)
        end
    end
end

function PackManagerUI.missingModsMouseDown(self, x, y)
    if self.isBlockedByModal and self:isBlockedByModal() then
        if self.previewModal then self.previewModal:bringToTop() end
        return true
    end
    if self.missingArea and not self.isCollapsed then
        for _, target in ipairs(self.missingArea.details) do
            if inside(target, x, y) then
                local ok = safeCopyClipboard(iconDetails(target.info, self.missingArea.mods))
                self.statusMsg = tr(ok and "UI_CML_MissingIcons_CopiedDetails" or "UI_CML_Export_ClipboardFail")
                self.statusIsError = not ok
                return true
            end
        end
        for _, row in ipairs(self.missingArea.rows) do
            if inside(row, x, y) then
                local info = row.info
                local id = info.workshopId ~= "" and tr("UI_CML_MissingIcons_WorkshopId",info.workshopId) or tr("UI_CML_MissingIcons_ModId",info.modId)
                local text = info.name .. " (" .. id .. ")"
                local ok = safeCopyClipboard(text)
                self.statusMsg = ok and tr("UI_CML_Status_CopiedMod", text) or tr("UI_CML_Export_ClipboardFail")
                self.statusIsError = not ok
                return true
            end
        end
    end
    if self._cmlFrame and (not Frame.canDrag(self,x,y) or y>=self:titleBarHeight()) then return true end
    return ISCollapsableWindow.onMouseDown(self, x, y)
end

function PackManagerUI.missingModsMouseWheel(self, delta)
    if self.isBlockedByModal and self:isBlockedByModal() then return true end
    local area = self.missingArea
    if area and area.limit > 0 and not self.isCollapsed and inside(area, self:getMouseX(), self:getMouseY()) then
        self.missingOffset = math.max(0, math.min(area.limit, area.offset + delta))
        self.missingArea = nil
        return true
    end
    return ISCollapsableWindow.onMouseWheel(self, delta)
end

local function ensureBaseISUI()
    if not ISCollapsableWindow and type(require) == "function" then
        pcall(require, "ISUI/ISCollapsableWindow")
    end
    if not ISScrollingListBox and type(require) == "function" then
        pcall(require, "ISUI/ISScrollingListBox")
    end
    if not ISButton and type(require) == "function" then
        pcall(require, "ISUI/ISButton")
    end
    return ISCollapsableWindow ~= nil and ISScrollingListBox ~= nil and ISButton ~= nil
end

local previewImport = require("CML_PackImportPreview").bind(PackManagerUI, {
    tr = tr,
    safeCopyClipboard = safeCopyClipboard,
    ensureBaseISUI = ensureBaseISUI,
    showMapWindow = showMapWindow,
})

local PackManagerWindow = nil

-- Keep the original toolbar height. A centered pause caption can cross
-- both rows at 800x600, so give each half its own group of controls.
local function pauseToolbar(win,buttons,keys,top,height,btnH,pad)
    local rows=math.floor((height+6)/(btnH+6))
    local original={}
    local function required(title)
        return math.max(36,math.ceil(measureTextWidth(UIFont.Small,title))+10)
    end
    local function place(b,x,y,w,title,hint)
        b:setX(x)
        b:setY(y)
        if b.setWidth then b:setWidth(w) else b.width=w end
        b:setTitle(title)
        if b~=win.quickPinsBtn and b.setTooltip then b:setTooltip(hint) end
    end
    for i,b in ipairs(buttons) do
        original[i]={x=b.x,y=b.y,w=b.width,title=b.title,tooltip=b.tooltip}
    end
    return function(half,center)
        if not half then
            for j,b in ipairs(buttons) do
                local o=original[j]
                place(b,o.x,o.y,o.w,o.title,o.tooltip)
            end
            return
        end
        local left=math.max(0,math.floor(center-half)-pad)
        local right=math.max(0,win.width-pad-math.ceil(center+half))
        if left<56 then left=0 end
        if right<56 then right=0 end
        if left+right==0 then return end
        local i=1
        for group=1,rows*2 do
            local first=group%2==1
            local row=math.floor((group-1)/2)
            local count=math.floor(#buttons*(row+1)/rows)-i+1
            if first then count=math.floor(count*left/(left+right)+.5) end
            local x=first and pad or win.width-pad-right
            local y=top+row*(btnH+6)
            local edge=x+(first and left or right)
            local total=0
            for j=i,i+count-1 do
                local o=original[j]
                if not o.short then
                    o.short=keys[j] and tr("UI_CML_Manager_"..keys[j]) or o.title
                    o.need=required(o.short)
                    if buttons[j]==win.quickPinsBtn then o.need=math.max(o.need,required(tr("UI_CML_Manager_PinsOff"))) end
                end
                total=total+o.need
            end
            for j=i,i+count-1 do
                local b,o=buttons[j],original[j]
                local w=math.max(1,math.floor((edge-x-4*(i+count-1-j))*o.need/total))
                total=total-o.need
                -- A partial restore caption must still identify the slot.
                local title=o.short
                if w<o.need then
                    title=type(keys[j])=="number" and tostring(keys[j]) or truncateText(UIFont.Small,title,w-10)
                end
                place(b,x,y,w,title,o.title)
                x=x+w+4
            end
            i=i+count
        end
    end
end

local function fullMapWidth()
    return calcButtonWidth(tr("UI_CML_Btn_ExportFullMap"),100,28)
end

local function wholeRows(room,h)
    -- Scrolling lists must end on a complete item row. Returning a partial
    -- room here leaves a clipped final row at compact resolutions and makes
    -- the list height fail the row-height contract. Callers decide whether a
    -- zero-row list is acceptable when the available room is too small.
    if not room or not h or h<=0 then return 0 end
    return room>0 and math.max(h,math.floor(room/h)*h) or 0
end

local function buildPackManagerClass()
    if PackManagerWindow then
        return PackManagerWindow
    end
    if not ensureBaseISUI() then
        return nil
    end

    PackManagerWindow = ISCollapsableWindow:derive("CML_PackManagerWindow")

    function PackManagerWindow:createChildren()
        ISCollapsableWindow.createChildren(self)

        local pad = 14
        local fontS = UIFont and UIFont.Small
        local fontM = UIFont and UIFont.Medium
        local fontH = getFontHeight(fontS)
        local medH = getFontHeight(fontM)
        local btnH = math.max(28, fontH + 10)
        local topY = self:titleBarHeight() + 10
        local gap = 8

        self.layoutPad = pad
        self.layoutFontH = fontH
        self.layoutMedH = medH

        -- I1: Flow-wrap top toolbar buttons using true unshrunk widths so ISButton:new() never causes overlaps
        local reloadW = calcButtonWidth(tr("UI_CML_Btn_ReloadPacks"), 92, 20)
        local importW = calcButtonWidth(tr("UI_CML_Btn_ImportClipboard"), 100, 20)
        local exportW = calcButtonWidth(tr("UI_CML_Btn_ExportArea"), 92, 20)
        local fullMapW = fullMapWidth()
        local pinsW = math.max(
            calcButtonWidth(tr("UI_CML_Btn_QuickPinsOn"), 96, 20),
            calcButtonWidth(tr("UI_CML_Btn_QuickPinsOff"), 96, 20)
        )
        local closeW = calcButtonWidth(tr("UI_CML_Btn_Close"), 68, 20)

        local availTopW = self.width - pad * 2
        local topPos, topBtnBlockH = layoutButtonRows(
            {
                { w = reloadW },
                { w = importW },
                { w = exportW },
                { w = fullMapW },
                { w = pinsW },
                { w = calcButtonWidth(tr("UI_CML_ToolsOpen"), 60, 20) },
                { w = calcButtonWidth(tr("UI_CML_ToolsGuide"), 60, 20) },
                { w = closeW, alignRight = true },
            },
            pad, topY, availTopW, btnH, gap, 6
        )

        self.reloadBtn = ISButton:new(topPos[1].x, topPos[1].y, topPos[1].w, topPos[1].h, tr("UI_CML_Btn_ReloadPacks"), self, self.onReloadPacks)
        self.reloadBtn:initialise()
        self:addChild(self.reloadBtn)

        self.importBtn = ISButton:new(topPos[2].x, topPos[2].y, topPos[2].w, topPos[2].h, tr("UI_CML_Btn_ImportClipboard"), self, self.onImportClipboard)
        self.importBtn:initialise()
        self:addChild(self.importBtn)

        self.exportAreaBtn = ISButton:new(topPos[3].x, topPos[3].y, topPos[3].w, topPos[3].h, tr("UI_CML_Btn_ExportArea"), self, self.onStartExportArea)
        self.exportAreaBtn:initialise()
        self:addChild(self.exportAreaBtn)

        self.exportFullMapBtn = ISButton:new(topPos[4].x, topPos[4].y, topPos[4].w, topPos[4].h, tr("UI_CML_Btn_ExportFullMap"), self, self.onStartExportFullMap)
        self.exportFullMapBtn:initialise()
        self:addChild(self.exportFullMapBtn)

        local pinsInitTitle = PacksOptions.areQuickTogglePinsEnabled() and tr("UI_CML_Btn_QuickPinsOn") or tr("UI_CML_Btn_QuickPinsOff")
        self.quickPinsBtn = ISButton:new(topPos[5].x, topPos[5].y, topPos[5].w, topPos[5].h, pinsInitTitle, self, self.onToggleQuickPins)
        if self.quickPinsBtn.setTooltip then
            self.quickPinsBtn:setTooltip(tr("UI_CML_EnableQuickPins_Tooltip"))
        end
        self.quickPinsBtn:initialise()
        self:addChild(self.quickPinsBtn)

        local guide=topPos[7]
        self.guideBtn=ISButton:new(guide.x,guide.y,guide.w,guide.h,tr("UI_CML_ToolsGuide"),self,Desk.guide)
        self.guideBtn:initialise()
        self:addChild(self.guideBtn)

        self.closeBtn = ISButton:new(topPos[8].x, topPos[8].y, topPos[8].w, topPos[8].h, tr("UI_CML_Btn_Close"), self, self.requestExit)
        self.closeBtn:initialise()
        self:addChild(self.closeBtn)

        self.manageBtn = ISButton:new(topPos[6].x, topPos[6].y, topPos[6].w, topPos[6].h, tr("UI_CML_ToolsOpen"), self,
            function(win) if not win:isBlockedByModal() then win:setToolMode(true) end end)
        self.manageBtn:initialise()
        self:addChild(self.manageBtn)
        self.normalButtons = {self.reloadBtn,self.importBtn,self.exportAreaBtn,self.exportFullMapBtn,
            self.quickPinsBtn,self.closeBtn,self.manageBtn,self.guideBtn}
        for _,b in ipairs(self.normalButtons) do UIUtil.paint(b) end
        UIUtil.paint(self.importBtn,"primary")
        UIUtil.paint(self.manageBtn,"flat")
        self.toolButtons, self.toolFields = {}, {}
        local actions = {"Compose","Style","Manage","Rename","Remove",1,2,3,"Back","Guide","Overlap"}
        local specs = {}
        for i, action in ipairs(actions) do
            local label = tr("UI_CML_Tools" .. action)
            specs[i] = { w=calcButtonWidth(label,54,18), title=label }
        end
        local positions, toolsH = layoutButtonRows(specs,pad,topY,availTopW,btnH,gap,6)
        topBtnBlockH = math.max(topBtnBlockH,toolsH)
        for i, action in ipairs(actions) do
            local pos, code = positions[i], action
            local btn = ISButton:new(pos.x,pos.y,pos.w,pos.h,specs[i].title,self,
                function(win) win:runTool(code) end)
            btn:initialise()
            self:addChild(btn)
            btn:setVisible(false)
            UIUtil.paint(btn,code=="Remove" and "danger" or (code=="Compose" and "primary" or nil))
            self.toolButtons[i] = btn
        end
        local bodyY = topY + topBtnBlockH + 10
        self.singleColumn=self.width<=800
        if self.singleColumn then
            local function tab(x,w,title,details)
                local button=ISButton:new(x,bodyY,w,btnH,title,self,function(win)
                    if not win:isBlockedByModal() then win:showPage(details) end
                end)
                button:initialise()
                self:addChild(button)
                return button
            end
            local left,right=tr("UI_CML_Manager_List"),tr("UI_CML_Manager_Details")
            local available=availTopW-gap
            local tabW=math.max(calcButtonWidth(left),math.min(math.floor(available*.42),available-calcButtonWidth(right)))
            self.listTab=tab(pad,tabW,left,false)
            self.detailsTab=tab(pad+tabW+gap,available-tabW,right,true)
            bodyY=bodyY+btnH+gap
        end
        local footerH = fontH + 20
        local bodyH = math.max(1, self.height - bodyY - footerH - pad)
        local leftW = math.max(220, math.min(360, math.floor((self.width - pad * 2 - 14) * 0.36)))
        local rightX = pad + leftW + 14
        local rightW = math.max(240, self.width - rightX - pad)

        if self.singleColumn then leftW,rightX,rightW=availTopW,pad,availTopW end
        self.badges={on=tr("UI_CML_StateOn"),off=tr("UI_CML_StateOff"),
            wait=tr("UI_CML_StateWait"),edit=tr("UI_CML_StateEdit")}
        local b=self.badges
        self.packBadgeColW=math.ceil(math.max(measureTextWidth(fontS,b.on),measureTextWidth(fontS,b.off)))+18
        self.regionBadgeColW=math.max(self.packBadgeColW,
            math.ceil(math.max(measureTextWidth(fontS,b.wait),measureTextWidth(fontS,b.edit)))+18)
        self.hintWidth=math.min(500,self.width-108)
        self.regionJumpBtnW = calcButtonWidth(tr("UI_CML_Btn_Jump"), 52, 18)
        self.regionEditBtnW = math.max(
            calcButtonWidth(tr("UI_CML_Btn_EditRegion"), 52, 18),
            calcButtonWidth(tr("UI_CML_Btn_Editing"), 52, 18),
            calcButtonWidth(tr("UI_CML_Guide_Copy"),52,18)
        )
        self.regionJumpHitW = self.regionJumpBtnW + 22

        -- Left: Packs list
        local packRowH=math.max(46,fontH*2+16)
        self.packList = ISScrollingListBox:new(pad, bodyY, leftW, wholeRows(bodyH,packRowH))
        self.packList:initialise()
        self.packList:instantiate()
        self.packList.itemheight = packRowH
        self.packList.font = fontS
        self.packList.drawBorder = Theme.isClassic()
        self.packList.doDrawItem = function(listSelf, y, item, alt)
            return self:drawPackListItem(listSelf, y, item, alt)
        end
        self.packList:setOnMouseDownFunction(self, self.onSelectPack)
        self:addChild(self.packList)

        -- Right top actions for selected pack (flow-wrapped so ISButton:new() never overlaps!)
        self.rightX = rightX
        self.rightY = bodyY
        self.rightW = rightW
        self.metaLineY = bodyY + medH + 4
        local actionBtnY = self.metaLineY + fontH + 8

        local toggleW = math.max(
            calcButtonWidth(tr("UI_CML_Btn_EnablePack"), 92, 20),
            calcButtonWidth(tr("UI_CML_Btn_DisablePack"), 92, 20)
        )
        local deleteW = math.max(
            calcButtonWidth(tr("UI_CML_Btn_DeletePack"), 92, 20),
            calcButtonWidth(tr("UI_CML_Btn_ConfirmDelete"), 92, 20)
        )
        local wsW = calcButtonWidth(tr("UI_CML_Btn_CopyWorkshop"), 92, 20)
        local historyHideW = math.max(
            calcButtonWidth(tr("UI_CML_History_Hide"), 88, 16),
            calcButtonWidth(tr("UI_CML_History_Unhide"), 88, 16)
        )
        local historyListW = calcButtonWidth(tr("UI_CML_History_Show", 99), 88, 16)
        local actionSpecs = {
            { w = toggleW },
            { w = deleteW },
            { w = wsW, alignRight = true },
        }
        if not self.singleColumn then
            actionSpecs[#actionSpecs + 1] = { w = historyHideW }
            actionSpecs[#actionSpecs + 1] = { w = historyListW }
        end
        local actPos, actBtnBlockH = layoutButtonRows(actionSpecs,
            rightX, actionBtnY, rightW, btnH, gap, 6
        )

        self.togglePackBtn = ISButton:new(actPos[1].x, actPos[1].y, actPos[1].w, actPos[1].h, tr("UI_CML_Btn_EnablePack"), self, self.onToggleSelectedPack)
        self.togglePackBtn:initialise()
        self:addChild(self.togglePackBtn)

        self.deletePackBtn = ISButton:new(actPos[2].x, actPos[2].y, actPos[2].w, actPos[2].h, tr("UI_CML_Btn_DeletePack"), self, self.onDeleteSelectedPack)
        self.deletePackBtn:initialise()
        self:addChild(self.deletePackBtn)

        self.copyWorkshopBtn = ISButton:new(actPos[3].x, actPos[3].y, actPos[3].w, actPos[3].h, tr("UI_CML_Btn_CopyWorkshop"), self, self.onCopySelectedWorkshop)
        self.copyWorkshopBtn:initialise()
        UIUtil.paint(self.copyWorkshopBtn)
        UIUtil.paint(self.togglePackBtn,"primary")
        UIUtil.paint(self.deletePackBtn,"danger")
        self:addChild(self.copyWorkshopBtn)
        local hx1, hy1, hw1, hx2, hy2, hw2
        if self.singleColumn then
            local maxGroup = math.max(120, math.floor(rightW * 0.48))
            local totalW = math.min(maxGroup, historyHideW + gap + historyListW)
            hw1 = math.max(56, math.floor((totalW - gap) * 0.52))
            hw2 = math.max(56, totalW - gap - hw1)
            hx1 = rightX + rightW - totalW
            hy1 = bodyY
            hx2 = hx1 + hw1 + gap
            hy2 = bodyY
            self.headerTitleMaxW = math.max(80, hx1 - rightX - 10)
        else
            hx1, hy1, hw1 = actPos[4].x, actPos[4].y, actPos[4].w
            hx2, hy2, hw2 = actPos[5].x, actPos[5].y, actPos[5].w
            self.headerTitleMaxW = rightW
        end
        self.historyDupBtn = ISButton:new(hx1, hy1, hw1, btnH,
            truncateText(fontS, tr("UI_CML_History_Hide"), math.max(24, hw1 - 12)), self, self.onToggleHistoricalDuplicates)
        self.historyDupBtn:initialise();self:addChild(self.historyDupBtn);UIUtil.paint(self.historyDupBtn,"flat")
        self.historyDupListBtn = ISButton:new(hx2, hy2, hw2, btnH,
            truncateText(fontS, tr("UI_CML_History_Show", 0), math.max(24, hw2 - 12)), self, self.onShowHistoricalDuplicates)
        self.historyDupListBtn:initialise();self:addChild(self.historyDupListBtn);UIUtil.paint(self.historyDupListBtn,"flat")

        -- Right middle: Regions list + Missing icons panel strictly bounded within (bodyY + bodyH)
        if not ISTextEntryBox then pcall(require,"ISUI/ISTextEntryBox") end
        if ISTextEntryBox then
            local half = math.floor((rightW-gap)/2)
            for i=1,2 do
                local box = ISTextEntryBox:new("",rightX+(i-1)*(half+gap),actionBtnY,half,btnH)
                box:initialise()
                if box.instantiate then box:instantiate() end
                self:addChild(box)
                box:setVisible(false)
                self.toolFields[i] = box
                box.onOtherKey = function(field,key)
                    if key == ((Keyboard and Keyboard.KEY_ESCAPE) or 1) and field.unfocus then
                        field:unfocus()
                        self.toolBlur=getTimestampMs and getTimestampMs()
                    end
                end
            end
            self.outputId, self.outputName = self.toolFields[1], self.toolFields[2]
        end
        local regListY = actionBtnY + actBtnBlockH + 8
        local lh = fontH + 4
        local bodyBottomY = bodyY + bodyH
        local remH = math.max(48, bodyBottomY - regListY)
        local idealMissingH = math.max(70, math.min(lh * 4 + 14, math.floor(bodyH * 0.32)))
        local missingBoxH = idealMissingH
        local regListH = remH - missingBoxH - 8
        if regListH < 64 then
            missingBoxH = math.max(lh + 12, math.min(idealMissingH, math.floor(remH * 0.36)))
            regListH = math.max(24, remH - missingBoxH - 8)
            missingBoxH = math.max(0, remH - regListH - 8)
        end
        local available=rightW-self.regionBadgeColW-self.regionEditBtnW-self.regionJumpBtnW-34
        self.stackedRegions=available<fontH*8 and regListH>=2*fontH+8
        local regionRowH=self.stackedRegions and (2*fontH+8) or math.max(32,fontH+12)
        -- Keep one complete region row and one usable dependency row when the
        -- compact window has enough room for both. The scrolling lists never
        -- receive a partial row height.
        local dependencyMin=math.max(32,fontH+lh+2)
        local regionRoom=math.max(0,remH-dependencyMin-8)
        regListH=wholeRows(regionRoom,regionRowH)
        if regListH==0 and remH>=regionRowH+dependencyMin+8 then regListH=regionRowH end
        self.missingBoxY=regListY+regListH+8
        self.missingBoxH=math.max(0,remH-regListH-8)
        self.regionList = ISScrollingListBox:new(rightX, regListY, rightW, regListH)
        self.regionList:initialise()
        self.regionList:instantiate()
        self.regionList.itemheight=regionRowH
        Controls.bindList(self,self.regionList)
        Controls.bindList(self,self.packList)
        self.regionList.font = fontS
        self.regionList.drawBorder = Theme.isClassic()
        self.regionList.doDrawItem = function(listSelf, y, item, alt)
            return self:drawRegionListItem(listSelf, y, item, alt)
        end
        self.regionList.backgroundColor=Theme.copy(Theme.current().colors.content1)
        self.packList.backgroundColor=Theme.copy(Theme.current().colors.content1)
        self.regionList:setOnMouseDownFunction(self, self.onClickRegionRow)
        self:addChild(self.regionList)

        local main=pauseToolbar(self,{self.reloadBtn,self.importBtn,self.exportAreaBtn,self.exportFullMapBtn,
            self.quickPinsBtn,self.manageBtn,self.guideBtn,self.closeBtn},
            {"Reload","Import","Area","Full","PinsOn"},topY,topBtnBlockH,btnH,pad)
        local tools=pauseToolbar(self,self.toolButtons,{"Compose",false,false,"Rename","Remove",1,2,3,false,false,"Overlap"},
            topY,topBtnBlockH,btnH,pad)
        local function updatePause()
            if self.moving then return end
            local sw=self.worldMap and self.worldMap.width or (getCore and getCore():getScreenWidth()) or 1280
            local sh=self.worldMap and self.worldMap.height or (getCore and getCore():getScreenHeight()) or 720
            local paused=UIUtil.pauseVisible()
            if self.pauseVisible==paused and self.pauseX==self.x and self.pauseY==self.y
                and self.pauseW==sw and self.pauseH==sh then return end
            for _,btn in ipairs(self.toolMode and self.toolButtons or self.normalButtons) do
                if btn.pressed then return end
            end
            self.pauseVisible,self.pauseX,self.pauseY,self.pauseW,self.pauseH=paused,self.x,self.y,sw,sh
            local a,b,half=UIUtil.pauseBand({height=sh},fontH)
            local center=sw/2-self.x
            if a and (self.y+topY>=b or self.y+topY+topBtnBlockH<=a
                or pad>=center+half or self.width-pad<=center-half) then half=nil end
            if half or self.pauseHalf then
                self.pauseHalf=half
                main(half,center)
                tools(half,center)
                self:syncQuickPinsButton()
            end
        end
        local paint=self.prerender
        function self:prerender()
            updatePause()
            if paint then paint(self) end
        end
        updatePause()
        self:syncQuickPinsButton()
        self:refreshData(nil)
        self:showPage(false)
    end

    function PackManagerWindow:showPage(details)
        if not self.singleColumn then return end
        if self.detailsPage and not details then
            self:blurTools()
            self.confirmDeletePackId=nil
            self:refreshSelectedPackDetails()
        end
        self.detailsPage=details
        self.packList:setVisible(not details)
        self.regionList:setVisible(details)
        for _,box in ipairs(self.toolFields) do box:setVisible(details and self.toolMode==true) end
        self.togglePackBtn:setVisible(details and not self.toolMode)
        self.deletePackBtn:setVisible(details and not self.toolMode)
        self.copyWorkshopBtn:setVisible(details and not self.toolMode and self.selectedWorkshopUrl~=nil)
        self.historyDupBtn:setVisible(details and not self.toolMode)
        self.historyDupListBtn:setVisible(details and not self.toolMode)
        Controls.setSelected(self.listTab,not details)
        Controls.setSelected(self.detailsTab,details)
        self.missingArea=nil
    end

    function PackManagerWindow:syncQuickPinsButton()
        if not self.quickPinsBtn or not self.quickPinsBtn.setTitle then
            return
        end
        local on = PacksOptions.areQuickTogglePinsEnabled()
        Controls.setSelected(self.quickPinsBtn,on)
        local title=on and tr("UI_CML_Btn_QuickPinsOn") or tr("UI_CML_Btn_QuickPinsOff")
        if self.pauseHalf then
            title=truncateText(UIFont.Small,tr(on and "UI_CML_Manager_PinsOn" or "UI_CML_Manager_PinsOff"),self.quickPinsBtn.width-10)
        end
        self.quickPinsBtn:setTitle(title)
    end

    function PackManagerWindow:onToggleQuickPins()
        if self:isBlockedByModal() then
            return
        end
        local nextVal = not PacksOptions.areQuickTogglePinsEnabled()
        if type(PacksOptions.setQuickTogglePinsEnabled) == "function" then
            local ok, err = PacksOptions.setQuickTogglePinsEnabled(nextVal)
            if not ok then
                self:syncQuickPinsButton()
                self:setStatus(tostring(err or "failed to toggle quick pins"), true)
                return
            end
        end
        self:syncQuickPinsButton()
        self:setStatus(nextVal and tr("UI_CML_Status_QuickPinsOn") or tr("UI_CML_Status_QuickPinsOff"), false)
    end

    function PackManagerWindow:setStatus(msg, isError)
        self.statusMsg = msg or ""
        self.statusIsError = isError == true
    end

    function PackManagerWindow:getSelectedPackEntry()
        if not self.selectedPackId then
            return nil
        end
        for _, entry in ipairs(self.packsCache or {}) do
            if entry.packId == self.selectedPackId then
                return entry
            end
        end
        return nil
    end

    function PackManagerWindow:refreshData(keepPackId, keepFilename)
        self.picks = {}
        self.confirmDeletePackId = nil
        self.packsCache = PackManager.getPacks()
        self.missingByPack = Engine.getMissingIcons()
        self.diagnosticsCache = PackManager.getDiagnostics()

        local desiredId = keepPackId or self.selectedPackId
        self.packList:clear()
        local selectedIdx = nil

        for idx, entry in ipairs(self.packsCache) do
            local label = PackManagerUI.resolveLocalizedName(entry.pack.name)
            local meta=tr("UI_CML_Manager_Meta",entry.packId,tostring(entry.pack.version),entry.pack.author or "")
            self.packList:addItem(label,entry,UIUtil.itemHint(label,meta,self.hintWidth))
            if (keepFilename and entry.source=="file" and entry.sourceId==keepFilename)
                or (not keepFilename and entry.packId==desiredId) then
                selectedIdx = idx
                desiredId = entry.packId
            end
        end

        if selectedIdx then
            self.packList.selected = selectedIdx
            self.selectedPackId = desiredId
        elseif #self.packsCache > 0 then
            self.packList.selected = 1
            self.selectedPackId = self.packsCache[1].packId
        else
            self.selectedPackId = nil
        end

        self:refreshSelectedPackDetails()
    end

    function PackManagerWindow:refreshSelectedPackDetails()
        self.regionList:clear()
        self.togglePackBtn:setVisible(not self.toolMode and (not self.singleColumn or self.detailsPage==true))
        self.deletePackBtn:setVisible(not self.toolMode and (not self.singleColumn or self.detailsPage==true))
        self.missingArea = nil
        self.missingOffset = 0
        self.selectedMissingIds = {}
        self.selectedMissingMods = {}
        self.selectedWorkshopUrl = nil
        if self.historyDupBtn then self.historyDupBtn:setVisible(false) end
        if self.historyDupListBtn then self.historyDupListBtn:setVisible(false) end

        local entry = self:getSelectedPackEntry()
        if not entry then
            if self.togglePackBtn.setEnable then self.togglePackBtn:setEnable(false) end
            if self.deletePackBtn.setEnable then self.deletePackBtn:setEnable(false) end
            if self.copyWorkshopBtn.setVisible then self.copyWorkshopBtn:setVisible(false) end
            return
        end

        if self.togglePackBtn.setEnable then self.togglePackBtn:setEnable(true) end
        local enabled = PackManager.isPackEnabled(entry.packId)
        self.togglePackBtn:setTitle(enabled and tr("UI_CML_Btn_DisablePack") or tr("UI_CML_Btn_EnablePack"))

        local canDelete = (entry.source == "file") and (not PackManager.isPackEditing(entry.packId))
        if self.deletePackBtn.setEnable then self.deletePackBtn:setEnable(canDelete) end
        if self.confirmDeletePackId == entry.packId then
            self.deletePackBtn:setTitle(tr("UI_CML_Btn_ConfirmDelete"))
        else
            self.deletePackBtn:setTitle(tr("UI_CML_Btn_DeletePack"))
        end

        -- Populate regions
        for _, reg in ipairs(entry.pack.regions or {}) do
            local rName = PackManagerUI.resolveLocalizedName(reg.name)
            local detail=reg.id.."  /  "..tostring(reg.symbolCount).." "..tr("UI_CML_Unit_Symbols")
            if reg.canvasCount then detail=detail.." / "..tr("UI_CML_Guide_Count",reg.canvasCount) end
            if reg.scope.type=="mod" then detail=detail.." / "..table.concat(reg.scope.modIds,", ") end
            if not enabled and PackManager.isRegionEnabled(entry.packId,reg.id) then
                detail=detail.."  /  "..tr("UI_CML_WaitHint")
            end
            self.regionList:addItem(rName, {
                packId = entry.packId,
                region = reg,
            },UIUtil.itemHint(rName,detail,self.hintWidth))
        end

        -- Resolve missing icons (from Engine or direct MapSymbolDefinitions scan for disabled packs)
        local missingIds = self.missingByPack and self.missingByPack[entry.packId] or nil
        if not missingIds then
            local mSet = {}
            missingIds = {}
            for _, reg in ipairs(entry.pack.regions or {}) do
                for _, sym in ipairs(reg.symbols or {}) do
                    if sym.kind == "texture" and not Engine.isTextureSymbolDefined(sym.symbolId) and not mSet[sym.symbolId] then
                        mSet[sym.symbolId] = true
                        missingIds[#missingIds + 1] = sym.symbolId
                    end
                end
            end
            table.sort(missingIds)
        end

        if entry.pack.guide then
            local seen,combined={},{}
            for _,id in ipairs(missingIds) do seen[id]=true;combined[#combined+1]=id end
            for _,item in ipairs(entry.pack.guide.doc.items) do
                if item.kind=="icon" and not seen[item.symbolId] and not Engine.isTextureSymbolDefined(item.symbolId) then
                    seen[item.symbolId]=true;combined[#combined+1]=item.symbolId
                end
            end
            table.sort(combined);missingIds=combined
        end
        self.selectedMissingIds = missingIds
        self.selectedMissingMods = PackManager.resolveMissingIconMods(entry.pack, missingIds)
        for _, modInfo in ipairs(self.selectedMissingMods) do
            if modInfo.url and modInfo.url ~= "" then
                self.selectedWorkshopUrl = modInfo.url
                break
            end
        end
        if self.copyWorkshopBtn.setVisible then
            self.copyWorkshopBtn:setVisible(not self.toolMode and self.selectedWorkshopUrl ~= nil and (not self.singleColumn or self.detailsPage==true))
        end
        local showHist = not self.toolMode and not entry.pack.guide and (not self.singleColumn or self.detailsPage==true)
        if self.historyDupBtn and self.historyDupBtn.setVisible then self.historyDupBtn:setVisible(showHist) end
        if self.historyDupListBtn and self.historyDupListBtn.setVisible then self.historyDupListBtn:setVisible(showHist) end
        self:syncHistoricalDuplicateButtons()
    end

    function PackManagerWindow:historicalDuplicateStats()
        local boot=CML.PacksBootstrap
        if boot and type(boot.getHistoricalDuplicateStats)=="function" and self.selectedPackId then
            return boot.getHistoricalDuplicateStats(self.worldMap,self.selectedPackId)
        end
        return 0,{}
    end

    function PackManagerWindow:syncHistoricalDuplicateButtons()
        if not self.historyDupBtn or not self.historyDupListBtn or not self.selectedPackId then return end
        local count=self:historicalDuplicateStats()
        local hidden=PackManager.isHistoricalDuplicateHidden(self.selectedPackId)
        local fontS = UIFont and UIFont.Small
        local hideFull = tr(hidden and "UI_CML_History_Unhide" or "UI_CML_History_Hide")
        local showFull = tr("UI_CML_History_Show",count)
        local hideShown = truncateText(fontS, hideFull, math.max(24, (self.historyDupBtn.width or 80) - 12))
        local showShown = truncateText(fontS, showFull, math.max(24, (self.historyDupListBtn.width or 80) - 12))
        self.historyDupBtn:setTitle(hideShown)
        self.historyDupBtn.tooltip = hideShown ~= hideFull and hideFull or nil
        self.historyDupListBtn:setTitle(showShown)
        self.historyDupListBtn.tooltip = showShown ~= showFull and showFull or nil
        self.historyDupBtn:setEnable(true)
        self.historyDupListBtn:setEnable(count>0)
        Controls.setSelected(self.historyDupBtn, hidden == true)
    end

    function PackManagerWindow:onToggleHistoricalDuplicates()
        if self:isBlockedByModal() then return end
        local id=self.selectedPackId
        if not id then return end
        local nextVal=not PackManager.isHistoricalDuplicateHidden(id)
        local ok,err=PackManager.setHistoricalDuplicateHidden(id,nextVal)
        if not ok then return self:setStatus(tostring(err),true) end
        Engine.sync(self.worldMap)
        self:refreshData(id)
        self:setStatus(tr(nextVal and "UI_CML_History_Enabled" or "UI_CML_History_Disabled"),false)
    end

    function PackManagerWindow:onShowHistoricalDuplicates()
        if self:isBlockedByModal() then return end
        local count,list=self:historicalDuplicateStats()
        if count==0 then return self:setStatus(tr("UI_CML_History_None"),false) end
        if self.historyPopup and self.historyPopup.closePanel then self.historyPopup:closePanel() end
        local host=self.worldMap or self
        local hostW=(host.width or self.width or 900)
        local hostH=(host.height or self.height or 600)
        local pw=math.min(620,math.max(400,hostW-32))
        local ph=math.min(280,math.max(220,hostH-64))
        local p=ISPanel:new(math.floor((hostW-pw)/2),math.floor((hostH-ph)/2),pw,ph)
        p.background=false;p.border=false
        p.parentWindow=self;p.host=host
        function p:onMouseDown() return true end
        function p:onMouseUp() return true end
        function p:closePanel()
            if self.parentWindow.historyPopup==self then self.parentWindow.historyPopup=nil end
            Frame.dispose(self,"close")
            if self.setVisible then self:setVisible(false) end
            if self.removeFromUIManager then self:removeFromUIManager()
            elseif self.host and self.host.removeChild then self.host:removeChild(self) end
        end
        function p:render()
            local c=Theme.current().colors
            local body=self._cmlFrame and self._cmlFrame.layout and self._cmlFrame.layout.body or {x=16,y=38,w=self.width-32,h=self.height-96}
            local y=body.y+4
            for i=1,math.min(5,#list) do
                local e=list[i]
                local state=tr(e.diverged and "UI_CML_History_Diverged" or "UI_CML_History_Matched")
                local name=tostring(e.text or e.symbolId or e.kind or "symbol")
                local fields=(e.changedFields and #e.changedFields>0) and (" ["..table.concat(e.changedFields,",").."]") or ""
                local line=name.." / "..state..fields.." @ "..string.format("%.2f, %.2f",e.x or 0,e.y or 0)
                local shown=UIUtil and UIUtil.truncateText and UIUtil.truncateText(UIFont.Small,line,math.max(80,body.w-8)) or line
                self:drawText(shown,body.x+2,y,c.fgPrimary.r,c.fgPrimary.g,c.fgPrimary.b,1,UIFont.Small)
                y=y+22
            end
        end
        if type(p.addToUIManager)=="function" then
            showMapWindow(p)
        else
            p:initialise()
            if host and host.addChild then host:addChild(p) end
            if p.bringToTop then p:bringToTop() end
        end
        p.actions={}
        local function add(key,role,fn)
            local title=tr(key)
            local b=ISButton:new(0,0,120,30,title,p,function() fn(self);p:closePanel() end)
            b:initialise();p:addChild(b);UIUtil.paint(b,role)
            p.actions[#p.actions+1]={title=title,button=b}
            return b
        end
        local entry=self:getSelectedPackEntry()
        local adoptBtn=add("UI_CML_History_Adopt","primary",function(w) w:onAdoptHistoricalDivergence() end)
        if not entry or entry.source~="file" or (entry.pack and entry.pack.guide) then
            if adoptBtn.setEnable then adoptBtn:setEnable(false) end
        end
        add("UI_CML_History_Collect","light",function(w) w:onCollectHistoricalDuplicates() end)
        add("UI_CML_History_Restore","flat",function(w) w:onRestoreMigrationBackup() end)
        add("UI_CML_CanvasProps_Cancel","flat",function() end)
        self.historyPopup=p
        Frame.attachPopup(p,{session=host,key="historyDuplicates",space="screen",drag=true,actions=p.actions,
            getTitle=function() return tr("UI_CML_History_Show",count) end,
            onLayout=function(selfPanel,l)
                for i,r in ipairs(l.actionRects or {}) do
                    local b=selfPanel.actions[i] and selfPanel.actions[i].button
                    if b then b:setX(r.x);b:setY(r.y);if b.setWidth then b:setWidth(r.w) else b.width=r.w end;if b.setHeight then b:setHeight(r.h) else b.height=r.h end end
                end
            end,
            onClose=function() p:closePanel() end})
    end

    function PackManagerWindow:onCollectHistoricalDuplicates()
        local count,list=self:historicalDuplicateStats();if count==0 then return false end
        local refs={};for _,e in ipairs(list) do refs[#refs+1]={sym=e.sym,index=e.index,id=e.id} end
        local api=Engine._resolveMapSymbolsAPI(self.worldMap)
        local ok,err=Migration.archiveAndClean(self.worldMap,api,refs,{targetKind="pack",targetId=self.selectedPackId})
        self:setStatus(ok and tr("UI_CML_History_Collect") or tostring(err),not ok)
        if ok then Engine.sync(self.worldMap);self:refreshData(self.selectedPackId) end
        return ok
    end

    function PackManagerWindow:onRestoreMigrationBackup()
        local list=Migration.listBackups(nil,{targetKind="pack",targetId=self.selectedPackId})
        if #list==0 then self:setStatus(tr("UI_CML_History_Restore"),true);return false end
        local api=Engine._resolveMapSymbolsAPI(self.worldMap)
        local ok,err=Migration.restoreBackup(self.worldMap,api,list[#list])
        self:setStatus(ok and tr("UI_CML_History_Restore") or tostring(err),not ok)
        if ok then Engine.sync(self.worldMap);self:refreshData(self.selectedPackId) end
        return ok
    end

    function PackManagerWindow:onAdoptHistoricalDivergence()
        local count,list=self:historicalDuplicateStats();local entry=self:getSelectedPackEntry()
        if count==0 or not entry or entry.source~="file" or not entry.rawText then return false end
        if entry.pack and entry.pack.guide then return false end
        local dto=Json.decode(entry.rawText);if type(dto)~="table" or type(dto.regions)~="table" then return false end
        local changed=false
        for _,e in ipairs(list) do
            if e.diverged and e.packSpec then
                for _,reg in ipairs(dto.regions) do
                    if not e.packRegionId or reg.id==e.packRegionId then
                        for _,sym in ipairs(reg.symbols or {}) do
                            local exactId=e.packSymbolId~=nil and sym.id==e.packSymbolId
                            local nearSame=(sym.kind==e.kind)
                                and ((sym.kind=="text" and sym.text==e.text) or (sym.kind=="texture" and sym.symbolId==e.symbolId))
                                and type(sym.x)=="number" and type(sym.y)=="number"
                                and math.max(math.abs(sym.x-(e.packSpec.x or e.x or 0)),math.abs(sym.y-(e.packSpec.y or e.y or 0)))<=2
                            if exactId or nearSame then
                                local s=e.sym
                                local api=Engine._resolveMapSymbolsAPI(self.worldMap)
                                local snap=api and s and PackExporter.extractSymbolSnapshot(api,s,e.index or 0,{includeShared=false}) or nil
                                if snap then
                                    sym.x=snap.x;sym.y=snap.y;sym.scale=snap.scale;sym.rotation=snap.rotation
                                    sym.anchorX=snap.anchorX;sym.anchorY=snap.anchorY
                                    sym.r=snap.r;sym.g=snap.g;sym.b=snap.b;sym.a=snap.a
                                    sym.matchPerspective=snap.matchPerspective==true
                                else
                                    local function read(name,default)
                                        local fn=s and s[name];if type(fn)~="function" then return default end
                                        local ok,v=pcall(fn,s)
                                        if ok then return v end
                                        return default
                                    end
                                    sym.x=read("getWorldX",sym.x);sym.y=read("getWorldY",sym.y);sym.scale=read("getScale",sym.scale);sym.rotation=read("getRotation",sym.rotation)
                                    sym.anchorX=read("getAnchorX",sym.anchorX);sym.anchorY=read("getAnchorY",sym.anchorY)
                                    sym.r=read("getRed",sym.r);sym.g=read("getGreen",sym.g);sym.b=read("getBlue",sym.b);sym.a=read("getAlpha",sym.a)
                                    local mp=read("isMatchPerspective",nil)
                                    if mp==nil then mp=read("getMatchPerspective",nil) end
                                    if type(mp)=="boolean" then sym.matchPerspective=mp end
                                end
                                changed=true
                                break
                            end
                        end
                    end
                end
            end
        end
        if not changed then return false end
        local raw=Json.encode(dto)
        if not raw then return false end
        local ok,err=PackManager.importFromJson(raw,{allowOverwrite=true,expectedFilename=entry.sourceId,expectedOriginalRaw=entry.rawText})
        if not ok then self:setStatus(tostring(err),true);return false end
        return self:onCollectHistoricalDuplicates()
    end

    function PackManagerWindow:drawPackListItem(listSelf, y, item, alt)
        local entry = item.item
        local h = listSelf.itemheight
        local fontS = UIFont and UIFont.Small
        local fontH = self.layoutFontH or getFontHeight(fontS)
        local listW = listSelf:getWidth()
        local pal=Theme.current().colors
        Cards.background(listSelf,item,y,h,true,alt)
        local enabled = PackManager.isPackEnabled(entry.packId)
        local badge = enabled and self.badges.on or self.badges.off
        local ink=enabled and pal.success or pal.fgSecondary
        local textX = self.packBadgeColW or 54
        local line1Y = y + 5
        local line2Y = y + 5 + fontH + 3
        local maxTextW = listW - textX - 20

        listSelf:drawText(badge,6,line1Y,ink.r,ink.g,ink.b,1,fontS)

        local title = truncateText(fontS, PackManagerUI.resolveLocalizedName(entry.pack.name), maxTextW)
        listSelf:drawText(title,textX,line1Y,pal.fgPrimary.r,pal.fgPrimary.g,pal.fgPrimary.b,1,fontS)

        local srcTag = (entry.source == "file") and tr("UI_CML_Tag_File") or tr("UI_CML_Tag_API")
        local status=PackManager.getEditingLockStatus(false)
        local state="locked"
        if status=="io_error" or status=="corrupted" then state="lockUnknown"
        elseif PackManager.isPackEditing(entry.packId) then
            local lock=PackManager.getCurrentEditingLockSummary()
            state=lock and lock.packId==entry.packId and "editing" or "reserved"
        end
        local subLine = srcTag .. " | " .. tr("UI_CML_Manage_"..state) .. " | " .. tostring(entry.pack.symbolCount) .. " " .. tr("UI_CML_Unit_Symbols")
        if entry.pack.guide then
            subLine=tr("UI_CML_Guide_Tag").." | "..tr("UI_CML_Guide_Count",entry.pack.canvasCount).." | "..subLine
        end
        local hasMiss = self.missingByPack and self.missingByPack[entry.packId] and #self.missingByPack[entry.packId] > 0
        if hasMiss then subLine = "[!] " .. subLine end
        subLine = truncateText(fontS, subLine, listW-28)
        local secondary=(hasMiss or state~="locked") and pal.warning or pal.fgSecondary
        listSelf:drawText(subLine,8,line2Y,secondary.r,secondary.g,secondary.b,1,fontS)
        return y + h
    end

    function PackManagerWindow:drawRegionListItem(listSelf, y, item, alt)
        local data = item.item
        local reg = data.region
        local h = listSelf.itemheight
        local fontS = UIFont and UIFont.Small
        local fontH = self.layoutFontH or getFontHeight(fontS)
        local listW = listSelf:getWidth()
        local textY = y + math.max(2, math.floor((h - fontH) / 2))
        Cards.background(listSelf,item,y,h,not self.toolMode,alt)
        local pal=Theme.current().colors
        local fg=pal.fgPrimary

        if self.toolMode then
            local picked = self:pickIndex(data.packId, reg.id)
            local txt = (picked and "[x] " or "[ ] ") .. PackManagerUI.resolveLocalizedName(reg.name)
                .. " (" .. reg.id .. ", " .. reg.symbolCount .. ")"
            local ink=picked and pal.success or fg
            listSelf:drawText(truncateText(fontS,txt,listW-30),8,textY,ink.r,ink.g,ink.b,1,fontS)
            return y + h
        end
        local pOn = PackManager.isPackEnabled(data.packId)
        local rOn = PackManager.isRegionEnabled(data.packId, reg.id)
        local isEditing = PackManager.isRegionEditing(data.packId, reg.id)
        local active = pOn and rOn
        local badge = isEditing and self.badges.edit or (rOn and (pOn and self.badges.on or self.badges.wait) or self.badges.off)
        local ink=isEditing and pal.warning or (active and pal.success or (rOn and pal.warning or pal.fgSecondary))
        local textX = self.regionBadgeColW or 58
        local badgeY=self.stackedRegions and y+fontH+5 or textY
        listSelf:drawText(badge,8,badgeY,ink.r,ink.g,ink.b,1,fontS)

        local hasJump = (reg.scope and reg.scope.center ~= nil)
        local jumpW = self.regionJumpBtnW or 58
        local editW = self.regionEditBtnW or 58
        local btnGap = 6
        local rightPad = 18
        local rightReserve = rightPad + editW + 10 + (hasJump and (jumpW + btnGap) or 0)
        local maxNameW = listW - textX - rightReserve

        local rName = PackManagerUI.resolveLocalizedName(reg.name)
        local kind=reg.scope and reg.scope.type
        local scopeTag = kind=="global" and tr("UI_CML_Export_ScopeGlobal")
            or (kind=="mod" and tr("UI_CML_Tag_Mod") or tr("UI_CML_Tag_Vanilla"))
        local detail=tostring(reg.symbolCount)..", "..scopeTag
        if reg.canvasCount then detail=detail.." / "..tr("UI_CML_Guide_Count",reg.canvasCount) end
        if self.stackedRegions then
            listSelf:drawText(truncateText(fontS,rName,listW-rightReserve-8),8,y+3,fg.r,fg.g,fg.b,1,fontS)
            listSelf:drawText(truncateText(fontS,detail,maxNameW),textX,badgeY,pal.fgSecondary.r,pal.fgSecondary.g,pal.fgSecondary.b,1,fontS)
        else
            local fullRowText=truncateText(fontS,rName.." ("..detail..")",maxNameW)
            listSelf:drawText(fullRowText,textX,textY,fg.r,fg.g,fg.b,1,fontS)
        end

        local jx = listW - jumpW - rightPad
        local ex = hasJump and (jx - btnGap - editW) or (listW - editW - rightPad)

        -- Inline Edit / Unlock button per region row (P3.5b)
        local editTxt = isEditing and tr("UI_CML_Btn_Editing") or tr("UI_CML_Btn_EditRegion")
        if reg.canvasCount then editTxt=truncateText(fontS,tr(reg.canvasCount>0 and "UI_CML_Guide_Copy" or "UI_CML_Guide_View"),editW-8) end
        local eTxtW = measureTextWidth(fontS, editTxt)
        local eTxtX = ex + math.max(4, math.floor((editW - eTxtW) / 2))
        local editInk=Desk.surface(listSelf,ex,y+4,editW,h-8,"flat",isEditing,false)
        listSelf:drawText(editTxt,eTxtX,textY,editInk.r,editInk.g,editInk.b,1,fontS)

        if hasJump then
            local jumpTxt = tr("UI_CML_Btn_Jump")
            local jTxtW = measureTextWidth(fontS, jumpTxt)
            local jTxtX = jx + math.max(4, math.floor((jumpW - jTxtW) / 2))
            local jumpInk=Desk.surface(listSelf,jx,y+4,jumpW,h-8,"primary",false,false)
            listSelf:drawText(jumpTxt,jTxtX,textY,jumpInk.r,jumpInk.g,jumpInk.b,1,fontS)
        end
        return y + h
    end

    function PackManagerWindow:isBlockedByModal()
        return (self.worldMap and self.worldMap._cmlDesk~=nil) or (self.previewModal ~= nil and self.previewModal:isVisible())
            or (self.historyPopup ~= nil and self.historyPopup:isVisible())
    end

    function PackManagerWindow:onSelectPack(entry)
        if self:isBlockedByModal() or not entry then
            return
        end
        self.selectedPackId = entry.packId
        if self.confirmDeletePackId then self:setStatus("",false) end
        self.confirmDeletePackId = nil
        self:refreshSelectedPackDetails()
        self:showPage(true)
    end

    function PackManagerWindow:onToggleSelectedPack()
        if self:isBlockedByModal() then
            return
        end
        local entry = self:getSelectedPackEntry()
        if not entry then
            return
        end
        local nextVal = not PackManager.isPackEnabled(entry.packId)
        local ok, err = PackManager.setPackEnabled(entry.packId, nextVal)
        if ok then
            local synced=Engine.sync(self.worldMap)
            self:refreshData(entry.packId)
            if not synced then return self:setStatus(tr("UI_CML_RefreshFailed"),true) end
            self:setStatus(nextVal and tr("UI_CML_Status_PackEnabled") or tr("UI_CML_Status_PackDisabled"), false)
        else
            self:setStatus(tostring(err), true)
        end
    end

    function PackManagerWindow:onClickRegionRow(data)
        if self:isBlockedByModal() or not data or not data.region then
            return
        end
        if self.toolMode then self:pickRegion(data); return end
        local reg = data.region
        local listW = self.regionList:getWidth()
        local mx = self.regionList.getMouseX and self.regionList:getMouseX() or 0
        local hasJump = (reg.scope and reg.scope.center ~= nil)
        local jumpW = self.regionJumpBtnW or 58
        local editW = self.regionEditBtnW or 58
        local rightPad = 18
        local btnGap = 6
        local jx = listW - jumpW - rightPad
        local ex = hasJump and (jx - btnGap - editW) or (listW - editW - rightPad)

        if mx>=listW-rightPad or mx<0 then return end
        if hasJump and mx>=jx then
            self:jumpToWorldPos(reg.scope.center.x, reg.scope.center.y)
            return
        end

        if mx>=ex and mx<ex+editW then
            if PackManager.isRegionEditing(data.packId, reg.id) then
                if reg.scope and reg.scope.center then
                    self:jumpToWorldPos(reg.scope.center.x, reg.scope.center.y)
                end
                if CML.PackEditor then
                    CML.PackEditor.syncBanner(self.worldMap)
                end
                self:close()
                return
            end
            if PackDraft and type(PackDraft.begin) == "function" then
                local ok, err = PackDraft.begin(self.worldMap, data.packId, reg.id)
                if ok then
                    self:close()
                else
                    self:setStatus(tostring(err), true)
                end
            end
            return
        end

        if mx>=ex-4 then return end
        if PackManager.isRegionEditing(data.packId, reg.id) then
            self:setStatus(tr("UI_CML_Edit_StatusRowLocked"), false)
            return
        end

        local curOn = PackManager.isRegionEnabled(data.packId, reg.id)
        local nextOn = not curOn
        local ok, err
        if nextOn and not PackManager.isPackEnabled(data.packId) then
            -- I2: Single atomic state write enabling BOTH pack and region together
            ok, err = PackManager.setPackAndRegionEnabled(data.packId, true, reg.id, true)
        else
            ok, err = PackManager.setRegionEnabled(data.packId, reg.id, nextOn)
        end
        if ok then
            local synced=Engine.sync(self.worldMap)
            self:refreshData(data.packId)
            self:setStatus(synced and "" or tr("UI_CML_RefreshFailed"),not synced)
        else
            self:setStatus(tostring(err), true)
        end
    end

    function PackManagerWindow:jumpToWorldPos(wx, wy)
        if not self.worldMap or not self.worldMap.mapAPI then
            return false
        end
        local mapAPI = self.worldMap.mapAPI
        if type(mapAPI.transitionTo) == "function" then
            local ok = pcall(function() mapAPI:transitionTo(wx, wy, 13.5) end)
            if ok then
                self:setStatus(tr("UI_CML_Status_Jumped"), false)
                return true
            end
        end
        return false
    end

    function PackManagerWindow:onReloadPacks()
        if self:isBlockedByModal() then
            return
        end
        local _, reloadOk, reloadErr = Engine.reloadAll(self.worldMap)
        self:refreshData(self.selectedPackId)
        if reloadOk then
            self:setStatus(tr("UI_CML_Status_ReloadOk", #self.packsCache), false)
        else
            self:setStatus(tr("UI_CML_Status_ReloadWarn", tostring(reloadErr)), true)
        end
    end

    local function message(reason)
        if type(reason) == "string" and reason:sub(1,7) == "UI_CML_" then return tr(reason) end
        return tostring(reason or "")
    end

    local function boxValue(box)
        if not box then return "" end
        local value = box.getInternalText and box:getInternalText() or box:getText()
        return (tostring(value or ""):gsub("^%s+",""):gsub("%s+$",""))
    end

    local function toolState(w)
        local id,name=boxValue(w.outputId),boxValue(w.outputName)
        local parts={#id..":"..id,#name..":"..name}
        for _,pick in ipairs(w.picks or {}) do
            parts[#parts+1]=pick.entry.packId..":"..pick.regionId
        end
        return table.concat(parts,"|")
    end

    function PackManagerWindow:mayLeaveTools()
        if not self.toolMode then return true end
        local state=toolState(self)
        if state~=self.toolBaseline and state~=self.toolDiscard then
            self.toolDiscard=state
            self:setStatus(tr("UI_CML_Draft_DiscardConfirm"),true)
            if self.isCollapsed then self.title=self.statusMsg end
            return false
        end
        self.toolDiscard=nil
        return true
    end

    function PackManagerWindow:blurTools()
        for _, box in ipairs(self.toolFields or {}) do
            if box.unfocus then box:unfocus() end
        end
    end

    function PackManagerWindow:setToolMode(value)
        if self:isBlockedByModal() then return end
        self:blurTools()
        self.toolMode = value
        if not value then self.title=tr("UI_CML_Packs_Title") end
        self.confirmDeletePackId = nil
        self.picks = {}
        for _, button in ipairs(self.normalButtons) do button:setVisible(not value) end
        for _, button in ipairs(self.toolButtons) do button:setVisible(value) end
        for _, box in ipairs(self.toolFields) do box:setVisible(value) end
        if value then
            local starter = self.selectedPackId or "map"
            local root = starter:sub(1,50) .. "_copy"
            local id, n = root, 1
            while PackManager.getPack(id) do n = n + 1; id = root .. "_" .. n end
            if self.outputId then self.outputId:setText(id) end
            if self.outputName then self.outputName:setText("") end
        end
        self.toolBaseline,self.toolDiscard=value and toolState(self) or nil,nil
        self:refreshSelectedPackDetails()
        self:showPage(value==true)
        self:setStatus(value and tr("UI_CML_ToolsHint") or "", false)
    end

    function PackManagerWindow:pickIndex(packId,regionId)
        for i,row in ipairs(self.picks or {}) do
            if row.entry.packId == packId and row.regionId == regionId then return i end
        end
    end

    function PackManagerWindow:pickRegion(data)
        local entry = self:getSelectedPackEntry()
        if not entry or data.packId ~= entry.packId then return end
        local i = self:pickIndex(data.packId,data.region.id)
        if i then
            table.remove(self.picks,i)
        else
            self.picks[#self.picks+1] = {entry=entry,regionId=data.region.id}
        end
        self:setStatus(tr("UI_CML_ToolsPicked",#self.picks),false)
    end

    function PackManagerWindow:runTool(action)
        if not self.toolMode or self:isBlockedByModal() then return end
        self:blurTools()
        if action == "Guide" then Desk.guide(self); return end
        if action == "Overlap" then
            local ok,err=Desk.overlap(self)
            if not ok then self:setStatus(message(err),true) end
            return
        end
        if action == "Back" then
            if self:mayLeaveTools() then self:setToolMode(false) end
            return
        end
        local preview, why
        local entry = self:getSelectedPackEntry()
        if type(action) == "number" then
            preview,why = Tools.restore(entry,action)
        elseif action == "Manage" then
            local ok,err=Desk.manage(self,entry)
            if not ok then self:setStatus(message(err),true) end
            return
        elseif action == "Compose" then
            local id = boxValue(self.outputId)
            local name = boxValue(self.outputName)
            if id == "" then return self:setStatus(tr("UI_CML_ToolsNeedId"),true) end
            preview,why = Tools.compose(self.picks,id,name ~= "" and name or id)
        else
            if #self.picks ~= 1 or self.picks[1].entry ~= entry then
                return self:setStatus(tr("UI_CML_ToolsSingle"),true)
            end
            if action=="Style" then
                local ok,err=StyleEditor.open(self,self.picks[1])
                if not ok then self:setStatus(message(err),true) end
                return
            end
            local name
            if action == "Rename" then
                name = boxValue(self.outputName)
                if name == "" then return self:setStatus(tr("UI_CML_ToolsNeedName"),true) end
            elseif action ~= "Remove" then return end
            preview,why = Tools.editRegion(self.picks[1],name,isChineseLocale())
        end
        if not preview then return self:setStatus(message(why),true) end
        self:previewImport(preview.raw,preview)
    end

    function PackManagerWindow:openPersonal(raw)
        local map=self.worldMap
        if not map or not CML.openCanvasShare then return self:setStatus(tr("UI_CML_Canvas_Unavailable"),true) end
        self:close()
        local ok,why=CML.openCanvasShare(map,{import=true,importText=raw,personal=true})
        if not ok then
            local win=PackManagerUI.open(map)
            if win then win:setStatus(tr(why or "UI_CML_Canvas_Unavailable"),true) end
        end
    end

    function PackManagerWindow:onImportClipboard()
        if self:isBlockedByModal() then return end
        local input,why=GuideImport.preview(safeReadClipboard())
        if not input then return self:setStatus(tr(why),true) end
        if input.kind=="canvas" then return self:openPersonal(input.original) end
        if not input.preview then return self:setStatus(tr(input.error),true) end
        self:previewImport(input.raw,input.preview)
    end

    PackManagerWindow.previewImport = previewImport

    local deleteMessages = {
        UI_CML_DeleteChanged=true, UI_CML_DeleteFallback=true, UI_CML_DeleteUnverified=true,
        UI_CML_DeleteState=true, UI_CML_DeleteCheck=true, UI_CML_DeleteFailed=true,
    }
    function PackManagerWindow:onDeleteSelectedPack()
        if self:isBlockedByModal() then
            return
        end
        local entry = self:getSelectedPackEntry()
        if not entry or entry.source ~= "file" then
            return
        end
        if self.confirmDeletePackId ~= entry.packId then
            self.confirmDeletePackId = entry.packId
            self.deletePackBtn:setTitle(tr("UI_CML_Btn_ConfirmDelete"))
            self:setStatus(tr("UI_CML_Status_ConfirmDeleteHint").."  "..entry.sourceId, true)
            return
        end
        local ok, err, changed = PackManager.deleteFilePack(entry.packId,entry)
        self.confirmDeletePackId = nil
        -- A failed verification may still leave different files or switches on disk.
        local synced = (ok or changed == true) and Engine.sync(self.worldMap)
        if ok then
            self:refreshData(nil)
            self:setStatus(tr(synced and "UI_CML_Status_Deleted" or "UI_CML_RefreshFailed"),not synced)
        else
            -- A legacy file can have a different ID. Show the revealed
            -- file rather than silently switching to the first pack.
            self:refreshData(entry.packId,err=="UI_CML_DeleteFallback" and entry.sourceId or nil)
            self:setStatus(tr(deleteMessages[err] and err or "UI_CML_DeleteFailed"), true)
        end
    end

    function PackManagerWindow:onCopySelectedWorkshop()
        if self:isBlockedByModal() then
            return
        end
        local ok=self.selectedWorkshopUrl and safeCopyClipboard(self.selectedWorkshopUrl)
        self:setStatus(tr(ok and "UI_CML_Status_CopiedUrl" or "UI_CML_Export_ClipboardFail"),not ok)
    end

    function PackManagerWindow:onStartExportArea()
        if self:isBlockedByModal() then
            return
        end
        if CML.PackEditor and CML.PackEditor.isEditing() then
            self:setStatus(tr("UI_CML_Edit_ErrAlreadyEditing"), true)
            return
        end
        if type(CML.startAreaExport) == "function" then
            CML.startAreaExport(self.worldMap)
        end
    end

    function PackManagerWindow:onStartExportFullMap()
        if self:isBlockedByModal() then
            return
        end
        if CML.PackEditor and CML.PackEditor.isEditing() then
            self:setStatus(tr("UI_CML_Edit_ErrAlreadyEditing"), true)
            return
        end
        if type(CML.openFullMapExport) == "function" then
            CML.openFullMapExport(self.worldMap)
        end
    end

    PackManagerWindow.onMouseDown = PackManagerUI.missingModsMouseDown
    PackManagerWindow.onMouseWheel = PackManagerUI.missingModsMouseWheel

    function PackManagerWindow:render()
        self.missingArea = nil
        ISCollapsableWindow.render(self)
        if self.isCollapsed then return end

        local entry = self:getSelectedPackEntry()
        local pad = self.layoutPad or 14
        local fontS = UIFont and UIFont.Small
        local fontM = UIFont and UIFont.Medium
        local fontH = self.layoutFontH or getFontHeight(fontS)
        local rx, ry, rw = self.rightX, self.rightY, self.rightW
        local lh = fontH + 4

        if not self.singleColumn or self.detailsPage then
            local pal=Theme.current().colors
            local fg,muted=pal.fgPrimary,pal.fgSecondary
            if self.toolMode then
                self:drawText(truncateText(fontM,tr("UI_CML_ToolsPicked",#self.picks),rw),rx,ry,fg.r,fg.g,fg.b,1,fontM)
                self:drawText(tr("UI_CML_ToolsId"),rx,self.metaLineY,muted.r,muted.g,muted.b,1,fontS)
                self:drawText(tr("UI_CML_ToolsName"),rx+math.floor(rw/2)+4,self.metaLineY,muted.r,muted.g,muted.b,1,fontS)
            elseif entry then
                local titleW = self.headerTitleMaxW or rw
                local title = truncateText(fontM, PackManagerUI.resolveLocalizedName(entry.pack.name), titleW)
                self:drawText(title, rx, ry, fg.r,fg.g,fg.b,1,fontM)
                local authorStr = (entry.pack.author and entry.pack.author ~= "") and entry.pack.author or "-"
                local meta = truncateText(fontS, tr("UI_CML_Manager_Meta",entry.packId,tostring(entry.pack.version),authorStr), titleW)
                self:drawText(meta, rx, self.metaLineY or (ry + 24), muted.r,muted.g,muted.b,1,fontS)
            else
                local hintLines = wrapTextLines(fontS, tr("UI_CML_Packs_EmptyHint"), rw, 3)
                local hy = ry + 6
                for i = 1, #hintLines do
                    self:drawText(hintLines[i], rx,hy,muted.r,muted.g,muted.b,1,fontS)
                    hy = hy + lh
                end
            end

            -- Missing icons panel
            local my = self.missingBoxY
            local mh = self.missingBoxH
            Assets.drawNinePatch(self,"media/ui/cml/widgets/btn_round_b42_9patch.png",rx,my,rw,mh,pal.content1)

            local boxInnerW = math.max(80, rw - 16)
            if self.toolMode then
                local lines = wrapTextLines(fontS,tr("UI_CML_ToolsHelp"),boxInnerW,3)
                for i, line in ipairs(lines) do
                    if i*lh <= mh then self:drawText(line,rx+8,my+3+(i-1)*lh,muted.r,muted.g,muted.b,1,fontS) end
                end
            elseif self.selectedMissingIds and #self.selectedMissingIds > 0 then
                PackManagerUI.drawMissingMods(self, self.selectedMissingMods or {}, #self.selectedMissingIds,
                    rx + 8, my + 6, boxInnerW, my + mh - 4, fontS, fontH, lh)
            elseif entry then
                local okMsg = truncateText(fontS, tr("UI_CML_MissingIcons_None"), boxInnerW)
                self:drawText(okMsg, rx + 8, my + 8, pal.success.r,pal.success.g,pal.success.b,1,fontS)
            end

        end

        -- Footer status & diagnostics
        local fy = self.height - fontH - 12
        local diagCount = self.diagnosticsCache and #self.diagnosticsCache or 0
        local statusTxt = self.statusMsg or ""
        if statusTxt == "" and diagCount > 0 then
            statusTxt = tr("UI_CML_Status_DiagCount", diagCount, tostring(self.diagnosticsCache[1].message))
        end
        if statusTxt ~= "" then
            local ink=self.statusIsError and Theme.current().colors.danger or Theme.current().colors.success
            local sr,sg,sb=ink.r,ink.g,ink.b
            UIUtil.footer(self,statusTxt,pad,fy,self.width-pad*2,fontH+6,1,sr,sg,sb)
        end
    end

    function PackManagerWindow:requestExit()
        if self:isBlockedByModal() or (self.worldMap and self.worldMap._cmlStyle) then return end
        if self:mayLeaveTools() then self:close() end
    end

    function PackManagerWindow:close()
        if self.historyPopup and self.historyPopup.closePanel then self.historyPopup:closePanel() end
        if self.worldMap and PackDraft and PackDraft.closePreview then PackDraft.closePreview(self.worldMap) end
        Cards.dispose(self)
        if self.worldMap and self.worldMap._cmlDesk then self.worldMap._cmlDesk:close() end
        if self.previewModal and self.previewModal.returnDesk then
            self.previewModal.returnDesk:removeFromUIManager()
            self.previewModal.returnDesk=nil
        end
        if self.worldMap and self.worldMap._cmlStyle then self.worldMap._cmlStyle:close() end
        self:blurTools()
        if self.previewModal then
            self.previewModal:close()
        end
        self:setVisible(false)
        self:removeFromUIManager()
        if self.worldMap and self.worldMap._cmlPackManagerWin == self then
            self.worldMap._cmlPackManagerWin = nil
        end
    end

    function PackManagerWindow:new(x, y, width, height, worldMap)
        local o = ISCollapsableWindow.new(self, x, y, width, height)
        Controls.window(o,{key="packManager",session=worldMap,
            footerHeight=function(w) return (w.layoutFontH or getFontHeight(UIFont.Small))+20 end,
            onClose=function(w) w:requestExit() end})
        o.title = tr("UI_CML_Packs_Title")
        o.resizable = false
        o.worldMap = worldMap
        o.statusMsg = ""
        o.statusIsError = false
        o.packsCache = {}
        o.missingByPack = {}
        o.diagnosticsCache = {}
        o.backgroundColor = { r = 0.08, g = 0.09, b = 0.11, a = 0.95 }
        o.borderColor = { r = 0.45, g = 0.50, b = 0.58, a = 0.9 }
        return o
    end

    return PackManagerWindow
end

-- =========================================================================
-- 3. World Map Button & On-Map Town Quick-Toggle Pins
-- =========================================================================

function PackManagerUI.open(worldMap)
    local targetMap = worldMap or ISWorldMap_instance
    if CML.isCanvasEditing and CML.isCanvasEditing(targetMap) then return nil end
    if targetMap and (targetMap._cmlThemeGuide or targetMap._cmlAuthorStyle or targetMap._cmlStyle or targetMap._cmlDesk) then return nil end
    -- I2: Never allow opening PackManagerWindow while ExportPackWindow modal is open!
    if CML.SelectionTool and (CML.SelectionTool.isExportModalOpen(targetMap)
        or CML.SelectionTool.isEditingAreas(targetMap)) then
        return nil
    end
    if targetMap and targetMap._cmlTextDiagnostics then targetMap._cmlTextDiagnostics:close() end
    if targetMap and targetMap._cmlCoverage then targetMap._cmlCoverage:close() end
    local existing = targetMap and targetMap._cmlPackManagerWin
    if existing then
        if existing:isBlockedByModal() then
            existing.previewModal:bringToTop()
            return existing
        end
        if not existing:mayLeaveTools() then return existing end
        local visible = existing:isVisible()
        existing:close()
        if visible then return nil end
    end

    local WinCls = buildPackManagerClass()
    if not WinCls then
        return nil
    end

    local sw = (getCore and getCore():getScreenWidth()) or (targetMap and targetMap.width) or 1280
    local sh = (getCore and getCore():getScreenHeight()) or (targetMap and targetMap.height) or 720
    local fontH = getFontHeight(UIFont and UIFont.Small)
    local topNeedW = calcButtonWidth(tr("UI_CML_Btn_ReloadPacks"), 92, 20)
        + calcButtonWidth(tr("UI_CML_Btn_ImportClipboard"), 100, 20)
        + calcButtonWidth(tr("UI_CML_Btn_ExportArea"), 92, 20)
        + fullMapWidth()
        + math.max(
            calcButtonWidth(tr("UI_CML_Btn_QuickPinsOn"), 96, 20),
            calcButtonWidth(tr("UI_CML_Btn_QuickPinsOff"), 96, 20)
        )
        + calcButtonWidth(tr("UI_CML_ToolsOpen"), 60, 20)
        + calcButtonWidth(tr("UI_CML_ToolsGuide"), 60, 20)
        + calcButtonWidth(tr("UI_CML_Btn_Close"), 68, 20)
        + 88
    local w = math.min(sw - 40, math.max(940, topNeedW))
    local h = math.min(sh - 40, math.max(500, fontH * 19 + 160))
    local x = math.max(12, math.floor((sw - w) / 2))
    local y = math.max(12, math.floor((sh - h) / 2))

    local win = WinCls:new(x, y, w, h, targetMap)
    showMapWindow(win)
    if targetMap then
        targetMap._cmlPackManagerWin = win
    end
    return win
end

function PackManagerUI.closeForWorldMap(worldMap)
    if worldMap and PackDraft and PackDraft.closePreview then PackDraft.closePreview(worldMap) end
    if worldMap and worldMap._cmlDesk and not worldMap._cmlPackManagerWin then worldMap._cmlDesk:close() end
    if worldMap and worldMap._cmlPackManagerWin then
        worldMap._cmlPackManagerWin:close()
    end
end

local Menu=require("CML_MapMenu")
PackManagerUI.attachToWorldMap=Menu.attach
PackManagerUI.syncButtonPosition=Menu.sync

function Menu.blocked(ui)
    local selection=CML.SelectionTool
    return ui._cmlStyle or ui._cmlDesk or ui._cmlPackManagerWin or ui._cmlThemeGuide
        or (CML.isCanvasEditing and CML.isCanvasEditing(ui))
        or (selection and (selection.isActive(ui) or selection.isExportModalOpen(ui)))
end

function Menu.extend(ui,action,check)
    ui._cmlQuickPinRects={}
    local canExport=not (CML.PackEditor and CML.PackEditor.isEditing())
    action("Packs",function() return PackManagerUI.open(ui)~=nil end)
    if CML.openCanvas then action("Canvas",function() return CML.openCanvas(ui) end,canExport) end
    if CML.SelectionTool then
        action("Area",function() return CML.startAreaExport(ui) end,canExport)
    end
    check("Pins",PacksOptions.areQuickTogglePinsEnabled,PacksOptions.setQuickTogglePinsEnabled)
end

function PackManagerUI.isPreviewModalOpen(mapUI)
    if not mapUI or not mapUI._cmlPackManagerWin then
        return false
    end
    local pm = mapUI._cmlPackManagerWin.previewModal
    return pm ~= nil and pm:isVisible()
end

-- A hidden manager retains toolMode while its child owns input. Resolve the
-- actual owner for all three key callbacks, including third-party UI pauses.
local function keyboardOwner(ui)
    if not ui then return nil end
    local win=ui._cmlPackManagerWin
    if PackManagerUI.isPreviewModalOpen(ui) then return win.previewModal end
    local child=ui._cmlDesk or ui._cmlStyle
    if child then
        if not Visibility.editorPaused(ui,child) then return child end
    elseif win and win:isVisible() and not Visibility.paused(ui) then
        return win
    end
end

function PackManagerUI.hasOpenWindow(ui)
    if ui and ui._cmlPackGuidePreview then return true end
    return keyboardOwner(ui)~=nil
end

function PackManagerUI.consumesToolKeys(ui)
    if ui and ui._cmlPackGuidePreview then return true end
    local owner=keyboardOwner(ui)
    return owner~=nil and (owner~=ui._cmlPackManagerWin or owner.toolMode==true)
end

-- ESC priority: preview -> style editor layers -> pack manager -> world map.
function PackManagerUI.handleEscapeKey(mapUI)
    if mapUI and mapUI._cmlPackGuidePreview then
        PackDraft.closePreview(mapUI)
        return true
    end
    local owner=keyboardOwner(mapUI)
    if not owner then return false end
    if owner==mapUI._cmlDesk then owner:close(); return true end
    if not mapUI or not mapUI._cmlPackManagerWin then
        return false
    end
    local win = mapUI._cmlPackManagerWin
    if win.styleEsc then
        local last=win.styleEsc
        win.styleEsc=nil
        if getTimestampMs and getTimestampMs()-last<150 then return true end
    end
    if win.previewModal and win.previewModal:isVisible() then
        win.previewModal:close()
        return true
    end
    if mapUI._cmlStyle then
        mapUI._cmlStyle:escape()
        return true
    end
    if win:isVisible() then
        for _,field in ipairs(win.toolFields or {}) do
            if field.isFocused and field:isFocused() then field:unfocus();return true end
        end
        if win.toolBlur then
            local at=win.toolBlur
            win.toolBlur=nil
            if getTimestampMs and getTimestampMs()-at<180 then return true end
        end
        if win.confirmDeletePackId then
            win.confirmDeletePackId=nil
            win:refreshSelectedPackDetails()
            win:setStatus("",false)
            return true
        end
        if win.singleColumn and win.detailsPage then win:showPage(false); return true end
        if win.toolMode then win:runTool("Back"); return true end
        win:requestExit()
        return true
    end
    return false
end

local function isUiOverlayBlockingMap(mapUI)
    if CML.isCanvasEditing and CML.isCanvasEditing(mapUI) then return true end
    if CML.SelectionTool and (CML.SelectionTool.isActive(mapUI) or CML.SelectionTool.isExportModalOpen(mapUI)) then
        return true
    end
    if PackManagerUI.isPreviewModalOpen(mapUI) then
        return true
    end
    if mapUI._cmlPackManagerWin and mapUI._cmlPackManagerWin:isVisible() then
        if mapUI._cmlPackManagerWin.isMouseOver and mapUI._cmlPackManagerWin:isMouseOver() then
            return true
        end
    end
    if mapUI.symbolsUI and mapUI.symbolsUI.currentTool then
        return true
    end
    return false
end

-- Cached quick-pin metadata (invalidates on PackManager stateRevision, locale, or runtime font size change) (I4, N2)
local quickPinCache = {
    revision = -1,
    isCn = nil,
    fontH = -1,
    items = {},
    pillH = 24,
    dotSize = 8,
}

local function getCachedQuickPins()
    local rev = PackManager.getStateRevision()
    local cn = isChineseLocale()
    local fontS = UIFont and UIFont.Small
    local curFontH = getFontHeight(fontS)
    if quickPinCache.revision == rev and quickPinCache.isCn == cn and quickPinCache.fontH == curFontH then
        return quickPinCache.items, quickPinCache.pillH, quickPinCache.dotSize
    end

    local activatedIndex = Engine.buildActivatedModsIndex()
    local regions = PackManager.getQuickToggleRegions(activatedIndex)
    local pillH = math.max(22, curFontH + 6)
    local dotSize = math.max(7, math.min(10, math.floor(curFontH * 0.45)))
    local cached = {}

    for _, item in ipairs(regions) do
        if not item.editing then
            local rName = PackManagerUI.resolveLocalizedName(item.regionName)
            local textW = math.ceil(measureTextWidth(fontS, rName))
            local pillW = 8 + dotSize + 6 + textW + 9
            cached[#cached + 1] = {
                packId = item.packId,
                regionId = item.regionId,
                center = item.center,
                active = item.active,
                label = rName,
                pillW = pillW,
            }
        end
    end

    quickPinCache.revision = rev
    quickPinCache.isCn = cn
    quickPinCache.fontH = curFontH
    quickPinCache.items = cached
    quickPinCache.pillH = pillH
    quickPinCache.dotSize = dotSize
    return cached, pillH, dotSize
end

function PackManagerUI.invalidateQuickPinCache()
    quickPinCache.revision = -1
end

local function clearQuickPinHoverState(mapUI)
    if not mapUI then
        return
    end
    mapUI._cmlExpandedPinKey = nil
    mapUI._cmlExpandedPinRect = nil
    mapUI._cmlExpandedPinAnchor = nil
end

local function drawPaperPinPill(mapUI, x1, y1, pillW, pillH, dotSize, label, active, hovered)
    local fontS = UIFont and UIFont.Small
    local fontH = getFontHeight(fontS)
    if not Theme.isClassic() then
        local pal=Theme.current().colors
        local bg=hovered and pal.content4 or pal.content1
        local fg=active and pal.fgPrimary or pal.fgSecondary
        local dot=active and pal.success or pal.fgMuted
        Assets.drawNinePatch(mapUI,"media/ui/cml/widgets/pill_track_b42_9patch.png",x1,y1,pillW,pillH,
            {r=bg.r,g=bg.g,b=bg.b,a=hovered and .98 or .89})
        local cy=y1+math.floor((pillH-dotSize)/2)
        mapUI:drawRect(x1+7,cy,dotSize,dotSize,1,dot.r,dot.g,dot.b)
        mapUI:drawText(label,x1+13+dotSize,y1+math.floor((pillH-fontH)/2),fg.r,fg.g,fg.b,1,fontS)
        return
    end
    if active then
        -- Soft sage parchment tint that blends cleanly with PZ paper map
        mapUI:drawRect(x1, y1, pillW, pillH, hovered and 0.94 or 0.82, 0.82, 0.90, 0.80)
        mapUI:drawRectBorder(x1, y1, pillW, pillH, hovered and 0.98 or 0.85, 0.22, 0.54, 0.30)
        local dotY = y1 + math.floor((pillH - dotSize) / 2)
        mapUI:drawRect(x1 + 7, dotY, dotSize, dotSize, 0.96, 0.18, 0.60, 0.30)
        mapUI:drawRectBorder(x1 + 7, dotY, dotSize, dotSize, 0.9, 0.10, 0.34, 0.16)
        local textY = y1 + math.max(1, math.floor((pillH - fontH) / 2))
        mapUI:drawText(label, x1 + 7 + dotSize + 6, textY, 0.10, 0.24, 0.14, 1, fontS)
    else
        -- Warm muted parchment chip; low contrast when idle, crisp when hovered
        mapUI:drawRect(x1, y1, pillW, pillH, hovered and 0.92 or 0.72, 0.90, 0.87, 0.79)
        mapUI:drawRectBorder(x1, y1, pillW, pillH, hovered and 0.95 or 0.72, 0.44, 0.40, 0.33)
        local dotY = y1 + math.floor((pillH - dotSize) / 2)
        mapUI:drawRect(x1 + 7, dotY, dotSize, dotSize, 0.45, 0.75, 0.71, 0.63)
        mapUI:drawRectBorder(x1 + 7, dotY, dotSize, dotSize, 0.85, 0.40, 0.36, 0.29)
        local textY = y1 + math.max(1, math.floor((pillH - fontH) / 2))
        mapUI:drawText(label, x1 + 7 + dotSize + 6, textY, 0.20, 0.18, 0.15, hovered and 1.0 or 0.88, fontS)
    end
end

local pinCircle
local function drawCompactPinDot(mapUI, sx, sy, active)
    if pinCircle == nil and getTexture then
        pinCircle = getTexture("media/ui/circle.png") or false
    end
    local x, y = math.floor(sx), math.floor(sy)
    if pinCircle and mapUI.drawTextureScaled then
        if active then
            mapUI:drawTextureScaled(pinCircle, x-5, y-5, 11, 11, 0.95, 0.10, 0.30, 0.14)
            mapUI:drawTextureScaled(pinCircle, x-4, y-4, 9, 9, 1, 0.24, 0.64, 0.34)
            mapUI:drawTextureScaled(pinCircle, x-1, y-1, 3, 3, 1, 0.92, 0.97, 0.90)
        else
            mapUI:drawTextureScaled(pinCircle, x-5, y-5, 11, 11, 0.90, 0.38, 0.34, 0.28)
            mapUI:drawTextureScaled(pinCircle, x-4, y-4, 9, 9, 1, 0.86, 0.82, 0.73)
        end
        return
    end
    -- Keep the same footprint on clients missing the stock circle.
    local r, g, b = 0.52, 0.46, 0.36
    if active then r, g, b = 0.14, 0.50, 0.24 end
    mapUI:drawRect(x-3, y-5, 7, 2, 0.95, r, g, b)
    mapUI:drawRect(x-5, y-3, 11, 7, 0.95, r, g, b)
    mapUI:drawRect(x-3, y+4, 7, 2, 0.95, r, g, b)
end

function PackManagerUI.renderQuickPins(mapUI)
    if not mapUI then
        return
    end
    mapUI._cmlQuickPinRects = {}
    mapUI._cmlMouseOverPin = nil

    if (CML.isCanvasEditing and CML.isCanvasEditing(mapUI)) or Visibility.paused(mapUI) or mapUI._cmlThemeGuide or mapUI._cmlHidePackLayer or mapUI._cmlMenu or mapUI._cmlAuthorStyle or mapUI._cmlDesk or mapUI._cmlStyle or Options.get("masterSwitch") ~= true or not PacksOptions.areQuickTogglePinsEnabled() then
        clearQuickPinHoverState(mapUI)
        return
    end
    if CML.SelectionTool and (CML.SelectionTool.isActive(mapUI) or CML.SelectionTool.isExportModalOpen(mapUI)) then
        clearQuickPinHoverState(mapUI)
        return
    end
    local mapAPI = mapUI.mapAPI
    if not mapAPI or type(mapAPI.worldToUIX) ~= "function" or type(mapAPI.worldToUIY) ~= "function" then
        clearQuickPinHoverState(mapUI)
        return
    end

    local zoom = (type(mapAPI.getZoomF) == "function") and mapAPI:getZoomF() or 12.0
    if zoom < PackManagerUI.QUICK_PIN_MIN_ZOOM or zoom > PackManagerUI.QUICK_PIN_MAX_ZOOM then
        clearQuickPinHoverState(mapUI)
        return
    end

    local pins, pillH, dotSize = getCachedQuickPins()
    if #pins == 0 then
        clearQuickPinHoverState(mapUI)
        return
    end

    local mx = mapUI.getMouseX and mapUI:getMouseX() or -9999
    local my = mapUI.getMouseY and mapUI:getMouseY() or -9999
    local blocked = isUiOverlayBlockingMap(mapUI)
    local viewW = mapUI.width or 1920
    local viewH = mapUI.height or 1080
    local prevExpKey = mapUI._cmlExpandedPinKey
    local prevExpRect = mapUI._cmlExpandedPinRect
    local prevExpAnchor = mapUI._cmlExpandedPinAnchor

    -- Pass 1: Cache stable mouse-independent base layout keyed by data revision + font + projection!
    local ox = mapAPI:worldToUIX(0, 0)
    local oy = mapAPI:worldToUIY(0, 0)
    -- Measure the projected edge of the same 300-square grid drawn by
    -- MapIndex. A nominal scale can disagree with map UI coordinates.
    local o2x = mapAPI:worldToUIX(300, 0)
    local o2y = mapAPI:worldToUIY(300, 0)
    local dx, dy = o2x - ox, o2y - oy
    local scale = math.sqrt(dx * dx + dy * dy) / 300
    local expandedByZoom = zoom >= PackManagerUI.QUICK_PIN_EXPAND_ZOOM
        and scale >= PackManagerUI.QUICK_PIN_EXPAND_SCALE
    local cache = mapUI._cmlQuickPinLayoutCache
    local cacheValid = cache ~= nil
        and cache.rev == quickPinCache.revision
        and cache.isCn == quickPinCache.isCn
        and cache.fontH == quickPinCache.fontH
        and cache.expandedByZoom == expandedByZoom
        and cache.viewW == viewW
        and cache.viewH == viewH
        and cache.ox == ox and cache.oy == oy
        and cache.o2x == o2x and cache.o2y == o2y

    local placed
    if cacheValid then
        placed = cache.placed
    else
        placed = {}
        local maxSteps = math.max(24, #pins * 2 + 4)
        local hitSz = 18

        for _, item in ipairs(pins) do
            local sx = mapAPI:worldToUIX(item.center.x, item.center.y)
            local sy = mapAPI:worldToUIY(item.center.x, item.center.y)
            if type(sx) == "number" and type(sy) == "number"
                and sx >= -100 and sx <= viewW + 100
                and sy >= -40 and sy <= viewH + 40
            then
                local w = expandedByZoom and item.pillW or hitSz
                local h = expandedByZoom and pillH or hitSz
                local padX = expandedByZoom and 4 or 2
                local padY = expandedByZoom and 3 or 2
                local baseX1 = math.max(8, math.min(viewW - w - 8, math.floor(sx - w / 2)))
                local baseY1 = math.max(12, math.min(viewH - h - 24, math.floor(sy - h / 2)))
                local x1 = baseX1
                local y1 = baseY1
                local colDir = (baseX1 + w + padX + w + 8 > viewW) and -1 or 1

                local guard = 0
                local shifted = true
                while shifted and guard < maxSteps do
                    shifted = false
                    guard = guard + 1
                    for i = 1, #placed do
                        local prev = placed[i]
                        local overlapX = (x1 < prev.x2 + padX) and (x1 + w + padX > prev.x1)
                        local overlapY = (y1 < prev.y2 + padY) and (y1 + h + padY > prev.y1)
                        if overlapX and overlapY then
                            local nextY = prev.y2 + padY + 1
                            if nextY + h <= viewH - 24 then
                                y1 = nextY
                            else
                                y1 = 12
                                if colDir > 0 then
                                    local nextX = prev.x2 + padX + 2
                                    if nextX + w <= viewW - 8 then
                                        x1 = nextX
                                    else
                                        colDir = -1
                                        x1 = math.max(8, baseX1 - w - padX - 2)
                                    end
                                else
                                    x1 = math.max(8, prev.x1 - w - padX - 2)
                                end
                            end
                            shifted = true
                            break
                        end
                    end
                end

                local cx = x1 + math.floor(w / 2)
                local cy = y1 + math.floor(h / 2)
                placed[#placed + 1] = {
                    item = item,
                    key = tostring(item.packId) .. ":" .. tostring(item.regionId),
                    compact = not expandedByZoom,
                    x1 = x1,
                    y1 = y1,
                    x2 = x1 + w,
                    y2 = y1 + h,
                    cx = cx,
                    cy = cy,
                }
            end
        end

        mapUI._cmlQuickPinLayoutCache = {
            rev = quickPinCache.revision,
            isCn = quickPinCache.isCn,
            fontH = quickPinCache.fontH,
            expandedByZoom = expandedByZoom,
            viewW = viewW,
            viewH = viewH,
            ox = ox, oy = oy,
            o2x = o2x, o2y = o2y,
            placed = placed,
        }
    end

    -- Pass 2 (I3): Independent hover resolution (sticky hover invalidated immediately if map panned/zoomed!)
    local hoveredIdx = nil
    if not blocked then
        for i = #placed, 1, -1 do
            local p = placed[i]
            if mx >= p.x1 and my >= p.y1 and mx < p.x2 and my < p.y2 then
                hoveredIdx = i
                break
            end
        end
        if not hoveredIdx and not expandedByZoom and prevExpKey and prevExpRect and prevExpAnchor then
            for i = 1, #placed do
                local p = placed[i]
                if p.key == prevExpKey then
                    local dx = math.abs(p.cx - prevExpAnchor.x)
                    local dy = math.abs(p.cy - prevExpAnchor.y)
                    if dx <= 4 and dy <= 4 and prevExpAnchor.scale == scale and prevExpAnchor.zoom == zoom
                        and mx >= prevExpRect.x1 and my >= prevExpRect.y1
                        and mx < prevExpRect.x2 and my < prevExpRect.y2
                    then
                        hoveredIdx = i
                    end
                    break
                end
            end
        end
    end

    -- Draw all non-hovered pins at their immutable Pass-1 positions first
    for i = 1, #placed do
        if i ~= hoveredIdx then
            local p = placed[i]
            if p.compact then
                drawCompactPinDot(mapUI, p.cx, p.cy, p.item.active)
            else
                drawPaperPinPill(mapUI, p.x1, p.y1, p.item.pillW, pillH, dotSize, p.item.label, p.item.active, false)
            end
            mapUI._cmlQuickPinRects[#mapUI._cmlQuickPinRects + 1] = {
                x1 = p.x1,
                y1 = p.y1,
                x2 = p.x2,
                y2 = p.y2,
                packId = p.item.packId,
                regionId = p.item.regionId,
                compact = p.compact,
            }
        end
    end

    -- Draw the single hovered pin last (on top) as an independent overlay without altering any neighbor
    if hoveredIdx then
        local p = placed[hoveredIdx]
        local px1, py1
        if p.compact then
            px1 = math.max(8, math.min(viewW - p.item.pillW - 8, math.floor(p.cx - p.item.pillW / 2)))
            py1 = math.max(8, math.min(viewH - pillH - 8, math.floor(p.cy - pillH / 2)))
            mapUI._cmlExpandedPinKey = p.key
            mapUI._cmlExpandedPinRect = { x1 = px1, y1 = py1, x2 = px1 + p.item.pillW, y2 = py1 + pillH }
            mapUI._cmlExpandedPinAnchor = { x = p.cx, y = p.cy, scale = scale, zoom = zoom }
        else
            px1 = p.x1
            py1 = p.y1
            clearQuickPinHoverState(mapUI)
        end
        local topRect = {
            x1 = px1,
            y1 = py1,
            x2 = px1 + p.item.pillW,
            y2 = py1 + pillH,
            packId = p.item.packId,
            regionId = p.item.regionId,
            compact = p.compact,
        }
        mapUI._cmlQuickPinRects[#mapUI._cmlQuickPinRects + 1] = topRect
        mapUI._cmlMouseOverPin = topRect
        drawPaperPinPill(mapUI, px1, py1, p.item.pillW, pillH, dotSize, p.item.label, p.item.active, true)
    else
        clearQuickPinHoverState(mapUI)
    end
end

function PackManagerUI.onWorldMapMouseDown(mapUI, x, y)
    if mapUI and mapUI._cmlAuthorStyle then return false end
    if not mapUI then
        return false
    end
    -- I3: True modal lock while ImportPreviewWindow is open -> prevent map dragging behind modal!
    if PackManagerUI.isPreviewModalOpen(mapUI) then
        if mapUI._cmlPackManagerWin and mapUI._cmlPackManagerWin.previewModal and mapUI._cmlPackManagerWin.previewModal.bringToTop then
            mapUI._cmlPackManagerWin.previewModal:bringToTop()
        end
        return true
    end
    if Visibility.paused(mapUI) then
        mapUI._cmlQuickPinRects,mapUI._cmlMouseOverPin=nil,nil
        clearQuickPinHoverState(mapUI)
        return false
    end
    if not mapUI._cmlQuickPinRects or #mapUI._cmlQuickPinRects == 0 then
        return false
    end
    if isUiOverlayBlockingMap(mapUI) then
        return false
    end
    for i = #mapUI._cmlQuickPinRects, 1, -1 do
        local pin = mapUI._cmlQuickPinRects[i]
        if x >= pin.x1 and y >= pin.y1 and x < pin.x2 and y < pin.y2 then
            local ok = PackManager.toggleRegionQuick(pin.packId, pin.regionId)
            if ok then
                Engine.sync(mapUI)
                if mapUI._cmlPackManagerWin and mapUI._cmlPackManagerWin:isVisible() then
                    mapUI._cmlPackManagerWin:refreshData(pin.packId)
                end
            end
            return true
        end
    end
    return false
end

CML.PackManagerUI = PackManagerUI
CML.openPackManager = PackManagerUI.open

return PackManagerUI
