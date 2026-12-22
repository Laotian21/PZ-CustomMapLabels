-- Hard line identity is independent of soft wrapping and column layout.
local Text=require("CML_CanvasText")
local Model=require("CML_CanvasModel")
local Layout=require("CML_Packs_UIUtil")
local Controls=require("CML_ThemeControls")
local Rows={}
local function raw(box) return box.getInternalText and box:getInternalText() or box:getText() end
local function rowAt(styles,index)
    for _,row in ipairs(styles or {}) do if row.line==index then return row end end
end
-- Preserve exact matches first, including moved lines and repeated names.
-- Only unmatched replacements inherit the remaining old lines in sequence.
function Rows.match(old,new)
    local queues,used,source={},{},{}
    for i,line in ipairs(old) do
        local q=queues[line] or {next=1}
        queues[line]=q;q[#q+1]=i
    end
    for i,line in ipairs(new) do
        local q=queues[line]
        if q and q[q.next] then
            source[i]=q[q.next];used[source[i]]=true;q.next=q.next+1
        end
    end
    local nextOld=1
    for i=1,#new do
        if not source[i] then
            while used[nextOld] do nextOld=nextOld+1 end
            if nextOld<=#old then source[i]=nextOld;nextOld=nextOld+1 end
        end
    end
    return source
end
function Rows.remap(styles,before,after,source)
    if not styles or (before==after and not source) then return styles end
    local old,new=Text.hardLines(before),Text.hardLines(after)
    source=source or Rows.match(old,new)
    local byLine,result={},{}
    for _,r in ipairs(styles) do byLine[r.line]=r end
    for i=1,math.max(#new,styles[#styles].line) do
        local row=byLine[source[i]]
        -- A preset may contain styles for lines not written yet.
        if not row and i>#old then row=byLine[i] end
        if row then
            local copy=Model.clone(row);copy.line=i;result[#result+1]=copy
        end
    end
    return #result>0 and result or nil
end
local fontIds={FontDefault="native",FontReed="reed",FontRice="rice",FontSlate="slate",FontInk="ink"}
local function fontName(row)
    if not row.fontId then return "RowInherit" end
    for name,id in pairs(fontIds) do
        if row.fontId==id and (id=="native" or row.fontVersion==1) then return name end
    end
    return "FontUnknown"
end
local function replace(styles,row)
    local out,added={},false
    local keep=row.ink or row.fontId or row.fontSize or row.bold~=nil
    for _,v in ipairs(styles or {}) do
        if keep and not added and v.line>=row.line then out[#out+1]=row;added=true end
        if v.line~=row.line then out[#out+1]=v end
    end
    if keep and not added then out[#out+1]=row end
    return #out>0 and out or nil
end
function Rows.apply(w,item,style,preview,only,parse)
    local base=w.rowBase or w.original
    local styles=(base.style or {}).lineStyles
    local index=w.rowIndex or 1
    local row=Model.clone(rowAt(styles,index) or {line=index})
    local dirty=false
    if w.rowOpen then
        for _,key in ipairs({"rowInk","rowSize","rowFont","rowBold"}) do
            local box=w.boxes[key]
            local value=box and ((preview and preview[key]) or raw(box)) or w.choices[key]
            local initial=box and box.initial or w.initial[key]
            if (not only or only[key]) and value~=initial then
                dirty=true
                if key=="rowSize" then
                    local n=tonumber(value)
                    if value:find("%S") and not (n and n>=4 and n<=256) then return false end
                    row.fontSize=n
                elseif key=="rowInk" then
                    row.ink=parse(value,row.ink)
                    if value:find("%S") and not row.ink then return false end
                elseif key=="rowBold" then
                    row.bold=nil
                    if value~="RowInherit" then row.bold=value=="fillOn" end
                else
                    row.fontId=fontIds[value]
                    row.fontVersion=row.fontId and row.fontId~="native" and 1 or nil
                end
            end
        end
    end
    if w.rowReset then row={line=index};dirty=true end
    if dirty then styles=replace(styles,row) end
    if styles and #styles>Model.MAX_LINE_STYLES then w.rowLimit=true;return false end
    style.lineStyles=Rows.remap(styles,base.text,item.text,w.rowOrder)
    return true,dirty or w.rowBase~=nil or w.rowOrder~=nil
end
-- Java cursor positions count UTF-16 units, just like B42 Kahlua strings.
local function positions(text,lines)
    local offsets,at={},0
    for i,line in ipairs(lines) do
        offsets[i]=at
        at=at+#line
        local pair=text:sub(at+1,at+2)
        if text:sub(at+1,at+4)=="\\r\\n" then at=at+4
        elseif pair=="\r\n" or pair=="\\n" or pair=="\\r" then at=at+2
        else at=at+1 end
    end
    return offsets
end
local function activate(w,index,action)
    if w.map._cmlCanvasProps~=w or w.picker or w.sliding or w.dragging then return end
    if not w:saveRows() then return end
    local box=w.boxes.text
    local text=raw(box)
    local lines=Text.hardLines(text)
    local pos=positions(text,lines)
    if action=="cursor" then
        local caret=box.getCursorPos and box:getCursorPos() or #text
        index=1
        for i,start in ipairs(pos) do if start<=caret then index=i end end
    end
    index=math.min(#lines,math.max(1,index))
    if action=="edit" then
        box:focus()
        if box.setCursorPos then box:setCursorPos(pos[index]+#lines[index]) end
        if w.body.setYScroll then w.body:setYScroll(0) end
        return
    end
    if action=="reset" then
        w.rowReset=true
        local ok=w:saveRows(true)
        w.rowReset=nil
        if not ok then return end
    elseif action=="up" or action=="down" or action=="add" or action=="delete" then
        local order={}
        for i=1,#lines do order[i]=i end
        if action=="add" then
            index=index+1;table.insert(lines,index,"");table.insert(order,index,0)
        elseif action=="delete" then
            if #lines==1 then return end
            table.remove(lines,index);table.remove(order,index);index=math.min(index,#lines)
        else
            local dest=action=="up" and index-1 or index+1
            if dest<1 or dest>#lines then return end
            order[index],order[dest]=dest,index
            lines[index],lines[dest]=lines[dest],lines[index];index=dest
        end
        local nextText=table.concat(lines,"\n")
        if #nextText>4096 then w.status=w.rowInvalid;return end
        w.rowOrder=order
        box:setText(nextText)
        local ok=w:saveRows(true)
        w.rowOrder=nil
        if not ok then box:setText(text);return end
    end
    w.rowOpen=action~="page" and not (action=="toggle" and w.rowOpen and w.rowIndex==index)
    w.rowIndex=index
    w.rowReload=true;w:reflow();w.rowReload=nil
    if w.draft then w:previewColors({}) end
    if action=="add" then activate(w,index,"edit") end
end
local perPage=3
local function summary(lines,n,tr)
    local caption=lines[n] or ""
    return n.."/"..#lines.."  "..(caption=="" and tr("RowEmpty") or caption)
end
function Rows.refresh(w,text,tr)
    -- Do not resize a focused Java entry on each IME update. The three
    -- summaries are the only captions affected by a same-height edit.
    local lines=Text.hardLines(text)
    if #lines~=w.rowCount then return false end
    for i=1,perPage do
        local b=w.buttons["rowEdit"..i]
        if b.rowShown then
            local title=summary(lines,b.rowNumber,tr)
            local shown=Layout.truncateText(UIFont.Small,title,b.width-14)
            b:setTitle(shown);Layout.captionHint(b,shown,title)
        end
    end
    w.rowText=text
    return true
end
function Rows.layout(w,button,field,cycle,hex,tr)
    local text=raw(w.boxes.text)
    local lines=Text.hardLines(text)
    w.rowInvalid=tr("Invalid")
    w.rowIndex=math.min(#lines,w.rowIndex or 1)
    local current=w.rowIndex
    local first=math.floor((current-1)/perPage)*perPage+1
    local base=w.rowBase or w.original
    local styles=Rows.remap((base.style or {}).lineStyles,base.text,text)
    local row=rowAt(styles,current) or {}
    local function make(key,name,index,action,x,width,active,full,visible)
        local b=button(w,w.body,key,name,x,w.nextY,width,"flat",function(_,self)
            local target=w.buttons[key]
            if target.rowShown then activate(w,target.rowNumber,action) end
        end)
        b.rowNumber,b.rowShown=index,visible~=false
        if b.setVisible then b:setVisible(b.rowShown) end
        if not b.rowShown and b.setY then b:setY(0) end
        if full then
            local shown=Layout.truncateText(UIFont.Small,full,width-14)
            b:setTitle(shown);Layout.captionHint(b,shown,full)
        end
        Controls.paint(b,active and "selected" or "flat")
        return b
    end
    local span=math.floor((w.inner+4)/3)
    if #lines>perPage then
        make("rowPrev","RowPagePrev",first-perPage,"page",0,span-4)
        make("rowCursor","RowCursor",current,"cursor",span,span-4)
        make("rowNext","RowPageNext",first+perPage,"page",2*span,w.inner-2*span)
        w.nextY=w.nextY+w.rh
    else
        for _,key in ipairs({"rowPrev","rowCursor","rowNext"}) do
            local b=w.buttons[key]
            if b then
                b.rowShown=false
                if b.setVisible then b:setVisible(false) end
                if b.setY then b:setY(0) end
            end
        end
    end
    local size=math.min(math.floor(w.inner*.4),Layout.calcButtonWidth("* "..tr("RowStyle"),w.rh,20))
    for i=1,perPage do
        local n=first+i-1
        local title=summary(lines,n,tr)
        make("rowEdit"..i,"RowEdit",n,"edit",0,w.inner-size-4,false,title,n<=#lines)
        make("rowStyle"..i,"RowStyle",n,"toggle",w.inner-size,size,w.rowOpen and current==n,
            (rowAt(styles,n) and "* " or "")..tr("RowStyle"),n<=#lines)
        if n<=#lines then w.nextY=w.nextY+w.rh end
    end
    local y,labels=w.nextY,#w.labels
    w.conditional=w.rowOpen==true
    local actions={{"RowEdit","edit"},{"RowAdd","add"},{"RowReset","reset"},{"RowUp","up"},{"RowDown","down"},{"RowDelete","delete"}}
    for i,spec in ipairs(actions) do
        local col=(i-1)%3
        make("rowAction"..i,spec[1],current,spec[2],span*col,col==2 and w.inner-2*span or span-4,false,nil,w.rowOpen==true)
        if col==2 then w.nextY=w.nextY+w.rh end
    end
    cycle(w,"rowFont","RowFont",fontName(row),{"RowInherit","FontDefault","FontReed","FontRice","FontSlate","FontInk"})
    cycle(w,"rowBold","RowBold",row.bold==nil and "RowInherit" or (row.bold and "fillOn" or "fillOff"),{"RowInherit","fillOn","fillOff"})
    field("rowSize","RowSize",row.fontSize)
    field("rowInk","RowInk",hex(row.ink))
    w.boxes.rowSize.cmlInactive,w.boxes.rowInk.cmlInactive=not w.rowOpen,not w.rowOpen
    w.conditional=nil
    if w.rowOpen then
        w.groups[#w.groups+1]={y=y,h=w.nextY-y-4}
    else
        w.nextY=y
        for i=#w.labels,labels+1,-1 do w.labels[i]=nil end
    end
    w.rowText,w.rowCount=text,#lines
end
return Rows
