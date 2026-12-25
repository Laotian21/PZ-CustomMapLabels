-- Check displayed colors as well as storage. A hard row can own several inks.
if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end
UIFont={Small="Small"}
local tm={getFontHeight=function() return 16 end,MeasureStringX=function(_,_,s) return #s*8 end}
function getTextManager() return tm end
local Rows=require("CML_CanvasRows")
local Text=require("CML_CanvasText")
local Renderer=require("CML_CanvasRenderer")
local Controller=require("CML_CanvasController")
local M=require("CML_CanvasModel")
local J=require("CML_Json")
local E=require("CML_CanvasExport")
local S=require("CML_CanvasShare")
local Style=require("CML_Style")
local base={r=.23,g=.34,b=.45,a=.51}
local red={r=.91327,g=.05874,b=.01123,a=.37123}
local green={r=.01123,g=.81234,b=.25321,a=0}
local blue={r=.125,g=.25,b=.99876,a=.68432}
local function check(item,expected,mapTitle)
    local before=J.encode(item)
    local t=Text.new(item)
    assert(#t.lines==#expected,"display fragment count")
    for i,c in ipairs(expected) do
        local actual=(t.inks and t.inks[t.sourceLines[i]]) or t.style.ink
        for _,k in ipairs({"r","g","b","a"}) do
            assert(actual[k]==c[k],"fragment "..i.." channel "..k.." expected "..c[k].." got "..tostring(actual[k]))
        end
    end
    -- Renderer.prepare resolves the title against the object palette before
    -- sending it to CanvasText. Exercise the real map draw callbacks as well
    -- as direct layout, including alpha zero and the second bold pass.
    local ui={width=1024,height=16384,mapAPI={}}
    function ui.mapAPI:worldToUIX(x,y) return x+64 end
    function ui.mapAPI:worldToUIY(x,y) return y+64 end
    function ui.mapAPI:getZoomF() return 12 end
    function ui:drawRect() end
    local n,previousY=0,nil
    function ui:drawTextZoomed(line,x,y,scale,r,g,b,a)
        if y~=previousY then n=n+1;previousY=y end
        local c=(n==1 and mapTitle) or expected[n]
        assert(c and line==t.lines[n] and scale>0,"map draw order "..n)
        assert(r==c.r and g==c.g and b==c.b and a==c.a,"map RGBA "..n)
    end
    assert(Renderer.draw(ui,{items={item}})==1 and n==#expected,"map draw count "..n)
    assert(J.encode(item)==before,"rendering rewrote authored data")
end
local function share(item)
    local doc=assert(M.new("m4-legacy"))
    assert(M.add(doc,item))
    local saved=assert(M.encode(doc))
    local opened=assert(M.decode(saved))
    local out,report=assert(E.makeDocument(opened,{kind="full"}))
    local wire=assert(S.encode(out,report.source))
    local bundle=assert(S.decode(wire))
    assert(M.encode(opened)==saved and S.encode(bundle.doc,bundle.source)==wire,"read/export rewrote authored data")
    local copy=bundle.doc.items[1]
    assert(copy.text==item.text and J.encode(copy.style)==J.encode(item.style),"share changed text style")
    return copy
end
local function edit(item,opt)
    local original=J.encode(item)
    local out=M.clone(item)
    local w={original=item,rowOrder=opt.order,rowIndex=opt.clear,rowOpen=opt.clear~=nil,
        boxes={},choices={},initial={}}
    if opt.clear then w.boxes.rowInk={initial="#123456",getInternalText=function() return "" end} end
    out.text=opt.text or item.text
    if opt.ink then out.style.ink=M.clone(opt.ink) end
    if opt.size then out.style.fontSize=opt.size end
    local changed=opt.ink~=nil or opt.size~=nil or item.text~=out.text
    local ok,dirty=Rows.apply(w,out,out.style,nil,nil,Style.parseRGB)
    if opt.whole then Rows.unifyInk(out.style)
    elseif (changed or dirty) and out.style.lineColors then Rows.migrate(out.style,out.text) end
    assert(ok and J.encode(item)==original,"edit rejected or source mutated")
    if not changed and not opt.order and not opt.clear then
        assert(not dirty and J.encode(out)==original,"opening editor migrated data")
    end
    return out
end
local function row(item,index)
    for _,r in ipairs(item.style.lineStyles or {}) do if r.line==index then return r end end
end
local plain={kind="text",x=1,y=2,text="A\nA\nB",style={ink=base,lineColors={red,green,blue},
    lineStyles={{line=1,bold=false,fontSize=21},{line=2,fontId="native",bold=true},
        {line=3,ink="#FF0000",bold=false},{line=12,fontSize=17}}}}
local override={r=1,g=0,b=0,a=blue.a}
check(share(edit(plain,{})),{red,green,override})
local migrated=edit(plain,{size=19})
assert(not migrated.style.lineColors and #migrated.style.lineStyles==4,"merge legacy colors into existing rows")
assert(row(migrated,1).bold==false and row(migrated,1).fontSize==21 and row(migrated,2).bold)
assert(row(migrated,2).fontId=="native" and row(migrated,3).bold==false and row(migrated,12).fontSize==17)
check(share(migrated),{red,green,override})
-- Editing one field and migrating old colors is one history entry. After
-- undo the original two arrays must survive a save and share unchanged.
local board=assert(M.new("m5-history"))
local ctl=assert(Controller.new(board))
assert(ctl:create(plain))
local sourceStyle=J.encode(ctl:selected().style)
local h=#ctl.undo
assert(ctl:updateSelected({style=migrated.style}) and #ctl.undo==h+1)
assert(ctl:undoOnce() and J.encode(ctl:selected().style)==sourceStyle)
check(share(ctl:selected()),{red,green,override})
assert(ctl:redoOnce() and not ctl:selected().style.lineColors)
check(share(ctl:selected()),{red,green,override})
-- Swapping identical captions has no text diff. The explicit order is authoritative.
local moved=edit(plain,{order={2,1,3}})
check(moved,{green,red,override})
assert(row(moved,1).bold and row(moved,2).bold==false)
local inserted=edit(moved,{text="A\nnew\nA\nB",order={1,0,2,3}})
check(inserted,{green,base,red,override})
local deleted=edit(inserted,{text="A\nnew\nB",order={1,2,4}})
check(deleted,{green,base,override})
local cleared=edit(deleted,{clear=3})
assert(row(cleared,3).bold==false and not row(cleared,3).ink)
check(share(edit(cleared,{ink=red})),{green,red,red})
-- Title RGB takes its alpha from the first legacy fragment only.
local special={kind="note",x=4,y=5,text="A<br>B\nC",style={ink=base,layout="list",titleInk="#FFFFFF",
    lineColors={red,green,blue},lineStyles={{line=1,bold=false},{line=2,fontSize=23}}}}
local title={r=1,g=1,b=1,a=red.a}
local mapTitle={r=1,g=1,b=1,a=base.a}
check(share(edit(special,{})),{title,green,blue},mapTitle)
local legacy=edit(special,{size=20})
assert(legacy.style.lineColors and row(legacy,1).bold==false)
check(share(legacy),{title,green,blue},mapTitle)
local added=edit(legacy,{text="A<br>B\nnew\nC",order={1,0,2}})
check(added,{title,green,base,blue},mapTitle)
assert(row(added,3).fontSize==23)
local removed=edit(added,{text=special.text,order={1,3}})
check(share(removed),{title,green,blue},mapTitle)
local reset=edit(special,{clear=2})
check(share(edit(reset,{ink=red})),{title,green,red},title)
local uniform=edit(special,{ink=blue,whole=true})
assert(not uniform.style.titleInk and not uniform.style.lineColors and row(uniform,1).bold==false and row(uniform,2).fontSize==23)
check(share(uniform),{blue,blue,blue})
-- Soft wraps and vertical glyph cells are not independent legacy indices.
for _,layout in ipairs({"columns","vertical"}) do
    local sample={kind="text",x=10,y=10,text="A B\nC D",style={ink=base,
        layout=layout,wrapWidth=8,lineColors={red,green}}}
    local after=edit(sample,{size=16})
    assert(not after.style.lineColors and #after.style.lineStyles==2)
    check(share(after),{red,red,red,green,green,green})
end
-- A partial legacy color cannot cover the entire first hard row. Splitting
-- the inline break into a physical newline makes migration lossless.
local partial={kind="text",x=1,y=1,text="A<br>B\nC",style={ink=base,lineColors={red}}}
local kept=edit(partial,{size=20})
assert(kept.style.lineColors and not kept.style.lineStyles)
check(share(kept),{red,base,base})
local split=edit(kept,{text="A\nB\nC"})
assert(not split.style.lineColors and #split.style.lineStyles==1)
check(share(split),{red,base,base})
-- Exactly 256 records fit. A dormant 257th style must not be dropped or partially converted.
local colors,lines={},{}
for i=1,256 do colors[i]=i%2==1 and red or blue;lines[i]="x" end
local text=table.concat(lines,"\n")
local full={kind="text",x=0,y=0,text=text,style={ink=base,lineColors=colors,lineStyles={{line=256,bold=false}}}}
local converted=M.clone(full)
Rows.migrate(converted.style,text)
assert(not converted.style.lineColors and #converted.style.lineStyles==256 and row(converted,256).bold==false)
check(share(converted),colors)
full.style.lineStyles[1].line=257
local original=J.encode(full)
Rows.migrate(full.style,text)
assert(J.encode(full)==original,"overflow must leave both arrays intact")
check(share(edit(full,{size=24})),colors)
print("P3.22 M5 legacy ink, map drawing, undo, limits and share round trips passed")
