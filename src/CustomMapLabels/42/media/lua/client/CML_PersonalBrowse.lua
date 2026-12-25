-- Personal visibility only. The author list, form bindings and style snapshots
-- never share the checked set or the batch confirmation callback.
local V=require("CML_Visibility")
local Personal=require("CML_PersonalLabels")
local Mine=require("CML_MyLabels")
local Editor=require("CML_PersonalEditor")
local Search=require("CML_LabelSearch")
local Layout=require("CML_TextLayout")
local Controls=require("CML_ThemeControls")
local Workbench=require("CML_WorkbenchUI")
local Engine=require("CML_Engine")
local translate=require("CML_GlyphFallback").translate
local B={}
local flags={"Modified","Pinned","Hidden","Viewport"}
local function tr(k,...) return translate("UI_CML_Labels_"..k,...) end
local function title(b,text,short,hint)
    b:setTitle(Layout.fitCaption(UIFont.Small,text,short or text,b.width-12))
    b:setTooltip(hint or text)
end
local function project(ui,row)
    local a=ui.mapAPI
    local x,y=a:worldToUIX(row.x,row.y),a:worldToUIY(row.x,row.y)
    return x>=0 and y>=0 and x<ui.width and y<ui.height
end
local function inside(ui,row)
    if row.paused then return false end
    local ok,result=pcall(project,ui,row)
    return ok and result
end
function B.match(win,rows)
    local f=win.labelFilters
    local out={}
    for _,row in ipairs(rows) do
        if (not f.Modified or row.custom)
            and (not f.Pinned or V.get(row.scope,row.id,row.key))
            and (not f.Hidden or V.hidden(row.scope,row.id,row.key))
            and (not f.Viewport or inside(win.mapUI,row)) then out[#out+1]=row end
    end
    return out
end
local function clear(w)
    w.labelChecked,w.labelAll,w.labelReview={},false,nil
end
local function current(w)
    return w.preferencesOnly and w.browsing and not w.isCollapsed and not w.resetAction
        and not w.resultStrip and w.mapUI._cmlDraftWindow==w
end
local function refresh(w)
    local b=w.labelButtons
    local count=0
    for _,row in ipairs(w.labelPageRows) do if w.labelChecked[row] then count=count+1 end end
    if w.labelAll then count=#w.labelResults end
    title(b.Page,tr("Page",w.labelPage,w.labelPages),tr("ShortPage",w.labelPage,w.labelPages))
    local key=w.labelAll and "AllCount" or "Checked"
    title(b.Checked,tr(key,count),tr("Short"..key,count),tr(key,count).." / "..tr("ClearChecked"))
    b.Checked:setEnable(count>0)
    b.Prev:setEnable(w.labelPage>1)
    b.Next:setEnable(w.labelPage<w.labelPages)
    b.Page:setEnable(#w.labelResults>0)
    b.All:setEnable(#w.labelResults>0)
    b.Hide:setEnable(count>0);b.Show:setEnable(count>0)
    Controls.setSelected(b.All,w.labelAll)
    Controls.setSelected(b.Page,not w.labelAll and count>0 and count==#w.labelPageRows)
end
function B.page(w,rows)
    rows=B.match(w,rows)
    w.labelResults=rows
    if not w.labelBatch then return rows end
    local size=math.max(1,math.floor(w.labelList.height/w.labelList.itemheight))
    w.labelPages=math.max(1,math.ceil(#rows/size))
    w.labelPage=math.min(w.labelPage or 1,w.labelPages)
    local first=(w.labelPage-1)*size+1
    local page={}
    for i=first,math.min(first+size-1,#rows) do page[#page+1]=rows[i] end
    w.labelPageRows=page
    refresh(w)
    return page
end
function B.reset(w)
    if not w.labelButtons then return end
    for _,b in pairs(w.labelButtons) do b:setVisible(false) end
    clear(w)
    w.labelResults,w.labelPageRows,w.labelPage=nil,nil,1
end
function B.changed(w)
    if w.labelButtons then clear(w);w.labelPage=1 end
end
function B.layout(w,active)
    if not w.labelButtons or not active then return 0 end
    local buttons=w.labelButtons
    for _,key in ipairs(flags) do
        buttons[key]:setVisible(true)
        Controls.setSelected(buttons[key],w.labelFilters[key]==true)
    end
    buttons.Batch:setVisible(true)
    Controls.setSelected(buttons.Batch,w.labelBatch==true)
    if w.labelBatch then
        for _,b in ipairs({w.pinBtn,w.myAdd,w.myRefresh,w.personalEditBtn,w.hideBtn,w.jumpBtn,w.resetBtn}) do b:setVisible(false) end
        if w.sourceCombo then w.sourceCombo:setVisible(false) end
        for _,key in ipairs({"Prev","Next","Page","All","Checked","Hide","Show"}) do buttons[key]:setVisible(true) end
        title(w.backBtn,tr("Exit"),tr("ShortExit"))
    end
    return w.pinBtn.height+6
end
function B.toggle(w,row)
    if not current(w) or not w.labelBatch or not row or not row.scope then return end
    if w.labelAll then
        clear(w)
        for _,v in ipairs(w.labelPageRows) do w.labelChecked[v]=true end
    end
    w.labelChecked[row]=not w.labelChecked[row] or nil
    refresh(w)
end
local function selection(w)
    if w.labelAll then return w.labelResults end
    local picked={}
    for _,row in ipairs(w.labelPageRows) do
        if w.labelChecked[row] then picked[#picked+1]=row end
    end
    return picked
end
local function signature(w)
    local parts={w.listScope,w.queries[w.listScope] or "",w.sourceFilter or "",tostring(w.labelPage),tostring(w.labelAll)}
    for _,key in ipairs(flags) do parts[#parts+1]=tostring(w.labelFilters[key]) end
    local out={}
    for _,v in ipairs(parts) do out[#out+1]=#v..":"..v end
    return table.concat(out)
end
local function identifiers(rows)
    local out={}
    for _,row in ipairs(rows) do out[#out+1]=V.identity(row) or false end
    return out
end
local function equal(a,b)
    if #a~=#b then return false end
    for i,v in ipairs(a) do if b[i]~=v then return false end end
    return true
end
local function valid(w,plan)
    if signature(w)~=plan.signature or not equal(plan.selected,identifiers(selection(w))) then return false end
    local scope=w.listScope
    if scope=="mine" then
        if not Mine.matchesSnapshot(w.mySnapshot) then return false end
    elseif not Personal.matchesSnapshot(w.personalSnapshot) then return false end
    local rows=scope=="mine" and Mine.rows() or CustomMapLabels.DebugTool.listMapLabels(scope,w.initX,w.initY,scope=="mod" and w.sourceFilter or nil)
    for _,row in ipairs(rows) do Editor.prepare(row) end
    local filtered=B.match(w,Search.filter(rows,w.queries[scope] or "",{}))
    return equal(plan.results,identifiers(filtered))
end
local function stable(rows)
    local identities={}
    for _,row in ipairs(rows) do
        local id=V.identity(row)
        if id then
            local prior=identities[id]
            if prior==nil then identities[id]=row
            elseif prior~=row then identities[id]=false end
        end
    end
    return function(row) return identities[V.identity(row)]==row and row.base~=nil end
end
function B.preview(w,hidden)
    if not current(w) or not w.labelBatch or not w.labelPageRows then return end
    local rows=selection(w)
    if #rows==0 then return end
    local stats,commit=V.reviewHidden(rows,hidden,stable(w.searchRows))
    w.labelReview={signature=signature(w),selected=identifiers(rows),results=identifiers(w.labelResults),
        commit=commit,stats=stats,hidden=hidden}
    w:closeOwnedCombo()
    w.listSearch:unfocus()
    for _,b in ipairs(w.listWidgets) do b:setVisible(false) end
    local list=w.labelList
    list:setVisible(true);list:clear();list:setY(w.listTop)
    if list.setHeight then list:setHeight(w.listHeight) else list.height=w.listHeight end
    if list.vscroll and list.vscroll.setHeight then list.vscroll:setHeight(w.listHeight) end
    if list.setYScroll then list:setYScroll(0) end
    local function line(a,b)
        local width=list.width-36
        list:addItem(Layout.truncateText(UIFont.Small,a,width),{detail=Layout.truncateText(UIFont.Small,b,width)},a.." <LINE> "..b)
    end
    w.title=tr(hidden and "Hide" or "Show")
    line(tr(w.labelAll and "AllCount" or "Checked",stats.total),tr("Counts",stats.changed,stats.unchanged))
    line(tr("Skipped",stats.skipped,stats.duplicate),tr("Local"))
    for _,r in ipairs(rows) do
        line(r.textCn~="" and r.textCn or r.textEn or r.key or "-",V.identity(r) or tr("Unstable"))
    end
    w.resetAction=function()
        local plan=w.labelReview
        if not plan or not w.labelBatch or w.mapUI._cmlDraftWindow~=w then return false end
        w.labelReview=nil
        local ok,good=pcall(valid,w,plan)
        return ok and good and plan.commit()
    end
    local b=w.labelButtons.Confirm
    title(b,tr(hidden and "ConfirmHide" or "ConfirmShow",stats.changed))
    b:setVisible(true);b:setEnable(stats.changed>0)
    w.backBtn:setVisible(true);title(w.backBtn,tr("Cancel"))
end
function B.confirm(w)
    if not w.labelReview or not w.resetAction or w.mapUI._cmlDraftWindow~=w then return end
    local n=w.labelReview.stats.changed
    local saved=w.resetAction()
    w.resetAction=nil
    if not saved then V.reload();Personal.reload();Mine.reload() end
    local synced=Engine.sync(w.mapUI)
    w:showList(w.listScope,true)
    w.title=not saved and tr("Stale") or not synced and translate("UI_CML_Draft_PrefSyncFailed") or tr("Saved",n)
end
function B.attach(w,add,x,y,width,h,bottom)
    local buttons={}
    w.labelButtons,w.labelFilters=buttons,{}
    local col=math.floor((width-32)/5)
    local function button(k,i,top,span,fn)
        local bw=(col+8)*span-8
        local bx=x+(i-1)*(col+8)
        -- Keep navigation together. The larger gap separates it from the two
        -- different selection scopes. Never resize a live button under a click.
        if top==y then
            local nav=math.floor(math.min(width*.19,math.max(h+8,
                Layout.measureTextWidth(UIFont.Small,tr("Prev"))+28,
                Layout.measureTextWidth(UIFont.Small,tr("Next"))+28)))
            local split=2*nav+22
            local page=math.floor((width-split-6)*.48)
            if i<3 then bx,bw=x+(i-1)*(nav+4),nav
            elseif i==3 then bx,bw=x+split,page
            else bx,bw=x+split+page+6,width-split-page-6 end
        end
        local b=add(Layout.newButton(bx,top,bw,h,"",w,function(owner)
            if k=="Confirm" or current(owner) then fn(owner) end
        end))
        buttons[k]=b
        if k~="Page" and k~="Checked" and k~="Confirm" then
            local short=k=="Prev" or k=="Next" or k=="All" or k=="Hide" or k=="Show"
            title(b,tr(k),short and tr("Short"..k) or nil)
        end
        Workbench.paint(b,k=="Confirm" and "primary" or "flat")
    end
    for i,name in ipairs(flags) do
        local key=name
        button(key,i,y+2*(h+8),1,function(owner)
            owner.labelFilters[key]=not owner.labelFilters[key]
            B.changed(owner)
            Controls.setSelected(buttons[key],owner.labelFilters[key])
            owner:filterLabels()
        end)
    end
    button("Batch",5,y+2*(h+8),1,function(owner)
        owner.labelBatch=not owner.labelBatch
        owner:showList(owner.listScope,true)
    end)
    local function turn(n)
        clear(w)
        w.labelPage=math.max(1,math.min(w.labelPage+n,w.labelPages))
        w:filterLabels()
    end
    button("Prev",1,y,1,function() turn(-1) end)
    button("Next",2,y,1,function() turn(1) end)
    button("Page",3,y,1,function()
        local checked=true
        for _,r in ipairs(w.labelPageRows) do if not w.labelChecked[r] then checked=false end end
        clear(w)
        if not checked then for _,r in ipairs(w.labelPageRows) do w.labelChecked[r]=true end end
        refresh(w)
    end)
    button("All",4,y,2,function()
        local value=not w.labelAll
        clear(w);w.labelAll=value;refresh(w)
    end)
    button("Checked",1,bottom,2,function() clear(w);refresh(w) end)
    button("Hide",3,bottom,1,function() B.preview(w,true) end)
    button("Show",4,bottom,1,function() B.preview(w,false) end)
    button("Confirm",1,bottom,4,B.confirm)
    local list=w.labelList
    local down=list.onMouseDown
    function list:onMouseDown(px,py)
        if w.labelBatch and not w.resetAction and px>=0 and px<self.itemheight*.65 and py>=0 and py<self.height then
            local item=self.items[self:rowAt(px,py)]
            if item then B.toggle(w,item.item) end
            return true
        end
        if down then return down(self,px,py) end
        return true
    end
end
return B
