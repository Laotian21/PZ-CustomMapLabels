-- Presentation filters never change a draft binding or its dirty signature.
local Search=require("CML_LabelSearch")
local UI=require("CML_WorkbenchUI")
local Controls=require("CML_ThemeControls")
local Text=require("CML_TextLayout")
local Names=require("CML_MapNames")
local Registry=require("CML_Registry")
local translate=require("CML_GlyphFallback").translate
local Browse={}
local function tr(key) return translate("UI_CML_Draft_"..key) end

local function input(win,parent,x,y,w,h,placeholder,changed)
    local box=ISTextEntryBox:new("",x,y,w,h)
    box:initialise()
    if box.instantiate then box:instantiate() end
    local full=tr(placeholder)
    if box.setPlaceholderText then box:setPlaceholderText(Text.truncateText(UIFont.Small,full,w-38)) end
    if box.setTooltip then box:setTooltip(full) end
    if box.setClearButton then box:setClearButton(true) end
    if box.setMaxTextLength then box:setMaxTextLength(128) end
    UI.field(box)
    function box:onTextChange()
        if not self._restoring then changed(win,win:readBox(self)) end
    end
    function box:onOtherKey(key)
        if key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
            if win.mapUI then win.mapUI._cmlAuthorEsc=true end
            win:handleEscape(self)
        end
    end
    parent:addChild(box)
    return box
end

local function identity(row)
    if not row or not (row.key or row.dir) then return nil end
    return (row.scope or "").."|"..(row.id or row.modId or "").."|"..(row.key or row.dir)
end

function Browse.attachList(win,x,y,w,h)
    win.queries={}
    local box=input(win,win,x,y,w,h,"SearchLabels",function(owner,q)
        if not owner.browsing or owner.isCollapsed or owner.removal or owner.resetAction or owner.templatePage then return end
        if not owner.searchRows then return end
        owner.queries[owner.listScope]=q
        owner:filterLabels(true)
    end)
    win.listSearch=box
    win.listWidgets[#win.listWidgets+1]=box
    box:setVisible(false)
    function box:onCommandEntered()
        if not win.browsing or win.resetAction or not win.searchRows then return end
        self:unfocus()
        win:jumpToSelected()
    end
end

function Browse.listMode(win,active,y)
    local box=win.listSearch
    if not box then return end
    win.searchRows,win.searchIndex=nil,nil
    box:setVisible(active)
    if not active then box:unfocus();return end
    box:setY(y)
    local q=win.queries[win.listScope] or ""
    box._restoring=true
    if win:readBox(box)~=q then box:setText(q) end
    box._restoring=nil
end

function Browse.filter(win)
    local list=win.labelList
    local selected=list.items[list.selected]
    local remembered=selected and identity(selected.item)
    local q=win.queries[win.listScope] or ""
    local rows=Search.filter(win.searchRows,q,win.searchIndex)
    list:clear()
    list.smoothScrollY,list.smoothScrollTargetY=nil,nil
    if list.setScrollHeight then list:setScrollHeight(0) end
    if list.setYScroll then list:setYScroll(0) end
    return rows,remembered
end

function Browse.restore(win,key)
    local list=win.labelList
    list.selected=1
    if key then
        for i,item in ipairs(list.items) do
            if identity(item.item)==key then
                list.selected=i
                if i>1 and list.ensureVisible then list:ensureVisible(i) end
                break
            end
        end
    end
end

function Browse.doubleClick(win,list)
    local vanilla=list.onMouseDoubleClick
    function list:onMouseDoubleClick(x,y)
        if self.isMouseOverScrollBar and self:isMouseOverScrollBar() then
            if vanilla then return vanilla(self,x,y) end
            return true
        end
        if not win.browsing or win.isCollapsed or win.resetAction or not win.searchRows then return true end
        if win.labelBatch and x<self.itemheight*.65 then return true end
        if x<0 or x>=self.width or y<0 or y>=self.height then return true end
        local index=self:rowAt(x,y)
        local item=self.items[index]
        if item and identity(item.item) then
            self.selected=index
            win:jumpToSelected()
        end
        return true
    end
end

-- Candidate indices always refer to the original, unfiltered list. Dropdown
-- positions have a separate map, including while a dirty change is pending.
function Browse.syncCandidate(win)
    local combo=win.modCombo
    if not combo then return end
    local current=win.selectedCandIdx
    local cand=current and win.candidates[current]
    local visible=win.modPositions and win.modPositions[current]
    local name=cand and cand.caption or tr("NotMod")
    if not current and #win.candidates==0 then name=tr("NoActiveMods") end
    if current and not visible then
        local msg=win.modRows and #win.modRows>0 and "BoundOutsideFilter" or "NoCandidate"
        name=translate("UI_CML_Draft_"..msg,name)
    elseif not current and #win.candidates>0 and (not win.modRows or #win.modRows==0) then
        name=tr("NoMatch")
    end
    combo.noSelectionText=Text.truncateText(UIFont.Small,name,combo.width-40)
    combo:setSelected(visible or 0)
end

local function refreshMods(win)
    win:closeOwnedCombo()
    local combo=win.modCombo
    if combo.clear then combo:clear() else combo.options={} end
    win.modRows,win.modPositions={},{}
    local pool=win.allMods and win.candidates or win.mapsOnly
    local hits=Search.filter(pool,win:readBox(win.modSearch),win.modSearchIndex)
    for i,c in ipairs(hits) do
        local caption=Text.truncateText(UIFont.Small,c.caption,combo.width-40)
        if combo.addOptionWithData then
            combo:addOptionWithData(caption,c.index,caption~=c.caption and c.caption or nil)
        else combo:addOption(caption) end
        win.modRows[i],win.modPositions[c.index]=c.index,i
    end
    if combo.setEnabled then combo:setEnabled(#hits>0) end
    local btn=win.modFilter
    local title=tr(win.allMods and "AllMods" or "MapsOnly")
    btn:setTitle(Text.truncateText(UIFont.Small,title,btn.width-16))
    btn:setTooltip(tr("MapFilterHelp"))
    Controls.setSelected(btn,not win.allMods)
    Browse.syncCandidate(win)
end

local function caption(c)
    c.mapName=c.isCataloged and Names.logical(c.logicalId) or nil
    local name=c.mapName or c.name
    local prefix=c.isCataloged and "" or tr("Unlisted").." "
    local id=c.sharedSource and (c.logicalId.." / "..c.modId) or c.modId
    c.caption=Registry.singleLine(prefix..name.." ("..id..")")
end

function Browse.cataloged(win,c,id)
    c.isCataloged,c.logicalId=true,id
    if not c.isMap then
        c.isMap=true
        win.mapsOnly[#win.mapsOnly+1]=c
    end
    win.modSearchIndex[c]=nil
    caption(c)
    if win.modCombo then refreshMods(win) end
end

function Browse.prepareMods(win)
    win.mapsOnly,win.modSearchIndex={},{}
    local counts={}
    for _,c in ipairs(win.candidates) do counts[c.modId]=(counts[c.modId] or 0)+1 end
    for i,c in ipairs(win.candidates) do
        c.index=i
        c.sharedSource=counts[c.modId]>1
        caption(c)
        if c.isMap then win.mapsOnly[#win.mapsOnly+1]=c end
    end
    win.allMods=#win.mapsOnly==0
    local first=win.mapsOnly[1] or win.candidates[1]
    win.selectedCandIdx=first and first.index
end

function Browse.attachMods(win,parent,x,y,width,h)
    local target=math.max(Text.calcButtonWidth(tr("AllMods")),Text.calcButtonWidth(tr("MapsOnly")))
    local bw=math.min(math.floor(width*.44),target)
    win.modSearch=input(win,parent,x,y,width-bw-8,h,"SearchMods",refreshMods)
    local b=ISButton:new(x+width-bw,y,bw,h,"",win,function(owner)
        owner.allMods=not owner.allMods
        refreshMods(owner)
    end)
    b:initialise()
    parent:addChild(b)
    win.modFilter=b
    refreshMods(win)
    function win.modSearch:onCommandEntered()
        if #win.modRows==1 then
            win.modCombo:setSelected(1)
            win:onModComboChanged(win.modCombo)
        end
    end
end

function Browse.escape(win,source)
    local box=win.browsing and win.listSearch or win.modSearch
    if not box or (box~=source and (not box.isFocused or not box:isFocused())) then return false end
    if win:readBox(box)=="" then box:unfocus();return true end
    -- B42 can set text programmatically without emitting a change event.
    box._restoring=true
    box:setText("")
    box._restoring=nil
    box:onTextChange()
    return true
end

function Browse.unfocus(win)
    if win.modSearch then win.modSearch:unfocus() end
    if win.listSearch then win.listSearch:unfocus() end
end
return Browse
