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
    if not styles or #styles==0 then return nil end
    if before==after and not source then return styles end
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
-- Legacy indices count inline breaks, never glyph cells or wrapped lines.
-- Parsing with no style avoids measuring text and resolving font resources.
local function fragments(text)
    local lines=Text.hardLines(text)
    local parts,offsets,n={},{},0
    for i,rawLine in ipairs(lines) do
        offsets[i]=n+1
        parts[i]=rawLine:find("<",1,true) and Text.parse(rawLine) or {rawLine}
        n=n+#parts[i]
    end
    return lines,parts,offsets,n
end
local function dense(colors)
    if type(colors)~="table" or #colors>256 then return false end
    local n=0
    for key in pairs(colors) do
        if type(key)~="number" or key<1 or key>#colors or key~=math.floor(key) then return false end
        n=n+1
    end
    return n==#colors
end
local function sameColor(a,b)
    if type(a)~="table" or type(b)~="table" then return a==b end
    return a.r==b.r and a.g==b.g and a.b==b.b and a.a==b.a
end
local function uniform(colors,start,count)
    local ink=colors[start]
    if not ink then return end
    for i=start+1,start+count-1 do
        if not sameColor(ink,colors[i]) then return end
    end
    return ink
end
-- Work on a caller-owned style only. Never change the old arrays in place.
function Rows.migrate(style,text)
    local colors=style and style.lineColors
    if not dense(colors) then return false end
    if #colors==0 then style.lineColors=nil;return true end
    if style.layout=="list" and style.titleInk then return false end
    local lines,parts,offsets,total=fragments(text)
    if #colors>total then return false end
    local result,previous={},style.lineStyles or {}
    local p=1
    for i=1,#lines do
        if offsets[i]>#colors then break end
        local ink=uniform(colors,offsets[i],#parts[i])
        if not ink then return false end
        local row={line=i}
        if previous[p] and previous[p].line==i then row=Model.clone(previous[p]);p=p+1 end
        if not row.ink then
            row.ink=Model.clone(ink)
        elseif type(ink)=="table" and ink.a~=nil and (type(row.ink)=="string" or row.ink.a==nil) then
            -- The higher-priority RGB may still inherit the old alpha.
            local rgb=row.ink
            if type(rgb)=="string" then
                rgb={r=tonumber(rgb:sub(2,3),16)/255,g=tonumber(rgb:sub(4,5),16)/255,
                    b=tonumber(rgb:sub(6,7),16)/255}
            end
            rgb.a=ink.a;row.ink=rgb
        end
        result[#result+1]=row
    end
    for j=p,#previous do result[#result+1]=Model.clone(previous[j]) end
    if #result>Model.MAX_LINE_STYLES then return false end
    style.lineStyles,style.lineColors=result,nil
    return true
end
function Rows.unifyInk(style)
    style.lineColors,style.titleInk=nil,nil
    local kept={}
    for _,row in ipairs(style.lineStyles or {}) do
        row.ink=nil
        if row.fontSize or row.fontId or row.bold~=nil then kept[#kept+1]=row end
    end
    style.lineStyles=#kept>0 and kept or nil
end
-- When a cleared row precedes ordinary rows, migrate just the suffix so
-- the cleared row continues to inherit future changes to the object color.
local function clearSuffix(style,text,index)
    local colors=style.lineColors
    if not dense(colors) then return false end
    local lines,parts,starts=fragments(text)
    if not starts[index] then return false end
    local first=starts[index]+#parts[index]
    local prefix,tail={},{}
    for i=1,math.min(starts[index]-1,#colors) do prefix[i]=colors[i] end
    for i=first,#colors do tail[#tail+1]=colors[i] end
    if #tail>0 then
        local previous,rest={},{}
        for _,row in ipairs(style.lineStyles or {}) do
            if row.line<=index then previous[#previous+1]=row
            else
                local copy=Model.clone(row)
                copy.line=copy.line-index
                rest[#rest+1]=copy
            end
        end
        local suffix={lineColors=tail,lineStyles=rest}
        if not Rows.migrate(suffix,table.concat(lines,"\n",index+1,#lines))
            or #previous+#suffix.lineStyles>Model.MAX_LINE_STYLES then return false end
        for _,row in ipairs(suffix.lineStyles) do
            row.line=row.line+index
            previous[#previous+1]=row
        end
        style.lineStyles=previous
    end
    style.lineColors=#prefix>0 and prefix or nil
    return true
end
local function inherited(s)
    return s.ink or s.color or {r=s.r or 1,g=s.g or 1,b=s.b or 1}
end
-- Dense legacy arrays need a neutral entry for a cleared interior fragment.
-- Omit trailing gaps entirely. Keep inactive preset colors beyond the text.
local function alignLegacy(style,before,after,order,clear,flat)
    local colors=style.lineColors
    if not dense(colors) then return false end
    local old,oldParts,starts,oldCount=fragments(before)
    local new,newParts,_,newCount=fragments(after)
    -- Explicit row actions preserve duplicate hard-line identities. Free
    -- edits can move a display fragment across a hard break in either direction.
    local mapping
    if flat then
        local a,b=Text.parse(before),Text.parse(after)
        mapping=Rows.match(a,b)
    end
    order=order or Rows.match(old,new)
    local result,last,limited={},0,false
    local function put(i,c)
        if not c then return true end
        if i>256 then return false end
        if clear and i>last+1 then limited=true end
        for j=last+1,i-1 do result[j]=Model.clone(inherited(style)) end
        result[i],last=Model.clone(c),i
        return true
    end
    local nextIndex=0
    for i,parts in ipairs(newParts) do
        local src=order[i]
        local first=starts[src]
        local map
        if not mapping and first and old[src]~=new[i] then map=Rows.match(oldParts[src],parts) end
        for j=1,#parts do
            nextIndex=nextIndex+1
            local k=j
            if map then k=map[j] end
            local n
            if mapping then n=mapping[nextIndex]
            elseif first and k then n=first+k-1 end
            local removed=clear and n and starts[clear] and n>=starts[clear] and n<starts[clear]+#oldParts[clear]
            if n and not removed and not put(nextIndex,colors[n]) then return false end
        end
    end
    for j=oldCount+1,#colors do
        if not put(newCount+j-oldCount,colors[j]) then return false end
    end
    style.lineColors=last>0 and result or nil
    return true,limited
end
local function legacyInk(style,text,index)
    if not style.lineColors or (index==1 and style.layout=="list" and style.titleInk) then return end
    local _,parts,starts=fragments(text)
    if starts[index] then return uniform(style.lineColors,starts[index],#parts[index]) end
end
function Rows.apply(w,item,style,preview,only,parse)
    local base=w.rowBase or w.original
    local s=base.style or {}
    local index=w.rowIndex or 1
    local dirty,inkEdited=false,false
    local textChanged=item.text~=base.text or w.rowOrder~=nil
    local working={lineStyles=s.lineStyles,lineColors=s.lineColors,layout=s.layout,titleInk=s.titleInk}
    local flat=s.lineColors and textChanged and not w.rowOrder
        and (base.text:find("<",1,true) or item.text:find("<",1,true))
    local migrated=not flat and Rows.migrate(working,base.text)
    local styles=working.lineStyles
    local row=Model.clone(rowAt(styles,index) or {line=index})
    if w.rowOpen then
        for _,key in ipairs({"rowInk","rowSize","rowFont","rowBold"}) do
            local box=w.boxes[key]
            local value=box and ((preview and preview[key]) or raw(box)) or w.choices[key]
            local initial=box and box.initial or w.initial[key]
            local clearInk=key=="rowInk" and preview and preview.clearRowInk
            local edited=(not only or only[key]) and value~=initial
            if edited and key=="rowInk" then
                local a,b=value:match("^%s*#?(%x+)%s*$"),initial:match("^%s*#?(%x+)%s*$")
                if a and b and a:upper()==b:upper() then edited=false end
            end
            if clearInk or edited then
                dirty=true
                if key=="rowSize" then
                    local n=tonumber(value)
                    if value:find("%S") and not (n and n>=4 and n<=256) then return false end
                    row.fontSize=n
                elseif key=="rowInk" then
                    inkEdited=true
                    if clearInk then value="" end
                    row.ink=parse(value,row.ink or legacyInk(s,base.text,index))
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
    if not dirty and not textChanged then
        if w.rowBase then style.lineColors=Model.clone(s.lineColors) end
        style.lineStyles=Model.clone(s.lineStyles)
        return true,w.rowBase~=nil
    end
    if dirty then styles=replace(styles,row) end
    if migrated and styles and #styles>Model.MAX_LINE_STYLES then
        -- Keep the legacy array when converting it would consume the final
        -- available style slot needed for the actual user edit.
        migrated=false
        working.lineColors=s.lineColors
        if not inkEdited and not w.rowReset then row.ink=(rowAt(s.lineStyles,index) or {}).ink end
        styles=replace(s.lineStyles,row)
    end
    local remapped=Rows.remap(styles,base.text,item.text,w.rowOrder)
    if remapped and (#remapped>Model.MAX_LINE_STYLES or remapped[#remapped].line>Model.MAX_LINE_INDEX) then
        w.rowLimit=true;return false
    end
    style.lineColors=Model.clone(working.lineColors)
    local clear=(w.rowReset or (inkEdited and not row.ink)) and index or nil
    style.lineStyles=remapped
    if style.lineColors and clear and not textChanged and clearSuffix(style,base.text,clear) then
        return true,true
    end
    if style.lineColors and (textChanged or clear) then
        local ok,limited=alignLegacy(style,base.text,item.text,w.rowOrder,clear,flat)
        if not ok then w.rowLimit=true;return false end
        if limited then w.rowInkLimited=true end
        if flat then Rows.migrate(style,item.text) end
    end
    return true,true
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
    local baseStyle=base.style or {}
    if baseStyle.lineColors then
        local source=Rows.match(Text.hardLines(base.text),lines)
        for i=first,math.min(first+perPage-1,#lines) do
            local ink=legacyInk(baseStyle,base.text,source[i])
            local existing=rowAt(styles,i)
            if ink and not (existing and existing.ink) then
                local shown=Model.clone(existing or {line=i})
                shown.ink=ink
                styles=replace(styles,shown)
                if i==current then row=shown end
            end
        end
    end
    local function make(key,name,index,action,x,width,active,full,visible)
        local b=button(w,w.body,key,name,x,w.nextY,width,"flat",function(_,self)
            local target=w.buttons[key]
            if target.rowShown then activate(w,target.rowNumber,action) end
        end)
        b.rowNumber,b.rowShown=index,not w.offPage and visible~=false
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
